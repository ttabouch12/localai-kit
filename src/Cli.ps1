# Text-mode wizard for LocalAI Kit (used with -Cli, or when the GUI cannot start)
function Read-LaiChoice([string]$Question, [string[]]$Options, [int]$Default = 1) {
  Write-Host ''
  Write-Host $Question -ForegroundColor Cyan
  for ($i = 0; $i -lt $Options.Count; $i++) { Write-Host ("  [{0}] {1}" -f ($i + 1), $Options[$i]) }
  while ($true) {
    $a = Read-Host "Choose 1-$($Options.Count) (Enter = $Default)"
    if (-not $a) { return $Default }
    $n = 0; if ([int]::TryParse($a, [ref]$n) -and $n -ge 1 -and $n -le $Options.Count) { return $n }
  }
}
function Read-LaiYesNo([string]$Question, [bool]$Default = $true) {
  $d = 'Y/n'; if (-not $Default) { $d = 'y/N' }
  $a = Read-Host "$Question [$d]"
  if (-not $a) { return $Default }
  return ($a -match '^(y|yes)$')
}

function Start-LaiCli([switch]$Auto, [string]$Root = 'C:\LocalAI') {
  Show-LaiBanner
  Write-Host 'Scanning hardware ...' -ForegroundColor DarkGray
  $hw = Get-LaiHardware
  Write-Host ''
  Write-Host (Format-LaiHardware $hw)

  $use = 'agent'; $prio = 'balanced'
  if (-not $Auto) {
    $u = Read-LaiChoice 'What will you use it for?' @('Agent: control the PC, devices, web, files + coding (like Claude Cowork)', 'General assistant: chat, writing, documents', 'Light and fast: quick answers on modest hardware')
    $use = @('agent', 'general', 'fast')[$u - 1]
    $p = Read-LaiChoice 'What matters more?' @('Balanced', 'Best quality (slower is OK)', 'Speed')
    $prio = @('balanced', 'quality', 'speed')[$p - 1]
  }
  $recs = Get-LaiRecommendations $hw $use $prio
  if (-not $recs) { Write-Host 'No model in the catalog fits this machine.' -ForegroundColor Red; return }
  Write-Host ''
  Write-Host 'Recommended models for this PC:' -ForegroundColor Cyan
  $top = @($recs | Select-Object -First 4)
  for ($i = 0; $i -lt $top.Count; $i++) {
    $r = $top[$i]; $star = ''; if ($i -eq 0) { $star = '  <- best fit' }
    Write-Host ("  [{0}] {1} {2}  ({3} GB)  {4}, ~{5} tok/s{6}" -f ($i + 1), $r.name, $r.quant, $r.sizeGB, $r.mode, $r.estTps, $star) -ForegroundColor $(if ($i -eq 0) { 'Green' } else { 'Gray' })
    Write-Host ("      {0}" -f ($r.why -replace '^[^.]*\.\s*', '')) -ForegroundColor DarkGray
  }
  $pick = 1
  if (-not $Auto) { $pick = Read-LaiChoice 'Which model?' ($top | ForEach-Object { "$($_.name) $($_.quant)" }) 1 }
  $m = $top[$pick - 1]

  $comps = Get-LaiDefaultComponents 'full'
  if (-not $Auto) {
    $preset = Read-LaiChoice 'What should be installed?' @('Everything (recommended): desktop app, agents, browser, desktop control, search, office, device tools, seamless mode', 'Minimal: engine + model + Claude Code agent', 'Let me choose each part')
    if ($preset -eq 2) { $comps = Get-LaiDefaultComponents 'minimal' }
    if ($preset -eq 3) { foreach ($k in @($script:LaiComponents.Keys)) { $comps[$k] = Read-LaiYesNo "  $($script:LaiComponents[$k])?" ([bool]$comps[$k]) } }
    elseif (-not (Test-LaiCommand docker)) { $comps.docker = Read-LaiYesNo 'Install Docker Desktop + WSL2 too (needs a reboot)?' $false }
    if ($preset -ne 3) { $comps.noPrompts = Read-LaiYesNo 'Let the agent act without asking permission each time?' $true }
    $r2 = Read-Host "Install folder (Enter = $Root)"; if ($r2) { $Root = $r2 }
  }
  $plan = New-LaiPlan $m $comps $Root
  Write-Host ''
  Write-Host "Model: $($m.name) $($m.quant) -> $Root" -ForegroundColor Cyan
  Write-Host ("Parts: " + (($comps.Keys | Where-Object { $comps[$_] }) -join ', '))
  if (-not $Auto -and -not (Read-LaiYesNo 'Start installing now?' $true)) { return }
  Set-LaiLogFile (Join-Path $Root ("logs\kit-install-" + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log'))
  Invoke-LaiInstall $plan $hw | Out-Null
}
