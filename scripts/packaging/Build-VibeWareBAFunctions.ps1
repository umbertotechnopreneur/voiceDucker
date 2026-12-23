# Copyright (c) 2026 Umberto Giacobbi. SPDX-License-Identifier: MIT
# Compile and sign the shared Burn callbacks. Does not install or run tests.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('x64', 'arm64')][string]$Architecture,
    [Parameter(Mandatory)][string]$WixSdkRoot,
    [Parameter(Mandatory)][string]$OutputDirectory,
    [Parameter(Mandatory)][string]$ExecutableRelativePath,
    [string]$WindowsAppRuntimeMetadataPath,
    [ValidatePattern('^\d+\.\d+\.\d+$')][string]$PythonVersion
)
$ErrorActionPreference = 'Stop'
if ($ExecutableRelativePath -notmatch '^[A-Za-z0-9 _.-]+(?:[\\/][A-Za-z0-9 _.-]+)*\.exe$' -or
    @($ExecutableRelativePath -split '[\\/]' | Where-Object { $_ -eq '.' -or $_ -eq '..' }).Count) {
    throw 'ExecutableRelativePath must be a safe path below LocalAppData.'
}
$thumbprint = [Environment]::GetEnvironmentVariable('VIBEWARE_RELEASE_CERTIFICATE_THUMBPRINT', 'Process')
if ($thumbprint -notmatch '\A[0-9a-fA-F]{40}\z') { throw 'The official release certificate thumbprint is required.' }
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
$installation = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if ($LASTEXITCODE -ne 0 -or !$installation) { throw 'Visual Studio C++ Build Tools are required.' }
$devcmd = Join-Path $installation 'Common7/Tools/VsDevCmd.bat'
$root = (Resolve-Path -LiteralPath $WixSdkRoot).Path
$shared = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot 'native')).Path
$source = (Resolve-Path -LiteralPath (Join-Path $shared 'VibeWareBAFunctions.cpp')).Path
$output = [IO.Path]::GetFullPath($OutputDirectory)
[IO.Directory]::CreateDirectory($output) | Out-Null
$items = @(
    $devcmd, $source, $output, $shared,
    (Join-Path $root 'wixtoolset.dutil/build/native/include'),
    (Join-Path $root 'wixtoolset.bootstrapperapplicationapi/build/native/include'),
    (Join-Path $root 'wixtoolset.wixstandardbootstrapperapplicationfunctionapi/lib/native/include'),
    (Join-Path $root "wixtoolset.dutil/build/native/v14/$Architecture/dutil.lib"),
    (Join-Path $root "wixtoolset.bootstrapperapplicationapi/build/native/v14/$Architecture/balutil.lib"),
    (Join-Path $root "wixtoolset.wixstandardbootstrapperapplicationfunctionapi/lib/native/v14/$Architecture/wixstdfn.lib"),
    (Join-Path $shared 'SharedWindowsAppRuntime.h'),
    (Join-Path $shared 'SharedPythonRuntime.h')
)
foreach ($item in $items) {
    if ($item -match '["%!&|<>^\r\n]') { throw "Unsupported character in build path: $item" }
    if (!(Test-Path -LiteralPath $item)) { throw "Missing build input: $item" }
}
$defines = [Collections.Generic.List[string]]::new()
$defines.Add('#define VIBEWARE_HAS_WINAPP ' + [int][bool]$WindowsAppRuntimeMetadataPath)
$defines.Add('#define VIBEWARE_HAS_PYTHON ' + [int][bool]$PythonVersion)
$relative = $ExecutableRelativePath.Replace('/', '\').Replace('\', '\\')
$defines.Add('#define VIBEWARE_EXECUTABLE L"' + $relative + '"')
if ($WindowsAppRuntimeMetadataPath) {
    $metadata = Get-Content -LiteralPath (Resolve-Path -LiteralPath $WindowsAppRuntimeMetadataPath).Path -Raw | ConvertFrom-Json
    $runtime = $metadata.Runtime
    if ($runtime.Identity.PublisherId -cne '8wekyb3d8bbwe') { throw 'Unexpected Windows App Runtime publisher.' }
    foreach ($item in @(@('RUNTIME', $runtime.Version.DotQuadNumber), @('SINGLETON', $runtime.VersionSingleton.String))) {
        $parts = [string]$item[1] -split '\.'
        if ($parts.Count -ne 4 -or @($parts | Where-Object { $_ -notmatch '^\d+$' -or [long]$_ -gt 65535 }).Count) { throw "Invalid runtime version: $($item[1])" }
        # Owner policy: require the same major generation only. This check does
        # not claim every minor or patch is functionally compatible.
        $parts[1] = '0'; $parts[2] = '0'; $parts[3] = '0'
        $names = @('MAJOR','MINOR','BUILD','REVISION')
        for ($index = 0; $index -lt 4; $index++) { $defines.Add("#define VIBEWARE_$($item[0])_$($names[$index]) $([int]$parts[$index])") }
    }
    $ddlm = if ($Architecture -eq 'arm64') { $runtime.Packages.DDLM.Arm64.PackageFamilyName } else { $runtime.Packages.DDLM.X64.PackageFamilyName }
    foreach ($item in @(@('FRAMEWORK', $runtime.Packages.Framework.PackageFamilyName), @('MAIN', $runtime.Packages.Main.PackageFamilyName), @('SINGLETON', $runtime.Packages.Singleton.PackageFamilyName), @('DDLM', $ddlm))) {
        if ([string]$item[1] -notmatch '^[A-Za-z0-9._-]+_8wekyb3d8bbwe$') { throw "Invalid package family: $($item[1])" }
        $defines.Add('#define VIBEWARE_' + $item[0] + '_FAMILY L"' + $item[1] + '"')
    }
}
if ($PythonVersion) {
    $python = $PythonVersion -split '\.'
    if (@($python | Where-Object { [long]$_ -gt 65535 }).Count) { throw 'Python version is out of range.' }
    $defines.Add('#define VIBEWARE_PYTHON_MAJOR ' + [int]$python[0])
    $defines.Add('#define VIBEWARE_PYTHON_MINOR 0')
    $defines.Add('#define VIBEWARE_PYTHON_PATCH 0')
}
$config = Join-Path $output 'VibeWareProductConfig.h'
$dll = Join-Path $output 'VibeWareBAFunctions.dll'
$object = Join-Path $output 'VibeWareBAFunctions.obj'
foreach ($path in @($config, $dll, $object)) { if (Test-Path -LiteralPath $path) { throw "Build output already exists: $path" } }
[IO.File]::WriteAllLines($config, $defines)
$command = 'call "{0}" -arch={1} -host_arch=x64 >nul && cl /nologo /std:c++20 /EHsc /LD /W4 /WX /I"{2}" /I"{3}" /I"{4}" /I"{5}" /I"{6}" /Fo"{7}" "{8}" /link /OUT:"{9}" "{10}" "{11}" "{12}" advapi32.lib comctl32.lib ole32.lib oleaut32.lib shell32.lib shlwapi.lib msi.lib gdiplus.lib user32.lib userenv.lib version.lib windowsapp.lib' -f `
    $devcmd, $Architecture, $items[4], $items[5], $items[6], $shared, $output, $object, $source, $dll, $items[7], $items[8], $items[9]
Push-Location -LiteralPath $output
try { & cmd.exe /d /c $command; if ($LASTEXITCODE -ne 0) { throw "Native compilation failed: $LASTEXITCODE" } }
finally { Pop-Location }
& (Join-Path $PSScriptRoot 'Sign-VibeWareOfficialFile.ps1') -Path $dll
Write-Output $dll
