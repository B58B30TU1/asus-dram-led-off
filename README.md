# asus-dram-led-off

[中文说明](README.zh-CN.md)

Turn off DRAM RGB LEDs on Windows directly via the **ASUS Aura / ENE COM HAL** (`IAacLedDeviceHal`), without keeping Armoury Crate running.

## Why

On ASUS motherboards with ENE-based RGB memory (such as G.Skill Trident Z / Trident Z Neo), opening Armoury Crate just to turn off RAM LEDs is heavy, unreliable, and often reverts on reboot or once the UI closes. Underneath Armoury Crate, lighting is actually controlled by vendor COM HALs (such as `Aac_ENE RGB HAL`).

This script talks directly to `IAacLedDeviceHal` via inline C# COM interop in PowerShell:

1. Automatically re-launches in **32-bit Windows PowerShell (`SysWOW64`)** if invoked from 64-bit PowerShell (required because ENE/Holtek HALs are 32-bit in-proc DLLs).
2. Performs the proper **two-phase COM `Enumerate`** so **all installed DIMMs** (1, 2, 4, or more) are discovered and turned off — avoiding the common single-pointer bug where only slot `Idx:0` turns off.
3. Queries `<led_count>` from each DIMM's `GetCapability()` XML and sends `SetEffect(0, N x 0x000000, N)` (Manual mode, all LEDs black).
4. Optional Windows Scheduled Task (`SYSTEM`, `AtStartup` + `AtLogOn`) repeats 3 times at 60-second intervals so late-starting ASUS services do not overwrite the off state.

## Prerequisites

- Windows 10 / 11 (x64 with 32-bit PowerShell `SysWOW64` available)
- ASUS Aura / ENE DRAM HAL driver already installed (shipped with ASUS Armoury Crate / Aura Sync / standalone Aac HAL installer). The Armoury Crate UI does **not** need to be running.
- Verified on: ASUS Z690-A + 4x G.Skill Trident Z Neo DDR4 (`F4-3600C16-16GTZNC`) via ENE RGB HAL (`AacHal_x86.dll`).

## Quick Start

### 1. Run once (turn off all DIMMs immediately)

Open an elevated PowerShell prompt (or normal prompt if your HAL mutex/driver allows it) and run:

```powershell
powershell -ExecutionPolicy Bypass -File .\dram-led-off.ps1
```

Expected output (example with 4 DIMMs, 8 LEDs each):

```text
2026-12-26 21:14:52 run#0 [off] [ENE] enum1=0x00000000 count=4; enum2=0x00000000 got=4; d0=OK(8) d1=OK(8) d2=OK(8) d3=OK(8) ok=4/4
2026-12-26 21:14:52 done
```

### 2. Probe detected DIMMs without changing LEDs

```powershell
powershell -ExecutionPolicy Bypass -File .\dram-led-off.ps1 -ProbeOnly
```

### 3. Install as an automatic boot & logon task

Run in an **Administrator** PowerShell window:

```powershell
powershell -ExecutionPolicy Bypass -File .\install-task.ps1 -RunNow
```

This copies `dram-led-off.ps1` to `C:\ProgramData\asus-dram-led-off\` and creates a `SYSTEM` Scheduled Task named `ASUS-DRAM-LED-Off` that runs 3 rounds (60s apart) at startup and logon.

To uninstall:

```powershell
powershell -ExecutionPolicy Bypass -File .\uninstall-task.ps1 -RemoveFiles
```

## Parameters (`dram-led-off.ps1`)

| Parameter | Default | Description |
|---|---|---|
| `-Clsid` | `{05B8E7A3-7D5D-41DE-B6CC-5E6205837FB7}` | Comma-separated COM CLSID(s) of the DRAM HAL(s) to target (default: ENE RGB HAL). |
| `-AllKnownHals` | `$false` | Probe/control all known ASUS Aura DRAM HAL CLSIDs (ENE, Holtek, Kingston, ASUS-3572). |
| `-Repeat` | `1` | Number of rounds to execute (`install-task.ps1` uses `3`). |
| `-IntervalSeconds` | `60` | Delay in seconds between rounds. |
| `-LogPath` | *(empty)* | Optional file path to append timestamped logs. |
| `-ProbeOnly` | `$false` | Enumerate DIMMs and read capability XML without calling `SetEffect`. |

## Known ASUS Aura DRAM HAL CLSIDs

| HAL | CLSID | Notes |
|---|---|---|
| **ENE RGB HAL** (default) | `{05B8E7A3-7D5D-41DE-B6CC-5E6205837FB7}` | Verified on G.Skill Trident Z Neo (32-bit in-proc `AacHal_x86.dll`) |
| Universal Holtek | `{EE372C60-0016-43B5-865C-D5BB2CDDAE6B}` | In-proc COM DLL (untested) |
| Kingston DRAM | `{D152D981-D7D7-4794-9602-73CFC80D6478}` | LocalServer32 (untested) |
| ASUS 3572 DRAM | `{4BBABBFE-17CA-4AFA-8959-3B1DEFC4421D}` | LocalServer32 (untested) |

To check which HAL owns your memory modules, inspect:
`C:\ProgramData\ASUS\ARMOURY CRATE Diagnosis\OptionHAL\*.log` (`EneHal.log`, `UhDramHal.log`, `AacDramHal.log`, `PdpDramHal.log`). Look for `Found N dimm(s)` rather than `totally 0 devices found`.

## Technical Notes

From ASUS TypeLib `{266D58DB-1313-40CB-83AD-83DF65283594}` (`Aac3572DramHal.tlb`):

- `IAacLedDeviceHal` (`{F2C8D5B4-3854-4325-8A4F-FD7C5072E3B9}`):
  ```idl
  HRESULT Enumerate([in, out] IAacLedDevice** iDevices, [in, out] ULONG* count);
  ```
  Each physical DIMM is exposed as a separate `IAacLedDevice` COM object. Call `Enumerate(NULL, &count)` first to retrieve the module count, then allocate an unmanaged buffer of `count * sizeof(void*)` and call `Enumerate(buf, &count)` to obtain all interface pointers. Passing a single `out IAacLedDevice` parameter only retrieves `Idx:0` and leaves remaining DIMMs lit while risking stack corruption.
- `IAacLedDevice` (`{61711778-AB59-4026-89E8-7A63422C29C2}`):
  - `GetCapability(out BSTR)` returns XML containing `<name>` and `<led_count>` (typically `8`).
  - `SetEffect(0, colors, numberOfColors)` sets Manual mode (`0 = Manual`, `1 = Static`, `2 = Breathing`, `255 = Default`). Passing `0x000000` for every LED turns the stick off.

## Troubleshooting

- **Script reports `ok=N/N` (`0x00000000`), but LEDs do not change**
  Check `C:\ProgramData\ASUS\ARMOURY CRATE Diagnosis\OptionHAL\EneHal.log`. If you see `g_Write_SMB_Word/Byte FAIL`, `g_Read_SMB_Byte FAIL`, or `Assign Vcolor fail`, the motherboard SMBus channel is wedged. Unplug the PC from AC power for ~30 seconds (cold power drain) to reset the PCH SMBus controller, then boot and re-run.
- **Lights turn back on after manually opening Armoury Crate**
  Opening the Armoury Crate UI reapplies its own lighting profile. Re-run `dram-led-off.ps1` (or disable Armoury Crate startup if you do not need it).
- **Exit code `1` (`REGDB_E_CLASSNOTREG` / `0x80040154`)**
  The target HAL CLSID is not registered (or you tried to bypass 32-bit PowerShell). Try `-AllKnownHals -ProbeOnly` or verify that ASUS Aura / ENE HAL is installed.

## License

[MIT](LICENSE)
