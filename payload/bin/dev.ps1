<#
  dev - one helper for every device you control: Android (adb), Linux/Mac/Pi/servers (ssh), old gear (telnet).
  Registry: <LocalAI>\config\devices.json   (never put passwords in it)

  dev list                              show registered devices
  dev scan                              adb devices + LAN neighbours (arp)
  dev add <name> adb <serial|ip:port>
  dev add <name> ssh <host> <user> [port] [keyfile]
  dev add <name> telnet <host> [user] [port] [passEnvVar]
  dev remove <name>
  dev run <name> <command...>           run one command, print output
  dev shell <name>                      interactive shell
  dev push <name> <local> <remote>      copy file to device (adb push / scp)
  dev pull <name> <remote> <local>      copy file from device
  dev screencap <name> <out.png>        Android screenshot
  dev adbconnect <ip:port>              adb over Wi-Fi (pair first on the phone: adb pair ip:port)
  dev keysetup <name>                   create an SSH key and install it on the device (asks password once)
  dev ping <name>                       reachability check
  dev probe <ip|host>                   which of ssh/adb/telnet/http ports are open
  dev connect <ip|host> [user] [name]   auto-detect protocol, register, test. Prints:
                                          CONNECTED / NEED_USER / NEED_KEY / UNREACHABLE
  Any <name> may also be the device's IP or host once it is registered.
#>
param(
  [Parameter(Position = 0)][string]$Action = 'help',
  [Parameter(Position = 1, ValueFromRemainingArguments = $true)][string[]]$Rest
)
$ErrorActionPreference = 'Stop'
$Root = Split-Path $PSScriptRoot -Parent
$Reg = Join-Path $Root 'config\devices.json'
if (-not $Rest) { $Rest = @() }

function Load-Devs {
  if (-not (Test-Path $Reg)) { return @() }
  $j = Get-Content $Reg -Raw | ConvertFrom-Json
  if ($j.devices) { return @($j.devices | Where-Object { $_.name -notlike '_example*' }) }
  return @()
}
function Save-Devs($list) {
  $json = @{ devices = @($list) } | ConvertTo-Json -Depth 5
  [IO.File]::WriteAllText($Reg, $json, (New-Object Text.UTF8Encoding($false)))
}
function Find-Dev([string]$name) {
  $l = Load-Devs
  $d = $l | Where-Object { $_.name -eq $name } | Select-Object -First 1
  if (-not $d) { $d = $l | Where-Object { $_.host -eq $name -or $_.serial -eq $name -or ($_.serial -and $_.serial -like "${name}:*") } | Select-Object -First 1 }
  return $d
}
function Get-Dev([string]$name) {
  $d = Find-Dev $name
  if (-not $d) {
    if ($name -match '^[\w\.\-]+$' -and ($name -match '\.' -or $name -match '^\d')) { throw "UNKNOWN_HOST: $name is not registered. Run: dev connect $name [user]" }
    throw "No device '$name'. Use: dev list / dev connect <ip> [user]"
  }
  return $d
}
function Test-Port([string]$h, [int]$p, [int]$ms = 500) {
  try {
    $c = New-Object Net.Sockets.TcpClient
    $ar = $c.BeginConnect($h, $p, $null, $null)
    $ok = $ar.AsyncWaitHandle.WaitOne($ms) -and $c.Connected
    $c.Close(); return $ok
  } catch { return $false }
}
function Get-Probe([string]$h) {
  $r = [ordered]@{}
  foreach ($p in 22, 5555, 23, 80, 443, 8080) { $r["p$p"] = Test-Port $h $p }
  $adbList = (& adb devices 2>$null | Out-String)
  $r['adbListed'] = ($adbList -match [regex]::Escape("${h}:"))
  return $r
}
function Format-Probe($h, $r) {
  $names = @{ 22 = 'ssh'; 5555 = 'adb'; 23 = 'telnet'; 80 = 'http'; 443 = 'https'; 8080 = 'http-alt' }
  $open = @(); foreach ($k in 22, 5555, 23, 80, 443, 8080) { if ($r["p$k"]) { $open += "$k/$($names[$k])" } }
  if ($r['adbListed']) { $open += 'adb(already connected)' }
  if (-not $open) { return "$h : no common ports open" }
  return "$h : open " + ($open -join ', ')
}
function Upsert-Dev($d) {
  $l = @(Load-Devs | Where-Object { $_.name -ne $d.name }) + [pscustomobject]$d
  Save-Devs $l
}
function Ssh-Target($d) { if ($d.user) { "$($d.user)@$($d.host)" } else { "$($d.host)" } }
function Ssh-Opts($d, [switch]$Scp, [switch]$Batch) {
  $o = @('-o', 'ConnectTimeout=8')
  if ($Batch) { $o += @('-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=accept-new') }
  if ($d.port) { if ($Scp) { $o += @('-P', "$($d.port)") } else { $o += @('-p', "$($d.port)") } }
  if ($d.key) { $o += @('-i', "$($d.key)") }
  return $o
}
function Adb-Args($d) { if ($d.serial) { @('-s', "$($d.serial)") } else { @() } }

# ---- minimal scriptable telnet client (handles option negotiation, optional login)
function Read-Telnet($stream, [int]$idleMs = 1200, [int]$maxMs = 20000) {
  $buf = New-Object byte[] 8192
  $out = New-Object System.Collections.Generic.List[byte]
  $sw = [Diagnostics.Stopwatch]::StartNew(); $last = 0
  while ($sw.ElapsedMilliseconds -lt $maxMs) {
    if ($stream.DataAvailable) {
      $n = $stream.Read($buf, 0, $buf.Length); $i = 0
      while ($i -lt $n) {
        $b = $buf[$i]
        if ($b -eq 255 -and ($i + 1) -lt $n) {
          $cmd = $buf[$i + 1]
          if ($cmd -ge 251 -and $cmd -le 254 -and ($i + 2) -lt $n) {
            $opt = $buf[$i + 2]
            if ($cmd -eq 253) { $stream.Write([byte[]](255, 252, $opt), 0, 3) }      # DO   -> WONT
            elseif ($cmd -eq 251) { $stream.Write([byte[]](255, 254, $opt), 0, 3) }  # WILL -> DONT
            $i += 3; continue
          }
          if ($cmd -eq 250) { while ($i -lt $n -and -not ($buf[$i] -eq 255 -and ($i + 1) -lt $n -and $buf[$i + 1] -eq 240)) { $i++ }; $i += 2; continue }
          $i += 2; continue
        }
        $out.Add($b); $i++
      }
      $last = $sw.ElapsedMilliseconds
    } elseif ($out.Count -gt 0 -and ($sw.ElapsedMilliseconds - $last) -gt $idleMs) { break }
    elseif ($out.Count -eq 0 -and $sw.ElapsedMilliseconds -gt ($idleMs * 4)) { break }
    Start-Sleep -Milliseconds 100
  }
  return [Text.Encoding]::ASCII.GetString($out.ToArray())
}
function Invoke-Telnet($d, [string]$command) {
  $port = 23; if ($d.port) { $port = [int]$d.port }
  $c = New-Object System.Net.Sockets.TcpClient
  $c.Connect($d.host, $port)
  $s = $c.GetStream()
  function Send([string]$line) { $bytes = [Text.Encoding]::ASCII.GetBytes($line + "`r`n"); $s.Write($bytes, 0, $bytes.Length) }
  try {
    $t = Read-Telnet $s
    if ($d.user -and $t -match '(?i)(login|username|user name)\s*:\s*$') { Send $d.user; $t = Read-Telnet $s }
    if ($t -match '(?i)password\s*:\s*$') {
      if (-not $d.passEnv) { throw "Device asks for a password. Set 'passEnv' to the name of an environment variable holding it." }
      $pw = [Environment]::GetEnvironmentVariable($d.passEnv)
      if (-not $pw) { throw "Environment variable $($d.passEnv) is empty." }
      Send $pw; $t = Read-Telnet $s
    }
    Send $command
    $r = Read-Telnet $s 1500 60000
    Send 'exit'
    return $r
  } finally { $c.Close() }
}

switch ($Action.ToLower()) {
  'list' {
    $l = Load-Devs
    if (-not $l) { Write-Host 'No devices yet. Example: dev add phone adb R5CT1234ABC'; break }
    $l | Format-Table name, type, serial, host, user, port, note -AutoSize | Out-String | Write-Host
  }
  'scan' {
    Write-Host '--- adb devices'; adb devices -l
    Write-Host '--- LAN neighbours (arp)'; arp -a | Select-String 'dynamic'
  }
  'add' {
    if ($Rest.Count -lt 3) { throw 'Usage: dev add <name> <adb|ssh|telnet> <target> ...' }
    $name, $type, $target = $Rest[0], $Rest[1].ToLower(), $Rest[2]
    $d = [ordered]@{ name = $name; type = $type; note = '' }
    switch ($type) {
      'adb' { $d.serial = $target }
      'ssh' { $d.host = $target; $d.user = $Rest[3]; if ($Rest.Count -gt 4) { $d.port = [int]$Rest[4] }; if ($Rest.Count -gt 5) { $d.key = $Rest[5] } }
      'telnet' { $d.host = $target; if ($Rest.Count -gt 3) { $d.user = $Rest[3] }; if ($Rest.Count -gt 4) { $d.port = [int]$Rest[4] }; if ($Rest.Count -gt 5) { $d.passEnv = $Rest[5] } }
      default { throw "Unknown type '$type' (adb|ssh|telnet)" }
    }
    $l = @(Load-Devs | Where-Object { $_.name -ne $name }) + [pscustomobject]$d
    Save-Devs $l; Write-Host "Saved $name"
  }
  'remove' { $l = @(Load-Devs | Where-Object { $_.name -ne $Rest[0] }); Save-Devs $l; Write-Host "Removed $($Rest[0])" }
  'run' {
    $d = Get-Dev $Rest[0]; $cmd = ($Rest | Select-Object -Skip 1) -join ' '
    switch ($d.type) {
      'adb' { $a = (Adb-Args $d) + @('shell', $cmd); & adb @a }
      'ssh' { $a = (Ssh-Opts $d -Batch) + @((Ssh-Target $d), $cmd); & ssh @a }
      'telnet' { Invoke-Telnet $d $cmd }
    }
    exit $LASTEXITCODE
  }
  'shell' {
    $d = Get-Dev $Rest[0]
    switch ($d.type) {
      'adb' { $a = (Adb-Args $d) + @('shell'); & adb @a }
      'ssh' { $a = (Ssh-Opts $d) + @((Ssh-Target $d)); & ssh @a }
      'telnet' { $p = 23; if ($d.port) { $p = $d.port }; telnet $d.host $p }
    }
  }
  'push' {
    $d = Get-Dev $Rest[0]
    switch ($d.type) {
      'adb' { $a = (Adb-Args $d) + @('push', $Rest[1], $Rest[2]); & adb @a }
      'ssh' { $a = (Ssh-Opts $d -Scp -Batch) + @($Rest[1], ((Ssh-Target $d) + ':' + $Rest[2])); & scp @a }
      default { throw 'push not supported over telnet' }
    }
  }
  'pull' {
    $d = Get-Dev $Rest[0]
    switch ($d.type) {
      'adb' { $a = (Adb-Args $d) + @('pull', $Rest[1], $Rest[2]); & adb @a }
      'ssh' { $a = (Ssh-Opts $d -Scp -Batch) + @(((Ssh-Target $d) + ':' + $Rest[1]), $Rest[2]); & scp @a }
      default { throw 'pull not supported over telnet' }
    }
  }
  'screencap' {
    $d = Get-Dev $Rest[0]; if ($d.type -ne 'adb') { throw 'screencap is for adb devices' }
    $tmp = '/sdcard/__dev_screencap.png'
    & adb @((Adb-Args $d) + @('shell', 'screencap', '-p', $tmp))
    & adb @((Adb-Args $d) + @('pull', $tmp, $Rest[1]))
    & adb @((Adb-Args $d) + @('shell', 'rm', $tmp))
  }
  'adbconnect' { adb connect $Rest[0] }
  'keysetup' {
    $d = Get-Dev $Rest[0]; if ($d.type -ne 'ssh') { throw 'keysetup is for ssh devices' }
    $key = Join-Path $env:USERPROFILE '.ssh\id_ed25519'
    if (-not (Test-Path $key)) {
      New-Item -ItemType Directory -Force -Path (Split-Path $key) | Out-Null
      cmd /c "ssh-keygen -t ed25519 -q -f `"$key`" -N `"`""
    }
    Write-Host "Installing public key on $(Ssh-Target $d). Type the device password when asked."
    $a = (Ssh-Opts $d) + @((Ssh-Target $d), 'umask 077; mkdir -p ~/.ssh; cat >> ~/.ssh/authorized_keys')
    Get-Content "$key.pub" | & ssh @a
    if ($LASTEXITCODE -eq 0) { Write-Host 'Done. dev run now works without a password.' }
  }
  'ping' {
    $d = Get-Dev $Rest[0]
    if ($d.type -eq 'adb') { & adb @((Adb-Args $d) + @('get-state')) }
    else { $p = 22; if ($d.type -eq 'telnet') { $p = 23 }; if ($d.port) { $p = [int]$d.port }; Test-NetConnection $d.host -Port $p -InformationLevel Quiet }
  }
  'probe' {
    $h = $Rest[0]; if (-not $h) { throw 'Usage: dev probe <ip|host>' }
    Write-Host (Format-Probe $h (Get-Probe $h))
    $d = Find-Dev $h; if ($d) { Write-Host "registered as '$($d.name)' ($($d.type))" }
  }
  'connect' {
    $h = $Rest[0]; $user = $null; $name = $null
    if ($Rest.Count -gt 1) { $user = $Rest[1] }; if ($Rest.Count -gt 2) { $name = $Rest[2] }
    if (-not $h) { throw 'Usage: dev connect <ip|host> [user] [name]' }
    $known = Find-Dev $h
    if ($known -and -not $user) { $user = $known.user; if (-not $name) { $name = $known.name } }
    if (-not $name) { $name = 'host-' + ($h -replace '[^\w]', '-') }
    $r = Get-Probe $h
    Write-Host (Format-Probe $h $r)
    if ($r["p5555"] -or $r['adbListed']) {
      $serial = "${h}:5555"
      if (-not $r['adbListed']) { adb connect $serial | Write-Host }
      Upsert-Dev ([ordered]@{ name = $name; type = 'adb'; serial = $serial; note = 'auto' })
      $model = (& adb -s $serial shell getprop ro.product.model 2>&1 | Out-String).Trim()
      if ($LASTEXITCODE -eq 0) { Write-Host "CONNECTED: $name (adb $serial, $model). Use: dev run $name <cmd>" }
      else { Write-Host "NEED_AUTH: accept the 'Allow USB debugging' prompt on the device screen, then run: dev connect $h"; exit 11 }
    } elseif ($r["p22"]) {
      if (-not $user) { Write-Host "NEED_USER: ssh is open on $h. Ask the user for the username, then run: dev connect $h <user> [name]"; exit 10 }
      $d = [ordered]@{ name = $name; type = 'ssh'; host = $h; user = $user; note = 'auto' }
      if ($known -and $known.port) { $d.port = $known.port }; if ($known -and $known.key) { $d.key = $known.key }
      Upsert-Dev $d
      $a = (Ssh-Opts ([pscustomobject]$d) -Batch) + @("$user@$h", 'echo __ok__; uname -a 2>/dev/null || ver')
      $o = (& ssh @a 2>&1 | Out-String)
      if ($o -match '__ok__') { Write-Host ("CONNECTED: $name ($user@$h). " + ($o -replace '__ok__', '').Trim()); Write-Host "Use: dev run $name <cmd>" }
      elseif ($o -match '(?i)permission denied|password') { Write-Host "NEED_KEY: $user@$h needs a password. Ask the user to run (they type the password once): dev keysetup $name"; exit 11 }
      else { Write-Host "SSH_ERROR: $($o.Trim())"; exit 12 }
    } elseif ($r["p23"]) {
      $d = [ordered]@{ name = $name; type = 'telnet'; host = $h; port = 23; note = 'auto' }
      if ($user) { $d.user = $user }
      Upsert-Dev $d
      Write-Host "CONNECTED: $name (telnet $h). If it asks for a password: ask the user to set an env var and run: dev add $name telnet $h <user> 23 <ENV_VAR_NAME>"
    } else {
      Write-Host "UNREACHABLE: no ssh (22), adb (5555) or telnet (23) on $h. Check IP, power, network, or a custom port: dev add <name> ssh $h <user> <port>"; exit 12
    }
  }
  default { Get-Content $PSCommandPath -TotalCount 22 | Select-Object -Skip 1 | Write-Host }
}
