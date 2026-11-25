<#
  agent-test - run real requests through the local agent (claude -p, no prompts) and score them.
  agent-test                 run all tests in config\tests.json
  agent-test -Only ram,clone run some
  Results: logs\tests\<id>.json, logs\tests\summary.md  (send summary.md to Claude to improve skills)
#>
param([string[]]$Only, [int]$TimeoutSec = 600, [int]$MaxTurns = 25)
$ErrorActionPreference = 'Continue'
$Root = Split-Path $PSScriptRoot -Parent
$tests = Get-Content (Join-Path $Root 'config\tests.json') -Raw | ConvertFrom-Json
if ($Only) { $Only = @($Only -split ',' | ForEach-Object { $_.Trim() }); $tests = @($tests | Where-Object { $Only -contains $_.id }) }
$outDir = Join-Path $Root 'logs\tests'
New-Item -ItemType Directory -Force -Path $outDir | Out-Null
$ws = Join-Path $Root 'workspace'
$actions = Join-Path $Root 'logs\actions.log'

& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'start-llm.ps1') -Background -IfNotRunning
if ($LASTEXITCODE -ne 0) { Write-Host 'Model server is not running and failed to start.' -ForegroundColor Red; exit 1 }

$env:CLAUDE_CONFIG_DIR = Join-Path $Root 'claude-home'
$env:ANTHROPIC_BASE_URL = 'http://127.0.0.1:8089'
$env:ANTHROPIC_AUTH_TOKEN = 'local'
$env:ANTHROPIC_API_KEY = ''
$claude = (Get-Command claude -ErrorAction SilentlyContinue).Source
if (-not $claude) { Write-Host 'claude not found on PATH' -ForegroundColor Red; exit 1 }

$rows = @(); $i = 0; $all = [Diagnostics.Stopwatch]::StartNew()
foreach ($t in $tests) {
  $i++
  $pf = Join-Path $outDir "$($t.id).prompt.txt"; $of = Join-Path $outDir "$($t.id).json"; $ef = Join-Path $outDir "$($t.id).err.txt"
  [IO.File]::WriteAllText($pf, $t.prompt, (New-Object Text.UTF8Encoding($false)))
  $before = 0; if (Test-Path $actions) { $before = @(Get-Content $actions).Count }
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $p = Start-Process -FilePath $claude -ArgumentList @('-p', '--output-format', 'json', '--max-turns', "$MaxTurns") `
    -WorkingDirectory $ws -RedirectStandardInput $pf -RedirectStandardOutput $of -RedirectStandardError $ef -WindowStyle Hidden -PassThru
  $null = $p.Handle
  while (-not $p.HasExited -and $sw.Elapsed.TotalSeconds -lt $TimeoutSec) {
    $line = ("  [{0}/{1} | total {2:mm\:ss}] {3}: running {4}s" -f $i, $tests.Count, $all.Elapsed, $t.id, [int]$sw.Elapsed.TotalSeconds)
    Write-Host -NoNewline ("`r" + $line.PadRight(90)); Start-Sleep 2
  }
  $timedOut = -not $p.HasExited
  if ($timedOut) { Stop-Process -Id $p.Id -Force }
  $secs = [int]$sw.Elapsed.TotalSeconds

  $result = ''; $turns = ''; $isErr = $false
  try { $j = Get-Content $of -Raw | ConvertFrom-Json; $result = [string]$j.result; $turns = $j.num_turns; $isErr = [bool]$j.is_error } catch { $result = (Get-Content $of -Raw); $isErr = $true }
  $cmds = @(); if (Test-Path $actions) { $cmds = @(Get-Content $actions | Select-Object -Skip $before) }

  $pass = (-not $timedOut) -and (-not $isErr) -and ($result -match $t.expect)
  $why = ''
  if ($timedOut) { $why = "timeout ${TimeoutSec}s" } elseif ($isErr) { $why = 'error' } elseif (-not ($result -match $t.expect)) { $why = 'answer did not match' }
  if ($pass -and $t.check) {
    $kind, $val = $t.check -split ':', 2
    if ($kind -eq 'memory') { $ok = (Get-Content (Join-Path $Root 'claude-home\memory.md') -Raw) -match [regex]::Escape($val) }
    else { $ok = Test-Path (Join-Path $Root $val) }
    if (-not $ok) { $pass = $false; $why = "check failed: $($t.check)" }
  }
  if ($t.cleanup) { powershell -NoProfile -ExecutionPolicy Bypass -Command "`$env:Path += ';$PSScriptRoot'; $($t.cleanup)" | Out-Null }

  $status = 'PASS'; if (-not $pass) { $status = 'FAIL' }
  $color = 'Green'; if (-not $pass) { $color = 'Red' }
  Write-Host ("`r  [{0}/{1}] {2,-12} {3}  {4,4}s  turns {5,-3} tools {6,-3} {7}" -f $i, $tests.Count, $t.id, $status, $secs, $turns, $cmds.Count, $why).PadRight(90) -ForegroundColor $color
  $short = ($result -replace '\s+', ' '); if ($short.Length -gt 300) { $short = $short.Substring(0, 300) + '...' }
  $rows += [pscustomobject]@{ id = $t.id; status = $status; secs = $secs; turns = $turns; why = $why; prompt = $t.prompt; answer = $short; tools = ($cmds | ForEach-Object { ($_ -split '\|', 2)[1].Trim() }) }
}

$passN = @($rows | Where-Object { $_.status -eq 'PASS' }).Count
$md = New-Object Collections.Generic.List[string]
$md.Add("# Agent test results $(Get-Date -Format 'yyyy-MM-dd HH:mm')")
$md.Add(''); $md.Add("Passed $passN / $($rows.Count). Total time $([int]$all.Elapsed.TotalMinutes) min."); $md.Add('')
foreach ($r in $rows) {
  $md.Add("## $($r.id): $($r.status) ($($r.secs)s, turns $($r.turns)) $($r.why)")
  $md.Add("Prompt: $($r.prompt)")
  $md.Add("Answer: $($r.answer)")
  $md.Add('Tools:'); $r.tools | Select-Object -First 15 | ForEach-Object { $md.Add("- $_") }
  $md.Add('')
}
$sum = Join-Path $outDir 'summary.md'
[IO.File]::WriteAllLines($sum, $md, (New-Object Text.UTF8Encoding($false)))
Write-Host ''
Write-Host "Passed $passN / $($rows.Count). Summary: $sum" -ForegroundColor Cyan
