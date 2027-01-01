# Tests candidate models on this PC and finds the best settings. Uses port 8099, so an installed setup keeps working.
$script:LaiTestPort = 8099
function Get-LaiModelPath($r, [string]$Root) { Join-Path $Root ("models\$($r.id)\" + (Split-Path $r.file -Leaf)) }

function Start-LaiTestServer($r, $hw, [string]$Root, $set) {
  Stop-LaiTestServer
  if ($r.engine -eq 'polystrata') {
    # no pipe and no -Wait: both would wait for the server itself
    $p = Start-Process powershell -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$(Join-Path $Root 'bin\start-llm.ps1')`"", '-Background', '-Quiet') -WindowStyle Hidden -PassThru; $null = $p.Handle
    while (-not $p.HasExited) { Start-Sleep 1 }
    if ($p.ExitCode -eq 0) { return 'http://127.0.0.1:8090' } else { return $null }
  }
  $log = Join-Path $Root 'logs\test-server.log'; New-Item -ItemType Directory -Force (Split-Path $log) | Out-Null
  $a = @('-m', "`"$(Get-LaiModelPath $r $Root)`"", '--alias', 'local', '--host', '127.0.0.1', '--port', "$script:LaiTestPort", '-c', "$([int][math]::Min(32768, $r.ctx))", '-np', '1', '--jinja', '--flash-attn', 'on', '--cache-type-k', 'q8_0', '--cache-type-v', 'q8_0', '-t', "$($set.threads)", '-ub', "$($set.ubatch)", '-b', "$([int][math]::Max(2048, $set.ubatch))")
  if ($r.mode -eq 'CPU only') { $a += '--gpu-layers', '0' } elseif ($set.fitTarget) { $a += '--fit-target', "$($set.fitTarget)" }
  if ($r.sampling) { $a += @($r.sampling -split '\s+' | Where-Object { $_ }) }
  $script:LaiTestProc = Start-Process (Join-Path $Root 'llama.cpp\llama-server.exe') -ArgumentList $a -WindowStyle Hidden -PassThru -RedirectStandardError $log -RedirectStandardOutput "$log.out"
  $null = $script:LaiTestProc.Handle; $sw = [Diagnostics.Stopwatch]::StartNew()
  while ($sw.Elapsed.TotalSeconds -lt 600) {
    Start-Sleep 1; if ($script:LaiTestProc.HasExited) { break }
    try { if ((Invoke-WebRequest "http://127.0.0.1:$script:LaiTestPort/health" -UseBasicParsing -TimeoutSec 2).StatusCode -eq 200) { return "http://127.0.0.1:$script:LaiTestPort" } } catch {}
  }
  Write-LaiLog "$($r.name) did not load. Last lines of the engine log:" 'WARN'; Write-LaiNative ((Get-Content $log -Tail 4 -ErrorAction SilentlyContinue) -join "`n"); Stop-LaiTestServer; return $null
}
function Stop-LaiTestServer { if ($script:LaiTestProc -and -not $script:LaiTestProc.HasExited) { Stop-Process -Id $script:LaiTestProc.Id -Force -ErrorAction SilentlyContinue; Start-Sleep 2 }; $script:LaiTestProc = $null }

function Invoke-LaiBench($r, [string]$Root, [string]$Url, [string]$Tag, $Body, [switch]$SpeedOnly, [switch]$Short, [string]$Set = '1', [int]$Minutes = 15, [scriptblock]$Restart) {
  $dir = Join-Path $Root 'results'; New-Item -ItemType Directory -Force $dir | Out-Null
  $out = Join-Path $dir "$($r.id)-$($r.quant)-$Tag.json"; Remove-Item $out -Force -ErrorAction SilentlyContinue
  $a = @((Join-Path $Root 'bin\kit-bench.js'), $Url, "$($r.id) $Tag", $out, '--time', "$Minutes")
  if ($Body) { $bf = Join-Path $dir 'body.json'; Save-LaiText $bf ($Body | ConvertTo-Json -Depth 8 -Compress); $a += '--body', $bf }
  if ($SpeedOnly) { $a += '--speed-only' }; if ($Short) { $a += '--short' }
  $env:HB_SET = $Set; & node @a | ForEach-Object { Write-LaiLog $_ }
  $j = $null; if (Test-Path $out) { $j = Get-Content $out -Raw | ConvertFrom-Json }
  for ($n = 1; $n -le 2 -and $j -and $j.crashed -and $Restart; $n++) {   # a crash costs only the question it happened in
    Copy-Item (Join-Path $Root 'logs\test-server.log') (Join-Path $Root "logs\crash-$($r.id)-$n.log") -Force -ErrorAction SilentlyContinue
    Write-LaiLog "The engine stopped (log: logs\crash-$($r.id)-$n.log). Starting it again and going on." 'WARN'
    if (-not (& $Restart)) { break }; & node @a '--resume' | ForEach-Object { Write-LaiLog $_ }; $j = Get-Content $out -Raw | ConvertFrom-Json
  }
  $env:HB_SET = ''
  if ($j -and -not $j.error) { return $j }
  return $null
}

# One number for the ranking: right answers count most, speed breaks near ties.
function Get-LaiTestScore($t, [string]$Priority) {
  if (-not $t -or -not $t.total) { return -1 }
  $w = 6; if ($Priority -eq 'quality') { $w = 2 } elseif ($Priority -eq 'speed') { $w = 14 }
  return [math]::Round(100 * $t.passed / $t.total + $w * [math]::Log([math]::Max(1.0, [math]::Min(80.0, $t.writeTps)) / 20, 2), 1)
}

function Install-LaiCandidate($r, $hw, [string]$Root) {
  if ($r.engine -eq 'polystrata') {
    Write-LaiLog "$($r.name): installing the PolyStrata engine and the model (about 36 GB) ..."
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:LaiKitRoot 'payload\polystrata\setup-polystrata.ps1') -Root $Root -NoActivate 2>&1 | Select-Object -Last 3 | ForEach-Object { Write-LaiLog "  $_" }
    return (Test-Path (Join-Path $Root 'config\polystrata-qwen4.json'))
  }
  return (Install-LaiModel (New-LaiPlan $r @{} $Root))
}

function Get-LaiDefaultSettings($r, $hw) { [pscustomobject]@{ threads = [int]$hw.threads; ubatch = $(if ($r.mode -eq 'CPU only' -or $hw.vramGB -lt 6) { 512 } else { 2048 }); fitTarget = 0; body = $null } }

# the installed model needs the same memory: it pauses while the tests run and comes back afterwards
function Suspend-LaiGate([string]$Root) {
  $t = Get-ScheduledTask -TaskName 'LocalAI Gate' -ErrorAction SilentlyContinue; if (-not $t) { return $false }
  Write-LaiLog 'Your installed local model pauses during the tests. Apps that use it will not get an answer until the tests end.' 'WARN'
  Stop-ScheduledTask -TaskName 'LocalAI Gate' -ErrorAction SilentlyContinue
  Get-CimInstance Win32_Process -Filter "Name='node.exe'" | Where-Object { $_.CommandLine -match 'llm-gate\.js' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
  Get-CimInstance Win32_Process -Filter "Name='python.exe' OR Name='strata-poly.exe' OR Name='llama-server.exe'" | Where-Object { $_.Name -eq 'strata-poly.exe' -or $_.CommandLine -match 'PolyStrata.*server\.py|--port 8090' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
  Start-Sleep 2; return $true
}
function Resume-LaiGate([bool]$Was) { if ($Was) { Start-ScheduledTask -TaskName 'LocalAI Gate' -ErrorAction SilentlyContinue } }

# download + test every candidate; returns the list sorted by test score
function Test-LaiModels($cands, $hw, [string]$Root, [string]$Priority) {
  $res = @(); $i = 0; $active = Join-Path $Root 'config\llm.json'; $keep = $null; if (Test-Path $active) { $keep = [IO.File]::ReadAllText($active) }
  foreach ($r in $cands) {
    $i++; Write-LaiLog "[TEST $i/$($cands.Count)] $($r.name) $($r.quant) ($($r.sizeGB) GB)" 'STEP'
    if (-not (Install-LaiCandidate $r $hw $Root)) { Write-LaiLog "$($r.name): download or setup failed, skipped" 'WARN'; continue }
    $set = Get-LaiDefaultSettings $r $hw; $url = Start-LaiTestServer $r $hw $Root $set; if (-not $url) { continue }
    $t = Invoke-LaiBench $r $Root $url 'test' $null -Restart { Start-LaiTestServer $r $hw $Root $set }; Stop-LaiTestServer; if ($r.engine -eq 'polystrata') { & (Join-Path $Root 'bin\stop-llm.ps1') | Out-Null }
    if ($t) { $res += [pscustomobject]@{ rec = $r; test = $t; settings = $set; score = (Get-LaiTestScore $t $Priority) } }
  }
  if ($keep) { Save-LaiText $active $keep }   # a test never changes the model that is in use
  return @($res | Sort-Object score -Descending)
}

function Format-LaiResults($res) {
  $res | ForEach-Object { [pscustomobject]@{ Model = "$($_.rec.name) $($_.rec.quant)"; Right = "$($_.test.passed)/$($_.test.total)"; 'Writes tok/s' = $_.test.writeTps; 'Reads tok/s' = $_.test.readTps; 'Sec per answer' = $_.test.avgSec; 'Size GB' = $_.rec.sizeGB; Note = $(if ($_.test.crashed) { 'engine crashed' } elseif ($_.test.stoppedEarly) { 'too slow, stopped early' } else { '' }); Score = $_.score } } | Format-Table -AutoSize | Out-String
}

# speed settings first, then how the model thinks. A change is kept only when it measures better.
function Optimize-LaiModel($best, $hw, [string]$Root, [string]$Priority) {
  $r = $best.rec; $s = $best.settings
  if ($r.engine -eq 'polystrata') { Write-LaiLog 'This engine comes with settings that were already tuned in tests (high thinking, temperature 0.6).' 'OK'; return $best }
  $speed = [double]$best.test.writeTps; $try = @()
  if ($r.mode -ne 'GPU') { foreach ($n in @([int]$hw.cores, [math]::Max(2, [int]($hw.threads * 1.5)), [math]::Max(2, [int]($hw.threads / 1.5))) | Select-Object -Unique) { if ($n -ne $s.threads) { $try += @{ threads = $n } } } }
  if ($r.mode -eq 'GPU + RAM') { $try += @{ fitTarget = 400 } }
  foreach ($c in $try) {
    $n = $s.PSObject.Copy(); foreach ($k in $c.Keys) { $n.$k = $c[$k] }; $txt = ($c.Keys | ForEach-Object { "$_=$($c[$_])" }) -join ' '
    Write-LaiLog "[SPEED] trying $txt" 'STEP'; $url = Start-LaiTestServer $r $hw $Root $n; if (-not $url) { continue }
    $t = Invoke-LaiBench $r $Root $url 'speed' $null -SpeedOnly; Stop-LaiTestServer
    if ($t -and $t.writeTps -gt $speed * 1.04) { Write-LaiLog "$txt is faster: $speed -> $($t.writeTps) tok/s, kept" 'OK'; $speed = $t.writeTps; $s = $n }
  }
  if ($r.reasoning) {
    $url = Start-LaiTestServer $r $hw $Root $s
    if ($url) {
      $modes = [ordered]@{ 'maker' = $null; 'think' = @{ temperature = 0.6; top_p = 0.95; top_k = 20; min_p = 0; chat_template_kwargs = @{ enable_thinking = $true; reasoning_effort = 'high' } }; 'direct' = @{ temperature = 0.6; top_p = 0.9; chat_template_kwargs = @{ enable_thinking = $false; reasoning_effort = 'none' } } }
      $pick = $null
      foreach ($k in $modes.Keys) {
        Write-LaiLog "[ANSWERS] mode: $(@{ maker = 'settings of the maker'; think = 'think, calmer sampling'; direct = 'answer without thinking' }[$k])" 'STEP'
        $t = Invoke-LaiBench $r $Root $url "mode-$k" $modes[$k] -Short -Set '2' -Minutes 8 -Restart { Start-LaiTestServer $r $hw $Root $s }; $sc = Get-LaiTestScore $t $Priority; if ($t) { $sc -= 4 * [math]::Log([math]::Max(4.0, $t.avgSec) / 20, 2) }   # waiting time counts a little
        if ($t -and (-not $pick -or $sc -gt $pick.sc + 1)) { $pick = @{ k = $k; sc = $sc; t = $t } }
      }
      Stop-LaiTestServer
      if ($pick) { $s.body = $modes[$pick.k]; $best | Add-Member modeResult "$($pick.k): $($pick.t.passed)/$($pick.t.total), $($pick.t.avgSec) s per answer" -Force; Write-LaiLog "Best answers with mode '$($pick.k)' ($($pick.t.passed) of $($pick.t.total))" 'OK' }
    }
  }
  $best.settings = $s; $best | Add-Member finalTps $speed -Force
  return $best
}
