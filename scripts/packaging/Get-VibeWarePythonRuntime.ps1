# Copyright (c) 2026 Umberto Giacobbi. SPDX-License-Identifier: MIT
<# Obtain and authenticate an official shared CPython installer; never execute it. #>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('x64','arm64')][string]$Architecture,
    [Parameter(Mandatory)][string]$DestinationDirectory,
    [string]$ExistingPath
)
$ErrorActionPreference = 'Stop'
$version = '3.14.11'
$name = if ($Architecture -eq 'arm64') { "python-$version-arm64.exe" } else { "python-$version-amd64.exe" }
$expected = if ($Architecture -eq 'arm64') {
    '8CDEFCF24CE2315A4C36D39A635FA89662D361ABCF8A4F9409B45643D5E2742E'
} else {
    '6151191BC5710E215E92EDD214056313415330105E563C8028B78054539DABAE'
}
$url = "https://www.python.org/ftp/python/$version/$name"
$directory = Get-Item -LiteralPath $DestinationDirectory -Force
if (-not $directory.PSIsContainer -or ($directory.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw 'DestinationDirectory must be an existing, non-linked directory.'
}
$file = if ($ExistingPath) { (Resolve-Path -LiteralPath $ExistingPath).Path } else { Join-Path $directory.FullName $name }
if (-not $ExistingPath) {
    if (Test-Path -LiteralPath $file) { throw "Installer already exists: $file" }
    Invoke-WebRequest -Uri $url -OutFile $file -MaximumRedirection 0
}
if ((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $expected) { throw 'Python installer SHA-256 does not match the official release.' }
$signature = Get-AuthenticodeSignature -LiteralPath $file
if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch '(^|, )O=Python Software Foundation(,|$)') {
    throw 'Python installer does not have a valid Python Software Foundation signature.'
}
[pscustomobject]@{ Path=$file; Url=$url; Version=$version; Sha256=$expected; Architecture=$Architecture }
