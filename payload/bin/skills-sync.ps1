# Copy LocalAI skills (claude-home\skills) to OpenCode's global skills folder and the OpenWork workspace.
$Root = Split-Path $PSScriptRoot -Parent
$s = Join-Path $Root 'claude-home\skills'
$dests = @((Join-Path $env:USERPROFILE '.config\opencode\skills'), (Join-Path $Root 'workspace\.opencode\skills'))
foreach ($d in $dests) {
  New-Item -ItemType Directory -Force -Path $d | Out-Null
  Copy-Item (Join-Path $s '*') $d -Recurse -Force
  Write-Host "Synced skills to $d"
}
