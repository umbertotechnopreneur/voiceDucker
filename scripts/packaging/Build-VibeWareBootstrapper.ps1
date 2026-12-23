# Copyright (c) 2026 Umberto Giacobbi. SPDX-License-Identifier: MIT
<#
.SYNOPSIS
Builds a WiX 5 setup bundle around a product MSI and a Microsoft .NET runtime.
.DESCRIPTION
The runtime file must be the same Microsoft-signed file available at RuntimeUrl.
WiX records the file's digest for Burn's on-demand download verification.
The caller must supply stable per-product bundle upgrade identifiers and sign
the engine and final bundle when publishing signed development builds.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$WixPath,
    [Parameter(Mandatory)][string]$BalExtension,
    [Parameter(Mandatory)][string]$NetfxExtension,
    [Parameter(Mandatory)][string]$ProductName,
    [Parameter(Mandatory)][version]$Version,
    [Parameter(Mandatory)][guid]$BundleUpgradeCode,
    [Parameter(Mandatory)][ValidateSet('x64','arm64')][string]$Architecture,
    [Parameter(Mandatory)][ValidateSet('core','desktop')][string]$RuntimeType,
    [Parameter(Mandatory)][version]$MinimumRuntimeVersion,
    [string]$RuntimeConfigPath,
    [Parameter(Mandatory)][string]$ProductUrl,
    [Parameter(Mandatory)][string]$ProductIcon,
    [Parameter(Mandatory)][string]$SidebarImage,
    [Parameter(Mandatory)][string]$RuntimeInstaller,
    [Parameter(Mandatory)][string]$RuntimeUrl,
    [Parameter(Mandatory)][string]$MsiPath,
    [Parameter(Mandatory)][string]$OutputPath,
    [Parameter(Mandatory)][string]$IntermediateDirectory,
    [string]$ThemeFile,
    [string]$LocalizationEnglish,
    [string]$LocalizationItalian,
    [Parameter(Mandatory)][string]$BAFunctionsDll,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-fA-F]{40}$')][string]$ExpectedThumbprint,
    [string]$WindowsAppRuntimeInstaller,
    [string]$WindowsAppRuntimeUrl,
    [string]$PythonInstaller,
    [string]$PythonUrl
)

$ErrorActionPreference = 'Stop'
if ($MinimumRuntimeVersion -ne [version]'10.0.0') {
    throw 'The bundle requires a 10.0.0 runtime floor and compatible 10.x roll-forward.'
}
if ($RuntimeConfigPath) {
    $options = (Get-Content -LiteralPath $RuntimeConfigPath -Raw | ConvertFrom-Json -AsHashtable)['runtimeOptions']
    $frameworkName = if ($RuntimeType -eq 'desktop') { 'Microsoft.WindowsDesktop.App' } else { 'Microsoft.NETCore.App' }
    $frameworks = @($options['frameworks']) + @($options['framework'])
    $match = @($frameworks | Where-Object { $_ -and $_.name -eq $frameworkName })
    if ($match.Count -ne 1 -or [version]$match[0].version -ne $MinimumRuntimeVersion -or
        ($options['rollForward'] -and $options['rollForward'] -notin @('Minor','LatestMinor'))) {
        throw 'Runtime configuration is incompatible with the bundle detection policy.'
    }
}
$runtime = Get-Item -LiteralPath $RuntimeInstaller
$msi = Get-Item -LiteralPath $MsiPath
$icon = Get-Item -LiteralPath $ProductIcon
$sidebar = Get-Item -LiteralPath $SidebarImage
$baFunctions = Get-Item -LiteralPath $BAFunctionsDll
$baSignature = Get-AuthenticodeSignature -LiteralPath $baFunctions.FullName
if ($baSignature.Status -ne 'Valid' -or -not $baSignature.TimeStamperCertificate -or $baSignature.SignerCertificate.Thumbprint -ne $ExpectedThumbprint) { throw 'The bootstrapper extension must have the expected valid timestamped signature.' }
$hasWinApp = [bool]($WindowsAppRuntimeInstaller -and $WindowsAppRuntimeUrl)
$hasPython = [bool]($PythonInstaller -and $PythonUrl)
if (([bool]$WindowsAppRuntimeInstaller -ne [bool]$WindowsAppRuntimeUrl) -or ([bool]$PythonInstaller -ne [bool]$PythonUrl)) { throw 'Provide both installer path and URL for each shared prerequisite.' }
foreach ($prerequisite in @(@($WindowsAppRuntimeInstaller,$WindowsAppRuntimeUrl,'Microsoft Corporation'), @($PythonInstaller,$PythonUrl,'Python Software Foundation'))) {
    if (-not $prerequisite[0]) { continue }
    $item = Get-Item -LiteralPath $prerequisite[0]
    $signature = Get-AuthenticodeSignature -LiteralPath $item.FullName
    $uri = [uri]$prerequisite[1]
    $organization = [regex]::Escape([string]$prerequisite[2])
    $allowedHosts = if ($prerequisite[2] -eq 'Microsoft Corporation') { @('aka.ms','download.microsoft.com','download.visualstudio.microsoft.com') } else { @('www.python.org') }
    if ($item.Extension -ne '.exe' -or $signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch "(^|, )O=$organization(,|$)" -or $uri.Scheme -ne 'https' -or $uri.Host -notin $allowedHosts) { throw 'A shared prerequisite must be an official signed executable from its official HTTPS source.' }
}
if ($runtime.PSIsContainer -or $msi.Extension -ne '.msi' -or
    $runtime.Extension -ne '.exe' -or $icon.Extension -ne '.ico') {
    throw 'Expected a runtime EXE, an MSI, and a product ICO.'
}
$runtimeSignature = Get-AuthenticodeSignature -LiteralPath $runtime.FullName
if ($runtimeSignature.Status -ne 'Valid' -or
    $runtimeSignature.SignerCertificate.Subject -notmatch '(^|, )O=Microsoft Corporation(,|$)') {
    throw 'The runtime installer must have a valid Microsoft signature.'
}
$runtimeUri = [uri]$RuntimeUrl
$productUri = [uri]$ProductUrl
if ($runtimeUri.Scheme -ne 'https' -or $runtimeUri.Host -notin @('builds.dotnet.microsoft.com','download.visualstudio.microsoft.com') -or
    $productUri.Scheme -ne 'https' -or $productUri.Host -ne 'umbertogiacobbi.biz') {
    throw 'Expected HTTPS links to Microsoft and the product website.'
}
$compiler = (Get-Item -LiteralPath $WixPath).FullName
$bundle = [IO.Path]::GetFullPath($OutputPath)
if (Test-Path -LiteralPath $bundle) { throw "Bundle already exists: $bundle" }
[IO.Directory]::CreateDirectory($IntermediateDirectory) | Out-Null
$source = Join-Path $PSScriptRoot 'VibeWareBootstrapper.wxs'
$theme = if ($ThemeFile) { (Resolve-Path -LiteralPath $ThemeFile).Path } else { Join-Path $PSScriptRoot 'VibeWareBootstrapperTheme.xml' }
$english = if ($LocalizationEnglish) { (Resolve-Path -LiteralPath $LocalizationEnglish).Path } else { Join-Path $PSScriptRoot 'bootstrapper-localization/1033/thm.wxl' }
$italian = if ($LocalizationItalian) { (Resolve-Path -LiteralPath $LocalizationItalian).Path } else { Join-Path $PSScriptRoot 'bootstrapper-localization/1040/thm.wxl' }
$arguments = @('build', $source, '-arch', $Architecture, '-pdbtype', 'none',
    '-intermediatefolder', $IntermediateDirectory, '-ext', $BalExtension,
    '-ext', $NetfxExtension, '-o', $bundle,
    '-d', "ProductName=$ProductName", '-d', "Version=$($Version.ToString(3))",
    '-d', "BundleUpgradeCode=$BundleUpgradeCode", '-d', "Architecture=$Architecture",
    '-d', "RuntimeType=$RuntimeType", '-d', "MinimumRuntimeVersion=$($MinimumRuntimeVersion.ToString(3))",
    '-d', "ProductUrl=$ProductUrl", '-d', "ProductIcon=$($icon.FullName)",
    '-d', "SidebarImage=$($sidebar.FullName)", '-d', "ThemeFile=$theme", '-d', "LocalizationEnglish=$english",
    '-d', "LocalizationItalian=$italian", '-d', "RuntimeInstaller=$($runtime.FullName)",
    '-d', "RuntimeUrl=$RuntimeUrl", '-d', "MsiPath=$($msi.FullName)")
$arguments += '-d', "BAFunctionsDll=$($baFunctions.FullName)", '-d', "HasWinApp=$([int]$hasWinApp)", '-d', "HasPython=$([int]$hasPython)"
if ($hasWinApp) { $arguments += '-d', "WindowsAppRuntimeInstaller=$((Resolve-Path -LiteralPath $WindowsAppRuntimeInstaller).Path)", '-d', "WindowsAppRuntimeUrl=$WindowsAppRuntimeUrl" }
if ($hasPython) { $arguments += '-d', "PythonInstaller=$((Resolve-Path -LiteralPath $PythonInstaller).Path)", '-d', "PythonUrl=$PythonUrl" }
if ([IO.Path]::GetExtension($compiler) -eq '.dll') {
    & dotnet --roll-forward Major $compiler @arguments
} else {
    & $compiler @arguments
}
if ($LASTEXITCODE -ne 0) { throw "WiX bundle build failed: $LASTEXITCODE" }
Write-Output $bundle
