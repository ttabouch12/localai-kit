<#
  LocalAI Kit. Run in PowerShell:
    irm https://raw.githubusercontent.com/ttabouch12/localai-kit/main/install.ps1 | iex
  With options, for example a scan that changes nothing:
    & ([scriptblock]::Create((irm https://raw.githubusercontent.com/ttabouch12/localai-kit/main/install.ps1))) -Scan
#>
param([switch]$Auto, [switch]$Scan, [switch]$Test, [switch]$NoTest, [switch]$Gui, [string]$Root, [string]$Models, [int]$Count, [string]$Simulate, [string]$Use, [string]$Priority, [string]$Branch = 'main')
$opt = @(); foreach ($k in $PSBoundParameters.Keys) { if ($k -eq 'Branch') { continue }; $v = $PSBoundParameters[$k]; if ($v -is [switch]) { if ($v) { $opt += "-$k" } } else { $opt += "-$k", "`"$v`"" } }
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$repo = 'ttabouch12/localai-kit'
$dest = Join-Path $env:TEMP 'LocalAIKit'
Write-Host "Downloading LocalAI Kit ($repo@$Branch) ..." -ForegroundColor Cyan
$zip = Join-Path $env:TEMP 'LocalAIKit.zip'
Invoke-WebRequest "https://codeload.github.com/$repo/zip/refs/heads/$Branch" -OutFile $zip -UseBasicParsing
Remove-Item $dest -Recurse -Force -ErrorAction SilentlyContinue
Expand-Archive $zip -DestinationPath $dest -Force
$kit = Get-ChildItem $dest -Recurse -Filter 'LocalAIKit.ps1' | Select-Object -First 1
if (-not $kit) { throw 'LocalAIKit.ps1 not found in the download.' }
$a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$($kit.FullName)`"") + $opt
if ($Scan -or $Simulate) { Start-Process powershell -ArgumentList $a -NoNewWindow -Wait; return }
Start-Process powershell -Verb RunAs -ArgumentList $a
Write-Host 'LocalAI Kit opened in a new administrator window.' -ForegroundColor Green
