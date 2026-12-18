<#
  bench-models - run the agent test suite on every model profile with Pi, keep the winner as default.
  bench-models                       all profiles
  bench-models -Profiles qwen36      some
  bench-models -Only ram,cores       subset of tests (quick check)
  Winner: most tests passed; tie -> less total time. Report: logs\tests\bench.md
#>
param([string[]]$Profiles, [string[]]$Only, [int]$TimeoutSec = 300, [switch]$NoSwitch)
$ErrorActionPreference = 'Continue'
. (Join-Path $PSScriptRoot 'lib\models.ps1')
$utf8 = New-Object Text.UTF8Encoding($false)
if (-not $Profiles) { $Profiles = @(Get-Profiles | ForEach-Object { $_.profile }) }
else { $Profiles = @($Profiles -split ',' | ForEach-Object { $_.Trim() }) }
$startCfg = Read-JsonFile $LlmJson

function Get-Speed {
  $cfg = Read-JsonFile $LlmJson
  $port = [int]$cfg.port; if ($cfg.serverPort) { $port = [int]$cfg.serverPort }
  $body = @{ prompt = 'Write a PowerShell script that lists the 5 largest files in a folder, with comments.'; n_predict = 200; cache_prompt = $false; temperature = 0.7 } | ConvertTo-Json
  try {
    $r = Invoke-RestMethod "http://127.0.0.1:$port/completion" -Method Post -Body $body -ContentType 'application/json' -TimeoutSec 300
    return [math]::Round($r.timings.predicted_per_second, 1)
  } catch { return 0 }
}

$results = @()
foreach ($name in $Profiles) {
  Write-Host ''
  Write-Host "=== $name ===" -ForegroundColor Cyan
  try { Use-Profile $name } catch { Write-Host "  skip: $_" -ForegroundColor Yellow; continue }
  & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'start-llm.ps1') -Background
  if ($LASTEXITCODE -ne 0) { Write-Host "  $name failed to load, skipped" -ForegroundColor Red; continue }
  $tps = Get-Speed
  Write-Host "  speed: $tps tok/s"
  $tag = "bench-$name"
  $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $PSScriptRoot 'agent-test.ps1'), '-Agent', 'pi', '-Tag', $tag, '-TimeoutSec', "$TimeoutSec")
  if ($Only) { $a += @('-Only', ($Only -join ',')) }
  & powershell @a
  $j = Read-JsonFile (Join-Path $LaiRoot "logs\tests\summary-$tag.json")
  if ($j) { $results += [pscustomobject]@{ profile = $name; model = $j.model; passed = [int]$j.passed; total = [int]$j.total; seconds = [int]$j.seconds; tps = $tps } }
}

# include earlier results for profiles not rerun now, so a partial run still compares all models
foreach ($p in Get-Profiles) {
  if ($results | Where-Object { $_.profile -eq $p.profile }) { continue }
  $j = Read-JsonFile (Join-Path $LaiRoot "logs\tests\summary-bench-$($p.profile).json")
  if ($j -and [int]$j.total -gt 0) { $results += [pscustomobject]@{ profile = $p.profile; model = $j.model; passed = [int]$j.passed; total = [int]$j.total; seconds = [int]$j.seconds; tps = 'earlier run' } }
}
if (-not $results) {
  Write-Host 'No profile finished the benchmark.' -ForegroundColor Red
  if ($startCfg -and $startCfg.profile) { Use-Profile $startCfg.profile }
  exit 1
}
$win = $results | Sort-Object @{ e = 'passed'; Descending = $true }, @{ e = 'seconds'; Descending = $false } | Select-Object -First 1
$md = New-Object Collections.Generic.List[string]
$md.Add("# Model benchmark $(Get-Date -Format 'yyyy-MM-dd HH:mm')"); $md.Add('')
$md.Add('| profile | passed | total time | speed |'); $md.Add('|---|---|---|---|')
foreach ($r in $results) { $md.Add("| $($r.profile) | $($r.passed)/$($r.total) | $([int]($r.seconds / 60)) min | $($r.tps) tok/s |") }
$md.Add(''); $md.Add("Winner: **$($win.profile)**")
foreach ($r in $results) { $md.Add(''); $md.Add("Details: logs\tests\summary-bench-$($r.profile).md") }
$rep = Join-Path $LaiRoot 'logs\tests\bench.md'
[IO.File]::WriteAllLines($rep, $md, $utf8)

Write-Host ''
$results | Format-Table profile, @{ n = 'passed'; e = { "$($_.passed)/$($_.total)" } }, @{ n = 'min'; e = { [int]($_.seconds / 60) } }, @{ n = 'tok/s'; e = { $_.tps } } -AutoSize | Out-Host
if ($NoSwitch) { if ($startCfg -and $startCfg.profile) { Use-Profile $startCfg.profile } }
else { Use-Profile $win.profile; Write-Host "Default model set to the winner: $($win.profile)" -ForegroundColor Green }
Write-Host "Report: $rep"
