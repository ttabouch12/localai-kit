# Speed tests for the scan: disks, memory, CPU features, NPU. Small and quick (about 10 s per disk), no extra tools needed.
function Initialize-LaiNative {
  if ('Lai.Speed' -as [type]) { return $true }
  try {
    Add-Type -TypeDefinition @'
using System; using System.Diagnostics; using System.Runtime.InteropServices; using System.Threading;
namespace Lai { public static class Speed {
  [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)] static extern IntPtr CreateFile(string n, uint a, uint s, IntPtr p, uint c, uint f, IntPtr t);
  [DllImport("kernel32.dll", SetLastError=true)] static extern bool WriteFile(IntPtr h, IntPtr b, uint n, out uint w, IntPtr o);
  [DllImport("kernel32.dll", SetLastError=true)] static extern bool ReadFile(IntPtr h, IntPtr b, uint n, out uint r, IntPtr o);
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
  [DllImport("kernel32.dll")] static extern IntPtr VirtualAlloc(IntPtr a, UIntPtr s, uint t, uint p);
  [DllImport("kernel32.dll")] static extern bool VirtualFree(IntPtr a, UIntPtr s, uint t);
  [DllImport("kernel32.dll")] public static extern bool IsProcessorFeaturePresent(uint f);
  [DllImport("msvcrt.dll", CallingConvention=CallingConvention.Cdecl)] static extern IntPtr memcpy(IntPtr d, IntPtr s, UIntPtr n);
  // returns { write MB/s, read MB/s } with the Windows file cache switched off
  public static double[] Disk(string path, int mb, double maxSec) {
    const int B = 4 * 1024 * 1024; IntPtr buf = VirtualAlloc(IntPtr.Zero, (UIntPtr)B, 0x3000, 4); byte[] rnd = new byte[B]; new Random(7).NextBytes(rnd); Marshal.Copy(rnd, 0, buf, B);
    double[] r = new double[2]; uint n;
    try {
      IntPtr h = CreateFile(path, 0x40000000, 0, IntPtr.Zero, 2, 0xA0000000, IntPtr.Zero); if (h == new IntPtr(-1)) return r;
      Stopwatch sw = Stopwatch.StartNew(); long done = 0; for (int i = 0; i < mb / 4 && sw.Elapsed.TotalSeconds < maxSec; i++) { if (!WriteFile(h, buf, B, out n, IntPtr.Zero)) break; done += n; }
      r[0] = done / 1048576.0 / sw.Elapsed.TotalSeconds; CloseHandle(h);
      h = CreateFile(path, 0x80000000, 1, IntPtr.Zero, 3, 0x20000000, IntPtr.Zero); if (h == new IntPtr(-1)) return r;
      sw = Stopwatch.StartNew(); done = 0; while (sw.Elapsed.TotalSeconds < maxSec) { if (!ReadFile(h, buf, B, out n, IntPtr.Zero) || n == 0) break; done += n; }
      r[1] = done / 1048576.0 / sw.Elapsed.TotalSeconds; CloseHandle(h);
    } finally { VirtualFree(buf, UIntPtr.Zero, 0x8000); }
    return r;
  }
  // memory copy speed in GB/s (bytes read + written), several threads
  public static double Memory(int threads) {
    const int S = 64 * 1024 * 1024; Thread[] t = new Thread[threads]; long total = 0; ManualResetEvent go = new ManualResetEvent(false); IntPtr[] a = new IntPtr[threads], b = new IntPtr[threads]; byte[] z = new byte[S];
    for (int i = 0; i < threads; i++) { a[i] = VirtualAlloc(IntPtr.Zero, (UIntPtr)S, 0x3000, 4); b[i] = VirtualAlloc(IntPtr.Zero, (UIntPtr)S, 0x3000, 4); if (a[i] == IntPtr.Zero || b[i] == IntPtr.Zero) return 0; Marshal.Copy(z, 0, a[i], S); Marshal.Copy(z, 0, b[i], S); }
    for (int i = 0; i < threads; i++) { int k = i; t[i] = new Thread(delegate() { go.WaitOne(); Stopwatch w = Stopwatch.StartNew(); long d = 0; while (w.Elapsed.TotalSeconds < 1.0) { memcpy(b[k], a[k], (UIntPtr)S); d += 2L * S; } Interlocked.Add(ref total, d); }); t[i].Start(); }
    Stopwatch sw = Stopwatch.StartNew(); go.Set(); for (int i = 0; i < threads; i++) t[i].Join(); double sec = sw.Elapsed.TotalSeconds;
    for (int i = 0; i < threads; i++) { VirtualFree(a[i], UIntPtr.Zero, 0x8000); VirtualFree(b[i], UIntPtr.Zero, 0x8000); }
    return total / 1e9 / sec;
  }
} }
'@
    return $true
  } catch { Write-Verbose $_; return $false }
}

function Get-LaiNpu {
  $n = @(Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'AI Boost|\bNPU\b|Hexagon.*(NPU|DSP)|Ryzen.*AI|Neural Process' -and $_.Name -notmatch 'driver|extension' }) | Select-Object -First 1
  if (-not $n) { return $null }
  $v = 'Other'; if ($n.Name -match 'Intel|AI Boost') { $v = 'Intel' } elseif ($n.Name -match 'AMD|Ryzen|NPU Compute') { $v = 'AMD' } elseif ($n.Name -match 'Qualcomm|Hexagon|Snapdragon') { $v = 'Qualcomm' }
  return [pscustomobject]@{ name = [string]$n.Name; vendor = $v; usable = ($v -eq 'Intel') }   # only Intel NPUs run our helper model today
}

function Get-LaiDisks([switch]$NoTest) {
  $native = Initialize-LaiNative; $out = @()
  foreach ($d in Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction SilentlyContinue) {
    $kind = ''; try { $kind = [string](Get-Partition -DriveLetter $d.DeviceID[0] -ErrorAction Stop | Get-Disk | Get-PhysicalDisk -ErrorAction Stop | Select-Object -First 1 | ForEach-Object { "$($_.BusType) $($_.MediaType)" }) } catch {}
    $r = @(0, 0); $free = [math]::Round($d.FreeSpace / 1GB)
    if ($native -and -not $NoTest -and $free -ge 5) {
      $f = if ($d.DeviceID -eq $env:SystemDrive) { Join-Path $env:TEMP 'lai-disktest.bin' } else { "$($d.DeviceID)\lai-disktest.bin" }
      try { $r = [Lai.Speed]::Disk($f, 1024, 4) } catch {} finally { Remove-Item $f -Force -ErrorAction SilentlyContinue }
    }
    $out += [pscustomobject]@{ drive = $d.DeviceID; freeGB = $free; totalGB = [math]::Round($d.Size / 1GB); type = $kind.Trim(); writeMBs = [int]$r[0]; readMBs = [int]$r[1] }
  }
  return $out
}

# Full scan = hardware + speeds. -Simulate "vram=8;ram=32;gpu=NVIDIA;npu=Intel;rambw=70;disk=500" pretends to be another PC.
function Get-LaiFullScan([string]$Simulate, [switch]$NoDiskTest) {
  $hw = Get-LaiHardware
  $add = { param($k, $v) $hw | Add-Member -NotePropertyName $k -NotePropertyValue $v -Force }
  if ($Simulate) {
    $s = @{}; foreach ($p in ($Simulate -split '[;,]')) { $kv = $p -split '='; if ($kv.Count -eq 2) { $s[$kv[0].Trim().ToLower()] = $kv[1].Trim() } }
    $vr = 0.0; if ($s.vram) { $vr = [double]$s.vram }; $ven = 'NVIDIA'; if ($s.gpu) { $ven = $s.gpu }
    $hw.gpus = @(); $hw.gpu = $null; $hw.vramGB = $vr; $hw.backend = 'cpu'; if ($s.ram) { $hw.ramGB = [int]$s.ram }
    if ($vr -gt 0) { $hw.gpu = [pscustomobject]@{ name = "$ven (simulated)"; vendor = $ven; vramGB = $vr; integrated = $false; driver = '' }; $hw.gpus = @($hw.gpu); $hw.backend = $(if ($ven -eq 'NVIDIA') { 'cuda' } else { 'vulkan' }) }
    & $add 'npu' $(if ($s.npu) { [pscustomobject]@{ name = "$($s.npu) NPU (simulated)"; vendor = $s.npu; usable = ($s.npu -eq 'Intel') } } else { $null })
    & $add 'ramBw' $(if ($s.rambw) { [double]$s.rambw } else { 50.0 }); & $add 'avx2' $true; & $add 'simulated' $true
    $df = 500; if ($s.disk) { $df = [int]$s.disk }; & $add 'disks' @([pscustomobject]@{ drive = 'C:'; freeGB = $df; totalGB = 1000; type = 'NVMe SSD'; writeMBs = 2000; readMBs = 3000 }); $hw.freeGB = $df
  } else {
    & $add 'npu' (Get-LaiNpu); & $add 'simulated' $false
    $bw = 0; $avx = $true; if (Initialize-LaiNative) { try { $bw = [math]::Round([Lai.Speed]::Memory([math]::Min(8, $hw.cores)), 1) } catch {}; $avx = [Lai.Speed]::IsProcessorFeaturePresent(40) }
    if ($bw -lt 5) { $bw = 30 }
    & $add 'ramBw' $bw; & $add 'avx2' $avx
    $ms = @(Get-CimInstance Win32_PhysicalMemory -ErrorAction SilentlyContinue); & $add 'ramInfo' $(if ($ms) { "$($ms.Count) module(s), $(($ms | Measure-Object ConfiguredClockSpeed -Maximum).Maximum) MT/s" } else { '' })
    & $add 'disks' @(Get-LaiDisks -NoTest:$NoDiskTest)
  }
  # best place for models: fast enough to load (over 300 MB/s) with the most free space; the system drive wins a near tie
  $best = $hw.disks | Where-Object { $_.freeGB -ge 10 } | Sort-Object @{ e = { [int]($_.readMBs -ge 300 -or $_.readMBs -eq 0) }; Descending = $true }, @{ e = { $_.freeGB + $(if ($_.drive -eq $env:SystemDrive) { 60 } else { 0 }) }; Descending = $true } | Select-Object -First 1
  & $add 'installDrive' $(if ($best) { $best.drive } else { $env:SystemDrive }); if ($best) { $hw.freeGB = $best.freeGB }
  return $hw
}

function Format-LaiScan($hw) {
  $t = New-Object Collections.Generic.List[string]; (Format-LaiHardware $hw) -split "`r`n" | Where-Object { $_ -notmatch '^Disk' } | ForEach-Object { $t.Add($_) }
  $t.Add("Memory   : $($hw.ramBw) GB/s copy speed$(if ($hw.ramInfo) { ", $($hw.ramInfo)" })")
  $t.Add("NPU      : $(if ($hw.npu) { "$($hw.npu.name)$(if ($hw.npu.usable) { ' (can run a small helper model)' } else { ' (found, but no supported engine yet)' })" } else { 'none' })")
  foreach ($d in $hw.disks) { $t.Add(("Disk {0}  : {1} GB free of {2}{3}{4}" -f $d.drive, $d.freeGB, $d.totalGB, $(if ($d.type) { ", $($d.type)" }), $(if ($d.readMBs) { ", read $($d.readMBs) MB/s, write $($d.writeMBs) MB/s" }))) }
  if (-not $hw.avx2) { $t.Add('Warning  : this CPU has no AVX2. Local models will be very slow.') }
  return ($t -join "`r`n")
}
