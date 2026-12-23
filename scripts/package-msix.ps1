#requires -Version 7.0
# VBWR B
# Project: VoiceDucker
# Repository: https://github.com/umbertotechnopreneur/VoiceDucker
# Creator: Umberto Giacobbi | https://umbertogiacobbi.biz
# VibeWare: Human intent, AI execution, and plenty of tokens
# Manifesto: https://umbertogiacobbi.biz/vibeware/manifesto
# Created with AI: See file history for implementation provenance.
# Modified with AI: OpenAI Codex; source attribution and release preparation, 2026-10-09.
# Human guidance: Umberto Giacobbi requested branding and the public 0.1.0 release.
# Evidence: Git history and GitHub Actions; this header does not certify human review.
# Copyright (c) 2026 Umberto Giacobbi
# SPDX-License-Identifier: MIT
# License: MIT - see LICENSE
# VBWR E

[CmdletBinding()]
param(
    [ValidateSet('x64', 'ARM64')]
    [string]$Architecture = 'x64',
    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Release',
    [string]$CertificateThumbprint,
    [switch]$Store,
    [switch]$Unsigned,
    [switch]$Install
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($Store) {
    if ($Install -or -not [string]::IsNullOrWhiteSpace($CertificateThumbprint)) {
        throw 'Store builds are unsigned upload packages; do not supply Install or a local certificate.'
    }
    $Unsigned = $true
}

if ($Install -and $Unsigned) { throw 'An unsigned package cannot be installed by this script.' }
$root = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$project = Join-Path $root 'VoiceDucker.csproj'
$manifest = [xml](Get-Content -LiteralPath (Join-Path $root 'Package.appxmanifest') -Raw)
$identity = $manifest.Package.Identity
$version = [version]$identity.Version
if ($Store) {
    if ($version.Revision -ne 0) { throw 'Store package versions must end in .0.' }
    $storeIdentity = Get-Content -LiteralPath (Join-Path $root 'Properties\StoreIdentity.json') -Raw | ConvertFrom-Json
    $identity.Name = $storeIdentity.Name
    $identity.Publisher = $storeIdentity.Publisher
    $manifest.Package.Properties.PublisherDisplayName = $storeIdentity.PublisherDisplayName
}
$publisher = [string]$identity.Publisher
$runtime = 'win-' + $Architecture.ToLowerInvariant()
$channel = if ($Store) { 'store' } else { 'release' }
if ($Unsigned -and -not $Store) { $channel = 'unsigned' }
$architectureFolder = $Architecture.ToLowerInvariant()
$packageRoot = Join-Path $root "artifacts/msix/$channel/$($Configuration.ToLowerInvariant())"
$destination = Join-Path $packageRoot "$version/$architectureFolder"
$packageDirectory = Join-Path $packageRoot ('.stage-' + [guid]::NewGuid())

function Assert-PackagePath([string]$Path) {
    $fullPath = [IO.Path]::GetFullPath($Path)
    $prefix = [IO.Path]::GetFullPath($packageRoot).TrimEnd('\') + '\'
    if (-not $fullPath.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Package output is outside the expected folder: $fullPath"
    }
    for ($part = $fullPath; $part -ne $root; $part = [IO.Path]::GetDirectoryName($part)) {
        $item = Get-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue
        if ($item -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Refusing to use a linked package path: $part"
        }
    }
}

function Remove-PackageFolder([string]$Path) {
    Assert-PackagePath $Path
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) { return }
    if (Get-ChildItem -LiteralPath $Path -Recurse -Force |
        Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint } | Select-Object -First 1) {
        throw "Refusing to remove a package folder containing a link: $Path"
    }
    Remove-Item -LiteralPath $Path -Recurse -Force
}

Assert-PackagePath $packageDirectory
Assert-PackagePath $destination

if (-not $Unsigned) {
    if ([string]::IsNullOrWhiteSpace($CertificateThumbprint)) {
        throw 'Provide the explicitly selected personal Certum certificate thumbprint.'
    }
    $thumbprint = $CertificateThumbprint.Replace(' ', '').ToUpperInvariant()
    $certificate = Get-ChildItem Cert:\CurrentUser\My |
        Where-Object { $_.Thumbprint -eq $thumbprint -and $_.HasPrivateKey } |
        Select-Object -First 1
    if ($null -eq $certificate -or $certificate.Subject -cne $publisher -or
        $certificate.NotAfter -le (Get-Date)) {
        throw "A valid private-key certificate with Subject '$publisher' is required."
    }
    if ($certificate.Issuer -notmatch 'Certum' -or $certificate.Subject -notmatch 'Open Source Developer Umberto Giacobbi') {
        throw 'Local signed MSIX packages require the owner''s personal Certum certificate; the publisher must also match.'
    }
    if (@($certificate.EnhancedKeyUsageList | Where-Object ObjectId -eq '1.3.6.1.5.5.7.3.3').Count -eq 0) {
        throw 'The certificate must allow code signing.'
    }
}

New-Item -ItemType Directory -Path $packageDirectory -Force | Out-Null
try {
    $arguments = @(
        'msbuild', $project, '/restore', '/t:Clean,Build',
        "/p:Configuration=$Configuration", "/p:Platform=$Architecture",
        "/p:RuntimeIdentifier=$runtime", '/p:SelfContained=false',
        '/p:WindowsPackageType=MSIX', '/p:GenerateAppxPackageOnBuild=true',
        '/p:UapAppxPackageBuildMode=SideloadOnly', '/p:AppxBundle=Never',
        "/p:AppxPackageDir=$packageDirectory\", '/p:PublishReadyToRun=false',
        '/p:DebugSymbols=false', '/p:DebugType=None',
        '/p:AppxSymbolPackageEnabled=false'
    )
    if ($Store) {
        $storeManifestPath = Join-Path $packageDirectory 'Store.appxmanifest'
        $manifest.Save($storeManifestPath)
        $arguments += "/p:VoiceDuckerStoreManifest=$storeManifestPath"
    }
    if ($Unsigned) {
        $arguments += '/p:AppxPackageSigningEnabled=false'
    }
    else {
        $arguments += @('/p:AppxPackageSigningEnabled=true',
            "/p:PackageCertificateThumbprint=$($certificate.Thumbprint)")
    }
    & dotnet @arguments
    if ($LASTEXITCODE -ne 0) { throw "$Configuration MSIX build failed." }

    $packages = @(Get-ChildItem -LiteralPath $packageDirectory -Filter '*.msix' -Recurse -File |
        Where-Object { $_.DirectoryName -notmatch '[\\/]Dependencies([\\/]|$)' })
    if ($packages.Count -ne 1) {
        throw "Expected one application MSIX under $packageDirectory; found $($packages.Count)."
    }
    $package = $packages[0]
    $archive = [System.IO.Compression.ZipFile]::OpenRead($package.FullName)
    try {
        $manifestEntry = $archive.GetEntry('AppxManifest.xml')
        if ($null -eq $manifestEntry) { throw 'MSIX does not contain AppxManifest.xml.' }
        $signatureEntry = $archive.GetEntry('AppxSignature.p7x')
        if ($Unsigned -eq ($null -ne $signatureEntry)) {
            throw 'MSIX signing state does not match the requested mode.'
        }
        $reader = [System.IO.StreamReader]::new($manifestEntry.Open())
        try { $packageManifest = [xml]$reader.ReadToEnd() }
        finally { $reader.Dispose() }
        $packageIdentity = $packageManifest.Package.Identity
        if ($packageIdentity.Name -cne $identity.Name -or
            $packageIdentity.Publisher -cne $publisher -or
            $packageIdentity.Version -ne $version.ToString() -or
            $packageIdentity.ProcessorArchitecture -ine $Architecture) {
            throw 'The built MSIX identity, version, or architecture does not match the source manifest.'
        }
        if ($Store -and $packageManifest.Package.Properties.PublisherDisplayName -cne $storeIdentity.PublisherDisplayName) {
            throw 'Store publisher display name does not match Partner Center.'
        }
    }
    finally { $archive.Dispose() }

    if ($Install) {
        $signature = Get-AuthenticodeSignature -LiteralPath $package.FullName
        if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Thumbprint -ne $certificate.Thumbprint) {
            throw "MSIX signature is not trusted and valid: $($signature.Status)."
        }
    }
    if (-not $Unsigned) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Install-VoiceDuckerMsix.ps1') -Destination $package.DirectoryName
        Copy-Item -LiteralPath (Join-Path $root 'scripts/packaging/WindowsDotNetRuntime.ps1') -Destination $package.DirectoryName
    }
    $relativePackage = [IO.Path]::GetRelativePath($packageDirectory, $package.FullName)
    $previous = "$packageDirectory.previous"
    New-Item -ItemType Directory -Path (Split-Path $destination -Parent) -Force | Out-Null
    if (Test-Path -LiteralPath $destination) { [IO.Directory]::Move($destination, $previous) }
    try {
        [IO.Directory]::Move($packageDirectory, $destination)
    }
    catch {
        if (Test-Path -LiteralPath $previous) { [IO.Directory]::Move($previous, $destination) }
        throw
    }
    Remove-PackageFolder $previous

    foreach ($folder in Get-ChildItem -LiteralPath $packageRoot -Directory) {
        $olderVersion = $null
        if ([version]::TryParse($folder.Name, [ref]$olderVersion) -and $olderVersion -lt $version) {
            Remove-PackageFolder (Join-Path $folder.FullName $architectureFolder)
            if (-not (Get-ChildItem -LiteralPath $folder.FullName -Force | Select-Object -First 1)) {
                Remove-Item -LiteralPath $folder.FullName
            }
        }
    }
    $packagePath = Join-Path $destination $relativePackage
    Write-Host "$Configuration MSIX ready: $packagePath"
    if ($Install) {
        $installer = Join-Path (Split-Path -Parent $packagePath) 'Install-VoiceDuckerMsix.ps1'
        & $installer -PackagePath $packagePath -ForceApplicationShutdown
    }
}
finally {
    Remove-PackageFolder $packageDirectory
}
