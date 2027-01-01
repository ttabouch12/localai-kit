<#
  Start llama-server with the active profile in config\llm.json (switch profiles with llm-use).
  -Background      run hidden, wait until the model is loaded
  -IfNotRunning    do nothing when the server already answers
  -Vision          load the vision projector (CPU side, keeps VRAM free)
  -NCpuMoe/-Threads/-Ctx/-UBatch override config (used by tune-llm)
  Profile keys used: model, mmproj, alias, ctx, moe (true = MoE expert offload with ncmoe),
  gpuLayers, threads, batchThreads, ubatch, sampling[], extraArgs[], fallbackArgs[].
  Profile key engine = "polystrata": starts PolyStrata with engineConfig instead of llama-server.
  If llama-server rejects an extraArgs flag, it retries once with fallbackArgs.
#>
param(
  [switch]$Background,
  [switch]$IfNotRunning,
  [switch]$Vision,
  [int]$NCpuMoe = -1,
  [int]$Threads = -1,
  [int]$Ctx = -1,
  [int]$UBatch = -1,
  [int]$TimeoutSec = 300,
  [switch]$Quiet
)
$ErrorActionPreference = 'Stop'
$Root = Split-Path $PSScriptRoot -Parent
$cfg = Get-Content (Join-Path $Root 'config\llm.json') -Raw | ConvertFrom-Json
$port = [int]$cfg.port; if ($cfg.serverPort) { $port = [int]$cfg.serverPort }
$health = "http://127.0.0.1:$port/health"

function Test-Up {
  try { $r = Invoke-WebRequest $health -UseBasicParsing -TimeoutSec 2; return ($r.StatusCode -eq 200) } catch { return $false }
}

if ($IfNotRunning -and (Test-Up)) { if (-not $Quiet) { Write-Host "llm already running on port $port" }; exit 0 }

if ($cfg.engine -eq 'polystrata') {
  & (Join-Path $PSScriptRoot 'stop-llm.ps1') | Out-Null
  $env:PYTHONUTF8 = '1'
  $t = $cfg.engineDir; $log = Join-Path $Root 'logs\polystrata.log'
  $pa = @('"' + (Join-Path $t 'serve\server.py') + '"', '--engine', 'strata', '--config', ('"' + $cfg.engineConfig + '"'), '--port', "$port")
  $p = Start-Process -FilePath (Join-Path $t '.venv\Scripts\python.exe') -ArgumentList $pa -WorkingDirectory $t -WindowStyle Hidden -PassThru -RedirectStandardOutput "$log.out" -RedirectStandardError $log
  $null = $p.Handle
  $sw = [Diagnostics.Stopwatch]::StartNew()
  while ($sw.Elapsed.TotalSeconds -lt $TimeoutSec) {
    if (Test-Up) { if (-not $Quiet) { Write-Host "Ready on http://127.0.0.1:$port ($([int]$sw.Elapsed.TotalSeconds)s)" }; exit 0 }
    if ($p.HasExited) { if (-not $Quiet) { Get-Content $log -Tail 15 }; exit 2 }
    Start-Sleep 1
  }
  if (-not $Quiet) { Write-Host "Timed out. See $log" }
  exit 3
}
if (Get-Process strata-poly -ErrorAction SilentlyContinue) { & (Join-Path $PSScriptRoot 'stop-llm.ps1') | Out-Null }

if (Get-CimInstance Win32_Process -Filter "Name='llama-server.exe'" | Where-Object { $_.CommandLine -notmatch '--port 8099' }) {
  if ($IfNotRunning) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt $TimeoutSec) { if (Test-Up) { exit 0 }; Start-Sleep 2 }
    Write-Host 'llama-server is running but not healthy. Run llm-stop, then retry.'; exit 1
  }
  & (Join-Path $PSScriptRoot 'stop-llm.ps1') | Out-Null; Start-Sleep 2
}

$isMoe = $true; if ($null -ne $cfg.moe) { $isMoe = [bool]$cfg.moe }
if ($NCpuMoe -lt 0) { $NCpuMoe = [int]$cfg.ncmoe }
if ($Threads -lt 0) { $Threads = [int]$cfg.threads }
if ($Ctx -lt 0) { $Ctx = [int]$cfg.ctx }
if ($UBatch -lt 0) { $UBatch = [int]$cfg.ubatch }
$gpuLayers = '99'; if ($null -ne $cfg.gpuLayers -and "$($cfg.gpuLayers)" -ne '') { $gpuLayers = "$($cfg.gpuLayers)" }
$bt = $Threads; if ($cfg.batchThreads) { $bt = [int]$cfg.batchThreads }
$kv = 'q8_0'; if ($cfg.kv) { $kv = "$($cfg.kv)" }
$loadMode = 'none'; if ($cfg.loadMode) { $loadMode = "$($cfg.loadMode)" }

function Q([string]$s) { if ($s -match '\s') { '"' + $s + '"' } else { $s } }
# sampling / extraArgs / fallbackArgs may be an array or one space-separated string
function ArgList($v) { if (-not $v) { return @() }; if ($v -is [string]) { return @($v -split '\s+' | Where-Object { $_ }) }; return @($v | ForEach-Object { "$_" }) }
$base = @(
  '-m', (Q $cfg.model), '--alias', $cfg.alias,
  '--host', '127.0.0.1', '--port', "$port"
  )
if ($gpuLayers -ne 'auto') { $base += @('--gpu-layers', $gpuLayers) }
if ($isMoe) { $base += @('--n-cpu-moe', "$NCpuMoe") }
$base += @(
  '-c', "$Ctx", '-np', '1',
  '--flash-attn', 'on', '--cache-type-k', $kv, '--cache-type-v', $kv,
  '-t', "$Threads", '-tb', "$bt",
  '-b', "$UBatch", '-ub', "$UBatch",
  '--load-mode', $loadMode
)
$kv = Join-Path $Root 'kvcache'; New-Item -ItemType Directory -Force -Path $kv | Out-Null
if ($cfg.noSlotCache -ne $true) { $base += @('--slot-save-path', (Q $kv), '--cache-reuse', '256') }
if ($cfg.sampling) { $base += ArgList $cfg.sampling }
else { $base += @('--temp', '0.7', '--top-p', '0.8', '--top-k', '20', '--min-p', '0.05', '--presence-penalty', '0.5', '--repeat-penalty', '1.05') }
if (($Vision -or $cfg.vision) -and $cfg.mmproj -and (Test-Path $cfg.mmproj)) { $base += @('--mmproj', (Q $cfg.mmproj), '--no-mmproj-offload') }

$extra = @(ArgList $cfg.extraArgs)
$fallback = @(ArgList $cfg.fallbackArgs)

$logDir = Join-Path $Root 'logs'
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$out = Join-Path $logDir 'llama-server.out.log'
$err = Join-Path $logDir 'llama-server.log'

if (-not $Background) {
  $a = $base + $extra
  Write-Host "llama-server $($a -join ' ')"
  & $cfg.server @a
  exit $LASTEXITCODE
}

function Start-Server([string[]]$a) {
  $p = Start-Process -FilePath $cfg.server -ArgumentList $a -WindowStyle Hidden -PassThru `
    -RedirectStandardOutput $out -RedirectStandardError $err
  $null = $p.Handle
  return $p
}

$attempts = @(, ($base + $extra))
if ($extra.Count -gt 0) { $attempts += , ($base + $fallback) }
$n = 0
foreach ($a in $attempts) {
  $n++
  $p = Start-Server $a
  if (-not $Quiet) { Write-Host "Loading $($cfg.alias) (ctx=$Ctx threads=$Threads$(if($isMoe){" ncmoe=$NCpuMoe"})) ..." }
  $sw = [Diagnostics.Stopwatch]::StartNew()
  while ($sw.Elapsed.TotalSeconds -lt $TimeoutSec) {
    if ($p.HasExited) {
      $log = ''; try { $log = Get-Content $err -Raw } catch {}
      if ($n -lt $attempts.Count -and $log -match '(?i)invalid argument|unknown argument|error while handling argument|unrecognized') {
        if (-not $Quiet) { Write-Host "Flag not supported by this llama.cpp build, retrying with fallback flags ..." }
        break
      }
      if (-not $Quiet) { Write-Host "llama-server exited (code $($p.ExitCode)). Last log lines:"; Get-Content $err -Tail 15 }
      exit 2
    }
    if (Test-Up) { if (-not $Quiet) { Write-Host "Ready on http://127.0.0.1:$port ($([int]$sw.Elapsed.TotalSeconds)s)" }; exit 0 }
    Start-Sleep 2
  }
  if (-not $p.HasExited) { break }
}
if (-not $Quiet) { Write-Host 'Timed out waiting for the model to load. See logs\llama-server.log' }
exit 3
