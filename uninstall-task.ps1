<#
.SYNOPSIS
    Remove the ASUS-DRAM-LED-Off Scheduled Task and optionally delete installed files.
#>
#Requires -RunAsAdministrator
[CmdletBinding()]
param(
    [string]$TaskName = 'ASUS-DRAM-LED-Off',
    [string]$InstallDir = (Join-Path $env:ProgramData 'asus-dram-led-off'),
    [switch]$RemoveFiles
)

$ErrorActionPreference = 'Stop'

$task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
if ($task) {
    if ($task.State -eq 'Running') {
        Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    }
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
    Write-Output "Removed Scheduled Task: $TaskName"
} else {
    Write-Output "Scheduled Task '$TaskName' was not found."
}

if ($RemoveFiles) {
    if (Test-Path -LiteralPath $InstallDir) {
        Remove-Item -LiteralPath $InstallDir -Recurse -Force
        Write-Output "Removed directory: $InstallDir"
    } else {
        Write-Output "Directory '$InstallDir' was not found."
    }
}
