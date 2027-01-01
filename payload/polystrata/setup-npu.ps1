# Install the small helper model for the Intel NPU ("AI Boost"): OpenVINO Model Server (pinned) and Qwen3 4B, about 3 GB in total.
# Needs an Intel Core Ultra laptop with a current NPU driver. Afterwards the gate starts it on demand as model "npu".
param([string]$Tag = 'v2026.5.1', [string]$Root = 'C:\LocalAI', [switch]$CheckOnly)
$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'
$repo = 'Castellan-AI/Qwen3-4B-Instruct-2507-int4-cw-ov'; $dir = "$Root\models\Qwen3-4B-NPU"
if (-not (Get-CimInstance Win32_PnPEntity | Where-Object Name -match 'AI Boost|\bNPU\b')) { throw 'No Intel NPU found in this PC.' }
$asset = (Invoke-RestMethod "https://api.github.com/repos/openvinotoolkit/model_server/releases/tags/$Tag").assets | Where-Object name -match 'windows.*\.zip$' | Select-Object -First 1
if (-not $asset) { throw "No Windows download found in release $Tag" }
$files = (Invoke-RestMethod "https://huggingface.co/api/models/$repo/tree/main?recursive=true") | Where-Object type -eq 'file'
"Model server: $($asset.name); model files: $(@($files).Count)"
if ($CheckOnly) { return }
if (-not (Test-Path "$Root\ovms\ovms\ovms.exe")) {
  $zip = "$env:TEMP\$($asset.name)"; curl.exe -L --fail -sS -o $zip $asset.browser_download_url
  if ($asset.digest -and ('sha256:' + (Get-FileHash $zip).Hash) -ne $asset.digest) { throw 'Checksum mismatch: model server' }
  Expand-Archive $zip "$Root\ovms" -Force; Remove-Item $zip
}
foreach ($f in $files) {
  $p = Join-Path $dir $f.path; New-Item -ItemType Directory -Force (Split-Path $p) | Out-Null
  if ($f.lfs -and (Test-Path $p) -and (Get-FileHash $p).Hash -eq $f.lfs.oid) { continue }
  curl.exe -L --fail -sS -o $p "https://huggingface.co/$repo/resolve/main/$($f.path)"
  if ($f.lfs -and (Get-FileHash $p).Hash -ne $f.lfs.oid) { throw "Checksum mismatch: $($f.path)" }
}
'NPU helper installed. Test it with: bin\npu-test.ps1 -Dir ' + $dir + ' -Label qwen3-4b'
