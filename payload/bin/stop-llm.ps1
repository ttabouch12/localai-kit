# Stop the local model server, whichever engine runs it (llama-server or PolyStrata). The gate stays up.
$ErrorActionPreference = 'SilentlyContinue'
$n = 0
# test servers of the kit run on port 8099 and are left alone
function Llama { Get-CimInstance Win32_Process -Filter "Name='llama-server.exe'" | Where-Object { $_.CommandLine -notmatch '--port 8099' } | ForEach-Object { Get-Process -Id $_.ProcessId } }
Get-CimInstance Win32_Process -Filter "Name='python.exe'" | Where-Object { $_.CommandLine -match 'PolyStrata.*server\.py' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force; $n++ }
@(Get-Process strata-poly) + @(Llama) | Where-Object { $_ } | ForEach-Object { Stop-Process -Id $_.Id -Force; $n++ }
for ($i = 0; $i -lt 20 -and ((Get-Process strata-poly) -or (Llama)); $i++) { Start-Sleep -Milliseconds 250 }
if ($n) { 'llm stopped' } else { 'llm not running' }
