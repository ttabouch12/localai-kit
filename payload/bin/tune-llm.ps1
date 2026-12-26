<#
  Find the fastest GPU/CPU split for this laptop and save it to config\llm.json.
  Pass 1: --n-cpu-moe (how many layers keep their experts in RAM). Lower = more on GPU.
          Stops when the model no longer fits or gets slower (VRAM spilling to shared memory).
  Pass 2: CPU threads at the best split.
  Measures real llama-server speed with the full 128K context allocated.
  Shows live progress: model load time, prompt tokens processed, tokens generated.
#>
param(
  [int[]]$MoeCandidates = @(40, 34, 30, 27, 24, 21, 18, 15, 12),
  [int[]]$ThreadCandidates = @(6, 8, 10),
  [int]$PromptRepeats = 60,
  [int]$GenTokens = 128
)
$ErrorActionPreference = 'Continue'
$Root = Split-Path $PSScriptRoot -Parent
$cfgPath = Join-Path $Root 'config\llm.json'
$cfg = Get-Content $cfgPath -Raw | ConvertFrom-Json
$port = [int]$cfg.port; if ($cfg.serverPort) { $port = [int]$cfg.serverPort }
$start = Join-Path $PSScriptRoot 'start-llm.ps1'
$prompt = ('Write a PowerShell function that lists running Docker containers and their ports. ' * $PromptRepeats)
$script:total = $MoeCandidates.Count + $ThreadCandidates.Count - 1
$script:run = 0
$overall = [Diagnostics.Stopwatch]::StartNew()

function Status([string]$t) {
  $line = ("  [run {0}/{1} max | total {2:mm\:ss}] {3}" -f $script:run, $script:total, $overall.Elapsed, $t)
  if ($line.Length -gt 110) { $line = $line.Substring(0, 110) }
  Write-Host -NoNewline ("`r" + $line.PadRight(110))
}
function Done([string]$t) { Status $t; Write-Host '' }
if ((Get-Content 'C:\LocalAI\config\llm.json' -Raw | ConvertFrom-Json).engine -eq 'polystrata') { Write-Host 'The active model runs on PolyStrata, which tunes itself. Use: llm-use qwen36max, then tune-llm.'; exit 0 }
function Stop-Llm { Get-Process llama-server -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep 2 }

function Start-ForTest([int]$n, [int]$t, [string]$label) {
  Stop-Llm
  # No pipe and no -Wait: both would wait on llama-server (a child) and hang forever.
  $sp = Start-Process powershell -PassThru -WindowStyle Hidden -ArgumentList @(
    '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$start`"", '-Background', '-Quiet',
    '-NCpuMoe', "$n", '-Threads', "$t", '-TimeoutSec', '300')
  $null = $sp.Handle
  $sw = [Diagnostics.Stopwatch]::StartNew()
  while (-not $sp.HasExited) {
    $ram = ''
    $p = Get-Process llama-server -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($p) { $ram = ('  RAM {0:N1} GB' -f ($p.WorkingSet64 / 1GB)) }
    Status ("$label loading model {0}s$ram" -f [int]$sw.Elapsed.TotalSeconds)
    Start-Sleep -Milliseconds 1000
  }
  return ($sp.ExitCode -eq 0)
}

function Invoke-Bench([string]$label) {
  $req = [Net.HttpWebRequest]::Create("http://127.0.0.1:$port/completion")
  $req.Method = 'POST'; $req.ContentType = 'application/json'; $req.Proxy = $null
  $req.Timeout = 900000; $req.ReadWriteTimeout = 900000
  $body = @{ prompt = $prompt; n_predict = $GenTokens; cache_prompt = $false; stream = $true; return_progress = $true; temperature = 0.6; ignore_eos = $true; presence_penalty = 0; repeat_penalty = 1.0 } | ConvertTo-Json
  $bytes = [Text.Encoding]::UTF8.GetBytes($body); $req.ContentLength = $bytes.Length
  Status "$label sending prompt..."
  $rs = $req.GetRequestStream(); $rs.Write($bytes, 0, $bytes.Length); $rs.Close()
  $resp = $req.GetResponse()
  $rd = New-Object IO.StreamReader($resp.GetResponseStream())
  $sw = [Diagnostics.Stopwatch]::StartNew(); $gen = 0; $timings = $null
  try {
    while (-not $rd.EndOfStream) {
      $line = $rd.ReadLine()
      if (-not $line -or -not $line.StartsWith('data: ')) { continue }
      $j = $line.Substring(6) | ConvertFrom-Json
      if ($j.timings) { $timings = $j.timings }
      if ($j.prompt_progress) {
        $pp = $j.prompt_progress
        $pct = [int](100 * $pp.processed / [math]::Max(1, $pp.total))
        Status ("$label prompt {0}/{1} tokens ({2}%) {3}s" -f $pp.processed, $pp.total, $pct, [int]$sw.Elapsed.TotalSeconds)
      } elseif ($j.content) {
        $gen++
        if ($gen % 4 -eq 0) { Status ("$label generating {0}/{1} tokens {2}s" -f $gen, $GenTokens, [int]$sw.Elapsed.TotalSeconds) }
      }
      if ($j.stop) { break }
    }
  } finally { $rd.Close(); $resp.Close() }
  return $timings
}

function Measure-Run([int]$n, [int]$t) {
  $script:run++
  $label = "n-cpu-moe $n, threads ${t}:"
  if (-not (Start-ForTest $n $t $label)) { Done "$label does not fit (model failed to load)"; Stop-Llm; return $null }
  try {
    $tm = Invoke-Bench $label
    if (-not $tm) { Done "$label no timing data"; return $null }
    $m = [pscustomobject]@{ n = $n; t = $t; pp = [math]::Round($tm.prompt_per_second, 1); tg = [math]::Round($tm.predicted_per_second, 1) }
    Done "$label prompt $($m.pp) tok/s, generate $($m.tg) tok/s"
    return $m
  } catch { Done "$label request failed: $($_.Exception.Message)"; return $null }
  finally { Stop-Llm }
}

Write-Host "Tuning. Each run: load model (~20s), process ~$($PromptRepeats * 15) prompt tokens, generate $GenTokens tokens."
Write-Host 'Pass 1: expert offload split (stops early once VRAM is full)'
$res = @()
foreach ($n in $MoeCandidates) {
  $m = Measure-Run $n ([int]$cfg.threads)
  if (-not $m) { break }
  $res += $m
  if ($res.Count -ge 2 -and $m.tg -lt ($res[-2].tg * 0.9)) { Write-Host '  slower than previous: VRAM is full, stopping pass 1'; break }
}
if (-not $res) { Write-Host 'No setting worked. Check logs\llama-server.log' -ForegroundColor Red; exit 1 }
$bestTg = ($res | Measure-Object tg -Maximum).Maximum
# within 3% of best, prefer the higher n (more VRAM headroom for long contexts and other apps)
$best = $res | Where-Object { $_.tg -ge $bestTg * 0.97 } | Sort-Object n -Descending | Select-Object -First 1
Write-Host "  best split: n-cpu-moe $($best.n)"

Write-Host 'Pass 2: CPU threads'
$script:total = $script:run + ($ThreadCandidates | Where-Object { $_ -ne $best.t }).Count
$tres = @($best)
foreach ($t in $ThreadCandidates) {
  if ($t -eq $best.t) { continue }
  $m = Measure-Run $best.n $t
  if ($m) { $tres += $m }
}
$final = $tres | Sort-Object tg -Descending | Select-Object -First 1
if (-not $final -or $final.tg -le 0) { Write-Host ''; Write-Host 'No valid generation speed measured: config left unchanged.' -ForegroundColor Yellow; exit 1 }

$cfg.ncmoe = $final.n; $cfg.threads = $final.t; $cfg.tuned = $true
[IO.File]::WriteAllText($cfgPath, ($cfg | ConvertTo-Json), (New-Object Text.UTF8Encoding($false)))
Write-Host ''
Write-Host ("Saved: n-cpu-moe {0}, threads {1}  ->  ~{2} tok/s generate, ~{3} tok/s prompt  (took {4:mm\:ss})" -f $final.n, $final.t, $final.tg, $final.pp, $overall.Elapsed) -ForegroundColor Green
