# npu-test.ps1 -Dir <model folder> -Label <x> [-Mode think|steps] [-Plugin <OpenVINO json>] : loads one OpenVINO model on the Intel NPU (port 8100), runs npu-bench.js, prints start time and RAM.
param([Parameter(Mandatory)][string]$Dir, [Parameter(Mandatory)][string]$Label, [string]$Mode = '', [string]$Plugin = '')
$root = Split-Path $PSScriptRoot -Parent; $d = "$root\ovms\ovms"; & "$root\bin\npu.ps1" stop; Start-Sleep 2
$oldPath = $env:PATH; $oldHome = $env:PYTHONHOME; $env:PATH = "$d;$d\python;$env:PATH"; if (Test-Path "$d\python") { $env:PYTHONHOME = "$d\python" }
$env:NB_MODE = $Mode; $x = @(); if ($Plugin) { $x = '--plugin_config', ('"' + $Plugin.Replace('"', '\"') + '"') }
$free0 = (Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory; $sw = [Diagnostics.Stopwatch]::StartNew()
$p = Start-Process "$d\ovms.exe" -ArgumentList (@('--rest_port', '8100', '--rest_bind_address', '127.0.0.1', '--model_name', $Label, '--model_path', $Dir, '--task', 'text_generation', '--target_device', 'NPU', '--max_prompt_len', '4096', '--cache_dir', "$root\ovms-cache") + $x) -WorkingDirectory $d -WindowStyle Hidden -PassThru -RedirectStandardOutput "$root\logs\npu-$Label.log" -RedirectStandardError "$root\logs\npu-$Label.err"
try {
  $up = $false; while (-not $up -and -not $p.HasExited -and $sw.Elapsed.TotalSeconds -lt 420) { Start-Sleep 2; try { $up = @((Invoke-RestMethod http://127.0.0.1:8100/v3/models -TimeoutSec 3).data.id) -contains $Label } catch {} }
  if (-not $up) { "LOAD FAILED $Label after $([int]$sw.Elapsed.TotalSeconds) s"; Get-Content "$root\logs\npu-$Label.log" -Tail 8; return }
  "$Label loaded in $([int]$sw.Elapsed.TotalSeconds) s"
  node "$root\bin\npu-bench.js" $Label $Label "$root\logs\npu-bench.jsonl"
  "$Label RAM used: {0:N1} GB" -f (($free0 - (Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory) / 1MB)
} finally { Stop-Process -Id $p.Id -Force -EA 0; $env:PATH = $oldPath; $env:PYTHONHOME = $oldHome; $env:NB_MODE = '' }
