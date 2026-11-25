# Hardware detection for LocalAI Kit
function Get-LaiVramFromRegistry([string]$Name) {
  $base = 'HKLM:\SYSTEM\ControlSet001\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
  foreach ($k in (Get-ChildItem $base -ErrorAction SilentlyContinue)) {
    $p = Get-ItemProperty $k.PSPath -ErrorAction SilentlyContinue
    if ($p -and $p.DriverDesc -eq $Name) {
      $v = $p.'HardwareInformation.qwMemorySize'
      if ($null -eq $v) { $v = $p.'HardwareInformation.MemorySize' }
      if ($v -is [byte[]]) { if ($v.Length -ge 8) { $v = [BitConverter]::ToUInt64($v, 0) } else { $v = [BitConverter]::ToUInt32($v, 0) } }
      if ($v) { return [math]::Round([double]$v / 1GB, 1) }
    }
  }
  return $null
}

function Get-LaiHardware {
  $cs = Get-CimInstance Win32_ComputerSystem
  $os = Get-CimInstance Win32_OperatingSystem
  $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
  $ramGB = [math]::Round($cs.TotalPhysicalMemory / 1GB)

  $smi = $null
  foreach ($c in @((Get-Command nvidia-smi -ErrorAction SilentlyContinue).Source, "$env:SystemRoot\System32\nvidia-smi.exe", "$env:ProgramFiles\NVIDIA Corporation\NVSMI\nvidia-smi.exe")) { if ($c -and (Test-Path $c)) { $smi = $c; break } }
  if (-not $smi) { $f = Get-ChildItem "$env:SystemRoot\System32\DriverStore\FileRepository" -Filter nvidia-smi.exe -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1; if ($f) { $smi = $f.FullName } }
  $nv = @{}; $cudaVer = $null
  if ($smi) {
    $q = & $smi --query-gpu=name,memory.total --format=csv,noheader,nounits 2>$null
    foreach ($l in $q) { $parts = $l -split ','; if ($parts.Count -ge 2) { $nv[$parts[0].Trim()] = [math]::Round([double]$parts[1] / 1024, 1) } }
    $o = (& $smi 2>$null | Out-String); if ($o -match 'CUDA Version:\s*([\d\.]+)') { $cudaVer = $Matches[1] }
  }

  $gpus = @()
  foreach ($v in Get-CimInstance Win32_VideoController) {
    $name = [string]$v.Name
    $vendor = 'Other'
    if ($name -match 'NVIDIA') { $vendor = 'NVIDIA' } elseif ($name -match 'AMD|Radeon') { $vendor = 'AMD' } elseif ($name -match 'Intel') { $vendor = 'Intel' }
    if ($name -match 'Microsoft Basic|Remote Display|Virtual|Parsec|Meta') { continue }
    $vram = $null
    foreach ($k in $nv.Keys) { if ($name -like "*$k*" -or $k -like "*$name*") { $vram = $nv[$k] } }
    if (-not $vram) { $vram = Get-LaiVramFromRegistry $name }
    if (-not $vram -and $v.AdapterRAM) { $vram = [math]::Round([double]$v.AdapterRAM / 1GB, 1) }
    $integrated = $false
    if ($vendor -eq 'Intel' -and $name -notmatch 'Arc\(TM\) [AB]\d{3}|Arc [AB]\d{3}') { $integrated = $true }
    if ($vendor -eq 'AMD' -and $name -match 'Radeon\(TM\) Graphics$|Radeon Graphics$|Vega \d+ Graphics') { $integrated = $true }
    $driver = [string]$v.DriverVersion
    $gpus += [pscustomobject]@{ name = $name; vendor = $vendor; vramGB = $vram; integrated = $integrated; driver = $driver }
  }
  $dedicated = @($gpus | Where-Object { -not $_.integrated -and $_.vramGB })
  $primary = $dedicated | Sort-Object vramGB -Descending | Select-Object -First 1
  $backend = 'cpu'
  if ($primary) { if ($primary.vendor -eq 'NVIDIA') { $backend = 'cuda' } elseif ($primary.vendor -in 'AMD', 'Intel') { $backend = 'vulkan' } }

  $cores = [int]$cpu.NumberOfCores; $logical = [int]$cpu.NumberOfLogicalProcessors
  $hybrid = ($cpu.Name -match 'Core\(TM\) Ultra|Core Ultra|i[3579]-1[2-5]\d{3}')
  $threads = $cores; if ($hybrid) { $threads = [math]::Max(4, [math]::Round($cores * 0.4)) }
  $threads = [math]::Min([math]::Max($threads, 2), 16)

  $sysDrive = $env:SystemDrive.TrimEnd(':')
  $freeGB = [math]::Round((Get-PSDrive $sysDrive).Free / 1GB)
  [pscustomobject]@{
    computer = $env:COMPUTERNAME
    os = "$($os.Caption) ($($os.BuildNumber))"
    cpu = ($cpu.Name -replace '\s+', ' ').Trim()
    cores = $cores; logical = $logical; hybrid = $hybrid; threads = [int]$threads
    ramGB = $ramGB
    gpus = $gpus
    gpu = $primary
    vramGB = $(if ($primary) { [double]$primary.vramGB } else { 0 })
    backend = $backend
    cudaVersion = $cudaVer
    freeGB = $freeGB
    model = "$($cs.Manufacturer) $($cs.Model)".Trim()
  }
}

function Format-LaiHardware($hw) {
  $g = ($hw.gpus | ForEach-Object { $t = 'dedicated'; if ($_.integrated) { $t = 'integrated' }; "$($_.name) ($t$(if ($_.vramGB) { ", $($_.vramGB) GB" }))" }) -join '; '
  @(
    "Computer : $($hw.model) ($($hw.computer))",
    "OS       : $($hw.os)",
    "CPU      : $($hw.cpu), $($hw.cores) cores / $($hw.logical) threads",
    "RAM      : $($hw.ramGB) GB",
    "GPU      : $g",
    "Engine   : $($hw.backend.ToUpper())$(if ($hw.cudaVersion) { " (driver CUDA $($hw.cudaVersion))" })",
    "Disk     : $($hw.freeGB) GB free on $env:SystemDrive"
  ) -join "`r`n"
}

function Get-LaiMachineLine($hw) {
  $g = ($hw.gpus | ForEach-Object { if ($_.vramGB -and -not $_.integrated) { "$($_.name) $($_.vramGB) GB (runs you)" } else { "$($_.name)" } }) -join ', '
  "$($hw.os), $($hw.model): $($hw.cpu), $($hw.ramGB) GB RAM, $g."
}
