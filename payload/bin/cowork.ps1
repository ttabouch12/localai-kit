# cowork - start the local model (if needed), then open OpenWork. Used by the "LocalAI Cowork" shortcut.
$Root = Split-Path $PSScriptRoot -Parent
$env:Path = (Join-Path $Root 'bin') + ';' + $env:Path
Add-Type -AssemblyName PresentationFramework
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'start-llm.ps1') -Background -IfNotRunning -Quiet
if ($LASTEXITCODE -ne 0) {
  [System.Windows.MessageBox]::Show("The local model failed to start.`nRun llm-serve in a terminal to see the error.", 'LocalAI Cowork', 'OK', 'Error') | Out-Null
  exit 1
}
$exe = $null
$cfg = Join-Path $Root 'config\openwork.json'
if (Test-Path $cfg) { $exe = (Get-Content $cfg -Raw | ConvertFrom-Json).exe }
if (-not $exe -or -not (Test-Path $exe)) {
  [System.Windows.MessageBox]::Show("OpenWork not found. Open "LocalAI Kit" and install the desktop app component.", 'LocalAI Cowork', 'OK', 'Error') | Out-Null
  exit 1
}
Start-Process -FilePath $exe -WorkingDirectory (Join-Path $Root 'workspace')
