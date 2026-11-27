<#
  install-claude-bridge - connect Claude (desktop app + Claude Code) to the local LLM,
  so Claude hands heavy reading, long command output and chores to the local model.
  Adds the "localai" MCP server (bin\localai-mcp.js) and a delegation guide.
  Rerun any time; it only merges its own entries.
#>
$ErrorActionPreference = 'Continue'
$Bin = $PSScriptRoot
$Root = Split-Path $Bin -Parent
$Js = Join-Path $Bin 'localai-mcp.js'
function Ok([string]$t) { Write-Host "   OK  $t" -ForegroundColor Green }
function Warn([string]$t) { Write-Host "   !!  $t" -ForegroundColor Yellow }
$utf8 = New-Object Text.UTF8Encoding($false)
$env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
$node = (Get-Command node -ErrorAction SilentlyContinue).Source
if (-not $node) { Warn 'node not found'; exit 1 }

Write-Host '== 1/4 Self-test the bridge' -ForegroundColor Cyan
$req = @(
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}',
  '{"jsonrpc":"2.0","id":2,"method":"tools/list"}',
  '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"local_status","arguments":{}}}'
) -join "`n"
$tmpIn = Join-Path $env:TEMP 'localai-mcp-test.in'; $tmpOut = Join-Path $env:TEMP 'localai-mcp-test.out'
[IO.File]::WriteAllText($tmpIn, $req + "`n", $utf8)
$p = Start-Process $node -ArgumentList "`"$Js`"" -RedirectStandardInput $tmpIn -RedirectStandardOutput $tmpOut -WindowStyle Hidden -PassThru
$null = $p.Handle; $null = $p.WaitForExit(20000)
$o = Get-Content $tmpOut -Raw
if ($o -match 'local_agent' -and $o -match 'handled locally') { Ok 'bridge answers (4 tools)' } else { Warn "unexpected output: $o" }

Write-Host '== 2/4 Claude desktop app' -ForegroundColor Cyan
$cfgs = @(Join-Path $env:APPDATA 'Claude\claude_desktop_config.json')
Get-ChildItem (Join-Path $env:LOCALAPPDATA 'Packages') -Directory -Filter 'Claude_*' -ErrorAction SilentlyContinue | ForEach-Object {
  $cfgs += (Join-Path $_.FullName 'LocalCache\Roaming\Claude\claude_desktop_config.json')
}
$did = 0
foreach ($f in $cfgs) {
  $dir = Split-Path $f -Parent
  if (-not (Test-Path $dir)) { continue }
  $j = $null
  if (Test-Path $f) {
    Copy-Item $f "$f.bak" -Force
    try { $j = ([IO.File]::ReadAllText($f).TrimStart([char]0xFEFF)) | ConvertFrom-Json } catch { Warn "cannot parse $f (left unchanged)"; continue }
  }
  if (-not $j) { $j = New-Object psobject }
  if (-not $j.PSObject.Properties['mcpServers']) { $j | Add-Member -NotePropertyName mcpServers -NotePropertyValue (New-Object psobject) }
  $entry = [ordered]@{ command = $node; args = @($Js); env = [ordered]@{ LOCALAI_URL = 'http://127.0.0.1:8089' } }
  if ($j.mcpServers.PSObject.Properties['localai']) { $j.mcpServers.localai = $entry } else { $j.mcpServers | Add-Member -NotePropertyName localai -NotePropertyValue $entry }
  [IO.File]::WriteAllText($f, ($j | ConvertTo-Json -Depth 30), $utf8)
  Ok "added to $f"; $did++
}
if (-not $did) { Warn 'Claude desktop config folder not found. Open the Claude desktop app once, then rerun.' }

Write-Host '== 3/4 Claude Code (your account, not claude-local)' -ForegroundColor Cyan
$claude = (Get-Command claude -ErrorAction SilentlyContinue).Source
if ($claude) {
  $saved = $env:CLAUDE_CONFIG_DIR; Remove-Item Env:CLAUDE_CONFIG_DIR -ErrorAction SilentlyContinue
  & $claude mcp remove localai -s user 2>$null | Out-Null
  & $claude mcp add localai -s user -- $node $Js
  if ($LASTEXITCODE -eq 0) { Ok 'claude mcp: localai (user scope)' } else { Warn "claude mcp add exit $LASTEXITCODE" }
  $md = Join-Path $env:USERPROFILE '.claude\CLAUDE.md'
  New-Item -ItemType Directory -Force -Path (Split-Path $md -Parent) | Out-Null
  $block = [IO.File]::ReadAllText((Join-Path $Root 'config\claude-offload.md'))
  $old = ''; if (Test-Path $md) { $old = [IO.File]::ReadAllText($md) }
  $old = [regex]::Replace($old, '(?s)\r?\n?<!-- localai-offload:start -->.*?<!-- localai-offload:end -->\r?\n?', '')
  [IO.File]::WriteAllText($md, ($old.TrimEnd() + "`r`n`r`n" + $block.Trim() + "`r`n").TrimStart(), $utf8)
  Ok "delegation guide in $md"
  if ($saved) { $env:CLAUDE_CONFIG_DIR = $saved }
} else { Warn 'Claude Code not found: skipped' }

Write-Host '== 4/4 Keep the local server ready' -ForegroundColor Cyan
$t = Get-ScheduledTask -TaskName 'LocalAI Gate' -ErrorAction SilentlyContinue
if ($t) { Ok "gate task present (state $($t.State)): model loads on the first call, sleeps after idle" } else { Warn 'LocalAI Gate task missing: run install-seamless' }

Write-Host ''
Write-Host 'Done. Fully quit the Claude desktop app (tray icon > Quit) and open it again.' -ForegroundColor Green
Write-Host 'Then in Claude: Settings > Connectors (or the tools menu) shows "localai". Set its tools to "Always allow".'
