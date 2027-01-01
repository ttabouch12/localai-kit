# Common helpers for LocalAI Kit
$script:LaiKitRoot = Split-Path $PSScriptRoot -Parent
$script:LaiLogFile = $null
$script:LaiUtf8 = New-Object Text.UTF8Encoding($false)

function Set-LaiLogFile([string]$Path) { $script:LaiLogFile = $Path; if ($Path) { New-Item -ItemType Directory -Force -Path (Split-Path $Path) | Out-Null } }
function Write-LaiLog([string]$Message, [string]$Level = 'INFO') {
  $line = "[{0}] [{1}] {2}" -f (Get-Date -Format 'HH:mm:ss'), $Level, $Message
  if ($script:LaiLogFile) { [IO.File]::AppendAllText($script:LaiLogFile, $line + "`r`n", $script:LaiUtf8) }
  $color = @{ INFO = 'Gray'; OK = 'Green'; WARN = 'Yellow'; ERROR = 'Red'; STEP = 'Cyan' }[$Level]
  if (-not $color) { $color = 'Gray' }
  Write-Host $line -ForegroundColor $color
}
function Write-LaiNative([string]$Text) { if ($Text) { foreach ($l in ($Text -split "`r?`n")) { if ($l.Trim()) { Write-LaiLog "  $($l.TrimEnd())" } } } }
function Test-LaiCommand([string]$Name) { [bool](Get-Command $Name -ErrorAction SilentlyContinue) }
function Update-LaiPath {
  $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
  foreach ($p in @("$env:USERPROFILE\.local\bin", "$env:ProgramFiles\nodejs", "$env:APPDATA\npm")) { if ((Test-Path $p) -and (($env:Path -split ';') -notcontains $p)) { $env:Path += ";$p" } }
}
function Add-LaiUserPath([string]$Dir) {
  $p = [Environment]::GetEnvironmentVariable('Path', 'User'); if (-not $p) { $p = '' }
  if (($p -split ';') -notcontains $Dir) { [Environment]::SetEnvironmentVariable('Path', ($p.TrimEnd(';') + ';' + $Dir).TrimStart(';'), 'User') }
  Update-LaiPath
}
function Test-LaiAdmin { ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) }
function Invoke-LaiWinget([string]$Id, [string]$Command) {
  if ($Command -and (Test-LaiCommand $Command)) { Write-LaiLog "$Id already available ($Command)"; return $true }
  if (-not (Test-LaiCommand winget)) { Write-LaiLog 'winget is missing. Install "App Installer" from the Microsoft Store.' 'ERROR'; return $false }
  $listed = (winget list --id $Id -e --accept-source-agreements 2>$null | Out-String)
  if ($listed -match [regex]::Escape($Id)) { Write-LaiLog "$Id already installed"; Update-LaiPath; return $true }
  Write-LaiLog "Installing $Id ..."
  $out = (winget install --id $Id -e --silent --accept-package-agreements --accept-source-agreements --disable-interactivity 2>&1 | Out-String)
  $code = $LASTEXITCODE
  Update-LaiPath
  if ($code -ne 0 -and $code -ne -1978335189) { Write-LaiLog "winget $Id exited with $code" 'WARN'; Write-LaiNative ($out -split "`n" | Select-Object -Last 3 | Out-String); return $false }
  Write-LaiLog "$Id installed" 'OK'; return $true
}
function Save-LaiText([string]$Path, [string]$Text) { New-Item -ItemType Directory -Force -Path (Split-Path $Path) | Out-Null; [IO.File]::WriteAllText($Path, $Text, $script:LaiUtf8) }
function Get-LaiDownload([string]$Url, [string]$Dest, [switch]$Resume) {
  New-Item -ItemType Directory -Force -Path (Split-Path $Dest) | Out-Null
  $args2 = @('-L', '--fail', '--progress-bar', '--retry', '10', '--retry-delay', '5', '-o', $Dest)
  if ($Resume) { $args2 += @('-C', '-') }
  & curl.exe @args2 $Url
  return ($LASTEXITCODE -eq 0)
}
