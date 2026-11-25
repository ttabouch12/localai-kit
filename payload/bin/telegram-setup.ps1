<#
  telegram-setup - connect your own Telegram bot to the local agent.
  1. In Telegram, open @BotFather, send /newbot, follow the steps, copy the token.
  2. Run telegram-setup and paste the token when asked (it is stored only in __ROOT__\config\telegram.json).
  3. Send any message to your new bot when told to. Your user ID is saved as the only allowed user.
  Creates a scheduled task that starts the bridge hidden at every logon, and starts it now.
#>
$ErrorActionPreference = 'Continue'
$Root = Split-Path $PSScriptRoot -Parent
$f = Join-Path $Root 'config\telegram.json'
$sec = Read-Host 'Paste your bot token from @BotFather' -AsSecureString
$token = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec))
try { $me = Invoke-RestMethod "https://api.telegram.org/bot$token/getMe" } catch { Write-Host 'Token rejected by Telegram.' -ForegroundColor Red; exit 1 }
Write-Host "Bot: @$($me.result.username)"
try { Invoke-RestMethod "https://api.telegram.org/bot$token/deleteWebhook" | Out-Null } catch {}
Write-Host "Now open Telegram, find @$($me.result.username) and send it: hello"
$uid = $null; $chat = $null; $off = 0
for ($i = 0; $i -lt 40 -and -not $uid; $i++) {
  $u = Invoke-RestMethod "https://api.telegram.org/bot$token/getUpdates?timeout=5&offset=$off" -TimeoutSec 15
  foreach ($x in $u.result) { $off = $x.update_id + 1; if ($x.message) { $uid = $x.message.from.id; $chat = $x.message.chat.id; $name = $x.message.from.first_name } }
}
if (-not $uid) { Write-Host 'No message received in time. Run telegram-setup again.' -ForegroundColor Red; exit 1 }
Invoke-RestMethod "https://api.telegram.org/bot$token/getUpdates?offset=$off" | Out-Null
$cfg = [ordered]@{ token = $token; allowed_user_ids = @($uid); notify_chat_id = $chat }
[IO.File]::WriteAllText($f, ($cfg | ConvertTo-Json), (New-Object Text.UTF8Encoding($false)))
icacls $f /inheritance:r /grant:r "$($env:USERNAME):(R,W)" | Out-Null
Write-Host "Allowed user: $name ($uid). Saved $f (readable only by you)."

$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$Root\bin\telegram-bridge.ps1`""
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
Register-ScheduledTask -TaskName 'LocalAI Telegram Bridge' -Action $action -Trigger $trigger -Settings $settings -Force | Out-Null
Start-ScheduledTask -TaskName 'LocalAI Telegram Bridge'
Invoke-RestMethod "https://api.telegram.org/bot$token/sendMessage" -Method Post -Body @{ chat_id = $chat; text = "Bridge is running on $env:COMPUTERNAME. Send me a task." } | Out-Null
Write-Host 'Bridge running and will start at every logon (task: LocalAI Telegram Bridge).' -ForegroundColor Green
