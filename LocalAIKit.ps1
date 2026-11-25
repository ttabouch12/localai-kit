<#
  LocalAI Kit - scan your PC, pick the right local LLM, tune it, and install a full local AI agent
  (OpenWork desktop app, Claude Code / OpenCode agents, browser + desktop control, search, office skills,
  device tools, seamless on-demand model).

  .\LocalAIKit.ps1              graphical interface (default)
  .\LocalAIKit.ps1 -Cli         question-by-question in the terminal
  .\LocalAIKit.ps1 -Auto        unattended: recommended model + everything
  .\LocalAIKit.ps1 -Scan        only show hardware and model recommendations
  .\LocalAIKit.ps1 -Preview     open the window without admin rights (look around, no install)
  .\LocalAIKit.ps1 -Screenshots docs\screenshots   save PNGs of every tab (for the README)
  -Root D:\LocalAI              install somewhere else
#>
param(
  [switch]$Cli,
  [switch]$Auto,
  [switch]$Scan,
  [switch]$Preview,
  [string]$Screenshots,
  [string]$Root = 'C:\LocalAI',
  [string]$RunPlan,
  [string]$LogFile
)
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
foreach ($f in 'Common', 'Hardware', 'Recommend', 'Installer', 'Cli', 'Gui') { . (Join-Path $PSScriptRoot "src\$f.ps1") }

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
  $hw = Get-LaiHardware
  Invoke-LaiInstall $plan $hw | Out-Null
  exit 0
}

if ($Scan) {
  Show-LaiBanner
  $hw = Get-LaiHardware
  Write-Host (Format-LaiHardware $hw); Write-Host ''
  Get-LaiRecommendations $hw 'agent' 'balanced' | Select-Object -First 5 | Format-Table name, quant, sizeGB, mode, estTps, score -AutoSize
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
  $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-Root', "`"$Root`"")
  if ($Cli) { $a += '-Cli' }; if ($Auto) { $a += '-Auto' }
  try { Start-Process powershell -Verb RunAs -ArgumentList $a } catch { Write-Host 'Cancelled. Run PowerShell as Administrator and try again.' -ForegroundColor Red }
  exit 0
}

if ($Cli -or $Auto) { Start-LaiCli -Auto:$Auto -Root $Root; exit 0 }
try { Start-LaiGui }
catch {
  Write-Host "The window could not open ($($_.Exception.Message)). Switching to text mode." -ForegroundColor Yellow
  Start-LaiCli -Root $Root
}
