<#
  Start llama-server with the tuned settings in config\llm.json.
  -Background      run hidden, wait until the model is loaded
  -IfNotRunning    do nothing when the server already answers
  -Vision          load the vision projector (uses ~0.9 GB more VRAM)
  -NCpuMoe/-Threads/-Ctx/-UBatch override config (used by tune-llm)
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
if (Get-Process llama-server -ErrorAction SilentlyContinue) {
  if ($IfNotRunning) {
    # still loading: wait for it
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt $TimeoutSec) { if (Test-Up) { exit 0 }; Start-Sleep 2 }
    Write-Host 'llama-server is running but not healthy. Run llm-stop, then retry.'; exit 1
  }
  Get-Process llama-server | Stop-Process -Force; Start-Sleep 2
}

if ($NCpuMoe -lt 0) { $NCpuMoe = [int]$cfg.ncmoe }
if ($Threads -lt 0) { $Threads = [int]$cfg.threads }
if ($Ctx -lt 0) { $Ctx = [int]$cfg.ctx }
if ($UBatch -lt 0) { $UBatch = [int]$cfg.ubatch }

function Q([string]$s) { if ($s -match '\s') { '"' + $s + '"' } else { $s } }
$gpuLayers = '99'; if ($null -ne $cfg.gpuLayers) { $gpuLayers = "$($cfg.gpuLayers)" }
$a = @('-m', (Q $cfg.model), '--alias', $cfg.alias, '--host', '127.0.0.1', '--port', "$port")
if ($cfg.moe -ne $false -and $gpuLayers -ne '0') {
  # MoE: all layers on GPU, expert weights of the first N layers kept in RAM (tuned by tune-llm)
  $a += @('--gpu-layers', $gpuLayers, '--n-cpu-moe', "$NCpuMoe")
} elseif ($gpuLayers -eq '0') {
  $a += @('--gpu-layers', '0')
} else {
  # Dense: let llama.cpp fit as many layers as the GPU holds
  $a += @('--fit', 'on')
}
$a += @(
  '-c', "$Ctx", '-np', '1',
  '--flash-attn', 'on', '--cache-type-k', 'q8_0', '--cache-type-v', 'q8_0',
  '-t', "$Threads", '-tb', "$($cfg.batchThreads)",
  '-b', "$UBatch", '-ub', "$UBatch",
  '--load-mode', 'none'
)
$samp = @('--temp', '0.6', '--top-p', '0.95', '--top-k', '20', '--min-p', '0')
if ($cfg.sampling) { $samp = @("$($cfg.sampling)" -split '\s+' | Where-Object { $_ }) }
$a += $samp
if ($cfg.extraArgs) { $a += @("$($cfg.extraArgs)" -split '\s+' | Where-Object { $_ }) }
if (($Vision -or $cfg.vision) -and (Test-Path $cfg.mmproj)) { $a += @('--mmproj', (Q $cfg.mmproj)) }

$logDir = Join-Path $Root 'logs'
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$out = Join-Path $logDir 'llama-server.out.log'
$err = Join-Path $logDir 'llama-server.log'

if (-not $Background) {
  Write-Host "llama-server $($a -join ' ')"
  & $cfg.server @a
  exit $LASTEXITCODE
}

$p = Start-Process -FilePath $cfg.server -ArgumentList $a -WindowStyle Hidden -PassThru `
  -RedirectStandardOutput $out -RedirectStandardError $err
if (-not $Quiet) { Write-Host "Loading $($cfg.alias) (moe=$($cfg.moe) ncmoe=$NCpuMoe threads=$Threads ctx=$Ctx) ..." }
$sw = [Diagnostics.Stopwatch]::StartNew()
while ($sw.Elapsed.TotalSeconds -lt $TimeoutSec) {
  if ($p.HasExited) {
    if (-not $Quiet) { Write-Host "llama-server exited (code $($p.ExitCode)). Last log lines:"; Get-Content $err -Tail 15 }
    exit 2
  }
  if (Test-Up) { if (-not $Quiet) { Write-Host "Ready on http://127.0.0.1:$port ($([int]$sw.Elapsed.TotalSeconds)s)" }; exit 0 }
  Start-Sleep 2
}
if (-not $Quiet) { Write-Host 'Timed out waiting for the model to load. See logs\llama-server.log' }
exit 3
