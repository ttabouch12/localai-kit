# npu.ps1 start|stop : Qwen3 4B on the Intel AI Boost chip (OpenVINO Model Server, 127.0.0.1:8100). The gate calls this by itself.
param([string]$Action = 'start')
$root = Split-Path $PSScriptRoot -Parent; $d = "$root\ovms\ovms"
if ($Action -eq 'stop') { Get-Process ovms -EA 0 | Where-Object { $_.Path -like "$root\*" } | Stop-Process -Force; exit 0 }
if (Get-Process ovms -EA 0 | Where-Object { $_.Path -like "$root\*" }) { exit 0 }
$env:PATH = "$d;$d\python;$env:PATH"; if (Test-Path "$d\python") { $env:PYTHONHOME = "$d\python" }
Start-Process "$d\ovms.exe" -ArgumentList '--rest_port', '8100', '--rest_bind_address', '127.0.0.1', '--model_name', 'qwen3-4b-npu', '--model_path', "$root\models\Qwen3-4B-NPU", '--task', 'text_generation', '--target_device', 'NPU', '--max_prompt_len', '4096', '--cache_dir', "$root\ovms-cache" -WorkingDirectory $d -WindowStyle Hidden -RedirectStandardOutput "$root\logs\npu.log" -RedirectStandardError "$root\logs\npu.err"
