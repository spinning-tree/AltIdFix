#Requires -Version 5.1
<#
.SYNOPSIS
    Opens the AltIdFix window. Read-only: it doesn't change anything in AD.
.NOTES
    Needs Windows, RSAT (ActiveDirectory module) and a domain-joined machine.
    Startup errors show in a message box, because AltIdFix.cmd hides the console.
#>
[CmdletBinding()]
param()

function Show-StartupError {
    param([string]$Message)
    try {
        Add-Type -AssemblyName PresentationFramework
        [void][System.Windows.MessageBox]::Show($Message, 'AltIdFix', 'OK', 'Error')
    }
    catch { Write-Error $Message }
}

try {
    if (-not ($IsWindows -or $PSVersionTable.PSEdition -eq 'Desktop')) {
        throw 'AltIdFix needs Windows (WPF).'
    }
    if (-not (Get-Module -ListAvailable -Name ActiveDirectory)) {
        throw 'The ActiveDirectory module is missing. Install RSAT: Active Directory Domain Services Tools.'
    }

    # WPF needs an STA thread; relaunch if this session is MTA
    if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
        $exe = (Get-Process -Id $PID).Path
        & $exe -NoProfile -STA -ExecutionPolicy Bypass -File $PSCommandPath
        return
    }

    . (Join-Path $PSScriptRoot 'Gui.ps1')
    Show-AifWindow -SrcPath $PSScriptRoot
}
catch {
    Show-StartupError $_.Exception.Message
}
