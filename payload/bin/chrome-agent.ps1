# Open the agent-only Chrome profile so you can sign in to the sites the agent may use.
# Close this window before asking the agent to browse (one Chrome can use the profile at a time).
$Root = Split-Path $PSScriptRoot -Parent
$prof = Join-Path $Root 'chrome-agent'
$chrome = @("$env:ProgramFiles\Google\Chrome\Application\chrome.exe", "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe", "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $chrome) { Write-Host 'Chrome not found. Install it: winget install Google.Chrome'; exit 1 }
Start-Process $chrome -ArgumentList @("--user-data-dir=`"$prof`"", '--no-first-run', 'https://accounts.google.com')
Write-Host "Agent Chrome profile: $prof"
