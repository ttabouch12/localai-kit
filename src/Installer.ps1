# Installer steps for LocalAI Kit. Every step logs with Write-LaiLog and never throws.
# A plan is a hashtable/PSObject:
#   root, modelId, quant, file, repo, mmproj, vision, type, ctx, sampling, modelName, sizeGB,
#   components: engine, model, pi, claude, opencode, openwork, browser, desktop, search, docs7 (context7), office,
#               docker, devtools, gate, noPrompts, tune, shortcuts

$script:LaiComponents = [ordered]@{
  engine    = 'llama.cpp engine (GPU build for your hardware)'
  model     = 'Download the recommended model'
  pi        = 'Pi coding agent (terminal, main agent: light prompt, fast on local models)'
  claude    = 'Claude Code agent on the local model (skills, hooks, memory, subagents)'
  openwork  = 'OpenWork desktop app (Cowork-style interface)'
  opencode  = 'OpenCode agent (terminal)'
  browser   = 'Browser control: Chrome with an agent-only profile (Playwright)'
  desktop   = 'Desktop app control (Windows-MCP)'
  search    = 'Web search (DuckDuckGo, no API key)'
  docs7     = 'Library docs for coding (Context7)'
  office    = 'Word / Excel / PowerPoint / PDF skills (Python libraries)'
  devtools  = 'Device tools: adb, ssh, telnet, Git, GitHub CLI'
  docker    = 'Docker Desktop + WSL2 (reboot may be needed)'
  gate      = 'Seamless mode: model starts on demand, sleeps when idle, starts at logon'
  noPrompts = 'Agent acts without asking permission (no approval prompts)'
  tune      = 'Benchmark and tune speed for this PC (5-10 min)'
  shortcuts = 'Desktop and Start menu shortcuts'
}

function Get-LaiDefaultComponents([string]$Preset = 'full') {
  $c = [ordered]@{}
  foreach ($k in $script:LaiComponents.Keys) { $c[$k] = $true }
  if ($Preset -eq 'minimal') { foreach ($k in 'openwork', 'opencode', 'desktop', 'docs7', 'office', 'docker', 'devtools') { $c[$k] = $false } }
  $c['docker'] = ($Preset -eq 'full') -and (Test-LaiCommand docker)
  return $c
}

# ---------------------------------------------------------------- prerequisites
function Install-LaiPrereqs($plan) {
  $ok = $true
  $ok = (Invoke-LaiWinget 'Git.Git' 'git') -and $ok
  $ok = (Invoke-LaiWinget 'OpenJS.NodeJS.LTS' 'node') -and $ok
  Invoke-LaiWinget 'Microsoft.PowerShell' 'pwsh' | Out-Null
  if ($plan.components.browser -or $plan.components.desktop -or $plan.components.search -or $plan.components.office) { Invoke-LaiWinget 'astral-sh.uv' 'uv' | Out-Null }
  if ($plan.components.devtools) {
    Invoke-LaiWinget 'GitHub.cli' 'gh' | Out-Null
    Invoke-LaiWinget 'Google.PlatformTools' 'adb' | Out-Null
    if (-not (Test-LaiCommand ssh)) { Add-WindowsCapability -Online -Name 'OpenSSH.Client~~~~0.0.1.0' | Out-Null }
    if (-not (Test-LaiCommand telnet)) { dism.exe /online /Enable-Feature /FeatureName:TelnetClient /NoRestart /Quiet | Out-Null }
  }
  Update-LaiPath
  return $ok
}

# ---------------------------------------------------------------- engine
function Install-LaiEngine($plan, $hw) {
  $dir = Join-Path $plan.root 'llama.cpp'
  try {
    $rels = Invoke-RestMethod 'https://api.github.com/repos/ggml-org/llama.cpp/releases?per_page=30' -Headers @{ 'User-Agent' = 'LocalAI-Kit' }
  } catch { Write-LaiLog "GitHub API failed: $($_.Exception.Message)" 'ERROR'; return $false }
  $backend = $hw.backend
  $rel = $null; $asset = $null; $cudart = $null
  foreach ($r in $rels) {
    if ($r.tag_name -notmatch '^b\d+$') { continue }
    if ($backend -eq 'cuda') {
      $cands = foreach ($a in $r.assets) { if ($a.name -match '^llama-.*-bin-win-cuda-([\d\.]+)-x64\.zip$') { [pscustomobject]@{ v = [version]$Matches[1]; t = $Matches[1]; a = $a } } }
      if (-not $cands) { continue }
      $max = $null; if ($hw.cudaVersion) { $max = [version]$hw.cudaVersion }
      $pick = $null
      if ($max) { $pick = $cands | Where-Object { $_.v -le $max } | Sort-Object v -Descending | Select-Object -First 1 }
      if (-not $pick) { $pick = $cands | Sort-Object v | Select-Object -First 1 }
      $asset = $pick.a; $cudart = $r.assets | Where-Object { $_.name -eq "cudart-llama-bin-win-cuda-$($pick.t)-x64.zip" } | Select-Object -First 1
    } elseif ($backend -eq 'vulkan') {
      $asset = $r.assets | Where-Object { $_.name -match '^llama-.*-bin-win-vulkan-x64\.zip$' } | Select-Object -First 1
    } else {
      $asset = $r.assets | Where-Object { $_.name -match '^llama-.*-bin-win-cpu-x64\.zip$' } | Select-Object -First 1
    }
    if ($asset) { $rel = $r; break }
  }
  if (-not $asset) { Write-LaiLog "No Windows $backend build found in the last 30 llama.cpp releases." 'ERROR'; return $false }
  $verFile = Join-Path $dir 'VERSION.txt'
  if ((Test-Path $verFile) -and ((Get-Content $verFile -Raw).Trim() -eq "$($rel.tag_name) $($asset.name)") -and (Test-Path (Join-Path $dir 'llama-server.exe'))) {
    Write-LaiLog "llama.cpp $($rel.tag_name) ($backend) already installed" 'OK'; return $true
  }
  Write-LaiLog "llama.cpp $($rel.tag_name): $($asset.name)"
  $tmp = Join-Path $env:TEMP 'lai-llama'; Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue; New-Item -ItemType Directory -Force -Path $tmp | Out-Null
  if (-not (Get-LaiDownload $asset.browser_download_url (Join-Path $tmp 'llama.zip'))) { Write-LaiLog 'Download failed' 'ERROR'; return $false }
  if ($cudart) { Get-LaiDownload $cudart.browser_download_url (Join-Path $tmp 'cudart.zip') | Out-Null }
  Get-Process llama-server -ErrorAction SilentlyContinue | Stop-Process -Force
  Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue; New-Item -ItemType Directory -Force -Path $dir | Out-Null
  Expand-Archive (Join-Path $tmp 'llama.zip') -DestinationPath $dir -Force
  $exe = Get-ChildItem $dir -Recurse -Filter 'llama-server.exe' | Select-Object -First 1
  if ($exe -and $exe.DirectoryName -ne $dir) { Get-ChildItem $exe.DirectoryName | Move-Item -Destination $dir -Force }
  if (Test-Path (Join-Path $tmp 'cudart.zip')) { Expand-Archive (Join-Path $tmp 'cudart.zip') -DestinationPath $dir -Force }
  Save-LaiText $verFile "$($rel.tag_name) $($asset.name)"
  Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
  Write-LaiLog "Engine installed ($backend)" 'OK'
  return (Test-Path (Join-Path $dir 'llama-server.exe'))
}

# ---------------------------------------------------------------- model
function Install-LaiModel($plan) {
  $mdir = Join-Path $plan.root 'models'
  $dest = Join-Path $mdir $plan.file
  $base = "https://huggingface.co/$($plan.repo)/resolve/main"
  if ((Test-Path $dest) -and -not (Test-Path "$dest.part") -and (Get-Item $dest).Length -gt 500MB) { Write-LaiLog "Model already downloaded: $($plan.file)" 'OK' }
  else {
    Write-LaiLog "Downloading $($plan.file) (~$($plan.sizeGB) GB, resumable) ..."
    New-Item -ItemType Directory -Force -Path $mdir | Out-Null
    New-Item -ItemType File -Force -Path "$dest.part" | Out-Null
    if (Get-LaiDownload "$base/$($plan.file)" $dest -Resume) { Remove-Item "$dest.part" -Force; Write-LaiLog 'Model downloaded' 'OK' }
    else { Write-LaiLog 'Model download stopped. Run the installer again to resume.' 'ERROR'; return $false }
  }
  if ($plan.vision -and $plan.mmproj) {
    $mp = Join-Path $mdir ("$($plan.modelId)-" + $plan.mmproj)
    if (-not (Test-Path $mp)) {
      Write-LaiLog 'Downloading vision projector ...'
      if (-not (Get-LaiDownload "$base/$($plan.mmproj)" $mp -Resume)) { Write-LaiLog 'Vision projector download failed; vision will be off.' 'WARN' }
    }
  }
  return $true
}

# ---------------------------------------------------------------- payload + config
function Copy-LaiPayload($plan, $hw) {
  $root = $plan.root; $src = Join-Path $script:LaiKitRoot 'payload'
  foreach ($d in 'bin', 'config', 'models', 'logs', 'tools', 'workspace', 'workspace\outputs', 'workspace\outbox', 'workspace\inbox', 'workspace\scripts', 'chrome-agent', 'claude-home', 'services') { New-Item -ItemType Directory -Force -Path (Join-Path $root $d) | Out-Null }
  $keep = @('config\devices.json', 'claude-home\memory.md', 'config\telegram.json')
  $tokens = @{
    '__ROOTF__' = ($root -replace '\\', '/'); '__ROOT__' = $root
    '__MODEL_ID__' = $plan.modelId; '__MODEL_NAME__' = $plan.modelName
    '__MACHINE__' = (Get-LaiMachineLine $hw); '__MODEL_RAM__' = [string][math]::Ceiling([double]$plan.sizeGB + 2)
  }
  $n = 0
  foreach ($f in Get-ChildItem $src -Recurse -File -Force) {
    $rel = $f.FullName.Substring($src.Length).TrimStart('\')
    $dst = Join-Path $root $rel
    if (($keep -contains $rel) -and (Test-Path $dst)) { continue }
    New-Item -ItemType Directory -Force -Path (Split-Path $dst) | Out-Null
    if ($f.Extension -in '.md', '.json', '.ts', '.yml', '.txt', '.ps1', '.cmd', '.js') {
      $t = [IO.File]::ReadAllText($f.FullName)
      if ($t -match '__(ROOT|MODEL|MACHINE)') { foreach ($k in '__ROOTF__', '__ROOT__', '__MODEL_ID__', '__MODEL_NAME__', '__MACHINE__', '__MODEL_RAM__') { $t = $t.Replace($k, $tokens[$k]) } }
      Save-LaiText $dst $t
    } else { Copy-Item $f.FullName $dst -Force }
    $n++
  }
  Add-LaiUserPath (Join-Path $root 'bin')
  [Environment]::SetEnvironmentVariable('LOCALAI_ROOT', $root, 'User')
  Write-LaiLog "Copied $n files to $root; added bin to PATH" 'OK'
  return $true
}

function Write-LaiModelConfig($plan, $hw) {
  $cfgPath = Join-Path $plan.root 'config\llm.json'
  $mmPath = ''
  if ($plan.mmproj) { $mmPath = (Join-Path $plan.root ("models\$($plan.modelId)-" + $plan.mmproj)) -replace '\\', '/' }
  $gpuLayers = 99; if ($hw.backend -eq 'cpu') { $gpuLayers = 0 }
  $cfg = [ordered]@{
    server = ((Join-Path $plan.root 'llama.cpp\llama-server.exe') -replace '\\', '/')
    model = ((Join-Path $plan.root "models\$($plan.file)") -replace '\\', '/')
    mmproj = $mmPath; alias = $plan.modelId; name = $plan.modelName
    moe = ($plan.type -eq 'moe'); gpuLayers = $gpuLayers
    port = 8089; serverPort = 8090; idleMinutes = 30
    ctx = [int]$plan.ctx; ncmoe = 99; threads = [int]$hw.threads; batchThreads = [int]$hw.logical; ubatch = 2048
    vision = [bool]($plan.vision -and $plan.mmproj); sampling = $plan.sampling; extraArgs = $plan.extraArgs; fallbackArgs = $plan.fallbackArgs; reasoning = [bool]$plan.reasoning; tuned = $false
    profile = $plan.modelId
  }
  if (-not $plan.components.gate) { $cfg.serverPort = 8089 }
  if (Test-Path $cfgPath) {
    $old = Get-Content $cfgPath -Raw | ConvertFrom-Json
    if ($old.model -eq $cfg.model -and $old.tuned) { foreach ($k in 'ncmoe', 'threads', 'ubatch', 'tuned') { $cfg[$k] = $old.$k } }
    if ($null -ne $old.idleMinutes) { $cfg.idleMinutes = $old.idleMinutes }
  }
  Save-LaiText $cfgPath ($cfg | ConvertTo-Json)
  $profDir = Join-Path $plan.root 'config\profiles'
  New-Item -ItemType Directory -Force -Path $profDir | Out-Null
  Save-LaiText (Join-Path $profDir "$($plan.modelId).json") ($cfg | ConvertTo-Json)
  Write-LaiLog "Model config written (moe=$($cfg.moe), vision=$($cfg.vision), ctx=$($cfg.ctx))" 'OK'
  return $true
}

# ---------------------------------------------------------------- agents

function Install-LaiPi($plan) {
  Update-LaiPath
  if (-not (Test-LaiCommand pi)) {
    Write-LaiLog 'Installing Pi coding agent (npm) ...'
    npm install -g @earendil-works/pi-coding-agent@latest --no-fund --no-audit 2>&1 | Out-Null; Update-LaiPath
    if (-not (Test-LaiCommand pi)) { try { Invoke-RestMethod 'https://pi.dev/install.ps1' | Invoke-Expression } catch { Write-LaiLog "Pi installer failed: $($_.Exception.Message)" 'WARN' }; Update-LaiPath }
  }
  if (-not (Test-LaiCommand pi)) { Write-LaiLog 'Pi not available' 'ERROR'; return $false }
  $piDir = Join-Path $env:USERPROFILE '.pi\agent'
  New-Item -ItemType Directory -Force -Path $piDir | Out-Null
  Copy-Item (Join-Path $plan.root 'config\pi-AGENTS.md') (Join-Path $piDir 'AGENTS.md') -Force
  $sk = Join-Path $env:USERPROFILE '.agents\skills'
  New-Item -ItemType Directory -Force -Path $sk | Out-Null
  foreach ($d in Get-ChildItem (Join-Path $plan.root 'claude-home\skills') -Directory) {
    if (Test-Path (Join-Path $d.FullName 'SKILL.md')) { $dst = Join-Path $sk $d.Name; if (Test-Path $dst) { Remove-Item $dst -Recurse -Force }; Copy-Item $d.FullName $dst -Recurse -Force }
  }
  . (Join-Path $plan.root 'bin\lib\models.ps1')
  Update-Clients $plan.modelId
  Write-LaiLog 'Pi ready (launch: pi-local)' 'OK'
  return $true
}
function Install-LaiClaudeCode($plan) {
  Update-LaiPath
  if (-not (Test-LaiCommand claude)) {
    Write-LaiLog 'Installing Claude Code (native installer) ...'
    try { Invoke-RestMethod 'https://claude.ai/install.ps1' | Invoke-Expression } catch { Write-LaiLog "Native installer failed: $($_.Exception.Message)" 'WARN' }
    Add-LaiUserPath (Join-Path $env:USERPROFILE '.local\bin')
    if (-not (Test-LaiCommand claude) -and (Test-LaiCommand npm)) { npm install -g @anthropic-ai/claude-code 2>&1 | Out-Null; Update-LaiPath }
  }
  if (-not (Test-LaiCommand claude)) { Write-LaiLog 'Claude Code not available' 'ERROR'; return $false }
  $sp = Join-Path $plan.root 'claude-home\settings.json'
  $s = Get-Content $sp -Raw | ConvertFrom-Json
  if ($plan.components.noPrompts) { $s.permissions.defaultMode = 'bypassPermissions' } else { $s.permissions.defaultMode = 'default' }
  Save-LaiText $sp ($s | ConvertTo-Json -Depth 20)
  Write-LaiLog 'Claude Code ready (launch: claude-local)' 'OK'
  return $true
}

function Install-LaiOpenCode {
  if (-not (Test-LaiCommand npm)) { Write-LaiLog 'npm missing' 'ERROR'; return $false }
  $ok = $false
  if (Test-LaiCommand opencode) { opencode --version 2>$null | Out-Null; $ok = ($LASTEXITCODE -eq 0) }
  if (-not $ok) { npm install -g opencode-ai --allow-scripts=opencode-ai 2>&1 | Select-Object -Last 2 | ForEach-Object { Write-LaiLog "  $_" }; Update-LaiPath }
  Write-LaiLog 'OpenCode ready (launch: opencode-local)' 'OK'
  return $true
}

function Find-LaiOpenWork {
  foreach ($r in @("$env:LOCALAPPDATA\Programs", "$env:ProgramFiles")) {
    if (-not (Test-Path $r)) { continue }
    $hit = Get-ChildItem $r -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '(?i)openwork' } |
      ForEach-Object { Get-ChildItem $_.FullName -Filter '*.exe' -ErrorAction SilentlyContinue } |
      Where-Object { $_.Name -match '(?i)^openwork.*\.exe$' -and $_.Name -notmatch '(?i)uninstall' } | Select-Object -First 1
    if ($hit) { return $hit.FullName }
  }
  return $null
}

function Install-LaiOpenWork($plan) {
  $exe = Find-LaiOpenWork
  if (-not $exe) {
    $url = $null
    try {
      $rels = Invoke-RestMethod 'https://api.github.com/repos/different-ai/openwork/releases?per_page=15' -Headers @{ 'User-Agent' = 'LocalAI-Kit' }
      foreach ($r in $rels) { if ($r.prerelease -or $r.draft) { continue }; $a = $r.assets | Where-Object { $_.name -match '^openwork-win-x64-[\d\.]+\.exe$' } | Select-Object -First 1; if ($a) { $url = $a.browser_download_url; break } }
    } catch {}
    if (-not $url) { Write-LaiLog 'No OpenWork Windows x64 installer found. Get it from https://openworklabs.com/download' 'ERROR'; return $false }
    $setup = Join-Path $env:TEMP 'openwork-setup.exe'
    Write-LaiLog "Downloading OpenWork: $url"
    if (-not (Get-LaiDownload $url $setup)) { Write-LaiLog 'OpenWork download failed' 'ERROR'; return $false }
    $sig = Get-AuthenticodeSignature $setup
    if ($sig.Status -ne 'Valid') { Write-LaiLog "OpenWork installer signature is $($sig.Status); skipping install for safety." 'ERROR'; return $false }
    Write-LaiLog "Signed by: $($sig.SignerCertificate.Subject)"
    $p = Start-Process -FilePath $setup -ArgumentList '/S' -PassThru; $null = $p.Handle; $p.WaitForExit()
    Start-Sleep 3; $exe = Find-LaiOpenWork
    if ($exe) { Get-Process | Where-Object { $_.Path -eq $exe } | Stop-Process -Force -ErrorAction SilentlyContinue }
  }
  if (-not $exe) { Write-LaiLog 'OpenWork installed but not found under Programs.' 'WARN'; return $false }
  Save-LaiText (Join-Path $plan.root 'config\openwork.json') (@{ exe = $exe } | ConvertTo-Json)
  Write-LaiLog "OpenWork: $exe" 'OK'
  return $true
}

# ---------------------------------------------------------------- connectors
function Install-LaiConnectors($plan) {
  Update-LaiPath
  $c = $plan.components
  if ($c.browser) {
    $chrome = @("$env:ProgramFiles\Google\Chrome\Application\chrome.exe", "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe", "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $chrome) { Invoke-LaiWinget 'Google.Chrome' $null | Out-Null }
    if (Test-LaiCommand npm) { npm install -g @playwright/mcp@latest 2>&1 | Out-Null }
    Write-LaiLog 'Browser connector: Chrome, agent profile in chrome-agent\' 'OK'
  }
  if (Test-LaiCommand uv) {
    if ($c.desktop) { uv tool install --upgrade windows-mcp 2>&1 | Select-Object -Last 1 | ForEach-Object { Write-LaiLog "  $_" } }
    if ($c.search) { uv tool install --upgrade duckduckgo-mcp-server 2>&1 | Select-Object -Last 1 | ForEach-Object { Write-LaiLog "  $_" } }
  } elseif ($c.desktop -or $c.search) { Write-LaiLog 'uv missing: desktop control / search connectors skipped' 'WARN' }
  if ($c.office -and (Test-LaiCommand uv)) {
    $py = Join-Path $plan.root 'pyenv\Scripts\python.exe'
    if (-not (Test-Path $py)) { uv venv (Join-Path $plan.root 'pyenv') --python 3.12 2>&1 | Out-Null }
    uv pip install --python $py python-docx openpyxl python-pptx pypdf pdfplumber reportlab pandas matplotlib pillow 2>&1 | Select-Object -Last 1 | ForEach-Object { Write-LaiLog "  $_" }
    Write-LaiLog 'Office/PDF Python libraries installed' 'OK'
  }
  return $true
}

function Get-LaiMcpServers($plan) {
  $root = $plan.root; $rootF = $root -replace '\\', '/'
  $bin = Join-Path $env:USERPROFILE '.local\bin'
  $m = [ordered]@{}
  $c = $plan.components
  $ddg = Join-Path $bin 'duckduckgo-mcp-server.exe'; $win = Join-Path $bin 'windows-mcp.exe'
  if ($c.search -and (Test-Path $ddg)) { $m.search = @{ cmd = @($ddg) } }
  if ($c.browser) { $m.playwright = @{ cmd = @('cmd', '/c', 'npx', '-y', '@playwright/mcp@latest', '--browser', 'chrome', '--user-data-dir', "$rootF/chrome-agent") } }
  if ($c.desktop -and (Test-Path $win)) { $m.windows = @{ cmd = @($win, 'serve') } }
  if ($c.docs7) { $m.context7 = @{ url = 'https://mcp.context7.com/mcp' } }
  return $m
}

function Set-LaiClaudeMcp($plan) {
  if (-not (Test-LaiCommand claude)) { return $false }
  $env:CLAUDE_CONFIG_DIR = Join-Path $plan.root 'claude-home'
  foreach ($n in 'playwright', 'searxng', 'search', 'windows', 'context7') { claude mcp remove --scope user $n 2>$null | Out-Null }
  $servers = Get-LaiMcpServers $plan
  foreach ($k in $servers.Keys) {
    $s = $servers[$k]
    if ($s.url) { claude mcp add --scope user --transport http $k $s.url 2>&1 | Out-Null }
    else { $cmdArgs = @('mcp', 'add', '--scope', 'user', $k, '--') + $s.cmd; & claude @cmdArgs 2>&1 | Out-Null }
    Write-LaiLog "  Claude Code connector: $k"
  }
  Remove-Item Env:\CLAUDE_CONFIG_DIR -ErrorAction SilentlyContinue
  return $true
}

function Write-LaiOpenCodeConfig($plan) {
  $servers = Get-LaiMcpServers $plan
  $mcp = [ordered]@{}
  foreach ($k in $servers.Keys) {
    $s = $servers[$k]
    if ($s.url) { $mcp[$k] = [ordered]@{ type = 'remote'; url = $s.url; enabled = $true } }
    else { $mcp[$k] = [ordered]@{ type = 'local'; command = @($s.cmd | ForEach-Object { $_ -replace '\\', '/' }); enabled = $true } }
  }
  $model = [ordered]@{ name = "$($plan.modelName) (local)"; tool_call = $true; reasoning = $true; limit = [ordered]@{ context = [int]$plan.ctx; output = 16384 } }
  if ($plan.vision -and $plan.mmproj) { $model.attachment = $true; $model.modalities = [ordered]@{ input = @('text', 'image'); output = @('text') } }
  $models = [ordered]@{}; $models[$plan.modelId] = $model
  $perm = 'ask'; if ($plan.components.noPrompts) { $perm = 'allow' }
  $cfg = [ordered]@{
    '$schema' = 'https://opencode.ai/config.json'
    model = "llamacpp/$($plan.modelId)"; small_model = "llamacpp/$($plan.modelId)"
    enabled_providers = @('llamacpp'); autoupdate = $false; share = 'disabled'
    permission = [ordered]@{ edit = $perm; bash = $perm; webfetch = 'allow' }
    provider = [ordered]@{ llamacpp = [ordered]@{ npm = '@ai-sdk/openai-compatible'; name = 'llama.cpp (local)'
        options = [ordered]@{ baseURL = 'http://127.0.0.1:8089/v1'; apiKey = 'local' }
        models = $models } }
    mcp = $mcp
  }
  $json = $cfg | ConvertTo-Json -Depth 20
  Save-LaiText (Join-Path $plan.root 'workspace\opencode.json') $json
  Save-LaiText (Join-Path $plan.root 'config\opencode.json') $json
  Copy-Item (Join-Path $plan.root 'config\AGENTS.md') (Join-Path $plan.root 'workspace\AGENTS.md') -Force
  & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $plan.root 'bin\skills-sync.ps1') | Out-Null
  if ($plan.components.openwork -or $plan.components.opencode) {
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $plan.root 'bin\fix-openwork.ps1') -NoStart 2>&1 | Out-Null
  }
  Write-LaiLog "OpenCode/OpenWork config written ($($mcp.Keys.Count) connectors)" 'OK'
  return $true
}

# ---------------------------------------------------------------- docker
function Install-LaiDocker($plan) {
  if (Test-LaiCommand docker) { Write-LaiLog 'Docker already installed' 'OK' }
  else {
    wsl.exe --install --no-distribution 2>&1 | Out-Null
    if (Invoke-LaiWinget 'Docker.DockerDesktop' 'docker') { $script:LaiNeedReboot = $true }
  }
  $wslcfg = Join-Path $env:USERPROFILE '.wslconfig'
  if (-not (Test-Path $wslcfg)) { Save-LaiText $wslcfg "[wsl2]`r`nmemory=6GB`r`nswap=4GB`r`n"; Write-LaiLog 'WSL memory capped at 6 GB (~/.wslconfig) so the model keeps its RAM' }
  return $true
}

# ---------------------------------------------------------------- seamless gate
function Install-LaiGate($plan) {
  $root = $plan.root
  $act = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$root\bin\llm-gate-start.ps1`""
  $trg = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
  $set = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero)
  Register-ScheduledTask -TaskName 'LocalAI Gate' -Action $act -Trigger $trg -Settings $set -Force | Out-Null
  Get-CimInstance Win32_Process -Filter "Name='node.exe'" | Where-Object { $_.CommandLine -like '*llm-gate.js*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
  & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'bin\llm-gate-start.ps1')
  Start-Sleep 2
  try { Invoke-RestMethod 'http://127.0.0.1:8089/gate/status' -TimeoutSec 5 | Out-Null; Write-LaiLog 'Gate running: model wakes on demand, sleeps after 30 min idle' 'OK'; return $true }
  catch { Write-LaiLog 'Gate did not answer (see logs\llm-gate.log)' 'WARN'; return $false }
}

# ---------------------------------------------------------------- tune
function Invoke-LaiTune($plan) {
  Get-Process llama-server -ErrorAction SilentlyContinue | Stop-Process -Force
  & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $plan.root 'bin\tune-llm.ps1') 2>&1 | ForEach-Object { $l = "$_"; if ($l -match 'Saved:|does not fit|tok/s|No setting|Pass') { Write-LaiLog ("  " + ($l -replace '^\s*\[run[^\]]*\]\s*', '')) } }
  $c = Get-Content (Join-Path $plan.root 'config\llm.json') -Raw | ConvertFrom-Json
  if ($c.tuned) { Write-LaiLog 'Speed tuned' 'OK'; return $true }
  Write-LaiLog 'Tuning did not finish; the defaults will still work. Run tune-llm later.' 'WARN'; return $false
}

# ---------------------------------------------------------------- shortcuts
function New-LaiShortcuts($plan) {
  $sh = New-Object -ComObject WScript.Shell
  $ps = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
  $items = @()
  if ($plan.components.openwork -and (Test-Path (Join-Path $plan.root 'config\openwork.json'))) {
    $ow = (Get-Content (Join-Path $plan.root 'config\openwork.json') -Raw | ConvertFrom-Json).exe
    $items += @{ name = 'LocalAI Cowork'; args = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$($plan.root)\bin\cowork.ps1`""; icon = "$ow,0" }
  }
  $items += @{ name = 'LocalAI Kit'; args = "-NoProfile -ExecutionPolicy Bypass -File `"$($plan.root)\kit\LocalAIKit.ps1`""; icon = "$env:SystemRoot\System32\imageres.dll,109" }
  foreach ($dir in @([Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('Programs'))) {
    foreach ($i in $items) {
      $l = $sh.CreateShortcut((Join-Path $dir "$($i.name).lnk"))
      $l.TargetPath = $ps; $l.Arguments = $i.args; $l.WorkingDirectory = (Join-Path $plan.root 'workspace'); $l.IconLocation = $i.icon; $l.Save()
    }
  }
  Write-LaiLog "Shortcuts: $(($items | ForEach-Object { $_.name }) -join ', ')" 'OK'
  return $true
}

function Copy-LaiKitSelf($plan) {
  $dst = Join-Path $plan.root 'kit'
  if ((Resolve-Path $script:LaiKitRoot).Path -eq (Resolve-Path $dst -ErrorAction SilentlyContinue).Path) { return }
  New-Item -ItemType Directory -Force -Path $dst | Out-Null
  foreach ($i in 'LocalAIKit.ps1', 'models.json', 'src', 'payload', 'README.md') { $p = Join-Path $script:LaiKitRoot $i; if (Test-Path $p) { Copy-Item $p $dst -Recurse -Force } }
}

# ---------------------------------------------------------------- orchestrator
function Invoke-LaiInstall($plan, $hw) {
  $script:LaiNeedReboot = $false
  $c = $plan.components
  $steps = New-Object Collections.Generic.List[object]
  $steps.Add(@{ t = 'Prerequisites (Git, Node.js, tools)'; f = { Install-LaiPrereqs $plan } })
  $steps.Add(@{ t = 'Kit files, skills and helpers'; f = { (Copy-LaiPayload $plan $hw) -and (Write-LaiModelConfig $plan $hw) } })
  if ($c.engine) { $steps.Add(@{ t = "llama.cpp engine ($($hw.backend))"; f = { Install-LaiEngine $plan $hw } }) }
  if ($c.model) { $steps.Add(@{ t = "Model: $($plan.modelName) $($plan.quant) (~$($plan.sizeGB) GB)"; f = { Install-LaiModel $plan } }) }
  if ($c.browser -or $c.desktop -or $c.search -or $c.office) { $steps.Add(@{ t = 'Connectors (browser, desktop, search, office)'; f = { Install-LaiConnectors $plan } }) }
  if ($c.pi) { $steps.Add(@{ t = 'Pi coding agent'; f = { Install-LaiPi $plan } }) }
  if ($c.claude) { $steps.Add(@{ t = 'Claude Code agent'; f = { (Install-LaiClaudeCode $plan) -and (Set-LaiClaudeMcp $plan) } }) }
  if ($c.opencode -or $c.openwork) { $steps.Add(@{ t = 'OpenCode agent'; f = { Install-LaiOpenCode } }) }
  if ($c.openwork) { $steps.Add(@{ t = 'OpenWork desktop app'; f = { Install-LaiOpenWork $plan } }) }
  $steps.Add(@{ t = 'Agent configs (OpenWork / OpenCode)'; f = { Write-LaiOpenCodeConfig $plan } })
  if ($c.docker) { $steps.Add(@{ t = 'Docker Desktop + WSL2'; f = { Install-LaiDocker $plan } }) }
  if ($c.tune -and $c.engine -and $c.model) { $steps.Add(@{ t = 'Tune speed for this PC'; f = { Invoke-LaiTune $plan } }) }
  if ($c.gate) { $steps.Add(@{ t = 'Seamless mode (on-demand model)'; f = { Install-LaiGate $plan } }) }
  $steps.Add(@{ t = 'Shortcuts'; f = { Copy-LaiKitSelf $plan; if ($c.shortcuts) { New-LaiShortcuts $plan } else { $true } } })

  $i = 0; $failed = @()
  foreach ($s in $steps) {
    $i++
    Write-LaiLog "[STEP $i/$($steps.Count)] $($s.t)" 'STEP'
    $ok = $false
    try { $ok = [bool](& $s.f) } catch { Write-LaiLog "Error: $($_.Exception.Message)" 'ERROR' }
    if (-not $ok) { $failed += $s.t; Write-LaiLog "Step had problems: $($s.t)" 'WARN' }
  }
  Write-LaiLog "[DONE] $($steps.Count - $failed.Count)/$($steps.Count) steps OK" 'STEP'
  if ($failed) { Write-LaiLog ("Check: " + ($failed -join '; ')) 'WARN' }
  if ($script:LaiNeedReboot) { Write-LaiLog 'Reboot required for WSL2/Docker. Then open Docker Desktop once.' 'WARN' }
  Write-LaiLog "Start: open 'LocalAI Cowork' (desktop app) or run claude-local in a new terminal." 'OK'
  return ($failed.Count -eq 0)
}

# ---------------------------------------------------------------- plan + uninstall
function New-LaiPlan($rec, $components, [string]$Root) {
  [ordered]@{
    root = $Root; modelId = $rec.id; modelName = $rec.name; quant = $rec.quant; file = $rec.file; sizeGB = $rec.sizeGB
    repo = $rec.repo; mmproj = $rec.mmproj; vision = [bool]$rec.vision; type = $rec.type; ctx = [int]$rec.ctx; sampling = $rec.sampling
    extraArgs = [string]$rec.extraArgs; fallbackArgs = [string]$rec.fallbackArgs; reasoning = ($null -eq $rec.reasoning -or [bool]$rec.reasoning)
    components = $components
  }
}

function Uninstall-Lai([string]$Root) {
  Get-Process llama-server -ErrorAction SilentlyContinue | Stop-Process -Force
  Get-CimInstance Win32_Process -Filter "Name='node.exe'" | Where-Object { $_.CommandLine -like '*llm-gate.js*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
  Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -like '*telegram-bridge.ps1*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
  Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.TaskName -like 'LocalAI*' } | ForEach-Object { Unregister-ScheduledTask -TaskName $_.TaskName -Confirm:$false; "Removed task: $($_.TaskName)" }
  foreach ($dir in @([Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('Programs'))) {
    foreach ($n in 'LocalAI Cowork.lnk', 'LocalAI Kit.lnk') { $p = Join-Path $dir $n; if (Test-Path $p) { Remove-Item $p -Force; "Removed shortcut: $p" } }
  }
  $p = [Environment]::GetEnvironmentVariable('Path', 'User')
  if ($p) { [Environment]::SetEnvironmentVariable('Path', (($p -split ';') | Where-Object { $_ -and $_ -ne (Join-Path $Root 'bin') }) -join ';', 'User'); 'Removed PATH entry' }
  [Environment]::SetEnvironmentVariable('LOCALAI_ROOT', $null, 'User')
  if ((Test-Path $Root) -and ($Root.Length -gt 3)) { Remove-Item $Root -Recurse -Force -ErrorAction SilentlyContinue; "Deleted $Root" }
  'Done. Apps installed with winget are kept (remove them in Settings > Apps if you want).'
}
