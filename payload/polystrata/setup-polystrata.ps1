# Install PolyStrata (pinned release) and register Qwen4 as the main model of the LocalAI gate.
# Needs: an NVIDIA RTX 20 or newer card with 8 GB, 32 GB RAM, about 40 GB free on C:, driver 580 or newer, git.
# Pinned on purpose: on newer source code the installer adds about 5 GB of Visual Studio Build Tools by itself.
param([string]$Tag = 'v0.2.20-poly.18', [string]$Root = 'C:\LocalAI', [switch]$NoActivate)
$ErrorActionPreference = 'Stop'
$ps = "$Root\engines\PolyStrata"; $m = "$Root\models\Qwen4-35B-A3B-UD-IQ4_XS"; $t = "$ps\terminal"
$url = 'https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF/resolve/main/UD-IQ4_XS/'
$files = [ordered]@{
  'Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf' = '9ac1d6d207656af457571f7acd06896f0af1a71c40cd14ea1c99d2c1d2bd1832'
  'Qwen4-35B-A3B-UD-IQ4_XS-00002-of-00002.gguf' = '419b93856e79a6f2338160d98d3b6b75042c57786af92c3010405b7b808dc4b4' }
New-Item -ItemType Directory -Force $m, "$Root\engines", "$Root\logs" | Out-Null
$files['mmproj-BF16.gguf'] = 'db3ccef727493272bd338ca87a3e186caaf5fe442118de1c561f7e07ac15a70e'
foreach ($n in $files.Keys) {
  $p = Join-Path $m $n
  if (-not (Test-Path $p) -or (Get-FileHash $p).Hash -ne $files[$n]) {
    $u = if ($n -like 'mmproj*') { $url.Replace('UD-IQ4_XS/', '') } else { $url }
    curl.exe -L --fail -C - -o $p ($u + $n)
    if ((Get-FileHash $p).Hash -ne $files[$n]) { throw "Checksum mismatch: $n" }
  }
}
if (-not (Test-Path $ps)) { git clone -q --depth 1 --branch $Tag https://github.com/VecSzn/PolyStrata $ps }
$log = "$Root\logs\polystrata-install.log"
cmd /c "cd /d $ps && call START-HERE.bat --yes --family qwen4 --model UD-IQ4_XS --gguf-dir $m --vision yes --port 8098 --no-start < nul > $log 2>&1"
if (-not (Test-Path "$t\strata-qwen4-ud-iq4_xs.json")) { throw "PolyStrata setup failed, see $log" }

. "$Root\bin\lib\models.ps1"
$j = Get-Content "$t\strata-qwen4-ud-iq4_xs.json" -Raw | ConvertFrom-Json
$a = @($j.args); $a[[array]::IndexOf($a, '--max-context') + 1] = '131072'; if ($a -notcontains '--kv') { $a += '--kv', 'q8_0' }
$a += '--conversation-cache-min-free-mib', '2560'   # without this the server holds back 7 GB of RAM and runs at half speed
$v = [array]::IndexOf($a, '--vram-reserve-mib'); if ($v -ge 0) { $a[$v + 1] = '300' } else { $a += '--vram-reserve-mib', '300' }   # about 5% faster than 640 on an 8 GB card, no failure in the tests
if ($j.vision) { $j.vision.max_tokens = 1024 }
Set-Prop $j 'reasoning_effort' 'high'; Set-Prop $j 'reasoning_loop_recovery' 'wrap'; Set-Prop $j 'reasoning_close_retry' $true
$j.args = $a; $j.model_name = 'qwen4-35b-a3b'; $j.port = 8090; $j.log = "$Root\logs\polystrata-engine.log"
if ($j.PSObject.Properties['args_written']) { $j.PSObject.Properties.Remove('args_written') }
Set-Prop $j 'aliases' @('local', 'auto')
Write-JsonFile "$Root\config\polystrata-qwen4.json" $j
Write-JsonFile "$ProfDir\qwen4.json" ([ordered]@{ profile = 'qwen4'; name = 'Qwen4 35B-A3B on PolyStrata (main)'; alias = 'qwen4-35b-a3b'; engine = 'polystrata'
  engineDir = $t; engineConfig = "$Root\config\polystrata-qwen4.json"; model = "$m\Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"
  port = 8089; serverPort = 8090; idleMinutes = 30; ctx = 131072; vision = $true; mmproj = "$m\mmproj-BF16.gguf"; reasoning = $true
  requestForce = [ordered]@{ chat_template_kwargs = [ordered]@{ reasoning_effort = 'high' }; temperature = 0.6; top_p = 0.95; top_k = 20; min_p = 0; presence_penalty = 0; frequency_penalty = 0 }
  shortAnswer = [ordered]@{ chat_template_kwargs = [ordered]@{ enable_thinking = $false }; temperature = 0.7; top_p = 0.8; top_k = 20; min_p = 0; presence_penalty = 0 } })
# Optional small model for the Intel NPU: run setup-npu.ps1.
if ($NoActivate) { Copy-Item "$ProfDir\qwen4.json" "$Root\config\llm.json" -Force } else { Use-Profile 'qwen4' }
'Qwen4 on PolyStrata is now the main model.'
