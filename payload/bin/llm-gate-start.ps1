# Start llm-gate hidden if it is not already running (used by the "LocalAI Gate" logon task).
$gate = Join-Path $PSScriptRoot 'llm-gate.js'
$running = Get-CimInstance Win32_Process -Filter "Name='node.exe'" | Where-Object { $_.CommandLine -like '*llm-gate.js*' }
if ($running) { exit 0 }
$node = (Get-Command node -ErrorAction SilentlyContinue).Source
if (-not $node) { $node = "$env:ProgramFiles\nodejs\node.exe" }
Start-Process -WindowStyle Hidden -FilePath $node -ArgumentList "`"$gate`""
