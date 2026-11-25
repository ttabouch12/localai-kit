<#
  lai-schedule - run agent tasks on a schedule (Windows Task Scheduler + the local agent).
  lai-schedule add <name> daily <HH:mm> "<prompt>"
  lai-schedule add <name> hourly "<prompt>"
  lai-schedule add <name> every <minutes> "<prompt>"
  lai-schedule add <name> logon "<prompt>"
  lai-schedule list | run <name> | remove <name>
  Results: logs\scheduled\<name>-<date>.md, and a Telegram message if telegram-setup was done.
#>
param([Parameter(Position = 0)][string]$Action = 'list', [Parameter(Position = 1, ValueFromRemainingArguments = $true)][string[]]$Rest)
$ErrorActionPreference = 'Continue'
$Root = Split-Path $PSScriptRoot -Parent
$dir = Join-Path $Root 'config\schedules'
New-Item -ItemType Directory -Force -Path $dir | Out-Null
if (-not $Rest) { $Rest = @() }
function TaskName($n) { "LocalAI Schedule - $n" }

switch ($Action.ToLower()) {
  'add' {
    $name = $Rest[0] -replace '[^\w\-]', '-'; $kind = $Rest[1]
    if (-not $name -or -not $kind) { Write-Host 'Usage: lai-schedule add <name> daily <HH:mm>|hourly|every <min>|logon "<prompt>"'; exit 1 }
    switch ($kind.ToLower()) {
      'daily' { $trigger = New-ScheduledTaskTrigger -Daily -At $Rest[2]; $prompt = ($Rest | Select-Object -Skip 3) -join ' ' }
      'hourly' { $trigger = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(2) -RepetitionInterval (New-TimeSpan -Hours 1); $prompt = ($Rest | Select-Object -Skip 2) -join ' ' }
      'every' { $trigger = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(2) -RepetitionInterval (New-TimeSpan -Minutes ([int]$Rest[2])); $prompt = ($Rest | Select-Object -Skip 3) -join ' ' }
      'logon' { $trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME; $prompt = ($Rest | Select-Object -Skip 2) -join ' ' }
      default { Write-Host "Unknown schedule '$kind'"; exit 1 }
    }
    if (-not $prompt) { Write-Host 'Missing prompt'; exit 1 }
    [IO.File]::WriteAllText((Join-Path $dir "$name.txt"), $prompt, (New-Object Text.UTF8Encoding($false)))
    $act = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$PSCommandPath`" run $name"
    $set = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Hours 2)
    Register-ScheduledTask -TaskName (TaskName $name) -Action $act -Trigger $trigger -Settings $set -Force | Out-Null
    Write-Host "Scheduled '$name' ($kind). Prompt: $prompt"
  }
  'list' {
    Get-ChildItem $dir -Filter *.txt -ErrorAction SilentlyContinue | ForEach-Object {
      $n = $_.BaseName; $t = Get-ScheduledTask -TaskName (TaskName $n) -ErrorAction SilentlyContinue
      $next = ''; if ($t) { $next = (Get-ScheduledTaskInfo -TaskName (TaskName $n)).NextRunTime }
      Write-Host ("{0,-20} next: {1,-22} {2}" -f $n, $next, (Get-Content $_.FullName -Raw))
    }
  }
  'remove' {
    $n = $Rest[0]; Unregister-ScheduledTask -TaskName (TaskName $n) -Confirm:$false -ErrorAction SilentlyContinue
    Move-Item (Join-Path $dir "$n.txt") (Join-Path $dir "$n.txt.removed") -Force -ErrorAction SilentlyContinue
    Write-Host "Removed $n"
  }
  'run' {
    $n = $Rest[0]; $pf = Join-Path $dir "$n.txt"; if (-not (Test-Path $pf)) { Write-Host "No schedule $n"; exit 1 }
    . (Join-Path $PSScriptRoot 'lib\agent.ps1')
    $prompt = (Get-Content $pf -Raw) + "`n`n[Scheduled task '$n' running unattended. Do the work, then give a short report.]"
    $r = Invoke-LocalAgent -Prompt $prompt -TimeoutSec 3600
    $out = Join-Path $Root 'logs\scheduled'; New-Item -ItemType Directory -Force -Path $out | Out-Null
    $file = Join-Path $out ("$n-" + (Get-Date -Format 'yyyy-MM-dd_HHmm') + '.md')
    [IO.File]::WriteAllText($file, "# $n  $(Get-Date)`n`nok=$($r.ok) seconds=$($r.seconds)`n`n$($r.result)`n", (New-Object Text.UTF8Encoding($false)))
    Send-TelegramText ("[$n] " + $r.result)
    Write-Host $r.result
  }
  default { Get-Content $PSCommandPath -TotalCount 9 | Select-Object -Skip 1 | Write-Host }
}
