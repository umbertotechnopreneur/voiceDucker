# Copyright (c) 2026 Umberto Giacobbi. SPDX-License-Identifier: MIT
# Augment an authored MSI with the signed, immediate prerequisite detector.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Source,
    [Parameter(Mandatory)][string]$ActionDll,
    [Parameter(Mandatory)][string]$MetadataPath,
    [string]$UISource,
    [ValidatePattern('^3\.\d+\.\d+$')][string]$PythonVersion,
    [Parameter(Mandatory)][ValidateSet('x64','arm64')][string]$Architecture,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-fA-F]{40}$')][string]$ExpectedThumbprint
)
$ErrorActionPreference = 'Stop'
$sourcePath = (Resolve-Path -LiteralPath $Source).Path
$action = (Resolve-Path -LiteralPath $ActionDll).Path
$signature = Get-AuthenticodeSignature -LiteralPath $action
if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Thumbprint -ne $ExpectedThumbprint) {
    throw 'The prerequisite action must have the expected valid signature.'
}
if ($signature.SignerCertificate.Issuer -notmatch 'Certum' -or
    $signature.SignerCertificate.Subject -notmatch 'Open Source Developer Umberto Giacobbi' -or
    -not $signature.TimeStamperCertificate) {
    throw 'The prerequisite action must use the personal Certum certificate and a timestamp.'
}
$stream = [IO.File]::OpenRead($action)
try {
    $reader = [IO.BinaryReader]::new($stream)
    if ($reader.ReadUInt16() -ne 0x5a4d) { throw 'The prerequisite action is not a PE binary.' }
    $stream.Position = 0x3c
    $offset = $reader.ReadInt32()
    if ($offset -lt 64 -or $offset -gt $stream.Length - 6) { throw 'Invalid prerequisite action PE header.' }
    $stream.Position = $offset
    if ($reader.ReadUInt32() -ne 0x4550) { throw 'Invalid prerequisite action PE signature.' }
    $machine = $reader.ReadUInt16()
    $expectedMachine = if ($Architecture -eq 'arm64') { 0xaa64 } else { 0x8664 }
    if ($machine -ne $expectedMachine) { throw 'Prerequisite action architecture does not match the MSI.' }
} finally { $stream.Dispose() }
$metadata = Get-Content -LiteralPath (Resolve-Path -LiteralPath $MetadataPath).Path -Raw | ConvertFrom-Json
if ($metadata.Release.Major -ne 2 -or $metadata.Runtime.Identity.PublisherId -cne '8wekyb3d8bbwe') { throw 'Unexpected Windows App Runtime metadata.' }
$runtime = $metadata.Runtime
$ddlm = if ($Architecture -eq 'arm64') { $runtime.Packages.DDLM.Arm64.PackageFamilyName } else { $runtime.Packages.DDLM.X64.PackageFamilyName }
$properties = @{
    VIBEWARE_WINAPP_STATUS='UNKNOWN'; VIBEWARE_WINAPP_VERSION=$runtime.Version.String;
    VIBEWARE_WINAPP_SINGLETON_VERSION=$runtime.VersionSingleton.String;
    VIBEWARE_WINAPP_FRAMEWORK_FAMILY=$runtime.Packages.Framework.PackageFamilyName;
    VIBEWARE_WINAPP_MAIN_FAMILY=$runtime.Packages.Main.PackageFamilyName;
    VIBEWARE_WINAPP_SINGLETON_FAMILY=$runtime.Packages.Singleton.PackageFamilyName;
    VIBEWARE_WINAPP_DDLM_FAMILY=$ddlm
}
if ($PythonVersion) { $properties.VIBEWARE_PYTHON_VERSION = $PythonVersion; $properties.VIBEWARE_PYTHON_STATUS = 'UNKNOWN' }
foreach ($entry in $properties.GetEnumerator()) {
    if ([string]::IsNullOrWhiteSpace([string]$entry.Value)) { throw "Missing metadata: $($entry.Key)" }
}
[xml]$xml = Get-Content -LiteralPath $sourcePath -Raw
$namespace = [Xml.XmlNamespaceManager]::new($xml.NameTable)
$namespace.AddNamespace('w', 'http://wixtoolset.org/schemas/v4/wxs')
$uri = $namespace.LookupNamespace('w')
$package = $xml.SelectSingleNode('/w:Wix/w:Package', $namespace)
if (!$package) { throw 'Missing WiX Package element.' }
function Add-Element([Xml.XmlElement]$Parent, [string]$Name, [hashtable]$Attributes) {
    $element = $xml.CreateElement($Name, $uri)
    foreach ($attribute in $Attributes.GetEnumerator()) { $element.SetAttribute($attribute.Key, [string]$attribute.Value) }
    [void]$Parent.AppendChild($element)
    return $element
}
foreach ($entry in $properties.GetEnumerator()) {
    if ($package.SelectSingleNode("w:Property[@Id='$($entry.Key)']", $namespace)) { throw "Duplicate property: $($entry.Key)" }
    $null = Add-Element $package 'Property' @{ Id=$entry.Key; Value=$entry.Value; Secure='yes' }
}
$null = Add-Element $package 'Binary' @{ Id='VibeWarePrerequisiteProbe'; SourceFile=$action }
$null = Add-Element $package 'CustomAction' @{ Id='VibeWareDetectWinAppRuntime'; BinaryRef='VibeWarePrerequisiteProbe'; DllEntry='VibeWareDetectWindowsAppRuntime'; Execute='immediate'; Return='check' }
$null = Add-Element $package 'CustomAction' @{ Id='VibeWareRequireWinAppRuntime'; Error='Something this app needs is missing or could not be checked. Open the setup program.' }
if ($PythonVersion) {
    $null = Add-Element $package 'CustomAction' @{ Id='VibeWareDetectPython'; BinaryRef='VibeWarePrerequisiteProbe'; DllEntry='VibeWareDetectPython'; Execute='immediate'; Return='check' }
    $null = Add-Element $package 'CustomAction' @{ Id='VibeWareRequirePython'; Error='Something this app needs is missing or could not be checked. Open the setup program.' }
}
foreach ($sequenceName in @('InstallUISequence','InstallExecuteSequence')) {
    $sequence = $package.SelectSingleNode("w:$sequenceName", $namespace)
    if (!$sequence) { $sequence = Add-Element $package $sequenceName @{} }
    $null = Add-Element $sequence 'Custom' @{ Action='VibeWareDetectWinAppRuntime'; Before='LaunchConditions'; Condition='NOT (REMOVE = "ALL")' }
    if ($PythonVersion) { $null = Add-Element $sequence 'Custom' @{ Action='VibeWareDetectPython'; Before='LaunchConditions'; Condition='NOT (REMOVE = "ALL")' } }
}
$execute = $package.SelectSingleNode('w:InstallExecuteSequence', $namespace)
$null = Add-Element $execute 'Custom' @{ Action='VibeWareRequireWinAppRuntime'; After='LaunchConditions'; Condition='NOT (REMOVE = "ALL") AND NOT (VIBEWARE_WINAPP_STATUS = "PRESENT")' }
if ($PythonVersion) { $null = Add-Element $execute 'Custom' @{ Action='VibeWareRequirePython'; After='VibeWareRequireWinAppRuntime'; Condition='NOT (REMOVE = "ALL") AND NOT (VIBEWARE_PYTHON_STATUS = "PRESENT")' } }
foreach ($custom in $package.SelectNodes('w:InstallUISequence/w:Custom|w:InstallExecuteSequence/w:Custom', $namespace)) {
    if ($custom.GetAttribute('Action') -like 'override Wix4NetFxDotNetCompatibilityCheck_*') { $custom.SetAttribute('Condition', 'NOT (REMOVE = "ALL")') }
}
if ($UISource) {
    $uiPath = (Resolve-Path -LiteralPath $UISource).Path
    [xml]$uiXml = Get-Content -LiteralPath $uiPath -Raw
    $uiNamespace = [Xml.XmlNamespaceManager]::new($uiXml.NameTable)
    $uiNamespace.AddNamespace('w', $uri)
} else { $uiXml = $xml; $uiNamespace = $namespace }
$requireDotNet = $uiXml.SelectSingleNode('//w:Custom[@Action="VibeWareRequireRuntime"]', $uiNamespace)
if ($requireDotNet) { $requireDotNet.SetAttribute('Condition', 'NOT (REMOVE = "ALL") AND NOT (VibeWareDotNetResult = "0")') }
$missing = $uiXml.SelectSingleNode('//w:Dialog[@Id="VibeWareMissingRuntime"]', $uiNamespace)
$show = $uiXml.SelectSingleNode('//w:Show[@Dialog="VibeWareMissingRuntime"]', $uiNamespace)
if (!$missing -or !$show) { throw 'The shared missing-prerequisite dialog is required.' }
$runtime = $missing.SelectSingleNode('w:Control[@Id="Runtime"]', $uiNamespace)
$detail = $missing.SelectSingleNode('w:Control[@Id="RuntimeMissing"]', $uiNamespace)
$detectionError = '(VIBEWARE_WINAPP_STATUS = "UNKNOWN" OR VIBEWARE_WINAPP_STATUS = "CONFLICT" OR (VibeWareDotNetResult <> "0" AND VibeWareDotNetResult <> "12289" AND VibeWareDotNetResult <> "12290"))'
$runtime.SetAttribute('Text', '{\VibeWareInstallerHeading}Microsoft components are needed')
$runtime.SetAttribute('Hidden', 'yes')
$runtime.SetAttribute('ShowCondition', "NOT $detectionError")
$error = $runtime.CloneNode($true)
$error.SetAttribute('Id', 'RuntimeCheckError')
$error.SetAttribute('Text', '{\VibeWareInstallerHeading}Could not check a component')
$error.SetAttribute('ShowCondition', $detectionError)
[void]$missing.AppendChild($error)
$detail.SetAttribute('Text', '{\VibeWareInstallerFont}Download the missing components, then open setup again.')
$detail.SetAttribute('Hidden', 'yes')
$detail.SetAttribute('ShowCondition', "NOT $detectionError")
$errorHelp = $detail.CloneNode($true)
$errorHelp.SetAttribute('Id', 'RuntimeCheckHelp')
$errorHelp.SetAttribute('Text', '{\VibeWareInstallerFont}Close setup and try again. Contact support if the problem continues.')
$errorHelp.SetAttribute('ShowCondition', $detectionError)
[void]$missing.AppendChild($errorHelp)
$runtimeLink = $missing.SelectSingleNode('w:Control[@Id="RuntimeLink"]', $uiNamespace)
if ($runtimeLink) { [void]$missing.RemoveChild($runtimeLink) }
$dotNetLink = $uiXml.CreateElement('Control', $uri)
foreach ($entry in @{ Id='DotNetDownload'; Type='Hyperlink'; X='28'; Y='145'; Width='312'; Height='12'; Hidden='yes'; ShowCondition='VibeWareDotNetResult = "12289" OR VibeWareDotNetResult = "12290"'; Text='<a href="https://dotnet.microsoft.com/en-us/download/dotnet/10.0/runtime">Download .NET 10 for Windows</a>' }.GetEnumerator()) { $dotNetLink.SetAttribute($entry.Key, $entry.Value) }
$dotNetLink.SetAttribute('ShowCondition', '(VibeWareDotNetResult = "12289" OR VibeWareDotNetResult = "12290") AND NOT ' + $detectionError)
[void]$missing.AppendChild($dotNetLink)
$winAppLink = $uiXml.CreateElement('Control', $uri)
foreach ($entry in @{ Id='WindowsRuntimeDownload'; Type='Hyperlink'; X='28'; Y='157'; Width='312'; Height='12'; Hidden='yes'; ShowCondition='VIBEWARE_WINAPP_STATUS = "MISSING"'; Text='<a href="https://learn.microsoft.com/en-us/windows/apps/windows-app-sdk/downloads/">Download Windows App Runtime</a>' }.GetEnumerator()) { $winAppLink.SetAttribute($entry.Key, $entry.Value) }
$winAppLink.SetAttribute('ShowCondition', 'VIBEWARE_WINAPP_STATUS = "MISSING" AND NOT ' + $detectionError)
[void]$missing.AppendChild($winAppLink)
$condition = 'UILevel = 5 AND NOT Installed AND NOT (REMOVE = "ALL") AND (NOT (VibeWareDotNetResult = "0") OR NOT (VIBEWARE_WINAPP_STATUS = "PRESENT")'
if ($PythonVersion) { $condition += ' OR NOT (VIBEWARE_PYTHON_STATUS = "PRESENT")' }
$show.SetAttribute('Condition', $condition + ')')
# Italian is the package preview default. Other languages use English.
# Keep these properties local to the UI sequence; the execute sequence never relies on them.
$null = Add-Element $package 'Property' @{ Id='VIBEWARE_TITLE_INSTALL'; Value='Installa VoiceDucker' }
$null = Add-Element $package 'Property' @{ Id='VIBEWARE_TITLE_MANAGE'; Value='Gestisci VoiceDucker' }
$null = Add-Element $package 'Property' @{ Id='VIBEWARE_TITLE_COMPLETE'; Value='Operazione completata' }
$null = Add-Element $package 'SetProperty' @{ Id='VIBEWARE_TITLE_INSTALL'; Value='Install VoiceDucker'; Before='VibeWareMissingRuntime'; Sequence='ui'; Condition='UserLanguageID <> 1040' }
$null = Add-Element $package 'SetProperty' @{ Id='VIBEWARE_TITLE_MANAGE'; Value='Manage VoiceDucker'; Before='VibeWareMissingRuntime'; Sequence='ui'; Condition='UserLanguageID <> 1040' }
$null = Add-Element $package 'SetProperty' @{ Id='VIBEWARE_TITLE_COMPLETE'; Value='Operation completed'; Before='VibeWareMissingRuntime'; Sequence='ui'; Condition='UserLanguageID <> 1040' }
$translations = @(
    @('VibeWareReady','Heading','{\VibeWareInstallerHeading}Installa VoiceDucker'),
    @('VibeWareMissingRuntime','Heading','{\VibeWareInstallerHeading}Installa VoiceDucker'),
    @('VibeWareProgress','Heading','{\VibeWareInstallerHeading}Installa VoiceDucker'),
    @('VibeWareInstalled','Heading','{\VibeWareInstallerHeading}Operazione completata'),
    @('VibeWareMaintenance','Heading','{\VibeWareInstallerHeading}Gestisci VoiceDucker'),
    @('VibeWareConfirm','Heading','{\VibeWareInstallerHeading}Gestisci VoiceDucker'),
    @('VibeWareReady','Ready','Il programma installerà [ProductName] per il tuo account Windows.'),
    @('VibeWareReady','ReadyHeading','{\VoiceDuckerBodyHeading}VoiceDucker è pronto per l''installazione'),
    @('VibeWareReady','ProductLink','{\VibeWareInstallerFont}<a href="[ARPURLINFOABOUT]">Visita la pagina ufficiale di [ProductName]</a>'),
    @('VibeWareReady','Install','Installa'), @('VibeWareReady','Cancel','Annulla'),
    @('VibeWareMissingRuntime','Runtime','{\VibeWareInstallerHeading}Servono componenti Microsoft'),
    @('VibeWareMissingRuntime','RuntimeMissing','{\VibeWareInstallerFont}Scarica i componenti mancanti e riapri il programma.'),
    @('VibeWareMissingRuntime','RuntimeCheckError','{\VibeWareInstallerHeading}Non riesco a verificare un componente'),
    @('VibeWareMissingRuntime','RuntimeCheckHelp','{\VibeWareInstallerFont}Chiudi e riprova. Se il problema continua, contatta l''assistenza.'),
    @('VibeWareMissingRuntime','DotNetDownload','<a href="https://dotnet.microsoft.com/it-it/download/dotnet/10.0/runtime">Scarica .NET 10 per Windows</a>'),
    @('VibeWareMissingRuntime','WindowsRuntimeDownload','<a href="https://learn.microsoft.com/it-it/windows/apps/windows-app-sdk/downloads/">Scarica Windows App Runtime</a>'),
    @('VibeWareMissingRuntime','ProductLink','{\VibeWareInstallerFont}<a href="[ARPURLINFOABOUT]">Visita la pagina ufficiale di [ProductName]</a>'),
    @('VibeWareMissingRuntime','Close','Chiudi'),
    @('VibeWareProgress','Status','{\VibeWareInstallerFont}Preparazione in corso…'),
    @('VibeWareProgress','ProductLink','{\VibeWareInstallerFont}<a href="[ARPURLINFOABOUT]">Visita la pagina ufficiale di [ProductName]</a>'),
    @('VibeWareProgress','Cancel','Annulla'),
    @('VibeWareInstalled','Details','{\VibeWareInstallerFont}[ProductName] è stato installato con successo.'),
    @('VibeWareInstalled','Maintained','{\VibeWareInstallerFont}[ProductName] è pronto.'),
    @('VibeWareInstalled','SupportWebsite','<a href="[ARPURLINFOABOUT]">Visita il sito per assistenza e supporto</a>'),
    @('VibeWareInstalled','Launch','{\VibeWareInstallerFont}Avvia il programma'),
    @('VibeWareInstalled','Finish','Fine'),
    @('VibeWareMaintenance','RemoveHelp','Rimuove l''app da questo PC.'),
    @('VibeWareMaintenance','RepairHeading','{\VoiceDuckerBodyHeading}Ripara'),
    @('VibeWareMaintenance','RemoveHeading','{\VoiceDuckerBodyHeading}Disinstalla'),
    @('VibeWareMaintenance','ProductLink','<a href="[ARPURLINFOABOUT]">Visita la pagina ufficiale di [ProductName]</a>'),
    @('VibeWareMaintenance','Remove','Disinstalla'),
    @('VibeWareMaintenance','RepairHelp','Ripristina i file dell''app.'),
    @('VibeWareMaintenance','Repair','Ripara'), @('VibeWareMaintenance','Cancel','Annulla'),
    @('VibeWareConfirm','ConfirmText','Vuoi procedere con l''operazione selezionata?'),
    @('VibeWareConfirm','Confirm','Continua'), @('VibeWareConfirm','Cancel','Annulla'),
    @('VibeWareReady','Tagline','{\VibeWareInstallerFont}Abbassa la musica quando parli.'),
    @('VibeWareMissingRuntime','Tagline','{\VibeWareInstallerFont}Abbassa la musica quando parli.'),
    @('VibeWareProgress','Tagline','{\VibeWareInstallerFont}Abbassa la musica quando parli.'),
    @('VibeWareInstalled','Tagline','{\VibeWareInstallerFont}Abbassa la musica quando parli.'),
    @('VibeWareMaintenance','Tagline','{\VibeWareInstallerFont}Abbassa la musica quando parli.'),
    @('VibeWareConfirm','Tagline','{\VibeWareInstallerFont}Abbassa la musica quando parli.')
)
$index = 0
foreach ($entry in $translations) {
    $control = $uiXml.SelectSingleNode("//w:Dialog[@Id='$($entry[0])']/w:Control[@Id='$($entry[1])']", $uiNamespace)
    if (!$control) { continue }
    $index++
    $name = "VIBEWARE_UI_TEXT_$index"
    $defaultText = $control.GetAttribute('Text')
    $defaultText = $defaultText.Replace('[ProductName]', $package.GetAttribute('Name'))
    $defaultText = $defaultText.Replace('[ProductVersion]', $package.GetAttribute('Version'))
    $defaultText = $defaultText.Replace('[VibeWareManifesto]', 'https://umbertogiacobbi.biz/vibeware/manifesto/')
    $about = $package.SelectSingleNode("w:Property[@Id='ARPURLINFOABOUT']", $namespace)
    if ($about) { $defaultText = $defaultText.Replace('[ARPURLINFOABOUT]', $about.GetAttribute('Value')) }
    $italianText = $entry[2].Replace('[ProductName]', $package.GetAttribute('Name')).Replace('[ProductVersion]', $package.GetAttribute('Version'))
    $italianText = $italianText.Replace('[VibeWareManifesto]', 'https://umbertogiacobbi.biz/vibeware/manifesto/')
    if ($about) { $italianText = $italianText.Replace('[ARPURLINFOABOUT]', $about.GetAttribute('Value')) }
    $null = Add-Element $package 'Property' @{ Id=$name; Value=$italianText }
    $null = Add-Element $package 'SetProperty' @{ Id=$name; Value=$defaultText; Before='VibeWareMissingRuntime'; Sequence='ui'; Condition='UserLanguageID <> 1040' }
    $control.SetAttribute('Text', "[$name]")
}
$xml.Save($sourcePath)
if ($UISource) { $uiXml.Save($uiPath) }
