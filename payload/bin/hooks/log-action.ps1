# PostToolUse hook (async): one line per tool call in <LocalAI>\logs\actions.log
$ErrorActionPreference = 'SilentlyContinue'
[Console]::InputEncoding = [Text.Encoding]::UTF8
$Root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$j = [Console]::In.ReadToEnd() | ConvertFrom-Json
if (-not $j) { exit 0 }
$i = $j.tool_input
$what = $i.command; if (-not $what) { $what = $i.file_path }; if (-not $what) { $what = $i.url }; if (-not $what) { $what = $i.pattern }
if (-not $what) { $what = ($i | ConvertTo-Json -Compress -Depth 3) }
$what = ([string]$what -replace '\s+', ' ')
if ($what.Length -gt 400) { $what = $what.Substring(0, 400) + '...' }
$line = "{0} | {1} | {2}`r`n" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $j.tool_name, $what
$log = Join-Path $Root 'logs\actions.log'
[IO.File]::AppendAllText($log, $line, (New-Object Text.UTF8Encoding($false)))
exit 0
