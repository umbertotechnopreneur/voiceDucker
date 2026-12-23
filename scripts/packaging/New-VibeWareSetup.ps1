# Copyright (c) 2026 Umberto Giacobbi. SPDX-License-Identifier: MIT
<#
.SYNOPSIS
Prepares a setup bundle for an existing product MSI using the shared WiX helpers.
.DESCRIPTION
The caller owns the work directory, final package publication, and cleanup.
The Burn engine and resulting bundle must use the expected timestamped signing certificate.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$WixPath,
    [Parameter(Mandatory)][string]$BalExtension,
    [Parameter(Mandatory)][string]$NetfxExtension,
    [Parameter(Mandatory)][string]$ProductName,
    [Parameter(Mandatory)][version]$Version,
    [Parameter(Mandatory)][guid]$BundleUpgradeCode,
    [Parameter(Mandatory)][ValidateSet('x64', 'arm64')][string]$Architecture,
    [Parameter(Mandatory)][ValidateSet('core', 'desktop')][string]$RuntimeType,
    [Parameter(Mandatory)][version]$MinimumRuntimeVersion,
    [string]$RuntimeConfigPath,
    [Parameter(Mandatory)][string]$ProductUrl,
    [Parameter(Mandatory)][string]$ProductIcon,
    [string]$SidebarImage,
    [Parameter(Mandatory)][string]$MsiPath,
    [Parameter(Mandatory)][string]$OutputPath,
    [Parameter(Mandatory)][string]$WorkDirectory,
    [Parameter(Mandatory)][string]$SignerPath,
    [ValidatePattern('^\d+\.\d+\.\d+$')][string]$WindowsAppRuntimeVersion,
    [ValidatePattern('^\d+\.\d+\.\d+$')][string]$PythonVersion,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-fA-F]{40}$')][string]$ExpectedThumbprint,
    [Parameter(Mandatory)][string]$WixSdkRoot,
    [Parameter(Mandatory)][string]$ExecutableRelativePath,
    [string]$WindowsAppRuntimeMetadataPath,
    [string]$WindowsAppRuntimeInstaller,
    [string]$WindowsAppRuntimeUrl,
    [string]$PythonInstaller
)

$ErrorActionPreference = 'Stop'
$work = Get-Item -LiteralPath $WorkDirectory -Force
if (!$work.PSIsContainer -or ($work.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw 'The setup work directory must exist and cannot be a link.'
}
$output = [IO.Path]::GetFullPath($OutputPath)
if (Test-Path -LiteralPath $output) { throw "Setup already exists: $output" }
if ($WindowsAppRuntimeVersion) {
    if (!$WindowsAppRuntimeMetadataPath) { throw 'Provide official Windows App Runtime version metadata for the bootstrapper.' }
    if (!$WindowsAppRuntimeInstaller -or !$WindowsAppRuntimeUrl) { throw 'Supply the matching official Windows App Runtime installer and URL.' }
    $metadata = Get-Content -LiteralPath (Resolve-Path -LiteralPath $WindowsAppRuntimeMetadataPath).Path -Raw | ConvertFrom-Json
    $metadataVersion = '{0}.{1}.{2}' -f $metadata.Release.Major,$metadata.Release.Minor,$metadata.Release.Patch
    if ($metadataVersion -ne $WindowsAppRuntimeVersion) { throw 'Runtime metadata does not match the product build.' }
} elseif ($WindowsAppRuntimeMetadataPath -or $WindowsAppRuntimeInstaller -or $WindowsAppRuntimeUrl) { throw 'Windows App Runtime inputs were provided without a runtime requirement.' }
$certificate = & (Join-Path $PSScriptRoot 'Get-VibeWareOfficialCertificate.ps1')
try {
    if ($certificate.Thumbprint -ne $ExpectedThumbprint) { throw 'The connected Certum certificate must match ExpectedThumbprint.' }
} finally { $certificate.Dispose() }
$baOptions = @{ Architecture=$Architecture; WixSdkRoot=$WixSdkRoot; OutputDirectory=(Join-Path $work.FullName 'bootstrapper-extension'); ExecutableRelativePath=$ExecutableRelativePath }
if ($WindowsAppRuntimeMetadataPath) { $baOptions.WindowsAppRuntimeMetadataPath = $WindowsAppRuntimeMetadataPath }
if ($PythonVersion) { $baOptions.PythonVersion = $PythonVersion }
$BAFunctionsDll = & (Join-Path $PSScriptRoot 'Build-VibeWareBAFunctions.ps1') @baOptions | Select-Object -Last 1
if (!$SidebarImage) {
    Add-Type -AssemblyName System.Drawing
    $SidebarImage = Join-Path $work.FullName 'setup-logo.png'
    if (Test-Path -LiteralPath $SidebarImage) { throw "Logo already exists: $SidebarImage" }
    $icon = [Drawing.Icon]::new((Resolve-Path -LiteralPath $ProductIcon).Path, 256, 256)
    try {
        $image = $icon.ToBitmap()
        try { $image.Save($SidebarImage, [Drawing.Imaging.ImageFormat]::Png) }
        finally { $image.Dispose() }
    }
    finally { $icon.Dispose() }
}
foreach ($extension in @($BalExtension, $NetfxExtension)) {
    if (-not [IO.Path]::IsPathFullyQualified($extension) -or -not (Test-Path -LiteralPath $extension -PathType Leaf)) {
        throw "Provide an existing WiX extension DLL: $extension"
    }
}
$runtime = & (Join-Path $PSScriptRoot 'Get-VibeWareDotNetRuntime.ps1') -Architecture $Architecture `
    -RuntimeType $RuntimeType -MinimumRuntimeVersion $MinimumRuntimeVersion -DestinationDirectory $work.FullName
$unsigned = Join-Path $work.FullName 'unsigned-setup.exe'
$arguments = @{
    WixPath = $WixPath
    BalExtension = $BalExtension
    NetfxExtension = $NetfxExtension
    ProductName = $ProductName
    Version = $Version
    BundleUpgradeCode = $BundleUpgradeCode
    Architecture = $Architecture
    RuntimeType = $RuntimeType
    MinimumRuntimeVersion = $MinimumRuntimeVersion
    ProductUrl = $ProductUrl
    ProductIcon = $ProductIcon
    SidebarImage = $SidebarImage
    RuntimeInstaller = $runtime.Path
    RuntimeUrl = $runtime.Url
    MsiPath = $MsiPath
    OutputPath = $unsigned
    IntermediateDirectory = (Join-Path $work.FullName 'bundle-build')
    BAFunctionsDll = (Resolve-Path -LiteralPath $BAFunctionsDll).Path
    ExpectedThumbprint = $ExpectedThumbprint
}
if ($RuntimeConfigPath) { $arguments.RuntimeConfigPath = (Resolve-Path -LiteralPath $RuntimeConfigPath).Path }
if ($WindowsAppRuntimeVersion) {
    if (!$WindowsAppRuntimeInstaller -or !$WindowsAppRuntimeUrl) { throw 'Supply the matching official Windows App Runtime installer and URL.' }
    $arguments.WindowsAppRuntimeInstaller = (Resolve-Path -LiteralPath $WindowsAppRuntimeInstaller).Path
    $arguments.WindowsAppRuntimeUrl = $WindowsAppRuntimeUrl
} elseif ($WindowsAppRuntimeInstaller -or $WindowsAppRuntimeUrl) { throw 'WindowsAppRuntimeVersion is required when providing its installer.' }
if ($PythonVersion) {
    $pythonArguments = @{ Architecture = $Architecture; DestinationDirectory = $work.FullName }
    if ($PythonInstaller) { $pythonArguments.ExistingPath = $PythonInstaller }
    $python = & (Join-Path $PSScriptRoot 'Get-VibeWarePythonRuntime.ps1') @pythonArguments
    if ([version]$python.Version -lt [version]$PythonVersion -or ([version]$python.Version).ToString(2) -ne ([version]$PythonVersion).ToString(2)) { throw 'Python installer is incompatible with the required series.' }
    $arguments.PythonInstaller = $python.Path
    $arguments.PythonUrl = $python.Url
} elseif ($PythonInstaller) { throw 'PythonVersion is required when providing its installer.' }
Push-Location -LiteralPath $work.FullName
try {
    $null = & (Join-Path $PSScriptRoot 'Build-VibeWareBootstrapper.ps1') @arguments
}
finally { Pop-Location }
$null = & (Join-Path $PSScriptRoot 'Sign-VibeWareBootstrapper.ps1') -WixPath $WixPath `
    -BundlePath $unsigned -SignerPath $SignerPath -ExpectedThumbprint $ExpectedThumbprint -OutputPath $output -ScratchDirectory $work.FullName
Write-Output $output
