# UserPromptSubmit hook: adds short routing hints so the local model picks the right tool.
# Plain stdout is added to the model's context. Keep it short.
$ErrorActionPreference = 'SilentlyContinue'
[Console]::InputEncoding = [Text.Encoding]::UTF8
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$Root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$raw = [Console]::In.ReadToEnd()
$p = $null
try { $p = [string](($raw | ConvertFrom-Json).prompt) } catch { $p = $raw }
if (-not $p) { exit 0 }

$hints = New-Object Collections.Generic.List[string]
$devs = @()
$reg = Join-Path $Root 'config\devices.json'
if (Test-Path $reg) { $devs = @((Get-Content $reg -Raw | ConvertFrom-Json).devices | Where-Object { $_.name -notlike '_example*' }) }

function Test-Port([string]$h, [int]$port) {
  try { $c = New-Object Net.Sockets.TcpClient; $ar = $c.BeginConnect($h, $port, $null, $null); $ok = $ar.AsyncWaitHandle.WaitOne(300) -and $c.Connected; $c.Close(); $ok } catch { $false }
}

# IP addresses in the prompt
$ips = @([regex]::Matches($p, '\b(\d{1,3}(?:\.\d{1,3}){3})\b') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique -First 3)
foreach ($ip in $ips) {
  $d = $devs | Where-Object { $_.host -eq $ip -or ($_.serial -and $_.serial -like "${ip}:*") } | Select-Object -First 1
  if ($d) {
    $u = ''; if ($d.user) { $u = ", user $($d.user)" }
    $hints.Add("$ip is registered device '$($d.name)' ($($d.type)$u). Use: dev run $($d.name) `"<command>`"")
  } else {
    $open = @()
    if (Test-Port $ip 22) { $open += 'ssh:22' }
    if (Test-Port $ip 5555) { $open += 'adb:5555' }
    if (Test-Port $ip 23) { $open += 'telnet:23' }
    $o = 'none of ssh/adb/telnet'; if ($open) { $o = $open -join ', ' }
    $hints.Add("$ip is not registered (open: $o). First run: dev connect $ip [user]. NEED_USER -> ask the user for the username. NEED_KEY -> ask the user to run: dev keysetup <name>. Then use: dev run <name> `"<command>`"")
  }
}

# Registered device names mentioned
foreach ($d in $devs) {
  if ($d.name -and $p -match ('(?i)\b' + [regex]::Escape($d.name) + '\b') -and -not ($ips -contains $d.host)) {
    $t = $d.host; if ($d.serial) { $t = $d.serial }
    $hints.Add("'$($d.name)' is a registered $($d.type) device ($t). Use: dev run $($d.name) `"<command>`"")
  }
}

# Task type -> skill
$map = @(
  @('(?i)\b(ssh|telnet|adb|android|phone|tablet|tv|raspberry|router|server|device|devices)\b', 'Device task: follow skill device-control; use the dev helper.'),
  @('(?i)\b(docker|container|containers|compose|image|images)\b', 'Docker task: follow skill docker-ops.'),
  @('(?i)(https?://|www\.|\bwebsite\b|\bbrowse\b|\bweb ?page\b|\bsearch (the )?web\b|\bonline\b)', 'Web task: follow skill web-browse (browser_* tools).'),
  @('(?i)\b(git|repo|repository|clone|commit|branch|pull request|github)\b', 'Repo task: follow skill repo-work.'),
  @('(?i)\bskills?\b', 'Skill task: follow skill make-skill.'),
  @('(?i)\b(word|docx|excel|xlsx|spreadsheet|powerpoint|pptx|slides?|deck|pdf)\b', 'Document task: follow the matching skill (docx, xlsx, pptx, pdf).'),
  @('(?i)\b(every (day|hour|morning|night)|daily|hourly|remind|schedule)\b', 'Recurring/later task: follow skill schedule (lai-schedule).'),
  @('(?i)\b(search|latest|news|look up)\b', 'Lookup: use the search tools (search, fetch_content) first; browser only if needed.'),
  @('(?i)\b(remember|from now on|always use|never use|my .{1,30} is)\b', 'Lasting fact or preference? Save it: mem add <devices|preferences|fixes|projects|notes> "<text>"')
)
foreach ($m in $map) { if ($p -match $m[0]) { $hints.Add($m[1]) } }

if ($hints.Count) { Write-Output ("[router hints]`n- " + ($hints -join "`n- ")) }
exit 0
