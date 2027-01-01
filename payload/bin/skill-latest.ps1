# skill-latest.ps1 [-Name local-offload] : prints the newest version of a skill from the localai-kit repo on GitHub.
# Reads it with git fetch + git show, so files you are editing in the clone are never touched. Offline, it prints the last version fetched.
param([ValidatePattern('^[a-z0-9-]+$')][string]$Name = 'local-offload', [string]$Repo = "$env:USERPROFILE\Documents\localai-kit")
$env:GIT_TERMINAL_PROMPT = '0'; $env:GCM_INTERACTIVE = 'never'
if (-not (Test-Path "$Repo\.git")) { "ERROR: no clone of localai-kit at $Repo"; exit 1 }
& cmd /c "git -C `"$Repo`" -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=15 fetch -q origin main 2>nul"
$state = if ($LASTEXITCODE -eq 0) { 'up to date with GitHub' } else { 'GitHub not reachable, last fetched version' }
$text = & cmd /c "git -C `"$Repo`" show origin/main:skills/$Name/SKILL.md 2>nul"
if (-not $text) { "ERROR: skills/$Name/SKILL.md not found in the repo"; exit 1 }
"[$Name, $state, commit $(git -C $Repo log -1 --format='%h %cs' origin/main -- skills/$Name/SKILL.md)]"
$text
'[END OF SKILL]'
