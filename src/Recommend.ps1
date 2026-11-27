# Model recommender for LocalAI Kit
function Get-LaiCatalog { (Get-Content (Join-Path $script:LaiKitRoot 'models.json') -Raw | ConvertFrom-Json).models }

# use: agent | general | fast      priority: quality | balanced | speed
function Get-LaiRecommendations($hw, [string]$Use = 'agent', [string]$Priority = 'balanced') {
  $vram = [double]$hw.vramGB; $ram = [double]$hw.ramGB
  $vUse = [math]::Max(0, $vram - 1.2)      # leave room for the desktop
  $rUse = [math]::Max(0, $ram - 8)         # leave room for Windows and apps
  $wq = 1.0; $ws = 0.5
  if ($Priority -eq 'quality') { $wq = 1.3; $ws = 0.2 } elseif ($Priority -eq 'speed') { $wq = 0.6; $ws = 1.2 }
  $out = @()
  foreach ($m in Get-LaiCatalog) {
    $best = $null
    foreach ($q in $m.quants) {
      $size = [double]$q.sizeGB; $kv = 1.5; if ($m.activeB -le 9) { $kv = 1.0 }
      $mode = $null; $tps = 0
      if ($vram -ge 4 -and ($size + $kv) -le $vUse) {
        $mode = 'GPU'; if ($m.type -eq 'moe') { $tps = 80 } else { $tps = [math]::Round(60 * 9 / $m.activeB) }
      } elseif ($m.type -eq 'moe' -and $vram -ge 4 -and ($size + 2) -le ($vUse + $rUse)) {
        $mode = 'GPU + RAM (expert offload)'; $tps = [math]::Round(30 * 3 / $m.activeB)
      } elseif ($m.type -eq 'dense' -and $m.activeB -le 9 -and $vram -ge 4 -and ($size + $kv) -le ($vUse + $rUse)) {
        $mode = 'GPU + RAM (partial)'; $tps = [math]::Round(12 * 4 / $m.activeB)
      } elseif ($size + 2 -le $rUse -and ($m.type -eq 'moe' -or $m.activeB -le 9)) {
        $mode = 'CPU only'; if ($m.type -eq 'moe') { $tps = [math]::Round(12 * 3 / $m.activeB) } else { $tps = [math]::Round(10 * 4 / $m.activeB) }
      }
      if (-not $mode) { continue }
      $headroomOk = ($size -le ($vUse + $rUse - 4))      # leaves 4 GB RAM for apps
      $rank = 1; if ($mode -eq 'GPU') { $rank = 3 } elseif ($mode -like '*expert offload*') { $rank = 2 }
      $key = ([int]$headroomOk) * 1000 + $rank * 100 + $size
      if (-not $best -or $key -gt $best.key) { $best = [pscustomobject]@{ model = $m; quant = $q; mode = $mode; tps = $tps; headroom = $headroomOk; key = $key } }
    }
    if (-not $best) { continue }
    $score = $m.quality * 10 * $wq + [math]::Min($best.tps, 60) * $ws
    if ($best.tps -lt 8) { $score -= 40 }
    if ($Use -eq 'agent' -and $m.uses -notcontains 'agent') { $score -= 25 }
    if ($Use -eq 'fast' -and $m.uses -contains 'fast') { $score += 15 }
    if (-not $best.headroom) { $score -= 10 }
    $why = "$($best.mode), ~$($best.tps) tok/s est. $($m.notes)"
    $out += [pscustomobject]@{
      id = $m.id; name = $m.name; quant = $best.quant.q; file = $best.quant.file; sizeGB = $best.quant.sizeGB
      repo = $m.repo; mmproj = $m.mmproj; vision = [bool]$m.vision; type = $m.type; mode = $best.mode
      estTps = $best.tps; quality = $m.quality; score = [math]::Round($score, 1); why = $why
      ctx = $m.ctx; sampling = $m.sampling; extraArgs = $m.extraArgs; fallbackArgs = $m.fallbackArgs; reasoning = $m.reasoning
    }
  }
  return @($out | Sort-Object @{ Expression = 'score'; Descending = $true }, @{ Expression = 'quality'; Descending = $true })
}
