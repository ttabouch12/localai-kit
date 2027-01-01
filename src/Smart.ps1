# The terminal flow: scan, suggest, test, show results, optimize, install, connect.
$script:LaiCommand = 'irm https://raw.githubusercontent.com/ttabouch12/localai-kit/main/install.ps1 | iex'
function Show-LaiRecs($recs) {
  $i = 0; $recs | Select-Object -First 6 | ForEach-Object { $i++; [pscustomobject]@{ '#' = $i; Model = "$($_.name) $($_.quant)"; 'GB' = $_.sizeGB; 'Runs on' = $_.mode; '~tok/s' = $_.estTps; 'Context' = "$([int]($_.ctx / 1024))K"; Images = $(if ($_.vision) { 'yes' } else { 'no' }); Engine = $_.engine } } | Format-Table -AutoSize | Out-String | Write-Host
}
function Read-LaiPrefs([switch]$Auto) {
  $use = 'agent'; $prio = 'balanced'
  if (-not $Auto) {
    $use = @('agent', 'general', 'fast')[(Read-LaiChoice 'What will you use it for?' @('Coding and agents: Claude Code, Pi, OpenCode, Cowork-style apps', 'Chat, writing and documents', 'Quick answers on a weak PC')) - 1]
    $prio = @('balanced', 'quality', 'speed')[(Read-LaiChoice 'What matters more?' @('Balanced', 'Right answers (slower is OK)', 'Speed')) - 1]
  }
  return @($use, $prio)
}

function Start-LaiSmart([switch]$Auto, [switch]$TestOnly, [switch]$NoTest, [string]$Root, [string]$Simulate, [int]$Count = 3, [string[]]$Models) {
  Write-Host 'Scanning this PC (about 30 seconds) ...' -ForegroundColor DarkGray
  $hw = Get-LaiFullScan -Simulate $Simulate; Write-Host ''; Write-Host (Format-LaiScan $hw)
  if (-not $Root) { $Root = "$($hw.installDrive)\LocalAI"; if (-not $Simulate -and [Environment]::GetEnvironmentVariable('LOCALAI_ROOT', 'User')) { $Root = [Environment]::GetEnvironmentVariable('LOCALAI_ROOT', 'User') } }
  $use, $prio = Read-LaiPrefs -Auto:$Auto
  $recs = @(Get-LaiRecommendations $hw $use $prio)
  if (-not $recs) { Write-Host 'No model in the list fits this PC. It needs at least about 4 GB of RAM and 5 GB of free disk space.' -ForegroundColor Red; return }
  Write-Host "`nBest candidates for this PC (estimates; model list from $((Get-LaiCatalogData).updated)):" -ForegroundColor Cyan; Show-LaiRecs $recs
  if ($Simulate) { return }
  $cands = @($recs | Select-Object -First $Count); if ($Models) { $cands = @($recs | Where-Object { $Models -contains $_.id }) }
  if ($NoTest) { $n = 1; if (-not $Auto) { $n = Read-LaiChoice 'Which one should be installed?' @($recs | Select-Object -First 6 | ForEach-Object { "$($_.name) $($_.quant)" }) }; $cands = @($recs[$n - 1]) }
  elseif (-not $Auto -and -not $Models) {
    $gb = [math]::Round(($cands | Measure-Object sizeGB -Sum).Sum)
    $x = Read-LaiChoice 'Test them on this PC before choosing?' @("Test the best $($cands.Count) (downloads about $gb GB, 10 to 20 min per model plus the download)", "Test only the first one (about $($cands[0].sizeGB) GB)", 'Let me pick which to test', 'No test, install the first one')
    if ($x -eq 2) { $cands = @($cands[0]) } elseif ($x -eq 4) { $NoTest = $true; $cands = @($cands[0]) }
    elseif ($x -eq 3) { $s = Read-Host 'Numbers from the list, for example 1,3'; $ix = @($s -split '[,\s]+' | Where-Object { $_ -match '^\d+$' } | ForEach-Object { [int]$_ } | Where-Object { $_ -ge 1 -and $_ -le $recs.Count }); if ($ix) { $cands = @($ix | ForEach-Object { $recs[$_ - 1] }) } }
  }
  $free = [double](Get-PSDrive $Root[0]).Free / 1GB; $need = ($cands | Measure-Object sizeGB -Sum).Sum + 6
  while ($cands.Count -gt 1 -and $need -gt $free) { $cands = @($cands | Select-Object -First ($cands.Count - 1)); $need = ($cands | Measure-Object sizeGB -Sum).Sum + 6; Write-Host "Not enough disk space for all: testing $($cands.Count)." -ForegroundColor Yellow }
  Set-LaiLogFile (Join-Path $Root ("logs\kit-" + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log'))

  # parts that the tests need
  if (-not (Invoke-LaiWinget 'OpenJS.NodeJS.LTS' 'node')) { Write-LaiLog 'Node.js is needed for the tests.' 'ERROR'; return }
  if ($cands | Where-Object engine -eq 'polystrata') { Invoke-LaiWinget 'Git.Git' 'git' | Out-Null }
  $first = New-LaiPlan $cands[0] @{ gate = $true } $Root
  $pb = Join-Path $script:LaiKitRoot 'payload\bin'; New-Item -ItemType Directory -Force (Join-Path $Root 'bin') | Out-Null
  if (Test-Path (Join-Path $Root 'config\llm.json')) { foreach ($f in 'kit-bench.js', 'hard-bench.js') { Copy-Item (Join-Path $pb $f) (Join-Path $Root 'bin') -Force } } else { Copy-Item "$pb\*" (Join-Path $Root 'bin') -Recurse -Force }
  if (-not (Install-LaiEngine $first $hw)) { if (-not ($cands | Where-Object engine -eq 'polystrata')) { return } }

  $best = [pscustomobject]@{ rec = $cands[0]; test = $null; settings = (Get-LaiDefaultSettings $cands[0] $hw); score = 0 }; $res = @()
  $was = if (-not $NoTest) { Suspend-LaiGate $Root } else { $false }
  try { if (-not $NoTest) {
    $res = @(Test-LaiModels $cands $hw $Root $prio)
    if (-not $res) { Write-LaiLog 'No candidate could be tested. See the log above.' 'ERROR'; return }
    Write-Host "`nResults on this PC:" -ForegroundColor Cyan; Write-Host (Format-LaiResults $res)
    $p = 1; if (-not $Auto -and $res.Count -gt 1) { $p = Read-LaiChoice 'Which one do you want?' @($res | ForEach-Object { "$($_.rec.name) $($_.rec.quant)" }) }
    $best = $res[$p - 1]
    if ($Auto -or (Read-LaiYesNo 'Optimize it for this PC now (speed settings and thinking mode, 10 to 30 min)?' $true)) { $best = Optimize-LaiModel $best $hw $Root $prio }
  } } finally { Stop-LaiTestServer; Resume-LaiGate $was }
  $r = $best.rec; $plan = New-LaiPlan $r (Get-LaiDefaultComponents 'full') $Root
  $plan.settings = $best.settings; $plan.bench = $best.test; $plan.estTps = $r.estTps
  $plan.results = @($res | ForEach-Object { [pscustomobject]@{ name = $_.rec.name; quant = $_.rec.quant; right = "$($_.test.passed)/$($_.test.total)"; total = $_.test.total; writeTps = $_.test.writeTps; readTps = $_.test.readTps; avgSec = $_.test.avgSec } })
  Save-LaiText (Join-Path $Root 'results\summary.json') (@{ date = (Get-Date -Format s); best = $r.id; quant = $r.quant; settings = $best.settings; mode = $best.modeResult; results = $plan.results } | ConvertTo-Json -Depth 8)
  if ($TestOnly) { Write-LaiLog "Best: $($r.name) $($r.quant). Results: $Root\results\summary.json" 'OK'; return }

  if ($r.engine -eq 'polystrata' -and -not (Test-Path (Join-Path $Root 'config\polystrata-qwen4.json')) -and -not (Install-LaiCandidate $r $hw $Root)) { Write-LaiLog 'PolyStrata setup failed. Run the kit again and pick another model.' 'ERROR'; return }

  $c = $plan.components
  if (-not $Auto) {
    $pr = Read-LaiChoice 'What should be set up?' @('Everything: Claude Code, Pi, OpenCode, OpenWork (Cowork-style app), browser and desktop control, office files, Claude connection and skill', 'Coding tools only: Claude Code, Pi, OpenCode, Claude connection and skill', 'Let me choose each part')
    if ($pr -eq 2) { foreach ($k in 'openwork', 'browser', 'desktop', 'office', 'docker', 'devtools') { $c[$k] = $false } }
    if ($pr -eq 3) { foreach ($k in @($script:LaiComponents.Keys)) { $c[$k] = Read-LaiYesNo "  $($script:LaiComponents[$k])?" ([bool]$c[$k]) } }
    else { $c.noPrompts = Read-LaiYesNo 'Let the agents act WITHOUT asking you first? They could then change or delete files on their own.' $false }
  }
  $c.npu = [bool]($c.npu -and $hw.npu -and $hw.npu.usable); $c.tune = $false
  if ($r.engine -eq 'polystrata') { $c.engine = $false; $c.model = $false }
  Invoke-LaiInstall $plan $hw | Out-Null
  $old = @($res | Where-Object { $_.rec.id -ne $r.id -and $_.rec.engine -ne 'polystrata' -and (Test-Path (Split-Path (Get-LaiModelPath $_.rec $Root))) })
  if ($old -and -not $Auto) { $gb = [math]::Round(($old | ForEach-Object { $_.rec.sizeGB } | Measure-Object -Sum).Sum); if (Read-LaiYesNo "Delete the other tested models ($(($old | ForEach-Object { $_.rec.name }) -join ', ')) to free about $gb GB?" $false) { $old | ForEach-Object { Remove-Item (Split-Path (Get-LaiModelPath $_.rec $Root)) -Recurse -Force } } }
  Write-Host "`nDone. Open a new terminal and type: claude-local, pi-local or opencode-local. Desktop app: 'LocalAI Cowork'." -ForegroundColor Green
}

function Show-LaiMenu([string]$Root) {
  while ($true) {
    Show-LaiBanner
    $x = Read-LaiChoice 'What do you want to do?' @('Full setup: scan, test the best models, optimize, install everything', 'Scan this PC and show the best models (changes nothing)', 'Test and compare models only', 'Quick setup without tests', 'Look for better models (new model list, then test)', 'Open the window version', 'Remove LocalAI from this PC', 'Exit')
    switch ($x) {
      1 { Start-LaiSmart -Root $Root }
      2 { $hw = Get-LaiFullScan; Write-Host ''; Write-Host (Format-LaiScan $hw); $u, $p = Read-LaiPrefs; Show-LaiRecs @(Get-LaiRecommendations $hw $u $p); $n = @((Get-LaiCatalogData).untested); if ($n) { Write-Host ("New and popular, not rated yet: " + (($n | Select-Object -First 5 | ForEach-Object { $_.repo }) -join ', ')) -ForegroundColor DarkGray } }
      3 { Start-LaiSmart -TestOnly -Root $Root }
      4 { Start-LaiSmart -NoTest -Root $Root }
      5 { $script:LaiCatalogPath = $null; Start-LaiSmart -TestOnly -Root $Root }
      6 { Start-LaiGui }
      7 {
        $r = $Root; if (-not $r) { $r = [Environment]::GetEnvironmentVariable('LOCALAI_ROOT', 'User') }
        if (-not $r) { Write-Host 'LocalAI is not installed.' } elseif (Read-LaiYesNo 'Remove the LocalAI tasks, shortcuts, PATH entry and Claude connection?' $false) {
          Write-Host "The folder $r holds the models AND your workspace files. Type DELETE to delete it for good, or press Enter to keep it." -ForegroundColor Yellow
          if ((Read-Host) -ceq 'DELETE') { Uninstall-Lai $r } else { Uninstall-Lai $r -KeepFiles }
        }
      }
      8 { return }
    }
    Read-Host "`nPress Enter for the menu" | Out-Null
  }
}
