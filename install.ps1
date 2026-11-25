<#
  LocalAI Kit bootstrap. Run in PowerShell:
    irm https://raw.githubusercontent.com/ttabouch12/localai-kit/main/install.ps1 | iex
  Options (download first, then run):
    & ([scriptblock]::Create((irm https://raw.githubusercontent.com/ttabouch12/localai-kit/main/install.ps1))) -Cli
#>
param([switch]$Cli, [switch]$Auto, [switch]$Scan, [string]$Root = 'C:\LocalAI', [string]$Branch = 'main')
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
$a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$($kit.FullName)`"", '-Root', "`"$Root`"")
if ($Cli) { $a += '-Cli' }; if ($Auto) { $a += '-Auto' }; if ($Scan) { $a += '-Scan' }
if ($Scan) { & powershell -NoProfile -ExecutionPolicy Bypass -File $kit.FullName -Scan; return }
Start-Process powershell -Verb RunAs -ArgumentList $a
Write-Host 'LocalAI Kit opened in a new (administrator) window.' -ForegroundColor Green
