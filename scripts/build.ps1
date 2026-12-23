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
    [string]$Configuration = 'Debug',
    [switch]$Run
)

$ErrorActionPreference = 'Stop'
$projectRoot = [System.IO.Path]::GetFullPath((Split-Path -Parent $PSScriptRoot))
$artifactsRoot = Join-Path $projectRoot 'artifacts'
$runtime = 'win-' + $Architecture.ToLowerInvariant()
$outputDirectory = Join-Path $artifactsRoot (Join-Path "app/$Configuration" $runtime)
$executable = Join-Path $outputDirectory 'VoiceDucker.exe'
$projectFile = Join-Path $projectRoot 'VoiceDucker.csproj'

# A build must not silently replace the files of a running portable instance.
$outputPrefix = [System.IO.Path]::GetFullPath($outputDirectory).TrimEnd('\') + '\'
foreach ($process in @(Get-Process VoiceDucker -ErrorAction SilentlyContinue)) {
    try {
        if ($process.Path -and $process.Path.StartsWith(
                $outputPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw "Close the running VoiceDucker from $outputDirectory before rebuilding."
        }
    }
    finally {
        $process.Dispose()
    }
}

$artifactsRoot = [IO.Path]::GetFullPath($artifactsRoot).TrimEnd([IO.Path]::DirectorySeparatorChar)
$outputDirectory = [IO.Path]::GetFullPath($outputDirectory)
$workRoot = [IO.Path]::GetFullPath((Join-Path $artifactsRoot '.work'))
$workDirectory = Join-Path $workRoot ('voiceducker-' + [guid]::NewGuid().ToString('N'))
$staged = Join-Path $workDirectory 'publish'
$previous = Join-Path $workDirectory 'previous'
$artifactsPrefix = $artifactsRoot + [IO.Path]::DirectorySeparatorChar
foreach ($path in @($outputDirectory, $workRoot, $workDirectory, $staged, $previous)) {
    if (-not $path.StartsWith($artifactsPrefix, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Build output must remain inside this project's artifacts directory: $path"
    }
}
foreach ($path in @($artifactsRoot, (Join-Path $artifactsRoot 'app'),
        (Split-Path -Parent $outputDirectory), $outputDirectory, $workRoot)) {
    if ((Test-Path -LiteralPath $path) -and
        ((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "Build output cannot pass through a symbolic link or junction: $path"
    }
}
[void][IO.Directory]::CreateDirectory($workDirectory)
$replacementSucceeded = $false
try {
    Push-Location -LiteralPath $projectRoot
    try {
        & dotnet publish $projectFile -c $Configuration "-p:Platform=$Architecture" `
            -p:SelfContained=false -p:PublishReadyToRun=false -p:PublishSingleFile=false `
            -r $runtime --no-restore -o $staged -m:8
        if ($LASTEXITCODE -ne 0) { throw 'Portable build failed. Restore dependencies separately when authorized.' }
    }
    finally { Pop-Location }

    $stagedExecutable = Join-Path $staged 'VoiceDucker.exe'
    if (-not (Test-Path -LiteralPath $stagedExecutable -PathType Leaf)) {
        throw "The build did not create $stagedExecutable"
    }
    if ($IsWindows -and $env:GITHUB_ACTIONS -ne 'true') {
        if ($Configuration -eq 'Debug') {
            & (Join-Path $PSScriptRoot 'packaging/Sign-VibeWareDevelopmentFile.ps1') -Path $stagedExecutable -Publisher 'CN=Umberto Giacobbi'
        } else {
            & (Join-Path $PSScriptRoot 'packaging/Sign-VibeWareOfficialFile.ps1') -Path $stagedExecutable
        }
    }

    [void][IO.Directory]::CreateDirectory((Split-Path -Parent $outputDirectory))
    if (Test-Path -LiteralPath $outputDirectory) {
        Move-Item -LiteralPath $outputDirectory -Destination $previous
    }
    try {
        Move-Item -LiteralPath $staged -Destination $outputDirectory
        $replacementSucceeded = $true
    } catch {
        if ((Test-Path -LiteralPath $previous) -and -not (Test-Path -LiteralPath $outputDirectory)) {
            Move-Item -LiteralPath $previous -Destination $outputDirectory
        }
        throw
    }
} finally {
    # Retain the work directory if rollback could not restore the previous output.
    if (-not (Test-Path -LiteralPath $previous) -or $replacementSucceeded) {
        $work = Get-Item -LiteralPath $workDirectory -Force -ErrorAction SilentlyContinue
        if ($work -and -not ($work.Attributes -band [IO.FileAttributes]::ReparsePoint) -and
            $work.FullName -eq $workDirectory -and $work.Parent.FullName -eq $workRoot) {
            Remove-Item -LiteralPath $workDirectory -Recurse -Force
        }
    } else {
        Write-Warning "The previous output is preserved at $previous because replacement did not complete."
    }
}

if (-not (Test-Path -LiteralPath $executable)) {
    throw "The build did not create $executable"
}
Write-Host "VoiceDucker ready: $executable"

if ($Run) {
    if (@(Get-Process VoiceDucker -ErrorAction SilentlyContinue).Count -gt 0) {
        throw 'Close the existing VoiceDucker instance before launching this build.'
    }
    $process = Start-Process -FilePath $executable -WorkingDirectory $outputDirectory -PassThru
    Start-Sleep -Seconds 2
    if ($process.HasExited) {
        throw "VoiceDucker exited immediately with code $($process.ExitCode)."
    }
    Write-Host "VoiceDucker running with process ID $($process.Id)."
}
