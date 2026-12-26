<#
.SYNOPSIS
    Install dram-led-off.ps1 and register a SYSTEM Scheduled Task to turn off DRAM RGB LEDs at boot and logon.
#>
#Requires -RunAsAdministrator
[CmdletBinding()]
param(
    [string]$InstallDir = (Join-Path $env:ProgramData 'asus-dram-led-off'),
    [string]$TaskName = 'ASUS-DRAM-LED-Off',
    [string]$Clsid = '{05B8E7A3-7D5D-41DE-B6CC-5E6205837FB7}',
    [switch]$AllKnownHals,
    [ValidateRange(1, 100)]
    [int]$Repeat = 3,
    [ValidateRange(0, 3600)]
    [int]$IntervalSeconds = 60,
    [switch]$RunNow
)

$ErrorActionPreference = 'Stop'

$sourceScript = Join-Path $PSScriptRoot 'dram-led-off.ps1'
if (-not (Test-Path -LiteralPath $sourceScript)) {
    throw "Cannot find dram-led-off.ps1 alongside install-task.ps1 at '$sourceScript'."
}

$ps32 = Join-Path $env:SystemRoot 'SysWOW64\WindowsPowerShell\v1.0\powershell.exe'
if (-not (Test-Path -LiteralPath $ps32)) {
    throw "32-bit Windows PowerShell not found at '$ps32'."
}

if (-not (Test-Path -LiteralPath $InstallDir)) {
    New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
}

$destScript = Join-Path $InstallDir 'dram-led-off.ps1'
$logFile = Join-Path $InstallDir 'dram-led-off.log'
Copy-Item -LiteralPath $sourceScript -Destination $destScript -Force

$argParts = @(
    '-NoProfile',
    '-ExecutionPolicy Bypass',
    '-WindowStyle Hidden',
    "-File `"$destScript`"",
    "-Clsid `"$Clsid`"",
    "-Repeat $Repeat",
    "-IntervalSeconds $IntervalSeconds",
    "-LogPath `"$logFile`""
)
if ($AllKnownHals) {
    $argParts += '-AllKnownHals'
}
$arguments = $argParts -join ' '

$action = New-ScheduledTaskAction -Execute $ps32 -Argument $arguments
$triggers = @(
    (New-ScheduledTaskTrigger -AtStartup),
    (New-ScheduledTaskTrigger -AtLogOn)
)
$principal = New-ScheduledTaskPrincipal -UserId 'NT AUTHORITY\SYSTEM' -LogonType ServiceAccount -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -StartWhenAvailable `
    -MultipleInstances IgnoreNew `
    -ExecutionTimeLimit (New-TimeSpan -Minutes 15)

Register-ScheduledTask `
    -TaskName $TaskName `
    -Action $action `
    -Trigger $triggers `
    -Principal $principal `
    -Settings $settings `
    -Description 'Turns off DRAM RGB LEDs directly via ASUS Aura / ENE COM HAL without Armoury Crate UI.' `
    -Force | Out-Null

Write-Output "Installed script: $destScript"
Write-Output "Registered task : $TaskName (SYSTEM, AtStartup + AtLogOn, 32-bit PowerShell)"
Write-Output "Log path        : $logFile"

if ($RunNow) {
    Start-ScheduledTask -TaskName $TaskName
    Write-Output "Triggered task '$TaskName'. Check '$logFile' in a few seconds."
}
