<#
  LocalAI Kit: scans your PC, finds and tests the best local AI for it, optimizes it, and sets up coding agents around it
  (Claude Code, Pi, OpenCode, the OpenWork desktop app, browser and desktop control, and a skill for Claude or any other AI).

  .\LocalAIKit.ps1                     menu
  .\LocalAIKit.ps1 -Auto               everything without questions: test the best 3, optimize, install
  .\LocalAIKit.ps1 -Scan               only show the hardware and the best models (no admin rights, changes nothing)
  .\LocalAIKit.ps1 -Test [-Count 4] [-Models qwen4-35b-a3b,flint-v1.1]   only test and compare
  .\LocalAIKit.ps1 -NoTest             set up the best estimate without testing
  .\LocalAIKit.ps1 -Gui                window version
  .\LocalAIKit.ps1 -Simulate "vram=24;ram=64;gpu=NVIDIA;npu=Intel;rambw=70"   show what another PC would get
  -Use agent|general|fast   -Priority balanced|quality|speed   -Root D:\LocalAI
#>
param(
  [switch]$Cli,
  [switch]$Auto,
  [switch]$Scan,
  [switch]$Preview,
  [string]$Screenshots,
  [string]$Root,
  [switch]$Gui,
  [switch]$Test,
  [switch]$NoTest,
  [int]$Count = 3,
  [string]$Models,
  [string]$Simulate,
  [ValidateSet('agent', 'general', 'fast')][string]$Use = 'agent',
  [ValidateSet('balanced', 'quality', 'speed')][string]$Priority = 'balanced',
  [string]$RunPlan,
  [string]$LogFile
)
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
foreach ($f in 'Common', 'Hardware', 'Scan', 'Recommend', 'Installer', 'Bench', 'Skill', 'Cli', 'Gui', 'Smart') { . (Join-Path $PSScriptRoot "src\$f.ps1") }

function Show-LaiBanner {
  Write-Host ''
  Write-Host '  _                    _    _    ___   _  ___ _   ' -ForegroundColor Magenta
  Write-Host ' | |   ___  __ __ _ _ | |  /_\  |_ _| | |/ (_) |_ ' -ForegroundColor Magenta
  Write-Host ' | |__/ _ \/ _/ _` | || | / _ \  | |  | '' <| |  _|' -ForegroundColor Magenta
  Write-Host ' |____\___/\__\__,_|_||_|/_/ \_\|___| |_|\_\_|\__|' -ForegroundColor Magenta
  Write-Host '  your own AI agent, running on this PC' -ForegroundColor DarkGray
  Write-Host ''
}

# child process launched by the GUI: run a saved plan
if ($RunPlan) {
  Set-LaiLogFile $LogFile
  $plan = Get-Content $RunPlan -Raw | ConvertFrom-Json
  $hw = Get-LaiFullScan -NoDiskTest
  Invoke-LaiInstall $plan $hw | Out-Null
  exit 0
}

if ($Scan -or $Simulate) {
  Show-LaiBanner
  $hw = Get-LaiFullScan -Simulate $Simulate
  Write-Host (Format-LaiScan $hw); Write-Host ''
  $recs = @(Get-LaiRecommendations $hw $Use $Priority)
  if ($recs) { Show-LaiRecs $recs } else { Write-Host 'No model in the list fits this PC. It needs at least about 4 GB of RAM and 5 GB of free disk space.' -ForegroundColor Red }
  exit 0
}

if ($Preview -or $Screenshots) {
  if ($Screenshots -and -not [IO.Path]::IsPathRooted($Screenshots)) { $Screenshots = Join-Path $PSScriptRoot $Screenshots }
  Start-LaiGui -ScreenshotDir $Screenshots -Preview
  if ($Screenshots) { Write-Host "Saved screenshots to $Screenshots" }
  exit 0
}

if (-not (Test-LaiAdmin)) {
  Write-Host 'LocalAI Kit needs administrator rights to install apps. Asking Windows ...' -ForegroundColor Yellow
  $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
  foreach ($k in $PSBoundParameters.Keys) { $v = $PSBoundParameters[$k]; if ($v -is [switch]) { if ($v) { $a += "-$k" } } else { $a += "-$k", "`"$v`"" } }
  try { Start-Process powershell -Verb RunAs -ArgumentList $a } catch { Write-Host 'Cancelled. Run PowerShell as Administrator and try again.' -ForegroundColor Red }
  exit 0
}

$list = @($Models -split '[,\s]+' | Where-Object { $_ })
if ($Gui) { Start-LaiGui }
elseif ($Auto -or $Test -or $NoTest) { Show-LaiBanner; Start-LaiSmart -Auto:$Auto -TestOnly:$Test -NoTest:$NoTest -Root $Root -Count $Count -Models $list }
else { Show-LaiMenu $Root }
