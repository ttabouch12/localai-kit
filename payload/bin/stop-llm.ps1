# Stop the local model server, whichever engine runs it (llama-server or PolyStrata). The gate stays up.
$ErrorActionPreference = 'SilentlyContinue'
$n = 0
Get-CimInstance Win32_Process -Filter "Name='python.exe'" | Where-Object { $_.CommandLine -match 'PolyStrata.*server\.py' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force; $n++ }
Get-Process strata-poly, llama-server | ForEach-Object { Stop-Process -Id $_.Id -Force; $n++ }
for ($i = 0; $i -lt 20 -and (Get-Process strata-poly, llama-server); $i++) { Start-Sleep -Milliseconds 250 }
if ($n) { 'llm stopped' } else { 'llm not running' }
