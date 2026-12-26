# poly-test.ps1 -Config <strata json name> -Label <x> [-Runs 1] [-NoSpeed]: speed + acceptance coding test of one PolyStrata model.
# Uses port 8089 for the agent bridge while testing, so the normal gate is stopped and then restored.
param([string]$Config, [string]$Label, [int]$Runs = 1, [switch]$NoSpeed)
$ErrorActionPreference = 'Continue'; $env:PYTHONUTF8 = '1'
$t = 'C:\LocalAI\engines\PolyStrata\terminal'; $b = 'C:\LocalAI\bin'; $st = 'C:\LocalAI\workspace\skilltest'; $lg = 'C:\LocalAI\logs'
function KT($id) { Get-CimInstance Win32_Process -Filter "ParentProcessId=$id" | % { KT $_.ProcessId }; Stop-Process -Id $id -Force -EA 0 }
$j = Get-Content "$t\$Config" -Raw | ConvertFrom-Json
$a = @($j.args); $i = [array]::IndexOf($a, '--max-context'); if ($i -ge 0) { $a[$i + 1] = '65536' }
if ($a -notcontains '--kv') { $a += '--kv', 'q8_0' }
$j.args = $a; $tc = "$t\test-$Label.json"; [IO.File]::WriteAllText($tc, ($j | ConvertTo-Json -Depth 8))
$srv = Start-Process "$t\.venv\Scripts\python.exe" -ArgumentList "$t\serve\server.py", '--engine', 'strata', '--config', $tc, '--port', '8098' -WorkingDirectory $t -WindowStyle Hidden -PassThru -RedirectStandardOutput "$lg\poly-$Label.out" -RedirectStandardError "$lg\poly-$Label.err"
$px = $null
try {
  $up = $false; for ($k = 0; $k -lt 240 -and -not $up; $k++) { Start-Sleep 1; if ($srv.HasExited) { break }; try { $up = (Invoke-WebRequest http://127.0.0.1:8098/health -UseBasicParsing -TimeoutSec 2).StatusCode -eq 200 } catch {} }
  if (-not $up) { "LOAD FAILED $Label"; Get-Content "$lg\poly-$Label.err" -Tail 12; return }
  if (-not $NoSpeed) {
    [IO.File]::WriteAllText("$b\quick-$Label.json", "[{`"label`":`"$Label (PolyStrata 64K)`",`"url`":`"http://127.0.0.1:8098`",`"body`":{`"chat_template_kwargs`":{`"enable_thinking`":false}}}]")
    node "$b\quick-bench.js" "$b\quick-$Label.json"
  }
  Stop-ScheduledTask 'LocalAI Gate' -EA 0; Get-CimInstance Win32_Process -Filter "Name='node.exe'" | ? CommandLine -match 'llm-gate' | % { Stop-Process -Id $_.ProcessId -Force }; Start-Sleep 2
  $px = Start-Process node -ArgumentList "$b\alias-proxy.js", 8089, 8098 -WindowStyle Hidden -PassThru; Start-Sleep 2
  for ($r = 1; $r -le $Runs; $r++) {
    $d = "$st\$Label-$r"; if (Test-Path $d) { Remove-Item $d -Recurse -Force }; Copy-Item "$st\fixture" $d -Recurse
    git -C $d init -q; git -C $d add -A 2>$null; git -C $d -c user.name=t -c user.email=t@t commit -qm init
    $case = (Get-Content "$st\tests.json" -Raw | ConvertFrom-Json) | ? id -eq 'code-qwen36'
    $s = ($case | ConvertTo-Json -Depth 8).Replace('skilltest\\qwen36', "skilltest\\$Label-$r"); [IO.File]::WriteAllText("$st\t-$Label.json", "[$s]")
    $sw = [Diagnostics.Stopwatch]::StartNew(); node "$b\test-bridge.js" "$st\t-$Label.json" "$st\r-$Label-$r.json" | Out-Null; $sec = [int]$sw.Elapsed.TotalSeconds
    Copy-Item "$st\acceptance.test.js" "$d\test\acceptance.test.js" -Force; Push-Location $d
    $o = (cmd /c 'node --test test\acceptance.test.js 2>&1' | Out-String); Pop-Location
    $pass = if ($o -match '(?m)pass (\d+)') { $matches[1] } else { '?' }
    $line = @{ label = $Label; run = $r; accPass = $pass; secs = $sec } | ConvertTo-Json -Compress; $line; Add-Content "$lg\accept.jsonl" $line
  }
} finally {
  if ($px) { Stop-Process -Id $px.Id -Force -EA 0 }; KT $srv.Id; Start-Sleep 2; Start-ScheduledTask 'LocalAI Gate'
}

