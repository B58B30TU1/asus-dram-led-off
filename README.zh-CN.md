# asus-dram-led-off

[English README](README.md)

在 Windows 上直接调用 **ASUS Aura / ENE COM HAL**（`IAacLedDeviceHal`）关闭内存 RGB 灯光，无需运行 Armoury Crate（奥创）界面。

## 背景

在华硕主板上搭配 ENE 控光芯片的 RGB 内存（如芝奇幻光戟 / 焰光戟 Trident Z Neo）时，为了关灯去开 Armoury Crate 既臃肿又不可靠，关掉界面或重启后灯效经常自动恢复。实际上，奥创只是前端，真正下发灯控指令的是底层各厂商的 COM HAL（如 `Aac_ENE RGB HAL`）。

本脚本通过 PowerShell 内联 C# 直接调用 `IAacLedDeviceHal` 接口：

1. **自动切换 32 位 PowerShell（`SysWOW64`）**：ENE/Holtek HAL 为 32 位进程内 DLL，即使在 64 位终端里运行也会自动切到 32 位进程执行。
2. **标准两段式 COM `Enumerate`**：先取设备数量，再分配指针数组取回**全部内存条**的 `IAacLedDevice` 对象，逐条关灯（避免声明单对象 `out IAacDev` 导致只熄灭第 0 条、其余内存条继续常亮的常见坑）。
3. **自动读取每条内存灯珠数**：从 `GetCapability()` 返回的 XML 中读取 `<led_count>`，下发 `SetEffect(0, N × 0x000000, N)`（Manual 模式全黑）。
4. **配套开机自启计划任务**：以 `SYSTEM` 权限在开机（`AtStartup`）与登录（`AtLogOn`）时执行，默认循环 3 轮、间隔 60 秒，防止后启动的 ASUS 后台服务重新覆盖灯效。

## 环境要求

- Windows 10 / 11（带 32 位 `SysWOW64` Windows PowerShell）
- 系统已安装对应的 ASUS Aura / ENE DRAM HAL 驱动（随 Armoury Crate / Aura Sync / 独立 HAL 安装包附带即可，**无需运行奥创界面**）
- 已实测验证环境：华硕 Z690-A + 4× 芝奇焰光戟 DDR4（`F4-3600C16-16GTZNC`），ENE RGB HAL（`AacHal_x86.dll`）

## 快速开始

### 1. 立即关闭全部内存灯

```powershell
powershell -ExecutionPolicy Bypass -File .\dram-led-off.ps1
```

正常输出示例（4 条内存、每条 8 颗灯珠）：

```text
2026-12-26 21:14:52 run#0 [off] [ENE] enum1=0x00000000 count=4; enum2=0x00000000 got=4; d0=OK(8) d1=OK(8) d2=OK(8) d3=OK(8) ok=4/4
2026-12-26 21:14:52 done
```

### 2. 仅探测识别到的内存条（不改灯光）

```powershell
powershell -ExecutionPolicy Bypass -File .\dram-led-off.ps1 -ProbeOnly
```

### 3. 注册开机 / 登录自动关灯计划任务

用**管理员权限**打开 PowerShell 执行：

```powershell
powershell -ExecutionPolicy Bypass -File .\install-task.ps1 -RunNow
```

脚本会被安装到 `C:\ProgramData\asus-dram-led-off\`，并注册名为 `ASUS-DRAM-LED-Off` 的 `SYSTEM` 计划任务（开机/登录自动执行 3 轮，每轮间隔 60 秒）。

卸载计划任务与文件：

```powershell
powershell -ExecutionPolicy Bypass -File .\uninstall-task.ps1 -RemoveFiles
```

## 参数说明（`dram-led-off.ps1`）

| 参数 | 默认值 | 说明 |
|---|---|---|
| `-Clsid` | `{05B8E7A3-7D5D-41DE-B6CC-5E6205837FB7}` | 目标 HAL 的 COM CLSID，多个用英文逗号分隔（默认 ENE RGB HAL） |
| `-AllKnownHals` | `$false` | 遍历全部已知 ASUS Aura 内存 HAL（ENE / Holtek / Kingston / ASUS-3572） |
| `-Repeat` | `1` | 重复下发轮数（`install-task.ps1` 默认设为 `3`） |
| `-IntervalSeconds` | `60` | 每轮间隔秒数 |
| `-LogPath` | *（空）* | 可选日志文件路径 |
| `-ProbeOnly` | `$false` | 仅枚举内存条并读取灯珠数，不下发 `SetEffect` |

## 已知 ASUS Aura 内存 HAL CLSID

| HAL | CLSID | 说明 |
|---|---|---|
| **ENE RGB HAL**（默认） | `{05B8E7A3-7D5D-41DE-B6CC-5E6205837FB7}` | 芝奇等 ENE 控制器内存（32 位 `AacHal_x86.dll`，已实测） |
| Universal Holtek | `{EE372C60-0016-43B5-865C-D5BB2CDDAE6B}` | 32 位进程内 DLL（未实测） |
| Kingston DRAM | `{D152D981-D7D7-4794-9602-73CFC80D6478}` | LocalServer32（未实测） |
| ASUS 3572 DRAM | `{4BBABBFE-17CA-4AFA-8959-3B1DEFC4421D}` | LocalServer32（未实测） |

如果不确定当前内存归哪家 HAL 管，可查看诊断日志：
`C:\ProgramData\ASUS\ARMOURY CRATE Diagnosis\OptionHAL\*.log`（`EneHal.log`、`UhDramHal.log`、`AacDramHal.log`、`PdpDramHal.log`），找到出现 `Found N dimm(s)` 的那一份即可。

## 原理简述

根据华硕官方 TypeLib `{266D58DB-1313-40CB-83AD-83DF65283594}`（`Aac3572DramHal.tlb`）：

- `IAacLedDeviceHal`（`{F2C8D5B4-3854-4325-8A4F-FD7C5072E3B9}`）：
  ```idl
  HRESULT Enumerate([in, out] IAacLedDevice** iDevices, [in, out] ULONG* count);
  ```
  每条物理内存都是独立的 `IAacLedDevice` COM 对象。必须先传 `NULL` 获取条数 `count`，再分配 `count * sizeof(void*)` 缓冲区调用第二次 `Enumerate` 取回全部指针；若误写成单对象 `out IAacLedDevice`，只会拿到第 0 条（`Idx:0`），其余内存条不会熄灯且存在越界写栈风险。
- `IAacLedDevice`（`{61711778-AB59-4026-89E8-7A63422C29C2}`）：
  - `GetCapability(out BSTR)` 返回包含 `<name>` 与 `<led_count>` 的 XML。
  - `SetEffect(0, colors, numberOfColors)` 设为 Manual 模式（`0=Manual`、`1=Static`、`2=Breathing`、`255=Default`），传入全 `0x000000` 即熄灯。

## 常见排障

- **脚本返回 `ok=N/N`（`0x00000000`），但内存灯完全没变化**
  打开 `C:\ProgramData\ASUS\ARMOURY CRATE Diagnosis\OptionHAL\EneHal.log`，如果看到 `g_Write_SMB_Word/Byte FAIL`、`g_Read_SMB_Byte FAIL` 或 `Assign Vcolor fail`，说明主板 SMBus 通道卡死，所有软件都无法控灯。**彻底断电拔电源线约 30 秒**复位 PCH SMBus 控制器后重新开机即可恢复。
- **手动打开 Armoury Crate 后灯又亮了**
  奥创界面启动后会重新应用自身灯效配置，再次运行脚本即可。
- **退出码 `1`（`0x80040154` / `REGDB_E_CLASSNOTREG`）**
  对应 HAL 未注册或未在 32 位进程下运行。可尝试 `-AllKnownHals -ProbeOnly`，或检查系统是否已安装 ASUS Aura / ENE HAL。

## 开源协议

[MIT](LICENSE)
