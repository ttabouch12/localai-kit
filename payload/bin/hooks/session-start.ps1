# SessionStart hook: loads memory, devices and live status into the model's context.
$ErrorActionPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$Root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$o = New-Object Collections.Generic.List[string]
$o.Add("[session start: $(Get-Date -Format 'yyyy-MM-dd HH:mm, dddd'), cwd $((Get-Location).Path)]")

$mem = Join-Path $Root 'claude-home\memory.md'
if (Test-Path $mem) {
  $lines = @(Get-Content $mem | Where-Object { $_.StartsWith('- ') -or $_.StartsWith('## ') })
  if (@($lines | Where-Object { $_.StartsWith('- ') }).Count) {
    $o.Add('[memory] (update with: mem add <section> "<text>", mem forget <word>)')
    $lines | Select-Object -First 150 | ForEach-Object { $o.Add($_) }
  } else { $o.Add('[memory] empty. Save lasting facts with: mem add <section> "<text>"') }
}

$reg = Join-Path $Root 'config\devices.json'
if (Test-Path $reg) {
  $devs = @((Get-Content $reg -Raw | ConvertFrom-Json).devices | Where-Object { $_.name -notlike '_example*' })
  if ($devs.Count) {
    $o.Add('[devices] (dev run <name> "<cmd>")')
    foreach ($d in $devs) {
      $t = $d.host; if ($d.serial) { $t = $d.serial }
      $u = ''; if ($d.user) { $u = " user=$($d.user)" }
      $o.Add("- $($d.name): $($d.type) $t$u")
    }
  } else { $o.Add('[devices] none registered. Use: dev connect <ip> [user]') }
}

$dk = 'stopped (start: Start-Process "$env:ProgramFiles\Docker\Docker\Docker Desktop.exe")'
if (Get-Process 'com.docker.backend', 'Docker Desktop' -ErrorAction SilentlyContinue) { $dk = 'running' }
$o.Add("[status] docker: $dk")
if (Get-Command adb -ErrorAction SilentlyContinue) {
  $a = @(adb devices 2>$null | Select-Object -Skip 1 | Where-Object { $_.Trim() })
  if ($a.Count) { $o.Add("[status] adb attached: " + (($a | ForEach-Object { ($_ -split '\s+')[0..1] -join ' ' }) -join '; ')) } else { $o.Add('[status] adb attached: none') }
}
Write-Output ($o -join "`n")
exit 0
