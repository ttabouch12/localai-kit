<#
  mem - persistent memory for the local agent. File: <LocalAI>\claude-home\memory.md
  mem add <section> <text>     sections: devices, preferences, fixes, projects, notes
  mem list                     print the whole memory
  mem find <word>              search
  mem forget <word>            remove every line containing <word> (prints what it removed)
#>
param(
  [Parameter(Position = 0)][string]$Action = 'list',
  [Parameter(Position = 1, ValueFromRemainingArguments = $true)][string[]]$Rest
)
$Root = Split-Path $PSScriptRoot -Parent
$File = Join-Path $Root 'claude-home\memory.md'
$Sections = 'devices', 'preferences', 'fixes', 'projects', 'notes'
$utf8 = New-Object Text.UTF8Encoding($false)
if (-not (Test-Path $File)) {
  $init = "# Memory`r`n`r`n" + (($Sections | ForEach-Object { "## $_`r`n" }) -join "`r`n")
  [IO.File]::WriteAllText($File, $init, $utf8)
}
$lines = [Collections.Generic.List[string]]([IO.File]::ReadAllLines($File, $utf8))
if (-not $Rest) { $Rest = @() }

switch ($Action.ToLower()) {
  'add' {
    if ($Rest.Count -lt 2) { Write-Host 'Usage: mem add <section> <text>'; exit 1 }
    $sec = $Rest[0].ToLower(); if ($Sections -notcontains $sec) { $sec = 'notes' }
    $text = ($Rest | Select-Object -Skip 1) -join ' '
    if ($text -match '(?i)password|passwd|token|secret|api[_ -]?key') { Write-Host 'Refused: looks like a secret. Do not store secrets in memory.'; exit 1 }
    $entry = "- $text ($(Get-Date -Format 'yyyy-MM-dd'))"
    $idx = $lines.IndexOf("## $sec")
    if ($idx -lt 0) { $lines.Add(''); $lines.Add("## $sec"); $idx = $lines.Count - 1 }
    $ins = $idx + 1
    while ($ins -lt $lines.Count -and -not $lines[$ins].StartsWith('## ')) { $ins++ }
    while ($ins -gt $idx + 1 -and $lines[$ins - 1].Trim() -eq '') { $ins-- }
    $lines.Insert($ins, $entry)
    [IO.File]::WriteAllLines($File, $lines, $utf8)
    Write-Host "Saved to ${sec}: $text"
  }
  'find' { $lines | Select-String -SimpleMatch ($Rest -join ' ') | ForEach-Object { $_.Line } }
  'forget' {
    $w = $Rest -join ' '; if (-not $w) { exit 1 }
    $gone = @($lines | Where-Object { $_.StartsWith('- ') -and $_ -like "*$w*" })
    $keep = @($lines | Where-Object { -not ($_.StartsWith('- ') -and $_ -like "*$w*") })
    [IO.File]::WriteAllLines($File, $keep, $utf8)
    Write-Host "Removed $($gone.Count) line(s):"; $gone | ForEach-Object { Write-Host "  $_" }
  }
  default { $lines | Write-Host }
}
