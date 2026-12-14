#Requires -Version 5.1
<#
.SYNOPSIS
    Focused regression tests for cfe-borrow / cfe-validate of the 1c-metadata-manage
    skill (support ticket 4e6f4e67, reported against 96c4d96).

.DESCRIPTION
    Each case pins one defect of the Configurator-shape comparison:

      1. Forms/<Form>.xml of a borrowed form carried an empty <InternalInfo/>;
         Configurator 2.20 marks the Form property as Extended.
      2. CommandSet ended the form-property copy, so CommandSet and every
         property after it (AutoTime, UsePostingMode, RepostOnWrite, ...) were
         lost in both the form and BaseForm.
      3. A single attribute (or tabular-section column) could not be borrowed,
         and the main attribute came only with the whole data-path cascade.
      4. A new extension ChildObjects entry was sorted by name inside its type
         group; Configurator appends it to the end of the group. Since the
         2e75b0f sync cfe-borrow follows NEW_OBJECT_POSITION from .dev.env like
         cf-edit / meta-compile: end by default, byName on request.
      5. A borrowed form always got an empty Ext/Form/Module.bsl.
      6. A borrowed Document had no <RegisterRecords/>.
      7. cfe-validate check 12 only warned about a CommonPicture / StyleItem the
         borrowed form references but the extension does not borrow. cfe-borrow
         left a style: reference to an unborrowed configuration style item.
      8. Detect-FormatVersion passed the file byte length to String.Substring.
      9. ExcludedCommand was removed inside ChildItems, leaving an element (a
         table without Add / Copy) with an empty CommandSet in both parts
         (ticket 2b392369). The set stays only while the element keeps its
         DataPath: an unbound table has no Add / Copy and 8.3.27 rejects it.
     10. ChoiceParameterLinks and TypeLink kept a readable object path. The
         platform rejects that path when the attribute is not borrowed
         (GitHub issue 33). The borrowed form must carry the source-form link
         code in both parts, and must not use the extension id 1000001.
     11. Re-borrowing an object rewrote its XML and lost own attributes
         (upstream 8fe727e3); -Module adds a module and its PropertyState
         to an object that is already borrowed. A merge after a column
         borrow went into the tabular section's ChildObjects (b5662a38).
     12. A data processor shell had no <ChildObjects/> and a chart of
         characteristic types shell no Characteristic generated type, so
         the extension did not load (upstream 8925bd58, 902b643a).

    The cases under 3 follow upstream 2e75b0f: a subobject is borrowed
    through the a67314ec path (its refusal names the missing child), and
    the Only main attribute is copied whole from the source form
    (d3ea8262), so its <Type> keeps the source line layout.

    The fixtures under fixtures/cfe-borrow/ are materialized with CRLF and a
    UTF-8 BOM into a temp directory; no 1C platform or infobase is needed.

    NOTE: this file is deliberately pure ASCII (Windows PowerShell 5.1 reads a
    BOM-less .ps1 as ANSI). Cyrillic identifiers live in the fixture files; the
    assertions below address them by pattern or read them from the fixtures.

.PARAMETER Filter
    Run only cases whose name matches this wildcard pattern.

.PARAMETER KeepWorkDir
    Do not delete the temp working directory - useful when a case fails.

.EXAMPLE
    powershell -NoProfile -File tools\tests\cfe-borrow-regression.ps1
    powershell -NoProfile -File tools\tests\cfe-borrow-regression.ps1 -Filter 'attribute*'
#>
[CmdletBinding()]
param(
    [string]$Filter = '*',
    [switch]$KeepWorkDir
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$RepoRoot    = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$FixturesDir = Join-Path $PSScriptRoot 'fixtures\cfe-borrow'
$ScriptsDir    = Join-Path $RepoRoot 'content\skills\1c-metadata-manage\tools\1c-cfe-manage\scripts'
$CfeBorrow     = Join-Path $ScriptsDir 'cfe-borrow.ps1'
$CfeValidate   = Join-Path $ScriptsDir 'cfe-validate.ps1'
$MetaEdit      = Join-Path $RepoRoot 'content\skills\1c-metadata-manage\tools\1c-meta-edit\scripts\meta-edit.ps1'
$SubsystemEdit = Join-Path $RepoRoot 'content\skills\1c-metadata-manage\tools\1c-subsystem-manage\scripts\subsystem-edit.ps1'

foreach ($required in @($CfeBorrow, $CfeValidate, $MetaEdit, $SubsystemEdit, (Join-Path $FixturesDir 'base'), (Join-Path $FixturesDir 'extension'))) {
    if (-not (Test-Path -LiteralPath $required)) { throw "Missing prerequisite: $required" }
}

# ---------------------------------------------------------------- infrastructure

$script:Cases    = @()
$script:Failures = @()

function Register-Case([string]$Name, [scriptblock]$Body) {
    $script:Cases += [pscustomobject]@{ Name = $Name; Body = $Body }
}

function Fail([string]$Message) { throw [System.Exception]::new($Message) }

function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { Fail $Message }
}

function Assert-Equal($Expected, $Actual, [string]$What) {
    if ("$Expected" -ne "$Actual") { Fail "$What : expected [$Expected], got [$Actual]" }
}

# File text without BOM, line breaks normalized to LF (the tools write CRLF).
function Read-Text([string]$Path) {
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $offset = if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { 3 } else { 0 }
    return ([System.Text.Encoding]::UTF8.GetString($bytes, $offset, $bytes.Length - $offset) -replace "`r`n", "`n")
}

function Test-SameBytes([byte[]]$Before, [string]$Path) {
    return ([Convert]::ToBase64String($Before) -eq [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($Path)))
}

# Materializes a fixture tree with a UTF-8 BOM and the requested EOL.
function Copy-Fixture([string]$Name, [string]$Dest, [string]$Eol = "`r`n") {
    $src = Join-Path $FixturesDir $Name
    New-Item -ItemType Directory -Path $Dest -Force | Out-Null
    $bom = New-Object System.Text.UTF8Encoding($true)
    foreach ($file in (Get-ChildItem -LiteralPath $src -Recurse -File)) {
        $rel = $file.FullName.Substring($src.Length).TrimStart('\', '/')
        $out = Join-Path $Dest $rel
        New-Item -ItemType Directory -Path (Split-Path $out -Parent) -Force | Out-Null
        $text = Read-Text $file.FullName
        if ($Eol -ne "`n") { $text = $text -replace "`n", $Eol }
        [System.IO.File]::WriteAllText($out, $text, $bom)
    }
}

function Invoke-Tool([string]$Script, [string[]]$ToolArgs, [string]$WorkDir) {
    $stdout = [System.IO.Path]::GetTempFileName()
    $stderr = [System.IO.Path]::GetTempFileName()
    try {
        $psArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$Script`"")
        foreach ($a in $ToolArgs) {
            if ($a -match '\s') { $psArgs += "`"$a`"" } else { $psArgs += $a }
        }
        $psExe = if ($PSVersionTable.PSEdition -eq 'Core' -and -not $IsWindows) { Join-Path $PSHOME 'pwsh' } else { 'powershell.exe' }
        $proc = Start-Process -FilePath $psExe -ArgumentList $psArgs `
            -WorkingDirectory $WorkDir -NoNewWindow -Wait -PassThru `
            -RedirectStandardOutput $stdout -RedirectStandardError $stderr
        return [pscustomobject]@{
            ExitCode = $proc.ExitCode
            StdOut   = (Get-Content -LiteralPath $stdout -Raw -Encoding UTF8)
            StdErr   = (Get-Content -LiteralPath $stderr -Raw -Encoding UTF8)
        }
    } finally {
        Remove-Item -LiteralPath $stdout, $stderr -Force -ErrorAction SilentlyContinue
    }
}

# A fresh base configuration + extension pair for one case.
function New-Workspace([string]$Work) {
    $ws = [pscustomobject]@{ Work = $Work; Base = (Join-Path $Work 'base'); Ext = (Join-Path $Work 'ext') }
    Copy-Fixture 'base' $ws.Base
    Copy-Fixture 'extension' $ws.Ext
    return $ws
}

function Invoke-Borrow($Ws, [string]$Object, [string[]]$Extra = @(), [int]$ExpectExit = 0) {
    $toolArgs = @('-ExtensionPath', $Ws.Ext, '-ConfigPath', $Ws.Base, '-Object', $Object) + $Extra
    $run = Invoke-Tool $CfeBorrow $toolArgs $Ws.Work
    Assert-Equal $ExpectExit $run.ExitCode "cfe-borrow $Object exit code (stderr: $($run.StdErr))"
    return $run
}

function Invoke-Validate($Ws, [string[]]$Extra = @()) {
    return (Invoke-Tool $CfeValidate (@('-ExtensionPath', $Ws.Ext, '-Detailed') + $Extra) $Ws.Work)
}

function Get-Xml([string]$Path) {
    $doc = New-Object System.Xml.XmlDocument
    $doc.PreserveWhitespace = $true
    $doc.Load($Path)
    $ns = New-Object System.Xml.XmlNamespaceManager($doc.NameTable)
    $ns.AddNamespace('md', 'http://v8.1c.ru/8.3/MDClasses')
    $ns.AddNamespace('xr', 'http://v8.1c.ru/8.3/xcf/readable')
    return [pscustomobject]@{ Doc = $doc; Ns = $ns }
}

# <Type> block of a named attribute, as text with its own line layout (LF).
function Get-AttributeTypeText($Xml, [string]$XPath) {
    $node = $Xml.Doc.SelectSingleNode($XPath, $Xml.Ns)
    Assert-True ($null -ne $node) "node not found: $XPath"
    $type = $node.SelectSingleNode('md:Properties/md:Type', $Xml.Ns)
    return ([regex]::Replace($type.OuterXml, '\s+xmlns(?::\w+)?="[^"]*"', '') -replace "`r`n", "`n")
}

# Text between the line after $StartMarker and the first $EndMarker after it.
function Get-Slice([string]$Text, [string]$StartMarker, [string]$EndMarker) {
    $s = $Text.IndexOf($StartMarker)
    Assert-True ($s -ge 0) "marker not found: $StartMarker"
    $s = $Text.IndexOf("`n", $s) + 1
    $e = $Text.IndexOf($EndMarker, $s)
    Assert-True ($e -ge 0) "marker not found: $EndMarker"
    return $Text.Substring($s, $e - $s)
}

function Add-Tab([string]$Block) {
    # BaseForm shifts every tag line one tab deeper; a continuation line of a text keeps its bytes.
    return (($Block.TrimEnd("`n") -split "`n" | ForEach-Object { if ($_ -match '^\s*<') { "`t$_" } else { $_ } }) -join "`n") + "`n"
}

function Get-ChildObjectEntries([string]$ConfigurationXml) {
    $text = Read-Text $ConfigurationXml
    $block = [regex]::Match($text, '(?s)<ChildObjects>(.*?)</ChildObjects>').Groups[1].Value
    return @([regex]::Matches($block, '<(\w+)>([^<]*)</\1>') | ForEach-Object { "$($_.Groups[1].Value):$($_.Groups[2].Value)" })
}

$FormRel     = 'Documents\Zakaz\Forms\DocumentForm'
$FormObject  = 'Document.Zakaz.Form.DocumentForm'

# ---------------------------------------------------------------- 1. form metadata InternalInfo

Register-Case 'form metadata: InternalInfo marks the Form property Extended' {
    param($work)
    $ws = New-Workspace $work
    Invoke-Borrow $ws $FormObject | Out-Null
    $meta = Read-Text (Join-Path $ws.Ext "$FormRel.xml")
    $expected = "`t`t<InternalInfo>`n`t`t`t<xr:PropertyState>`n`t`t`t`t<xr:Property>Form</xr:Property>`n`t`t`t`t<xr:State>Extended</xr:State>`n`t`t`t</xr:PropertyState>`n`t`t</InternalInfo>`n`t`t<Properties>"
    Assert-True $meta.Contains($expected) "form metadata lacks the 2.20 PropertyState block:`n$meta"
    Assert-True (-not $meta.Contains('<InternalInfo/>')) 'form metadata still has an empty InternalInfo'
    $srcUuid = (Get-Xml (Join-Path $ws.Base "$FormRel.xml")).Doc.DocumentElement.SelectSingleNode('*[local-name()="Form"]').GetAttribute('uuid')
    Assert-True $meta.Contains("<ExtendedConfigurationObject>$srcUuid</ExtendedConfigurationObject>") 'form is not linked to the source form uuid'
}

# ---------------------------------------------------------------- 2. CommandSet and the properties after it

Register-Case 'form: CommandSet and every property before AutoCommandBar reach the form and BaseForm' {
    param($work)
    $ws = New-Workspace $work
    Invoke-Borrow $ws $FormObject | Out-Null
    $src = Read-Text (Join-Path $ws.Base "$FormRel\Ext\Form.xml")
    $out = Read-Text (Join-Path $ws.Ext "$FormRel\Ext\Form.xml")
    $srcProps = Get-Slice $src '<Form ' "`t<AutoCommandBar"
    foreach ($probe in @("`t<CommandSet>`n`t`t<ExcludedCommand>Copy</ExcludedCommand>", "`t<AutoTime>CurrentOrLast</AutoTime>", "`t<UsePostingMode>Auto</UsePostingMode>", "`t<RepostOnWrite>true</RepostOnWrite>")) {
        Assert-True $srcProps.Contains($probe) "fixture sanity: source properties lack $probe"
    }
    Assert-Equal $srcProps (Get-Slice $out '<Form ' "`t<AutoCommandBar") 'form properties of the borrowed form'
    Assert-Equal (Add-Tab $srcProps) (Get-Slice $out '<BaseForm ' "`t`t<AutoCommandBar") 'form properties of BaseForm'
}

# ---------------------------------------------------------------- 3. single attribute, column, main attribute alone

Register-Case 'attribute: Document.X.Attribute.Y borrows that attribute alone' {
    param($work)
    $ws = New-Workspace $work
    Invoke-Borrow $ws 'Document.Zakaz.Attribute.Kontragent' | Out-Null
    $objFile = Join-Path $ws.Ext 'Documents\Zakaz.xml'
    $ext = Get-Xml $objFile
    $src = Get-Xml (Join-Path $ws.Base 'Documents\Zakaz.xml')
    $attrs = $ext.Doc.SelectNodes('/md:MetaDataObject/md:Document/md:ChildObjects/md:Attribute', $ext.Ns)
    Assert-Equal 1 $attrs.Count 'adopted attributes'
    Assert-Equal 0 ($ext.Doc.SelectNodes('//md:TabularSection', $ext.Ns)).Count 'adopted tabular sections'
    $a = $attrs[0]
    Assert-Equal 'Kontragent' $a.SelectSingleNode('md:Properties/md:Name', $ext.Ns).InnerText 'attribute name'
    Assert-Equal 'Adopted' $a.SelectSingleNode('md:Properties/md:ObjectBelonging', $ext.Ns).InnerText 'ObjectBelonging'
    $srcAttrXPath = '/md:MetaDataObject/md:Document/md:ChildObjects/md:Attribute[md:Properties/md:Name="Kontragent"]'
    $srcUuid = $src.Doc.SelectSingleNode($srcAttrXPath, $src.Ns).GetAttribute('uuid')
    Assert-Equal $srcUuid $a.SelectSingleNode('md:Properties/md:ExtendedConfigurationObject', $ext.Ns).InnerText 'ExtendedConfigurationObject'
    Assert-Equal (Get-AttributeTypeText $src $srcAttrXPath) (Get-AttributeTypeText $ext '/md:MetaDataObject/md:Document/md:ChildObjects/md:Attribute') 'attribute <Type> block'
    # The type object is borrowed as a shell; nothing else cascades.
    Assert-True (Test-Path (Join-Path $ws.Ext 'Catalogs\Kontragenty.xml')) 'type object Catalog.Kontragenty not borrowed'
    Assert-True (-not (Test-Path (Join-Path $ws.Ext 'Catalogs\Nomenklatura.xml'))) 'Catalog.Nomenklatura borrowed by a cascade'
    $entries = Get-ChildObjectEntries (Join-Path $ws.Ext 'Configuration.xml')
    Assert-True ($entries -contains 'Catalog:Kontragenty') 'Catalog.Kontragenty not registered'
    Assert-True ($entries -contains 'Document:Zakaz') 'Document.Zakaz not registered'
    # Re-run is idempotent.
    $before = [System.IO.File]::ReadAllBytes($objFile)
    Invoke-Borrow $ws 'Document.Zakaz.Attribute.Kontragent' | Out-Null
    Assert-True (Test-SameBytes $before $objFile) 're-borrow changed the object file'
    # An unknown attribute is refused before anything is written, not taken for an object name.
    $bad = Invoke-Borrow $ws 'Document.Zakaz.Attribute.Missing' -ExpectExit 1
    # PowerShell wraps the stderr record at the console width, even inside a word.
    Assert-True (($bad.StdErr -replace '\s+', '') -match "Attribute'Missing'notfoundinDocument\.Zakaz") "unexpected refusal: $($bad.StdErr)"
    Assert-True (Test-SameBytes $before $objFile) 'a refused borrow changed the object file'
    # The kind segment may be Russian, as the type may be.
    $rekvizit = -join @(0x0420, 0x0435, 0x043A, 0x0432, 0x0438, 0x0437, 0x0438, 0x0442 | ForEach-Object { [char]$_ })
    Invoke-Borrow $ws "Document.Zakaz.$rekvizit.Summa" | Out-Null
    $after = Get-Xml $objFile
    $names = @($after.Doc.SelectNodes('/md:MetaDataObject/md:Document/md:ChildObjects/md:Attribute/md:Properties/md:Name', $after.Ns) | ForEach-Object { $_.InnerText })
    Assert-Equal 'Kontragent,Summa' ($names -join ',') 'attributes after a Russian-kind borrow'
}

Register-Case 'attribute: a tabular-section column path borrows the section with that column' {
    param($work)
    $ws = New-Workspace $work
    Invoke-Borrow $ws 'Document.Zakaz.TabularSection.Tovary.Attribute.Kolichestvo' | Out-Null
    Invoke-Borrow $ws 'Document.Zakaz.TabularSection.Tovary.Attribute.Nomenklatura' | Out-Null
    $ext = Get-Xml (Join-Path $ws.Ext 'Documents\Zakaz.xml')
    $src = Get-Xml (Join-Path $ws.Base 'Documents\Zakaz.xml')
    $tsList = $ext.Doc.SelectNodes('/md:MetaDataObject/md:Document/md:ChildObjects/md:TabularSection', $ext.Ns)
    Assert-Equal 1 $tsList.Count 'adopted tabular sections'
    Assert-Equal 0 ($ext.Doc.SelectNodes('/md:MetaDataObject/md:Document/md:ChildObjects/md:Attribute', $ext.Ns)).Count 'top-level attributes'
    $ts = $tsList[0]
    $srcTsXPath = '/md:MetaDataObject/md:Document/md:ChildObjects/md:TabularSection[md:Properties/md:Name="Tovary"]'
    $srcTs = $src.Doc.SelectSingleNode($srcTsXPath, $src.Ns)
    Assert-Equal $srcTs.GetAttribute('uuid') $ts.SelectSingleNode('md:Properties/md:ExtendedConfigurationObject', $ext.Ns).InnerText 'tabular section ExtendedConfigurationObject'
    $cats = @($ts.SelectNodes('md:InternalInfo/xr:GeneratedType', $ext.Ns) | ForEach-Object { $_.GetAttribute('category') })
    Assert-Equal 'TabularSection,TabularSectionRow' ($cats -join ',') 'tabular section generated types'
    $cols = @($ts.SelectNodes('md:ChildObjects/md:Attribute', $ext.Ns))
    Assert-Equal 'Kolichestvo,Nomenklatura' (($cols | ForEach-Object { $_.SelectSingleNode('md:Properties/md:Name', $ext.Ns).InnerText }) -join ',') 'columns in borrow order'
    foreach ($col in $cols) {
        $name = $col.SelectSingleNode('md:Properties/md:Name', $ext.Ns).InnerText
        $srcColXPath = "$srcTsXPath/md:ChildObjects/md:Attribute[md:Properties/md:Name=`"$name`"]"
        Assert-Equal $src.Doc.SelectSingleNode($srcColXPath, $src.Ns).GetAttribute('uuid') $col.SelectSingleNode('md:Properties/md:ExtendedConfigurationObject', $ext.Ns).InnerText "column $name ExtendedConfigurationObject"
        Assert-Equal (Get-AttributeTypeText $src $srcColXPath) (Get-AttributeTypeText $ext "/md:MetaDataObject/md:Document/md:ChildObjects/md:TabularSection/md:ChildObjects/md:Attribute[md:Properties/md:Name=`"$name`"]") "column $name <Type> block"
    }
    Assert-True (Test-Path (Join-Path $ws.Ext 'Catalogs\Nomenklatura.xml')) 'column type object Catalog.Nomenklatura not borrowed'
    Assert-True (-not (Test-Path (Join-Path $ws.Ext 'Catalogs\Kontragenty.xml'))) 'Catalog.Kontragenty borrowed without being asked for'
    $v = Invoke-Validate $ws
    Assert-Equal 0 $v.ExitCode "cfe-validate after column borrowing:`n$($v.StdOut)"
}

Register-Case 'form: -BorrowMainAttribute Only adds the main attribute without the cascade' {
    param($work)
    $ws = New-Workspace $work
    # UseAlways on the source main attribute names an object attribute that Only does not borrow.
    $objekt = -join @(0x041E, 0x0431, 0x044A, 0x0435, 0x043A, 0x0442 | ForEach-Object { [char]$_ })
    $srcFormPath = Join-Path $ws.Base "$FormRel\Ext\Form.xml"
    $srcText = Read-Text $srcFormPath
    $savedData = "`t`t`t<SavedData>true</SavedData>`n"
    Assert-True $srcText.Contains($savedData) 'fixture main attribute has no SavedData line'
    $srcText = $srcText.Replace($savedData, $savedData + "`t`t`t<UseAlways>`n`t`t`t`t<Field>$objekt.Kontragent</Field>`n`t`t`t</UseAlways>`n")
    [System.IO.File]::WriteAllText($srcFormPath, ($srcText -replace "`n", "`r`n"), (New-Object System.Text.UTF8Encoding($true)))
    Invoke-Borrow $ws $FormObject @('-BorrowMainAttribute', 'Only') | Out-Null
    $out = Read-Text (Join-Path $ws.Ext "$FormRel\Ext\Form.xml")
    # The source main attribute is copied whole (its own line layout), only the id becomes 1000001.
    Assert-Equal 2 ([regex]::Matches($out, '<Attribute name="[^"]+" id="1000001">\s*<Type>\s*<v8:Type>cfg:DocumentObject\.Zakaz</v8:Type>\s*</Type>\s*<MainAttribute>true</MainAttribute>')).Count 'main attribute in the form and in BaseForm'
    Assert-Equal 0 ([regex]::Matches($out, '<UseAlways>|<Columns>')).Count 'UseAlways / Columns left on the Only main attribute'
    Assert-Equal 0 ([regex]::Matches($out, 'DataPath>')).Count 'data paths left in the borrowed form'
    # Stripped the same way in both parts: BaseForm ChildItems is the form's ChildItems one tab deeper.
    $formItems = Get-Slice $out '<Form ' "`n`t<Attributes>"
    $formItems = $formItems.Substring($formItems.IndexOf("`n`t<ChildItems>") + 1) + "`n"
    $baseItems = Get-Slice $out '<BaseForm ' "`n`t`t<Attributes>"
    $baseItems = $baseItems.Substring($baseItems.IndexOf("`n`t`t<ChildItems>") + 1) + "`n"
    Assert-Equal (Add-Tab $formItems) $baseItems 'BaseForm ChildItems vs form ChildItems'
    $obj = Read-Text (Join-Path $ws.Ext 'Documents\Zakaz.xml')
    Assert-True (-not ($obj -match '<Attribute ')) 'object attributes cascaded into the borrowed document'
    Assert-True (-not (Test-Path (Join-Path $ws.Ext 'Catalogs\Kontragenty.xml'))) 'attribute type objects cascaded'
}

Register-Case 'form: an element CommandSet keeps its ExcludedCommand list while the element stays bound' {
    param($work)
    $tableSet = '<CommandSet>\s*<ExcludedCommand>Add</ExcludedCommand>\s*<ExcludedCommand>Copy</ExcludedCommand>\s*</CommandSet>'
    $emptySet = '<CommandSet>\s*</CommandSet>|<CommandSet/>'
    # -BorrowMainAttribute Form keeps the table bound to Object.Tovary: the set stays in both parts.
    $ws = New-Workspace (Join-Path $work 'bound')
    Invoke-Borrow $ws $FormObject @('-BorrowMainAttribute', 'Form') | Out-Null
    $out = Read-Text (Join-Path $ws.Ext "$FormRel\Ext\Form.xml")
    Assert-Equal 2 ([regex]::Matches($out, $tableSet)).Count 'table CommandSet with Add/Copy in the form and in BaseForm'
    Assert-Equal 0 ([regex]::Matches($out, $emptySet)).Count 'empty CommandSet in the borrowed form'
    # Without the main attribute the table loses its DataPath, and with it the Add / Copy commands:
    # the platform rejects such a set (8.3.27, "invalid form item command name"). It goes whole.
    $ws = New-Workspace (Join-Path $work 'skeleton')
    $skeletonRun = Invoke-Borrow $ws $FormObject
    Assert-True ($skeletonRun.StdOut -match 'BorrowMainAttribute Form') 'skeleton borrow did not warn that data paths were stripped'
    $out = Read-Text (Join-Path $ws.Ext "$FormRel\Ext\Form.xml")
    Assert-Equal 0 ([regex]::Matches($out, '<ExcludedCommand>Add</ExcludedCommand>')).Count 'unbound table kept its CommandSet'
    Assert-Equal 0 ([regex]::Matches($out, $emptySet)).Count 'empty CommandSet in the skeleton form'
    # The form-level CommandSet is a form property and stays in both parts in every mode.
    Assert-Equal 2 ([regex]::Matches($out, '<CommandSet>\s*<ExcludedCommand>Copy</ExcludedCommand>\s*<ExcludedCommand>SetDeletionMark</ExcludedCommand>')).Count 'form-level CommandSet in the form and in BaseForm'
}

# ---------------------------------------------------------------- 4. ChildObjects order

Register-Case 'ChildObjects: a borrowed object is appended to the end of its type group' {
    param($work)
    $ws = New-Workspace $work
    Invoke-Borrow $ws 'Catalog.Alpha ;; Document.Zakaz ;; Catalog.Kontragenty' | Out-Null
    $entries = @(Get-ChildObjectEntries (Join-Path $ws.Ext 'Configuration.xml') | Where-Object { $_ -notlike 'Language:*' })
    Assert-Equal 'Catalog:Zeta,Catalog:Alpha,Catalog:Kontragenty,Document:Zakaz' ($entries -join ',') 'extension ChildObjects order'
}

Register-Case 'ChildObjects: NEW_OBJECT_POSITION=byName in .dev.env places the entry by name' {
    param($work)
    $ws = New-Workspace $work
    # The tool runs with the case directory as its working directory; .dev.env is found upward from it.
    [System.IO.File]::WriteAllText((Join-Path $ws.Work '.dev.env'), "NEW_OBJECT_POSITION=byName`r`n", (New-Object System.Text.UTF8Encoding($false)))
    Invoke-Borrow $ws 'Catalog.Kontragenty ;; Catalog.Alpha' | Out-Null
    $entries = @(Get-ChildObjectEntries (Join-Path $ws.Ext 'Configuration.xml') | Where-Object { $_ -notlike 'Language:*' })
    Assert-Equal 'Catalog:Alpha,Catalog:Kontragenty,Catalog:Zeta' ($entries -join ',') 'extension ChildObjects order under byName'
}

# ---------------------------------------------------------------- 5. form module

Register-Case 'form module: no empty Module.bsl, an existing one survives re-borrow' {
    param($work)
    $ws = New-Workspace $work
    Invoke-Borrow $ws $FormObject | Out-Null
    $moduleDir = Join-Path $ws.Ext "$FormRel\Ext\Form"
    $module = Join-Path $moduleDir 'Module.bsl'
    Assert-True (-not (Test-Path $module)) 'an empty Module.bsl was written for the borrowed form'
    Assert-True (-not (Test-Path $moduleDir)) 'an empty Ext/Form directory was left behind'
    New-Item -ItemType Directory -Path $moduleDir -Force | Out-Null
    $code = "&AtClient`r`nProcedure Probe()`r`nEndProcedure`r`n"
    [System.IO.File]::WriteAllText($module, $code, (New-Object System.Text.UTF8Encoding($true)))
    $before = [System.IO.File]::ReadAllBytes($module)
    Invoke-Borrow $ws $FormObject | Out-Null
    Assert-True (Test-Path $module) 're-borrow deleted the form module'
    Assert-True (Test-SameBytes $before $module) 're-borrow changed the form module'
}

# ---------------------------------------------------------------- 6. Document RegisterRecords

Register-Case 'document: a borrowed Document carries an empty RegisterRecords' {
    param($work)
    $ws = New-Workspace $work
    Invoke-Borrow $ws 'Document.Zakaz' | Out-Null
    $obj = Read-Text (Join-Path $ws.Ext 'Documents\Zakaz.xml')
    Assert-True ($obj -match "</ExtendedConfigurationObject>`n`t`t`t<RegisterRecords/>`n`t`t</Properties>") "no <RegisterRecords/> in the borrowed document:`n$obj"
}

# ---------------------------------------------------------------- 7. cfe-validate check 12 (+ check 11 module warning)

Register-Case 'cfe-validate: fresh form borrow is clean; an unborrowed CommonPicture / StyleItem is an error' {
    param($work)
    $ws = New-Workspace $work
    Invoke-Borrow $ws $FormObject | Out-Null
    $v = Invoke-Validate $ws
    Assert-Equal 0 $v.ExitCode "cfe-validate after a form borrow:`n$($v.StdOut)"
    Assert-True (-not ($v.StdOut -match 'Module\.bsl missing')) "borrowed form without a module reported:`n$($v.StdOut)"
    Assert-True (-not ($v.StdOut -match '\[(ERROR|WARN)\]\s+12\.')) "check 12 complained about a complete borrow:`n$($v.StdOut)"
    # Drop the auto-borrowed picture and style item from the extension: the form now references both.
    $cfg = Join-Path $ws.Ext 'Configuration.xml'
    $text = [System.IO.File]::ReadAllText($cfg)
    $text = [regex]::Replace($text, '\r?\n\t*<(CommonPicture|StyleItem)>[^<]*</\1>', '')
    [System.IO.File]::WriteAllText($cfg, $text, (New-Object System.Text.UTF8Encoding($true)))
    $v = Invoke-Validate $ws
    Assert-Equal 1 $v.ExitCode "cfe-validate exit code with unborrowed dependencies:`n$($v.StdOut)"
    Assert-True ($v.StdOut -match '\[ERROR\] 12\. [^\r\n]*CommonPicture\.PicA') "missing CommonPicture is not an error:`n$($v.StdOut)"
    Assert-True ($v.StdOut -match '\[ERROR\] 12\. [^\r\n]*StyleItem\.') "missing StyleItem is not an error:`n$($v.StdOut)"
    Assert-True (-not ($v.StdOut -match 'FormTextColor')) "platform style item reported:`n$($v.StdOut)"
}

Register-Case 'form: a style missing from the export fails the call and is not stripped' {
    param($work)
    $ws = New-Workspace $work
    $srcForm = Read-Text (Join-Path $ws.Base "$FormRel\Ext\Form.xml")
    $styleNames = @([regex]::Matches($srcForm, 'style:([^<"\s]+)') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
    $platform = 'FormTextColor'
    $configStyle = @($styleNames | Where-Object { $_ -and ($_ -ne $platform) })
    Assert-True ($configStyle.Count -ge 1) 'fixture has no configuration style reference'
    Remove-Item -LiteralPath (Join-Path $ws.Base 'StyleItems') -Recurse -Force
    $run = Invoke-Borrow $ws $FormObject @() 1
    Assert-True ($run.StdErr -match 'StyleItem\.') "missing style was not reported:`n$($run.StdErr)"
    $out = Read-Text (Join-Path $ws.Ext "$FormRel\Ext\Form.xml")
    foreach ($name in $configStyle) {
        Assert-True $out.Contains("style:$name") "missing style reference was stripped: $name"
    }
    Assert-True $out.Contains("style:$platform") 'platform style item was stripped'
    Assert-True (-not (Test-Path (Join-Path $ws.Ext 'StyleItems'))) 'a missing source style item was still borrowed'
}

# ---------------------------------------------------------------- 8. Detect-FormatVersion character length

Register-Case 'format version: a short Cyrillic Configuration.xml does not throw on Substring' {
    param($work)
    $ws = New-Workspace $work
    $cfg = Join-Path $ws.Ext 'Configuration.xml'
    $cyr = -join @(0x0422, 0x0435, 0x0441, 0x0442 | ForEach-Object { [char]$_ })
    $short = "<?xml version=`"1.0`" encoding=`"UTF-8`"?>`r`n" +
        "<MetaDataObject xmlns=`"http://v8.1c.ru/8.3/MDClasses`" version=`"2.20`">`r`n" +
        "`t<Configuration uuid=`"e0e0e0e0-0000-4000-8000-000000000001`">`r`n" +
        "`t`t<Properties><Name>$cyr</Name><NamePrefix></NamePrefix></Properties>`r`n" +
        "`t`t<ChildObjects></ChildObjects>`r`n" +
        "`t</Configuration>`r`n</MetaDataObject>`r`n"
    [System.IO.File]::WriteAllText($cfg, $short, (New-Object System.Text.UTF8Encoding($true)))
    $fileBytes = [System.IO.File]::ReadAllBytes($cfg)
    $charLen = ([System.IO.File]::ReadAllText($cfg, [System.Text.Encoding]::UTF8)).Length
    $byteLen = $fileBytes.Length
    $reproduces = $false
    if (($byteLen -le 2000) -and ($byteLen -gt $charLen)) { $reproduces = $true }
    Assert-True $reproduces "fixture did not reproduce the byte/char mismatch ($byteLen bytes, $charLen chars)"
    $run = Invoke-Borrow $ws 'Catalog.Alpha'
    $stderrText = ''
    if ($null -ne $run.StdErr) { $stderrText = [string]$run.StdErr }
    $substringThrew = $stderrText.Contains('Substring')
    Assert-True (-not $substringThrew) "Detect-FormatVersion still uses file byte length: $stderrText"
    Assert-Equal 0 $run.ExitCode "borrow after a short Cyrillic Configuration.xml (stderr: $stderrText)"
    $saved = Read-Text $cfg
    $hasVersion = $saved.Contains('version="2.20"')
    $hasCatalog = $saved.Contains('<Catalog>Alpha</Catalog>')
    Assert-True $hasVersion 'format version was not read from the short Configuration.xml'
    Assert-True $hasCatalog 'borrow did not register the object'
}

# ---------------------------------------------------------------- 10. choice-parameter and type-link codes

function Add-LinkProbe([string]$FormPath) {
    $objekt = -join @(0x041E, 0x0431, 0x044A, 0x0435, 0x043A, 0x0442 | ForEach-Object { [char]$_ })
    $text = Read-Text $FormPath
    $lines = @(
        "`t`t<InputField name=`"LinkProbe`" id=`"40`">",
        "`t`t`t<ChoiceParameterLinks>",
        "`t`t`t`t<xr:Link>",
        "`t`t`t`t`t<xr:Name>Filter.Owner</xr:Name>",
        "`t`t`t`t`t<xr:DataPath xsi:type=`"xs:string`">$objekt.Kontragent</xr:DataPath>",
        "`t`t`t`t`t<xr:ValueChange>Clear</xr:ValueChange>",
        "`t`t`t`t</xr:Link>",
        "`t`t`t`t<xr:Link>",
        "`t`t`t`t`t<xr:Name>Filter.Number</xr:Name>",
        "`t`t`t`t`t<xr:DataPath xsi:type=`"xs:string`">$objekt.Number</xr:DataPath>",
        "`t`t`t`t`t<xr:ValueChange>Clear</xr:ValueChange>",
        "`t`t`t`t</xr:Link>",
        "`t`t`t`t<xr:Link>",
        "`t`t`t`t`t<xr:Name>Filter.Column</xr:Name>",
        "`t`t`t`t`t<xr:DataPath xsi:type=`"xs:string`">$objekt.Tovary.Kolichestvo</xr:DataPath>",
        "`t`t`t`t`t<xr:ValueChange>Clear</xr:ValueChange>",
        "`t`t`t`t</xr:Link>",
        "`t`t`t`t<xr:Link>",
        "`t`t`t`t`t<xr:Name>Filter.Missing</xr:Name>",
        "`t`t`t`t`t<xr:DataPath xsi:type=`"xs:string`">$objekt.MissingField</xr:DataPath>",
        "`t`t`t`t`t<xr:ValueChange>Clear</xr:ValueChange>",
        "`t`t`t`t</xr:Link>",
        "`t`t`t`t<xr:Link>",
        "`t`t`t`t`t<xr:Name>Filter.Extra</xr:Name>",
        "`t`t`t`t`t<xr:DataPath xsi:type=`"xs:string`">Extra</xr:DataPath>",
        "`t`t`t`t`t<xr:ValueChange>Clear</xr:ValueChange>",
        "`t`t`t`t</xr:Link>",
        "`t`t`t</ChoiceParameterLinks>",
        "`t`t`t<TypeLink>",
        "`t`t`t`t<xr:DataPath>$objekt.Summa</xr:DataPath>",
        "`t`t`t`t<xr:LinkItem>0</xr:LinkItem>",
        "`t`t`t</TypeLink>",
        "`t`t`t<ContextMenu name=`"LinkProbeContext`" id=`"41`"/>",
        "`t`t`t<ExtendedTooltip name=`"LinkProbeExt`" id=`"42`"/>",
        "`t`t</InputField>",
        "`t`t<Table name=`"Rows`" id=`"77`">",
        "`t`t`t<DataPath>$objekt.Tovary</DataPath>",
        "`t`t`t<ContextMenu name=`"RowsContext`" id=`"78`"/>",
        "`t`t`t<AutoCommandBar name=`"RowsBar`" id=`"79`"/>",
        "`t`t`t<ExtendedTooltip name=`"RowsExt`" id=`"80`"/>",
        "`t`t`t<ChildItems>",
        "`t`t`t`t<InputField name=`"RowsQty`" id=`"81`">",
        "`t`t`t`t`t<TypeLink>",
        "`t`t`t`t`t`t<xr:DataPath>Items.Rows.CurrentData.Kolichestvo</xr:DataPath>",
        "`t`t`t`t`t`t<xr:LinkItem>0</xr:LinkItem>",
        "`t`t`t`t`t</TypeLink>",
        "`t`t`t`t`t<ContextMenu name=`"RowsQtyContext`" id=`"82`"/>",
        "`t`t`t`t`t<ExtendedTooltip name=`"RowsQtyExt`" id=`"83`"/>",
        "`t`t`t`t</InputField>",
        "`t`t`t</ChildItems>",
        "`t`t</Table>"
    )
    $probe = ($lines -join "`n") + "`n"
    # The form-level close is the one immediately followed by Attributes. A bare
    # "</ChildItems>" also matches the command bar's close, because that line
    # merely has one more tab in front of the same suffix.
    $marker = "`t</ChildItems>`n`t<Attributes>"
    Assert-True $text.Contains($marker) 'fixture ChildItems/Attributes boundary not found'
    $text = $text.Replace($marker, ($probe + $marker))
    $extra = "`t`t<Attribute name=`"Extra`" id=`"9`">`n`t`t`t<Type><v8:Type>xs:string</v8:Type></Type>`n`t`t</Attribute>`n"
    Assert-True $text.Contains("`t</Attributes>") 'fixture has no Attributes close tag'
    $text = $text.Replace("`t</Attributes>", ($extra + "`t</Attributes>"))
    $text = $text -replace "`n", "`r`n"
    [System.IO.File]::WriteAllText($FormPath, $text, (New-Object System.Text.UTF8Encoding($true)))
}

function Get-NamedLinkPaths([string]$Xml, [string]$Name) {
    $pattern = '(?s)<xr:Name>' + [regex]::Escape($Name) + '</xr:Name>\s*<xr:DataPath[^>]*>([^<]*)</xr:DataPath>'
    return @([regex]::Matches($Xml, $pattern) | ForEach-Object { $_.Groups[1].Value })
}

function Assert-Link([string]$Xml, [string]$Name, [string]$Expected) {
    $got = @(Get-NamedLinkPaths $Xml $Name)
    Assert-Equal 2 $got.Count "link $Name copies (form and BaseForm)"
    Assert-Equal $Expected $got[0] "link $Name in the form"
    Assert-Equal $Expected $got[1] "link $Name in BaseForm"
}

function Get-TypeLinkPaths([string]$Xml) {
    return @([regex]::Matches($Xml, '(?s)<TypeLink>\s*<xr:DataPath>([^<]*)</xr:DataPath>') | ForEach-Object { $_.Groups[1].Value })
}

function Assert-TypePathCount([string]$Xml, [string]$Path, [int]$Expected) {
    $n = @((Get-TypeLinkPaths $Xml) | Where-Object { $_ -ceq $Path }).Count
    Assert-Equal $Expected $n "TypeLink [$Path]"
}

function Get-MetaUuid($Xml, [string]$Name) {
    $node = $Xml.Doc.SelectSingleNode("//*[local-name()='Properties']/*[local-name()='Name' and .='$Name']/parent::*/parent::*")
    Assert-True ($null -ne $node) "source object has no $Name"
    return $node.GetAttribute('uuid')
}

Register-Case 'form: choice and type links use the source-form code when the attribute is not borrowed' {
    param($work)
    $objekt = -join @(0x041E, 0x0431, 0x044A, 0x0435, 0x043A, 0x0442 | ForEach-Object { [char]$_ })
    $srcObj = Get-Xml (Join-Path $FixturesDir 'base\Documents\Zakaz.xml')
    $kontr = Get-MetaUuid $srcObj 'Kontragent'
    $summa = Get-MetaUuid $srcObj 'Summa'
    $tovary = Get-MetaUuid $srcObj 'Tovary'
    $qty = Get-MetaUuid $srcObj 'Kolichestvo'
    $srcForm = Get-Xml (Join-Path $FixturesDir 'base\Documents\Zakaz\Forms\DocumentForm\Ext\Form.xml')
    $main = $srcForm.Doc.SelectSingleNode("//*[local-name()='Attribute'][*[local-name()='MainAttribute']='true']")
    Assert-True ($null -ne $main) 'fixture form has no main attribute'
    $mainId = $main.GetAttribute('id')
    $readableOwner = "$objekt.Kontragent"
    $readableSumma = "$objekt.Summa"
    $readableColumn = "$objekt.Tovary.Kolichestvo"
    $currentText = 'Items.Rows.CurrentData.Kolichestvo'
    $currentCode = "77:$('02023637-7868-4a5f-8576-835a76e0c9ba')/0:$qty"
    $ownerCode = "$mainId/0:$kontr"
    $summaCode = "$mainId/0:$summa"
    $columnCode = "$mainId/0:$tovary/0:$qty"
    $numberCode = "$mainId/-2"

    function Invoke-LinkedBorrow([string]$Dir, [string[]]$Extra) {
        $ws = New-Workspace $Dir
        Add-LinkProbe (Join-Path $ws.Base "$FormRel\Ext\Form.xml")
        Invoke-Borrow $ws $FormObject $Extra | Out-Null
        $out = Read-Text (Join-Path $ws.Ext "$FormRel\Ext\Form.xml")
        Assert-True (-not $out.Contains('1000001/0:')) 'link code used the extension main-attribute id'
        return $out
    }

    $plain = Invoke-LinkedBorrow (Join-Path $work 'plain') @()
    Assert-Link $plain 'Filter.Owner' $ownerCode
    Assert-Link $plain 'Filter.Number' $numberCode
    Assert-Link $plain 'Filter.Column' $columnCode
    Assert-Equal 0 @(Get-NamedLinkPaths $plain 'Filter.Missing').Count 'unresolved link was kept'
    Assert-Link $plain 'Filter.Extra' '9'
    Assert-TypePathCount $plain $summaCode 2
    Assert-TypePathCount $plain $currentCode 2
    Assert-Equal 0 @((Get-TypeLinkPaths $plain) | Where-Object { $_ -like 'Items.*' }).Count 'readable Items TypeLink left in the skeleton'

    $only = Invoke-LinkedBorrow (Join-Path $work 'only') @('-BorrowMainAttribute', 'Only')
    Assert-Link $only 'Filter.Owner' $mainId
    Assert-Link $only 'Filter.Number' $mainId
    Assert-Link $only 'Filter.Column' $mainId
    Assert-Link $only 'Filter.Missing' $mainId
    Assert-Link $only 'Filter.Extra' '9'
    Assert-TypePathCount $only $mainId 2
    Assert-TypePathCount $only $currentText 2

    $formMode = Invoke-LinkedBorrow (Join-Path $work 'form') @('-BorrowMainAttribute', 'Form')
    Assert-Link $formMode 'Filter.Owner' $readableOwner
    Assert-Link $formMode 'Filter.Number' $mainId
    Assert-Link $formMode 'Filter.Column' $readableColumn
    Assert-Link $formMode 'Filter.Missing' $mainId
    Assert-Link $formMode 'Filter.Extra' '9'
    Assert-TypePathCount $formMode $mainId 2
    Assert-TypePathCount $formMode $currentText 2
    Assert-Equal 0 @((Get-TypeLinkPaths $formMode) | Where-Object { $_ -ceq $readableSumma }).Count 'unborrowed Summa stayed readable in Form mode'

    $all = Invoke-LinkedBorrow (Join-Path $work 'all') @('-BorrowMainAttribute', 'All')
    Assert-Link $all 'Filter.Owner' $readableOwner
    Assert-Link $all 'Filter.Number' $mainId
    Assert-Link $all 'Filter.Column' $readableColumn
    Assert-Link $all 'Filter.Missing' $mainId
    Assert-Link $all 'Filter.Extra' '9'
    Assert-TypePathCount $all $readableSumma 2
    Assert-TypePathCount $all $currentText 2
}

# ---------------------------------------------------------------- 11. re-borrow protection, -Module

Register-Case 're-borrow: a borrowed object is not rewritten; -Module adds the module and its mark' {
    param($work)
    $ws = New-Workspace $work
    Invoke-Borrow $ws 'Document.Zakaz' | Out-Null
    $objFile = Join-Path $ws.Ext 'Documents\Zakaz.xml'
    # An own attribute added after the borrow (as meta-edit would) must survive every re-borrow.
    $text = Read-Text $objFile
    Assert-True $text.Contains("`t`t<ChildObjects/>") 'fixture shell has no empty ChildObjects'
    $own = "`t`t<ChildObjects>`n`t`t`t<Attribute uuid=`"e0e0e0e0-0000-4000-8000-0000000000f1`">`n`t`t`t`t<Properties>`n" +
        "`t`t`t`t`t<Name>trOwn</Name>`n`t`t`t`t`t<Synonym/>`n`t`t`t`t`t<Comment/>`n`t`t`t`t`t<Type>`n" +
        "`t`t`t`t`t`t<v8:Type>xs:boolean</v8:Type>`n`t`t`t`t`t</Type>`n`t`t`t`t</Properties>`n`t`t`t</Attribute>`n`t`t</ChildObjects>"
    $text = $text.Replace("`t`t<ChildObjects/>", $own)
    [System.IO.File]::WriteAllText($objFile, ($text -replace "`n", "`r`n"), (New-Object System.Text.UTF8Encoding($true)))
    $before = [System.IO.File]::ReadAllBytes($objFile)
    $run = Invoke-Borrow $ws 'Document.Zakaz'
    Assert-True (Test-SameBytes $before $objFile) 're-borrow rewrote the borrowed object'
    Assert-True ($run.StdOut -match '\[UP-TO-DATE\] Document\.Zakaz') "no up-to-date notice:`n$($run.StdOut)"
    $entries = @(Get-ChildObjectEntries (Join-Path $ws.Ext 'Configuration.xml') | Where-Object { $_ -eq 'Document:Zakaz' })
    Assert-Equal 1 $entries.Count 'Document.Zakaz entries in the extension ChildObjects'
    # -Module on a re-borrow: the module file and its PropertyState, the own attribute stays.
    Invoke-Borrow $ws 'Document.Zakaz' @('-Module', 'ObjectModule') | Out-Null
    $module = Join-Path $ws.Ext 'Documents\Zakaz\Ext\ObjectModule.bsl'
    Assert-True (Test-Path $module) 'ObjectModule.bsl was not created'
    $after = Read-Text $objFile
    Assert-True $after.Contains('<Name>trOwn</Name>') 'own attribute lost on a re-borrow with -Module'
    Assert-True ($after -match '<xr:PropertyState>\s*<xr:Property>ObjectModule</xr:Property>\s*<xr:State>Extended</xr:State>\s*</xr:PropertyState>') "no ObjectModule PropertyState:`n$after"
    Assert-True (-not (Test-Path (Join-Path $ws.Ext 'Documents\Zakaz\Ext\ManagerModule.bsl'))) 'a module that was not asked for was created'
    # Module code survives a further re-borrow.
    $code = "Procedure Probe() Export`r`nEndProcedure`r`n"
    [System.IO.File]::WriteAllText($module, $code, (New-Object System.Text.UTF8Encoding($true)))
    $moduleBefore = [System.IO.File]::ReadAllBytes($module)
    $objBefore = [System.IO.File]::ReadAllBytes($objFile)
    Invoke-Borrow $ws 'Document.Zakaz' @('-Module', 'ObjectModule') | Out-Null
    Assert-True (Test-SameBytes $moduleBefore $module) 're-borrow changed the object module'
    Assert-True (Test-SameBytes $objBefore $objFile) 'a repeated -Module duplicated the PropertyState'
}

Register-Case 'merge: -BorrowMainAttribute after a column borrow writes into the object own ChildObjects' {
    param($work)
    $ws = New-Workspace $work
    Invoke-Borrow $ws 'Document.Zakaz.TabularSection.Tovary.Attribute.Kolichestvo' | Out-Null
    Invoke-Borrow $ws $FormObject @('-BorrowMainAttribute', 'Form') | Out-Null
    $ext = Get-Xml (Join-Path $ws.Ext 'Documents\Zakaz.xml')
    $own = $ext.Doc.SelectSingleNode('/md:MetaDataObject/md:Document/md:ChildObjects', $ext.Ns)
    $kinds = @($own.ChildNodes | Where-Object { $_.NodeType -eq 'Element' } | ForEach-Object { $_.LocalName })
    Assert-Equal 'Attribute,Form,TabularSection' ($kinds -join ',') 'own ChildObjects of the borrowed document (Document kind order)'
    $topAttrs = @($own.SelectNodes('md:Attribute/md:Properties/md:Name', $ext.Ns) | ForEach-Object { $_.InnerText })
    Assert-Equal 'Kontragent' ($topAttrs -join ',') 'object attributes borrowed for the form'
    # The merged attribute keeps the source <Type> layout, as the round-trip dump writes it (8.3.27).
    $src = Get-Xml (Join-Path $ws.Base 'Documents\Zakaz.xml')
    $kXPath = '/md:MetaDataObject/md:Document/md:ChildObjects/md:Attribute[md:Properties/md:Name="Kontragent"]'
    Assert-Equal (Get-AttributeTypeText $src $kXPath) (Get-AttributeTypeText $ext $kXPath) 'merged attribute <Type> block'
    # The form shows the table on Object.Tovary: the missing column is merged into the borrowed section,
    # after the column that was already there; nothing lands in the section from the object level.
    $cols = @($own.SelectNodes('md:TabularSection/md:ChildObjects/*', $ext.Ns) | ForEach-Object { $_.SelectSingleNode('md:Properties/md:Name', $ext.Ns).InnerText })
    Assert-Equal 'Kolichestvo,Nomenklatura' ($cols -join ',') 'tabular-section columns after the form borrow'
    Assert-Equal 1 @($own.SelectNodes('md:TabularSection', $ext.Ns)).Count 'tabular sections in the borrowed document'
}

# ---------------------------------------------------------------- 12. container shells

function Get-GeneratedCategories($Xml, [string]$XPath) {
    return @($Xml.Doc.SelectNodes("$XPath/md:InternalInfo/xr:GeneratedType", $Xml.Ns) | ForEach-Object { $_.GetAttribute('category') })
}

Register-Case 'shell: a borrowed data processor carries an empty ChildObjects and its generated types' {
    param($work)
    $ws = New-Workspace $work
    Invoke-Borrow $ws 'DataProcessor.Obrabotka' | Out-Null
    $ext = Get-Xml (Join-Path $ws.Ext 'DataProcessors\Obrabotka.xml')
    $xp = '/md:MetaDataObject/md:DataProcessor'
    $co = $ext.Doc.SelectSingleNode("$xp/md:ChildObjects", $ext.Ns)
    Assert-True ($null -ne $co) 'data processor shell has no ChildObjects (the platform rejects the load)'
    Assert-Equal 0 @($co.ChildNodes | Where-Object { $_.NodeType -eq 'Element' }).Count 'children of the shell ChildObjects'
    Assert-Equal 'Object,Manager' ((Get-GeneratedCategories $ext $xp) -join ',') 'data processor generated types'
    Assert-Equal 'DataProcessorObject.Obrabotka' $ext.Doc.SelectSingleNode("$xp/md:InternalInfo/xr:GeneratedType[@category='Object']", $ext.Ns).GetAttribute('name') 'Object generated type name'
    Assert-True ((Get-ChildObjectEntries (Join-Path $ws.Ext 'Configuration.xml')) -contains 'DataProcessor:Obrabotka') 'DataProcessor.Obrabotka not registered'
    $v = Invoke-Validate $ws
    Assert-Equal 0 $v.ExitCode "cfe-validate after a data processor borrow:`n$($v.StdOut)"
}

Register-Case 'shell: a borrowed chart of characteristic types carries the Characteristic generated type' {
    param($work)
    $ws = New-Workspace $work
    Invoke-Borrow $ws 'ChartOfCharacteristicTypes.VidySvoystv' | Out-Null
    $ext = Get-Xml (Join-Path $ws.Ext 'ChartsOfCharacteristicTypes\VidySvoystv.xml')
    $xp = '/md:MetaDataObject/md:ChartOfCharacteristicTypes'
    Assert-Equal 'Object,Ref,Selection,List,Characteristic,Manager' ((Get-GeneratedCategories $ext $xp) -join ',') 'chart of characteristic types generated types'
    Assert-Equal 'Characteristic.VidySvoystv' $ext.Doc.SelectSingleNode("$xp/md:InternalInfo/xr:GeneratedType[@category='Characteristic']", $ext.Ns).GetAttribute('name') 'Characteristic generated type name'
    Assert-True ($null -ne $ext.Doc.SelectSingleNode("$xp/md:ChildObjects", $ext.Ns)) 'chart of characteristic types shell has no ChildObjects'
    $v = Invoke-Validate $ws
    Assert-Equal 0 $v.ExitCode "cfe-validate after a chart of characteristic types borrow:`n$($v.StdOut)"
}

Register-Case 'form: Form mode keeps named tabular columns, AnyIBRef and drops AdditionalColumns options' {
    param($work)
    $ws = New-Workspace $work
    $objPath = Join-Path $ws.Base 'Documents\Zakaz.xml'
    $obj = Read-Text $objPath
    $marker = '<Attribute uuid="a2a2a2a2-0000-4000-8000-000000000002">'
    $start = $obj.IndexOf($marker)
    Assert-True ($start -ge 0) 'fixture column Kolichestvo is gone'
    $end = $obj.IndexOf('</Attribute>', $start) + '</Attribute>'.Length
    $block = $obj.Substring($start, $end - $start)
    $copy = $block.Replace('000000000002', '000000000099').Replace('<Name>Kolichestvo</Name>', '<Name>Lishnyaya</Name>')
    $obj = $obj.Insert($start, $copy + "`n")
    $ref = '<v8:Type>cfg:CatalogRef.Kontragenty</v8:Type>'
    $composite = "<v8:Type>cfg:DocumentRef.AktA</v8:Type>`n`t`t`t`t`t`t`t<v8:Type>cfg:DocumentRef.AktB</v8:Type>"
    Assert-True $obj.Contains($ref) 'fixture Kontragent type is gone'
    $obj = $obj.Replace($ref, $composite)
    [System.IO.File]::WriteAllText($objPath, ($obj -replace "`n", "`r`n"), (New-Object System.Text.UTF8Encoding($true)))

    $formPath = Join-Path $ws.Base "$FormRel\Ext\Form.xml"
    $form = Read-Text $formPath
    # The fixture path is the Cyrillic word for the object plus .Tovary. Read it from the file.
    $tablePath = [regex]::Match($form, '<DataPath>([^<]*Tovary)</DataPath>').Groups[1].Value
    Assert-True ($tablePath.Length -gt 0) 'fixture table path is gone'
    $named = "`t`t`t<InputField name=`"Kol`" id=`"40`">`n`t`t`t`t<DataPath>$tablePath.Kolichestvo</DataPath>`n`t`t`t</InputField>`n"
    $current = "`t`t`t<InputField name=`"Nom`" id=`"41`">`n`t`t`t`t<DataPath>Items.Tablitsa.CurrentData.Nomenklatura</DataPath>`n`t`t`t</InputField>`n"
    # Table element name in the fixture is Cyrillic; read it.
    $tableName = [regex]::Match($form, '<Table name="([^"]+)"').Groups[1].Value
    $current = $current.Replace('Tablitsa', $tableName)
    $form = $form.Replace("<Table name=`"$tableName`"", $named + $current + "<Table name=`"$tableName`"")
    $saved = '<SavedData>true</SavedData>'
    $columns = @"
$saved
			<Columns>
				<AdditionalColumns table="$tablePath">
					<Column name="Extra" id="42">
						<Title>
							<v8:item>
								<v8:lang>ru</v8:lang>
								<v8:content>Extra</v8:content>
							</v8:item>
						</Title>
						<FunctionalOptions>
							<Item>FunctionalOption.Opt</Item>
						</FunctionalOptions>
					</Column>
				</AdditionalColumns>
			</Columns>
"@.Replace("`r`n", "`n")
    Assert-True $form.Contains($saved) 'fixture main attribute has no SavedData'
    $form = $form.Replace($saved, $columns.TrimEnd())
    $form = $form.Replace('style:FormTextColor', 'style:FieldSelectionBackColor')
    [System.IO.File]::WriteAllText($formPath, ($form -replace "`n", "`r`n"), (New-Object System.Text.UTF8Encoding($true)))

    Invoke-Borrow $ws $FormObject @('-BorrowMainAttribute', 'Form') | Out-Null
    $ext = Get-Xml (Join-Path $ws.Ext 'Documents\Zakaz.xml')
    $cols = @($ext.Doc.SelectNodes('/md:MetaDataObject/md:Document/md:ChildObjects/md:TabularSection/md:ChildObjects/md:Attribute/md:Properties/md:Name', $ext.Ns) | ForEach-Object { $_.InnerText })
    Assert-Equal 'Nomenklatura,Kolichestvo' ($cols -join ',') 'tabular columns named by the form'
    $typeText = Get-AttributeTypeText $ext '/md:MetaDataObject/md:Document/md:ChildObjects/md:Attribute[md:Properties/md:Name="Kontragent"]'
    Assert-True ($typeText -match 'cfg:AnyIBRef') "composite ref type was not collapsed:`n$typeText"
    Assert-True ($typeText -notmatch 'DocumentRef') 'composite ref type kept the member list'
    Assert-True (-not (Test-Path (Join-Path $ws.Ext 'Documents\AktA.xml'))) 'a member of a ref-only composite was borrowed'
    $out = Read-Text (Join-Path $ws.Ext "$FormRel\Ext\Form.xml")
    Assert-Equal 0 ([regex]::Matches($out, '<FunctionalOptions>')).Count 'FunctionalOptions left in AdditionalColumns'
    Assert-True ($out -match 'AdditionalColumns') 'AdditionalColumns were dropped with the options'
    Assert-True ($out.Contains('style:FieldSelectionBackColor')) 'platform FieldSelectionBackColor was stripped'
    $v = Invoke-Validate $ws
    Assert-Equal 0 $v.ExitCode "cfe-validate after the Form-mode borrow:`n$($v.StdOut)"
    Assert-True (-not ($v.StdOut -match 'FieldSelectionBackColor')) "platform style reported:`n$($v.StdOut)"
}

Register-Case 'nested subsystem: borrow chain, shorthand, add-content and rename -Actualize' {
    param($work)
    $ws = New-Workspace $work
    $bom = New-Object System.Text.UTF8Encoding($true)
    $hdr = '<?xml version="1.0" encoding="UTF-8"?>' + "`r`n" +
        '<MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses" xmlns:app="http://v8.1c.ru/8.2/managed-application/core" xmlns:cfg="http://v8.1c.ru/8.1/data/enterprise/current-config" xmlns:cmi="http://v8.1c.ru/8.2/managed-application/cmi" xmlns:ent="http://v8.1c.ru/8.1/data/enterprise" xmlns:lf="http://v8.1c.ru/8.2/managed-application/logform" xmlns:style="http://v8.1c.ru/8.1/data/ui/style" xmlns:sys="http://v8.1c.ru/8.1/data/ui/fonts/system" xmlns:v8="http://v8.1c.ru/8.1/data/core" xmlns:v8ui="http://v8.1c.ru/8.1/data/ui" xmlns:web="http://v8.1c.ru/8.1/data/ui/colors/web" xmlns:win="http://v8.1c.ru/8.1/data/ui/colors/windows" xmlns:xen="http://v8.1c.ru/8.3/xcf/enums" xmlns:xpr="http://v8.1c.ru/8.3/xcf/predef" xmlns:xr="http://v8.1c.ru/8.3/xcf/readable" xmlns:xs="http://www.w3.org/2001/XMLSchema" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" version="2.20">'

    # Register top-level Subsystem.Razdel -> Subsystem.Podrazdel -> Subsystem.Listok in base config.
    $baseCfgPath = Join-Path $ws.Base 'Configuration.xml'
    $baseCfg = Read-Text $baseCfgPath
    $baseCfg = $baseCfg.Replace('</Language>', "</Language>`n`t`t`t<Subsystem>Razdel</Subsystem>")
    [System.IO.File]::WriteAllText($baseCfgPath, ($baseCfg -replace "`n", "`r`n"), $bom)

    $subRootDir = Join-Path $ws.Base 'Subsystems'
    $subChildDir = Join-Path $subRootDir 'Razdel\Subsystems'
    $subLeafDir = Join-Path $subChildDir 'Podrazdel\Subsystems'
    New-Item -ItemType Directory -Path $subLeafDir -Force | Out-Null

    $makeSub = {
        param([string]$uuid, [string]$name, [string]$childXml)
        return $hdr + "`r`n" +
            "`t<Subsystem uuid=`"$uuid`">`r`n" +
            "`t`t<Properties>`r`n" +
            "`t`t`t<Name>$name</Name>`r`n" +
            "`t`t`t<Synonym/>`r`n" +
            "`t`t`t<Comment/>`r`n" +
            "`t`t`t<IncludeHelpInContents>true</IncludeHelpInContents>`r`n" +
            "`t`t`t<IncludeInCommandInterface>true</IncludeInCommandInterface>`r`n" +
            "`t`t`t<UseOneCommand>false</UseOneCommand>`r`n" +
            "`t`t`t<Explanation/>`r`n" +
            "`t`t`t<Picture/>`r`n" +
            "`t`t`t<Content/>`r`n" +
            "`t`t</Properties>`r`n" +
            $childXml + "`r`n" +
            "`t</Subsystem>`r`n" +
            "</MetaDataObject>`r`n"
    }

    [System.IO.File]::WriteAllText((Join-Path $subRootDir 'Razdel.xml'), (& $makeSub '55110000-0000-4000-8000-000000000001' 'Razdel' "`t`t<ChildObjects>`r`n`t`t`t<Subsystem>Podrazdel</Subsystem>`r`n`t`t</ChildObjects>"), $bom)
    [System.IO.File]::WriteAllText((Join-Path $subChildDir 'Podrazdel.xml'), (& $makeSub '55110000-0000-4000-8000-000000000002' 'Podrazdel' "`t`t<ChildObjects>`r`n`t`t`t<Subsystem>Listok</Subsystem>`r`n`t`t</ChildObjects>"), $bom)
    [System.IO.File]::WriteAllText((Join-Path $subLeafDir 'Listok.xml'), (& $makeSub '55110000-0000-4000-8000-000000000003' 'Listok' "`t`t<ChildObjects/>"), $bom)

    # Borrow 3-level nested subsystem chain.
    Invoke-Borrow $ws 'Subsystem.Razdel.Subsystem.Podrazdel.Subsystem.Listok' | Out-Null
    $extTop = Join-Path $ws.Ext 'Subsystems\Razdel.xml'
    $extMid = Join-Path $ws.Ext 'Subsystems\Razdel\Subsystems\Podrazdel.xml'
    $extLeaf = Join-Path $ws.Ext 'Subsystems\Razdel\Subsystems\Podrazdel\Subsystems\Listok.xml'
    foreach ($p in @($extTop, $extMid, $extLeaf)) {
        Assert-True (Test-Path -LiteralPath $p) "borrowed nested subsystem missing: $p"
        $txt = Read-Text $p
        Assert-True ($txt -match '<ObjectBelonging>Adopted</ObjectBelonging>') "not Adopted: $p"
        Assert-True ($txt -match '<xr:Property>CommandInterface</xr:Property>') "missing CommandInterface PropertyState: $p"
        Assert-True ($txt -match '<Content/>') "missing empty Content: $p"
    }
    $midUuidBefore = [regex]::Match((Read-Text $extMid), '<Subsystem uuid="([^"]+)"').Groups[1].Value
    Assert-True ((Read-Text $extTop) -match '<Subsystem>Podrazdel</Subsystem>') 'top subsystem missing child registration'
    Assert-True ((Read-Text $extMid) -match '<Subsystem>Listok</Subsystem>') 'mid subsystem missing leaf registration'

    # Re-borrow via one-level shorthand must be idempotent and keep the UUID.
    Invoke-Borrow $ws 'Subsystem.Razdel.Podrazdel' | Out-Null
    $midUuidAfter = [regex]::Match((Read-Text $extMid), '<Subsystem uuid="([^"]+)"').Groups[1].Value
    Assert-Equal $midUuidBefore $midUuidAfter 'shorthand re-borrow changed subsystem UUID'

    # Add an extension object into the borrowed nested subsystem content via subsystem-edit.
    # Adopted subsystem shells omit native-only properties checked by subsystem-validate; cfe-validate checks the extension below.
    $se = Invoke-Tool $SubsystemEdit @('-SubsystemPath', $extLeaf, '-Operation', 'add-content', '-Value', 'Catalog.Zeta', '-NoValidate') $ws.Work
    Assert-Equal 0 $se.ExitCode "subsystem-edit add-content failed:`n$($se.StdOut)`n$($se.StdErr)"
    Assert-True ((Read-Text $extLeaf) -match 'Catalog\.Zeta') 'subsystem-edit did not add Catalog.Zeta to nested subsystem'

    $v = Invoke-Validate $ws
    Assert-Equal 0 $v.ExitCode "cfe-validate after nested subsystem borrow:`n$($v.StdOut)"

    # Provide matching base/Catalogs/Zeta.xml so batch -Check / -Actualize has a complete base for pre-existing extension Zeta.
    $zetaBase = (Read-Text (Join-Path $ws.Base 'Catalogs\Alpha.xml')).Replace(
        'ca0a0a0a-0000-4000-8000-00000000000a', 'ca0d0d0d-0000-4000-8000-00000000000d'
    ).Replace('<Name>Alpha</Name>', '<Name>Zeta</Name>')
    [System.IO.File]::WriteAllText((Join-Path $ws.Base 'Catalogs\Zeta.xml'), ($zetaBase -replace "`n", "`r`n"), $bom)

    # Rename middle subsystem in base config, then run -Check (for the renamed target) and batch -Actualize.
    $baseTopTxt = (Read-Text (Join-Path $subRootDir 'Razdel.xml')).Replace('<Subsystem>Podrazdel</Subsystem>', '<Subsystem>PodrazdelNov</Subsystem>')
    [System.IO.File]::WriteAllText((Join-Path $subRootDir 'Razdel.xml'), ($baseTopTxt -replace "`n", "`r`n"), $bom)
    $baseMidTxt = (Read-Text (Join-Path $subChildDir 'Podrazdel.xml')).Replace('<Name>Podrazdel</Name>', '<Name>PodrazdelNov</Name>')
    [System.IO.File]::WriteAllText((Join-Path $subChildDir 'PodrazdelNov.xml'), ($baseMidTxt -replace "`n", "`r`n"), $bom)
    Remove-Item -LiteralPath (Join-Path $subChildDir 'Podrazdel.xml') -Force
    Rename-Item -LiteralPath (Join-Path $subChildDir 'Podrazdel') -NewName 'PodrazdelNov'

    $chk = Invoke-Tool $CfeBorrow @('-ExtensionPath', $ws.Ext, '-ConfigPath', $ws.Base, '-Object', 'Subsystem.Razdel.Subsystem.Podrazdel', '-Check') $ws.Work
    Assert-Equal 1 $chk.ExitCode "cfe-borrow -Check should report drift (exit 1) after nested rename:`n$($chk.StdOut)`n$($chk.StdErr)"
    Assert-True ($chk.StdOut -match '\[RENAMED\].*Podrazdel' -and $chk.StdOut -match 'PodrazdelNov') "cfe-borrow -Check did not detect nested rename:`n$($chk.StdOut)"

    $act = Invoke-Tool $CfeBorrow @('-ExtensionPath', $ws.Ext, '-ConfigPath', $ws.Base, '-Actualize') $ws.Work
    Assert-Equal 0 $act.ExitCode "cfe-borrow -Actualize after nested rename:`n$($act.StdOut)`n$($act.StdErr)"
    $extMidNew = Join-Path $ws.Ext 'Subsystems\Razdel\Subsystems\PodrazdelNov.xml'
    $extLeafNew = Join-Path $ws.Ext 'Subsystems\Razdel\Subsystems\PodrazdelNov\Subsystems\Listok.xml'
    Assert-True (Test-Path -LiteralPath $extMidNew) 'renamed middle subsystem XML not moved'
    Assert-True (Test-Path -LiteralPath $extLeafNew) 'leaf subsystem under renamed parent not moved'
    Assert-True (-not (Test-Path -LiteralPath $extMid)) 'old middle subsystem XML remained'
    Assert-True ((Read-Text $extTop) -match '<Subsystem>PodrazdelNov</Subsystem>') 'parent registration not updated'
    $chkAfter = Invoke-Tool $CfeBorrow @('-ExtensionPath', $ws.Ext, '-ConfigPath', $ws.Base, '-Check') $ws.Work
    Assert-Equal 0 $chkAfter.ExitCode "cfe-borrow -Check after -Actualize should be clean (exit 0):`n$($chkAfter.StdOut)`n$($chkAfter.StdErr)"
    $v2 = Invoke-Validate $ws
    Assert-Equal 0 $v2.ExitCode "cfe-validate after nested subsystem -Actualize:`n$($v2.StdOut)"
}

Register-Case 'borrowed predefined: inherited code props, meta-edit add-predefined and cfe-validate check 21' {
    param($work)
    $ws = New-Workspace $work
    $bom = New-Object System.Text.UTF8Encoding($true)

    # Declare full code properties in base Catalog.Alpha and ChartOfCharacteristicTypes.VidySvoystv.
    $alphaPath = Join-Path $ws.Base 'Catalogs\Alpha.xml'
    $alphaTxt = (Read-Text $alphaPath).Replace(
        "<CodeLength>9</CodeLength>",
        "<CodeLength>9</CodeLength>`n`t`t`t<CodeType>String</CodeType>`n`t`t`t<CodeAllowedLength>Variable</CodeAllowedLength>"
    )
    [System.IO.File]::WriteAllText($alphaPath, ($alphaTxt -replace "`n", "`r`n"), $bom)

    $cctPath = Join-Path $ws.Base 'ChartsOfCharacteristicTypes\VidySvoystv.xml'
    $cctTxt = (Read-Text $cctPath).Replace(
        "<CodeLength>9</CodeLength>",
        "<CodeLength>9</CodeLength>`n`t`t`t<CodeAllowedLength>Variable</CodeAllowedLength>"
    )
    [System.IO.File]::WriteAllText($cctPath, ($cctTxt -replace "`n", "`r`n"), $bom)

    # Borrow both objects and verify inherited code properties.
    Invoke-Borrow $ws 'Catalog.Alpha ;; ChartOfCharacteristicTypes.VidySvoystv' | Out-Null
    $extAlpha = Join-Path $ws.Ext 'Catalogs\Alpha.xml'
    $extCct = Join-Path $ws.Ext 'ChartsOfCharacteristicTypes\VidySvoystv.xml'
    $extAlphaTxt = Read-Text $extAlpha
    $extCctTxt = Read-Text $extCct
    foreach ($tag in @('<CodeLength>9</CodeLength>', '<CodeType>String</CodeType>', '<CodeAllowedLength>Variable</CodeAllowedLength>')) {
        Assert-True ($extAlphaTxt.Contains($tag)) "borrowed Catalog.Alpha missing $tag"
    }
    foreach ($tag in @('<CodeLength>9</CodeLength>', '<CodeAllowedLength>Variable</CodeAllowedLength>')) {
        Assert-True ($extCctTxt.Contains($tag)) "borrowed ChartOfCharacteristicTypes missing $tag"
    }
    Assert-True (-not $extCctTxt.Contains('<CodeType>')) 'borrowed ChartOfCharacteristicTypes must not declare CodeType'

    # Add own predefined items to both adopted objects via meta-edit add-predefined.
    $me1 = Invoke-Tool $MetaEdit @('-ObjectPath', $extAlpha, '-Operation', 'add-predefined', '-Value', '(001) ExtItemOne [Ext Item One]') $ws.Work
    Assert-Equal 0 $me1.ExitCode "meta-edit add-predefined on borrowed Catalog failed:`n$($me1.StdOut)`n$($me1.StdErr)"
    $me2 = Invoke-Tool $MetaEdit @('-ObjectPath', $extCct, '-Operation', 'add-predefined', '-Value', '(001) ExtCharOne [Ext Char One]') $ws.Work
    Assert-Equal 0 $me2.ExitCode "meta-edit add-predefined on borrowed CCT failed:`n$($me2.StdOut)`n$($me2.StdErr)"

    foreach ($pair in @(
        @($extAlpha, (Join-Path $ws.Ext 'Catalogs\Alpha\Ext\Predefined.xml')),
        @($extCct, (Join-Path $ws.Ext 'ChartsOfCharacteristicTypes\VidySvoystv\Ext\Predefined.xml'))
    )) {
        $objXml = Read-Text $pair[0]
        Assert-True ($objXml -match '<xr:Property>Predefined</xr:Property>\s*<xr:State>Extended</xr:State>') "missing Predefined=Extended in $($pair[0])"
        Assert-True (Test-Path -LiteralPath $pair[1]) "missing Predefined.xml: $($pair[1])"
        $pdXml = Read-Text $pair[1]
        Assert-True ($pdXml -match '<ExtensionState>Native</ExtensionState>') "missing ExtensionState=Native in $($pair[1])"
    }

    # cfe-validate Check 21 must pass cleanly on both borrowed objects.
    $v = Invoke-Validate $ws
    Assert-Equal 0 $v.ExitCode "cfe-validate Check 21 should pass:`n$($v.StdOut)"
    Assert-True ($v.StdOut -match '21\. Borrowed predefined:.*2 checked') "expected Check 21 OK for 2 objects:`n$($v.StdOut)"

    # Negative check: removing CodeLength must trigger Check 21 error pointing to modify-property.
    $broken = (Read-Text $extAlpha).Replace("`t`t`t<CodeLength>9</CodeLength>`n", '')
    [System.IO.File]::WriteAllText($extAlpha, ($broken -replace "`n", "`r`n"), $bom)
    $vBad = Invoke-Validate $ws
    Assert-Equal 1 $vBad.ExitCode "cfe-validate Check 21 must fail when CodeLength is missing:`n$($vBad.StdOut)"
    Assert-True ($vBad.StdOut -match '21\. Catalog\.Alpha:.*CodeLength.*modify-property') "unexpected Check 21 diagnostic:`n$($vBad.StdOut)"
}

# Check 18 needs the two source descriptors omitted by the borrowing fixtures.
function New-ValidationWorkspace([string]$Work) {
    $ws = New-Workspace $Work
    foreach ($dir in 'Languages', 'Catalogs') {
        $dest = Join-Path $ws.Base $dir
        [void][IO.Directory]::CreateDirectory($dest)
        foreach ($file in Get-ChildItem -LiteralPath (Join-Path $ws.Ext $dir) -Filter '*.xml' -File) {
            $xml = Get-Xml $file.FullName
            $obj = $xml.Doc.SelectSingleNode('/*/*')
            $props = $obj.Properties
            $obj.SetAttribute('uuid', $props.ExtendedConfigurationObject)
            foreach ($name in 'ObjectBelonging', 'ExtendedConfigurationObject') {
                [void]$props.RemoveChild($props.SelectSingleNode("md:$name", $xml.Ns))
            }
            $xml.Doc.Save((Join-Path $dest $file.Name))
        }
    }
    return $ws
}

Register-Case 'cfe-validate -ConfigPath: compare explicit compatibility modes numerically' {
    param($work)
    $ws = New-ValidationWorkspace $work
    $baseFile = Join-Path $ws.Base 'Configuration.xml'
    $baseText = Read-Text $baseFile
    $extFile = Join-Path $ws.Ext 'Configuration.xml'
    $extText = Read-Text $extFile
    foreach ($pair in @(
        @('Version8_3_10', 'Version8_3_9', 1),
        @('Version8_3_9', 'Version8_3_10', 0),
        @('Version8_3_24', 'Version8_3_24', 0),
        @('Version8_3_24', 'DontUse', 0)
    )) {
        $extMode, $baseMode, $exitCode = $pair
        [IO.File]::WriteAllText($extFile, $extText.Replace('Version8_3_24', $extMode), [Text.Encoding]::UTF8)
        $mode = "<CompatibilityMode>$baseMode</CompatibilityMode>"
        [IO.File]::WriteAllText($baseFile, $baseText.Replace('<NamePrefix/>', "<NamePrefix/>$mode"), [Text.Encoding]::UTF8)
        $v = Invoke-Validate $ws @('-ConfigPath', $baseFile)
        Assert-Equal $exitCode $v.ExitCode "extension $extMode vs base ${baseMode}: $($v.StdOut)"
        if ($exitCode) {
            Assert-True ($v.StdOut -match "\[ERROR\] 18\. .*ConfigurationExtensionCompatibilityMode.*$extMode.*CompatibilityMode.*$baseMode") $v.StdOut
        }
    }
}

Register-Case 'cfe-validate -ConfigPath: foreign UUID is an error with ID mapping and a warning without it' {
    param($work)
    $ws = New-ValidationWorkspace $work
    $file = Join-Path $ws.Base 'Catalogs\Zeta.xml'
    $xml = Get-Xml $file
    $foreign = '99999999-0000-4000-8000-000000000001'
    $xml.Doc.DocumentElement.Catalog.SetAttribute('uuid', $foreign)
    $xml.Doc.Save($file)
    $v = Invoke-Validate $ws @('-ConfigPath', $ws.Base)
    Assert-Equal 1 $v.ExitCode $v.StdOut
    Assert-True ($v.StdOut -match "\[ERROR\] 18\. Catalog\.Zeta: .*$foreign") $v.StdOut

    $file = Join-Path $ws.Ext 'Configuration.xml'
    $xml = Get-Xml $file
    $xml.Doc.SelectSingleNode('//md:KeepMappingToExtendedConfigurationObjectsByIDs', $xml.Ns).InnerText = 'false'
    $xml.Doc.Save($file)
    $v = Invoke-Validate $ws @('-ConfigPath', $ws.Base)
    Assert-Equal 0 $v.ExitCode $v.StdOut
    Assert-True ($v.StdOut -match "\[WARN\]\s+18\. Catalog\.Zeta: .*$foreign") $v.StdOut
    Assert-True ($v.StdOut -notmatch '\[OK\]\s+18\.') $v.StdOut

    # A different UUID must not hide missing objects or silence a nested mismatch.
    Invoke-Borrow $ws 'Document.Zakaz.Attribute.Kontragent' | Out-Null
    $file = Join-Path $ws.Base 'Documents\Zakaz.xml'
    $xml = Get-Xml $file
    $attr = $xml.Doc.SelectSingleNode('//md:Attribute[md:Properties/md:Name="Kontragent"]', $xml.Ns)
    $attr.SetAttribute('uuid', '99999999-0000-4000-8000-000000000002')
    $xml.Doc.Save($file)
    Remove-Item -LiteralPath (Join-Path $ws.Base 'Catalogs\Zeta.xml')
    $v = Invoke-Validate $ws @('-ConfigPath', $ws.Base)
    Assert-Equal 1 $v.ExitCode $v.StdOut
    Assert-True ($v.StdOut -match '\[ERROR\] 18\. Catalog\.Zeta: .*missing') $v.StdOut
    Assert-True ($v.StdOut -match '\[WARN\]\s+18\. Document\.Zakaz\.Attribute\.Kontragent: .*UUID') $v.StdOut
}

# ---------------------------------------------------------------- run

$root = Join-Path ([System.IO.Path]::GetTempPath()) ("1c-rules-cfe-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $root -Force | Out-Null
Write-Host "Work dir: $root" -ForegroundColor DarkGray
Write-Host ''

$index = 0
foreach ($case in $script:Cases) {
    if ($case.Name -notlike $Filter) { continue }
    $index++
    $work = Join-Path $root ("case{0:d2}" -f $index)
    New-Item -ItemType Directory -Path $work -Force | Out-Null
    try {
        & $case.Body $work
        Write-Host "[PASS] $($case.Name)" -ForegroundColor Green
    } catch {
        $script:Failures += "$($case.Name): $($_.Exception.Message)"
        Write-Host "[FAIL] $($case.Name)" -ForegroundColor Red
        Write-Host "       $($_.Exception.Message)" -ForegroundColor Red
    }
}

Write-Host ''
if ($index -eq 0) {
    Write-Host "No case matched filter '$Filter'." -ForegroundColor Yellow
    exit 1
}
if ($script:Failures.Count -eq 0) {
    Write-Host "$index/$index passed." -ForegroundColor Green
    if (-not $KeepWorkDir) { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue }
    exit 0
}
Write-Host "$($index - $script:Failures.Count)/$index passed, $($script:Failures.Count) failed." -ForegroundColor Red
Write-Host "Work dir kept for inspection: $root" -ForegroundColor Yellow
exit 1
