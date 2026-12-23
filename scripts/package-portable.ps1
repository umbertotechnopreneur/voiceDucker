# VBWR B
# Project: VoiceDucker
# Repository: https://github.com/umbertotechnopreneur/VoiceDucker
# Creator: Umberto Giacobbi | https://umbertogiacobbi.biz
# VibeWare: Human intent, AI execution, and plenty of tokens
# Manifesto: https://umbertogiacobbi.biz/vibeware/manifesto
# Created with AI: OpenAI Codex; portable release packaging, 2026-10-09.
# Human guidance: Umberto Giacobbi requested public Windows x64 and ARM64 ZIPs.
# Evidence: Git history and GitHub Actions; interactive audio checks are separate.
# Copyright (c) 2026 Umberto Giacobbi
# License: MIT - see LICENSE
# VBWR E

[CmdletBinding()]
param(
    [ValidateSet('win-x64', 'win-arm64')]
    [string]$Runtime = 'win-x64',
    [string]$SignerPath,
    [string]$PayloadDirectory,
    [string]$OutputDirectory,
    [ValidateSet('Local', 'Release')][string]$Channel = 'Release',
    [switch]$Unsigned
)

$ErrorActionPreference = 'Stop'
$root = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$configuration = if ($Channel -eq 'Local') { 'Debug' } else { 'Release' }
$folder = if ($PayloadDirectory) { [IO.Path]::GetFullPath($PayloadDirectory) } else { Join-Path $root "artifacts/app/$configuration/$Runtime" }
if (-not (Test-Path -LiteralPath (Join-Path $folder 'VoiceDucker.exe'))) {
    throw 'Build the portable Release app before packaging.'
}
$archiveDirectory = if ($OutputDirectory) { [IO.Path]::GetFullPath($OutputDirectory) }
    elseif ($Channel -eq 'Local') { Join-Path $root "artifacts/portable/local/$Runtime" }
    else { Join-Path $root 'artifacts' }
if ($Channel -eq 'Local' -and -not $OutputDirectory) { [void][IO.Directory]::CreateDirectory($archiveDirectory) }
if (-not (Test-Path -LiteralPath $archiveDirectory -PathType Container)) { throw 'The archive output directory must already exist.' }
$payloadRoot = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($folder))
$archiveRoot = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($archiveDirectory))
if ($archiveRoot.Equals($payloadRoot, [StringComparison]::OrdinalIgnoreCase) -or
    $archiveRoot.StartsWith($payloadRoot + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
    throw 'The archive output directory must be outside the payload.'
}
$zip = Join-Path $archiveRoot "VoiceDucker-$Runtime.zip"
if (Test-Path -LiteralPath $zip) { throw "Archive already exists: $zip" }
if ($Unsigned -and $env:GITHUB_ACTIONS -ne 'true') { throw 'Local packages must use the appropriate signing certificate.' }
if (-not $Unsigned) {
    if ($Channel -eq 'Local') {
        $certificate = & (Join-Path $root 'scripts/packaging/Get-VibeWareDevelopmentCertificate.ps1') -Publisher 'CN=Umberto Giacobbi'
        try { $thumbprint = $certificate.Thumbprint } finally { $certificate.Dispose() }
        $defaultSigner = Join-Path $root 'scripts/packaging/Sign-VibeWareDevelopmentFile.ps1'
    } else {
        $thumbprint = [Environment]::GetEnvironmentVariable('VIBEWARE_RELEASE_CERTIFICATE_THUMBPRINT', 'Process')
        if ($thumbprint -notmatch '\A[0-9a-fA-F]{40}\z') {
            throw 'Set VIBEWARE_RELEASE_CERTIFICATE_THUMBPRINT to the official release certificate thumbprint.'
        }
        $defaultSigner = Join-Path $root 'scripts/packaging/Sign-VibeWareOfficialFile.ps1'
    }
    $signer = if ($SignerPath) { (Resolve-Path -LiteralPath $SignerPath).Path }
        else { $defaultSigner }
    $signature = Get-AuthenticodeSignature -LiteralPath (Join-Path $folder 'VoiceDucker.exe')
    if ($signature.Status -eq 'NotSigned') {
        & $signer -Path (Join-Path $folder 'VoiceDucker.exe')
        $signature = Get-AuthenticodeSignature -LiteralPath (Join-Path $folder 'VoiceDucker.exe')
    }
    if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Thumbprint -ne $thumbprint -or
        ($Channel -eq 'Release' -and -not $signature.TimeStamperCertificate)) {
        throw 'VoiceDucker.exe must use the selected channel certificate; release signatures also require a timestamp.'
    }
}
Copy-Item -LiteralPath (Join-Path $root 'README.md'), (Join-Path $root 'LICENSE') -Destination $folder
New-Item -ItemType Directory -Force -Path (Join-Path $folder 'docs/screenshots') | Out-Null
Copy-Item -LiteralPath (Join-Path $root 'docs/RELEASING.md'), (Join-Path $root 'docs/DEVELOPMENT.md') -Destination (Join-Path $folder 'docs')
Copy-Item -LiteralPath (Join-Path $root 'docs/screenshots/main-window.png') -Destination (Join-Path $folder 'docs/screenshots')
& python (Join-Path $PSScriptRoot 'collect-notices.py') --mode nuget --target $Runtime --runtime-config (Join-Path $folder 'VoiceDucker.runtimeconfig.json') --output (Join-Path $folder 'third-party-notices')
if ($LASTEXITCODE -ne 0) { throw 'Dependency notice collection failed.' }
New-Item -ItemType Directory -Force -Path (Join-Path $folder 'docs/releases') | Out-Null
Copy-Item -LiteralPath (Join-Path $root 'docs/releases/0.2.0.md') -Destination (Join-Path $folder 'docs/releases')
$stagedZip = Join-Path (Split-Path $zip -Parent) ('.' + [guid]::NewGuid() + '.tmp.zip')
try {
    Compress-Archive -Path (Join-Path $folder '*') -DestinationPath $stagedZip
    $hash = (Get-FileHash -LiteralPath $stagedZip -Algorithm SHA256).Hash.ToLowerInvariant()
    "$hash  $([System.IO.Path]::GetFileName($zip))" | Set-Content -LiteralPath "$stagedZip.sha256" -Encoding ascii
    [IO.File]::Move($stagedZip, $zip, $true)
    [IO.File]::Move("$stagedZip.sha256", "$zip.sha256", $true)
}
finally {
    foreach ($file in @($stagedZip, "$stagedZip.sha256")) {
        if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file -Force }
    }
}
Write-Host "Package ready: $zip"
