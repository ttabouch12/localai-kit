# Install PolyStrata (pinned release) and register Qwen4 as the main model of the LocalAI gate.
# Needs: an NVIDIA RTX 20 or newer card with 8 GB, 32 GB RAM, about 40 GB free on C:, driver 580 or newer, git.
# Pinned on purpose: on newer source code the installer adds about 5 GB of Visual Studio Build Tools by itself.
param([string]$Tag = 'v0.2.20-poly.18', [string]$Root = 'C:\LocalAI')
$ErrorActionPreference = 'Stop'
$ps = "$Root\engines\PolyStrata"; $m = "$Root\models\Qwen4-35B-A3B-UD-IQ4_XS"; $t = "$ps\terminal"
$url = 'https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF/resolve/main/UD-IQ4_XS/'
$files = [ordered]@{
  'Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf' = '9ac1d6d207656af457571f7acd06896f0af1a71c40cd14ea1c99d2c1d2bd1832'
  'Qwen4-35B-A3B-UD-IQ4_XS-00002-of-00002.gguf' = '419b93856e79a6f2338160d98d3b6b75042c57786af92c3010405b7b808dc4b4' }
New-Item -ItemType Directory -Force $m, "$Root\engines", "$Root\logs" | Out-Null
foreach ($n in $files.Keys) {
  $p = Join-Path $m $n
  if (-not (Test-Path $p) -or (Get-FileHash $p).Hash -ne $files[$n]) {
    curl.exe -L --fail -C - -o $p ($url + $n)
    if ((Get-FileHash $p).Hash -ne $files[$n]) { throw "Checksum mismatch: $n" }
  }
}
if (-not (Test-Path $ps)) { git clone -q --depth 1 --branch $Tag https://github.com/VecSzn/PolyStrata $ps }
$log = "$Root\logs\polystrata-install.log"
cmd /c "cd /d $ps && call START-HERE.bat --yes --family qwen4 --model UD-IQ4_XS --gguf-dir $m --vision no --port 8098 --no-start < nul > $log 2>&1"
if (-not (Test-Path "$t\strata-qwen4-ud-iq4_xs.json")) { throw "PolyStrata setup failed, see $log" }

. "$Root\bin\lib\models.ps1"
$j = Get-Content "$t\strata-qwen4-ud-iq4_xs.json" -Raw | ConvertFrom-Json
$a = @($j.args); $a[[array]::IndexOf($a, '--max-context') + 1] = '65536'; if ($a -notcontains '--kv') { $a += '--kv', 'q8_0' }
$j.args = $a; $j.model_name = 'qwen4-35b-a3b'; $j.port = 8090; $j.log = "$Root\logs\polystrata-engine.log"
if ($j.PSObject.Properties['args_written']) { $j.PSObject.Properties.Remove('args_written') }
Set-Prop $j 'aliases' @('local', 'auto')
Write-JsonFile "$Root\config\polystrata-qwen4.json" $j
Write-JsonFile "$ProfDir\qwen4.json" ([ordered]@{ profile = 'qwen4'; name = 'Qwen4 35B-A3B on PolyStrata (main)'; alias = 'qwen4-35b-a3b'; engine = 'polystrata'
  engineDir = $t; engineConfig = "$Root\config\polystrata-qwen4.json"; model = "$m\Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"
  port = 8089; serverPort = 8090; idleMinutes = 30; ctx = 65536; vision = $false; reasoning = $false
  requestDefaults = [ordered]@{ chat_template_kwargs = [ordered]@{ enable_thinking = $false } } })
Use-Profile 'qwen4'
'Qwen4 on PolyStrata is now the main model.'
