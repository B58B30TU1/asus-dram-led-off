<#
.SYNOPSIS
    Turn off DRAM RGB LEDs directly via ASUS Aura / ENE COM HAL without Armoury Crate UI.

.DESCRIPTION
    Uses the IAacLedDeviceHal COM interface (two-phase Enumerate) to discover every
    installed RGB DIMM, queries each module's LED count via GetCapability(), and writes
    0x000000 (off) with SetEffect(0, ...).

    Automatically re-launches in 32-bit Windows PowerShell (SysWOW64) when run from
    64-bit PowerShell, since ENE and Holtek Aura HAL DLLs are 32-bit in-proc COM servers.

.EXAMPLE
    .\dram-led-off.ps1
    Turns off all DRAM modules managed by the default ENE RGB HAL.

.EXAMPLE
    .\dram-led-off.ps1 -ProbeOnly
    Lists detected DRAM modules and LED counts without changing LED state.

.EXAMPLE
    .\dram-led-off.ps1 -AllKnownHals -Repeat 3 -IntervalSeconds 60 -LogPath C:\ProgramData\asus-dram-led-off\dram-led-off.log
    Probes all known ASUS Aura DRAM HALs and repeats 3 times at 60-second intervals.
#>
[CmdletBinding()]
param(
    [string]$Clsid = '{05B8E7A3-7D5D-41DE-B6CC-5E6205837FB7}',
    [switch]$AllKnownHals,
    [ValidateRange(1, 100)]
    [int]$Repeat = 1,
    [ValidateRange(0, 3600)]
    [int]$IntervalSeconds = 60,
    [string]$LogPath = '',
    [switch]$ProbeOnly
)

$ErrorActionPreference = 'Continue'

if ([IntPtr]::Size -ne 4) {
    $ps32 = Join-Path $env:SystemRoot 'SysWOW64\WindowsPowerShell\v1.0\powershell.exe'
    if (-not (Test-Path -LiteralPath $ps32)) {
        Write-Error "32-bit Windows PowerShell not found at '$ps32'. ENE/Holtek Aura HAL requires a 32-bit process."
        exit 1
    }
    $relaunchArgs = @(
        '-NoProfile',
        '-ExecutionPolicy', 'Bypass',
        '-File', $PSCommandPath,
        '-Clsid', $Clsid,
        '-Repeat', $Repeat.ToString(),
        '-IntervalSeconds', $IntervalSeconds.ToString()
    )
    if ($AllKnownHals) { $relaunchArgs += '-AllKnownHals' }
    if ($LogPath)      { $relaunchArgs += @('-LogPath', $LogPath) }
    if ($ProbeOnly)    { $relaunchArgs += '-ProbeOnly' }
    & $ps32 @relaunchArgs
    exit $LASTEXITCODE
}

function Write-Log([string]$Message) {
    $line = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + ' ' + $Message
    Write-Output $line
    if ($LogPath) {
        $dir = Split-Path -Parent $LogPath
        if ($dir -and -not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
        Add-Content -Path $LogPath -Value $line -Encoding UTF8
    }
}

$src = @'
using System;
using System.Text;
using System.Text.RegularExpressions;
using System.Runtime.InteropServices;

namespace AsusDramHal {
    [ComImport, Guid("61711778-AB59-4026-89E8-7A63422C29C2"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IAacLedDevice {
        [PreserveSig] int GetCapability([MarshalAs(UnmanagedType.BStr)] out string capability);
        [PreserveSig] int SetEffect(uint effectId, ref uint colors, uint numberOfColors);
        [PreserveSig] int Synchronize(uint arg, ulong arg2);
    }

    [ComImport, Guid("F2C8D5B4-3854-4325-8A4F-FD7C5072E3B9"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IAacLedDeviceHal {
        [PreserveSig] int Enumerate(IntPtr iDevices, ref uint count);
    }

    public sealed class HalRunResult {
        public int EnumCount;
        public int OkCount;
        public bool Fatal;
        public string Summary;
    }

    public static class Controller {
        public static HalRunResult Run(string clsidText, bool probeOnly) {
            var result = new HalRunResult();
            var sb = new StringBuilder();
            IntPtr buf = IntPtr.Zero;
            object raw = null;
            try {
                var t = Type.GetTypeFromCLSID(new Guid(clsidText));
                raw = Activator.CreateInstance(t);
                var hal = (IAacLedDeviceHal)raw;

                uint cnt = 0;
                int hr1 = hal.Enumerate(IntPtr.Zero, ref cnt);
                result.EnumCount = (int)cnt;
                sb.Append("enum1=0x" + hr1.ToString("X8") + " count=" + cnt + "; ");
                if (hr1 != 0 || cnt == 0) {
                    sb.Append("no device");
                    result.Summary = sb.ToString();
                    return result;
                }

                uint cap = Math.Min(cnt, 32u);
                int bytes = IntPtr.Size * (int)cap;
                buf = Marshal.AllocHGlobal(bytes);
                for (int b = 0; b < bytes; b++) {
                    Marshal.WriteByte(buf, b, 0);
                }

                uint cnt2 = cap;
                int hr2 = hal.Enumerate(buf, ref cnt2);
                uint n = Math.Min(cnt2, cap);
                sb.Append("enum2=0x" + hr2.ToString("X8") + " got=" + n + "; ");

                int okCount = 0;
                for (uint i = 0; i < n; i++) {
                    IntPtr p = Marshal.ReadIntPtr(buf, (int)i * IntPtr.Size);
                    if (p == IntPtr.Zero) {
                        sb.Append("d" + i + "=null ");
                        continue;
                    }
                    IAacLedDevice dev = null;
                    try {
                        dev = (IAacLedDevice)Marshal.GetObjectForIUnknown(p);
                        string capXml = null;
                        int hrCap = dev.GetCapability(out capXml);
                        int ledCount = 8;
                        string devName = "dimm" + i;
                        if (hrCap == 0 && capXml != null) {
                            var mLed = Regex.Match(capXml, "<led_count>([0-9]+)</led_count>");
                            if (mLed.Success) {
                                int.TryParse(mLed.Groups[1].Value, out ledCount);
                            }
                            var mName = Regex.Match(capXml, "<name>([^<]+)</name>");
                            if (mName.Success) {
                                devName = mName.Groups[1].Value;
                            }
                        }
                        if (ledCount < 1 || ledCount > 64) {
                            ledCount = 8;
                        }

                        if (probeOnly) {
                            okCount++;
                            sb.Append("d" + i + "=" + devName + "(leds=" + ledCount + ",cap=0x" + hrCap.ToString("X8") + ") ");
                        } else {
                            uint[] zeros = new uint[ledCount];
                            int hrSet = dev.SetEffect(0, ref zeros[0], (uint)zeros.Length);
                            if (hrSet == 0) {
                                okCount++;
                                sb.Append("d" + i + "=OK(" + ledCount + ") ");
                            } else {
                                uint c1 = 0;
                                int hrFb = dev.SetEffect(0, ref c1, 1);
                                if (hrFb == 0) {
                                    okCount++;
                                }
                                sb.Append("d" + i + "=fb(0x" + hrSet.ToString("X8") + "->0x" + hrFb.ToString("X8") + ") ");
                            }
                        }
                    } catch (Exception e) {
                        sb.Append("d" + i + "=EX(" + e.GetType().Name + ":" + e.Message + ") ");
                    } finally {
                        if (dev != null) {
                            Marshal.ReleaseComObject(dev);
                        }
                        Marshal.Release(p);
                    }
                }
                result.OkCount = okCount;
                sb.Append("ok=" + okCount + "/" + n);
            } catch (Exception e) {
                result.Fatal = true;
                sb.Append("ERR: " + e.GetType().Name + " 0x" + e.HResult.ToString("X8") + " " + e.Message);
            } finally {
                if (buf != IntPtr.Zero) {
                    Marshal.FreeHGlobal(buf);
                }
                if (raw != null && Marshal.IsComObject(raw)) {
                    Marshal.ReleaseComObject(raw);
                }
            }
            result.Summary = sb.ToString();
            return result;
        }
    }
}
'@

if (-not ('AsusDramHal.Controller' -as [type])) {
    Add-Type -TypeDefinition $src -ErrorAction Stop
}

$knownHals = @(
    @{ Name = 'ENE';       Clsid = '{05B8E7A3-7D5D-41DE-B6CC-5E6205837FB7}' },
    @{ Name = 'Holtek';    Clsid = '{EE372C60-0016-43B5-865C-D5BB2CDDAE6B}' },
    @{ Name = 'Kingston';  Clsid = '{D152D981-D7D7-4794-9602-73CFC80D6478}' },
    @{ Name = 'ASUS-3572'; Clsid = '{4BBABBFE-17CA-4AFA-8959-3B1DEFC4421D}' }
)

if ($AllKnownHals) {
    $targets = $knownHals
} else {
    $targets = @()
    foreach ($rawId in ($Clsid -split ',')) {
        $id = $rawId.Trim()
        if (-not $id) { continue }
        $matched = $knownHals | Where-Object { $_.Clsid -ieq $id } | Select-Object -First 1
        $label = if ($matched) { $matched.Name } else { $id }
        $targets += @{ Name = $label; Clsid = $id }
    }
}

$anyOk = $false
$anyFatal = $false

for ($round = 0; $round -lt $Repeat; $round++) {
    foreach ($target in $targets) {
        $res = [AsusDramHal.Controller]::Run($target.Clsid, [bool]$ProbeOnly)
        $summary = ($res.Summary -replace "`r?`n", ' | ')
        $mode = if ($ProbeOnly) { 'probe' } else { 'off' }
        Write-Log ("run#$round [$mode] [$($target.Name)] $summary")
        if ($res.OkCount -gt 0) { $anyOk = $true }
        if ($res.Fatal) { $anyFatal = $true }
    }
    if ($round -lt ($Repeat - 1) -and $IntervalSeconds -gt 0) {
        Start-Sleep -Seconds $IntervalSeconds
    }
}

if ($anyOk) {
    Write-Log 'done'
    exit 0
}

if ($anyFatal) {
    Write-Log 'done (failed: no HAL succeeded)'
    exit 1
}

Write-Log 'done (no DIMM devices enumerated)'
exit 2
