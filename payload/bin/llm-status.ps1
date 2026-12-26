$Root = Split-Path $PSScriptRoot -Parent
$c = Get-Content (Join-Path $Root 'config\llm.json') -Raw | ConvertFrom-Json
try { $g = Invoke-RestMethod "http://127.0.0.1:$($c.port)/gate/status" -TimeoutSec 2; Write-Host "gate: UP on $($c.port), model running: $($g.modelUp), idle $($g.idleSeconds)s (auto-stop after $($g.idleMinutes) min)" } catch { Write-Host 'gate: DOWN (start: llm-gate-start, or log off/on)' }
$sp = $c.port; if ($c.serverPort) { $sp = $c.serverPort }
try { Invoke-RestMethod "http://127.0.0.1:$sp/health" -TimeoutSec 2 | Out-Null; Write-Host "model: UP on $sp  ncmoe=$($c.ncmoe) threads=$($c.threads) ctx=$($c.ctx) vision=$($c.vision) tuned=$($c.tuned)" } catch { Write-Host 'model: sleeping (wakes on the first request)' }
$p = Get-Process llama-server, strata-poly -ErrorAction SilentlyContinue
if ($p) { Write-Host ("model server RAM: {0:N1} GB" -f (($p | Measure-Object WorkingSet64 -Sum).Sum / 1GB)) }
if (Get-Command nvidia-smi -ErrorAction SilentlyContinue) { nvidia-smi --query-gpu=name,memory.used,memory.total,utilization.gpu,temperature.gpu --format=csv,noheader }
