# Shared helper: run one request through the local agent (Claude Code headless on the local model).
# Dot-source it:  . "$PSScriptRoot\lib\agent.ps1"
# Invoke-LocalAgent -Prompt "..." [-SessionId <id>] [-TimeoutSec 900] [-OnTick { ... }]
# Returns [pscustomobject]@{ ok; result; session_id; seconds; timed_out }

$script:LaiRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
if ((Split-Path $PSScriptRoot -Leaf) -ne 'lib') { $script:LaiRoot = Split-Path $PSScriptRoot -Parent }

function Start-LocalModel {
  & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:LaiRoot 'bin\start-llm.ps1') -Background -IfNotRunning -Quiet
  return ($LASTEXITCODE -eq 0)
}

function Invoke-LocalAgent {
  param(
    [Parameter(Mandatory = $true)][string]$Prompt,
    [string]$SessionId,
    [int]$TimeoutSec = 900,
    [int]$MaxTurns = 40,
    [scriptblock]$OnTick
  )
  $root = $script:LaiRoot
  if (-not (Start-LocalModel)) { return [pscustomobject]@{ ok = $false; result = 'Local model failed to start (run llm-serve to see why).'; session_id = $SessionId; seconds = 0; timed_out = $false } }
  $claude = (Get-Command claude -ErrorAction SilentlyContinue).Source
  if (-not $claude) { $c = Join-Path $env:USERPROFILE '.local\bin\claude.exe'; if (Test-Path $c) { $claude = $c } }
  if (-not $claude) { return [pscustomobject]@{ ok = $false; result = 'claude not found'; session_id = $SessionId; seconds = 0; timed_out = $false } }

  $env:CLAUDE_CONFIG_DIR = Join-Path $root 'claude-home'
  $env:ANTHROPIC_BASE_URL = 'http://127.0.0.1:8089'
  $env:ANTHROPIC_AUTH_TOKEN = 'local'
  $env:ANTHROPIC_API_KEY = ''
  $env:Path = (Join-Path $root 'bin') + ';' + $env:Path

  $tmp = Join-Path $root 'logs\runs'
  New-Item -ItemType Directory -Force -Path $tmp | Out-Null
  $id = [guid]::NewGuid().ToString('N').Substring(0, 8)
  $pf = Join-Path $tmp "$id.prompt.txt"; $of = Join-Path $tmp "$id.out.json"; $ef = Join-Path $tmp "$id.err.txt"
  [IO.File]::WriteAllText($pf, $Prompt, (New-Object Text.UTF8Encoding($false)))
  $cargs = @('-p', '--output-format', 'json', '--max-turns', "$MaxTurns")
  if ($SessionId) { $cargs += @('--resume', $SessionId) }
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $p = Start-Process -FilePath $claude -ArgumentList $cargs -WorkingDirectory (Join-Path $root 'workspace') `
    -RedirectStandardInput $pf -RedirectStandardOutput $of -RedirectStandardError $ef -WindowStyle Hidden -PassThru
  $null = $p.Handle
  while (-not $p.HasExited -and $sw.Elapsed.TotalSeconds -lt $TimeoutSec) {
    if ($OnTick) { & $OnTick ([int]$sw.Elapsed.TotalSeconds) }
    Start-Sleep 3
  }
  $timedOut = -not $p.HasExited
  if ($timedOut) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
  $result = ''; $sid = $SessionId; $ok = $false
  try {
    $j = Get-Content $of -Raw | ConvertFrom-Json
    $result = [string]$j.result; if ($j.session_id) { $sid = $j.session_id }; $ok = -not [bool]$j.is_error
  } catch {
    $result = ((Get-Content $of -Raw -ErrorAction SilentlyContinue) + "`n" + (Get-Content $ef -Raw -ErrorAction SilentlyContinue)).Trim()
  }
  if ($timedOut) { $result = "Timed out after $TimeoutSec s. Partial work may be done. $result" }
  if (-not $result) { $result = '(no answer)' }
  return [pscustomobject]@{ ok = $ok; result = $result; session_id = $sid; seconds = [int]$sw.Elapsed.TotalSeconds; timed_out = $timedOut }
}

function Get-TelegramConfig {
  $f = Join-Path $script:LaiRoot 'config\telegram.json'
  if (Test-Path $f) { return (Get-Content $f -Raw | ConvertFrom-Json) }
  return $null
}

function Send-TelegramText([string]$Text, $ChatId) {
  $t = Get-TelegramConfig; if (-not $t) { return }
  if (-not $ChatId) { $ChatId = $t.notify_chat_id }; if (-not $ChatId) { return }
  if (-not $Text) { $Text = '(empty)' }
  for ($i = 0; $i -lt $Text.Length; $i += 3900) {
    $chunk = $Text.Substring($i, [math]::Min(3900, $Text.Length - $i))
    $body = @{ chat_id = $ChatId; text = $chunk } | ConvertTo-Json
    try { Invoke-RestMethod "https://api.telegram.org/bot$($t.token)/sendMessage" -Method Post -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($body)) | Out-Null } catch {}
  }
}

function Send-TelegramFile([string]$Path, $ChatId) {
  $t = Get-TelegramConfig; if (-not $t) { return }
  if (-not $ChatId) { $ChatId = $t.notify_chat_id }; if (-not $ChatId) { return }
  $isPhoto = $Path -match '(?i)\.(png|jpe?g|webp)$'
  $method = 'sendDocument'; $field = 'document'; if ($isPhoto) { $method = 'sendPhoto'; $field = 'photo' }
  curl.exe -s -o NUL -F "chat_id=$ChatId" -F "$field=@$Path" "https://api.telegram.org/bot$($t.token)/$method"
}
