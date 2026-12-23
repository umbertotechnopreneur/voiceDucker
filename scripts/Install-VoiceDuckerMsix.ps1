# SPDX-License-Identifier: MIT
#Requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$PackagePath,
    [string]$ExpectedName = 'VibeWare.VoiceDucker.Sideload',
    [string]$ExpectedPublisher = 'CN=Open Source Developer Umberto Giacobbi, O=Open Source Developer, L=Domegge di Cadore, C=IT',
    [switch]$ForceApplicationShutdown
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if (-not $IsWindows) { throw 'VoiceDucker MSIX installation requires Windows.' }

$runtimeCheck = Join-Path $PSScriptRoot 'WindowsDotNetRuntime.ps1'
if (-not (Test-Path -LiteralPath $runtimeCheck -PathType Leaf)) {
    throw 'The .NET prerequisite check is missing. Keep the setup scripts beside the VoiceDucker MSIX.'
}
. $runtimeCheck

$path = (Resolve-Path -LiteralPath $PackagePath).Path
$requirement = Get-VibeWareMsixDotNetRequirement -PackagePath $path -ExecutableName 'VoiceDucker'
if ($requirement.Name -cne $ExpectedName -or $requirement.Publisher -cne $ExpectedPublisher) {
    throw 'Select a signed local VoiceDucker MSIX.'
}
Assert-VibeWareDotNetRuntime -Architecture $requirement.Architecture -Minimum $requirement.MinimumRuntime -ProductName 'VoiceDucker'

# The framework is a separately installed, shared Microsoft package. Do not
# install it implicitly: tell the user where to obtain the required runtime.
$appRuntime = @(Get-AppxPackage -Name 'Microsoft.WindowsAppRuntime.2' -ErrorAction Stop | Where-Object {
    $_.Publisher -ceq 'CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US' -and
    $_.Version.Major -eq 2 -and
    $_.Architecture.ToString() -ieq $requirement.Architecture -and
    $_.Status.ToString() -ceq 'Ok'
})
if ($appRuntime.Count -eq 0) {
    throw "VoiceDucker requires Windows App Runtime 2.x for Windows $($requirement.Architecture). Install it separately from https://learn.microsoft.com/en-us/windows/apps/windows-app-sdk/downloads/ and run setup again."
}

Add-AppxPackage -Path $path -ForceApplicationShutdown:$ForceApplicationShutdown -ErrorAction Stop
$installed = @(Get-AppxPackage -Name $requirement.Name | Where-Object {
    $_.Version -eq $requirement.Version -and $_.Architecture.ToString() -ieq $requirement.Architecture -and
    $_.Publisher -ceq $requirement.Publisher -and $_.Status.ToString() -ceq 'Ok'
})
if ($installed.Count -ne 1) {
    throw 'MSIX deployment finished without the expected version, architecture, and Ok status.'
}
Write-Host "Installed VoiceDucker MSIX $($requirement.Version) ($($requirement.Architecture))."
