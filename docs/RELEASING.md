# Releasing VoiceDucker

> **File name** `RELEASING.md`<br>
> **Full path** [GitHub copy](https://github.com/umbertotechnopreneur/VoiceDucker/blob/main/docs/RELEASING.md) (filesystem path not applicable to the online edition)<br>
> **Path relative to the VoiceDucker repository root** `docs/RELEASING.md`


The current public portable version is **0.2.0**, with tag **v0.2.0-stable**.
The older 1.0.x values were development/MSIX build numbers. Do not install this
portable release as a downgrade over an existing development MSIX.

## Build and package

On Windows with the .NET 10 SDK and Windows SDK tools:

```powershell
pwsh -NoProfile -File scripts/build.ps1 -Architecture x64 -Configuration Release
pwsh -NoProfile -File scripts/package-portable.ps1 -Runtime win-x64
pwsh -NoProfile -File scripts/build.ps1 -Architecture ARM64 -Configuration Release
pwsh -NoProfile -File scripts/package-portable.ps1 -Runtime win-arm64
```

Do not pass `-Run` to prepare a release. Existing running applications are not
stopped. ZIPs include VoiceDucker, its Windows App SDK and audio libraries, the README,
MIT license, screenshot and dependency notices. The packager opens each ZIP and checks
the shared .NET framework declaration, the CPU architecture of the app and WinUI,
the application files and the absence of bundled .NET runtime binaries.
Keep the files together when extracting. Packaging refuses to overwrite an existing ZIP.

## GitHub

Run **Portable Windows ZIPs** manually and choose a target and configuration.
The default builds a Debug ZIP for Windows x64. Choose `all` only to build both
architectures. Enable `run_tests` only after owner authorization.

For an authorized release, run from `main` with `target=all`,
`configuration=Release`, `release=true`, the matching new `tag`, and
`draft=true`. Review both ZIPs and publish the draft after approval.
Actions retains the latest verified ZIP for each selected target,
configuration and branch until its normal artifact expiry.

Builds compare dependency archive hashes with the pins in
`docs/dependency-imports.json`. Before pinning a new or changed import, stage its
official archive and extracted files and complete a targeted Defender scan.
The catalog records the source and archive hash. Scan results are checked during
the import and then discarded.
Builds and tests never launch antivirus scans or scan generated application files.
Release dependency verification reports identify the reused evidence; they are not
new malware scans or a guarantee that the application is secure.
A build, a passing archive check, and an interactive audio check are separate
facts. ARM64 runtime behavior needs an ARM64 machine.

Release notes for a framework-dependent build identify the shared **Microsoft .NET Runtime 10 for Windows**
(`Microsoft.NETCore.App`) and both supported ZIP architectures, x64 and Arm64. Users with the matching
runtime can extract and run the ZIP immediately. Others can install the matching runtime separately
from [Microsoft](https://dotnet.microsoft.com/en-us/download/dotnet/10.0).
The release workflow adds this requirement when it creates a new release.

Existing tags and release assets are never replaced by the workflow.
The release has no telemetry, signing certificate, or public MSIX package.

## Microsoft Store preparation

The framework-dependent Windows MSIX also requires Microsoft .NET Runtime 10
(`Microsoft.NETCore.App`) matching the package architecture, x64 or Arm64.
Install the matching runtime separately from [Microsoft](https://dotnet.microsoft.com/en-us/download/dotnet/10.0).
For a local deployment, `scripts/package-msix.ps1 -Install` checks that prerequisite before building
or replacing an installed package.

The reserved Store identity is in `Properties/StoreIdentity.json`. Build an unsigned
upload package with `pwsh -NoProfile -File scripts/package-msix.ps1 -Store -Architecture x64`
(or `ARM64`). The script generates a separate manifest, checks the packaged
Name, Publisher, PublisherDisplayName, architecture and version, and rejects
installation or local signing in Store mode. Microsoft signs accepted Store
packages. The source manifest retains the local test identity for sideload updates.

Before submission, run Windows App Certification Kit and test installation and audio
behavior on a clean machine. A local signed MSIX requires its test certificate's
public key to be trusted on the test machine; never distribute its private key.
The owner manages virtual-machine testing.

Create a submission in Partner Center, then configure Store listings. Export listings
as CSV UTF-8, preserve the Field/ID/Type columns, and import a folder containing
the edited CSV and image assets. Localized Store descriptions do not imply that
the app interface supports those languages; VoiceDucker currently uses English UI.
Use the generic website Terms and Privacy URLs, with app-specific data handling
documented here. Follow VibeWare's `templates/APP-PUBLICATION.md` for About and links.

Store screenshots must meet Store-specific image requirements; the README marketing
board is not the Store screenshot template. Prepare clean UI screenshots and a
300 × 300 app tile. Optional hero art is 1920 × 1080 or 3840 × 2160 without text
or application UI. Poster/box art guidance for games is not a requirement for this app.

The Store edition uses `Windows.Services.Store.StoreContext`, initialized with the
WinUI window handle, and the app's Store ID `9P2F2FCRHS85`. Configure a time-limited
30-day trial and the $1.99 base US one-time purchase price in Partner Center.
The app uses Store-provided active/trial/expiration data and the Windows license
cache offline; it does not persist its own trial start or reset trial on reinstall.
The footer's Purchase link opens the Store product page, which displays market
pricing. The title shows days remaining; trial expiry displays a one-time dialog
with Store and GitHub source links. Trial expiry
and Store license changes stop microphone capture and restore owned audio.

License policy boundary tests run with the existing settings test script. Actual
Store trial acquisition, purchase, cancellation, offline cache, expiration and
restoration must also be tested using a Store-installed package and test accounts.
A sideloaded package cannot certify the Store purchase flow. Run WACK before
certification, then use a private-audience Store release to acquire a real license
and complete the Store checks before broad public availability. Source and portable
distribution remain MIT-licensed.

References: [package requirements](https://learn.microsoft.com/en-us/windows/apps/publish/publish-your-app/msix/app-package-requirements),
[listing import/export](https://learn.microsoft.com/en-us/windows/apps/publish/publish-your-app/msix/import-and-export-store-listings),
[Store images](https://learn.microsoft.com/en-us/windows/apps/publish/publish-your-app/msix/screenshots-and-images).

## WinGet publication

Proposed package identifier: `UmbertoGiacobbi.VoiceDucker`. Use package version
`0.2.0` and the exact final GitHub release asset URLs and SHA-256 hashes.
Windows x64 and ARM64 installers use `InstallerType: zip`,
`NestedInstallerType: portable`, and `NestedInstallerFiles` pointing to
`VoiceDucker.exe`. Set `ArchiveBinariesDependOnPath: true` and omit
`PortableCommandAlias`: the .NET app host must run from its installation folder
to find `VoiceDucker.dll` and its Windows App SDK and other application libraries. WinGet adds that folder to
PATH; the launch command is `VoiceDucker.exe` in a newly opened terminal.
Minimum Windows version:
`10.0.22000.0`. Do not hash a separately rebuilt ZIP: use the published bytes.

Validate the version, locale and installer manifests with
`winget validate --manifest <manifest-directory>`, then submit a pull request
under `manifests/u/UmbertoGiacobbi/VoiceDucker/0.2.0/` in
[microsoft/winget-pkgs](https://github.com/microsoft/winget-pkgs).
Do not advertise `winget install --id UmbertoGiacobbi.VoiceDucker --exact` as
available until Microsoft merges and indexes the submission. The GitHub ZIPs
can be available first; review timing is outside the maintainer's control.

For a `Validation-Defender-Error`, inspect the attached validation artifacts
before changing release binaries. A failed signature update or scan operation
is different from a named threat detection. Scan the exact published ZIPs and
their extracted contents with Defender, preserve the results, and report them
on the submission. Request a fresh Microsoft validation if the detection cannot
be reproduced. Test installation and launch from a different working directory
in Windows Sandbox; keep microphone input disabled during this packaging check.

References: [submission](https://learn.microsoft.com/en-us/windows/package-manager/package/repository)
and [archive manifest schema](https://github.com/microsoft/winget-pkgs/blob/master/doc/manifest/schema/1.12.0/installer.md).

> **File name** `RELEASING.md`<br>
> **Full path** [GitHub copy](https://github.com/umbertotechnopreneur/VoiceDucker/blob/main/docs/RELEASING.md) (filesystem path not applicable to the online edition)<br>
> **Path relative to the VoiceDucker repository root** `docs/RELEASING.md`
