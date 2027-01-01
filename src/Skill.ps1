# Connects this PC's local model to AI apps: Claude app (MCP bridge), Claude Code, and a skill file any other AI can read.
function Add-LaiMcpToFile([string]$File, [string]$Root) {
  $j = $null; if (Test-Path $File) { try { $j = Get-Content $File -Raw -Encoding UTF8 | ConvertFrom-Json } catch { Write-LaiLog "$File is not valid JSON, left alone" 'WARN'; return $false }; Copy-Item $File "$File.before-localai" -Force }
  if (-not $j) { $j = New-Object psobject }
  if (-not $j.PSObject.Properties['mcpServers']) { $j | Add-Member mcpServers (New-Object psobject) }
  $node = (Get-Command node -ErrorAction SilentlyContinue).Source; if (-not $node) { $node = 'node' }
  $j.mcpServers | Add-Member localai ([ordered]@{ command = $node; args = @((Join-Path $Root 'bin\localai-mcp.js')) }) -Force
  Save-LaiText $File ($j | ConvertTo-Json -Depth 30); return $true
}

function New-LaiSkill($plan, $hw) {
  $root = $plan.root; $t = Get-Content (Join-Path $script:LaiKitRoot 'payload\skill\SKILL.template.md') -Raw -Encoding UTF8
  $b = $plan.bench; $rows = ''
  if ($plan.results) { $rows = (@($plan.results) | ForEach-Object { "| $($_.name) $($_.quant) | $($_.right) | $($_.writeTps) | $($_.readTps) | $($_.avgSec) |" }) -join "`n" }
  $tab = if ($rows) { "Measured on this PC ($(Get-Date -Format yyyy-MM-dd), $(@($plan.results)[0].total) checked questions):`n`n| Model | Right | Writes tok/s | Reads tok/s | Seconds per answer |`n|---|---|---|---|---|`n$rows" } else { 'No test was run on this PC yet. Run the kit and choose "Test models".' }
  $tps = if ($b -and $b.writeTps) { [double]$b.writeTps } else { [double]$plan.estTps }; if ($tps -lt 1) { $tps = 10 }
  $level = if ($b -and $b.total) { $b.passed / $b.total } else { 0.5 }
  $fit = if ($level -ge 0.8) { 'Strong for a local model. Good for code files from a clear spec, bounded agent jobs, file and log questions, drafts.' } elseif ($level -ge 0.55) { 'Medium. Good for file and log questions, drafts and small code pieces. Check every result; keep agent jobs short and simple.' } else { 'Small. Use it only for short summaries, classification, extraction and simple text. No agent jobs, no logic, no code without checking every line.' }
  $map = @{ '{{ROOT}}' = $root; '{{MACHINE}}' = (Get-LaiMachineLine $hw); '{{MODEL}}' = "$($plan.modelName) $($plan.quant)"; '{{ALIAS}}' = $plan.modelId; '{{CTX}}' = "$($plan.ctx)"; '{{TABLE}}' = $tab; '{{FIT}}' = $fit; '{{TPS}}' = "$([math]::Round($tps))"
    '{{CHARS}}' = "$([math]::Min(200000, [int]([int]$plan.ctx * 1.5)))"; '{{NPU}}' = $(if ($plan.components.npu) { "- ``npu``: a small model on the Intel NPU, about 10 tok/s, inputs under 9,000 characters. Titles, short summaries, classification, extraction. No logic, no agent jobs." } else { '' }); '{{300}}' = "$([math]::Max(1.0, [math]::Round(4000 / $tps / 60)))" }
  foreach ($k in $map.Keys) { $t = $t.Replace($k, [string]$map[$k]) }
  $dir = Join-Path $root 'skill\local-offload'; Save-LaiText (Join-Path $dir 'SKILL.md') $t
  $zip = Join-Path $root 'skill\local-offload.zip'; Remove-Item $zip -Force -ErrorAction SilentlyContinue; Compress-Archive $dir $zip
  return $dir
}

function Install-LaiBridge($plan, $hw) {
  $root = $plan.root; $dir = New-LaiSkill $plan $hw; $done = @()
  foreach ($d in @("$env:USERPROFILE\.claude\skills", "$env:USERPROFILE\.agents\skills", "$root\claude-home\skills")) {
    if ((Split-Path $d) -like "*\.claude" -and -not (Test-Path (Split-Path $d))) { continue }
    $x = Join-Path $d 'local-offload'
    if ((Test-Path "$x\SKILL.md") -and -not (Select-String -Path "$x\SKILL.md" -Pattern 'made by LocalAI Kit' -Quiet)) { Write-LaiLog "  $x exists and was not made by this kit, left alone" 'WARN'; continue }
    New-Item -ItemType Directory -Force $x | Out-Null; Copy-Item "$dir\SKILL.md" $x -Force; $done += $d
  }
  # Claude desktop app (normal and Store version)
  $cfgs = @("$env:APPDATA\Claude") + @(Get-ChildItem "$env:LOCALAPPDATA\Packages" -Directory -Filter 'Claude_*' -ErrorAction SilentlyContinue | ForEach-Object { Join-Path $_.FullName 'LocalCache\Roaming\Claude' }) | Where-Object { Test-Path $_ }
  foreach ($c in $cfgs) { if (Add-LaiMcpToFile (Join-Path $c 'claude_desktop_config.json') $root) { Write-LaiLog "Claude app connected (restart it to load the tools)" 'OK' } }
  if (Test-LaiCommand claude) { claude mcp remove --scope user localai 2>$null | Out-Null; claude mcp add --scope user localai -- node (Join-Path $root 'bin\localai-mcp.js') 2>&1 | Out-Null; Write-LaiLog 'Claude Code connected' 'OK' }
  Write-LaiLog "Skill written: $dir (for claude.ai: upload $root\skill\local-offload.zip; for any other AI: give it SKILL.md)" 'OK'
  return $true
}

function Install-LaiNpu($plan, $hw) {
  if (-not ($hw.npu -and $hw.npu.usable)) { Write-LaiLog 'No supported NPU, skipped'; return $true }
  & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:LaiKitRoot 'payload\polystrata\setup-npu.ps1') -Root $plan.root 2>&1 | ForEach-Object { Write-LaiLog "  $_" }
  if (-not (Test-Path (Join-Path $plan.root 'models\Qwen3-4B-NPU\openvino_model.bin'))) { return $false }
  Write-LaiLog 'Testing the NPU model (about 3 minutes) ...'
  & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $plan.root 'bin\npu-test.ps1') -Dir (Join-Path $plan.root 'models\Qwen3-4B-NPU') -Label qwen3-4b 2>&1 | Where-Object { "$_" -match 'loaded|speed|FAILED|RAM used' } | ForEach-Object { Write-LaiLog "  $_" }
  return $true
}
