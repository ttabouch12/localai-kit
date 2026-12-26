# Shared helpers: model profiles and client configs (Pi, OpenCode/OpenWork, Claude Code).
$LaiRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$ProfDir = Join-Path $LaiRoot 'config\profiles'
$LlmJson = Join-Path $LaiRoot 'config\llm.json'
$PiDir = Join-Path $env:USERPROFILE '.pi\agent'

function Write-JsonFile([string]$Path, $Obj) {
  $dir = Split-Path $Path -Parent
  if ($dir) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
  [IO.File]::WriteAllText($Path, ($Obj | ConvertTo-Json -Depth 30), (New-Object Text.UTF8Encoding($false)))
}
function Read-JsonFile([string]$Path) {
  if (-not (Test-Path $Path)) { return $null }
  $t = [IO.File]::ReadAllText($Path).TrimStart([char]0xFEFF)
  if (-not $t.Trim()) { return $null }
  return ($t | ConvertFrom-Json)
}
function Set-Prop($Obj, [string]$Name, $Value) {
  if ($Obj.PSObject.Properties[$Name]) { $Obj.$Name = $Value } else { $Obj | Add-Member -NotePropertyName $Name -NotePropertyValue $Value }
}

function Get-Profiles {
  $list = @()
  foreach ($f in Get-ChildItem $ProfDir -Filter *.json -ErrorAction SilentlyContinue) {
    $p = Read-JsonFile $f.FullName
    if ($p -and (Test-Path $p.model)) { $list += $p }
  }
  return $list
}

function Save-ActiveProfile {
  # keep tuned values (ncmoe, threads) of the active profile
  $cur = Read-JsonFile $LlmJson
  if ($cur -and $cur.profile) { Write-JsonFile (Join-Path $ProfDir "$($cur.profile).json") $cur }
}

# Write every client config so all profiles are listed and $Default is the default.
function Update-Clients([string]$Default) {
  $profiles = @(Get-Profiles)
  $def = $profiles | Where-Object { $_.profile -eq $Default } | Select-Object -First 1
  if (-not $def) { $def = $profiles | Select-Object -First 1 }

  # --- Pi: ~/.pi/agent/models.json + settings.json
  $models = @()
  foreach ($p in $profiles) {
    $inp = @('text'); if ($p.vision -and $p.mmproj -and (Test-Path $p.mmproj)) { $inp = @('text', 'image') }
    $models += [ordered]@{
      id = $p.alias; name = "$($p.name) (local)"; reasoning = [bool]$p.reasoning; input = $inp
      cost = [ordered]@{ input = 0; output = 0; cacheRead = 0; cacheWrite = 0 }
      contextWindow = [int]$p.ctx; maxTokens = 32768
    }
  }
  $models += [ordered]@{ id = 'auto'; name = 'Auto (gate picks the model)'; reasoning = $false; input = @('text'); cost = [ordered]@{ input = 0; output = 0; cacheRead = 0; cacheWrite = 0 }; contextWindow = 32768; maxTokens = 32768 }
  $piModels = [ordered]@{
    '$schema' = 'https://pi.dev/schemas/models.schema.json'
    providers = [ordered]@{
      local = [ordered]@{
        name = 'llama.cpp (local)'; baseUrl = 'http://127.0.0.1:8089/v1'; apiKey = 'local'; api = 'openai-completions'
        compat = [ordered]@{ supportsDeveloperRole = $false; supportsReasoningEffort = $false; supportsStore = $false; maxTokensField = 'max_tokens' }
        models = $models
      }
    }
  }
  Write-JsonFile (Join-Path $PiDir 'models.json') $piModels
  $sp = Join-Path $PiDir 'settings.json'
  $s = Read-JsonFile $sp; if (-not $s) { $s = New-Object psobject }
  Set-Prop $s 'defaultProvider' 'local'
  Set-Prop $s 'defaultModel' $def.alias
  $lvl = 'off'; if ($def.reasoning) { $lvl = 'medium' }
  Set-Prop $s 'defaultThinkingLevel' $lvl
  Write-JsonFile $sp $s

  # --- OpenCode / OpenWork configs
  $ocFiles = @(
    (Join-Path $LaiRoot 'config\opencode.json'),
    (Join-Path $LaiRoot 'workspace\opencode.json'),
    (Join-Path $LaiRoot 'config\openwork.opencode.template.json'),
    (Join-Path $env:USERPROFILE '.config\opencode\opencode.json')
  )
  foreach ($f in $ocFiles) {
    $oc = Read-JsonFile $f
    if (-not $oc -or -not $oc.provider -or -not $oc.provider.llamacpp) { continue }
    $m = New-Object psobject
    foreach ($p in $profiles) {
      $entry = [ordered]@{ name = "$($p.name) (local)"; tool_call = $true; reasoning = [bool]$p.reasoning; limit = [ordered]@{ context = [int]$p.ctx; output = 8192 } }
      $m | Add-Member -NotePropertyName $p.alias -NotePropertyValue $entry
    }
    $m | Add-Member -NotePropertyName 'auto' -NotePropertyValue ([ordered]@{ name = 'Auto (gate picks the model)'; tool_call = $true; reasoning = $false; limit = [ordered]@{ context = 32768; output = 8192 } })
    $oc.provider.llamacpp.models = $m
    Set-Prop $oc 'model' "llamacpp/$($def.alias)"
    Set-Prop $oc 'small_model' "llamacpp/$($def.alias)"
    Write-JsonFile $f $oc
  }

  # --- Claude Code (claude-local): compact before the smaller window fills
  $cs = Join-Path $LaiRoot 'claude-home\settings.json'
  $c = Read-JsonFile $cs
  if ($c -and $c.env) {
    Set-Prop $c.env 'CLAUDE_CODE_AUTO_COMPACT_WINDOW' "$([int]([int]$def.ctx * 0.75))"
    foreach ($k in 'ANTHROPIC_MODEL', 'ANTHROPIC_DEFAULT_OPUS_MODEL', 'ANTHROPIC_DEFAULT_SONNET_MODEL', 'ANTHROPIC_DEFAULT_HAIKU_MODEL', 'ANTHROPIC_DEFAULT_FABLE_MODEL') { Set-Prop $c.env $k $def.alias }
    Set-Prop $c.env 'CLAUDE_CODE_MAX_OUTPUT_TOKENS' '8192'
    Write-JsonFile $cs $c
  }
}

function Use-Profile([string]$Name) {
  $pf = Join-Path $ProfDir "$Name.json"
  if (-not (Test-Path $pf)) { throw "No profile '$Name'. Have: $((Get-ChildItem $ProfDir -Filter *.json).BaseName -join ', ')" }
  Save-ActiveProfile   # first, so tuned values of the active profile are kept when re-selecting it
  $p = Read-JsonFile $pf
  if (-not (Test-Path $p.model)) { throw "Model file missing: $($p.model)" }
  Write-JsonFile $LlmJson $p
  & (Join-Path (Split-Path $PSScriptRoot -Parent) 'stop-llm.ps1') | Out-Null
  Update-Clients $Name
}

