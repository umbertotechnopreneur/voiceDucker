# Copyright (c) 2026 Umberto Giacobbi. SPDX-License-Identifier: MIT
<#
.SYNOPSIS
Download one official .NET 10 runtime installer and verify its digest and signer.
.DESCRIPTION
The output object supplies the local source file and its immutable Microsoft URL
to the WiX binder. The caller owns the destination directory and its cleanup.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('x64','arm64')][string]$Architecture,
    [Parameter(Mandatory)][ValidateSet('core','desktop')][string]$RuntimeType,
    [Parameter(Mandatory)][version]$MinimumRuntimeVersion,
    [Parameter(Mandatory)][string]$DestinationDirectory
)
$ErrorActionPreference = 'Stop'
if ($MinimumRuntimeVersion.Major -ne 10) { throw 'Only .NET 10 is supported.' }
$destination = Get-Item -LiteralPath $DestinationDirectory -Force
if (!$destination.PSIsContainer -or ($destination.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw 'The destination must be an existing local directory.'
}
$metadataUrl = 'https://builds.dotnet.microsoft.com/dotnet/release-metadata/10.0/releases.json'
$metadata = Invoke-RestMethod -Uri $metadataUrl -MaximumRedirection 0
$releases = @($metadata.releases | Where-Object {
    $_.runtime.version -match '^10\.0\.\d+$' -and [version]$_.runtime.version -ge $MinimumRuntimeVersion
} | Sort-Object { [version]$_.runtime.version } -Descending)
if (!$releases.Count) { throw 'No compatible .NET 10 runtime release was found.' }
$release = $releases[0]
$runtime = if ($RuntimeType -eq 'desktop') { $release.windowsdesktop } else { $release.runtime }
$name = if ($RuntimeType -eq 'desktop') { "windowsdesktop-runtime-win-$Architecture.exe" } else { "dotnet-runtime-win-$Architecture.exe" }
$record = @($runtime.files | Where-Object { $_.name -eq $name -and $_.rid -eq "win-$Architecture" })
if ($record.Count -ne 1 -or $record[0].hash -notmatch '^[a-fA-F0-9]{128}$') {
    throw "Microsoft metadata does not contain one authenticated $name."
}
$url = [uri]$record[0].url
if ($url.Scheme -ne 'https' -or $url.Host -ne 'builds.dotnet.microsoft.com') {
    throw 'The runtime URL is not on the Microsoft .NET build host.'
}
$output = Join-Path $destination.FullName $name
if (Test-Path -LiteralPath $output) { throw "Runtime installer already exists: $output" }
try {
    Invoke-WebRequest -Uri $url.AbsoluteUri -OutFile $output -MaximumRedirection 0
    if ((Get-FileHash -LiteralPath $output -Algorithm SHA512).Hash -ne $record[0].hash) {
        throw 'Runtime SHA-512 does not match Microsoft release metadata.'
    }
    $signature = Get-AuthenticodeSignature -LiteralPath $output
    if ($signature.Status -ne 'Valid' -or
        $signature.SignerCertificate.Subject -notmatch '(^|, )O=Microsoft Corporation(,|$)') {
        throw 'The downloaded runtime does not have a valid Microsoft signature.'
    }
} catch {
    if (Test-Path -LiteralPath $output -PathType Leaf) { [IO.File]::Delete($output) }
    throw
}
[pscustomobject]@{ Path = $output; Url = $url.AbsoluteUri; Version = $runtime.version; Sha512 = $record[0].hash }
