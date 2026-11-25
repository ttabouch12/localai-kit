<#
  fix-openwork - make the local model visible in every OpenWork/OpenCode workspace.
  Merges the llamacpp provider and the MCP connectors into the GLOBAL OpenCode config
  (%USERPROFILE%\.config\opencode\opencode.json). Existing settings and providers are kept; a backup is written.
  Also checks that the model server answers.
#>
param([switch]$NoStart)
$ErrorActionPreference = 'Continue'
$Root = Split-Path $PSScriptRoot -Parent
$utf8 = New-Object Text.UTF8Encoding($false)
$src = Get-Content (Join-Path $Root 'workspace\opencode.json') -Raw | ConvertFrom-Json
$dir = Join-Path $env:USERPROFILE '.config\opencode'
$file = Join-Path $dir 'opencode.json'
New-Item -ItemType Directory -Force -Path $dir | Out-Null

if (-not $NoStart) {
Write-Host '=== Model server'
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'start-llm.ps1') -Background -IfNotRunning
try {
  $m = Invoke-RestMethod 'http://127.0.0.1:8089/v1/models' -TimeoutSec 5
  Write-Host ('  OK: ' + (($m.data | ForEach-Object { $_.id }) -join ', '))
} catch { Write-Host "  Model server not answering on 8089: $($_.Exception.Message)" -ForegroundColor Red }
}

Write-Host '=== Global OpenCode config'
$cfg = $null
if (Test-Path $file) {
  $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
  Copy-Item $file "$file.$stamp.bak" -Force
  Write-Host "  Backup: $file.$stamp.bak"
  try { $cfg = Get-Content $file -Raw | ConvertFrom-Json } catch {
    Write-Host '  Existing file is not plain JSON (comments?). Not touching it. Send it to Claude.' -ForegroundColor Red; exit 1
  }
}
if (-not $cfg) { $cfg = [pscustomobject]@{ '$schema' = 'https://opencode.ai/config.json' } }
function Set-Prop($obj, [string]$name, $value) {
  if ($obj.PSObject.Properties[$name]) { $obj.$name = $value } else { $obj | Add-Member -NotePropertyName $name -NotePropertyValue $value }
}
if (-not $cfg.provider) { Set-Prop $cfg 'provider' ([pscustomobject]@{}) }
Set-Prop $cfg.provider 'llamacpp' $src.provider.llamacpp
if (-not $cfg.mcp) { Set-Prop $cfg 'mcp' ([pscustomobject]@{}) }
foreach ($p in $src.mcp.PSObject.Properties) { Set-Prop $cfg.mcp $p.Name $p.Value }   # managed connectors: playwright, searxng, windows, context7
$prev = $cfg.model
Set-Prop $cfg 'model' $src.model
Set-Prop $cfg 'small_model' $src.model
if ($cfg.enabled_providers -and ($cfg.enabled_providers -notcontains 'llamacpp')) { $cfg.enabled_providers = @($cfg.enabled_providers) + 'llamacpp' }
if ($cfg.disabled_providers) { $cfg.disabled_providers = @($cfg.disabled_providers | Where-Object { $_ -ne 'llamacpp' }) }
[IO.File]::WriteAllText($file, ($cfg | ConvertTo-Json -Depth 20), $utf8)
Write-Host "  Wrote $file"
if ($prev -and $prev -ne $src.model) { Write-Host "  Default model changed from $prev to the local model." }
Write-Host ''
Write-Host 'Now: quit OpenWork fully (also from the tray), start it again with the LocalAI Cowork shortcut.'
