# model-test.ps1 -Config <strata json in PolyStrata\terminal> -Label <x> [-Body <json, settings sent with every request>] [-Runs 2] [-Only hard|speed|code] [-Modes <json file for hard-bench>] [-Reserve <MiB of video memory kept free>]
# Full test of one PolyStrata model: hard-bench (quality), quick-bench (speed), then a real coding job with hidden tests. The normal gate is paused and restored.
param([Parameter(Mandatory)][string]$Config, [Parameter(Mandatory)][string]$Label, [string]$Body = '{}', [int]$Runs = 2, [string]$Only = '', [string]$Modes = '', [int]$Reserve = 0)
$ErrorActionPreference = 'Continue'; $env:PYTHONUTF8 = '1'
$t = 'C:\LocalAI\engines\PolyStrata\terminal'; $b = 'C:\LocalAI\bin'; $st = 'C:\LocalAI\workspace\skilltest'; $lg = 'C:\LocalAI\logs'
function KT($id) { Get-CimInstance Win32_Process -Filter "ParentProcessId=$id" | ForEach-Object { KT $_.ProcessId }; Stop-Process -Id $id -Force -EA 0 }
function W($p, $s) { [IO.File]::WriteAllText($p, $s) }
Stop-ScheduledTask 'LocalAI Gate' -EA 0; Get-CimInstance Win32_Process -Filter "Name='node.exe'" | Where-Object CommandLine -match 'llm-gate' | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
& "$b\stop-llm.ps1" | Out-Null; Start-Sleep 4
$j = Get-Content "$t\$Config" -Raw | ConvertFrom-Json; $a = @($j.args)
$i = [array]::IndexOf($a, '--max-context'); if ($i -ge 0) { $a[$i + 1] = '65536' }
if ($a -notcontains '--kv') { $a += '--kv', 'q8_0' }; if ($a -notcontains '--conversation-cache-min-free-mib') { $a += '--conversation-cache-min-free-mib', '2560' }
if ($Reserve) { $a[[array]::IndexOf($a, '--vram-reserve-mib') + 1] = "$Reserve" }
$j.args = $a; if ($j.PSObject.Properties['args_written']) { $j.PSObject.Properties.Remove('args_written') }
foreach ($kv in @('reasoning_loop_recovery', 'wrap'), @('reasoning_close_retry', $true)) { $j | Add-Member -NotePropertyName $kv[0] -NotePropertyValue $kv[1] -Force }
W "$t\test-$Label.json" ($j | ConvertTo-Json -Depth 8)
$srv = Start-Process "$t\.venv\Scripts\python.exe" -ArgumentList "$t\serve\server.py", '--engine', 'strata', '--config', "$t\test-$Label.json", '--port', '8098' -WorkingDirectory $t -WindowStyle Hidden -PassThru -RedirectStandardOutput "$lg\model-$Label.out" -RedirectStandardError "$lg\model-$Label.err"
$px = $null
try {
  $up = $false; for ($k = 0; $k -lt 300 -and -not $up; $k++) { Start-Sleep 1; if ($srv.HasExited) { break }; try { $up = (Invoke-WebRequest http://127.0.0.1:8098/health -UseBasicParsing -TimeoutSec 2).StatusCode -eq 200 } catch {} }
  if (-not $up) { "LOAD FAILED $Label"; Get-Content "$lg\model-$Label.err" -Tail 12; return }
  $px = Start-Process node -ArgumentList "$b\test-proxy.js", 8089, 8098, ([Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Body))) -WindowStyle Hidden -PassThru
  if (-not $Only -or $Only -eq 'speed') { W "$lg\m-speed.json" "[{`"label`":`"$Label`",`"url`":`"http://127.0.0.1:8098`",`"body`":$Body}]"; node "$b\quick-bench.js" "$lg\m-speed.json" }
  if (-not $Only -or $Only -eq 'code') {
    for ($r = 1; $r -le $Runs; $r++) {
      $d = "$st\$Label-$r"; if (Test-Path $d) { Remove-Item $d -Recurse -Force }; Copy-Item "$st\fixture" $d -Recurse
      git -C $d init -q; git -C $d add -A 2>$null; git -C $d -c user.name=t -c user.email=t@t commit -qm init
      $case = (Get-Content "$st\tests.json" -Raw | ConvertFrom-Json) | Where-Object id -eq 'code-qwen36'
      W "$st\t-$Label.json" ('[' + ($case | ConvertTo-Json -Depth 8).Replace('skilltest\\qwen36', "skilltest\\$Label-$r") + ']')
      $sw = [Diagnostics.Stopwatch]::StartNew(); node "$b\test-bridge.js" "$st\t-$Label.json" "$st\r-$Label-$r.json" | Out-Null; $sec = [int]$sw.Elapsed.TotalSeconds
      Copy-Item "$st\acceptance.test.js" "$d\test\acceptance.test.js" -Force; Push-Location $d
      $o = (cmd /c 'node --test test\acceptance.test.js 2>&1' | Out-String); Pop-Location
      $line = @{ label = $Label; run = $r; accPass = $(if ($o -match '(?m)pass (\d+)') { $matches[1] } else { '?' }); secs = $sec } | ConvertTo-Json -Compress; $line; Add-Content "$lg\accept.jsonl" $line
    }
  }
  if (-not $Only -or $Only -eq 'hard') { if ($Modes) { Copy-Item $Modes "$lg\m-hard.json" -Force } else { W "$lg\m-hard.json" "[{`"label`":`"$Label`",`"url`":`"http://127.0.0.1:8098`",`"body`":$Body}]" }; node "$b\hard-bench.js" "$lg\m-hard.json" "$lg\hard.jsonl" }
} finally { if ($px) { Stop-Process -Id $px.Id -Force -EA 0 }; KT $srv.Id; Start-Sleep 2; Start-ScheduledTask 'LocalAI Gate' }
