# Model recommender: estimates fit and speed from the scan, then ranks. The estimate only makes the shortlist; the test on this PC decides.
function Get-LaiCatalogFile {
  $local = Join-Path $script:LaiKitRoot 'models.json'
  if ($script:LaiCatalogPath) { return $script:LaiCatalogPath }
  $script:LaiCatalogPath = $local
  try {   # newest list from GitHub, when it is newer than the one in this folder
    $t = (Invoke-WebRequest 'https://raw.githubusercontent.com/ttabouch12/localai-kit/main/models.json' -UseBasicParsing -TimeoutSec 8).Content
    $n = $t | ConvertFrom-Json; $o = Get-Content $local -Raw | ConvertFrom-Json
    if ($n.models.Count -ge 5 -and $n.models[0].score -and [string]$n.updated -gt [string]$o.updated) { $f = Join-Path $env:TEMP 'lai-models.json'; Save-LaiText $f $t; $script:LaiCatalogPath = $f }
  } catch {}
  return $script:LaiCatalogPath
}
function Get-LaiCatalogData { Get-Content (Get-LaiCatalogFile) -Raw -Encoding UTF8 | ConvertFrom-Json }
function Get-LaiCatalog { (Get-LaiCatalogData).models }

# memory speed of common cards in GB/s; others are estimated from their size
function Get-LaiGpuBandwidth($hw) {
  if (-not $hw.gpu) { return 0 }
  $n = $hw.gpu.name
  $tab = [ordered]@{ '5090(?! Laptop)' = 1790; '5090' = 896; '4090(?! Laptop)' = 1008; '4090' = 576; '3090' = 936; '5080(?! Laptop)' = 960; '5080' = 896; '5070 Ti(?! Laptop)' = 896; '4080(?! Laptop)' = 717; '4080' = 432; '3080(?! Laptop)' = 760; '5070(?! Laptop)' = 672; '4070(?! Laptop)' = 504; '5060' = 448; '4070' = 256; '4060' = 272; '3070' = 448; '3060' = 340; '2080|2070|2060' = 400; '4050' = 192; '3050' = 200; 'PRO 6000' = 1790; 'RTX 6000' = 960; 'A100|H100' = 1900; 'RTX 2000 Ada.*Laptop' = 128; '9070' = 645; '7900' = 860; '7800|7700' = 560; '6800|6900|6950' = 512; '7600|9060' = 300; 'B580|B570' = 450; 'A7[57]0' = 540; '8060S|8050S' = 220; '16[56]0' = 180; '10[5-8]0' = 200 }
  foreach ($k in $tab.Keys) { if ($n -match $k) { return $tab[$k] } }
  return [math]::Min(800.0, [math]::Max(60.0, [double]$hw.vramGB * 22))
}
# how much of the model's quality each size keeps (score points lost)
function Get-LaiQuantLoss([string]$q) {
  foreach ($r in @('Q8_0|MXFP4', 0), @('Q6', 1), @('Q5', 2), @('Q4_K', 4), @('IQ4|Q4_0', 6), @('^Q3', 10), @('IQ3', 14), @('^Q2', 22), @('IQ2', 30)) { if ($q -match $r[0]) { return $r[1] } }
  return 10
}

# use: agent | general | fast      priority: quality | balanced | speed
function Get-LaiRecommendations($hw, [string]$Use = 'agent', [string]$Priority = 'balanced') {
  $vram = [double]$hw.vramGB; $ram = [double]$hw.ramGB
  $ramBw = 40.0; if ($hw.PSObject.Properties['ramBw'] -and $hw.ramBw) { $ramBw = [double]$hw.ramBw }; $ramBw = [math]::Min($ramBw, 400) * 0.45; $gpuBw = (Get-LaiGpuBandwidth $hw) * 0.55
  $vUse = [math]::Max(0.0, $vram - $(if ($vram -le 4) { 0.5 } else { 1.1 }))                 # room for the desktop
  $rUse = [math]::Max(0.0, $ram - $(if ($ram -le 5) { 2 } elseif ($ram -le 8) { 3.5 } elseif ($ram -le 16) { 6 } else { 9 }))   # room for Windows and apps
  $ws = 12; if ($Priority -eq 'quality') { $ws = 4 } elseif ($Priority -eq 'speed' -or $Use -eq 'fast') { $ws = 34 }
  $free = [double]$hw.freeGB; $out = @()
  foreach ($m in Get-LaiCatalog) {
    $best = $null; $moe = $m.type -eq 'moe'; $tab = [double]$m.tableGB; $share = [double]$m.activeB / [math]::Max(1.0, ($m.totalB - $(if ($tab) { 21 } else { 0 }))); if (-not $moe) { $share = 1 }
    foreach ($q in $m.quants) {
      $size = [double]$q.sizeGB; if ($size + 4 -gt $free) { continue }
      $w = $size - $tab; $kv = if ($moe) { [math]::Min(3.0, 0.4 + 0.05 * $m.totalB) } else { 0.25 + 0.085 * $m.activeB }
      $onGpu = [math]::Max(0.0, [math]::Min($w, $vUse - $kv)); if ($vram -lt 1) { $onGpu = 0 }
      $ctx = 131072; if ($w + 2 * $kv -gt $vUse + $rUse) { $ctx = 65536 }; if ($ram -le 16 -and $vram -lt 10) { $ctx = [int][math]::Min($ctx, 32768) } elseif (-not $moe -and $w + 2 * $kv -gt $vUse) { $ctx = [math]::Min($ctx, 65536) }
      $inRam = $w - $onGpu + $(if ($vram -lt 1) { $kv } else { 0 }) + 1 + $tab * 0.25
      if ($inRam -gt $rUse) { continue }
      $f = if ($w -gt 0) { $onGpu / $w } else { 0 }
      if ($moe) { $f = [math]::Min(1.0, $f * 1.15) }
      $read = $w * $share * 1.15; $sec = 0.002; if ($f -gt 0) { $sec += $read * $f / [math]::Max(1.0, $gpuBw) }; if ($f -lt 0.995) { $sec += $read * (1 - $f) / $ramBw }
      $tps = [math]::Min(160.0, 1 / $sec); if (-not $hw.avx2 -and $null -ne $hw.avx2 -and $f -lt 0.9) { $tps *= 0.4 }
      $engine = 'llama.cpp'
      if ($m.id -eq 'qwen4-35b-a3b' -and $q.q -eq 'IQ4_XS' -and $hw.backend -eq 'cuda' -and $vram -ge 7.5 -and $vram -lt 22 -and $ram -ge 30 -and $free -ge 50) { $engine = 'polystrata'; $tps *= 1.8; $ctx = 131072 }   # measured: about twice as fast as llama.cpp on an 8 GB card
      if ($tps -lt 3) { continue }
      $mode = if ($f -ge 0.995) { 'GPU' } elseif ($f -gt 0.02) { 'GPU + RAM' } else { 'CPU only' }
      $score = [double]$m.score - (Get-LaiQuantLoss $q.q) + $ws * [math]::Log([math]::Min($tps, 60) / 20, 2); if ($m.vision) { $score += 2 }
      if ($tps -lt 7 -and $Priority -ne 'quality') { $score -= 25 }
      if ($Use -eq 'agent' -and $m.totalB -lt 2) { $score -= 30 }
      if (-not $best -or $score -gt $best.score) { $best = [pscustomobject]@{ q = $q; mode = $mode; tps = $tps; score = $score; ctx = $ctx; engine = $engine } }
    }
    if (-not $best) { continue }
    $t = [math]::Round($best.tps)
    $out += [pscustomobject]@{
      id = $m.id; name = $m.name; quant = $best.q.q; file = $best.q.files[0]; files = @($best.q.files); sha256 = @($best.q.sha256); sizeGB = $best.q.sizeGB
      repo = $m.repo; mmproj = $m.mmproj; vision = [bool]$m.vision; type = $m.type; mode = $best.mode; engine = $best.engine
      estTps = $t; quality = [math]::Round(($m.score - 130) / 20, 1); score = [math]::Round($best.score, 1); why = "$($best.mode), ~$t tok/s est. $($m.notes)"
      ctx = $best.ctx; sampling = $m.sampling; extraArgs = ''; fallbackArgs = ''; reasoning = [bool]$m.thinking
    }
  }
  return @($out | Sort-Object score -Descending)
}
