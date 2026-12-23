# VoiceDucker - Copyright (c) 2026 Umberto Giacobbi. MIT license.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$WixPath,
    [string]$OutputDirectory = (Join-Path $PSScriptRoot '../artifacts'),
    [hashtable]$SetupOptions,
    [string]$PayloadDirectory,
    [string]$SignerPath,
    [Parameter(Mandatory)][string]$PrerequisiteActionDll,
    [string]$WindowsAppRuntimeMetadataPath,
    [string]$WixSdkRoot,
    [string]$WindowsAppRuntimeInstaller,
    [string]$WindowsAppRuntimeUrl,
    [string[]]$WixExtensions = @(),
    [ValidateSet('x64', 'arm64')][string]$Architecture = 'x64',
    [ValidateSet('Local', 'Release')][string]$Channel = 'Release',
    [switch]$SuppressValidation,
    [switch]$SkipSetup
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$repo = $root
if ($WixExtensions.Count -lt 2) { throw 'Provide the existing WiX Netfx and UI extension DLL paths.' }
if ($Channel -eq 'Local') {
    if (-not $SkipSetup -or $SetupOptions) { throw 'Local development creates a standalone MSI with -SkipSetup.' }
    $certificate = & (Join-Path $repo 'scripts/packaging/Get-VibeWareDevelopmentCertificate.ps1') -Publisher 'CN=Umberto Giacobbi'
    try { $thumbprint = $certificate.Thumbprint } finally { $certificate.Dispose() }
    $defaultSigner = Join-Path $repo 'scripts/packaging/Sign-VibeWareDevelopmentFile.ps1'
    if (-not $PSBoundParameters.ContainsKey('OutputDirectory')) { $OutputDirectory = Join-Path $root 'artifacts/installers/local' }
} else {
    $thumbprint = [Environment]::GetEnvironmentVariable('VIBEWARE_RELEASE_CERTIFICATE_THUMBPRINT', 'Process')
    if ($thumbprint -notmatch '\A[0-9a-fA-F]{40}\z') { throw 'Set the official release certificate thumbprint for this process.' }
    $defaultSigner = Join-Path $repo 'scripts/packaging/Sign-VibeWareOfficialFile.ps1'
}
$signer = if ($SignerPath) { (Resolve-Path -LiteralPath $SignerPath).Path } else { $defaultSigner }
if (!$WindowsAppRuntimeMetadataPath) {
    $packageRoot = if ($env:NUGET_PACKAGES) { $env:NUGET_PACKAGES } else { Join-Path $env:USERPROFILE '.nuget/packages' }
    $WindowsAppRuntimeMetadataPath = Join-Path $packageRoot 'microsoft.windowsappsdk.runtime/2.5.1/WindowsAppSDK-VersionInfo.json'
}
if (!$SkipSetup -and !$SetupOptions -and (!$WixSdkRoot -or !$WindowsAppRuntimeInstaller -or !$WindowsAppRuntimeUrl)) {
    throw 'The setup requires the WiX native SDK and the official Windows App Runtime installer and URL.'
}
$payload = if ($PayloadDirectory) { [IO.Path]::GetFullPath($PayloadDirectory) } else { Join-Path $root "artifacts/app/Release/win-$Architecture" }
$executable = Join-Path $payload 'VoiceDucker.exe'
if (-not (Test-Path -LiteralPath $executable -PathType Leaf)) {
    throw "Build the $Architecture Release app before packaging the MSI."
}

$artifactRoot = [IO.Path]::GetFullPath((Join-Path $root 'artifacts')).TrimEnd([IO.Path]::DirectorySeparatorChar)
$outputRoot = [IO.Path]::GetFullPath($OutputDirectory)
if ($outputRoot -ne $artifactRoot -and -not $outputRoot.StartsWith($artifactRoot + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Installer output must remain inside this project artifacts directory.'
}
[void][IO.Directory]::CreateDirectory($outputRoot)
$output = Join-Path $outputRoot "VoiceDucker-windows-$Architecture.msi"
if (Test-Path -LiteralPath $output) { throw "Installer already exists: $output" }
Copy-Item -LiteralPath (Join-Path $root 'LICENSE') -Destination $payload
Copy-Item -LiteralPath (Join-Path $root 'docs/windows-runtime-prerequisites.txt') -Destination $payload
& python (Join-Path $PSScriptRoot 'collect-notices.py') --mode nuget --target "win-$Architecture" --runtime-config (Join-Path $payload 'VoiceDucker.runtimeconfig.json') --output (Join-Path $payload 'third-party-notices')
if ($LASTEXITCODE -ne 0) { throw 'Dependency notice collection failed.' }

$signature = Get-AuthenticodeSignature -LiteralPath $executable
if ($signature.Status -eq 'NotSigned') {
    & $signer -Path $executable
    $signature = Get-AuthenticodeSignature -LiteralPath $executable
}
if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Thumbprint -ne $thumbprint -or
    ($Channel -eq 'Release' -and -not $signature.TimeStamperCertificate)) {
    throw 'VoiceDucker.exe must be signed by the selected channel certificate; release signatures also require a timestamp.'
}

[xml]$project = Get-Content -LiteralPath (Join-Path $root 'VoiceDucker.csproj') -Raw
$version = $project.SelectSingleNode('/Project/PropertyGroup/Version').InnerText
$work = New-Item -Path (Split-Path -Parent $output) -Name "msi-work-$([guid]::NewGuid())" -ItemType Directory -Force
try {
    $source = Join-Path $work.FullName 'VoiceDucker.wxs'
    & python (Join-Path $repo 'scripts/ci/create-app-msi.py') voiceducker $version $payload $source --architecture $Architecture
    if ($LASTEXITCODE -ne 0) { throw 'WiX source generation failed.' }
    & (Join-Path $repo 'scripts/packaging/Add-VibeWareWinAppDetection.ps1') -Source $source `
        -ActionDll $PrerequisiteActionDll -MetadataPath $WindowsAppRuntimeMetadataPath `
        -Architecture $Architecture -ExpectedThumbprint $thumbprint -DevelopmentSigning:($Channel -eq 'Local')
    if ($SkipSetup -and $SetupOptions) { throw 'SkipSetup cannot be combined with SetupOptions.' }
    if (!$SkipSetup -and !$SetupOptions) {
        $setupWork = [IO.Directory]::CreateDirectory((Join-Path $work.FullName 'setup'))
        $options = (Get-Content -LiteralPath (Join-Path $payload 'VoiceDucker.runtimeconfig.json') -Raw | ConvertFrom-Json -AsHashtable)['runtimeOptions']
        $frameworks = @($options['frameworks'])
        if ($options['framework']) { $frameworks += $options['framework'] }
        $core = @($frameworks | Where-Object { $_ -and $_.name -eq 'Microsoft.NETCore.App' })
        if ($core.Count -ne 1) { throw 'VoiceDucker requires one Microsoft.NETCore.App runtime declaration.' }
        $SetupOptions = @{
            BalExtension = 'WixToolset.Bal.wixext/5.0.2'
            NetfxExtension = 'WixToolset.Netfx.wixext/5.0.2'
            ProductName = 'VoiceDucker'
            Version = [version]$version
            BundleUpgradeCode = [guid]'d7d3979c-b2c3-454f-a2ea-d36928044f90'
            RuntimeType = 'core'
            MinimumRuntimeVersion = [version]'10.0.0'
            WindowsAppRuntimeVersion = '2.5.1'
            WindowsAppRuntimeMetadataPath = $WindowsAppRuntimeMetadataPath
            WindowsAppRuntimeInstaller = $WindowsAppRuntimeInstaller
            WindowsAppRuntimeUrl = $WindowsAppRuntimeUrl
            WixSdkRoot = $WixSdkRoot
            ExecutableRelativePath = 'Programs/VoiceDucker/VoiceDucker.exe'
            ExpectedThumbprint = $thumbprint
            RuntimeConfigPath = Join-Path $payload 'VoiceDucker.runtimeconfig.json'
            ProductUrl = 'https://umbertogiacobbi.biz/voiceducker/'
            ProductIcon = Join-Path $root 'Assets/AppIcon.ico'
            OutputPath = Join-Path ([IO.Path]::GetFullPath($OutputDirectory)) "VoiceDucker-Setup-win-$Architecture.exe"
            WorkDirectory = $setupWork.FullName
        }
        $SetupOptions.SignerPath = $signer
    }
    if ($SetupOptions) {
        $SetupOptions.SignerPath = $signer
        $SetupOptions.ExpectedThumbprint = $thumbprint
    }
    $buildOptions = @{
        WixPath = $WixPath; Source = $source; Output = $output; Architecture = $Architecture
        IntermediateDirectory = (Join-Path $work.FullName 'build')
        SetupOptions = $SetupOptions; Extensions = $WixExtensions
        SuppressValidation = $SuppressValidation
    }
    $buildOptions.SignerPath = $signer
    & (Join-Path $repo 'scripts/packaging/Build-WindowsMsi.ps1') @buildOptions
    $msiSignature = Get-AuthenticodeSignature -LiteralPath $output
    if ($msiSignature.Status -ne 'Valid' -or $msiSignature.SignerCertificate.Thumbprint -ne $thumbprint -or
        ($Channel -eq 'Release' -and -not $msiSignature.TimeStamperCertificate)) {
        throw 'The MSI must use the selected channel certificate; release signatures also require a timestamp.'
    }
} finally {
    if ($work.Parent.FullName -eq (Split-Path -Parent $output) -and -not $work.LinkType) {
        Remove-Item -LiteralPath $work.FullName -Recurse -Force
    }
}
