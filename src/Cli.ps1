# Questions in the terminal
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

