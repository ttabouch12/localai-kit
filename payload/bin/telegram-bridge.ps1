<#
  telegram-bridge - chat with the local agent from your phone through your own Telegram bot.
  Only Telegram user IDs listed in config\telegram.json are answered; everyone else is ignored.
  Commands: /new (fresh conversation)  /status  /stop (stop the bridge)
  Photos/files you send are saved to workspace\inbox and passed to the agent.
  Files the agent saves to workspace\outbox are sent back to you.
  Normally started hidden at logon by the scheduled task "LocalAI Telegram Bridge" (telegram-setup creates it).
#>
$ErrorActionPreference = 'Continue'
. (Join-Path $PSScriptRoot 'lib\agent.ps1')
$Root = $script:LaiRoot
$cfg = Get-TelegramConfig
if (-not $cfg -or -not $cfg.token) { Write-Host 'Run telegram-setup first.'; exit 1 }
$api = "https://api.telegram.org/bot$($cfg.token)"
$allowed = @($cfg.allowed_user_ids | ForEach-Object { [string]$_ })
$stateFile = Join-Path $Root 'config\telegram-state.json'
$state = @{ offset = 0; sessions = @{} }
if (Test-Path $stateFile) {
  $s = Get-Content $stateFile -Raw | ConvertFrom-Json
  $state.offset = [int64]$s.offset
  if ($s.sessions) { foreach ($p in $s.sessions.PSObject.Properties) { $state.sessions[$p.Name] = $p.Value } }
}
function Save-State { [IO.File]::WriteAllText($stateFile, ($state | ConvertTo-Json -Depth 5), (New-Object Text.UTF8Encoding($false))) }
$inbox = Join-Path $Root 'workspace\inbox'; $outbox = Join-Path $Root 'workspace\outbox'; $sent = Join-Path $outbox 'sent'
New-Item -ItemType Directory -Force -Path $inbox, $outbox, $sent | Out-Null
$log = Join-Path $Root 'logs\telegram.log'
function Log($m) { Add-Content -Path $log -Value ("{0} {1}" -f (Get-Date -Format 's'), $m) }
Log 'bridge started'

function Save-TelegramFile($fileId, [string]$name) {
  try {
    $f = Invoke-RestMethod "$api/getFile?file_id=$fileId"
    $dest = Join-Path $inbox ((Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + $name)
    curl.exe -s -L -o $dest "https://api.telegram.org/file/bot$($cfg.token)/$($f.result.file_path)"
    return $dest
  } catch { return $null }
}

while ($true) {
  try { $u = Invoke-RestMethod "$api/getUpdates?timeout=50&offset=$($state.offset)" -TimeoutSec 70 }
  catch { Log "poll error: $($_.Exception.Message)"; Start-Sleep 10; continue }
  foreach ($up in $u.result) {
    $state.offset = [int64]$up.update_id + 1; Save-State
    $msg = $up.message; if (-not $msg) { continue }
    $from = [string]$msg.from.id; $chat = $msg.chat.id
    if ($allowed -notcontains $from) { Log "ignored user $from"; continue }
    $text = [string]$msg.text; if (-not $text) { $text = [string]$msg.caption }
    $files = @()
    if ($msg.photo) { $big = $msg.photo | Sort-Object file_size -Descending | Select-Object -First 1; $p = Save-TelegramFile $big.file_id 'photo.jpg'; if ($p) { $files += $p } }
    if ($msg.document) { $p = Save-TelegramFile $msg.document.file_id ($msg.document.file_name -replace '[^\w\.\-]', '_'); if ($p) { $files += $p } }
    if ($msg.voice) { Send-TelegramText 'Voice messages are not supported yet. Please type.' $chat; continue }

    if ($text -match '^/start') { Send-TelegramText "Connected to your local agent on $env:COMPUTERNAME. Send a task. /new = fresh chat, /status = model status." $chat; continue }
    if ($text -match '^/new') { $state.sessions.Remove([string]$chat); Save-State; Send-TelegramText 'New conversation.' $chat; continue }
    if ($text -match '^/status') { $st = (& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'llm-status.ps1') | Out-String); Send-TelegramText $st $chat; continue }
    if ($text -match '^/stop') { Send-TelegramText 'Bridge stopping. It restarts at next logon, or run telegram-bridge.' $chat; Log 'stop by user'; exit 0 }
    if (-not $text -and -not $files) { continue }
    $prompt = $text
    if ($files) { $prompt = ($prompt + "`n`n[The user sent these files from their phone: " + ($files -join ', ') + ". Read them as needed.]").Trim() }
    $prompt += "`n`n[Sent from Telegram. Keep the reply short; it is read on a phone. To send a file back, save it in __ROOT__\workspace\outbox\.]"

    Log "task from $from : $($text.Substring(0, [math]::Min(80, $text.Length)))"
    try { Invoke-RestMethod "$api/sendChatAction" -Method Post -Body @{ chat_id = $chat; action = 'typing' } | Out-Null } catch {}
    $before = @(Get-ChildItem $outbox -File | ForEach-Object { $_.FullName })
    $tick = { param($s) if ($s % 15 -lt 3) { try { Invoke-RestMethod "$api/sendChatAction" -Method Post -Body @{ chat_id = $chat; action = 'typing' } | Out-Null } catch {} } }
    $r = Invoke-LocalAgent -Prompt $prompt -SessionId $state.sessions[[string]$chat] -TimeoutSec 1200 -OnTick $tick
    if ($r.session_id) { $state.sessions[[string]$chat] = $r.session_id; Save-State }
    Send-TelegramText ($r.result + "`n`n($($r.seconds)s)") $chat
    Get-ChildItem $outbox -File | Where-Object { $before -notcontains $_.FullName } | ForEach-Object {
      Send-TelegramFile $_.FullName $chat
      Move-Item $_.FullName (Join-Path $sent $_.Name) -Force
    }
    Log "done in $($r.seconds)s ok=$($r.ok)"
  }
}
