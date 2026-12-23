# Copyright (c) 2026 Umberto Giacobbi. SPDX-License-Identifier: MIT
<#
.SYNOPSIS
Signs the Burn engine and the reattached setup bundle with the supplied signer.
.DESCRIPTION
The source bundle is preserved. The signer script must accept a Path parameter
and fail on signature errors. Output and scratch names must be unused.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$WixPath,
    [Parameter(Mandatory)][string]$BundlePath,
    [Parameter(Mandatory)][string]$SignerPath,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-fA-F]{40}$')][string]$ExpectedThumbprint,
    [Parameter(Mandatory)][string]$OutputPath,
    [Parameter(Mandatory)][string]$ScratchDirectory
)
$ErrorActionPreference = 'Stop'
$compiler = (Get-Item -LiteralPath $WixPath).FullName
$bundle = (Get-Item -LiteralPath $BundlePath).FullName
$signer = (Get-Item -LiteralPath $SignerPath).FullName
$scratch = Get-Item -LiteralPath $ScratchDirectory -Force
if (!$scratch.PSIsContainer -or ($scratch.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw 'ScratchDirectory must be an existing directory.'
}
$output = [IO.Path]::GetFullPath($OutputPath)
$engine = Join-Path $scratch.FullName 'burn-engine.exe'
if ((Test-Path -LiteralPath $output) -or (Test-Path -LiteralPath $engine)) {
    throw 'The signed output or scratch engine already exists.'
}
function Invoke-VibeWareBurn([string[]]$Arguments) {
    if ([IO.Path]::GetExtension($compiler) -eq '.dll') { & dotnet --roll-forward Major $compiler @Arguments }
    else { & $compiler @Arguments }
    if ($LASTEXITCODE -ne 0) { throw "WiX Burn failed with exit code $LASTEXITCODE." }
}
Invoke-VibeWareBurn @('burn','detach',$bundle,'-engine',$engine,'-intermediateFolder',$scratch.FullName)
& $signer -Path $engine
$engineSignature = Get-AuthenticodeSignature -LiteralPath $engine
if ($engineSignature.Status -ne 'Valid' -or !$engineSignature.TimeStamperCertificate -or
    $engineSignature.SignerCertificate.Thumbprint -ne $ExpectedThumbprint) { throw 'The Burn engine must use the expected timestamped certificate.' }
Invoke-VibeWareBurn @('burn','reattach',$bundle,'-engine',$engine,'-o',$output,'-intermediateFolder',$scratch.FullName)
& $signer -Path $output
$outputSignature = Get-AuthenticodeSignature -LiteralPath $output
if ($outputSignature.Status -ne 'Valid' -or !$outputSignature.TimeStamperCertificate -or
    $outputSignature.SignerCertificate.Thumbprint -ne $ExpectedThumbprint) {
    throw 'The Burn bundle must use the expected timestamped certificate.'
}
Write-Output $output
