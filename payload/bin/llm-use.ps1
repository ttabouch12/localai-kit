<#
  llm-use              list model profiles (* = active)
  llm-use <profile>    switch the default model for Pi, OpenWork and claude-local
                       (stops the model server; the gate loads the new model on the next request)
  llm-use <profile> -Start   switch and load it now
#>
param([string]$Name, [switch]$Start)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\models.ps1')
$cur = Read-JsonFile $LlmJson
if (-not $Name) {
  foreach ($f in Get-ChildItem $ProfDir -Filter *.json) {
    $p = Read-JsonFile $f.FullName
    $mark = ' '; if ($cur -and $cur.profile -eq $p.profile) { $mark = '*' }
    $ok = ''; if (-not (Test-Path $p.model)) { $ok = '  (model file missing)' }
    Write-Host ("{0} {1,-10} {2}  ctx {3}{4}" -f $mark, $p.profile, $p.name, $p.ctx, $ok)
  }
  exit 0
}
Use-Profile $Name
Write-Host "Default model is now $Name. Pi, OpenWork and claude-local use it." -ForegroundColor Green
if ($Start) { & (Join-Path $PSScriptRoot 'start-llm.ps1') -Background -IfNotRunning; exit $LASTEXITCODE }
