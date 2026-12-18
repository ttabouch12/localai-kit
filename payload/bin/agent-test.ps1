<#
  agent-test - run real requests through the local agent (no prompts) and score them.
  agent-test                   run all tests in config\tests.json with Pi (default)
  agent-test -Agent claude     run them with claude-local instead
  agent-test -Only ram,clone   run some
  agent-test -Tag ornith9b     name the result files (used by bench-models)
  Results: logs\tests\<tag>\<id>.*, logs\tests\summary-<tag>.md and .json
#>
param([string[]]$Only, [ValidateSet('pi', 'claude')][string]$Agent = 'pi', [string]$Tag = '',
  [int]$TimeoutSec = 600, [int]$MaxTurns = 25)
$ErrorActionPreference = 'Continue'
$Root = Split-Path $PSScriptRoot -Parent
$tests = Get-Content (Join-Path $Root 'config\tests.json') -Raw | ConvertFrom-Json
if ($Only) { $Only = @($Only -split ',' | ForEach-Object { $_.Trim() }); $tests = @($tests | Where-Object { $Only -contains $_.id }) }
$cfg = Get-Content (Join-Path $Root 'config\llm.json') -Raw | ConvertFrom-Json
if (-not $Tag) { $Tag = "$Agent-$($cfg.profile)" }
$outDir = Join-Path $Root "logs\tests\$Tag"
New-Item -ItemType Directory -Force -Path $outDir | Out-Null
$ws = Join-Path $Root 'workspace'
$actions = Join-Path $Root 'logs\actions.log'
$utf8 = New-Object Text.UTF8Encoding($false)

& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'start-llm.ps1') -Background -IfNotRunning
if ($LASTEXITCODE -ne 0) { Write-Host 'Model server is not running and failed to start.' -ForegroundColor Red; exit 1 }

if ($Agent -eq 'claude') {
  $env:CLAUDE_CONFIG_DIR = Join-Path $Root 'claude-home'
  $env:ANTHROPIC_BASE_URL = 'http://127.0.0.1:8089'
  $env:ANTHROPIC_AUTH_TOKEN = 'local'
  $env:ANTHROPIC_API_KEY = ''
  $exe = (Get-Command claude -ErrorAction SilentlyContinue).Source
  if (-not $exe) { Write-Host 'claude not found on PATH' -ForegroundColor Red; exit 1 }
} else {
  # run Pi's cli with node directly: no cmd.exe quoting problems
  $node = (Get-Command node -ErrorAction SilentlyContinue).Source
  $pkg = Join-Path (& npm root -g) '@earendil-works\pi-coding-agent'
  $cli = $null
  if (Test-Path (Join-Path $pkg 'package.json')) {
    $pj = Get-Content (Join-Path $pkg 'package.json') -Raw | ConvertFrom-Json
    $bin = $pj.bin; if ($bin -isnot [string]) { $bin = @($bin.PSObject.Properties.Value)[0] }
    $cli = Join-Path $pkg $bin
  }
  if (-not $node -or -not $cli -or -not (Test-Path $cli)) { Write-Host 'Pi not found (npm i -g @earendil-works/pi-coding-agent)' -ForegroundColor Red; exit 1 }
  $exe = $node
}
function ArgQ([string]$s) { '"' + ($s -replace '(\\*)"', '$1$1\"') + '"' }

$rows = @(); $i = 0; $all = [Diagnostics.Stopwatch]::StartNew()
foreach ($t in $tests) {
  $i++
  $pf = Join-Path $outDir "$($t.id).prompt.txt"; $of = Join-Path $outDir "$($t.id).out.txt"; $ef = Join-Path $outDir "$($t.id).err.txt"
  [IO.File]::WriteAllText($pf, $t.prompt, $utf8)
  $before = 0; if (Test-Path $actions) { $before = @(Get-Content $actions).Count }
  $sw = [Diagnostics.Stopwatch]::StartNew()
  if ($Agent -eq 'claude') {
    $p = Start-Process -FilePath $exe -ArgumentList @('-p', '--output-format', 'json', '--max-turns', "$MaxTurns") `
      -WorkingDirectory $ws -RedirectStandardInput $pf -RedirectStandardOutput $of -RedirectStandardError $ef -WindowStyle Hidden -PassThru
  } else {
    $a = @((ArgQ $cli), '--mode', 'json', '--no-session', '--provider', 'local', '--model', $cfg.alias, (ArgQ $t.prompt))
    $p = Start-Process -FilePath $exe -ArgumentList $a -WorkingDirectory $ws `
      -RedirectStandardOutput $of -RedirectStandardError $ef -WindowStyle Hidden -PassThru
  }
  $null = $p.Handle
  while (-not $p.HasExited -and $sw.Elapsed.TotalSeconds -lt $TimeoutSec) {
    $line = ("  [{0}/{1} | total {2:mm\:ss}] {3}: running {4}s" -f $i, $tests.Count, $all.Elapsed, $t.id, [int]$sw.Elapsed.TotalSeconds)
    Write-Host -NoNewline ("`r" + $line.PadRight(90)); Start-Sleep 2
  }
  $timedOut = -not $p.HasExited
  if ($timedOut) { & taskkill /PID $p.Id /T /F 2>$null | Out-Null }
  $secs = [int]$sw.Elapsed.TotalSeconds

  $result = ''; $turns = 0; $isErr = $false; $cmds = @()
  if ($Agent -eq 'claude') {
    try { $j = Get-Content $of -Raw | ConvertFrom-Json; $result = [string]$j.result; $turns = $j.num_turns; $isErr = [bool]$j.is_error } catch { $result = (Get-Content $of -Raw); $isErr = $true }
    if (Test-Path $actions) { $cmds = @(Get-Content $actions | Select-Object -Skip $before | ForEach-Object { ($_ -split '\|', 2)[1].Trim() }) }
  } else {
    $last = ''
    $raw = ''
    for ($try = 0; $try -lt 10; $try++) {
      try { $fs = New-Object IO.FileStream($of, 'Open', 'Read', 'ReadWrite'); $sr = New-Object IO.StreamReader($fs); $raw = $sr.ReadToEnd(); $sr.Close(); break } catch { Start-Sleep 1 }
    }
    foreach ($l in ($raw -split "`r?`n")) {
      if (-not $l.StartsWith('{')) { continue }
      try { $e = $l | ConvertFrom-Json } catch { continue }
      if ($e.type -eq 'tool_execution_start') {
        $argText = ''; try { $argText = ($e.args | ConvertTo-Json -Compress -Depth 5) } catch {}
        if ($argText.Length -gt 160) { $argText = $argText.Substring(0, 160) + '...' }
        $cmds += "$($e.toolName) $argText"
      } elseif ($e.type -eq 'message_end' -and $e.message.role -eq 'assistant') {
        $turns++
        $txt = @($e.message.content | Where-Object { $_.type -eq 'text' } | ForEach-Object { $_.text }) -join "`n"
        if ($txt.Trim()) { $last = $txt }
        if ($e.message.stopReason -eq 'error') { $isErr = $true; if ($e.message.errorMessage) { $last = "ERROR: $($e.message.errorMessage)" } }
      }
    }
    $result = $last
    if (-not $result -and -not $timedOut) { $isErr = $true; $result = (Get-Content $ef -Raw) }
  }

  $pass = (-not $timedOut) -and (-not $isErr) -and ($result -match $t.expect)
  $why = ''
  if ($timedOut) { $why = "timeout ${TimeoutSec}s" } elseif ($isErr) { $why = 'error' } elseif (-not ($result -match $t.expect)) { $why = 'answer did not match' }
  if ($pass -and $t.check) {
    $kind, $val = $t.check -split ':', 2
    if ($kind -eq 'memory') { $ok = (Get-Content (Join-Path $Root 'claude-home\memory.md') -Raw) -match [regex]::Escape($val) }
    else { $ok = $false; foreach ($alt in ($val -split '\|')) { $alt = [Environment]::ExpandEnvironmentVariables($alt); if (-not [IO.Path]::IsPathRooted($alt)) { $alt = Join-Path $Root $alt }; if (Test-Path $alt) { $ok = $true } } }
    if (-not $ok) { $pass = $false; $why = "check failed: $($t.check)" }
  }
  if ($t.cleanup) { powershell -NoProfile -ExecutionPolicy Bypass -Command "`$env:Path += ';$PSScriptRoot'; $($t.cleanup)" | Out-Null }

  $status = 'PASS'; if (-not $pass) { $status = 'FAIL' }
  $color = 'Green'; if (-not $pass) { $color = 'Red' }
  Write-Host ("`r  [{0}/{1}] {2,-12} {3}  {4,4}s  turns {5,-3} tools {6,-3} {7}" -f $i, $tests.Count, $t.id, $status, $secs, $turns, $cmds.Count, $why).PadRight(90) -ForegroundColor $color
  $short = ([string]$result -replace '\s+', ' '); if ($short.Length -gt 300) { $short = $short.Substring(0, 300) + '...' }
  $rows += [pscustomobject]@{ id = $t.id; status = $status; secs = $secs; turns = $turns; why = $why; prompt = $t.prompt; answer = $short; tools = @($cmds) }
}

$passN = @($rows | Where-Object { $_.status -eq 'PASS' }).Count
$totalSecs = [int]$all.Elapsed.TotalSeconds
$md = New-Object Collections.Generic.List[string]
$md.Add("# Agent test results: $Tag  $(Get-Date -Format 'yyyy-MM-dd HH:mm')")
$md.Add(''); $md.Add("Agent $Agent, model $($cfg.alias). Passed $passN / $($rows.Count). Total time $([int]($totalSecs / 60)) min."); $md.Add('')
foreach ($r in $rows) {
  $md.Add("## $($r.id): $($r.status) ($($r.secs)s, turns $($r.turns)) $($r.why)")
  $md.Add("Prompt: $($r.prompt)")
  $md.Add("Answer: $($r.answer)")
  $md.Add('Tools:'); $r.tools | Select-Object -First 15 | ForEach-Object { $md.Add("- $_") }
  $md.Add('')
}
$testsDir = Join-Path $Root 'logs\tests'
$sum = Join-Path $testsDir "summary-$Tag.md"
[IO.File]::WriteAllLines($sum, $md, $utf8)
Copy-Item $sum (Join-Path $testsDir 'summary.md') -Force
$res = [ordered]@{ tag = $Tag; agent = $Agent; model = $cfg.alias; passed = $passN; total = $rows.Count; seconds = $totalSecs; rows = $rows }
[IO.File]::WriteAllText((Join-Path $testsDir "summary-$Tag.json"), ($res | ConvertTo-Json -Depth 6), $utf8)
Write-Host ''
Write-Host "Passed $passN / $($rows.Count) in $([int]($totalSecs / 60)) min. Summary: $sum" -ForegroundColor Cyan
