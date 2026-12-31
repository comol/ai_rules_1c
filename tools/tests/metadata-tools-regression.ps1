#Requires -Version 5.1
<#
.SYNOPSIS
    Focused regression tests for the meta-edit / meta-compile tools of the
    1c-metadata-manage skill.

.DESCRIPTION
    Two defects are pinned here, both reported against rules_version 81cc1d5:

      A. meta-edit re-serialized the whole document through System.Xml.XmlWriter
         and wrote it back unconditionally. On a UTF-8 BOM + LF Configurator dump
         a one-attribute edit therefore produced unrelated formatting churn:
         `<Tag />` instead of Configurator's `<Tag/>`, CRLF mixed into an LF file
         (the script inserts "`r`n" whitespace nodes), and - on the rename /
         retype / synonym paths - two logically separate child elements glued
         onto one line, because InsertAfter + Remove-NodeWithWhitespace drops the
         *leading* whitespace of the replaced position.

      B. meta-compile always appended a newly registered object after the last
         element of its own type in Configuration.xml, and saved the file through
         the DOM - rewriting declaration case, self-closing form and EOL of a
         file it was only supposed to add one line to. There was no way to ask
         for the by-name order the platform standard (APK:1108) expects.

    Every case materializes a fixture into a temp directory with exact bytes
    (BOM + chosen EOL), runs the real tool script, and asserts on the raw bytes
    of the result. The fixtures under fixtures/ are stored LF-only; the runner
    applies the target EOL itself, so the tests are immune to the checkout EOL
    policy (core.autocrlf) of the machine they run on.

    NOTE: this file is deliberately pure ASCII, like tools/validate-rules.ps1 -
    Windows PowerShell 5.1 reads a BOM-less .ps1 as ANSI, which would mangle
    non-ASCII source characters. Every Cyrillic identifier the tests need is read
    from a fixture file instead of being written here.

.PARAMETER Filter
    Run only cases whose name matches this wildcard pattern.

.PARAMETER KeepWorkDir
    Do not delete the temp working directory - useful when a case fails.

.EXAMPLE
    powershell -NoProfile -File tools\tests\metadata-tools-regression.ps1
    powershell -NoProfile -File tools\tests\metadata-tools-regression.ps1 -Filter 'meta-edit*'
#>
[CmdletBinding()]
param(
    [string]$Filter = '*',
    [switch]$KeepWorkDir
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$RepoRoot    = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$FixturesDir = Join-Path $PSScriptRoot 'fixtures'
$ToolsDir    = Join-Path $RepoRoot 'content\skills\1c-metadata-manage\tools'
$MetaEdit    = Join-Path $ToolsDir '1c-meta-edit\scripts\meta-edit.ps1'
$MetaCompile = Join-Path $ToolsDir '1c-meta-compile\scripts\meta-compile.ps1'
$MetaValidate = Join-Path $ToolsDir '1c-meta-validate\scripts\meta-validate.ps1'
$MetaRemove   = Join-Path $ToolsDir '1c-meta-remove\scripts\meta-remove.ps1'
$MetaCopy     = Join-Path $ToolsDir '1c-meta-copy\scripts\meta-copy.ps1'
$MetaRename   = Join-Path $ToolsDir '1c-meta-rename\scripts\meta-rename.ps1'
$UuidCheck    = Join-Path $ToolsDir '1c-uuid-check\scripts\uuid-check.ps1'
$FormAdd      = Join-Path $ToolsDir '1c-form-scaffold\scripts\form-add.ps1'
$RemoveForm   = Join-Path $ToolsDir '1c-form-scaffold\scripts\remove-form.ps1'
$FormCompile  = Join-Path $ToolsDir '1c-form-compile\scripts\form-compile.ps1'

foreach ($required in @($MetaEdit, $MetaCompile, $MetaRemove, $MetaCopy, $MetaRename, $UuidCheck, $RemoveForm,
        (Join-Path $FixturesDir 'config-dump'), (Join-Path $FixturesDir 'epf-with-form'))) {
    if (-not (Test-Path -LiteralPath $required)) { throw "Missing prerequisite: $required" }
}

# ---------------------------------------------------------------- infrastructure

$script:Cases    = @()
$script:Failures = @()
$script:Skipped  = @()
$WindowsHost = $env:OS -eq 'Windows_NT'
$WindowsOnlyReason = if (-not $WindowsHost) { 'Requires Windows native sharing violations or cmd.exe junctions.' } else { '' }
$UnixOnlyReason = if ($WindowsHost) { 'Unix symlink case; Windows containment is covered by the native junction case.' } else { '' }

function Register-Case([string]$Name, [scriptblock]$Body, [string]$SkipReason = '') {
    $script:Cases += [pscustomobject]@{ Name = $Name; Body = $Body; SkipReason = $SkipReason }
}

function Fail([string]$Message) { throw [System.Exception]::new($Message) }

function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { Fail $Message }
}

function Assert-Equal($Expected, $Actual, [string]$What) {
    if ("$Expected" -ne "$Actual") { Fail "$What : expected [$Expected], got [$Actual]" }
}

# Reads a file as raw bytes and reports the byte-level properties the two defects
# are about. Deliberately byte-based: a String round-trip would hide BOM and EOL.
function Get-FileFacts([string]$Path) {
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    $offset = if ($hasBom) { 3 } else { 0 }
    $text   = [System.Text.Encoding]::UTF8.GetString($bytes, $offset, $bytes.Length - $offset)
    $crlf   = ([regex]::Matches($text, "`r`n")).Count
    $allLf  = ([regex]::Matches($text, "`n")).Count
    return [pscustomobject]@{
        Path       = $Path
        Bom        = $hasBom
        Text       = $text
        Crlf       = $crlf
        Lf         = $allLf
        LoneLf     = $allLf - $crlf
        LooseClose = ([regex]::Matches($text, ' />')).Count
        Lines      = $text -split "`r`n|`n"
    }
}

# Materializes a fixture tree into $Dest with the requested EOL. Fixture sources are
# stored LF-only with a UTF-8 BOM; text files are rewritten here so the test controls
# the exact bytes the tool sees regardless of how git checked the fixture out.
function Copy-Fixture([string]$Name, [string]$Dest, [string]$Eol = "`n") {
    $src = Join-Path $FixturesDir $Name
    if (-not (Test-Path -LiteralPath $src)) { throw "Fixture not found: $src" }
    New-Item -ItemType Directory -Path $Dest -Force | Out-Null
    $bom = New-Object System.Text.UTF8Encoding($true)
    foreach ($file in (Get-ChildItem -LiteralPath $src -Recurse -File)) {
        $rel = $file.FullName.Substring($src.Length).TrimStart('\', '/')
        $out = Join-Path $Dest $rel
        New-Item -ItemType Directory -Path (Split-Path $out -Parent) -Force | Out-Null
        if ($file.Extension -eq '.bin') {
            # Support-state blob: copy byte-for-byte, it is not ours to restyle.
            Copy-Item -LiteralPath $file.FullName -Destination $out -Force
            continue
        }
        $facts = Get-FileFacts $file.FullName
        $text  = ($facts.Text -replace "`r`n", "`n")
        if ($Eol -ne "`n") { $text = $text -replace "`n", $Eol }
        [System.IO.File]::WriteAllText($out, $text, $bom)
    }
}

function Invoke-Tool([string]$Script, [string[]]$ToolArgs, [string]$WorkDir) {
    $stdout = [System.IO.Path]::GetTempFileName()
    $stderr = [System.IO.Path]::GetTempFileName()
    try {
        # Start-Process joins -ArgumentList with plain spaces, so quote here: an unquoted
        # `-Value "Baza: synonym=X"` would reach the script as two tokens and the second
        # one would bind positionally to -DefinitionFile.
        $psArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$Script`"")
        foreach ($a in $ToolArgs) {
            if ($a -match '\s') { $psArgs += "`"$a`"" } else { $psArgs += $a }
        }
        $psExe = if ($PSVersionTable.PSEdition -eq 'Core' -and -not $IsWindows) { Join-Path $PSHOME 'pwsh' } else { 'powershell.exe' }
        $proc = Start-Process -FilePath $psExe -ArgumentList $psArgs `
            -WorkingDirectory $WorkDir -NoNewWindow -Wait -PassThru `
            -RedirectStandardOutput $stdout -RedirectStandardError $stderr
        if ($KeepWorkDir) {
            # Outside fixture trees: evidence must not contaminate byte snapshots.
            $script:ToolRunIndex++
            $prefix = Join-Path $script:ToolEvidenceDir ('{0:d3}' -f $script:ToolRunIndex)
            Copy-Item -LiteralPath $stdout -Destination "$prefix.stdout.log"
            Copy-Item -LiteralPath $stderr -Destination "$prefix.stderr.log"
            [pscustomobject]@{ Script=$Script; Arguments=$ToolArgs; Cwd=$WorkDir; ExitCode=$proc.ExitCode } |
                ConvertTo-Json -Depth 3 | Set-Content -LiteralPath "$prefix.json" -Encoding UTF8
        }
        return [pscustomobject]@{
            ExitCode = $proc.ExitCode
            StdOut   = (Get-Content -LiteralPath $stdout -Raw -Encoding UTF8)
            StdErr   = (Get-Content -LiteralPath $stderr -Raw -Encoding UTF8)
        }
    } finally {
        Remove-Item -LiteralPath $stdout, $stderr -Force -ErrorAction SilentlyContinue
    }
}

# A Configurator-written line carries exactly one tag construct: an open tag, a close
# tag, an empty element, or an open/text/close triple. Anything else means two
# logically separate elements ended up glued onto one line - defect A's third symptom.
$script:WellFormedLine = [regex]'^[ \t]*(<\?[^<>]*\?>|<[^<>]+>[^<>]*</[^<>]+>|<[^<>]+/>|<[^<>]+>|</[^<>]+>)[ \t]*$'

function Assert-NoGluedTags($Facts, [string]$What) {
    $bad = @()
    for ($i = 0; $i -lt $Facts.Lines.Count; $i++) {
        $line = $Facts.Lines[$i]
        if ($line -eq '') { continue }
        if (-not $script:WellFormedLine.IsMatch($line)) { $bad += "line $($i + 1): $line" }
    }
    if ($bad.Count -gt 0) {
        Fail "$What : $($bad.Count) glued / malformed line(s):`n  " + ($bad -join "`n  ")
    }
}

function Assert-StyleKept($Before, $After, [string]$What, [string]$Eol = "`n") {
    Assert-True $After.Bom "$What : BOM lost"
    if ($Eol -eq "`n") {
        Assert-Equal 0 $After.Crlf "$What : CRLF introduced into an LF file"
    } else {
        Assert-Equal 0 $After.LoneLf "$What : lone LF introduced into a CRLF file"
        Assert-True ($After.Crlf -gt 0) "$What : CRLF file lost its CRLF"
    }
    Assert-Equal 0 $After.LooseClose "$What : Configurator writes <Tag/>, found <Tag />"
    Assert-NoGluedTags $After $What
}

# Line-level delta between two states of the same file. Returns added / removed line
# lists, so a case can assert "the diff is exactly the semantic change and nothing else".
function Get-LineDelta($Before, $After) {
    $beforeLines = @($Before.Lines)
    $afterLines  = @($After.Lines)
    $bag = @{}
    foreach ($l in $beforeLines) { if ($bag.ContainsKey($l)) { $bag[$l]++ } else { $bag[$l] = 1 } }
    $added = New-Object System.Collections.ArrayList
    foreach ($l in $afterLines) {
        if ($bag.ContainsKey($l) -and $bag[$l] -gt 0) { $bag[$l]-- } else { [void]$added.Add($l) }
    }
    $removed = New-Object System.Collections.ArrayList
    foreach ($key in $bag.Keys) { for ($i = 0; $i -lt $bag[$key]; $i++) { [void]$removed.Add($key) } }
    return [pscustomobject]@{ Added = $added.ToArray(); Removed = $removed.ToArray() }
}

# <ChildObjects> entries of a Configuration.xml in document order.
function Get-ChildObjectEntries([string]$Path) {
    $facts = Get-FileFacts $Path
    $block = [regex]::Match($facts.Text, '(?s)<ChildObjects\s*>(.*?)</ChildObjects>')
    if (-not $block.Success) { return @() }
    $entries = New-Object System.Collections.ArrayList
    foreach ($m in [regex]::Matches($block.Groups[1].Value, '<(\w+)>([^<]*)</\1>')) {
        [void]$entries.Add([pscustomobject]@{ Tag = $m.Groups[1].Value; Name = $m.Groups[2].Value })
    }
    return $entries.ToArray()
}

function Read-JsonFixture([string]$RelPath) {
    $path = Join-Path $FixturesDir $RelPath
    $bytes = [System.IO.File]::ReadAllBytes($path)
    $offset = if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { 3 } else { 0 }
    return ([System.Text.Encoding]::UTF8.GetString($bytes, $offset, $bytes.Length - $offset) | ConvertFrom-Json)
}

# --- helpers for the add-form / validator / event cases -------------------------

function Get-TreeSnapshot([string]$Root) {
    # Relative path -> content hash for every file under $Root. Used to assert
    # that a refusal really happened before any mutation.
    $map = @{}
    foreach ($file in (Get-ChildItem -LiteralPath $Root -Recurse -File -Force)) {
        $rel = $file.FullName.Substring($Root.Length).TrimStart('')
        $map[$rel] = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
    }
    return $map
}

function Assert-TreeIdentical($Before, $After, [string]$What) {
    $beforeKeys = @($Before.Keys | Sort-Object)
    $afterKeys  = @($After.Keys | Sort-Object)
    Assert-Equal ($beforeKeys -join '|') ($afterKeys -join '|') "$What : the file list changed"
    foreach ($key in $beforeKeys) {
        Assert-Equal $Before[$key] $After[$key] "$What : $key changed"
    }
}

function New-BrokenToolTree([string]$Work, [string]$Name, [scriptblock]$Mutate) {
    # A private copy of the tool tree, damaged by $Mutate, so a case can run the
    # real entry point with a missing or failing validator next to it.
    $root = Join-Path $Work $Name
    Copy-Item -LiteralPath $ToolsDir -Destination $root -Recurse -Force
    & $Mutate $root
    return $root
}

function Add-ChildObjectsEntry([string]$Path, [string[]]$Lines) {
    # Append raw ChildObjects entries, byte-preserving: the shapes under test are
    # exactly the ones a generic child builder emits.
    $bytes  = [System.IO.File]::ReadAllBytes($Path)
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    $offset = if ($hasBom) { 3 } else { 0 }
    $text   = [System.Text.Encoding]::UTF8.GetString($bytes, $offset, $bytes.Length - $offset)
    $eol    = if ($text -match "`r`n") { "`r`n" } else { "`n" }
    $block  = ($Lines -join $eol) + $eol
    $index  = $text.IndexOf('</ChildObjects>')
    if ($index -lt 0) { Fail "no </ChildObjects> in $Path" }
    $text = $text.Substring(0, $index) + $block + "`t`t" + $text.Substring($index)
    $encoding = New-Object System.Text.UTF8Encoding($hasBom)
    [System.IO.File]::WriteAllText($Path, $text, $encoding)
}

function Invoke-FormCompileCase([string]$Work, [string]$Tag, [string]$ElementKeysJson) {
    # Compile a one-table form whose single element carries $ElementKeysJson, then
    # read back the emitted Table/Events/Event pairs semantically - a substring
    # match would pass on a handler that landed on the wrong element.
    $dir = Join-Path $Work "fc-$Tag"
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $source = Join-Path $dir 'input.json'
    $out    = Join-Path $dir 'Form.xml'
    # Substring, not Trim: TrimEnd('}') would also eat the closing brace of a
    # nested object such as "handlers":{...}.
    $raw    = $ElementKeysJson.Trim()
    $keys   = $raw.Substring(1, $raw.Length - 2)
    $json   = '{"title":"Test","elements":[{"table":"T","columns":[],' + $keys + '}],"attributes":[],"commands":[]}'
    [System.IO.File]::WriteAllText($source, $json, (New-Object System.Text.UTF8Encoding($false)))
    $run = Invoke-Tool $FormCompile @('-JsonPath', $source, '-OutputPath', $out) $dir
    $events = @()
    if (Test-Path -LiteralPath $out) {
        $xml = New-Object System.Xml.XmlDocument
        $xml.Load($out)
        foreach ($node in $xml.SelectNodes("//*[local-name()='Table']/*[local-name()='Events']/*[local-name()='Event']")) {
            $events += [pscustomobject]@{ Name = $node.GetAttribute('name'); Handler = $node.InnerText.Trim() }
        }
    }
    return [pscustomobject]@{ Run = $run; OutPath = $out; Events = @($events) }
}

function Write-DevEnv([string]$Dir, [string]$Body) {
    [System.IO.File]::WriteAllText((Join-Path $Dir '.dev.env'), $Body, (New-Object System.Text.UTF8Encoding($false)))
}

# ---------------------------------------------------------------- A. meta-edit

Register-Case 'meta-edit: add-attribute keeps BOM, LF and tight self-closing tags' {
    param($Work)
    Copy-Fixture 'config-dump' $Work "`n"
    $target = Join-Path $Work 'Catalogs\TestCatalog.xml'
    $before = Get-FileFacts $target

    $run = Invoke-Tool $MetaEdit @('-ObjectPath', $target, '-Operation', 'add-attribute', '-Value', 'RegrFlag: Boolean', '-NoValidate') $Work
    Assert-Equal 0 $run.ExitCode "meta-edit exit code (stderr: $($run.StdErr))"

    $after = Get-FileFacts $target
    Assert-StyleKept $before $after 'add-attribute'

    $delta = Get-LineDelta $before $after
    Assert-Equal 0 $delta.Removed.Count "add-attribute removed lines: $($delta.Removed -join ' | ')"
    Assert-True (($delta.Added | Where-Object { $_ -match '<Name>RegrFlag</Name>' }).Count -eq 1) 'added block does not carry the new attribute name'
    Assert-True (($delta.Added | Where-Object { $_ -notmatch '^\s*$' }).Count -eq $delta.Added.Count) 'blank lines added'
}

Register-Case 'tools: every nested powershell / pwsh -File launch passes -ExecutionPolicy' {
    param($Work)
    $bad = @()
    foreach ($f in Get-ChildItem -LiteralPath $ToolsDir -Recurse -Filter '*.ps1') {
        $n = 0
        foreach ($line in [System.IO.File]::ReadAllLines($f.FullName, [System.Text.Encoding]::UTF8)) {
            $n++
            if ($line -match '^\s*#') { continue }
            if ($line -match 'WriteLine|Write-Host' ) { continue }
            if ($line -match '-NoProfile\b.*\s-File\b' -and $line -notmatch '-ExecutionPolicy') { $bad += "$($f.Name):$n" }
        }
    }
    Assert-Equal 0 $bad.Count "nested -File launches without -ExecutionPolicy: $($bad -join ', ')"
}

Register-Case 'meta-edit: add-attribute on a CRLF dump keeps CRLF' {
    param($Work)
    Copy-Fixture 'config-dump' $Work "`r`n"
    $target = Join-Path $Work 'Catalogs\TestCatalog.xml'
    $before = Get-FileFacts $target
    Assert-Equal 0 $before.LoneLf 'fixture was not materialized as CRLF'

    $run = Invoke-Tool $MetaEdit @('-ObjectPath', $target, '-Operation', 'add-attribute', '-Value', 'RegrFlag: Boolean', '-NoValidate') $Work
    Assert-Equal 0 $run.ExitCode "meta-edit exit code (stderr: $($run.StdErr))"

    Assert-StyleKept $before (Get-FileFacts $target) 'add-attribute (CRLF)' "`r`n"
}

Register-Case 'meta-edit: remove-attribute leaves no glued or blank lines' {
    param($Work)
    Copy-Fixture 'config-dump' $Work "`n"
    $target = Join-Path $Work 'Catalogs\TestCatalog.xml'
    $before = Get-FileFacts $target

    $run = Invoke-Tool $MetaEdit @('-ObjectPath', $target, '-Operation', 'remove-attribute', '-Value', 'Baza', '-NoValidate') $Work
    Assert-Equal 0 $run.ExitCode "meta-edit exit code (stderr: $($run.StdErr))"

    $after = Get-FileFacts $target
    Assert-StyleKept $before $after 'remove-attribute'
    $delta = Get-LineDelta $before $after
    # Removing the first of two attributes must not pull its leading whitespace into the
    # sibling: the surviving <Attribute> has to keep starting a line of its own.
    Assert-Equal 0 $delta.Added.Count "remove-attribute added lines: $($delta.Added -join ' | ')"
    Assert-True (($delta.Removed | Where-Object { $_ -match '<Name>Baza</Name>' }).Count -eq 1) 'removed block does not contain the removed attribute'
    Assert-True ($after.Text -match '(?m)^\s*<Attribute uuid="[^"]+">\s*$') 'surviving <Attribute> no longer starts its own line'
    Assert-True ($after.Text -match '<Name>Vtoroy</Name>') 'the sibling attribute was removed too'
}

Register-Case 'meta-edit: modify-attribute synonym does not glue the replaced element' {
    param($Work)
    Copy-Fixture 'config-dump' $Work "`n"
    $target = Join-Path $Work 'Catalogs\TestCatalog.xml'
    $before = Get-FileFacts $target

    $run = Invoke-Tool $MetaEdit @('-ObjectPath', $target, '-Operation', 'modify-attribute', '-Value', 'Baza: synonym=Regr synonym', '-NoValidate') $Work
    Assert-Equal 0 $run.ExitCode "meta-edit exit code (stderr: $($run.StdErr))"

    $after = Get-FileFacts $target
    Assert-StyleKept $before $after 'modify-attribute synonym'
    # The element right before <Synonym> in the fixture is <Name>; gluing showed up as
    # `<Name>Baza</Name><Synonym>` on one line and one fewer line in the file.
    Assert-Equal $before.Lines.Count $after.Lines.Count 'synonym replacement changed the line count'
    Assert-True ($after.Text -match '(?m)^\s*<Synonym>\s*$') '<Synonym> no longer starts its own line'
}

Register-Case 'meta-edit: modify-attribute type does not glue the replaced element' {
    param($Work)
    Copy-Fixture 'config-dump' $Work "`n"
    $target = Join-Path $Work 'Catalogs\TestCatalog.xml'
    $before = Get-FileFacts $target

    $run = Invoke-Tool $MetaEdit @('-ObjectPath', $target, '-Operation', 'modify-attribute', '-Value', 'Baza: type=Boolean', '-NoValidate') $Work
    Assert-Equal 0 $run.ExitCode "meta-edit exit code (stderr: $($run.StdErr))"

    $after = Get-FileFacts $target
    Assert-StyleKept $before $after 'modify-attribute type'
    Assert-True ($after.Text -match '(?m)^\s*<Comment/>\s*$') '<Comment/> no longer stands on its own line'
    Assert-True ($after.Text -match '<v8:Type>xs:boolean</v8:Type>') 'type was not changed'
}

Register-Case 'meta-edit: rename keeps the auto-synonym block on its own lines' {
    param($Work)
    Copy-Fixture 'config-dump' $Work "`n"
    $target = Join-Path $Work 'Catalogs\TestCatalog.xml'
    $before = Get-FileFacts $target

    $run = Invoke-Tool $MetaEdit @('-ObjectPath', $target, '-Operation', 'modify-attribute', '-Value', 'Baza: name=BazaNew', '-NoValidate') $Work
    Assert-Equal 0 $run.ExitCode "meta-edit exit code (stderr: $($run.StdErr))"

    $after = Get-FileFacts $target
    Assert-StyleKept $before $after 'rename'
    Assert-Equal $before.Lines.Count $after.Lines.Count 'rename changed the line count'
    Assert-True ($after.Text -match '<Name>BazaNew</Name>') 'attribute was not renamed'
}

Register-Case 'meta-edit: the mandatory meta-validate really runs and never degrades to [SKIP]' {
    param($Work)
    # Defect C: the validator lives under the downstream directory name
    # 1c-meta-validate, the upstream-relative path resolved to nothing, and the
    # run printed [SKIP] on an otherwise successful edit. The previous version of
    # this case matched the substring 'meta-validate' - which the string '[SKIP]
    # meta-validate not found' also satisfies - and compared the result file with
    # itself. Both halves are pinned properly here: a real banner, no [SKIP], and
    # a baseline captured before the edit.
    Copy-Fixture 'config-dump' $Work "`n"
    $target = Join-Path $Work 'Catalogs\TestCatalog.xml'
    $before = Get-FileFacts $target

    $run = Invoke-Tool $MetaEdit @('-ObjectPath', $target, '-Operation', 'add-attribute', '-Value', 'RegrFlag: Boolean') $Work
    Assert-Equal 0 $run.ExitCode "meta-edit exit code (stderr: $($run.StdErr))"

    $combined = "$($run.StdOut)$($run.StdErr)"
    Assert-True ($combined -match '--- Running meta-validate ---') "the validator banner never appeared: $combined"
    Assert-True ($combined -notmatch '\[SKIP\]') "validation was skipped instead of run: $combined"
    # meta-validate 1.45 prints a clean run as one line, '=== Validation OK: <Obj> (N checks) ===';
    # the long form (banner + '=== Result: 0 errors') remains for warnings and -Detailed.
    Assert-True ($combined -match '=== Validation( OK)?: Catalog\.TestCatalog') "the validator printed no banner for the edited object: $combined"
    Assert-True ($combined -match '=== Validation OK: Catalog\.TestCatalog|=== Result: 0 errors') "the validator produced no clean result line: $combined"

    $after = Get-FileFacts $target
    Assert-True ($before.Text -ne $after.Text) 'baseline and result are the same bytes - the case asserts nothing'
    Assert-True ($after.Text -match '<Name>RegrFlag</Name>') 'the attribute was not added'
    Assert-StyleKept $before $after 'validated edit'
}

Register-Case 'meta-edit: add-form is refused before any mutation and names form-add' {
    param($Work)
    # Defect C, writer half: add-form registered the form as a nested ChildObjects
    # descriptor with FormType=Ordinary and wrote no form file at all - a dump the
    # Configurator refuses to load. The operation is now refused outright.
    Copy-Fixture 'config-dump' $Work "`n"
    $target = Join-Path $Work 'Catalogs\TestCatalog.xml'
    $before = Get-TreeSnapshot $Work

    $run = Invoke-Tool $MetaEdit @('-ObjectPath', $target, '-Operation', 'add-form', '-Value', 'TestForm') $Work
    Assert-Equal 2 $run.ExitCode "add-form must exit 2 (stderr: $($run.StdErr))"
    Assert-TreeIdentical $before (Get-TreeSnapshot $Work) 'refused add-form'
    Assert-True ($run.StdErr -match 'form-add') "the refusal does not point at form-add: $($run.StdErr)"
    Assert-True ($run.StdErr -match 'form-add\.ps1') 'the refusal names no PowerShell entry point to use instead'
}

Register-Case 'meta-edit: a missing validator is refused before the edit is written' {
    param($Work)
    $broken = New-BrokenToolTree $Work 'no-validator' { param($Root)
        Remove-Item -LiteralPath (Join-Path $Root '1c-meta-validate\scripts\meta-validate.ps1') -Force
    }
    $dump = Join-Path $Work 'dump'
    Copy-Fixture 'config-dump' $dump "`n"
    $target = Join-Path $dump 'Catalogs\TestCatalog.xml'
    $before = Get-TreeSnapshot $dump

    $run = Invoke-Tool (Join-Path $broken '1c-meta-edit\scripts\meta-edit.ps1') @('-ObjectPath', $target, '-Operation', 'add-attribute', '-Value', 'RegrFlag: Boolean') $dump
    Assert-True ($run.ExitCode -ne 0) "a missing validator exited 0 (stdout: $($run.StdOut))"
    Assert-TreeIdentical $before (Get-TreeSnapshot $dump) 'edit with no validator available'
    Assert-True ($run.StdErr -match 'meta-validate') "the refusal does not name the missing validator: $($run.StdErr)"
    Assert-True ("$($run.StdOut)$($run.StdErr)" -notmatch '\[SKIP\]') 'a missing validator is still degraded to a [SKIP]'
}

Register-Case 'meta-edit: -NoValidate is the explicit opt-out and the only one' {
    param($Work)
    $broken = New-BrokenToolTree $Work 'no-validator-optout' { param($Root)
        Remove-Item -LiteralPath (Join-Path $Root '1c-meta-validate\scripts\meta-validate.ps1') -Force
    }
    $dump = Join-Path $Work 'dump'
    Copy-Fixture 'config-dump' $dump "`n"
    $target = Join-Path $dump 'Catalogs\TestCatalog.xml'
    $before = Get-FileFacts $target

    $run = Invoke-Tool (Join-Path $broken '1c-meta-edit\scripts\meta-edit.ps1') @('-ObjectPath', $target, '-Operation', 'add-attribute', '-Value', 'RegrFlag: Boolean', '-NoValidate') $dump
    Assert-Equal 0 $run.ExitCode "-NoValidate exit code (stderr: $($run.StdErr))"
    $after = Get-FileFacts $target
    Assert-True ($after.Text -match '<Name>RegrFlag</Name>') '-NoValidate did not apply the edit'
    Assert-StyleKept $before $after '-NoValidate edit'
}

Register-Case 'editors: a failing sibling validator is not summarized as success' {
    param($Work)
    # GitHub #28: the four editors found their sibling validators, then discarded
    # the child exit and always returned 0. The banner must appear and the child
    # code must be the process code. The edit itself is already on disk.
    $broken = New-BrokenToolTree $Work 'failing-siblings' { param($Root)
        $stub = @(
            'param([string]$ConfigPath, [string]$CIPath, [string]$SubsystemPath, [switch]$Detailed, [int]$MaxErrors = 30, [string]$OutFile)',
            'Write-Host "stub validator: refusing"',
            'exit 3')
        foreach ($rel in @(
            '1c-cf-manage\scripts\cf-validate.ps1',
            '1c-interface-manage\scripts\interface-validate.ps1',
            '1c-subsystem-manage\scripts\subsystem-validate.ps1')) {
            Set-Content -LiteralPath (Join-Path $Root $rel) -Encoding ASCII -Value $stub
        }
    }
    $dump = Join-Path $Work 'dump'
    Copy-Fixture 'config-dump' $dump "`n"

    $cf = Invoke-Tool (Join-Path $broken '1c-cf-manage\scripts\cf-edit.ps1') @(
        '-ConfigPath', (Join-Path $dump 'Configuration.xml'),
        '-Operation', 'modify-property', '-Value', 'Comment=Probe') $dump
    Assert-Equal 3 $cf.ExitCode "cf-edit discarded the validator exit (stdout: $($cf.StdOut))"
    Assert-True ("$($cf.StdOut)$($cf.StdErr)" -match '--- Running cf-validate ---') 'cf-edit never ran cf-validate'
    Assert-True ((Get-FileFacts (Join-Path $dump 'Configuration.xml')).Text -match 'Probe') 'cf-edit did not write before validation'

    $ciPath = Join-Path $dump 'CommandInterface.xml'
    $ciText = "<?xml version=`"1.0`" encoding=`"UTF-8`"?>`n<CommandInterface xmlns=`"http://v8.1c.ru/8.3/xcf/extrnprops`" version=`"2.17`">`n`t<CommandsVisibility/>`n`t<CommandsOrder/>`n</CommandInterface>`n"
    [System.IO.File]::WriteAllText($ciPath, $ciText, (New-Object System.Text.UTF8Encoding($true)))
    $ci = Invoke-Tool (Join-Path $broken '1c-interface-manage\scripts\interface-edit.ps1') @(
        '-CIPath', $ciPath, '-Operation', 'hide', '-Value', 'Catalog.TestCatalog.StandardCommand.OpenList') $dump
    Assert-Equal 3 $ci.ExitCode "interface-edit discarded the validator exit (stdout: $($ci.StdOut))"
    Assert-True ("$($ci.StdOut)$($ci.StdErr)" -match '--- Running interface-validate ---') 'interface-edit never ran interface-validate'

    $definition = Join-Path $dump 'subsystem.json'
    [System.IO.File]::WriteAllText($definition, '{"name":"Probe"}', (New-Object System.Text.UTF8Encoding($false)))
    $compiled = Invoke-Tool (Join-Path $broken '1c-subsystem-manage\scripts\subsystem-compile.ps1') @(
        '-DefinitionFile', $definition, '-OutputDir', $dump) $dump
    Assert-Equal 3 $compiled.ExitCode "subsystem-compile discarded the validator exit (stdout: $($compiled.StdOut))"
    Assert-True ("$($compiled.StdOut)$($compiled.StdErr)" -match '--- Running subsystem-validate ---') 'subsystem-compile never ran subsystem-validate'
    $subsystem = Join-Path $dump 'Subsystems\Probe.xml'
    Assert-True (Test-Path -LiteralPath $subsystem) 'subsystem-compile did not write the subsystem before validation'

    $edited = Invoke-Tool (Join-Path $broken '1c-subsystem-manage\scripts\subsystem-edit.ps1') @(
        '-SubsystemPath', $subsystem, '-Operation', 'add-content', '-Value', 'Catalog.TestCatalog') $dump
    Assert-Equal 3 $edited.ExitCode "subsystem-edit discarded the validator exit (stdout: $($edited.StdOut))"
    Assert-True ("$($edited.StdOut)$($edited.StdErr)" -match '--- Running subsystem-validate ---') 'subsystem-edit never ran subsystem-validate'
}

Register-Case 'meta-edit: a validator that reports errors propagates its non-zero exit' {
    param($Work)
    $broken = New-BrokenToolTree $Work 'failing-validator' { param($Root)
        $stub = Join-Path $Root '1c-meta-validate\scripts\meta-validate.ps1'
        Set-Content -LiteralPath $stub -Encoding ASCII -Value @(
            'param([string]$ObjectPath)',
            'Write-Host "stub validator: refusing"',
            'exit 3')
    }
    $dump = Join-Path $Work 'dump'
    Copy-Fixture 'config-dump' $dump "`n"
    $target = Join-Path $dump 'Catalogs\TestCatalog.xml'

    $run = Invoke-Tool (Join-Path $broken '1c-meta-edit\scripts\meta-edit.ps1') @('-ObjectPath', $target, '-Operation', 'add-attribute', '-Value', 'RegrFlag: Boolean') $dump
    Assert-True ($run.ExitCode -ne 0) "a failing validator was summarized as success (stdout: $($run.StdOut))"
    Assert-True ("$($run.StdOut)$($run.StdErr)" -match '--- Running meta-validate ---') 'the validator banner never appeared'
    Assert-True ($run.StdErr -match '3') "the child exit code is not reported: $($run.StdErr)"
}

Register-Case 'meta-edit: an external data processor is validated by epf-validate, a missing one is refused' {
    param($Work)
    # Upstream #108 (372510bb): meta-validate does not know ExternalDataProcessor /
    # ExternalReport, so a correct edit ended in 'Unrecognized metadata type'. The
    # validator is chosen by object type and resolved under the downstream directory
    # 1c-epf-validate; its absence is refused before the write, like meta-validate's.
    $epfInit = Join-Path $ToolsDir '1c-epf-scaffold\scripts\init.ps1'
    $src = Join-Path $Work 'epf'
    New-Item -ItemType Directory -Path $src -Force | Out-Null
    $init = Invoke-Tool $epfInit @('-Name', 'RegrEpf', '-SrcDir', $src) $Work
    Assert-Equal 0 $init.ExitCode "epf-init exit code (stderr: $($init.StdErr))"
    $target = Join-Path $src 'RegrEpf.xml'

    $run = Invoke-Tool $MetaEdit @('-ObjectPath', $target, '-Operation', 'add-attribute', '-Value', 'RegrFlag: Boolean') $Work
    Assert-Equal 0 $run.ExitCode "meta-edit exit code (stdout: $($run.StdOut) stderr: $($run.StdErr))"
    $combined = "$($run.StdOut)$($run.StdErr)"
    Assert-True ($combined -match '--- Running epf-validate ---') "epf-validate did not run: $combined"
    Assert-True ($combined -notmatch 'Running meta-validate|\[SKIP\]|Unrecognized') "the external object went to the wrong validator: $combined"

    $broken = New-BrokenToolTree $Work 'no-epf-validator' { param($Root)
        Remove-Item -LiteralPath (Join-Path $Root '1c-epf-validate\scripts\epf-validate.ps1') -Force
    }
    $before = Get-TreeSnapshot $src
    $run = Invoke-Tool (Join-Path $broken '1c-meta-edit\scripts\meta-edit.ps1') @('-ObjectPath', $target, '-Operation', 'add-attribute', '-Value', 'RegrFlag2: Boolean') $Work
    Assert-True ($run.ExitCode -ne 0) "a missing epf-validate exited 0 (stdout: $($run.StdOut))"
    Assert-TreeIdentical $before (Get-TreeSnapshot $src) 'EPF edit with no epf-validate available'
    Assert-True ($run.StdErr -match 'epf-validate') "the refusal does not name epf-validate: $($run.StdErr)"
}

Register-Case 'meta-edit: a missing element or an invalid enum value is refused, an alias is canonicalized' {
    param($Work)
    # cfd2d1be: modifying an element that does not exist printed WARN and exited 0 -
    # a batch run read it as success. 50bc9f5c / 0ff84878: modify-property wrote an
    # enum value and a property key as given, so 'Whatever' or a lower-case tag
    # reached the dump. Now: refusal with exit 1 and nothing written; a known alias
    # or another letter case is written as the canonical value and tag.
    $dump = Join-Path $Work 'dump'
    Copy-Fixture 'config-dump' $dump "`n"
    $target = Join-Path $dump 'Catalogs\TestCatalog.xml'
    $before = Get-TreeSnapshot $dump

    $run = Invoke-Tool $MetaEdit @('-ObjectPath', $target, '-Operation', 'modify-attribute', '-Value', 'NoSuchAttr: synonym=X') $dump
    Assert-True ($run.ExitCode -ne 0) "modify of a missing attribute exited 0 (stdout: $($run.StdOut))"
    Assert-True ("$($run.StdOut)$($run.StdErr)" -match 'NoSuchAttr') "the refusal does not name the element: $($run.StdErr)"
    Assert-TreeIdentical $before (Get-TreeSnapshot $dump) 'modify of a missing attribute'

    $run = Invoke-Tool $MetaEdit @('-ObjectPath', $target, '-Operation', 'modify-property', '-Value', 'CodeAllowedLength=Whatever') $dump
    Assert-True ($run.ExitCode -ne 0) "an invalid enum value exited 0 (stdout: $($run.StdOut))"
    Assert-True ("$($run.StdOut)$($run.StdErr)" -match 'Invalid value') "the refusal does not list valid values: $($run.StdErr)"
    Assert-TreeIdentical $before (Get-TreeSnapshot $dump) 'modify-property with an invalid enum value'

    $run = Invoke-Tool $MetaEdit @('-ObjectPath', $target, '-Operation', 'modify-property', '-Value', 'codeallowedlength=fixed') $dump
    Assert-Equal 0 $run.ExitCode "modify-property with an alias (stdout: $($run.StdOut) stderr: $($run.StdErr))"
    $text = (Get-FileFacts $target).Text
    Assert-True ($text -cmatch '<CodeAllowedLength>Fixed</CodeAllowedLength>') 'the value or the tag was not canonicalized'
    Assert-True ($text -cnotmatch '<codeallowedlength') 'the property key was written in the case it was given'
}

# ---------------------------------------------------------------- C. meta-validate

Register-Case 'meta-validate: Configuration.xml is accepted with a partial-validator warning and Name is still checked' {
    param($Work)
    Copy-Fixture 'config-dump' $Work "`n"
    $target = Join-Path $Work 'Configuration.xml'
    $run = Invoke-Tool $MetaValidate @('-ObjectPath', $target) $Work
    $combined = "$($run.StdOut)$($run.StdErr)"
    Assert-Equal 0 $run.ExitCode "meta-validate rejected Configuration.xml: $combined"
    Assert-True ($combined -match '0 errors, 1 warnings') "expected 0 errors, 1 warnings on Configuration.xml: $combined"
    Assert-True ($combined -match 'Wrong validator: this is a configuration root') "missing configuration root hint: $combined"
    Assert-True ($combined -match '/cf-validate') "missing /cf-validate hint: $combined"

    $namePattern = [regex]'<Name>[^<]*</Name>'
    $text = $namePattern.Replace((Get-FileFacts $target).Text, '<Name>Invalid Name</Name>', 1)
    [System.IO.File]::WriteAllText($target, $text, (New-Object System.Text.UTF8Encoding($true)))
    $invalid = Invoke-Tool $MetaValidate @('-ObjectPath', $target) $Work
    $combined = "$($invalid.StdOut)$($invalid.StdErr)"
    Assert-True ($invalid.ExitCode -ne 0) "an invalid configuration Name was accepted: $combined"
    Assert-True ($combined -match '3\. Properties: Name') "the invalid Name was not checked: $combined"
}

Register-Case 'validate routing: foreign roots fail with hint, mxl-validate empty roots and B2 stay valid, add-template writes document' {
    param($Work)
    Copy-Fixture 'config-dump' $Work "`n"
    $baseCfg = Join-Path $Work 'Configuration.xml'
    $extDir = Join-Path $Work 'ext'
    New-Item -ItemType Directory -Path $extDir -Force | Out-Null
    $extCfg = Join-Path $extDir 'Configuration.xml'
    $extXml = @'
<?xml version="1.0" encoding="UTF-8"?>
<MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses" version="2.20">
	<Configuration uuid="11111111-1111-1111-1111-111111111111">
		<Properties>
			<ObjectBelonging>Adopted</ObjectBelonging>
			<Name>TestExt</Name>
			<ConfigurationExtensionPurpose>Customization</ConfigurationExtensionPurpose>
		</Properties>
		<ChildObjects/>
	</Configuration>
</MetaDataObject>
'@
    [System.IO.File]::WriteAllText($extCfg, $extXml, (New-Object System.Text.UTF8Encoding($true)))

    $cfValidate = Join-Path $ToolsDir '1c-cf-manage\scripts\cf-validate.ps1'
    $cfeValidate = Join-Path $ToolsDir '1c-cfe-manage\scripts\cfe-validate.ps1'
    $mxlValidate = Join-Path $ToolsDir '1c-mxl-validate\scripts\mxl-validate.ps1'
    $addTemplate = Join-Path $ToolsDir '1c-template-manage\scripts\add-template.ps1'

    $r1 = Invoke-Tool $cfValidate @('-ConfigPath', $extCfg) $Work
    $c1 = "$($r1.StdOut)$($r1.StdErr)"
    Assert-True ($r1.ExitCode -ne 0) "cf-validate accepted extension root: $c1"
    Assert-True ($c1 -match 'Wrong validator: this is a configuration extension root' -and $c1 -match '/cfe-validate') "cf-validate hint: $c1"

    $r2 = Invoke-Tool $cfeValidate @('-ExtensionPath', $baseCfg) $Work
    $c2 = "$($r2.StdOut)$($r2.StdErr)"
    Assert-True ($r2.ExitCode -ne 0) "cfe-validate accepted base config root: $c2"
    Assert-True ($c2 -match 'Wrong validator: this is a configuration root' -and $c2 -match '/cf-validate') "cfe-validate hint: $c2"

    $r3 = Invoke-Tool $mxlValidate @('-TemplatePath', $baseCfg) $Work
    $c3 = "$($r3.StdOut)$($r3.StdErr)"
    Assert-True ($r3.ExitCode -ne 0) "mxl-validate accepted Configuration.xml: $c3"
    Assert-True ($c3 -match 'Wrong validator: this is a configuration root' -and $c3 -match '/cf-validate') "mxl-validate hint: $c3"

    # add-template writes canonical <document/> and passes mxl-validate both directly and via B2 descriptor redirect
    $rAdd = Invoke-Tool $addTemplate @('-ObjectName', (Join-Path $Work 'Catalogs\TestCatalog.xml'), '-TemplateName', 'BlankMxl', '-TemplateType', 'SpreadsheetDocument', '-SrcDir', $Work) $Work
    Assert-Equal 0 $rAdd.ExitCode "add-template SpreadsheetDocument failed: $($rAdd.StdErr)"
    $mxlFile = Join-Path $Work 'Catalogs\TestCatalog\Templates\BlankMxl\Ext\Template.xml'
    $mxlDesc = Join-Path $Work 'Catalogs\TestCatalog\Templates\BlankMxl.xml'
    $mxlText = (Get-FileFacts $mxlFile).Text
    Assert-True ($mxlText -match '<document xmlns="http://v8\.1c\.ru/8\.2/data/spreadsheet"/>') "add-template did not write canonical <document/>: $mxlText"
    $rMxl1 = Invoke-Tool $mxlValidate @('-TemplatePath', $mxlFile) $Work
    Assert-Equal 0 $rMxl1.ExitCode "mxl-validate rejected canonical empty document: $($rMxl1.StdOut)$($rMxl1.StdErr)"
    $rMxl2 = Invoke-Tool $mxlValidate @('-TemplatePath', $mxlDesc) $Work
    Assert-Equal 0 $rMxl2.ExitCode "mxl-validate B2 descriptor redirect failed: $($rMxl2.StdOut)$($rMxl2.StdErr)"

    # Empty legacy <SpreadsheetDocument/> is accepted; non-empty legacy root is rejected; platform empty <document> is accepted
    $legacyEmpty = Join-Path $Work 'LegacyEmpty\Ext\Template.xml'
    New-Item -ItemType Directory -Path (Split-Path $legacyEmpty -Parent) -Force | Out-Null
    [System.IO.File]::WriteAllText($legacyEmpty, "<?xml version=`"1.0`" encoding=`"UTF-8`"?>`n<SpreadsheetDocument xmlns=`"http://v8.1c.ru/spreadsheet/document`"/>`n", (New-Object System.Text.UTF8Encoding($true)))
    $rLeg1 = Invoke-Tool $mxlValidate @('-TemplatePath', $legacyEmpty) $Work
    Assert-Equal 0 $rLeg1.ExitCode "mxl-validate rejected empty legacy SpreadsheetDocument: $($rLeg1.StdOut)$($rLeg1.StdErr)"

    $legacyFull = Join-Path $Work 'LegacyFull\Ext\Template.xml'
    New-Item -ItemType Directory -Path (Split-Path $legacyFull -Parent) -Force | Out-Null
    [System.IO.File]::WriteAllText($legacyFull, "<?xml version=`"1.0`" encoding=`"UTF-8`"?>`n<SpreadsheetDocument xmlns=`"http://v8.1c.ru/spreadsheet/document`"><rowsItem/></SpreadsheetDocument>`n", (New-Object System.Text.UTF8Encoding($true)))
    $rLeg2 = Invoke-Tool $mxlValidate @('-TemplatePath', $legacyFull) $Work
    $cLeg2 = "$($rLeg2.StdOut)$($rLeg2.StdErr)"
    Assert-True ($rLeg2.ExitCode -ne 0) "mxl-validate accepted non-empty legacy SpreadsheetDocument: $cLeg2"
    Assert-True ($cLeg2 -match 'Legacy <SpreadsheetDocument> root has content') "missing legacy content error: $cLeg2"

    $platEmpty = Join-Path $Work 'PlatEmpty\Ext\Template.xml'
    New-Item -ItemType Directory -Path (Split-Path $platEmpty -Parent) -Force | Out-Null
    $platXml = @'
<?xml version="1.0" encoding="UTF-8"?>
<document xmlns="http://v8.1c.ru/8.2/data/spreadsheet">
	<rowsItem>
		<index>0</index>
		<row>
			<empty>true</empty>
		</row>
	</rowsItem>
</document>
'@
    [System.IO.File]::WriteAllText($platEmpty, $platXml, (New-Object System.Text.UTF8Encoding($true)))
    $rPlat = Invoke-Tool $mxlValidate @('-TemplatePath', $platEmpty) $Work
    Assert-Equal 0 $rPlat.ExitCode "mxl-validate rejected platform empty document: $($rPlat.StdOut)$($rPlat.StdErr)"

    # meta-validate batch: partial counter + hashed -OutFile for same-leaf paths
    $catPath = Join-Path $Work 'Catalogs\TestCatalog.xml'
    $outBase = Join-Path $Work 'batch-out\report.txt'
    New-Item -ItemType Directory -Path (Split-Path $outBase -Parent) -Force | Out-Null
    $rBatch = Invoke-Tool $MetaValidate @('-ObjectPath', "$catPath|$baseCfg|$extCfg", '-OutFile', $outBase) $Work
    $cBatch = "$($rBatch.StdOut)$($rBatch.StdErr)"
    Assert-Equal 0 $rBatch.ExitCode "meta-validate batch failed: $cBatch"
    Assert-True ($cBatch -match '3 objects, 1 passed, 0 failed, 2 partial \(wrong validator\)') "unexpected batch summary: $cBatch"
    $written = @(Get-ChildItem -LiteralPath (Split-Path $outBase -Parent) -Filter 'report_Configuration_*.txt')
    Assert-Equal 2 $written.Count "same-leaf Configuration.xml batch outputs collided: $($written.Name -join ', ')"
}

Register-Case 'meta-validate: an inline ChildObjects/Form descriptor is rejected (6a)' {
    param($Work)
    Copy-Fixture 'config-dump' $Work "`n"
    $target = Join-Path $Work 'Catalogs\TestCatalog.xml'
    Add-ChildObjectsEntry $target @(
        "`t`t`t<Form uuid=`"11111111-1111-1111-1111-111111111111`">",
        "`t`t`t`t<Properties>",
        "`t`t`t`t`t<Name>BadForm</Name>",
        "`t`t`t`t`t<FormType>Ordinary</FormType>",
        "`t`t`t`t</Properties>",
        "`t`t`t</Form>")

    $run = Invoke-Tool $MetaValidate @('-ObjectPath', $target) $Work
    $combined = "$($run.StdOut)$($run.StdErr)"
    Assert-True ($run.ExitCode -ne 0) "the validator accepted an inline form descriptor: $combined"
    Assert-True ($combined -match '6a\.') "no 6a diagnostic: $combined"
}

Register-Case 'meta-validate: a form registered without its descriptor file is rejected (6b)' {
    param($Work)
    Copy-Fixture 'config-dump' $Work "`n"
    $target = Join-Path $Work 'Catalogs\TestCatalog.xml'
    Add-ChildObjectsEntry $target @("`t`t`t<Form>GhostForm</Form>")

    $run = Invoke-Tool $MetaValidate @('-ObjectPath', $target) $Work
    $combined = "$($run.StdOut)$($run.StdErr)"
    Assert-True ($run.ExitCode -ne 0) "the validator accepted a dangling form reference: $combined"
    Assert-True ($combined -match '6b\.') "no 6b diagnostic: $combined"
}

# Upstream 2e5289a8: TypeReductionMode is a 2.18 property (8.3.25), not 2.20. With the
# old threshold check 18 raised a false ERROR on almost every object of a 8.3.25 /
# 8.3.26 dump - and meta-edit turned that into a non-zero exit after a correct edit.
Register-Case 'meta-validate: TypeReductionMode in a 2.18 / 2.19 dump is not an error (18)' {
    param($Work)
    $block = "<DefaultObjectForm/>`n`t`t`t<StandardAttributes>`n`t`t`t`t<xr:StandardAttribute name=`"Description`">" +
        "`n`t`t`t`t`t<xr:TypeReductionMode>TransformValues</xr:TypeReductionMode>" +
        "`n`t`t`t`t</xr:StandardAttribute>`n`t`t`t</StandardAttributes>"
    $bom = New-Object System.Text.UTF8Encoding($true)
    foreach ($ver in @('2.17', '2.18', '2.19')) {
        $dir = Join-Path $Work $ver
        Copy-Fixture 'config-dump' $dir "`n"
        $target = Join-Path $dir 'Catalogs\TestCatalog.xml'
        foreach ($file in @((Join-Path $dir 'Configuration.xml'), $target)) {
            $text = [System.IO.File]::ReadAllText($file).Replace('version="2.17"', "version=`"$ver`"")
            if ($file -eq $target) { $text = $text.Replace('<DefaultObjectForm/>', $block) }
            [System.IO.File]::WriteAllText($file, $text, $bom)
        }
        Assert-True ([System.IO.File]::ReadAllText($target).Contains("version=`"$ver`">")) "${ver}: the fixture edit did not land"
        Assert-True ([System.IO.File]::ReadAllText($target).Contains('<xr:TypeReductionMode>')) "${ver}: no TypeReductionMode in the fixture"
        $run = Invoke-Tool $MetaValidate @('-ObjectPath', $target) $dir
        $combined = "$($run.StdOut)$($run.StdErr)"
        if ($ver -eq '2.17') {
            # The property really is new in 2.18: a 2.17 file still gets the error.
            Assert-True ($run.ExitCode -ne 0 -and $combined -match '\[ERROR\] 18\.') "2.17: check 18 no longer fires: $combined"
        } else {
            Assert-Equal 0 $run.ExitCode "${ver}: meta-validate exit code ($combined)"
            Assert-True ($combined -notmatch '\[ERROR\]') "${ver}: false error on TypeReductionMode: $combined"
        }
    }
}

# ---------------------------------------------------------------- D. form-add / form-compile

Register-Case 'form-add: the managed scaffold it writes is accepted by meta-validate' {
    param($Work)
    # The remediation add-form points at. Three layers are checked, because the
    # defect was invisible at each single one: registration shape, files on disk,
    # and the validator's own verdict.
    Copy-Fixture 'config-dump' $Work "`n"
    $target = Join-Path $Work 'Catalogs\TestCatalog.xml'

    $run = Invoke-Tool $FormAdd @('-ObjectPath', $target, '-FormName', 'SmokeForm', '-Purpose', 'Object', '-SetDefault') $Work
    Assert-Equal 0 $run.ExitCode "form-add exit code (stderr: $($run.StdErr))"

    $entries = @(Get-ChildObjectEntries $target | Where-Object { $_.Tag -eq 'Form' })
    Assert-Equal 1 $entries.Count 'the form is not registered exactly once'
    Assert-Equal 'SmokeForm' $entries[0].Name 'the registration is not a scalar <Form>Name</Form> reference'

    $formsDir = Join-Path $Work 'Catalogs\TestCatalog\Forms'
    Assert-True (Test-Path -LiteralPath (Join-Path $formsDir 'SmokeForm.xml')) 'no Forms/SmokeForm.xml descriptor'
    Assert-True (Test-Path -LiteralPath (Join-Path $formsDir 'SmokeForm\Ext\Form.xml')) 'no Ext/Form.xml'
    Assert-True (Test-Path -LiteralPath (Join-Path $formsDir 'SmokeForm\Ext\Form\Module.bsl')) 'no Ext/Form/Module.bsl'
    $facts = Get-FileFacts $target
    Assert-True ($facts.Text -match '<DefaultObjectForm>Catalog\.TestCatalog\.Form\.SmokeForm</DefaultObjectForm>') '-SetDefault did not set DefaultObjectForm'

    $check = Invoke-Tool $MetaValidate @('-ObjectPath', $target) $Work
    Assert-Equal 0 $check.ExitCode "meta-validate rejected the form-add scaffold: $($check.StdOut)$($check.StdErr)"
}

Register-Case 'form-compile: a standalone handlers map produces the event, conflicts are refused' {
    param($Work)
    # A standalone handlers map must emit the event. A conventional name is the
    # list form "events": ["OnEditEnd"]; null inside an events object is refused
    # (unbind is form-edit). This file is pure ASCII, so the Cyrillic auto-name
    # is asserted negatively: it must not be the literal English event name.
    # The full Cyrillic comparison lives in tools/tests/python-ports-regression.py.
    $standalone = Invoke-FormCompileCase $Work 'standalone' '{"handlers":{"OnActivateRow":"TActivate"}}'
    Assert-Equal 0 $standalone.Run.ExitCode "standalone handlers exit code (stderr: $($standalone.Run.StdErr))"
    Assert-Equal 1 $standalone.Events.Count "standalone handlers emitted no event: $($standalone.Events.Count)"
    Assert-Equal 'OnActivateRow' $standalone.Events[0].Name 'wrong event name'
    Assert-Equal 'TActivate' $standalone.Events[0].Handler 'wrong handler name'

    $editEnd = Invoke-FormCompileCase $Work 'editend' '{"events":["OnEditEnd"]}'
    Assert-Equal 0 $editEnd.Run.ExitCode "OnEditEnd exit code (stderr: $($editEnd.Run.StdErr))"
    Assert-Equal 1 $editEnd.Events.Count 'OnEditEnd emitted no event'
    Assert-Equal 'OnEditEnd' $editEnd.Events[0].Name 'wrong event name'
    Assert-True ($editEnd.Events[0].Handler -notmatch 'OnEditEnd') "the auto-name is still the literal fallback: $($editEnd.Events[0].Handler)"
    Assert-True ($editEnd.Events[0].Handler.Length -gt 0) 'the auto-name is empty'

    # Selection's typovaya suffix is not the literal event name, and DragEnd must
    # not fall through to "TDragEnd" (the old map spelled that key Drop).
    foreach ($auto in @(
        @{ Tag = 'selection'; Event = 'Selection' },
        @{ Tag = 'dragend';   Event = 'DragEnd' })) {
        $case = Invoke-FormCompileCase $Work $auto.Tag ('{"events":["' + $auto.Event + '"]}')
        Assert-Equal 0 $case.Run.ExitCode "$($auto.Event) exit code (stderr: $($case.Run.StdErr))"
        Assert-Equal 1 $case.Events.Count "$($auto.Event) emitted no event"
        Assert-Equal $auto.Event $case.Events[0].Name "$($auto.Event) wrong event name"
        Assert-True ($case.Events[0].Handler -notmatch [regex]::Escape($auto.Event)) "the auto-name is still the literal fallback: $($case.Events[0].Handler)"
        Assert-True ($case.Events[0].Handler.Length -gt 1) "$($auto.Event) auto-name is only the element name"
    }

    foreach ($pair in @(
        @{ Tag = 'conflict'; Keys = '{"events":{"OnActivateRow":"A"},"on":["OnActivateRow"]}' },
        @{ Tag = 'nullname'; Keys = '{"events":{"OnActivateRow":null}}' },
        @{ Tag = 'unknown';  Keys = '{"events":{"OnEndEdit":null}}' },
        @{ Tag = 'drop';     Keys = '{"events":{"Drop":null}}' },
        @{ Tag = 'orphan';   Keys = '{"on":["OnActivateRow"],"handlers":{"OnEditEnd":"X"}}' })) {
        $case = Invoke-FormCompileCase $Work $pair.Tag $pair.Keys
        Assert-True ($case.Run.ExitCode -ne 0) "$($pair.Tag): expected a non-zero exit, got 0"
        Assert-True (-not (Test-Path -LiteralPath $case.OutPath)) "$($pair.Tag): refused but still wrote Form.xml"
    }
}

Register-Case 'form-validate: version, owner type, folder type, handlers and conversion context' {
    param($Work)
    # form-validate v1.39 checks 12, 14, 22 (with the local declaration / directive /
    # arity sub-checks), 28 (local, was 12b) and 29 (local, was 14) on a form-add
    # scaffold. BSL is written in English keywords so this file stays pure ASCII.
    $FormValidate = Join-Path $ToolsDir '1c-form-validate\scripts\form-validate.ps1'
    Copy-Fixture 'config-dump' $Work "`n"
    $target = Join-Path $Work 'Catalogs\TestCatalog.xml'
    $bom = New-Object System.Text.UTF8Encoding($true)
    $formsDir = Join-Path $Work 'Catalogs\TestCatalog\Forms'
    foreach ($name in @('Main', 'Other')) {
        $run = Invoke-Tool $FormAdd @('-ObjectPath', $target, '-FormName', $name, '-Purpose', 'Object') $Work
        Assert-Equal 0 $run.ExitCode "form-add $name (stderr: $($run.StdErr))"
    }
    $formXml = Join-Path $formsDir 'Main\Ext\Form.xml'
    $modulePath = Join-Path $formsDir 'Main\Ext\Form\Module.bsl'
    $pristineForm = (Get-FileFacts $formXml).Text
    $validate = {
        param([string]$FormText, [string]$ModuleText)
        [System.IO.File]::WriteAllText($formXml, $FormText, $bom)
        [System.IO.File]::WriteAllText($modulePath, $ModuleText, $bom)
        $run = Invoke-Tool $FormValidate @('-FormPath', $formXml) $Work
        return [pscustomobject]@{ ExitCode = $run.ExitCode; Text = "$($run.StdOut)$($run.StdErr)" }
    }
    $withEvent = $pristineForm -replace '<ChildItems/>', "<Events>`n`t`t<Event name=`"OnOpen`">OnOpenHandler</Event>`n`t</Events>`n`t<ChildItems/>"
    $clientHandler = "&AtClient`nProcedure OnOpenHandler(Cancel)`nEndProcedure`n"

    $ok = & $validate $withEvent $clientHandler
    Assert-Equal 0 $ok.ExitCode "a matching handler was rejected: $($ok.Text)"
    Assert-True ($ok.Text -notmatch '\[WARN\]') "a matching handler was warned about: $($ok.Text)"

    # Upstream severity since 1.3x: a binding without its procedure is an error (22).
    $missing = & $validate $withEvent "&AtClient`nProcedure Unrelated()`nEndProcedure`n"
    Assert-True ($missing.ExitCode -ne 0) "a missing handler was accepted: $($missing.Text)"
    Assert-True ($missing.Text -match '\[ERROR\] 22\..*not found') "no error for a missing handler: $($missing.Text)"

    $noDirective = & $validate $withEvent "Procedure OnOpenHandler(Cancel)`nEndProcedure`n"
    Assert-Equal 0 $noDirective.ExitCode "a handler without a directive must stay a warning: $($noDirective.Text)"
    Assert-True ($noDirective.Text -match '\[WARN\]\s+22\..*no compilation directive') "no warning for a missing directive: $($noDirective.Text)"

    $duplicate = & $validate $withEvent ($clientHandler + "`n" + $clientHandler)
    Assert-True ($duplicate.ExitCode -ne 0) "a duplicate handler was accepted: $($duplicate.Text)"
    Assert-True ($duplicate.Text -match '\[ERROR\] 22\..*declared 2 times') "no error for a duplicate handler: $($duplicate.Text)"

    $conversion = & $validate $withEvent ($clientHandler + "`n&AtClient`nProcedure Convert()`n`tValue = FormAttributeToValue(`"Object`");`nEndProcedure`n")
    Assert-True ($conversion.ExitCode -ne 0) "a client-side FormAttributeToValue was accepted: $($conversion.Text)"
    Assert-True ($conversion.Text -match '\[ERROR\] 29\.') "no error for a client-side conversion: $($conversion.Text)"
    $serverConversion = & $validate $withEvent ($clientHandler + "`n&AtServer`nProcedure Convert()`n`tValue = FormAttributeToValue(`"Object`");`nEndProcedure`n")
    Assert-Equal 0 $serverConversion.ExitCode "a server-side FormAttributeToValue was rejected: $($serverConversion.Text)"

    # Check 14 (upstream c943acef / b20276fa): the body must match its descriptor
    # Forms/Main.xml; a pair that agrees but differs from the dump only warns.
    $version = & $validate ($pristineForm -replace 'version="2\.17"', 'version="2.20"') ''
    Assert-True ($version.ExitCode -ne 0) "a Form.xml version different from its descriptor was accepted: $($version.Text)"
    Assert-True ($version.Text -match '\[ERROR\] 14\..*differs from the form descriptor') "no version diagnostic: $($version.Text)"
    $descriptor = Join-Path $formsDir 'Main.xml'
    $pristineDescriptor = (Get-FileFacts $descriptor).Text
    [System.IO.File]::WriteAllText($descriptor, ($pristineDescriptor -replace 'version="2\.17"', 'version="2.20"'), $bom)
    $pair = & $validate ($pristineForm -replace 'version="2\.17"', 'version="2.20"') ''
    [System.IO.File]::WriteAllText($descriptor, $pristineDescriptor, $bom)
    Assert-Equal 0 $pair.ExitCode "a consistent 2.20 pair in a 2.17 dump was rejected: $($pair.Text)"
    Assert-True ($pair.Text -match '\[WARN\]\s+14\..*differs from the dump') "no dump-uniformity warning: $($pair.Text)"

    $owner = & $validate ($pristineForm -replace 'cfg:CatalogObject\.TestCatalog', 'cfg:CatalogObject.OtherCatalog') ''
    Assert-True ($owner.ExitCode -ne 0) "the default object form with a foreign main attribute was accepted: $($owner.Text)"
    Assert-True ($owner.Text -match '\[ERROR\] 28\.') "no 28 (owner) diagnostic: $($owner.Text)"

    $folder = & $validate ($pristineForm -replace '</Attributes>', "`t<Attribute name=`"Extra`" id=`"2`">`n`t`t`t<Type>`n`t`t`t`t<v8:Type>cfg:Catalogs.TestCatalog</v8:Type>`n`t`t`t</Type>`n`t`t</Attribute>`n`t</Attributes>") ''
    Assert-True ($folder.ExitCode -ne 0) "cfg:Catalogs.TestCatalog was accepted: $($folder.Text)"
    Assert-True ($folder.Text -match 'export folder name') "no export-folder diagnostic: $($folder.Text)"

    # The second form is not a default form: a foreign main attribute is legitimate there.
    $otherXml = Join-Path $formsDir 'Other\Ext\Form.xml'
    [System.IO.File]::WriteAllText($otherXml, ((Get-FileFacts $otherXml).Text -replace 'cfg:CatalogObject\.TestCatalog', 'cfg:CatalogObject.OtherCatalog'), $bom)
    $nonDefault = Invoke-Tool $FormValidate @('-FormPath', $otherXml) $Work
    Assert-Equal 0 $nonDefault.ExitCode "a non-default form with another main attribute was rejected: $($nonDefault.StdOut)"
}

Register-Case 'form-edit: a DynamicList attribute without a source is refused, with mainTable it is written' {
    param($Work)
    # Local delta of 2026-09-10 kept across the upstream 1.46 rewrite: the Designer
    # loads a dynamic list with neither MainTable nor QueryText, the form then fails
    # to open. form-edit refuses that JSON before writing anything.
    $FormEdit = Join-Path $ToolsDir '1c-form-edit\scripts\form-edit.ps1'
    Copy-Fixture 'config-dump' $Work "`n"
    $target = Join-Path $Work 'Catalogs\TestCatalog.xml'
    $run = Invoke-Tool $FormAdd @('-ObjectPath', $target, '-FormName', 'Main', '-Purpose', 'Object') $Work
    Assert-Equal 0 $run.ExitCode "form-add (stderr: $($run.StdErr))"
    $formXml = Join-Path $Work 'Catalogs\TestCatalog\Forms\Main\Ext\Form.xml'
    $before = (Get-FileHash -LiteralPath $formXml -Algorithm SHA256).Hash
    $noSource = Join-Path $Work 'no-source.json'
    [System.IO.File]::WriteAllText($noSource, '{"attributes":[{"name":"Rows","type":"DynamicList"}]}', (New-Object System.Text.UTF8Encoding($false)))
    $refused = Invoke-Tool $FormEdit @('-FormPath', $formXml, '-JsonPath', $noSource) $Work
    Assert-True ($refused.ExitCode -ne 0) "a DynamicList without a source was accepted: $($refused.StdOut)"
    Assert-True ("$($refused.StdOut)$($refused.StdErr)" -match 'mainTable or settings\.query') "no refusal message: $($refused.StdOut)$($refused.StdErr)"
    Assert-Equal $before (Get-FileHash -LiteralPath $formXml -Algorithm SHA256).Hash 'Form.xml changed although the edit was refused'

    $withSource = Join-Path $Work 'with-source.json'
    [System.IO.File]::WriteAllText($withSource, '{"attributes":[{"name":"Rows","type":"DynamicList","settings":{"mainTable":"Catalog.TestCatalog"}}]}', (New-Object System.Text.UTF8Encoding($false)))
    $ok = Invoke-Tool $FormEdit @('-FormPath', $formXml, '-JsonPath', $withSource) $Work
    Assert-Equal 0 $ok.ExitCode "a DynamicList with mainTable was refused: $($ok.StdOut)$($ok.StdErr)"
    $xml = New-Object System.Xml.XmlDocument
    $xml.Load($formXml)
    $main = $xml.SelectSingleNode("//*[local-name()='Attribute'][@name='Rows']/*[local-name()='Settings']/*[local-name()='MainTable']")
    Assert-True ($null -ne $main) 'the DynamicList attribute has no Settings/MainTable'
    Assert-Equal 'Catalog.TestCatalog' $main.InnerText.Trim() 'MainTable'
}

# ---------------------------------------------------------------- B. meta-compile

Register-Case 'meta-compile: default position appends after the last object of the type' {
    param($Work)
    Copy-Fixture 'config-dump' $Work "`n"
    $configPath = Join-Path $Work 'Configuration.xml'
    $before  = Get-FileFacts $configPath
    $newEnum = (Read-JsonFixture 'meta-compile\new-enum.json').name

    Copy-Item (Join-Path $FixturesDir 'meta-compile\new-enum.json') (Join-Path $Work 'new-enum.json')
    $run = Invoke-Tool $MetaCompile @('-JsonPath', (Join-Path $Work 'new-enum.json'), '-OutputDir', $Work) $Work
    Assert-Equal 0 $run.ExitCode "meta-compile exit code (stderr: $($run.StdErr))"

    $enums = @(Get-ChildObjectEntries $configPath | Where-Object { $_.Tag -eq 'Enum' })
    Assert-Equal 3 $enums.Count 'enum entry count'
    Assert-Equal $newEnum $enums[2].Name 'default position must append after the last Enum'

    $after = Get-FileFacts $configPath
    Assert-StyleKept $before $after 'meta-compile default'
    Assert-True ($after.Text -match 'encoding="utf-8"') 'XML declaration was rewritten'
    $delta = Get-LineDelta $before $after
    Assert-Equal 0 $delta.Removed.Count "registration removed lines: $($delta.Removed -join ' | ')"
    Assert-Equal 1 $delta.Added.Count "registration must add exactly one line, added: $($delta.Added -join ' | ')"
}

Register-Case 'meta-compile: NEW_OBJECT_POSITION=byName inserts inside the type group' {
    param($Work)
    Copy-Fixture 'config-dump' $Work "`n"
    Write-DevEnv $Work "NEW_OBJECT_POSITION=byName`r`n"
    $configPath = Join-Path $Work 'Configuration.xml'
    $before  = Get-FileFacts $configPath
    $newEnum = (Read-JsonFixture 'meta-compile\new-enum.json').name
    $baseEnums = @(Get-ChildObjectEntries $configPath | Where-Object { $_.Tag -eq 'Enum' })

    Copy-Item (Join-Path $FixturesDir 'meta-compile\new-enum.json') (Join-Path $Work 'new-enum.json')
    $run = Invoke-Tool $MetaCompile @('-JsonPath', (Join-Path $Work 'new-enum.json'), '-OutputDir', $Work) $Work
    Assert-Equal 0 $run.ExitCode "meta-compile exit code (stderr: $($run.StdErr))"

    $enums = @(Get-ChildObjectEntries $configPath | Where-Object { $_.Tag -eq 'Enum' })
    Assert-Equal 3 $enums.Count 'enum entry count'
    Assert-Equal $baseEnums[0].Name $enums[0].Name 'first enum moved'
    Assert-Equal $newEnum          $enums[1].Name 'byName must place the new enum between the two existing ones'
    Assert-Equal $baseEnums[1].Name $enums[2].Name 'last enum moved'

    $after = Get-FileFacts $configPath
    Assert-StyleKept $before $after 'meta-compile byName'
    $delta = Get-LineDelta $before $after
    Assert-Equal 0 $delta.Removed.Count "registration removed lines: $($delta.Removed -join ' | ')"
    Assert-Equal 1 $delta.Added.Count "registration must add exactly one line, added: $($delta.Added -join ' | ')"
}

Register-Case 'meta-compile: NEW_OBJECT_POSITION=end is the backward-compatible default' {
    param($Work)
    Copy-Fixture 'config-dump' $Work "`n"
    Write-DevEnv $Work "NEW_OBJECT_POSITION=end`r`n"
    $configPath = Join-Path $Work 'Configuration.xml'
    $newEnum = (Read-JsonFixture 'meta-compile\new-enum.json').name

    Copy-Item (Join-Path $FixturesDir 'meta-compile\new-enum.json') (Join-Path $Work 'new-enum.json')
    $run = Invoke-Tool $MetaCompile @('-JsonPath', (Join-Path $Work 'new-enum.json'), '-OutputDir', $Work) $Work
    Assert-Equal 0 $run.ExitCode "meta-compile exit code (stderr: $($run.StdErr))"

    $enums = @(Get-ChildObjectEntries $configPath | Where-Object { $_.Tag -eq 'Enum' })
    Assert-Equal $newEnum $enums[2].Name 'explicit end must behave like the default'
}

Register-Case 'meta-compile: an existing object is refused without -Force and keeps its uuid' {
    param($Work)
    Copy-Fixture 'config-dump' $Work "`n"
    $configPath = Join-Path $Work 'Configuration.xml'
    Copy-Item (Join-Path $FixturesDir 'meta-compile\new-enum.json') (Join-Path $Work 'new-enum.json')
    $first = Invoke-Tool $MetaCompile @('-JsonPath', (Join-Path $Work 'new-enum.json'), '-OutputDir', $Work) $Work
    Assert-Equal 0 $first.ExitCode "first meta-compile exit code (stderr: $($first.StdErr))"
    $objXml = @(Get-ChildItem -LiteralPath (Join-Path $Work 'Enums') -Filter '*.xml' |
        Sort-Object LastWriteTimeUtc -Descending)[0].FullName
    $objBefore = [System.IO.File]::ReadAllBytes($objXml)
    $configBefore = Get-FileFacts $configPath

    # Upstream only warns here; a recompile would give the object a new uuid and cut the link
    # to the infobase object, so the local tool refuses before it writes anything.
    $second = Invoke-Tool $MetaCompile @('-JsonPath', (Join-Path $Work 'new-enum.json'), '-OutputDir', $Work) $Work
    Assert-Equal 1 $second.ExitCode "an existing object was recompiled without -Force (stdout: $($second.StdOut))"
    Assert-True ($second.StdErr -match 'already exists' -and $second.StdErr -match '-Force' -and $second.StdErr -match 'meta-edit') "refusal does not explain itself: $($second.StdErr)"
    Assert-Equal ([System.Convert]::ToBase64String($objBefore)) ([System.Convert]::ToBase64String([System.IO.File]::ReadAllBytes($objXml))) 'refused compile still rewrote the object file'
    Assert-Equal $configBefore.Text (Get-FileFacts $configPath).Text 'refused compile still edited Configuration.xml'

    $forced = Invoke-Tool $MetaCompile @('-JsonPath', (Join-Path $Work 'new-enum.json'), '-OutputDir', $Work, '-Force') $Work
    Assert-Equal 0 $forced.ExitCode "-Force did not replace the object (stderr: $($forced.StdErr))"
    $uuidRx = [regex]'<Enum uuid="([^"]+)"'
    $oldUuid = $uuidRx.Match([System.Text.Encoding]::UTF8.GetString($objBefore)).Groups[1].Value
    $newUuid = $uuidRx.Match((Get-FileFacts $objXml).Text).Groups[1].Value
    Assert-True ($oldUuid -and $newUuid -and $oldUuid -ne $newUuid) "-Force is expected to replace the object (uuid $oldUuid -> $newUuid)"
}

Register-Case 'meta-compile: a Constant without valueType is a String, not of type Constant' {
    param($Work)
    Copy-Fixture 'config-dump' $Work "`n"
    $jsonPath = Join-Path $Work 'const.json'
    [System.IO.File]::WriteAllText($jsonPath, '{ "type": "Constant", "name": "RegrConst" }', (New-Object System.Text.UTF8Encoding($false)))
    $run = Invoke-Tool $MetaCompile @('-JsonPath', $jsonPath, '-OutputDir', $Work) $Work
    Assert-Equal 0 $run.ExitCode "meta-compile exit code (stderr: $($run.StdErr))"
    $text = (Get-FileFacts (Join-Path $Work 'Constants\RegrConst.xml')).Text
    Assert-True ($text -notmatch '<v8:Type>Constant</v8:Type>') 'the object kind leaked into the value type (platform: unknown type name - Constant)'
    Assert-True ($text -match '<v8:Type>xs:string</v8:Type>') 'a Constant without valueType must default to String'
}

Register-Case 'meta-compile: an unknown type name is refused before anything is written' {
    param($Work)
    Copy-Fixture 'config-dump' $Work "`n"
    $configPath = Join-Path $Work 'Configuration.xml'
    $configBefore = Get-FileFacts $configPath
    $utf8 = New-Object System.Text.UTF8Encoding($false)

    # A typo used to reach the XML verbatim; the platform then refused the whole configuration.
    $typoJson = Join-Path $Work 'typo.json'
    [System.IO.File]::WriteAllText($typoJson, '{ "type": "Catalog", "name": "RegrTypo", "attributes": [ "Amount: Nubmer(15,2)" ] }', $utf8)
    $typo = Invoke-Tool $MetaCompile @('-JsonPath', $typoJson, '-OutputDir', $Work) $Work
    Assert-True ($typo.ExitCode -ne 0) "an unknown type name was accepted (stdout: $($typo.StdOut))"
    Assert-True ($typo.StdErr -match 'Nubmer\(15,2\)') "the refusal does not name the type: $($typo.StdErr)"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $Work 'Catalogs\RegrTypo.xml'))) 'the object file was written with an unknown type'
    Assert-Equal $configBefore.Text (Get-FileFacts $configPath).Text 'a refused compile still registered the object'

    # A DBMS spelling is understood, not written verbatim: varchar(150) is String(150).
    $dbmsJson = Join-Path $Work 'dbms.json'
    [System.IO.File]::WriteAllText($dbmsJson, '{ "type": "Catalog", "name": "RegrDbms", "attributes": [ "Code1C: varchar(150)" ] }', $utf8)
    $dbms = Invoke-Tool $MetaCompile @('-JsonPath', $dbmsJson, '-OutputDir', $Work) $Work
    Assert-Equal 0 $dbms.ExitCode "meta-compile exit code (stderr: $($dbms.StdErr))"
    $text = (Get-FileFacts (Join-Path $Work 'Catalogs\RegrDbms.xml')).Text
    Assert-True ($text -notmatch 'varchar') 'a DBMS type name reached the XML verbatim'
    Assert-True ($text -match '(?s)<v8:Type>xs:string</v8:Type>\s*<v8:StringQualifiers>\s*<v8:Length>150</v8:Length>') 'varchar(150) must become String(150)'
}

Register-Case 'cf-edit add-childObject: default position appends after the last object of the type' {
    param($Work)
    Copy-Fixture 'config-dump' $Work "`n"
    $configPath = Join-Path $Work 'Configuration.xml'
    $newEnum = (Read-JsonFixture 'meta-compile\new-enum.json').name
    # add-childObject only registers an object whose file exists.
    New-Item -ItemType Directory -Path (Join-Path $Work 'Enums') -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $Work "Enums\$newEnum.xml"), '<MetaDataObject/>', (New-Object System.Text.UTF8Encoding($true)))

    $run = Invoke-Tool (Join-Path $ToolsDir '1c-cf-manage\scripts\cf-edit.ps1') @('-ConfigPath', $configPath, '-Operation', 'add-childObject', '-Value', "Enum.$newEnum", '-NoValidate') $Work
    Assert-Equal 0 $run.ExitCode "cf-edit exit code (stderr: $($run.StdErr))"

    $enums = @(Get-ChildObjectEntries $configPath | Where-Object { $_.Tag -eq 'Enum' })
    Assert-Equal 3 $enums.Count 'enum entry count'
    Assert-Equal $newEnum $enums[2].Name 'default position must append after the last Enum, as Configurator does'
}

Register-Case 'cf-edit add-childObject: NEW_OBJECT_POSITION=byName inserts inside the type group' {
    param($Work)
    Copy-Fixture 'config-dump' $Work "`n"
    Write-DevEnv $Work "NEW_OBJECT_POSITION=byName`r`n"
    $configPath = Join-Path $Work 'Configuration.xml'
    $newEnum = (Read-JsonFixture 'meta-compile\new-enum.json').name
    New-Item -ItemType Directory -Path (Join-Path $Work 'Enums') -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $Work "Enums\$newEnum.xml"), '<MetaDataObject/>', (New-Object System.Text.UTF8Encoding($true)))

    $run = Invoke-Tool (Join-Path $ToolsDir '1c-cf-manage\scripts\cf-edit.ps1') @('-ConfigPath', $configPath, '-Operation', 'add-childObject', '-Value', "Enum.$newEnum", '-NoValidate') $Work
    Assert-Equal 0 $run.ExitCode "cf-edit exit code (stderr: $($run.StdErr))"

    $enums = @(Get-ChildObjectEntries $configPath | Where-Object { $_.Tag -eq 'Enum' })
    Assert-Equal 3 $enums.Count 'enum entry count'
    Assert-Equal $newEnum $enums[1].Name 'byName must place the new enum between the two existing ones'
}

Register-Case 'meta-compile: an invalid .dev.env value resolves to end, not to the fallback' {
    param($Work)
    Copy-Fixture 'config-dump' $Work "`n"
    # A typo in .dev.env must not hand the decision to .v8-project.json: the documented
    # contract is that .dev.env is authoritative and an unrecognized value means `end`.
    Write-DevEnv $Work "NEW_OBJECT_POSITION=by-name`r`n"
    [System.IO.File]::WriteAllText((Join-Path $Work '.v8-project.json'), '{ "newObjectPosition": "byName" }', (New-Object System.Text.UTF8Encoding($false)))
    $configPath = Join-Path $Work 'Configuration.xml'
    $newEnum = (Read-JsonFixture 'meta-compile\new-enum.json').name

    Copy-Item (Join-Path $FixturesDir 'meta-compile\new-enum.json') (Join-Path $Work 'new-enum.json')
    $run = Invoke-Tool $MetaCompile @('-JsonPath', (Join-Path $Work 'new-enum.json'), '-OutputDir', $Work) $Work
    Assert-Equal 0 $run.ExitCode "meta-compile exit code (stderr: $($run.StdErr))"

    $enums = @(Get-ChildObjectEntries $configPath | Where-Object { $_.Tag -eq 'Enum' })
    Assert-Equal 3 $enums.Count 'enum entry count'
    Assert-Equal $newEnum $enums[2].Name 'invalid .dev.env value must fall back to end, not to .v8-project.json byName'
}

Register-Case 'meta-compile: a missing .dev.env key still honours the .v8-project.json fallback' {
    param($Work)
    Copy-Fixture 'config-dump' $Work "`n"
    # Key absent entirely (not merely invalid): the vendored upstream registry stays in force.
    Write-DevEnv $Work "SUPPORT_GUARD=`r`n"
    [System.IO.File]::WriteAllText((Join-Path $Work '.v8-project.json'), '{ "newObjectPosition": "byName" }', (New-Object System.Text.UTF8Encoding($false)))
    $configPath = Join-Path $Work 'Configuration.xml'
    $newEnum = (Read-JsonFixture 'meta-compile\new-enum.json').name

    Copy-Item (Join-Path $FixturesDir 'meta-compile\new-enum.json') (Join-Path $Work 'new-enum.json')
    $run = Invoke-Tool $MetaCompile @('-JsonPath', (Join-Path $Work 'new-enum.json'), '-OutputDir', $Work) $Work
    Assert-Equal 0 $run.ExitCode "meta-compile exit code (stderr: $($run.StdErr))"

    $enums = @(Get-ChildObjectEntries $configPath | Where-Object { $_.Tag -eq 'Enum' })
    Assert-Equal $newEnum $enums[1].Name 'missing .dev.env key must leave the .v8-project.json fallback in charge'
}

Register-Case 'meta-compile: a brand-new type group lands in canonical type order' {
    param($Work)
    Copy-Fixture 'config-dump' $Work "`n"
    $configPath = Join-Path $Work 'Configuration.xml'
    $before = Get-FileFacts $configPath

    Copy-Item (Join-Path $FixturesDir 'meta-compile\new-report.json') (Join-Path $Work 'new-report.json')
    $run = Invoke-Tool $MetaCompile @('-JsonPath', (Join-Path $Work 'new-report.json'), '-OutputDir', $Work) $Work
    Assert-Equal 0 $run.ExitCode "meta-compile exit code (stderr: $($run.StdErr))"

    # Canonical order of kinds: ... Catalog, ... Enum, Report, ... AccumulationRegister.
    # Appending to the end of the block would have put Report after AccumulationRegister.
    $tags = @(Get-ChildObjectEntries $configPath | ForEach-Object { $_.Tag })
    Assert-Equal 'Language Catalog Enum Enum Report AccumulationRegister' ($tags -join ' ') 'kind order in ChildObjects'

    $after = Get-FileFacts $configPath
    Assert-StyleKept $before $after 'meta-compile new type group'
    $delta = Get-LineDelta $before $after
    Assert-Equal 0 $delta.Removed.Count "registration removed lines: $($delta.Removed -join ' | ')"
    Assert-Equal 1 $delta.Added.Count "registration must add exactly one line, added: $($delta.Added -join ' | ')"
}

# Writes a definition JSON next to the fixture and compiles it; returns the tool run.
function Invoke-MetaCompileJson([string]$Work, [string]$Json, [string]$FileName = 'def.json', [string[]]$Extra = @()) {
    [System.IO.File]::WriteAllText((Join-Path $Work $FileName), $Json, (New-Object System.Text.UTF8Encoding($false)))
    return (Invoke-Tool $MetaCompile (@('-JsonPath', (Join-Path $Work $FileName), '-OutputDir', $Work) + $Extra) $Work)
}

Register-Case 'meta-compile: modules=false skips the empty object / manager module stubs, default keeps them' {
    param($Work)
    Copy-Fixture 'config-dump' $Work "`n"
    $run = Invoke-MetaCompileJson $Work '{"type":"Report","name":"NoCodeReport","modules":false}' 'no-modules.json'
    Assert-Equal 0 $run.ExitCode "meta-compile modules=false (stderr: $($run.StdErr))"
    Assert-True (Test-Path -LiteralPath (Join-Path $Work 'Reports\NoCodeReport.xml')) 'the report XML was not written'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $Work 'Reports\NoCodeReport\Ext\ObjectModule.bsl'))) 'ObjectModule.bsl was created despite modules=false'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $Work 'Reports\NoCodeReport\Ext\ManagerModule.bsl'))) 'ManagerModule.bsl was created despite modules=false'

    $run = Invoke-MetaCompileJson $Work '{"type":"Report","name":"CodeReport"}' 'with-modules.json'
    Assert-Equal 0 $run.ExitCode "meta-compile default modules (stderr: $($run.StdErr))"
    Assert-True (Test-Path -LiteralPath (Join-Path $Work 'Reports\CodeReport\Ext\ObjectModule.bsl')) 'default: ObjectModule.bsl is missing'
    Assert-True (Test-Path -LiteralPath (Join-Path $Work 'Reports\CodeReport\Ext\ManagerModule.bsl')) 'default: ManagerModule.bsl is missing'

    # modules=false never touches the module of a common module: there the module is the object's content.
    $run = Invoke-MetaCompileJson $Work '{"type":"CommonModule","name":"NoStubModule","modules":false}' 'common-module.json'
    Assert-Equal 0 $run.ExitCode "meta-compile CommonModule modules=false (stderr: $($run.StdErr))"
    Assert-True (Test-Path -LiteralPath (Join-Path $Work 'CommonModules\NoStubModule\Ext\Module.bsl')) 'CommonModule Module.bsl must stay'

    $run = Invoke-MetaCompileJson $Work '{"type":"Report","name":"BadFlag","modules":"maybe"}' 'bad-flag.json'
    Assert-True ($run.ExitCode -ne 0) 'a non-boolean modules value was accepted'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $Work 'Reports\BadFlag.xml'))) 'a refused definition wrote the report'
}

Register-Case 'meta-compile: ScheduledJob schedule writes Ext/Schedule.xml in the Designer shape' {
    param($Work)
    Copy-Fixture 'config-dump' $Work "`n"
    $json = '{"type":"ScheduledJob","name":"TestJob","methodName":"TestModule.Run","schedule":{"beginTime":"08:15","weekDays":[1,2,3,4,5],"repeatPeriodInDay":600}}'
    $run = Invoke-MetaCompileJson $Work $json 'job.json'
    Assert-Equal 0 $run.ExitCode "meta-compile ScheduledJob (stderr: $($run.StdErr))"
    $sched = Join-Path $Work 'ScheduledJobs\TestJob\Ext\Schedule.xml'
    Assert-True (Test-Path -LiteralPath $sched) 'Ext/Schedule.xml was not written'
    $facts = Get-FileFacts $sched
    Assert-True $facts.Bom 'Schedule.xml has no UTF-8 BOM'
    Assert-Equal 0 $facts.LoneLf 'Schedule.xml must use CRLF only'
    Assert-True ($facts.Crlf -gt 0) 'Schedule.xml has no CRLF'
    $doc = New-Object System.Xml.XmlDocument
    $doc.LoadXml($facts.Text)
    $root = $doc.DocumentElement
    Assert-Equal 'JobSchedule' $root.LocalName 'root element'
    Assert-Equal '2.17' $root.GetAttribute('version') 'version follows the configuration format'
    $node = $root.FirstChild
    while ($node -and $node.NodeType -ne 'Element') { $node = $node.NextSibling }
    Assert-Equal 'Schedule' $node.LocalName 'child element'
    Assert-Equal '08:15:00' $node.GetAttribute('BeginTime') 'BeginTime'
    Assert-Equal '00:00:00' $node.GetAttribute('EndTime') 'EndTime'
    Assert-Equal '600' $node.GetAttribute('RepeatPeriodInDay') 'RepeatPeriodInDay'
    Assert-Equal '0' $node.GetAttribute('RepeatPause') 'RepeatPause'
    Assert-Equal '0001-01-01' $node.GetAttribute('BeginDate') 'BeginDate'
    Assert-Equal '1' $node.GetAttribute('WeeksPeriod') 'WeeksPeriod'
    Assert-Equal '1' $node.GetAttribute('DaysRepeatPeriod') 'DaysRepeatPeriod'
    Assert-Equal '1 2 3 4 5' ($node.SelectSingleNode("*[local-name()='WeekDays']").InnerText) 'WeekDays'
    Assert-Equal '1 2 3 4 5 6 7 8 9 10 11 12' ($node.SelectSingleNode("*[local-name()='Months']").InnerText) 'Months'
    Assert-True ($facts.Text -match '\t<Schedule BeginDate="0001-01-01" EndDate="0001-01-01" BeginTime="08:15:00" EndTime="00:00:00" CompletionTime="00:00:00" CompletionInterval="0" RepeatPeriodInDay="600" RepeatPause="0" WeekDayInMonth="0" DayInMonth="0" WeeksPeriod="1" DaysRepeatPeriod="1">') 'attribute order of <Schedule> differs from Designer'
}

Register-Case 'meta-compile: ScheduledJob without schedule writes no Schedule.xml' {
    param($Work)
    Copy-Fixture 'config-dump' $Work "`n"
    $run = Invoke-MetaCompileJson $Work '{"type":"ScheduledJob","name":"PlainJob","methodName":"TestModule.Run"}' 'plain-job.json'
    Assert-Equal 0 $run.ExitCode "meta-compile ScheduledJob (stderr: $($run.StdErr))"
    Assert-True (Test-Path -LiteralPath (Join-Path $Work 'ScheduledJobs\PlainJob.xml')) 'the job XML was not written'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $Work 'ScheduledJobs\PlainJob'))) 'a Schedule directory appeared without a schedule key'
}

Register-Case 'meta-compile: an invalid ScheduledJob schedule is refused before anything is written' {
    param($Work)
    Copy-Fixture 'config-dump' $Work "`n"
    $configBefore = (Get-FileHash -LiteralPath (Join-Path $Work 'Configuration.xml') -Algorithm SHA256).Hash
    $bad = @(
        @{ Name = 'BadDay';  Json = '{"type":"ScheduledJob","name":"BadDay","schedule":{"weekDays":[8]}}';          Pattern = 'weekDays' },
        @{ Name = 'BadKey';  Json = '{"type":"ScheduledJob","name":"BadKey","schedule":{"beginTim":"08:15"}}';       Pattern = "unknown key 'beginTim'" },
        @{ Name = 'BadTime'; Json = '{"type":"ScheduledJob","name":"BadTime","schedule":{"beginTime":"25:00"}}';     Pattern = 'beginTime' },
        @{ Name = 'BadDate'; Json = '{"type":"ScheduledJob","name":"BadDate","schedule":{"beginDate":"2026-13-01"}}'; Pattern = 'beginDate' }
    )
    foreach ($case in $bad) {
        $run = Invoke-MetaCompileJson $Work $case.Json "$($case.Name).json"
        Assert-True ($run.ExitCode -ne 0) "$($case.Name): an invalid schedule was accepted"
        Assert-True ("$($run.StdErr)" -match [regex]::Escape($case.Pattern)) "$($case.Name): no clear message: $($run.StdErr)"
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $Work "ScheduledJobs\$($case.Name).xml"))) "$($case.Name): the job XML was written"
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $Work "ScheduledJobs\$($case.Name)"))) "$($case.Name): the job directory was created"
    }
    Assert-Equal $configBefore (Get-FileHash -LiteralPath (Join-Path $Work 'Configuration.xml') -Algorithm SHA256).Hash 'Configuration.xml changed although every definition was refused'
}

Register-Case 'meta-compile: re-registering the same object is a no-op' {
    param($Work)
    Copy-Fixture 'config-dump' $Work "`n"
    Write-DevEnv $Work "NEW_OBJECT_POSITION=byName`r`n"
    $configPath = Join-Path $Work 'Configuration.xml'
    $newEnum = (Read-JsonFixture 'meta-compile\new-enum.json').name
    Copy-Item (Join-Path $FixturesDir 'meta-compile\new-enum.json') (Join-Path $Work 'new-enum.json')

    $first = Invoke-Tool $MetaCompile @('-JsonPath', (Join-Path $Work 'new-enum.json'), '-OutputDir', $Work) $Work
    Assert-Equal 0 $first.ExitCode "first meta-compile exit code (stderr: $($first.StdErr))"
    $afterFirst = Get-FileFacts $configPath

    # A second compile of an existing object is refused without -Force (see the next case);
    # with -Force the object file is replaced, but the registration stays a no-op.
    $second = Invoke-Tool $MetaCompile @('-JsonPath', (Join-Path $Work 'new-enum.json'), '-OutputDir', $Work, '-Force') $Work
    Assert-Equal 0 $second.ExitCode "second meta-compile -Force exit code (stderr: $($second.StdErr))"
    $afterSecond = Get-FileFacts $configPath

    $hits = @(Get-ChildObjectEntries $configPath | Where-Object { $_.Name -eq $newEnum })
    Assert-Equal 1 $hits.Count 'object registered twice'
    Assert-Equal $afterFirst.Text $afterSecond.Text 'second run rewrote Configuration.xml'
}

# ------------------------------------------------- downstream support guard

Register-Case 'support guard: meta-edit still refuses a locked vendor object' {
    param($Work)
    Copy-Fixture 'on-support' $Work "`n"
    $target = Join-Path $Work 'Catalogs\Locked.xml'
    $before = [System.IO.File]::ReadAllBytes($target)

    $run = Invoke-Tool $MetaEdit @('-ObjectPath', $target, '-Operation', 'add-attribute', '-Value', 'RegrFlag: Boolean', '-NoValidate') $Work
    Assert-True ($run.ExitCode -ne 0) 'guard let a locked object through'
    Assert-True ($run.StdErr -match 'support-guard') "stderr does not name the guard: $($run.StdErr)"
    Assert-Equal ([System.Convert]::ToBase64String($before)) ([System.Convert]::ToBase64String([System.IO.File]::ReadAllBytes($target))) 'refused edit still touched the file'
}

Register-Case 'support guard: .dev.env SUPPORT_GUARD=off still wins over the default' {
    param($Work)
    Copy-Fixture 'on-support' $Work "`n"
    Write-DevEnv $Work "SUPPORT_GUARD=off`r`n"
    $target = Join-Path $Work 'Catalogs\Locked.xml'

    $run = Invoke-Tool $MetaEdit @('-ObjectPath', $target, '-Operation', 'add-attribute', '-Value', 'RegrFlag: Boolean', '-NoValidate') $Work
    Assert-Equal 0 $run.ExitCode "guard did not honour SUPPORT_GUARD=off (stderr: $($run.StdErr))"
    Assert-True ((Get-FileFacts $target).Text -match '<Name>RegrFlag</Name>') 'edit was not applied with the guard off'
}

Register-Case 'support guard: support removed completely (tiny bin) allows; an unreadable bin stays fail-closed' {
    param($Work)
    Copy-Fixture 'on-support' $Work "`n"
    $bin = Join-Path $Work 'Ext\ParentConfigurations.bin'
    $target = Join-Path $Work 'Catalogs\Locked.xml'
    # The empty container a configuration keeps once vendor support was removed completely.
    [System.IO.File]::WriteAllBytes($bin, ([byte[]](0xEF, 0xBB, 0xBF) + [System.Text.Encoding]::ASCII.GetBytes('{6,0,0,0}')))
    $run = Invoke-Tool $MetaEdit @('-ObjectPath', $target, '-Operation', 'add-attribute', '-Value', 'RegrFlag: Boolean', '-NoValidate') $Work
    Assert-Equal 0 $run.ExitCode "support removed completely was refused (stderr: $($run.StdErr))"
    Assert-True ((Get-FileFacts $target).Text -match '<Name>RegrFlag</Name>') 'edit was not applied once support was removed'

    $before = [System.IO.File]::ReadAllBytes($target)
    [System.IO.File]::WriteAllText($bin, ('{7,0,1,' + ('x' * 64) + '}'))
    $run = Invoke-Tool $MetaEdit @('-ObjectPath', $target, '-Operation', 'add-attribute', '-Value', 'RegrFlag2: Boolean', '-NoValidate') $Work
    Assert-True ($run.ExitCode -ne 0) 'an unparseable support state let the edit through'
    Assert-True ($run.StdErr -match 'ParentConfigurations\.bin') "the refusal does not name the state file: $($run.StdErr)"
    Assert-Equal ([System.Convert]::ToBase64String($before)) ([System.Convert]::ToBase64String([System.IO.File]::ReadAllBytes($target))) 'refused edit still touched the file'
}

Register-Case 'support guard: meta-compile still refuses to write into a locked dump' {
    param($Work)
    Copy-Fixture 'on-support' $Work "`n"
    Copy-Item (Join-Path $FixturesDir 'meta-compile\new-enum.json') (Join-Path $Work 'new-enum.json')
    $configPath = Join-Path $Work 'Configuration.xml'
    $before = Get-FileFacts $configPath

    $run = Invoke-Tool $MetaCompile @('-JsonPath', (Join-Path $Work 'new-enum.json'), '-OutputDir', $Work) $Work
    Assert-True ($run.ExitCode -ne 0) 'guard let a compile into a locked dump through'
    Assert-True ($run.StdErr -match 'support-guard') "stderr does not name the guard: $($run.StdErr)"
    Assert-Equal $before.Text (Get-FileFacts $configPath).Text 'refused compile still edited Configuration.xml'
}


# ---------------------------------------------------------------- E. remove-form / add-form / descriptor safety

Register-Case 'meta-edit: every accepted spelling of add-form is refused before any mutation' {
    param($Work)
    # The gate matched the literal key 'add' while the dispatcher under it goes
    # through Resolve-OperationKey, so a definition written with the Cyrillic alias
    # walked past it and wrote the inline FormType=Ordinary descriptor the gate
    # exists to prevent. This file is pure ASCII, so the alias is built from code
    # points - it is not exotic input, it is what meta-edit documents.
    $dobavit = -join @(0x0434, 0x043E, 0x0431, 0x0430, 0x0432, 0x0438, 0x0442, 0x044C | ForEach-Object { [char]$_ })
    $formy   = -join @(0x0444, 0x043E, 0x0440, 0x043C, 0x044B | ForEach-Object { [char]$_ })
    $spellings = @(
        @{ Op = 'add';    Child = 'forms' },
        @{ Op = 'Add';    Child = 'forms' },
        @{ Op = 'ADD';    Child = 'Forms' },
        @{ Op = $dobavit; Child = 'forms' },
        @{ Op = $dobavit; Child = $formy }
    )
    $index = 0
    foreach ($spelling in $spellings) {
        $index++
        $dump = Join-Path $Work "alias$index"
        Copy-Fixture 'config-dump' $dump "`n"
        $target = Join-Path $dump 'Catalogs\TestCatalog.xml'
        $definition = Join-Path $dump 'definition.json'
        $json = '{"' + $spelling.Op + '":{"' + $spelling.Child + '":["ReviewForm"]}}'
        [System.IO.File]::WriteAllText($definition, $json, (New-Object System.Text.UTF8Encoding($false)))
        $before = Get-TreeSnapshot $dump

        $run = Invoke-Tool $MetaEdit @('-ObjectPath', $target, '-DefinitionFile', $definition) $dump
        Assert-Equal 2 $run.ExitCode "spelling #$index was not refused (stdout: $($run.StdOut) stderr: $($run.StdErr))"
        Assert-TreeIdentical $before (Get-TreeSnapshot $dump) "refused spelling #$index"
        Assert-True ($run.StdErr -match 'form-add') "spelling #$index : the refusal does not point at form-add"
    }

    # A mixed definition is refused as a whole: the unrelated half must not be
    # applied on the way to discovering the add-form half.
    $dump = Join-Path $Work 'alias-mixed'
    Copy-Fixture 'config-dump' $dump "`n"
    $target = Join-Path $dump 'Catalogs\TestCatalog.xml'
    $definition = Join-Path $dump 'definition.json'
    $json = '{"modify":{"properties":{"Comment":"regression"}},"' + $dobavit + '":{"forms":["ReviewForm"]}}'
    [System.IO.File]::WriteAllText($definition, $json, (New-Object System.Text.UTF8Encoding($false)))
    $before = Get-TreeSnapshot $dump

    $run = Invoke-Tool $MetaEdit @('-ObjectPath', $target, '-DefinitionFile', $definition) $dump
    Assert-Equal 2 $run.ExitCode "a mixed definition was not refused (stdout: $($run.StdOut))"
    Assert-TreeIdentical $before (Get-TreeSnapshot $dump) 'mixed definition applied its other half'
}

Register-Case 'form-add: an ampersand in -Synonym produces a parseable descriptor' {
    param($Work)
    # An ordinary user-facing synonym, not an attack. It was interpolated into the
    # descriptor here-string verbatim, so form-add exited 0 having written a file no
    # XML parser accepts - and meta-validate passed the object, because it only
    # checked that the descriptor path existed.
    Copy-Fixture 'config-dump' $Work "`n"
    $target = Join-Path $Work 'Catalogs\TestCatalog.xml'
    $synonym = 'A & B'

    $run = Invoke-Tool $FormAdd @('-ObjectPath', $target, '-FormName', 'ReviewForm', '-Synonym', $synonym) $Work
    Assert-Equal 0 $run.ExitCode "form-add refused an ordinary synonym (stderr: $($run.StdErr))"

    $descriptor = Join-Path $Work 'Catalogs\TestCatalog\Forms\ReviewForm.xml'
    $doc = New-Object System.Xml.XmlDocument
    try { $doc.Load($descriptor) } catch { Fail "the descriptor does not parse as XML: $($_.Exception.Message)" }
    $nameNode = $doc.SelectSingleNode("//*[local-name()='Form']/*[local-name()='Properties']/*[local-name()='Name']")
    Assert-True ($null -ne $nameNode) 'the descriptor has no Form/Properties/Name'
    Assert-Equal 'ReviewForm' $nameNode.InnerText 'descriptor Name'
    $contentNode = $doc.SelectSingleNode("//*[local-name()='Synonym']//*[local-name()='content']")
    Assert-True ($null -ne $contentNode) 'the descriptor has no Synonym content'
    Assert-Equal $synonym $contentNode.InnerText 'the synonym did not survive escaping intact'

    $check = Invoke-Tool $MetaValidate @('-ObjectPath', $target) $Work
    Assert-Equal 0 $check.ExitCode "meta-validate rejected a correctly escaped scaffold: $($check.StdOut)$($check.StdErr)"
}

Register-Case 'meta-validate: a malformed or mismatched form descriptor is rejected' {
    param($Work)
    # Three layers, because a validator that rejected everything would satisfy the
    # negative half on its own: an untouched scaffold still passes, an unparseable
    # descriptor is 6c, and one that parses but describes another form is 6d.
    Copy-Fixture 'config-dump' $Work "`n"
    $target = Join-Path $Work 'Catalogs\TestCatalog.xml'
    $run = Invoke-Tool $FormAdd @('-ObjectPath', $target, '-FormName', 'ReviewForm') $Work
    Assert-Equal 0 $run.ExitCode "form-add exit code (stderr: $($run.StdErr))"

    $ok = Invoke-Tool $MetaValidate @('-ObjectPath', $target) $Work
    Assert-Equal 0 $ok.ExitCode "a valid scaffold was rejected: $($ok.StdOut)$($ok.StdErr)"

    $descriptor = Join-Path $Work 'Catalogs\TestCatalog\Forms\ReviewForm.xml'
    $original = (Get-FileFacts $descriptor).Text
    $bom = New-Object System.Text.UTF8Encoding($true)

    $malformed = $original -replace '<Name>ReviewForm</Name>', "<Name>ReviewForm</Name>`n`t`t`t<Raw>A & B</Raw>"
    [System.IO.File]::WriteAllText($descriptor, $malformed, $bom)
    $broken = Invoke-Tool $MetaValidate @('-ObjectPath', $target) $Work
    $combined = "$($broken.StdOut)$($broken.StdErr)"
    Assert-True ($broken.ExitCode -ne 0) "an unparseable descriptor was accepted: $combined"
    Assert-True ($combined -match '6c\.') "no 6c diagnostic: $combined"

    $mismatched = $original -replace '<Name>ReviewForm</Name>', '<Name>OtherForm</Name>'
    [System.IO.File]::WriteAllText($descriptor, $mismatched, $bom)
    $wrong = Invoke-Tool $MetaValidate @('-ObjectPath', $target) $Work
    $combined = "$($wrong.StdOut)$($wrong.StdErr)"
    Assert-True ($wrong.ExitCode -ne 0) "a descriptor for another form was accepted: $combined"
    Assert-True ($combined -match '6d\.') "no 6d diagnostic: $combined"
}

Register-Case 'remove-form: a failed publish whose restore also fails keeps the quarantine' {
    param($Work)
    # A real, native fault - no injection hook in a script that deletes files. The
    # root XML is held open with FileShare.Read: the backup copy still reads it, both
    # parking renames still succeed, and only the publish and the restore the
    # rollback then attempts hit a sharing violation.
    #
    # Discarding the quarantine used to be the oldest undo entry, so it ran *after*
    # that failed restore: the recovery directory the error message named had already
    # been deleted by the time the operator read about it.
    $src = Join-Path $Work 'src'
    Copy-Fixture 'epf-with-form' $src "`n"
    $rootXml    = Join-Path $src 'Obrabotka.xml'
    $quarantine = Join-Path $src '.remove-form-quarantine'
    $originalRoot = (Get-FileHash -LiteralPath $rootXml -Algorithm SHA256).Hash

    $lock = [System.IO.File]::Open($rootXml, [System.IO.FileMode]::Open,
        [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
    try {
        $run = Invoke-Tool $RemoveForm @('-ObjectName', 'Obrabotka', '-FormName', 'MainForm',
            '-SrcDir', $src, '-Force') $src
    } finally {
        $lock.Close()
        $lock.Dispose()
    }

    Assert-True ($run.ExitCode -ne 0) "a failed publish reported success (stdout: $($run.StdOut))"
    Assert-True (Test-Path -LiteralPath $quarantine) "the quarantine was deleted although the root restore had failed: $($run.StdErr)"

    $backup = Join-Path $quarantine 'root-backup.xml'
    Assert-True (Test-Path -LiteralPath $backup) 'the kept quarantine has no root backup in it'
    Assert-Equal $originalRoot (Get-FileHash -LiteralPath $backup -Algorithm SHA256).Hash 'the kept backup is not the original root bytes'
    Assert-True ($run.StdErr -match [regex]::Escape($backup)) "the recovery path does not name the kept backup: $($run.StdErr)"
    Assert-True ($run.StdErr -match [regex]::Escape($rootXml)) "the recovery path does not say where the backup belongs: $($run.StdErr)"

    # The two parked payloads were put back, so the form itself is intact.
    Assert-True (Test-Path -LiteralPath (Join-Path $src 'Obrabotka\Forms\MainForm.xml')) 'the descriptor was not put back'
    Assert-True (Test-Path -LiteralPath (Join-Path $src 'Obrabotka\Forms\MainForm\Ext\Form.xml')) 'the form directory was not put back'
    Assert-Equal $originalRoot (Get-FileHash -LiteralPath $rootXml -Algorithm SHA256).Hash 'the root XML changed although the publish failed'
} -SkipReason $WindowsOnlyReason

Register-Case 'remove-form: injected publish and restore failures keep recovery bytes' {
    param($Work)
    # Test-only cmdlet shadows: the production script and its rollback are unchanged.
    # Unlike FileShare.Read, these two faults are deterministic on both hosts.
    $src = Join-Path $Work 'src'
    Copy-Fixture 'epf-with-form' $src
    $before = Get-TreeSnapshot (Join-Path $src 'Obrabotka')
    $rootXml = Join-Path $src 'Obrabotka.xml'
    $originalRoot = (Get-FileHash -LiteralPath $rootXml -Algorithm SHA256).Hash
    $driver = Join-Path $Work 'fault-driver.ps1'
    [IO.File]::WriteAllText($driver, @'
param([string]$Tool, [string]$SrcDir)
$ErrorActionPreference = 'Stop'
function Move-Item {
    param($LiteralPath, $Destination, [switch]$Force)
    if ((Split-Path $LiteralPath -Leaf) -eq 'root-new.xml') {
        throw 'TEST_PUBLISH_FAILURE'
    }
    Microsoft.PowerShell.Management\Move-Item @PSBoundParameters
}
function Copy-Item {
    param($LiteralPath, $Destination, [switch]$Force)
    if ((Split-Path $LiteralPath -Leaf) -eq 'root-backup.xml') {
        throw 'TEST_RESTORE_FAILURE'
    }
    Microsoft.PowerShell.Management\Copy-Item @PSBoundParameters
}
& $Tool -ObjectName Obrabotka -FormName MainForm -SrcDir $SrcDir -Force
exit $LASTEXITCODE
'@)
    $run = Invoke-Tool $driver @('-Tool', $RemoveForm, '-SrcDir', $src) $Work
    Assert-Equal 1 $run.ExitCode "injected rollback failure: $($run.StdErr)"
    Assert-True ($run.StdErr -match 'TEST_PUBLISH_FAILURE' -and $run.StdErr -match 'TEST_RESTORE_FAILURE') `
        "both fault sites must be reached: $($run.StdErr)"
    $backup = Join-Path $src '.remove-form-quarantine/root-backup.xml'
    Assert-True (Test-Path -LiteralPath $backup) 'the failed restore lost its recovery backup'
    Assert-Equal $originalRoot (Get-FileHash -LiteralPath $backup -Algorithm SHA256).Hash 'recovery backup bytes'
    Assert-Equal $originalRoot (Get-FileHash -LiteralPath $rootXml -Algorithm SHA256).Hash 'unpublished root bytes'
    Assert-True ($run.StdErr -match [regex]::Escape($backup) -and $run.StdErr -match [regex]::Escape($rootXml)) `
        "recovery source and destination must be reported: $($run.StdErr)"
    Assert-TreeIdentical $before (Get-TreeSnapshot (Join-Path $src 'Obrabotka')) 'restored form payloads'
}

Register-Case 'remove-form: Windows directory lock keeps tree intact and reports locking process and PID' {
    param($Work)
    # 1) Persistent lock on Ext\Form.xml blocks directory rename -> rollback keeps original tree,
    #    stderr names Win32 code + exact locking PID + recovery guidance.
    $src = Join-Path $Work 'src-persist'
    Copy-Fixture 'epf-with-form' $src "`n"
    $before = Get-TreeSnapshot $src
    $lockTarget = Join-Path $src 'Obrabotka\Forms\MainForm\Ext\Form.xml'
    $ready = Join-Path $Work 'rf-ready.flag'
    $lockCode = "`$fs = [System.IO.File]::Open('$($lockTarget.Replace("'", "''"))', [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read); [System.IO.File]::WriteAllText('$($ready.Replace("'", "''"))', 'ok'); Start-Sleep -Seconds 30; `$fs.Dispose()"
    $enc = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($lockCode))
    $locker = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-EncodedCommand', $enc) -WindowStyle Hidden -PassThru
    try {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while (-not (Test-Path -LiteralPath $ready) -and $sw.ElapsedMilliseconds -lt 5000) { Start-Sleep -Milliseconds 30 }
        Assert-True (Test-Path -LiteralPath $ready) 'locker did not open Ext\Form.xml'
        $run = Invoke-Tool $RemoveForm @('-ObjectName', 'Obrabotka', '-FormName', 'MainForm', '-SrcDir', $src, '-Force') $src
        Assert-Equal 1 $run.ExitCode "locked directory must fail (stdout: $($run.StdOut))"
        Assert-True ($run.StdErr.Contains("PID $($locker.Id)")) "stderr missing locking PID $($locker.Id): $($run.StdErr)"
        Assert-True ($run.StdErr -match 'Win32=(5|32|33)') "stderr missing Win32 code: $($run.StdErr)"
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $src '.remove-form-quarantine'))) 'empty quarantine must be cleaned on rollback'
        Assert-TreeIdentical $before (Get-TreeSnapshot $src) 'tree after locked directory rename failure'
    } finally {
        if ($locker -and -not $locker.HasExited) { try { Stop-Process -Id $locker.Id -Force } catch {} }
    }

    # 2) Transient lock (400 ms) -> retry clears it and removal succeeds.
    $src2 = Join-Path $Work 'src-transient'
    Copy-Fixture 'epf-with-form' $src2 "`n"
    $lockTarget2 = Join-Path $src2 'Obrabotka\Forms\MainForm\Ext\Form.xml'
    $ready2 = Join-Path $Work 'rf-ready2.flag'
    $lockCode2 = "`$fs = [System.IO.File]::Open('$($lockTarget2.Replace("'", "''"))', [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read); [System.IO.File]::WriteAllText('$($ready2.Replace("'", "''"))', 'ok'); Start-Sleep -Milliseconds 400; `$fs.Dispose()"
    $enc2 = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($lockCode2))
    $locker2 = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-EncodedCommand', $enc2) -WindowStyle Hidden -PassThru
    try {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while (-not (Test-Path -LiteralPath $ready2) -and $sw.ElapsedMilliseconds -lt 5000) { Start-Sleep -Milliseconds 30 }
        Assert-True (Test-Path -LiteralPath $ready2) 'transient locker did not open Ext\Form.xml'
        $run2 = Invoke-Tool $RemoveForm @('-ObjectName', 'Obrabotka', '-FormName', 'MainForm', '-SrcDir', $src2, '-Force') $src2
        Assert-Equal 0 $run2.ExitCode "transient lock should succeed after retry (stderr: $($run2.StdErr))"
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $src2 'Obrabotka\Forms\MainForm'))) 'form directory was not removed'
    } finally {
        if ($locker2 -and -not $locker2.HasExited) { try { Stop-Process -Id $locker2.Id -Force } catch {} }
    }
} -SkipReason $WindowsOnlyReason

Register-Case 'remove-form: an object directory reached through a junction is refused' {
    param($Work)
    # Containment has to start at -SrcDir. Checking Forms\ against the object
    # directory says nothing when the object directory is itself a reparse point:
    # both sides resolve into the same foreign tree, so a -Force run deleted a
    # stranger's files and exited 0. mklink /J needs no privilege, so this is a real
    # Windows reparse point, and the victim lives in this case's own temp dir.
    $src = Join-Path $Work 'src'
    Copy-Fixture 'epf-with-form' $src "`n"
    $outside = Join-Path $Work 'outside-object'
    Move-Item -LiteralPath (Join-Path $src 'Obrabotka') -Destination $outside
    $link = Join-Path $src 'Obrabotka'
    $mk = & cmd.exe /c mklink /J "$link" "$outside" 2>&1
    Assert-True (Test-Path -LiteralPath $link) "could not create a junction for the case: $mk"

    $before = Get-TreeSnapshot $outside
    $run = Invoke-Tool $RemoveForm @('-ObjectName', 'Obrabotka', '-FormName', 'MainForm',
        '-SrcDir', $src, '-Force') $src
    Assert-Equal 2 $run.ExitCode "a junctioned object directory was not refused (stdout: $($run.StdOut) stderr: $($run.StdErr))"
    Assert-TreeIdentical $before (Get-TreeSnapshot $outside) 'files outside SrcDir behind a junction'
} -SkipReason $WindowsOnlyReason

Register-Case 'remove-form: an object directory reached through a Unix symlink is refused' {
    param($Work)
    $src = Join-Path $Work 'src'
    Copy-Fixture 'epf-with-form' $src
    $outside = Join-Path $Work 'outside-object'
    Move-Item -LiteralPath (Join-Path $src 'Obrabotka') -Destination $outside
    $link = Join-Path $src 'Obrabotka'
    New-Item -ItemType SymbolicLink -Path $link -Target $outside | Out-Null
    $item = Get-Item -LiteralPath $link -Force
    Assert-True (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) 'precondition: a real directory symlink'
    $before = Get-TreeSnapshot $outside
    $rootXml = Join-Path $src 'Obrabotka.xml'
    $originalRoot = (Get-FileHash -LiteralPath $rootXml -Algorithm SHA256).Hash
    $run = Invoke-Tool $RemoveForm @('-ObjectName', 'Obrabotka', '-FormName', 'MainForm',
        '-SrcDir', $src, '-Force') $src
    Assert-Equal 2 $run.ExitCode "symlink refusal (stdout: $($run.StdOut) stderr: $($run.StdErr))"
    Assert-True ($run.StdErr -match [regex]::Escape($link)) 'refusal must identify the linked component'
    Assert-TreeIdentical $before (Get-TreeSnapshot $outside) 'files outside SrcDir behind a symlink'
    Assert-Equal $originalRoot (Get-FileHash -LiteralPath $rootXml -Algorithm SHA256).Hash 'root XML after symlink refusal'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $src '.remove-form-quarantine'))) 'refusal must precede the transaction'
} -SkipReason $UnixOnlyReason

# ------------------------------------------------- Invoke-1CEdit: preview wrapper
#
# The wrapper adds what the vendored tools do not have: a logical address, a
# diff of what a run changed, and a preview that runs the tool for real and then
# puts the tree back. The preview is only worth having if the restore is exact
# and if it refuses to run when a rollback would destroy uncommitted work, so
# those two are what these cases pin.

$InvokeEdit = Join-Path $ToolsDir '_common\Invoke-1CEdit.ps1'

function Get-DumpFacts([string]$Root) {
    # Path -> SHA256 for every file under the dump. Compared whole, so a write
    # the wrapper failed to notice shows up as a leftover difference.
    $map = @{}
    foreach ($f in (Get-ChildItem -LiteralPath $Root -Recurse -File)) {
        $map[$f.FullName.Substring($Root.Length)] = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash
    }
    return $map
}

function Assert-DumpIdentical($Before, $After, [string]$What) {
    $added = @($After.Keys | Where-Object { -not $Before.ContainsKey($_) })
    $gone = @($Before.Keys | Where-Object { -not $After.ContainsKey($_) })
    $changed = @($Before.Keys | Where-Object { $After.ContainsKey($_) -and $Before[$_] -ne $After[$_] })
    if ($added.Count -or $gone.Count -or $changed.Count) {
        Fail ("$What : added=[{0}] removed=[{1}] changed=[{2}]" -f ($added -join ','), ($gone -join ','), ($changed -join ','))
    }
}

function Initialize-GitDump([string]$Dump) {
    & git -C $Dump init --quiet 2>&1 | Out-Null
    & git -C $Dump config user.email 'regr@test.local' 2>&1 | Out-Null
    & git -C $Dump config user.name 'regr' 2>&1 | Out-Null
    & git -C $Dump config core.autocrlf false 2>&1 | Out-Null
    & git -C $Dump add -A 2>&1 | Out-Null
    & git -C $Dump commit --quiet -m base 2>&1 | Out-Null
}

Register-Case 'Invoke-1CEdit: a logical address reaches the same object as the physical path' {
    param($work)
    $dump = Join-Path $work 'dump'
    Copy-Fixture 'config-dump' $dump
    $before = Get-DumpFacts $dump

    $run = Invoke-Tool $InvokeEdit @('-Tool', 'meta-info', '-Object', 'Catalog.TestCatalog',
        '-Root', $dump) $dump
    Assert-Equal 0 $run.ExitCode "logical address was not resolved (stderr: $($run.StdErr))"
    Assert-True ($run.StdOut -match 'TestCatalog') 'the addressed object was not reported'
    Assert-DumpIdentical $before (Get-DumpFacts $dump) 'a read-only tool wrote to the dump'
}

Register-Case 'Invoke-1CEdit: an unknown kind is refused instead of resolving to nothing' {
    param($work)
    $dump = Join-Path $work 'dump'
    Copy-Fixture 'config-dump' $dump

    $run = Invoke-Tool $InvokeEdit @('-Tool', 'meta-info', '-Object', 'Katalog.TestCatalog',
        '-Root', $dump) $dump
    Assert-True ($run.ExitCode -ne 0) 'an unknown metadata kind was accepted'
    Assert-True (($run.StdErr + $run.StdOut) -match 'Unknown metadata kind') 'the refusal did not name the cause'
}

Register-Case 'Invoke-1CEdit: -Preview restores the tree byte-for-byte (copy backend)' {
    param($work)
    $dump = Join-Path $work 'dump'
    Copy-Fixture 'config-dump' $dump
    $before = Get-DumpFacts $dump

    $run = Invoke-Tool $InvokeEdit @('-Tool', 'meta-edit', '-Object', 'Catalog.TestCatalog',
        '-Root', $dump, '-Preview', '-Operation', 'add-attribute',
        '-Value', 'PreviewProbe: String', '-NoValidate') $dump

    Assert-Equal 0 $run.ExitCode "copy preview failed (stderr: $($run.StdErr))"
    Assert-True ($run.StdOut -match 'copy backend') 'the preview did not take the copy backend'
    Assert-True ($run.StdOut -match 'PreviewProbe') 'the diff did not show the attribute the run added'
    Assert-True ($run.StdOut -match 'rollback') 'the run did not report a rollback'
    Assert-DumpIdentical $before (Get-DumpFacts $dump) 'the preview left changes behind'
}

Register-Case 'Invoke-1CEdit: the same edit without -Preview is really applied' {
    param($work)
    $dump = Join-Path $work 'dump'
    Copy-Fixture 'config-dump' $dump
    $target = Join-Path $dump 'Catalogs\TestCatalog.xml'
    $before = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash

    $run = Invoke-Tool $InvokeEdit @('-Tool', 'meta-edit', '-Object', 'Catalog.TestCatalog',
        '-Root', $dump, '-Operation', 'add-attribute',
        '-Value', 'AppliedProbe: String', '-NoValidate') $dump
    Assert-Equal 0 $run.ExitCode "apply failed (stdout: $($run.StdOut) stderr: $($run.StdErr))"

    $after = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash
    Assert-True ($before -ne $after) 'the apply path changed nothing'
    $facts = Get-FileFacts $target
    Assert-True ($facts.Text -match 'AppliedProbe') 'the attribute is missing from the applied file'
    Assert-True $facts.Bom 'the applied file lost its BOM'
}

Register-Case 'Invoke-1CEdit: -Preview under git leaves the working tree clean' {
    param($work)
    $dump = Join-Path $work 'dump'
    Copy-Fixture 'config-dump' $dump
    Initialize-GitDump $dump

    $run = Invoke-Tool $InvokeEdit @('-Tool', 'meta-edit', '-Object', 'Catalog.TestCatalog',
        '-Root', $dump, '-Preview', '-Operation', 'add-attribute',
        '-Value', 'GitProbe: String', '-NoValidate') $dump
    Assert-True ($run.StdOut -match 'GitProbe') 'the git-backed diff did not show the change'

    $status = @(& git -C $dump status --porcelain --untracked-files=all)
    Assert-Equal 0 $status.Count "the git rollback left the tree dirty: $($status -join '; ')"
}

Register-Case 'Invoke-1CEdit: -Preview refuses a dirty tree instead of reverting someone else work' {
    param($work)
    $dump = Join-Path $work 'dump'
    Copy-Fixture 'config-dump' $dump
    Initialize-GitDump $dump

    $module = Join-Path $dump 'Catalogs\TestCatalog\Ext\ObjectModule.bsl'
    Add-Content -LiteralPath $module -Value '// uncommitted work'

    $run = Invoke-Tool $InvokeEdit @('-Tool', 'meta-edit', '-Object', 'Catalog.TestCatalog',
        '-Root', $dump, '-Preview', '-Operation', 'add-attribute',
        '-Value', 'ShouldNotRun: String', '-NoValidate') $dump

    Assert-Equal 2 $run.ExitCode "a dirty tree did not stop the preview (stdout: $($run.StdOut))"
    $text = Get-Content -LiteralPath $module -Raw
    Assert-True ($text -match 'uncommitted work') 'the refusal still destroyed the uncommitted change'
    Assert-True ((Get-FileFacts (Join-Path $dump 'Catalogs\TestCatalog.xml')).Text -notmatch 'ShouldNotRun') `
        'the tool ran even though the preview was refused'
}

Register-Case 'Invoke-1CEdit: a tool with its own -DryRun is previewed by that flag, not by rollback' {
    param($work)
    $src = Join-Path $work 'src'
    Copy-Fixture 'epf-with-form' $src
    $before = Get-DumpFacts $src

    $run = Invoke-Tool $InvokeEdit @('-Tool', 'remove-form', '-Scope', $src, '-Preview',
        '-ObjectName', 'Obrabotka', '-FormName', 'MainForm', '-SrcDir', $src) $src

    Assert-True ($run.StdOut -match "own -DryRun") 'the native dry-run path was not taken'
    Assert-DumpIdentical $before (Get-DumpFacts $src) 'the native dry-run wrote to the tree'
}

function Test-InsideGitRepo([string]$Dir) {
    # git's own answer, so the case below knows it really runs outside a repo.
    $ErrorActionPreference = 'Continue'
    & git -C $Dir rev-parse --is-inside-work-tree 2>$null | Out-Null
    return ($LASTEXITCODE -eq 0)
}

Register-Case 'Invoke-1CEdit: a clean preview outside git exits 0, a tool failure keeps its own code' {
    # Ticket 09c04c3d: outside a repository Test-GitTracked leaves git's 128 in
    # $LASTEXITCODE; role-info succeeds without an explicit exit, so the wrapper
    # used to return that stale 128 for a run that printed its result.
    param($work)
    $ext = Join-Path $work 'Roles\ProbeRole\Ext'
    New-Item -ItemType Directory -Path $ext -Force | Out-Null
    Assert-True (-not (Test-InsideGitRepo $ext)) "precondition: $ext must not be inside a git repository"
    $rights = Join-Path $ext 'Rights.xml'
    [IO.File]::WriteAllText($rights, (
        '<?xml version="1.0" encoding="UTF-8"?>' + "`n" +
        '<Rights xmlns="http://v8.1c.ru/8.2/roles" version="2.17">' + "`n" +
        "`t<object><name>Catalog.TestCatalog</name><right><name>Read</name><value>true</value></right></object>`n" +
        '</Rights>' + "`n"), (New-Object Text.UTF8Encoding($true)))

    $run = Invoke-Tool $InvokeEdit @('-Tool', 'role-info', '-Preview', '-NoDiff',
        '-Scope', $rights, '-Path', $rights) $work
    Assert-True ($run.StdOut -match 'copy backend') 'the preview did not take the copy backend'
    Assert-True ($run.StdOut -match 'TestCatalog: Read') "the role rights were not printed (stderr: $($run.StdErr))"
    Assert-Equal 0 $run.ExitCode 'a successful preview outside git'

    $missing = Join-Path $ext 'Missing.xml'
    $run = Invoke-Tool $InvokeEdit @('-Tool', 'role-info', '-Preview', '-NoDiff',
        '-Scope', $missing, '-Path', $missing) $work
    Assert-True ($run.StdOut -match 'File not found') "the failure probe did not reach the tool (stdout: $($run.StdOut))"
    Assert-Equal 1 $run.ExitCode 'the tool own failure through the preview wrapper'
}

Register-Case 'support: meta-edit refuses add-template before any mutation' {
    param($work)
    Copy-Fixture 'config-dump' $work
    $target = Join-Path $work 'Catalogs\TestCatalog.xml'
    $definition = Join-Path $work 'template.json'
    [IO.File]::WriteAllText($definition, '{"modify":{"properties":{"Comment":"must not apply"}},"Add":{"Templates":["Print"]}}')
    $before = Get-TreeSnapshot $work
    foreach ($caseArgs in @(@('-Operation', 'add-template', '-Value', 'Print'), @('-DefinitionFile', $definition))) {
        $run = Invoke-Tool $MetaEdit (@('-ObjectPath', $target) + $caseArgs) $work
        Assert-Equal 2 $run.ExitCode "add-template refusal (stdout: $($run.StdOut))"
        Assert-True ($run.StdErr -match 'add-template.ps1' -and $run.StdErr -match 'TemplateType') 'missing actionable template command'
        Assert-TreeIdentical $before (Get-TreeSnapshot $work) 'refused add-template'
    }
}

Register-Case 'support: add-template accepts object XML paths and keeps name lookup' {
    param($work)
    Copy-Fixture 'config-dump' $work
    $target = Join-Path $work 'Catalogs\TestCatalog.xml'
    $addTemplate = Join-Path $ToolsDir '1c-template-manage\scripts\add-template.ps1'
    foreach ($scenario in @(
        @{ Path = $target; Name = 'Absolute' },
        @{ Path = 'Catalogs\TestCatalog.xml'; Name = 'Relative' },
        @{ Path = 'TestCatalog'; Name = 'ByName' }
    )) {
        $run = Invoke-Tool $addTemplate @('-ObjectName', $scenario.Path, '-TemplateName', $scenario.Name, '-TemplateType', 'Text', '-SrcDir', $work) $work
        Assert-Equal 0 $run.ExitCode "template creation (stderr: $($run.StdErr))"
        [xml]$xml = [IO.File]::ReadAllText($target)
        $registration = $xml.SelectNodes("//*[local-name()='Catalog']/*[local-name()='ChildObjects']/*[local-name()='Template'][text()='$($scenario.Name)']")
        Assert-Equal 1 $registration.Count 'scalar template registration'
        $templateDir = Join-Path $work 'Catalogs\TestCatalog\Templates'
        [xml]$descriptor = [IO.File]::ReadAllText((Join-Path $templateDir "$($scenario.Name).xml"))
        Assert-Equal 'TextDocument' $descriptor.SelectSingleNode("//*[local-name()='TemplateType']").InnerText 'template type'
        Assert-True (Test-Path -LiteralPath (Join-Path $templateDir "$($scenario.Name)\Ext\Template.txt")) 'missing template content'
    }
    Copy-Fixture 'epf-with-form' (Join-Path $work 'epf')
    $run = Invoke-Tool $addTemplate @('-ProcessorName', 'Obrabotka', '-TemplateName', 'Legacy', '-TemplateType', 'Text', '-SrcDir', (Join-Path $work 'epf')) $work
    Assert-Equal 0 $run.ExitCode "legacy EPF alias (stderr: $($run.StdErr))"
}

Register-Case 'support: form-edit command keeps compact tags, EOL and literal XML text' {
    param($work)
    $formEdit = Join-Path $ToolsDir '1c-form-edit\scripts\form-edit.ps1'
    $definition = Join-Path $work 'command.json'
    [IO.File]::WriteAllText($definition, '{"commands":[{"name":"X","action":"X"}]}')
    foreach ($eol in @("`n", "`r`n")) {
        $target = Join-Path $work 'Form.xml'
        $before = '<?xml version="1.0" encoding="UTF-8"?>' + $eol +
            '<Form xmlns="http://v8.1c.ru/8.3/xcf/logform" version="2.17">' + $eol +
            "`t<AutoCommandBar name=`"FormCommandBar`" id=`"-1`"/>" + $eol +
            "`t<!-- literal <Comment /> -->" + $eol +
            "`t<?probe literal <PI /> ?>" + $eol +
            "`t<Title><![CDATA[literal <Text />]]></Title>" + $eol +
            "`t<Commands>" + $eol + "`t`t<Command name=`"Existing`" id=`"1`"><Action>Existing</Action></Command>" + $eol +
            "`t</Commands>" + $eol + '</Form>' + $eol
        [IO.File]::WriteAllText($target, $before, (New-Object Text.UTF8Encoding($true)))
        $run = Invoke-Tool $formEdit @('-FormPath', $target, '-JsonPath', $definition) $work
        Assert-Equal 0 $run.ExitCode "form edit (stderr: $($run.StdErr))"
        $after = Get-FileFacts $target
        Assert-True $after.Bom 'UTF-8 BOM lost'
        [xml]$xml = $after.Text
        Assert-Equal 1 $xml.SelectNodes("//*[local-name()='Commands']/*[local-name()='Command'][@name='X']").Count 'added command'
        $withoutAdded = [regex]::Replace($after.Text, '(?s)[\r\n]+\t\t<Command name="X".*?</Command>', '')
        Assert-Equal $before $withoutAdded 'unrelated form text changed'
    }
}

function Assert-CompactXml([string]$Path) {
    $facts = Get-FileFacts $Path
    [xml]$parsed = $facts.Text
    $tags = [regex]::Replace($facts.Text, '(?s)<!\[CDATA\[.*?\]\]>|<!--.*?-->|<\?.*?\?>', '')
    Assert-True ($tags -notmatch ' />') "serializer expanded empty tags in $Path"
    Assert-Equal 0 $facts.Crlf "LF input acquired CRLF in $Path"
    Assert-True $facts.Bom "UTF-8 BOM lost in $Path"
}

Register-Case 'support xml: form-add preserves compact tags in parent' {
    param($work)
    Copy-Fixture 'epf-with-form' $work
    $target = Join-Path $work 'Obrabotka.xml'
    $run = Invoke-Tool $FormAdd @('-ObjectPath', $target, '-FormName', 'Added', '-Purpose', 'Object') $work
    Assert-Equal 0 $run.ExitCode "form-add: $($run.StdErr)"
    Assert-CompactXml $target
}

Register-Case 'support xml: remove-form preserves compact tags in parent' {
    param($work)
    Copy-Fixture 'epf-with-form' $work
    $run = Invoke-Tool $RemoveForm @('-ObjectName', 'Obrabotka', '-FormName', 'AuxForm', '-SrcDir', $work, '-Force') $work
    Assert-Equal 0 $run.ExitCode "remove-form: $($run.StdErr)"
    Assert-CompactXml (Join-Path $work 'Obrabotka.xml')
}

Register-Case 'support xml: form-compile registration preserves compact tags in parent' {
    param($work)
    Copy-Fixture 'epf-with-form' $work
    $definition = Join-Path $work 'form.json'
    [IO.File]::WriteAllText($definition, '{"title":"Test","elements":[]}')
    $target = Join-Path $work 'Obrabotka\Forms\Added\Ext\Form.xml'
    $run = Invoke-Tool $FormCompile @('-JsonPath', $definition, '-OutputPath', $target) $work
    Assert-Equal 0 $run.ExitCode "form-compile: $($run.StdErr)"
    Assert-CompactXml (Join-Path $work 'Obrabotka.xml')
}

Register-Case 'support xml: cf-edit preserves compact tags' {
    param($work)
    Copy-Fixture 'config-dump' $work
    $target = Join-Path $work 'Configuration.xml'
    $run = Invoke-Tool (Join-Path $ToolsDir '1c-cf-manage\scripts\cf-edit.ps1') @('-ConfigPath', $target, '-Operation', 'modify-property', '-Value', 'Comment=Probe', '-NoValidate') $work
    Assert-Equal 0 $run.ExitCode "cf-edit: $($run.StdErr)"
    Assert-CompactXml $target
}

Register-Case 'support xml: subsystem registration and edit preserve compact tags' {
    param($work)
    Copy-Fixture 'config-dump' $work
    $definition = Join-Path $work 'subsystem.json'
    [IO.File]::WriteAllText($definition, '{"name":"Probe"}')
    $run = Invoke-Tool (Join-Path $ToolsDir '1c-subsystem-manage\scripts\subsystem-compile.ps1') @('-DefinitionFile', $definition, '-OutputDir', $work, '-NoValidate') $work
    Assert-Equal 0 $run.ExitCode "subsystem-compile: $($run.StdErr)"
    Assert-CompactXml (Join-Path $work 'Configuration.xml')
    $target = Join-Path $work 'Subsystems\Probe.xml'
    $text = (Get-FileFacts $target).Text -replace "`r`n", "`n"
    [IO.File]::WriteAllText($target, $text, (New-Object Text.UTF8Encoding($true)))
    $run = Invoke-Tool (Join-Path $ToolsDir '1c-subsystem-manage\scripts\subsystem-edit.ps1') @('-SubsystemPath', $target, '-Operation', 'add-content', '-Value', 'Catalog.TestCatalog', '-NoValidate') $work
    Assert-Equal 0 $run.ExitCode "subsystem-edit: $($run.StdErr)"
    Assert-CompactXml $target
}

Register-Case 'support xml: interface-edit preserves compact tags' {
    param($work)
    $target = Join-Path $work 'CommandInterface.xml'
    $text = "<?xml version=`"1.0`" encoding=`"UTF-8`"?>`n<CommandInterface xmlns=`"http://v8.1c.ru/8.3/xcf/extrnprops`" version=`"2.17`">`n`t<CommandsVisibility/>`n`t<CommandsOrder/>`n</CommandInterface>`n"
    [IO.File]::WriteAllText($target, $text, (New-Object Text.UTF8Encoding($true)))
    $run = Invoke-Tool (Join-Path $ToolsDir '1c-interface-manage\scripts\interface-edit.ps1') @('-CIPath', $target, '-Operation', 'hide', '-Value', 'Catalog.TestCatalog.StandardCommand.OpenList', '-NoValidate') $work
    Assert-Equal 0 $run.ExitCode "interface-edit: $($run.StdErr)"
    Assert-CompactXml $target
}

Register-Case 'support xml: add-template preserves compact tags in parent' {
    param($work)
    Copy-Fixture 'epf-with-form' $work
    $run = Invoke-Tool (Join-Path $ToolsDir '1c-template-manage\scripts\add-template.ps1') @('-ObjectName', 'Obrabotka', '-TemplateName', 'Probe', '-TemplateType', 'Text', '-SrcDir', $work) $work
    Assert-Equal 0 $run.ExitCode "add-template: $($run.StdErr)"
    Assert-CompactXml (Join-Path $work 'Obrabotka.xml')
}

Register-Case 'support xml: add-help preserves compact tags in form descriptor' {
    param($work)
    Copy-Fixture 'epf-with-form' $work
    $target = Join-Path $work 'Obrabotka\Forms\MainForm.xml'
    $text = (Get-FileFacts $target).Text -replace '\s*<IncludeHelpInContents>.*?</IncludeHelpInContents>', ''
    [IO.File]::WriteAllText($target, $text, (New-Object Text.UTF8Encoding($true)))
    New-Item -ItemType Directory -Path (Join-Path $work 'Obrabotka\Ext') -Force | Out-Null
    $run = Invoke-Tool (Join-Path $ToolsDir '1c-help-manage\scripts\add-help.ps1') @('-ObjectName', 'Obrabotka', '-SrcDir', $work) $work
    Assert-Equal 0 $run.ExitCode "add-help: $($run.StdErr)"
    Assert-True ((Get-FileFacts $target).Text -match '<IncludeHelpInContents>false</IncludeHelpInContents>') 'help flag was not added'
    Assert-CompactXml $target
}

# ------------------------------------------- upstream sync 2026-11-01: cf root area

function Set-FixtureFormatVersion([string]$Path, [string]$Version) {
    # Restamp the MetaDataObject version of one fixture file (2.17 in the fixtures).
    $text = (Get-FileFacts $Path).Text -replace '(<MetaDataObject[^>]*\sversion=")2\.17(")', "`${1}$Version`${2}"
    [IO.File]::WriteAllText($Path, $text, (New-Object Text.UTF8Encoding($true)))
}

Register-Case 'template-add: HTML is a descriptor plus Ext/Template/<lang>.html, -Lang adds a page' {
    param($work)
    Copy-Fixture 'epf-with-form' $work
    $owner = Join-Path $work 'Obrabotka.xml'
    Set-FixtureFormatVersion $owner '2.20'
    $addTemplate = Join-Path $ToolsDir '1c-template-manage\scripts\add-template.ps1'
    $common = @('-ObjectName', 'Obrabotka', '-TemplateName', 'Page', '-TemplateType', 'HTML', '-SrcDir', $work)
    $run = Invoke-Tool $addTemplate $common $work
    Assert-Equal 0 $run.ExitCode "HTML template (stderr: $($run.StdErr))"
    $ext = Join-Path $work 'Obrabotka\Templates\Page\Ext'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $ext 'Template.html'))) 'the ignored legacy Ext/Template.html was written'
    $descriptor = (Get-FileFacts (Join-Path $ext 'Template.xml')).Text
    Assert-True ($descriptor -match '<Help xmlns="http://v8.1c.ru/8.3/xcf/extrnprops"') "descriptor is not an extrnprops Help document: $descriptor"
    Assert-True ($descriptor -match 'version="2\.20"') "descriptor version is not the owner's: $descriptor"
    Assert-True ($descriptor -match '<Page>ru</Page>') 'descriptor does not list the ru page'
    $ruPage = Join-Path $ext 'Template\ru.html'
    Assert-True (Test-Path -LiteralPath $ruPage) 'missing Ext/Template/ru.html'
    $metaPath = Join-Path $work 'Obrabotka\Templates\Page.xml'
    $meta = (Get-FileFacts $metaPath).Text
    Assert-True ($meta -match '<TemplateType>HTMLDocument</TemplateType>') 'template type'
    Assert-True ($meta -match '<MetaDataObject[^>]*version="2\.20"') 'template metadata version is not the owner version'

    # A second language adds a page and a <Page>; metadata (uuid) and the ru text stay.
    [IO.File]::WriteAllText($ruPage, '<html><body>keep</body></html>', (New-Object Text.UTF8Encoding($true)))
    $run = Invoke-Tool $addTemplate ($common + @('-Lang', 'en')) $work
    Assert-Equal 0 $run.ExitCode "second language (stderr: $($run.StdErr))"
    $descriptor = (Get-FileFacts (Join-Path $ext 'Template.xml')).Text
    Assert-True ($descriptor -match '(?s)<Page>en</Page>.*<Page>ru</Page>') "descriptor pages: $descriptor"
    Assert-True (Test-Path -LiteralPath (Join-Path $ext 'Template\en.html')) 'missing Ext/Template/en.html'
    Assert-True ((Get-FileFacts $ruPage).Text -match 'keep') 'the ru page was overwritten'
    Assert-Equal $meta (Get-FileFacts $metaPath).Text 'template metadata was rewritten by -Lang'
    Assert-Equal 1 ([regex]::Matches((Get-FileFacts $owner).Text, '<Template>Page</Template>')).Count 'template registration count'

    $run = Invoke-Tool $addTemplate ($common + @('-Lang', 'en')) $work
    Assert-True ($run.ExitCode -ne 0) 'an existing language page was accepted again'
}

Register-Case 'template-remove: -DryRun and a missing -Force change nothing, -Force keeps the parent compact' {
    param($work)
    Copy-Fixture 'epf-with-form' $work
    $owner = Join-Path $work 'Obrabotka.xml'
    $removeTemplate = Join-Path $ToolsDir '1c-template-manage\scripts\remove-template.ps1'
    $run = Invoke-Tool (Join-Path $ToolsDir '1c-template-manage\scripts\add-template.ps1') @('-ObjectName', 'Obrabotka', '-TemplateName', 'Probe', '-TemplateType', 'Text', '-SrcDir', $work) $work
    Assert-Equal 0 $run.ExitCode "add-template (stderr: $($run.StdErr))"
    $before = Get-TreeSnapshot $work
    $common = @('-ObjectName', 'Obrabotka', '-TemplateName', 'Probe', '-SrcDir', $work)
    $run = Invoke-Tool $removeTemplate ($common + @('-DryRun')) $work
    Assert-Equal 0 $run.ExitCode "dry run (stderr: $($run.StdErr))"
    Assert-TreeIdentical $before (Get-TreeSnapshot $work) 'dry run'
    $run = Invoke-Tool $removeTemplate $common $work
    Assert-Equal 2 $run.ExitCode 'removal without -Force must be refused with exit 2'
    Assert-TreeIdentical $before (Get-TreeSnapshot $work) 'refused removal'
    $run = Invoke-Tool $removeTemplate ($common + @('-Force')) $work
    Assert-Equal 0 $run.ExitCode "forced removal (stderr: $($run.StdErr))"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $work 'Obrabotka\Templates\Probe.xml'))) 'template descriptor survived'
    Assert-True ((Get-FileFacts $owner).Text -notmatch '<Template>Probe</Template>') 'registration survived'
    Assert-True (-not (Test-Path -LiteralPath "$owner.remove-template.tmp")) 'temporary root XML left behind'
    Assert-CompactXml $owner
}

Register-Case 'template-remove: references from other files are listed, and -Force still removes the template' {
    param($work)
    $dump = Join-Path $work 'cfg'
    New-MetaRemoveDump $dump '' @('<Report>Sales</Report>', '<Report>Other</Report>')
    $ns = 'xmlns="http://v8.1c.ru/8.3/MDClasses" version="2.17"'
    $owner = Join-Path $dump 'Reports\Sales.xml'
    $other = Join-Path $dump 'Reports\Other.xml'
    Write-RemoveTestFile $owner "<MetaDataObject $ns><Report><Properties><Name>Sales</Name><MainDataCompositionSchema>Report.Sales.Template.Main</MainDataCompositionSchema></Properties><ChildObjects><Template>Main</Template><Template>MainExtra</Template></ChildObjects></Report></MetaDataObject>"
    Write-RemoveTestFile (Join-Path $dump 'Reports\Sales\Templates\Main.xml') "<MetaDataObject $ns><Template><Properties><Name>Main</Name></Properties></Template></MetaDataObject>"
    Write-RemoveTestFile (Join-Path $dump 'Reports\Sales\Templates\Main\Ext\Template.xml') '<DataCompositionSchema/>'
    Write-RemoveTestFile $other "<MetaDataObject $ns><Report><Properties><Name>Other</Name><MainDataCompositionSchema>Report.Sales.Template.Main</MainDataCompositionSchema><VariantsStorage>Report.Sales.Template.MainExtra</VariantsStorage></Properties><ChildObjects/></Report></MetaDataObject>"
    $removeTemplate = Join-Path $ToolsDir '1c-template-manage\scripts\remove-template.ps1'
    # The argument differs from the metadata in case only: Windows finds the file, the scan must still see the reference.
    $common = @('-ObjectName', 'Sales', '-TemplateName', 'main', '-SrcDir', (Join-Path $dump 'Reports'))
    $before = Get-TreeSnapshot $dump
    $otherText = (Get-FileFacts $other).Text

    $run = Invoke-Tool $removeTemplate ($common + @('-DryRun')) $work
    Assert-Equal 0 $run.ExitCode "dry run (stderr: $($run.StdErr))"
    foreach ($expect in 'Found 1 reference(s) to Report.Sales.Template.Main from other files', '[unresolved] Reports\Other.xml <MainDataCompositionSchema>', 'Ext\Template.xml', 'clear MainDataCompositionSchema', '-Force would remove the template but would NOT fix') {
        Assert-True ($run.StdOut.Contains($expect)) "the plan lacks '$expect': $($run.StdOut)"
    }
    $run = Invoke-Tool $removeTemplate $common $work
    Assert-Equal 2 $run.ExitCode "removal without -Force: $($run.StdOut) $($run.StdErr)"
    Assert-TreeIdentical $before (Get-TreeSnapshot $dump) 'refused removal'

    # A file the search cannot read is a warning: before the search existed it did not matter.
    $lock = [System.IO.File]::Open($other, 'Open', 'Read', 'None')
    try { $run = Invoke-Tool $removeTemplate ($common + @('-DryRun')) $work } finally { $lock.Dispose() }
    Assert-Equal 0 $run.ExitCode "unreadable file: $($run.StdOut) $($run.StdErr)"
    Assert-True ($run.StdOut.Contains('The reference search did not finish')) "no warning about the unfinished search: $($run.StdOut)"

    $run = Invoke-Tool $removeTemplate ($common + @('-Force')) $work
    Assert-Equal 0 $run.ExitCode "-Force with a foreign reference: $($run.StdOut) $($run.StdErr)"
    Assert-True ($run.StdOut.Contains('[unresolved] Reports\Other.xml') -and $run.StdOut.Contains('will remain broken')) "-Force does not name the broken reference: $($run.StdOut)"
    Assert-Equal $otherText (Get-FileFacts $other).Text 'the referencing file was modified'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $dump 'Reports\Sales\Templates\Main.xml'))) 'template descriptor survived'
    $text = (Get-FileFacts $owner).Text
    Assert-True ($text.Contains('<MainDataCompositionSchema/>') -and $text.Contains('<Template>MainExtra</Template>') -and -not $text.Contains('<Template>Main</Template>')) "owner after removal: $text"
}

Register-Case 'help-add: EPF format version from the owner, trailing slash, existing page kept' {
    param($work)
    Copy-Fixture 'epf-with-form' $work
    Set-FixtureFormatVersion (Join-Path $work 'Obrabotka.xml') '2.20'
    $pageDir = Join-Path $work 'Obrabotka\Ext\Help'
    New-Item -ItemType Directory -Path $pageDir -Force | Out-Null
    $page = Join-Path $pageDir 'ru.html'
    [IO.File]::WriteAllText($page, '<html><body>keep</body></html>', (New-Object Text.UTF8Encoding($true)))
    $run = Invoke-Tool (Join-Path $ToolsDir '1c-help-manage\scripts\add-help.ps1') @('-ObjectName', 'Obrabotka/', '-SrcDir', $work) $work
    Assert-Equal 0 $run.ExitCode "add-help (stderr: $($run.StdErr))"
    $helpXml = (Get-FileFacts (Join-Path $work 'Obrabotka\Ext\Help.xml')).Text
    Assert-True ($helpXml -match '<Help [^>]*version="2\.20"') "Help.xml is not stamped with the EPF version: $helpXml"
    Assert-True ((Get-FileFacts $page).Text -match 'keep') 'an existing help page was overwritten by the skeleton'
}

Register-Case 'help-add / template-add: a path-like or device -Lang is refused before any write' {
    param($work)
    Copy-Fixture 'epf-with-form' $work
    New-Item -ItemType Directory -Path (Join-Path $work 'Obrabotka\Ext') -Force | Out-Null
    $before = Get-TreeSnapshot $work
    foreach ($lang in @('..\..\..\escaped', '../escaped', 'nul')) {
        $run = Invoke-Tool (Join-Path $ToolsDir '1c-help-manage\scripts\add-help.ps1') @('-ObjectName', 'Obrabotka', '-Lang', $lang, '-SrcDir', $work) $work
        Assert-True ($run.ExitCode -ne 0) "add-help accepted -Lang '$lang'"
        $run = Invoke-Tool (Join-Path $ToolsDir '1c-template-manage\scripts\add-template.ps1') @('-ObjectName', 'Obrabotka', '-TemplateName', 'Page', '-TemplateType', 'HTML', '-Lang', $lang, '-SrcDir', $work) $work
        Assert-True ($run.ExitCode -ne 0) "add-template accepted -Lang '$lang'"
    }
    Assert-TreeIdentical $before (Get-TreeSnapshot $work) 'refused -Lang'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path (Split-Path $work -Parent) 'escaped.html'))) 'a page escaped the work dir'
}

Register-Case 'cf-edit sort-childObjects: explicit sort composes with the default end insertion' {
    param($Work)
    Copy-Fixture 'config-dump' $Work "`n"
    $configPath = Join-Path $Work 'Configuration.xml'
    $newEnum = (Read-JsonFixture 'meta-compile\new-enum.json').name
    New-Item -ItemType Directory -Path (Join-Path $Work 'Enums') -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $Work "Enums\$newEnum.xml"), '<MetaDataObject/>', (New-Object System.Text.UTF8Encoding($true)))
    $cfEdit = Join-Path $ToolsDir '1c-cf-manage\scripts\cf-edit.ps1'

    $run = Invoke-Tool $cfEdit @('-ConfigPath', $configPath, '-Operation', 'add-childObject', '-Value', "Enum.$newEnum", '-NoValidate') $Work
    Assert-Equal 0 $run.ExitCode "add-childObject (stderr: $($run.StdErr))"
    Assert-Equal $newEnum (@(Get-ChildObjectEntries $configPath | Where-Object { $_.Tag -eq 'Enum' }))[2].Name 'default insertion must stay at the end'

    $run = Invoke-Tool $cfEdit @('-ConfigPath', $configPath, '-Operation', 'sort-childObjects', '-Value', 'Enum', '-NoValidate') $Work
    Assert-Equal 0 $run.ExitCode "sort-childObjects (stderr: $($run.StdErr))"
    $enums = @(Get-ChildObjectEntries $configPath | Where-Object { $_.Tag -eq 'Enum' })
    Assert-Equal 3 $enums.Count 'enum entry count after sort'
    Assert-Equal $newEnum $enums[1].Name 'sort-childObjects must order the kind by name'
    Assert-CompactXml $configPath
}

Register-Case 'support guard: xdto-compile allows an editable typical configuration, refuses a locked one' {
    param($Work)
    $xsd = '<xs:schema xmlns:xs="http://www.w3.org/2001/XMLSchema" targetNamespace="http://example.com/probe" elementFormDefault="qualified"><xs:complexType name="Probe"><xs:sequence><xs:element name="Id" type="xs:string"/></xs:sequence></xs:complexType></xs:schema>'
    $xdtoCompile = Join-Path $ToolsDir '1c-xdto-manage\scripts\xdto-compile.ps1'

    # Header {6,0,0,...}: modification allowed, nothing on support (K=0) - meta-compile writes here.
    $open = Join-Path $Work 'open'
    Copy-Fixture 'config-dump' $open "`n"
    New-Item -ItemType Directory -Path (Join-Path $open 'Ext') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $open 'Ext\ParentConfigurations.bin'), '{6,0,0,aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa,0,bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb}', (New-Object Text.UTF8Encoding($true)))
    $xsdPath = Join-Path $Work 'probe.xsd'
    [IO.File]::WriteAllText($xsdPath, $xsd, (New-Object Text.UTF8Encoding($false)))
    $run = Invoke-Tool $xdtoCompile @('-XsdPath', $xsdPath, '-OutputDir', $open, '-Name', 'ProbePackage') $Work
    Assert-Equal 0 $run.ExitCode "xdto-compile refused an editable configuration (stderr: $($run.StdErr))"
    Assert-True (Test-Path -LiteralPath (Join-Path $open 'XDTOPackages\ProbePackage.xml')) 'package descriptor was not written'
    Assert-True ((Get-FileFacts (Join-Path $open 'Configuration.xml')).Text -match '<XDTOPackage>ProbePackage</XDTOPackage>') 'package was not registered'

    # The on-support fixture keeps the configuration root locked: the shared guard refuses.
    $locked = Join-Path $Work 'locked'
    Copy-Fixture 'on-support' $locked "`n"
    $before = Get-TreeSnapshot $locked
    $run = Invoke-Tool $xdtoCompile @('-XsdPath', $xsdPath, '-OutputDir', $locked, '-Name', 'ProbePackage') $Work
    Assert-True ($run.ExitCode -ne 0) 'xdto-compile wrote into a locked configuration'
    Assert-True ($run.StdErr -match 'support-guard') "stderr does not name the guard: $($run.StdErr)"
    Assert-TreeIdentical $before (Get-TreeSnapshot $locked) 'refused xdto-compile'
}

Register-Case 'xdto-edit: Windows directory lock on rename keeps package untouched and reports locking process and PID' {
    param($Work)
    $xsd = '<xs:schema xmlns:xs="http://www.w3.org/2001/XMLSchema" targetNamespace="http://example.com/probe" elementFormDefault="qualified"><xs:complexType name="Probe"><xs:sequence><xs:element name="Id" type="xs:string"/></xs:sequence></xs:complexType></xs:schema>'
    $xdtoCompile = Join-Path $ToolsDir '1c-xdto-manage\scripts\xdto-compile.ps1'
    $xdtoEdit    = Join-Path $ToolsDir '1c-xdto-manage\scripts\xdto-edit.ps1'

    $cfg = Join-Path $Work 'cfg'
    Copy-Fixture 'config-dump' $cfg "`n"
    $xsdPath = Join-Path $Work 'probe.xsd'
    [IO.File]::WriteAllText($xsdPath, $xsd, (New-Object Text.UTF8Encoding($false)))
    $init = Invoke-Tool $xdtoCompile @('-XsdPath', $xsdPath, '-OutputDir', $cfg, '-Name', 'OldPkg') $Work
    Assert-Equal 0 $init.ExitCode "xdto-compile failed: $($init.StdErr)"

    $before = Get-TreeSnapshot $cfg
    $pkgFile = Join-Path $cfg 'XDTOPackages\OldPkg\Ext\Package.bin'
    Assert-True (Test-Path -LiteralPath $pkgFile) "missing compiled package file: $pkgFile"

    $ready = Join-Path $Work 'xdto-ready.flag'
    $lockCode = "`$fs = [System.IO.File]::Open('$($pkgFile.Replace("'", "''"))', [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read); [System.IO.File]::WriteAllText('$($ready.Replace("'", "''"))', 'ok'); Start-Sleep -Seconds 30; `$fs.Dispose()"
    $enc = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($lockCode))
    $locker = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-EncodedCommand', $enc) -WindowStyle Hidden -PassThru
    try {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while (-not (Test-Path -LiteralPath $ready) -and $sw.ElapsedMilliseconds -lt 5000) { Start-Sleep -Milliseconds 30 }
        Assert-True (Test-Path -LiteralPath $ready) 'locker did not open Package.bin'
        $run = Invoke-Tool $xdtoEdit @('-PackagePath', (Join-Path $cfg 'XDTOPackages\OldPkg.xml'), '-Operation', 'rename', '-Value', 'NewPkg', '-NoValidate') $Work
        Assert-True ($run.ExitCode -ne 0) "xdto-edit rename should fail under lock (stdout: $($run.StdOut))"
        $allOut = "$($run.StdOut)`n$($run.StdErr)"
        Assert-True ($allOut.Contains("PID $($locker.Id)")) "output missing locking PID $($locker.Id): $allOut"
        Assert-True ($allOut -match 'Win32=(5|32|33)') "output missing Win32 code: $allOut"
        Assert-TreeIdentical $before (Get-TreeSnapshot $cfg) 'locked xdto rename must leave package untouched'
    } finally {
        if ($locker -and -not $locker.HasExited) { try { Stop-Process -Id $locker.Id -Force } catch {} }
    }
} -SkipReason $WindowsOnlyReason

Register-Case 'support xml: cfe-borrow preserves compact tags in extension' {
    param($work)
    $base = Join-Path $work 'base'
    Copy-Fixture 'config-dump' $base
    $extension = Join-Path $work 'extension'
    New-Item -ItemType Directory -Path $extension -Force | Out-Null
    $target = Join-Path $extension 'Configuration.xml'
    $text = "<?xml version=`"1.0`" encoding=`"UTF-8`"?>`n<MetaDataObject xmlns=`"http://v8.1c.ru/8.3/MDClasses`" version=`"2.17`">`n`t<Configuration uuid=`"11111111-1111-1111-1111-111111111111`">`n`t`t<Properties><Name>Probe</Name><NamePrefix/><Comment/></Properties>`n`t`t<ChildObjects/>`n`t</Configuration>`n</MetaDataObject>`n"
    # The borrowed-tool version probe reads 2000 characters from nontrivial dumps.
    $text = $text.Replace('</MetaDataObject>', ('<!--' + ('x' * 2100) + '-->' + "`n</MetaDataObject>"))
    [IO.File]::WriteAllText($target, $text, (New-Object Text.UTF8Encoding($true)))
    $run = Invoke-Tool (Join-Path $ToolsDir '1c-cfe-manage\scripts\cfe-borrow.ps1') @('-ExtensionPath', $extension, '-ConfigPath', $base, '-Object', 'Catalog.TestCatalog') $work
    Assert-Equal 0 $run.ExitCode "cfe-borrow: $($run.StdErr)"
    Assert-CompactXml $target
}

Register-Case 'support xml: skd-edit keeps compact tags without changing literal XML text' {
    param($work)
    $target = Join-Path $work 'Template.xml'
    $text = "<?xml version=`"1.0`" encoding=`"UTF-8`"?>`n<DataCompositionSchema xmlns=`"http://v8.1c.ru/8.1/data-composition-system/schema`">`n`t<dataSource><name><![CDATA[literal <Text />]]></name><dataSourceType>Local</dataSourceType></dataSource>`n`t<parameter><name>Probe</name><valueType/></parameter>`n`t<!-- literal <Comment /> -->`n`t<?probe literal <PI /> ?>`n</DataCompositionSchema>`n"
    [IO.File]::WriteAllText($target, $text, (New-Object Text.UTF8Encoding($true)))
    $run = Invoke-Tool (Join-Path $ToolsDir '1c-skd-edit\scripts\skd-edit.ps1') @('-TemplatePath', $target, '-Operation', 'remove-parameter', '-Value', 'Probe') $work
    Assert-Equal 0 $run.ExitCode "skd-edit: $($run.StdErr)"
    Assert-CompactXml $target
    $after = (Get-FileFacts $target).Text
    foreach ($literal in @('<![CDATA[literal <Text />]]>', '<!-- literal <Comment /> -->', '<?probe literal <PI /> ?>')) {
        Assert-True $after.Contains($literal) "XML literal changed: $literal"
    }
}

Register-Case 'cf-edit: the real validator runs and its failure exit propagates' {
    param($Work)
    $tool = Join-Path $ToolsDir '1c-cf-manage/scripts/cf-edit.ps1'
    $validator = Join-Path $ToolsDir '1c-cf-manage/scripts/cf-validate.ps1'
    $good = Join-Path $Work 'good'
    Copy-Fixture 'config-dump' $good
    $run = Invoke-Tool $tool @('-ConfigPath', $good, '-Operation', 'modify-property', '-Value', 'Comment=ValidationProbe') $Work
    Assert-Equal 0 $run.ExitCode "cf-edit valid input: $($run.StdErr)"
    Assert-True ($run.StdOut -match '--- Running cf-validate ---' -and $run.StdOut -match '0 errors,') `
        "real validator result missing: $($run.StdOut)"
    Assert-True ($run.StdOut -notmatch '\[SKIP\]') 'cf-edit skipped validation'

    $bad = Join-Path $Work 'bad'
    Copy-Fixture 'config-dump' $bad
    $run = Invoke-Tool $tool @('-ConfigPath', $bad, '-Operation', 'modify-property', '-Value', 'Name=') $Work
    Assert-True ($run.StdOut -match '\[ERROR\] 3\. Properties: Name is missing or empty') `
        "the invalid input did not reach the validator: $($run.StdOut)"
    $direct = Invoke-Tool $validator @('-ConfigPath', $bad) $Work
    Assert-Equal 1 $direct.ExitCode 'direct validator rejects empty Name'
    Assert-Equal $direct.ExitCode $run.ExitCode 'cf-edit must propagate the validator exit'

    $optOut = Invoke-Tool $tool @('-ConfigPath', $bad, '-Operation', 'modify-property', '-Value', 'Comment=ExplicitOptOut', '-NoValidate') $Work
    Assert-Equal 0 $optOut.ExitCode 'explicit NoValidate opt-out remains available'
    Assert-True ($optOut.StdOut -notmatch '--- Running cf-validate ---') 'NoValidate unexpectedly ran the validator'
}

# ---------------------------------------------------------------- roles (role-compile / role-edit / role-validate)

$RoleCompile  = Join-Path $ToolsDir '1c-role-compile\scripts\role-compile.ps1'
$RoleEdit     = Join-Path $ToolsDir '1c-role-edit\scripts\role-edit.ps1'
$RoleValidate = Join-Path $ToolsDir '1c-role-validate\scripts\role-validate.ps1'

# A config-dump copy with one compiled role "RegrRole" (view rights on TestCatalog).
function New-RoleFixture([string]$Work, [string]$ToolsRoot = $ToolsDir) {
    $dump = Join-Path $Work 'dump'
    Copy-Fixture 'config-dump' $dump "`n"
    $json = Join-Path $Work 'role.json'
    [IO.File]::WriteAllText($json, '{"name":"RegrRole","synonym":"Regression role","objects":["Catalog.TestCatalog: @view"]}', (New-Object Text.UTF8Encoding($false)))
    $run = Invoke-Tool (Join-Path $ToolsRoot '1c-role-compile\scripts\role-compile.ps1') @('-JsonPath', $json, '-OutputDir', $dump) $Work
    Assert-Equal 0 $run.ExitCode "role-compile (stderr: $($run.StdErr))"
    return [pscustomobject]@{
        Dump    = $dump
        RoleXml = Join-Path $dump 'Roles\RegrRole.xml'
        Rights  = Join-Path $dump 'Roles\RegrRole\Ext\Rights.xml'
    }
}

function Get-RoleUuid([string]$RoleXml) {
    $m = [regex]::Match((Get-FileFacts $RoleXml).Text, '<Role uuid="([0-9a-fA-F-]{36})"')
    Assert-True $m.Success "no <Role uuid> in $RoleXml"
    return $m.Groups[1].Value
}

Register-Case 'role tools: type positions and aliases are canonicalized' {
    param($Work)
    $dump = Join-Path $Work 'dump'
    Copy-Fixture 'config-dump' $dump "`n"
    $documentName = -join @(0x0414, 0x043E, 0x043A, 0x0443, 0x043C, 0x0435, 0x043D, 0x0442 | ForEach-Object { [char]$_ })
    $catalogPath = Join-Path $dump 'Catalogs\TestCatalog.xml'
    $catalog = (Get-FileFacts $catalogPath).Text.Replace('<Name>Baza</Name>', "<Name>$documentName</Name>")
    [IO.File]::WriteAllText($catalogPath, $catalog, (New-Object Text.UTF8Encoding($true)))
    $json = Join-Path $Work 'aliases-role.json'
    $definition = @{
        name = 'RegrAliasRole'
        objects = @(
            'catalog.testcatalog: read',
            @{ name = "catalog.TestCatalog.attribute.$documentName"; rights = @{ view = $false } }
        )
    } | ConvertTo-Json -Depth 5
    [IO.File]::WriteAllText($json, $definition, (New-Object Text.UTF8Encoding($false)))
    $compiled = Invoke-Tool $RoleCompile @('-JsonPath', $json, '-OutputDir', $dump) $Work
    Assert-Equal 0 $compiled.ExitCode "role-compile aliases (stderr: $($compiled.StdErr))"
    $rights = Join-Path $dump 'Roles\RegrAliasRole\Ext\Rights.xml'
    $xml = New-Object System.Xml.XmlDocument
    $xml.Load($rights)
    $ns = New-Object System.Xml.XmlNamespaceManager($xml.NameTable)
    $ns.AddNamespace('r', 'http://v8.1c.ru/8.2/roles')
    $root = $xml.SelectSingleNode("/r:Rights/r:object[r:name='Catalog.testcatalog']", $ns)
    Assert-True ($null -ne $root) 'lower-case English type and right were not canonicalized'
    Assert-Equal 'true' $root.SelectSingleNode("r:right[r:name='Read']/r:value", $ns).InnerText 'canonical Read right'
    $attributeName = "Catalog.TestCatalog.Attribute.$documentName"
    $attributes = $xml.SelectNodes("/r:Rights/r:object[r:name='$attributeName']", $ns)
    Assert-Equal 1 $attributes.Count 'role-compile translated a name segment as a type'
    Assert-Equal 'false' $attributes[0].SelectSingleNode("r:right[r:name='View']/r:value", $ns).InnerText 'canonical View right'

    $editJson = Join-Path $Work 'aliases-edit-role.json'
    $editDefinition = @{
        name = 'RegrAliasEditRole'
        objects = @('catalog.testcatalog: read')
    } | ConvertTo-Json -Depth 5
    [IO.File]::WriteAllText($editJson, $editDefinition, (New-Object Text.UTF8Encoding($false)))
    $editCompiled = Invoke-Tool $RoleCompile @('-JsonPath', $editJson, '-OutputDir', $dump) $Work
    Assert-Equal 0 $editCompiled.ExitCode "role-compile edit fixture (stderr: $($editCompiled.StdErr))"
    $editRolePath = Join-Path $dump 'Roles\RegrAliasEditRole'
    $editRights = Join-Path $editRolePath 'Ext\Rights.xml'
    $edited = Invoke-Tool $RoleEdit @('-RolePath', $editRolePath, '-Operation', 'deny-rights', '-Value', "catalog.TestCatalog.attribute.$documentName`: edit") $Work
    Assert-Equal 0 $edited.ExitCode "role-edit aliases (stdout: $($edited.StdOut) stderr: $($edited.StdErr))"
    $editXml = New-Object System.Xml.XmlDocument
    $editXml.Load($editRights)
    $editNs = New-Object System.Xml.XmlNamespaceManager($editXml.NameTable)
    $editNs.AddNamespace('r', 'http://v8.1c.ru/8.2/roles')
    $editAttributes = $editXml.SelectNodes("/r:Rights/r:object[r:name='$attributeName']", $editNs)
    Assert-Equal 1 $editAttributes.Count 'role-edit did not create exactly one canonical attribute object'
    Assert-Equal 'false' $editAttributes[0].SelectSingleNode("r:right[r:name='Edit']/r:value", $editNs).InnerText 'role-edit canonical Edit right'
    $wrongAttributes = @($editXml.SelectNodes('/r:Rights/r:object', $editNs) | Where-Object {
        $_.SelectSingleNode('r:name', $editNs).InnerText -match '(?i)Attribute\.Document'
    })
    Assert-Equal 0 $wrongAttributes.Count 'role-edit translated the attribute name to Document'
}

Register-Case 'role-validate: a second positional argument is refused, not written over' {
    param($Work)
    $role = New-RoleFixture $Work
    $hash = (Get-FileHash -LiteralPath $role.RoleXml -Algorithm SHA256).Hash
    # Upstream before 83d63fac bound the second positional to -OutFile and replaced
    # Roles/X.xml with the validation report.
    $run = Invoke-Tool $RoleValidate @($role.Rights, $role.RoleXml) $Work
    Assert-True ($run.ExitCode -ne 0) "two positional arguments were accepted (stdout: $($run.StdOut))"
    Assert-Equal $hash (Get-FileHash -LiteralPath $role.RoleXml -Algorithm SHA256).Hash 'Roles/RegrRole.xml was overwritten'
    Assert-True ((Get-FileFacts $role.RoleXml).Text -match '<Role uuid=') 'Roles/RegrRole.xml no longer holds the role'
    $ok = Invoke-Tool $RoleValidate @($role.Rights) $Work
    Assert-Equal 0 $ok.ExitCode "role-validate of the compiled role: $($ok.StdOut)"
}

Register-Case 'role-compile: an existing role is refused without -Force, its uuid kept' {
    param($Work)
    $role = New-RoleFixture $Work
    $uuid = Get-RoleUuid $role.RoleXml
    $before = Get-TreeSnapshot $role.Dump
    $json = Join-Path $Work 'role.json'
    $run = Invoke-Tool $RoleCompile @('-JsonPath', $json, '-OutputDir', $role.Dump) $Work
    Assert-True ($run.ExitCode -ne 0) "a recompile of an existing role was accepted (stdout: $($run.StdOut))"
    Assert-True ($run.StdErr -match 'role-edit') "the refusal does not point to role-edit: $($run.StdErr)"
    Assert-TreeIdentical $before (Get-TreeSnapshot $role.Dump) 'refused role-compile'
    $forced = Invoke-Tool $RoleCompile @('-JsonPath', $json, '-OutputDir', $role.Dump, '-Force') $Work
    Assert-Equal 0 $forced.ExitCode "role-compile -Force (stderr: $($forced.StdErr))"
    Assert-True ((Get-RoleUuid $role.RoleXml) -ne $uuid) 'role-compile -Force kept the old uuid - the case no longer pins the replacement'
}

Register-Case 'role-compile: rights on an Enum are refused before anything is written' {
    param($Work)
    $dump = Join-Path $Work 'dump'
    Copy-Fixture 'config-dump' $dump "`n"
    $before = Get-TreeSnapshot $dump
    $json = Join-Path $Work 'bad-role.json'
    [IO.File]::WriteAllText($json, '{"name":"RegrBadRole","objects":["Catalog.TestCatalog: @view","Enum.RegrProbe: Read"]}', (New-Object Text.UTF8Encoding($false)))
    $run = Invoke-Tool $RoleCompile @('-JsonPath', $json, '-OutputDir', $dump) $Work
    Assert-True ($run.ExitCode -ne 0) "rights on an Enum were compiled (stdout: $($run.StdOut))"
    Assert-True ($run.StdErr -match 'Enum') "the refusal does not name the Enum entry: $($run.StdErr)"
    Assert-TreeIdentical $before (Get-TreeSnapshot $dump) 'refused role-compile'
}

Register-Case 'role-edit: add-rights keeps the role UUID and passes role-validate' {
    param($Work)
    $role = New-RoleFixture $Work
    $uuid = Get-RoleUuid $role.RoleXml
    $roleHash = (Get-FileHash -LiteralPath $role.RoleXml -Algorithm SHA256).Hash
    $rightsBefore = Get-FileFacts $role.Rights
    $run = Invoke-Tool $RoleEdit @('-RolePath', (Split-Path $role.Rights -Parent | Split-Path -Parent), '-Operation', 'add-rights', '-Value', 'Catalog.TestCatalog: Insert') $Work
    Assert-Equal 0 $run.ExitCode "role-edit (stdout: $($run.StdOut) stderr: $($run.StdErr))"
    Assert-True ($run.StdOut -match 'Running role-validate') 'role-validate did not run after the edit'
    Assert-Equal $uuid (Get-RoleUuid $role.RoleXml) 'role UUID'
    Assert-Equal $roleHash (Get-FileHash -LiteralPath $role.RoleXml -Algorithm SHA256).Hash 'Roles/RegrRole.xml changed on a rights-only edit'
    $xml = New-Object System.Xml.XmlDocument
    $xml.Load($role.Rights)
    $ns = New-Object System.Xml.XmlNamespaceManager($xml.NameTable)
    $ns.AddNamespace('r', 'http://v8.1c.ru/8.2/roles')
    $obj = $xml.SelectSingleNode("/r:Rights/r:object[r:name='Catalog.TestCatalog']", $ns)
    Assert-True ($null -ne $obj) 'Catalog.TestCatalog entry lost'
    foreach ($right in @('Read', 'View', 'InputByString', 'Insert')) {
        Assert-Equal 'true' $obj.SelectSingleNode("r:right[r:name='$right']/r:value", $ns).InnerText "right $right"
    }
    $after = Get-FileFacts $role.Rights
    Assert-Equal $rightsBefore.Bom $after.Bom 'Rights.xml BOM changed'
    Assert-Equal ($rightsBefore.Crlf -gt 0) ($after.Crlf -gt 0) 'Rights.xml EOL style changed'
    Assert-Equal 0 $after.LooseClose 'role-edit wrote <Tag /> instead of <Tag/>'
    $check = Invoke-Tool $RoleValidate @('-RightsPath', $role.Rights) $Work
    Assert-Equal 0 $check.ExitCode "role-validate after role-edit: $($check.StdOut)"
}

Register-Case 'role-edit: a missing role-validate is refused before the edit is written' {
    param($Work)
    $broken = New-BrokenToolTree $Work 'no-role-validator' { param($Root)
        Remove-Item -LiteralPath (Join-Path $Root '1c-role-validate\scripts\role-validate.ps1') -Force
    }
    $role = New-RoleFixture $Work $broken
    $before = Get-TreeSnapshot $role.Dump
    $run = Invoke-Tool (Join-Path $broken '1c-role-edit\scripts\role-edit.ps1') @('-RolePath', $role.Rights, '-Operation', 'add-rights', '-Value', 'Catalog.TestCatalog: Insert') $Work
    Assert-True ($run.ExitCode -ne 0) "a missing validator exited 0 (stdout: $($run.StdOut))"
    Assert-True ($run.StdErr -match 'role-validate') "the refusal does not name the missing validator: $($run.StdErr)"
    Assert-TreeIdentical $before (Get-TreeSnapshot $role.Dump) 'role-edit with no validator available'
}

# ---------------------------------------------------------------- Complete dump integrity (read-only)

function Write-DumpTestXml([string]$Path, [string]$Body) {
    New-Item -ItemType Directory -Path (Split-Path $Path -Parent) -Force | Out-Null
    [IO.File]::WriteAllText($Path, $Body, (New-Object Text.UTF8Encoding($true)))
}

function New-DumpTestFixture([string]$Work, [switch]$Extension) {
    $dir = Join-Path $Work 'dump'
    $extensionProperty = if ($Extension) { '<ObjectBelonging>Adopted</ObjectBelonging>' } else { '' }
    $header = '<MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses" version="2.17">'
    Write-DumpTestXml (Join-Path $dir 'Configuration.xml') ($header + '<Configuration><Properties><Name>Probe</Name>' + $extensionProperty + '<DefaultLanguage>Language.Test</DefaultLanguage><Comment>Catalog.NotAReference</Comment></Properties><ChildObjects><Language>Test</Language><Subsystem>Main</Subsystem><Catalog>TestCatalog</Catalog></ChildObjects></Configuration></MetaDataObject>')
    Write-DumpTestXml (Join-Path $dir 'Languages/Test.xml') ($header + '<Language><Properties><Name>Test</Name></Properties></Language></MetaDataObject>')
    Write-DumpTestXml (Join-Path $dir 'Subsystems/Main.xml') ($header + '<Subsystem><Properties><Name>Main</Name><Content><Item>Catalog.TestCatalog</Item><Item>Subsystem.Main.Subsystem.Child</Item></Content></Properties><ChildObjects><Subsystem>Child</Subsystem></ChildObjects></Subsystem></MetaDataObject>')
    Write-DumpTestXml (Join-Path $dir 'Subsystems/Main/Subsystems/Child.xml') ($header + '<Subsystem><Properties><Name>Child</Name><Content/></Properties><ChildObjects/></Subsystem></MetaDataObject>')
    $catalog = Join-Path $dir 'Catalogs/TestCatalog.xml'
    New-Item -ItemType Directory -Path (Split-Path $catalog -Parent) -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $FixturesDir 'config-dump/Catalogs/TestCatalog.xml') -Destination $catalog
    Write-DumpTestXml (Join-Path $dir 'ConfigDumpInfo.xml') '<ConfigDumpInfo xmlns="http://v8.1c.ru/8.3/xcf/dumpinfo" version="2.17" format="Hierarchical"><ConfigVersions><Metadata name="Configuration.Probe.ManagedApplicationModule"/><Metadata name="Catalog.TestCatalog"><Metadata name="Catalog.TestCatalog.Attribute.Baza"/></Metadata><Metadata name="Subsystem.Main.Subsystem.Child"/></ConfigVersions></ConfigDumpInfo>'
    # These are intentionally not root metadata descriptors and must not be traversed.
    Write-DumpTestXml (Join-Path $dir 'Catalogs/TestCatalog/Forms/Form/Ext/Form.xml') '<ignored/>'
    Write-DumpTestXml (Join-Path $dir 'Ext/ParentConfigurations/Supplier/Configuration.xml') '<ignored/>'
    return $dir
}

function Invoke-DumpTest([string]$Dir, [string]$Work, [string[]]$Extra = @()) {
    $tool = Join-Path $ToolsDir '1c-cf-manage/scripts/dump-validate.ps1'
    $run = Invoke-Tool $tool (@('-ConfigPath', $Dir, '-Format', 'Json') + $Extra) $Work
    Assert-True ([string]::IsNullOrWhiteSpace($run.StdErr)) "dump validator stderr: $($run.StdErr)"
    $json = $run.StdOut | ConvertFrom-Json
    Assert-Equal 1 $json.schema_version 'dump result schema'
    return [pscustomobject]@{ Run=$run; Json=$json }
}

function Assert-DumpFinding($Result, [string]$Kind, [string]$Object = '') {
    Assert-Equal 1 $Result.Run.ExitCode 'invalid dump exit code'
    $hits = @($Result.Json.findings | Where-Object { $_.kind -eq $Kind -and (-not $Object -or $_.object -eq $Object) })
    Assert-True ($hits.Count -gt 0) "missing finding $Kind ($Object): $($Result.Run.StdOut)"
}

Register-Case 'dump-validate: healthy CF and CFE, nested subsystems and internal dump-info records' {
    param($Work)
    foreach ($extension in @($false, $true)) {
        $base = Join-Path $Work "$extension"
        $dir = New-DumpTestFixture $base -Extension:$extension
        $before = @(Get-ChildItem -LiteralPath $dir -Recurse -File | Sort-Object FullName | Get-FileHash | Select-Object -ExpandProperty Hash)
        $result = Invoke-DumpTest $dir $Work
        Assert-Equal 0 $result.Run.ExitCode $result.Run.StdOut
        Assert-Equal 'valid' $result.Json.status 'healthy dump verdict'
        Assert-Equal 5 $result.Json.objects_checked 'root and nested object count'
        Assert-Equal 0 @($result.Json.findings).Count 'healthy findings'
        $after = @(Get-ChildItem -LiteralPath $dir -Recurse -File | Sort-Object FullName | Get-FileHash | Select-Object -ExpandProperty Hash)
        Assert-Equal ($before -join ',') ($after -join ',') 'validation mutated a file'
    }
}

Register-Case 'dump-validate: missing root and nested objects, orphan and unknown types' {
    param($Work)
    $dir = New-DumpTestFixture $Work
    Remove-Item -LiteralPath (Join-Path $dir 'Catalogs/TestCatalog.xml'), (Join-Path $dir 'Subsystems/Main/Subsystems/Child.xml')
    $configuration = Join-Path $dir 'Configuration.xml'
    $text = [IO.File]::ReadAllText($configuration).Replace('<Catalog>TestCatalog</Catalog>', '<Catalog>TestCatalog</Catalog><Catalog>TestCatalog</Catalog><Unknown>Bad</Unknown>')
    Write-DumpTestXml $configuration $text
    $orphan = [IO.File]::ReadAllText((Join-Path $dir 'Languages/Test.xml')).Replace('<Name>Test</Name>', '<Name>Orphan</Name>')
    Write-DumpTestXml (Join-Path $dir 'Languages/Orphan.xml') $orphan
    $result = Invoke-DumpTest $dir $Work
    Assert-DumpFinding $result 'missing-file' 'Catalog.TestCatalog'
    Assert-DumpFinding $result 'missing-file' 'Subsystem.Main.Subsystem.Child'
    Assert-DumpFinding $result 'orphan-file' 'Language.Orphan'
    Assert-DumpFinding $result 'duplicate-entry' 'Catalog.TestCatalog'
    Assert-DumpFinding $result 'unknown-type' 'Unknown.Bad'
    Assert-DumpFinding $result 'dangling-reference' 'Catalog.TestCatalog'
    Assert-DumpFinding $result 'dump-info-extra' 'Catalog.TestCatalog'
}

Register-Case 'dump-validate: object versions, malformed XML and mismatched descriptor names' {
    param($Work)
    $dir = New-DumpTestFixture $Work
    $language = Join-Path $dir 'Languages/Test.xml'
    Write-DumpTestXml $language ([IO.File]::ReadAllText($language).Replace('2.17', '2.20').Replace('<Name>Test</Name>', '<Name>Wrong</Name>'))
    Write-DumpTestXml (Join-Path $dir 'Catalogs/TestCatalog.xml') '<broken'
    $child = Join-Path $dir 'Subsystems/Main/Subsystems/Child.xml'
    Write-DumpTestXml $child ([IO.File]::ReadAllText($child).Replace(' version="2.17"', ''))
    $result = Invoke-DumpTest $dir $Work
    Assert-DumpFinding $result 'version-mismatch' 'Language.Test'
    Assert-DumpFinding $result 'name-mismatch' 'Language.Test'
    Assert-DumpFinding $result 'xml-unreadable' 'Catalog.TestCatalog'
    Assert-DumpFinding $result 'version-unreadable' 'Subsystem.Main.Subsystem.Child'
    Assert-Equal 0 @($result.Json.findings | Where-Object kind -eq 'dangling-reference').Count 'unreadable existing file is not missing'
}

Register-Case 'dump-validate: ConfigDumpInfo version and missing objects without duplicate child reports' {
    param($Work)
    $dir = New-DumpTestFixture $Work
    $info = Join-Path $dir 'ConfigDumpInfo.xml'
    Write-DumpTestXml $info ([IO.File]::ReadAllText($info).Replace('2.17', '2.20').Replace('Catalog.TestCatalog', 'Catalog.Deleted'))
    $result = Invoke-DumpTest $dir $Work
    Assert-DumpFinding $result 'dump-info-version'
    Assert-DumpFinding $result 'dump-info-extra' 'Catalog.Deleted'
    Assert-Equal 1 @($result.Json.findings | Where-Object kind -eq 'dump-info-extra').Count 'duplicate missing-owner reports'
}

Register-Case 'dump-validate: optional dump-info and root file input, text and JSON output' {
    param($Work)
    $dir = New-DumpTestFixture $Work
    Remove-Item -LiteralPath (Join-Path $dir 'ConfigDumpInfo.xml')
    $out = Join-Path $Work 'result.json'
    $result = Invoke-DumpTest (Join-Path $dir 'Configuration.xml') $Work @('-OutFile', $out)
    Assert-Equal 0 $result.Run.ExitCode $result.Run.StdOut
    Assert-Equal 'valid' ((Get-Content -LiteralPath $out -Raw -Encoding UTF8 | ConvertFrom-Json).status) 'saved JSON'
    $run = Invoke-Tool (Join-Path $ToolsDir '1c-cf-manage/scripts/dump-validate.ps1') @('-ConfigPath', $dir) $Work
    Assert-Equal 0 $run.ExitCode $run.StdErr
    Assert-True ($run.StdOut -match 'valid') 'text verdict missing'
}

Register-Case 'dump-validate: refuses source overwrite and reports missing configuration' {
    param($Work)
    $dir = New-DumpTestFixture $Work
    $configuration = Join-Path $dir 'Configuration.xml'
    $before = (Get-FileHash -LiteralPath $configuration).Hash
    $result = Invoke-DumpTest $dir $Work @('-OutFile', $configuration)
    Assert-DumpFinding $result 'scan-error'
    Assert-Equal $before (Get-FileHash -LiteralPath $configuration).Hash 'source overwritten by report'
    Remove-Item -LiteralPath $configuration
    Assert-DumpFinding (Invoke-DumpTest $dir $Work) 'configuration-missing'
}

Register-Case 'dump-validate: missing composition, invalid metadata root and unsupported dump layout' {
    param($Work)
    $dir = New-DumpTestFixture $Work
    $configuration = Join-Path $dir 'Configuration.xml'
    Write-DumpTestXml $configuration ([regex]::Replace([IO.File]::ReadAllText($configuration), '<ChildObjects>.*?</ChildObjects>', ''))
    Write-DumpTestXml (Join-Path $dir 'Languages/Test.xml') '<not-metadata/>'
    $info = Join-Path $dir 'ConfigDumpInfo.xml'
    Write-DumpTestXml $info ([IO.File]::ReadAllText($info).Replace('Hierarchical', 'Plain'))
    $result = Invoke-DumpTest $dir $Work
    Assert-DumpFinding $result 'composition-missing'
    Assert-DumpFinding $result 'metadata-root-invalid' 'Language.Test'
    Assert-DumpFinding $result 'dump-format-unsupported'
}

# ---------------------------------------------------------------- SKD: XSD order, default variant, XSD directory

$SkdCompile  = Join-Path $ToolsDir '1c-skd-compile\scripts\skd-compile.ps1'
$SkdEdit     = Join-Path $ToolsDir '1c-skd-edit\scripts\skd-edit.ps1'
$SkdValidate = Join-Path $ToolsDir '1c-skd-validate\scripts\skd-validate.ps1'
$XsdFetch    = Join-Path $ToolsDir '1c-v8-xsd-fetch\scripts\v8-xsd-fetch.ps1'

# Compiles a DCS definition (JSON text, ASCII with \u escapes) into $Work\<Tag>\Template.xml.
function Invoke-SkdCompile([string]$Work, [string]$Tag, [string]$Json) {
    $dir = Join-Path $Work $Tag
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $def = Join-Path $dir 'def.json'
    [IO.File]::WriteAllText($def, $Json, (New-Object Text.UTF8Encoding($false)))
    $out = Join-Path $dir 'Template.xml'
    $run = Invoke-Tool $SkdCompile @('-DefinitionFile', $def, '-OutputPath', $out) $dir
    Assert-Equal 0 $run.ExitCode "skd-compile: $($run.StdErr)"
    return [pscustomobject]@{ Run = $run; Path = $out }
}

function Get-ChildElementNames($Node) {
    return @($Node.ChildNodes | Where-Object { $_.NodeType -eq 'Element' } | ForEach-Object { $_.LocalName })
}

$script:SkdDefinition = '{"dataSets":[{"name":"DS","query":"SELECT 1 AS A, 2 AS B","fields":["A: decimal(10,0)","B: decimal(10,0)"]}],' +
    '"calculatedFields":[{"dataPath":"Total","expression":"A * 2","title":"Total","type":"decimal(15,2)","restrict":["noGroup","noField"],' +
    '"appearance":{"\u0424\u043e\u0440\u043c\u0430\u0442":"\u0427\u0414\u0426=2"}}],"parameters":["P: decimal(10,0) = 1"],' +
    '"settingsVariants":[{"name":"V","settings":{"selection":["A","Total"],"filter":["A = 1 @user"],"dataParameters":["P = 1 @user"],"structure":"details"}}]}'

Register-Case 'skd-compile: a calculated field with type and format is emitted in XSD order' {
    param($work)
    $c = Invoke-SkdCompile $work 'calc' $script:SkdDefinition
    $xml = New-Object System.Xml.XmlDocument
    $xml.Load($c.Path)
    $cf = $xml.SelectSingleNode("//*[local-name()='calculatedField']")
    Assert-True ($null -ne $cf) 'no calculatedField emitted'
    # XSD CalculatedField: dataPath, expression, title, useRestriction, ..., appearance, availableValue, valueType.
    Assert-Equal 'dataPath|expression|title|useRestriction|appearance|valueType' ((Get-ChildElementNames $cf) -join '|') 'calculatedField child order'
    $flags = $cf.SelectSingleNode("*[local-name()='useRestriction']")
    Assert-Equal 'field|group' ((Get-ChildElementNames $flags) -join '|') 'useRestriction flag order'
}

Register-Case 'skd-compile: without settingsVariants the default variant selects the declared fields' {
    param($work)
    $c = Invoke-SkdCompile $work 'default' '{"dataSets":[{"name":"DS","query":"SELECT 1 AS A, 2 AS B","fields":["A","B #noField"]}]}'
    $xml = New-Object System.Xml.XmlDocument
    $xml.Load($c.Path)
    $settings = $xml.SelectSingleNode("//*[local-name()='settingsVariant']/*[local-name()='settings']")
    Assert-True ($null -ne $settings) 'no default variant'
    $fields = @($settings.SelectNodes("*[local-name()='selection']/*[local-name()='item']/*[local-name()='field']") | ForEach-Object { $_.InnerText })
    Assert-Equal 'A' ($fields -join '|') 'default selection (B is #noField)'
    $group = $settings.SelectSingleNode("*[local-name()='item']")
    Assert-True ($null -ne $group -and $group.GetAttribute('type', 'http://www.w3.org/2001/XMLSchema-instance') -eq 'dcsset:StructureItemGroup') 'default structure is not a detail-records group'
    Assert-True ($null -eq $group.SelectSingleNode("*[local-name()='groupItems']")) 'detail records must have no groupItems'
    Assert-True ($c.Run.StdOut -match '\[INFO\]') "no [INFO] hint about the built variant: $($c.Run.StdOut)"
}

Register-Case 'skd-edit: modify-filter and modify-dataParameter keep XSD order and replace every list value' {
    param($work)
    $c = Invoke-SkdCompile $work 'edit' $script:SkdDefinition
    foreach ($step in @(@('modify-filter', 'A = 2 @off'), @('modify-dataParameter', 'P = 5, 6, 7 @off'))) {
        $run = Invoke-Tool $SkdEdit @('-TemplatePath', $c.Path, '-Operation', $step[0], '-Value', $step[1]) $work
        Assert-Equal 0 $run.ExitCode "skd-edit $($step[0]): $($run.StdErr)"
    }
    $xml = New-Object System.Xml.XmlDocument
    $xml.Load($c.Path)
    $filter = $xml.SelectSingleNode("//*[local-name()='filter']/*[local-name()='item']")
    Assert-Equal 'use|left|comparisonType|right|userSettingID' ((Get-ChildElementNames $filter) -join '|') 'filter item order'
    $dp = $xml.SelectSingleNode("//*[local-name()='dataParameters']/*[local-name()='item']")
    Assert-Equal 'use|parameter|value|value|value|userSettingID' ((Get-ChildElementNames $dp) -join '|') 'data parameter order with a list'
    $types = @($dp.SelectNodes("*[local-name()='value']") | ForEach-Object { $_.GetAttribute('type', 'http://www.w3.org/2001/XMLSchema-instance') + '=' + $_.InnerText })
    Assert-Equal 'xs:decimal=5|xs:decimal=6|xs:decimal=7' ($types -join '|') 'list values, one element each, typed by the schema parameter'
    $run = Invoke-Tool $SkdEdit @('-TemplatePath', $c.Path, '-Operation', 'modify-dataParameter', '-Value', 'P = 8') $work
    Assert-Equal 0 $run.ExitCode "skd-edit modify-dataParameter: $($run.StdErr)"
    $xml.Load($c.Path)
    $values = @($xml.SelectNodes("//*[local-name()='dataParameters']/*[local-name()='item']/*[local-name()='value']") | ForEach-Object { $_.InnerText })
    Assert-Equal '8' ($values -join '|') 'every previous list value is removed'
}

Register-Case 'skd-validate: XSD directory from .dev.env V8_XSD_PATH, "XSD not checked" without schemas' {
    param($work)
    $c = Invoke-SkdCompile $work 'tmp' $script:SkdDefinition
    $tplDir = Join-Path $work 'src\Reports\R\Templates\T\Ext'
    New-Item -ItemType Directory -Path $tplDir -Force | Out-Null
    Copy-Item -LiteralPath $c.Path -Destination (Join-Path $tplDir 'Template.xml')
    [IO.File]::WriteAllText((Join-Path $work 'src\Configuration.xml'), '<?xml version="1.0" encoding="UTF-8"?><MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses" version="2.20"><Configuration/></MetaDataObject>', (New-Object Text.UTF8Encoding($true)))
    $tpl = 'src\Reports\R\Templates\T'
    Write-DevEnv $work "PREFIX=`n"
    $run = Invoke-Tool $SkdValidate @('-TemplatePath', $tpl) $work
    Assert-Equal 0 $run.ExitCode "skd-validate without schemas: $($run.StdOut)"
    Assert-True ($run.StdOut.Contains("XSD not checked: no schemas in '$(Join-Path $work '.v8-xsd')'")) "default directory not reported: $($run.StdOut)"
    # A permissive stand-in schema (not the platform XSD): enough to prove the directory is used.
    $xsdDir = Join-Path $work 'xsd\2.20'
    New-Item -ItemType Directory -Path $xsdDir -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $xsdDir 'dcs.xsd'), '<?xml version="1.0" encoding="UTF-8"?><xs:schema xmlns:xs="http://www.w3.org/2001/XMLSchema" targetNamespace="http://v8.1c.ru/8.1/data-composition-system/schema" elementFormDefault="qualified"><xs:complexType name="DataCompositionSchema"><xs:sequence><xs:any processContents="lax" minOccurs="0" maxOccurs="unbounded"/></xs:sequence></xs:complexType></xs:schema>', (New-Object Text.UTF8Encoding($false)))
    Write-DevEnv $work "V8_XSD_PATH=xsd`n"
    $run = Invoke-Tool $SkdValidate @('-TemplatePath', $tpl, '-Detailed') $work
    Assert-Equal 0 $run.ExitCode "skd-validate with schemas: $($run.StdOut)"
    Assert-True ($run.StdOut -match 'XSD 2\.20: order, types and values OK') "the V8_XSD_PATH schemas were not used: $($run.StdOut)"
    Assert-True (-not $run.StdOut.Contains('XSD not checked')) "XSD reported as not checked: $($run.StdOut)"
}

Register-Case 'v8-xsd-fetch: the target comes from .dev.env V8_XSD_PATH and is checked before any network call' {
    param($work)
    $blocked = Join-Path $work 'blocked'
    [IO.File]::WriteAllText($blocked, 'x')
    Write-DevEnv $work "V8_XSD_PATH=blocked`n"
    $run = Invoke-Tool $XsdFetch @('-Versions', '2.20') $work
    Assert-Equal 1 $run.ExitCode "v8-xsd-fetch on a file target: $($run.StdOut)"
    Assert-True ($run.StdOut.Contains($blocked)) "the .dev.env target is not named: $($run.StdOut)"
    $run = Invoke-Tool $XsdFetch @('-Versions', '2.x') $work
    Assert-Equal 1 $run.ExitCode 'an invalid format version is refused'
    Assert-True ($run.StdOut.Contains('2.x')) "the invalid version is not named: $($run.StdOut)"
}

# ---------------------------------------------------------------- MXL: spreadsheet layouts

$MxlCompile   = Join-Path $ToolsDir '1c-mxl-compile\scripts\mxl-compile.ps1'
$MxlDecompile = Join-Path $ToolsDir '1c-mxl-decompile\scripts\mxl-decompile.ps1'
$MxlValidate  = Join-Path $ToolsDir '1c-mxl-validate\scripts\mxl-validate.ps1'
$MxlRender    = Join-Path $ToolsDir '1c-mxl-render\scripts\mxl-render.ps1'
$MxlRenderSkipReason = if (-not $WindowsHost) { 'mxl-render requires Windows GDI+ (System.Drawing).' } else { '' }

function Get-PngSize([string]$Path) {
    Add-Type -AssemblyName System.Drawing
    $img = [System.Drawing.Image]::FromFile($Path)
    try { return [pscustomobject]@{ Width = $img.Width; Height = $img.Height } } finally { $img.Dispose() }
}

# ARGB values of a picture region, row by row.
function Get-PngRegion([string]$Path, [int]$X, [int]$Y, [int]$W, [int]$H) {
    Add-Type -AssemblyName System.Drawing
    $bmp = New-Object System.Drawing.Bitmap($Path)
    try {
        $data = $bmp.LockBits((New-Object System.Drawing.Rectangle($X, $Y, $W, $H)), 'ReadOnly', 'Format32bppArgb')
        $px = New-Object int[] ($W * $H)
        for ($row = 0; $row -lt $H; $row++) {
            [System.Runtime.InteropServices.Marshal]::Copy([IntPtr]($data.Scan0.ToInt64() + $row * $data.Stride), $px, $row * $W, $W)
        }
        $bmp.UnlockBits($data)
        return ,$px
    } finally { $bmp.Dispose() }
}

function Get-PixelDiffCount([int[]]$A, [int[]]$B) {
    $n = 0
    for ($i = 0; $i -lt $A.Length; $i++) { if ($A[$i] -ne $B[$i]) { $n++ } }
    return $n
}

function Write-MxlJson([string]$Path, [string]$Json) {
    New-Item -ItemType Directory -Path (Split-Path $Path -Parent) -Force | Out-Null
    [System.IO.File]::WriteAllText($Path, $Json, (New-Object System.Text.UTF8Encoding($false)))
}

function Read-MxlXml([string]$Path) {
    $doc = New-Object System.Xml.XmlDocument
    try { $doc.Load($Path) } catch { Fail "$Path is not well-formed XML: $($_.Exception.Message)" }
    $ns = New-Object System.Xml.XmlNamespaceManager($doc.NameTable)
    $ns.AddNamespace('d', 'http://v8.1c.ru/8.2/data/spreadsheet')
    return [pscustomobject]@{ Doc = $doc; Ns = $ns }
}

Register-Case 'mxl-compile: parameter, detail, area name and font face are XML-escaped (#121)' {
    param($Work)
    $json = Join-Path $Work 'escape.json'
    Write-MxlJson $json @'
{ "columns": 2,
  "fonts": { "odd": { "face": "Face \"Q\" & <Co>", "size": 9 } },
  "styles": { "s": { "font": "odd" } },
  "areas": [ { "name": "Area&<1>", "rows": [
    [ { "style": "s", "param": "Discount <> 0 & Total", "detail": "Ref<&>" }, { "detail": "A & B" } ] ] } ] }
'@
    $out = Join-Path $Work 'Tpl\Ext\Template.xml'
    $run = Invoke-Tool $MxlCompile @('-JsonPath', $json, '-OutputPath', $out) $Work
    Assert-Equal 0 $run.ExitCode "mxl-compile (stderr: $($run.StdErr))"
    $x = Read-MxlXml $out
    Assert-Equal 'Discount <> 0 & Total' $x.Doc.SelectSingleNode('//d:parameter', $x.Ns).InnerText 'parameter'
    $details = @($x.Doc.SelectNodes('//d:detailParameter', $x.Ns) | ForEach-Object { $_.InnerText })
    Assert-Equal 'Ref<&>|A & B' ($details -join '|') 'detailParameter (the second one is a details-only cell)'
    Assert-Equal 'Area&<1>' $x.Doc.SelectSingleNode('//d:namedItem/d:name', $x.Ns).InnerText 'area name'
    Assert-Equal 'Face "Q" & <Co>' $x.Doc.SelectSingleNode('//d:font', $x.Ns).GetAttribute('faceName') 'faceName'
    $val = Invoke-Tool $MxlValidate @('-TemplatePath', $out) $Work
    Assert-Equal 0 $val.ExitCode "mxl-validate (stdout: $($val.StdOut))"
}

Register-Case 'mxl-compile: a missing destination directory is created' {
    param($Work)
    Write-MxlJson (Join-Path $Work 'small.json') '{ "columns": 1, "areas": [ { "name": "A", "rows": [ ["x"] ] } ] }'
    $run = Invoke-Tool $MxlCompile @('-JsonPath', 'small.json', '-OutputPath', 'Templates\New\Ext\Template.xml') $Work
    Assert-Equal 0 $run.ExitCode "relative path into a new tree (stderr: $($run.StdErr))"
    Assert-True (Test-Path -LiteralPath (Join-Path $Work 'Templates\New\Ext\Template.xml')) 'relative output not written'
    $abs = Join-Path $Work 'deep\a\b\Template.xml'
    $run = Invoke-Tool $MxlCompile @('-JsonPath', 'small.json', '-OutputPath', $abs) $Work
    Assert-Equal 0 $run.ExitCode "absolute path into a new tree (stderr: $($run.StdErr))"
    Assert-True (Test-Path -LiteralPath $abs) 'absolute output not written'
}

Register-Case 'mxl-decompile: an absolute -OutputPath is written where it points' {
    param($Work)
    Write-MxlJson (Join-Path $Work 'small.json') '{ "columns": 2, "areas": [ { "name": "A", "rows": [ ["x", "{P}"] ] } ] }'
    $tpl = Join-Path $Work 'Template.xml'
    $run = Invoke-Tool $MxlCompile @('-JsonPath', 'small.json', '-OutputPath', $tpl) $Work
    Assert-Equal 0 $run.ExitCode "mxl-compile (stderr: $($run.StdErr))"
    # Run from a different directory: the old code glued the absolute path onto the cwd.
    $cwd = Join-Path $Work 'elsewhere'
    New-Item -ItemType Directory -Path $cwd -Force | Out-Null
    $outJson = Join-Path $Work 'decompiled.json'
    $run = Invoke-Tool $MxlDecompile @('-TemplatePath', $tpl, '-OutputPath', $outJson) $cwd
    Assert-Equal 0 $run.ExitCode "mxl-decompile (stderr: $($run.StdErr))"
    Assert-True (Test-Path -LiteralPath $outJson) 'JSON not written at the absolute path'
    $dsl = Get-Content -LiteralPath $outJson -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-Equal 2 $dsl.columns 'decompiled columns'
}

Register-Case 'mxl round trip: header/footer, input-field cells and one row group rebuild byte-for-byte' {
    param($Work)
    Write-MxlJson (Join-Path $Work 'layout.json') @'
{ "columns": 3,
  "header": { "center": "Page [&PageNumber] of [&PagesTotal]" },
  "footer": { "right": "Signed", "startPage": 2 },
  "printSettings": { "pageOrientation": "Landscape" },
  "areas": [
    { "name": "Head", "rows": [ ["Item", "Qty", "Done"] ] },
    { "name": "Row", "rows": [ [ "{Item}",
        { "valueType": "Number(10,2)", "value": 1.5 },
        { "valueType": "Boolean", "controlType": "checkbox" } ] ] } ],
  "rowGroups": [ { "rows": 2 } ] }
'@
    $first = Join-Path $Work 'first\Template.xml'
    $run = Invoke-Tool $MxlCompile @('-JsonPath', 'layout.json', '-OutputPath', $first) $Work
    Assert-Equal 0 $run.ExitCode "first compile (stderr: $($run.StdErr))"
    $back = Join-Path $Work 'back.json'
    $run = Invoke-Tool $MxlDecompile @('-TemplatePath', $first, '-OutputPath', $back) $Work
    Assert-Equal 0 $run.ExitCode "decompile (a single row group used to throw; stderr: $($run.StdErr))"
    $dsl = Get-Content -LiteralPath $back -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-Equal 'Page [&PageNumber] of [&PagesTotal]' $dsl.header.center 'header kept'
    Assert-Equal 'Signed' $dsl.footer.right 'footer kept'
    $cells = @($dsl.areas | Where-Object { $_.name -eq 'Row' } | ForEach-Object { $_.rows } | ForEach-Object { $_ } | Where-Object { $_.valueType })
    Assert-Equal 'Number(10,2)|Boolean' (($cells | ForEach-Object { $_.valueType }) -join '|') 'input-field types kept'
    Assert-Equal 'checkbox' ($cells | Where-Object { $_.valueType -eq 'Boolean' }).controlType 'controlType kept'
    Assert-Equal 1 @($dsl.rowGroups).Count 'row group kept'
    $second = Join-Path $Work 'second\Template.xml'
    $run = Invoke-Tool $MxlCompile @('-JsonPath', $back, '-OutputPath', $second) $Work
    Assert-Equal 0 $run.ExitCode "second compile (stderr: $($run.StdErr))"
    Assert-Equal ([System.Convert]::ToBase64String([System.IO.File]::ReadAllBytes($first))) `
        ([System.Convert]::ToBase64String([System.IO.File]::ReadAllBytes($second))) 'decompile -> compile changed the bytes'
}

Register-Case 'mxl round trip: whole columns and rows, exceptions, layout IDs and a missing start cell' {
    param($Work)
    Write-MxlJson (Join-Path $Work 'merges.json') @'
{ "columns": 7, "columnSets": { "alt": { "columns": 7 } },
  "columnMerges": [ { "cols": "2-4", "exceptRows": [1, "1-1"] }, { "cols": "6-7", "columnSet": "alt" } ],
  "rowMerges": [ { "rows": "3-4", "exceptCols": [2, 7] } ],
  "mergedRanges": [ { "rows": 2, "cols": "5-6" } ],
  "verticalUnmerges": [ { "row": 2, "cols": "6-7", "columnSet": "alt" } ],
  "horizontalUnmerges": [ { "rows": "1-2", "col": 7 } ],
  "areas": [
    { "name": "Head", "rows": [["N", "Price", "Qty", "Total", "Unit", "Code", "Kind"]] },
    { "name": "Line", "rows": [["1", "Item", null, null, null, "Code", ""]] },
    { "name": "Block", "rows": [["3", "A", "B", "C", "D", "E", "F"], [null, "G", null, null, null, null, "H"]] },
    { "name": "End", "columnSet": "alt", "rows": [["1", "2", "3", "4", "5", "6"]] } ] }
'@
    $first = Join-Path $Work 'first\Template.xml'
    $run = Invoke-Tool $MxlCompile @('-JsonPath', 'merges.json', '-OutputPath', $first) $Work
    Assert-Equal 0 $run.ExitCode "compile merges ($($run.StdErr))"
    $x = Read-MxlXml $first
    Assert-Equal 2 $x.Doc.SelectNodes('//d:merge[d:r="-1"]', $x.Ns).Count 'whole column ranges'
    Assert-Equal 1 $x.Doc.SelectNodes('//d:merge[d:c="-1"]', $x.Ns).Count 'whole row ranges'
    Assert-Equal 2 $x.Doc.SelectNodes('//d:verticalUnmerge', $x.Ns).Count 'deduplicated row exceptions and layout exception'
    Assert-Equal 3 $x.Doc.SelectNodes('//d:horizontalUnmerge', $x.Ns).Count 'column exceptions and standalone exception'
    $run = Invoke-Tool $MxlValidate @('-TemplatePath', $first) $Work
    Assert-Equal 0 $run.ExitCode "validate merges ($($run.StdOut))"
    $run = Invoke-Tool $MxlDecompile @('-TemplatePath', $first) $Work
    Assert-Equal 0 $run.ExitCode "decompile merges ($($run.StdErr))"
    $dsl = $run.StdOut | ConvertFrom-Json
    Assert-Equal '1' ($dsl.columnMerges[0].exceptRows -join ',') 'exceptRows'
    Assert-Equal '2,7' ($dsl.rowMerges[0].exceptCols -join ',') 'exceptCols'
    Assert-Equal '5-6' $dsl.mergedRanges[0].cols 'unbound range'
    Assert-True ([bool]$dsl.columnMerges[1].columnSet) 'missing column layout'
    Assert-Equal $dsl.columnMerges[1].columnSet $dsl.verticalUnmerges[0].columnSet 'layout exception kept separately'
    Assert-Equal '1-2' $dsl.horizontalUnmerges[0].rows 'standalone horizontal exception'
    Write-MxlJson (Join-Path $Work 'back.json') $run.StdOut
    $second = Join-Path $Work 'second\Template.xml'
    $run = Invoke-Tool $MxlCompile @('-JsonPath', 'back.json', '-OutputPath', $second) $Work
    Assert-Equal 0 $run.ExitCode "recompile merges ($($run.StdErr))"
    Assert-Equal (Get-FileHash $first).Hash (Get-FileHash $second).Hash 'merge round trip changed XML'
}

Register-Case 'mxl-validate: report an out-of-bounds exception in a file in the current directory' {
    param($Work)
    Write-MxlJson (Join-Path $Work 'bad.json') @'
{ "columns": 2, "columnMerges": [ { "cols": "1-2", "exceptRows": [3] } ],
  "areas": [ { "name": "Line", "rows": [["Item"]] } ] }
'@
    $run = Invoke-Tool $MxlCompile @('-JsonPath', 'bad.json', '-OutputPath', 'bad.xml') $Work
    Assert-Equal 0 $run.ExitCode "compile test input ($($run.StdErr))"
    $run = Invoke-Tool $MxlValidate @('-TemplatePath', 'bad.xml') $Work
    Assert-True ($run.ExitCode -ne 0) 'out-of-bounds row accepted'
    Assert-True ($run.StdOut.Contains('VerticalUnmerge at row=2, col=0: row >= height (1)')) "wrong error ($($run.StdOut) $($run.StdErr))"
}

Register-Case 'mxl round trip: Columns namedArea with beginColumn=-1 survives decompile and compile' {
    param($Work)
    Write-MxlJson (Join-Path $Work 'cols-sentinel.json') @'
{ "columns": 4, "columnSets": { "alt": { "columns": 4 } },
  "areas": [
    { "name": "Head", "rows": [["A", "B", "C", "D"]] },
    { "name": "Line", "rows": [["1", "2", "3", "4"]] }
  ],
  "namedAreas": [
    { "name": "FromStart", "cols": "0-3" },
    { "name": "FirstCol", "cols": "0-1", "columnSet": "alt" },
    { "name": "RectNorm", "rows": "1-2", "cols": "0-2" }
  ] }
'@
    $first = Join-Path $Work 'first\Template.xml'
    $run = Invoke-Tool $MxlCompile @('-JsonPath', 'cols-sentinel.json', '-OutputPath', $first) $Work
    Assert-Equal 0 $run.ExitCode "compile sentinel cols ($($run.StdErr))"
    $x = Read-MxlXml $first
    $naStart = $x.Doc.SelectSingleNode('//d:namedItem[d:name="FromStart"]/d:area', $x.Ns)
    Assert-Equal 'Columns' $naStart.SelectSingleNode('d:type', $x.Ns).InnerText 'FromStart type'
    Assert-Equal '-1' $naStart.SelectSingleNode('d:beginRow', $x.Ns).InnerText 'FromStart beginRow'
    Assert-Equal '-1' $naStart.SelectSingleNode('d:endRow', $x.Ns).InnerText 'FromStart endRow'
    Assert-Equal '-1' $naStart.SelectSingleNode('d:beginColumn', $x.Ns).InnerText 'FromStart beginColumn'
    Assert-Equal '2' $naStart.SelectSingleNode('d:endColumn', $x.Ns).InnerText 'FromStart endColumn'
    $naFirst = $x.Doc.SelectSingleNode('//d:namedItem[d:name="FirstCol"]/d:area', $x.Ns)
    Assert-Equal 'Columns' $naFirst.SelectSingleNode('d:type', $x.Ns).InnerText 'FirstCol type'
    Assert-Equal '-1' $naFirst.SelectSingleNode('d:beginColumn', $x.Ns).InnerText 'FirstCol beginColumn'
    Assert-Equal '0' $naFirst.SelectSingleNode('d:endColumn', $x.Ns).InnerText 'FirstCol endColumn'
    Assert-True ([bool]$naFirst.SelectSingleNode('d:columnsID', $x.Ns)) 'FirstCol columnsID'
    $naRect = $x.Doc.SelectSingleNode('//d:namedItem[d:name="RectNorm"]/d:area', $x.Ns)
    Assert-Equal 'Rectangle' $naRect.SelectSingleNode('d:type', $x.Ns).InnerText 'RectNorm type'
    Assert-Equal '0' $naRect.SelectSingleNode('d:beginColumn', $x.Ns).InnerText 'RectNorm beginColumn normalized'
    Assert-Equal '1' $naRect.SelectSingleNode('d:endColumn', $x.Ns).InnerText 'RectNorm endColumn'
    $run = Invoke-Tool $MxlValidate @('-TemplatePath', $first) $Work
    Assert-Equal 0 $run.ExitCode "validate sentinel cols ($($run.StdOut))"
    $run = Invoke-Tool $MxlDecompile @('-TemplatePath', $first) $Work
    Assert-Equal 0 $run.ExitCode "decompile sentinel cols ($($run.StdErr))"
    $dsl = $run.StdOut | ConvertFrom-Json
    $dStart = @($dsl.namedAreas | Where-Object { $_.name -eq 'FromStart' })[0]
    $dFirst = @($dsl.namedAreas | Where-Object { $_.name -eq 'FirstCol' })[0]
    $dRect  = @($dsl.namedAreas | Where-Object { $_.name -eq 'RectNorm' })[0]
    Assert-Equal '0-3' $dStart.cols 'decompiled FromStart cols'
    Assert-Equal '0-1' $dFirst.cols 'decompiled FirstCol cols'
    Assert-True ([bool]$dFirst.columnSet) 'decompiled FirstCol columnSet'
    Assert-Equal '1-2' $dRect.cols 'decompiled RectNorm cols'
    Write-MxlJson (Join-Path $Work 'back.json') $run.StdOut
    $second = Join-Path $Work 'second\Template.xml'
    $run = Invoke-Tool $MxlCompile @('-JsonPath', 'back.json', '-OutputPath', $second) $Work
    Assert-Equal 0 $run.ExitCode "recompile sentinel cols ($($run.StdErr))"
    Assert-Equal (Get-FileHash $first).Hash (Get-FileHash $second).Hash 'Columns beginColumn=-1 round trip changed XML'
}

Register-Case 'mxl-compile: reject standalone zero and 0-0 in namedAreas cols' {
    param($Work)
    foreach ($pair in @(
        @{ File = 'zero-str.json';  Spec = '"0"';   Msg = 'namedAreas: ''cols'' range is reversed "0": namedAreas[1] "Zero"' },
        @{ File = 'zero-num.json';  Spec = '0';     Msg = 'namedAreas: ''cols'' range is reversed "0": namedAreas[1] "Zero"' },
        @{ File = 'zero-pair.json'; Spec = '"0-0"'; Msg = 'namedAreas: ''cols'' range is reversed "0-0": namedAreas[1] "Zero"' }
    )) {
        Write-MxlJson (Join-Path $Work $pair.File) ("{ `"columns`": 3, `"areas`": [{ `"rows`": [[`"A`", `"B`", `"C`"]] }], `"namedAreas`": [{ `"name`": `"Zero`", `"cols`": $($pair.Spec) }] }")
        $run = Invoke-Tool $MxlCompile @('-JsonPath', $pair.File, '-OutputPath', 'out.xml') $Work
        Assert-Equal 1 $run.ExitCode "$($pair.File) must fail"
        Assert-True ($run.StdErr.Contains($pair.Msg)) "wrong error for $($pair.File): $($run.StdErr)"
    }
    Write-MxlJson (Join-Path $Work 'rows-zero.json') '{ "columns": 2, "areas": [{ "rows": [["A", "B"], ["C", "D"]] }], "namedAreas": [{ "name": "R", "rows": "0-2" }] }'
    $okOut = Join-Path $Work 'rows-ok.xml'
    $run = Invoke-Tool $MxlCompile @('-JsonPath', 'rows-zero.json', '-OutputPath', $okOut) $Work
    Assert-Equal 0 $run.ExitCode "rows 0-2 must normalize to 1-2 ($($run.StdErr))"
    $naR = (Read-MxlXml $okOut).Doc.SelectSingleNode('//d:namedItem[d:name="R"]/d:area', (Read-MxlXml $okOut).Ns)
    Assert-Equal 'Rows' $naR.SelectSingleNode('d:type', (Read-MxlXml $okOut).Ns).InnerText 'rows 0-2 type'
    Assert-Equal '0' $naR.SelectSingleNode('d:beginRow', (Read-MxlXml $okOut).Ns).InnerText 'rows 0-2 beginRow'
    Assert-Equal '1' $naR.SelectSingleNode('d:endRow', (Read-MxlXml $okOut).Ns).InnerText 'rows 0-2 endRow'
}

Register-Case 'mxl-compile: printSettings sits after the named items, where the platform writes it' {
    param($Work)
    Write-MxlJson (Join-Path $Work 'print.json') @'
{ "columns": 2, "printSettings": { "topMargin": 500 },
  "areas": [ { "name": "A", "rows": [ [ { "span": 2, "text": "x" } ] ] } ] }
'@
    $out = Join-Path $Work 'Template.xml'
    $run = Invoke-Tool $MxlCompile @('-JsonPath', 'print.json', '-OutputPath', $out) $Work
    Assert-Equal 0 $run.ExitCode "mxl-compile (stderr: $($run.StdErr))"
    $names = @((Read-MxlXml $out).Doc.DocumentElement.ChildNodes | Where-Object { $_.NodeType -eq 'Element' } | ForEach-Object { $_.LocalName })
    $at = [array]::IndexOf($names, 'printSettings')
    Assert-True ($at -gt [array]::LastIndexOf($names, 'merge')) "printSettings before merge: $($names -join ',')"
    Assert-True ($at -gt [array]::LastIndexOf($names, 'namedItem')) "printSettings before namedItem: $($names -join ',')"
    Assert-True ($at -lt [array]::IndexOf($names, 'format')) "printSettings after the format palette: $($names -join ',')"
}

Register-Case 'mxl-compile: enums are checked case-insensitively, legacy style keys still map' {
    param($Work)
    Write-MxlJson (Join-Path $Work 'bad.json') '{ "columns": 1, "styles": { "s": { "valign": "middle" } }, "areas": [ { "rows": [ [ { "style": "s", "text": "x" } ] ] } ] }'
    $run = Invoke-Tool $MxlCompile @('-JsonPath', 'bad.json', '-OutputPath', 'bad\Template.xml') $Work
    Assert-Equal 1 $run.ExitCode 'an unknown enum value must fail'
    Assert-True ($run.StdErr -match 'verticalAlignment') "stderr does not name the property: $($run.StdErr)"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $Work 'bad\Template.xml'))) 'a failed compile wrote a file'

    Write-MxlJson (Join-Path $Work 'legacy.json') @'
{ "columns": 1,
  "styles": { "old": { "align": "right", "valign": "bottom", "wrap": true, "border": "all", "borderWidth": "thick" },
              "new": { "horizontalAlignment": "CENTER" } },
  "areas": [ { "rows": [ [ { "style": "old", "text": "a" } ], [ { "style": "new", "text": "b" } ] ] } ] }
'@
    $out = Join-Path $Work 'legacy\Template.xml'
    $run = Invoke-Tool $MxlCompile @('-JsonPath', 'legacy.json', '-OutputPath', $out) $Work
    Assert-Equal 0 $run.ExitCode "legacy spellings (stderr: $($run.StdErr))"
    $text = [System.IO.File]::ReadAllText($out)
    foreach ($want in @('<horizontalAlignment>Right</horizontalAlignment>', '<verticalAlignment>Bottom</verticalAlignment>',
            '<textPlacement>Wrap</textPlacement>', '<horizontalAlignment>Center</horizontalAlignment>', '<line width="2" gap="false">')) {
        Assert-True ($text.Contains($want)) "missing $want"
    }
}

Register-Case 'mxl-compile: a control kind in the base64 control key is refused' {
    param($Work)
    Write-MxlJson (Join-Path $Work 'ctl.json') '{ "columns": 1, "areas": [ { "rows": [ [ { "valueType": "Boolean", "control": "checkbox" } ] ] } ] }'
    $run = Invoke-Tool $MxlCompile @('-JsonPath', 'ctl.json', '-OutputPath', 'ctl\Template.xml') $Work
    Assert-Equal 1 $run.ExitCode 'control: checkbox must fail'
    Assert-True ($run.StdErr -match 'controlType') "stderr does not point at controlType: $($run.StdErr)"
}

Register-Case 'support guard: mxl-compile refuses a locked owner before creating the template directory' {
    param($Work)
    Copy-Fixture 'on-support' $Work "`n"
    Write-MxlJson (Join-Path $Work 'small.json') '{ "columns": 1, "areas": [ { "rows": [ ["x"] ] } ] }'
    $out = Join-Path $Work 'Catalogs\Locked\Templates\Print\Ext\Template.xml'
    $run = Invoke-Tool $MxlCompile @('-JsonPath', 'small.json', '-OutputPath', $out) $Work
    Assert-True ($run.ExitCode -ne 0) 'guard let a compile under a locked object through'
    Assert-True ($run.StdErr -match 'support-guard') "stderr does not name the guard: $($run.StdErr)"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $Work 'Catalogs\Locked'))) 'the refused compile created the template directory'
}

Register-Case 'mxl-render: whole layout, named areas (Rows, Columns, Rectangle, Rows|Columns) and -MaxWidth' {
    param($Work)
    Write-MxlJson (Join-Path $Work 'layout.json') @'
{ "columns": 6, "page": "A4-portrait",
  "columnWidths": { "1": "1x", "2": "5x", "3": "1.5x", "4": "2x", "5": "2.5x", "6": "3x" },
  "styles": { "b": { "border": "Solid" } },
  "areas": [
    { "name": "Header", "rows": [ [ { "span": 6, "text": "Invoice Title" } ] ] },
    { "name": "Row", "rows": [ { "rowStyle": "b", "cells": ["1", "{Item}", "pcs", "{Qty}", "{Price}", "{Amount}"] } ] },
    { "name": "Totals", "rows": [
      [ null, null, null, null, "Total:", "{TotalSum}" ],
      [ null, null, null, null, "Payable:", "{PaySum}" ] ] } ],
  "namedAreas": [
    { "name": "MoneyCols", "cols": "5-6" },
    { "name": "TotalsBox", "rows": "3-4", "cols": "5-6" } ],
  "printSettings": { "pageOrientation": "Portrait", "fitToPage": true } }
'@
    $tpl = Join-Path $Work 'Documents\Order\Templates\PrintForm\Ext\Template.xml'
    $cmp = Invoke-Tool $MxlCompile @('-JsonPath', 'layout.json', '-OutputPath', $tpl) $Work
    Assert-Equal 0 $cmp.ExitCode "mxl-compile (stderr: $($cmp.StdErr))"

    $wholePng = Join-Path $Work 'whole.png'
    $rWhole = Invoke-Tool $MxlRender @('-TemplatePath', $tpl, '-OutputPath', $wholePng) $Work
    Assert-Equal 0 $rWhole.ExitCode "whole render (stderr: $($rWhole.StdErr))"
    Assert-True ($rWhole.StdOut -match '=== MXL render: Order\.PrintForm ===') "label: $($rWhole.StdOut)"
    Assert-True ($rWhole.StdOut -match 'Rows drawn: 1-4 of 4') "whole rows: $($rWhole.StdOut)"
    $szWhole = Get-PngSize $wholePng

    $rowsPng = Join-Path $Work 'rows.png'
    $rRows = Invoke-Tool $MxlRender @('-TemplatePath', $tpl, '-Area', 'Header', '-OutputPath', $rowsPng) $Work
    Assert-Equal 0 $rRows.ExitCode "Rows area (stderr: $($rRows.StdErr))"
    Assert-True ($rRows.StdOut -match 'Rows drawn: 1-1 of 4 \(area Header, Rows\)') "Rows output: $($rRows.StdOut)"
    $szRows = Get-PngSize $rowsPng
    Assert-Equal $szWhole.Width $szRows.Width 'Rows area should preserve full layout width'
    Assert-True ($szRows.Height -lt $szWhole.Height) "Rows area height $($szRows.Height) not smaller than whole $($szWhole.Height)"

    $colsPng = Join-Path $Work 'cols.png'
    $rCols = Invoke-Tool $MxlRender @('-TemplatePath', $tpl, '-Area', 'MoneyCols', '-OutputPath', $colsPng) $Work
    Assert-Equal 0 $rCols.ExitCode "Columns area (stderr: $($rCols.StdErr))"
    Assert-True ($rCols.StdOut -match 'Columns drawn: 5-6 of 6') "Columns output: $($rCols.StdOut)"
    $szCols = Get-PngSize $colsPng
    Assert-True ($szCols.Width -lt $szWhole.Width) "Columns area width $($szCols.Width) not cropped from whole $($szWhole.Width)"
    Assert-Equal $szWhole.Height $szCols.Height 'Columns area should keep full layout height'

    $rectPng = Join-Path $Work 'rect.png'
    $rRect = Invoke-Tool $MxlRender @('-TemplatePath', $tpl, '-Area', 'TotalsBox', '-OutputPath', $rectPng) $Work
    Assert-Equal 0 $rRect.ExitCode "Rectangle area (stderr: $($rRect.StdErr))"
    Assert-True ($rRect.StdOut -match 'Rows drawn: 3-4 of 4 \(area TotalsBox, Rectangle\)') "Rectangle rows: $($rRect.StdOut)"
    Assert-True ($rRect.StdOut -match 'Columns drawn: 5-6 of 6') "Rectangle cols: $($rRect.StdOut)"
    $szRect = Get-PngSize $rectPng
    Assert-True ($szRect.Width -lt $szWhole.Width -and $szRect.Height -lt $szWhole.Height) "Rectangle not cropped on both axes: $($szRect.Width)x$($szRect.Height) vs $($szWhole.Width)x$($szWhole.Height)"

    $intPng = Join-Path $Work 'intersect.png'
    $rInt = Invoke-Tool $MxlRender @('-TemplatePath', $tpl, '-Area', 'row|moneycols', '-OutputPath', $intPng) $Work
    Assert-Equal 0 $rInt.ExitCode "Intersection area (stderr: $($rInt.StdErr))"
    Assert-True ($rInt.StdOut -match 'Rows drawn: 2-2 of 4 \(area Row\|MoneyCols, Intersection\)') "Intersection rows: $($rInt.StdOut)"
    Assert-True ($rInt.StdOut -match 'Columns drawn: 5-6 of 6') "Intersection cols: $($rInt.StdOut)"
    $szInt = Get-PngSize $intPng
    Assert-True ($szInt.Width -lt $szWhole.Width -and $szInt.Height -lt $szRect.Height) "Intersection bounds: $($szInt.Width)x$($szInt.Height)"

    $maxWPng = Join-Path $Work 'maxw.png'
    $rMaxW = Invoke-Tool $MxlRender @('-TemplatePath', $tpl, '-MaxWidth', '400', '-OutputPath', $maxWPng) $Work
    Assert-Equal 0 $rMaxW.ExitCode "-MaxWidth render (stderr: $($rMaxW.StdErr))"
    Assert-True ($rMaxW.StdOut -match 'Scale: zoomed to \d+(\.\d+)?x to fit -MaxWidth 400 px') "Scale line: $($rMaxW.StdOut)"
    $szMaxW = Get-PngSize $maxWPng
    Assert-True ($szMaxW.Width -le 400) "MaxWidth 400 exceeded: $($szMaxW.Width) px"
} -SkipReason $MxlRenderSkipReason

Register-Case 'mxl-render: -MaxWidth holds for the real canvas width, an impossible limit is refused without PNG' {
    param($Work)
    $cells = (1..200 | ForEach-Object { "`"c$_`"" }) -join ','
    Write-MxlJson (Join-Path $Work 'wide.json') "{ `"columns`": 200, `"defaultWidth`": 72, `"areas`": [ { `"name`": `"W`", `"rows`": [ [$cells], [$cells], [$cells] ] } ] }"
    $tpl = Join-Path $Work 'wide\Ext\Template.xml'
    Assert-Equal 0 (Invoke-Tool $MxlCompile @('-JsonPath', 'wide.json', '-OutputPath', $tpl) $Work).ExitCode 'compile wide'

    $png = Join-Path $Work 'w200.png'
    $r = Invoke-Tool $MxlRender @('-TemplatePath', $tpl, '-MaxWidth', '200', '-OutputPath', $png) $Work
    Assert-Equal 1 $r.ExitCode "a limit the smallest scale cannot meet must exit 1 (stdout: $($r.StdOut))"
    Assert-True ($r.StdErr -match 'too wide for -MaxWidth 200 px') "stderr: $($r.StdErr)"
    Assert-True (-not (Test-Path -LiteralPath $png)) 'the refused run wrote a PNG'

    foreach ($limit in 300, 777) {
        $png = Join-Path $Work "w$limit.png"
        $r = Invoke-Tool $MxlRender @('-TemplatePath', $tpl, '-MaxWidth', "$limit", '-OutputPath', $png) $Work
        Assert-Equal 0 $r.ExitCode "-MaxWidth $limit (stderr: $($r.StdErr))"
        $width = (Get-PngSize $png).Width
        Assert-True ($width -le $limit -and $width -ge $limit * 0.95) "-MaxWidth ${limit}: the picture is $width px wide"
    }
} -SkipReason $MxlRenderSkipReason

# At -MaxHeight 200 no visible row fits: exit 1, no PNG, and the height named in the message is the
# exact boundary - the first visible row is in the picture there and not one pixel below.
function Assert-MaxHeightBoundary([string]$Work, [string]$Name, [int]$Row, [string]$Json, [string[]]$More = @()) {
    Write-MxlJson (Join-Path $Work "$Name.json") $Json
    $tpl = Join-Path $Work "$Name\Ext\Template.xml"
    Assert-Equal 0 (Invoke-Tool $MxlCompile @('-JsonPath', "$Name.json", '-OutputPath', $tpl) $Work).ExitCode "compile $Name"

    $need = 0
    foreach ($step in 'limit 200', 'one pixel less', 'boundary') {
        $limit = switch ($step) { 'limit 200' { 200 } 'one pixel less' { $need - 1 } 'boundary' { $need } }
        $png = Join-Path $Work "$Name-$limit.png"
        $r = Invoke-Tool $MxlRender (@('-TemplatePath', $tpl, '-MaxHeight', "$limit", '-OutputPath', $png) + $More) $Work
        if ($step -ne 'boundary') {
            Assert-Equal 1 $r.ExitCode "$Name, ${step}: the run must exit 1 (stdout: $($r.StdOut))"
            Assert-True (-not (Test-Path -LiteralPath $png)) "$Name, ${step}: the refused run wrote a PNG"
            Assert-True ($r.StdErr -match "row $Row take (\d+) px") "$Name, $step stderr: $($r.StdErr)"
            if ($need) { Assert-Equal $need ([int]$Matches[1]) "$Name, ${step}: the named height changed" }
            $need = [int]$Matches[1]
            Assert-True ($need -gt 201) "${Name}: the layout must need more than 201 px, got $need"
            continue
        }
        Assert-Equal 0 $r.ExitCode "$Name at $need px (stderr: $($r.StdErr))"
        Assert-True ($r.StdOut -match "Rows drawn: 1-$Row of") "${Name}: $($r.StdOut)"
        $sz = Get-PngSize $png
        Assert-Equal $need $sz.Height "${Name}: picture height"
        $black = [System.Drawing.Color]::Black.ToArgb()
        $ink = @((Get-PngRegion $png 0 0 $sz.Width $sz.Height) | Where-Object { $_ -eq $black }).Count
        Assert-True ($ink -gt 5) "${Name}: the row is not in the picture ($ink black px)"
    }
}

Register-Case 'mxl-render: a -MaxHeight below the first visible row is refused, the named height fits it' {
    param($Work)
    Assert-MaxHeightBoundary $Work 'row' 1 '{ "columns": 2, "areas": [ { "name": "A", "rows": [ { "height": 528, "cells": ["XXX", "YYY"] } ] } ] }' @('-Area', 'A')
    Assert-MaxHeightBoundary $Work 'hidden' 2 '{ "columns": 2, "areas": [ { "name": "A", "rows": [ { "hidden": true, "cells": ["h", "h"] }, { "height": 900, "cells": ["XXX", "YYY"] } ] } ] }'
} -SkipReason $MxlRenderSkipReason

Register-Case 'mxl-render: a -MaxHeight below the headers is refused, with hidden first rows too' {
    param($Work)
    # Three lanes of column areas at -Zoom 4 are higher than 200 px by themselves.
    $named = '"namedAreas": [ { "name": "C2", "cols": "1-2" }, { "name": "C3", "cols": "1-3" }, { "name": "C4", "cols": "1-4" } ]'
    $hidden = '{ "hidden": true, "cells": ["h", "h", "h", "h"] }'
    Assert-MaxHeightBoundary $Work 'lanes' 1 "{ `"columns`": 4, `"areas`": [ { `"name`": `"A`", `"rows`": [ [`"XXX`", `"Y`", `"Z`", `"W`"] ] } ], $named }" @('-Area', 'A', '-Zoom', '4')
    Assert-MaxHeightBoundary $Work 'lanes-hidden' 3 "{ `"columns`": 4, `"areas`": [ { `"name`": `"A`", `"rows`": [ $hidden, $hidden, [`"XXX`", `"Y`", `"Z`", `"W`"] ] } ], $named }" @('-Area', 'A', '-Zoom', '4')
} -SkipReason $MxlRenderSkipReason

Register-Case 'mxl-render: a slice of hidden rows only is refused without PNG' {
    param($Work)
    Write-MxlJson (Join-Path $Work 'allhidden.json') '{ "columns": 2, "areas": [ { "name": "H", "rows": [ { "hidden": true, "cells": ["h", "h"] }, { "hidden": true, "cells": ["h", "h"] } ] }, { "name": "V", "rows": [ ["X", "Y"] ] } ] }'
    $tpl = Join-Path $Work 'allhidden\Ext\Template.xml'
    Assert-Equal 0 (Invoke-Tool $MxlCompile @('-JsonPath', 'allhidden.json', '-OutputPath', $tpl) $Work).ExitCode 'compile allhidden'
    $png = Join-Path $Work 'h.png'
    $r = Invoke-Tool $MxlRender @('-TemplatePath', $tpl, '-Area', 'H', '-OutputPath', $png) $Work
    Assert-Equal 1 $r.ExitCode "hidden rows only (stdout: $($r.StdOut))"
    Assert-True ($r.StdErr -match 'Every row to draw is hidden \(rows 1-2\)') "stderr: $($r.StdErr)"
    Assert-True (-not (Test-Path -LiteralPath $png)) 'the refused run wrote a PNG'
    $r = Invoke-Tool $MxlRender @('-TemplatePath', $tpl, '-OutputPath', $png) $Work
    Assert-Equal 0 $r.ExitCode "the whole layout has a visible row (stderr: $($r.StdErr))"
    Assert-True ($r.StdOut -match '2 hidden row\(s\) left out') "hidden rows are not reported: $($r.StdOut)"
} -SkipReason $MxlRenderSkipReason

Register-Case 'mxl-render: merged text and drawings cut by an area or by -MaxHeight keep their place' {
    param($Work)
    # Five rows of 60 px, six columns of 70 px: whole pixels, so a slice must repeat its strip of
    # the whole picture. Frame runs from row 2 to row 4; Edge ends past the last column.
    Write-MxlJson (Join-Path $Work 'cut.json') @'
{ "columns": 6, "defaultWidth": 80,
  "styles": { "t": { "verticalAlignment": "Top", "border": "Solid" }, "c": { "verticalAlignment": "Center", "border": "Solid" }, "b": { "verticalAlignment": "Bottom", "border": "Solid" } },
  "areas": [
    { "name": "R1", "rows": [ { "height": 180, "cells": [ { "rowspan": 5, "style": "t", "text": "TTT" }, { "rowspan": 5, "style": "c", "text": "CCC" }, { "rowspan": 5, "style": "b", "text": "BBB" } ] } ] },
    { "name": "R2", "rows": [ { "height": 180, "cells": [] } ] },
    { "name": "R3", "rows": [ { "height": 180, "cells": [] } ] },
    { "name": "R4", "rows": [ { "height": 180, "cells": [] } ] },
    { "name": "R5", "rows": [ { "height": 180, "cells": [] } ] } ],
  "drawings": [
    { "type": "Rectangle", "name": "Frame", "begin": { "row": 2, "col": 4, "dy": 60 }, "end": { "row": 4, "col": 6, "dy": 60, "dx": 40 } },
    { "type": "Rectangle", "name": "Edge", "begin": { "row": 1, "col": 5 }, "end": { "row": 3, "col": 7 } } ] }
'@
    $tpl = Join-Path $Work 'cut\Ext\Template.xml'
    Assert-Equal 0 (Invoke-Tool $MxlCompile @('-JsonPath', 'cut.json', '-OutputPath', $tpl) $Work).ExitCode 'compile cut'

    $whole = Join-Path $Work 'whole.png'
    $r = Invoke-Tool $MxlRender @('-TemplatePath', $tpl, '-OutputPath', $whole) $Work
    Assert-Equal 0 $r.ExitCode "whole (stderr: $($r.StdErr))"
    Assert-True ($r.StdOut -match '\(2 in view\)') "whole drawings: $($r.StdOut)"
    $size = Get-PngSize $whole
    $left = $size.Width - 8 - 420; $top = $size.Height - 8 - 300

    # First row (0-based), rows, drawings in view.
    $slices = @(
        @{ Name = 'R2'; Row = 1; Rows = 1; View = 2; More = @('-Area', 'R2') },
        @{ Name = 'R3'; Row = 2; Rows = 1; View = 1; More = @('-Area', 'R3') },
        @{ Name = 'R4'; Row = 3; Rows = 1; View = 1; More = @('-Area', 'R4') },
        @{ Name = 'R5'; Row = 4; Rows = 1; View = 0; More = @('-Area', 'R5') },
        @{ Name = 'MaxHeight'; Row = 0; Rows = 2; View = 2; More = @('-MaxHeight', '203') })
    foreach ($s in $slices) {
        $png = Join-Path $Work "$($s.Name).png"
        $r = Invoke-Tool $MxlRender (@('-TemplatePath', $tpl, '-OutputPath', $png) + $s.More) $Work
        Assert-Equal 0 $r.ExitCode "$($s.Name) (stderr: $($r.StdErr))"
        Assert-True ($r.StdOut -match "\($($s.View) in view\)") "$($s.Name): expected $($s.View) drawing(s) in view: $($r.StdOut)"
        $sz = Get-PngSize $png
        $h = 60 * $s.Rows
        $sx = $sz.Width - 8 - 420; $sy = $sz.Height - 8 - $h
        # Columns 1-3 hold the merges, the last 50 px the right edges of both drawings. The labels
        # in between are left out: they move to the visible corner. A few pixels are GDI+ noise.
        foreach ($strip in @(@{ X = 0; W = 209 }, @{ X = 370; W = 51 })) {
            $want = Get-PngRegion $whole ($left + $strip.X) ($top + 60 * $s.Row + 1) $strip.W ($h - 1)
            $got = Get-PngRegion $png ($sx + $strip.X) ($sy + 1) $strip.W ($h - 1)
            $diff = Get-PixelDiffCount $want $got
            Assert-True ($diff -le 8) "$($s.Name): $diff pixels differ from the whole picture at x $($strip.X)"
        }
        if ($s.Name -eq 'MaxHeight') { Assert-True ($sz.Height -le 203) "-MaxHeight 203: the picture is $($sz.Height) px high" }
        if ($s.Name -in 'R2', 'R3') {
            $white = [System.Drawing.Color]::White.ToArgb()
            $ink = @((Get-PngRegion $png ($sx + 75) ($sy + 5) 60 50) | Where-Object { $_ -ne $white }).Count
            if ($s.Name -eq 'R3') { Assert-True ($ink -gt 20) "centred text is missing from the middle row ($ink px)" }
            else { Assert-Equal 0 $ink 'centred text was moved into a row it does not reach' }
        }
    }
} -SkipReason $MxlRenderSkipReason

Register-Case 'mxl-render: missing area, empty named areas and NamedItemDrawing fail cleanly without writing PNG' {
    param($Work)
    Write-MxlJson (Join-Path $Work 'with-drawing.json') @'
{ "columns": 2,
  "areas": [ { "name": "Head", "rows": [ ["A", "B"] ] } ],
  "drawings": [ { "type": "Rectangle", "name": "StampBox", "begin": { "row": 1, "col": 1 }, "end": { "row": 1, "col": 2, "dy": 40 } } ] }
'@
    $tpl1 = Join-Path $Work 't1\Ext\Template.xml'
    Assert-Equal 0 (Invoke-Tool $MxlCompile @('-JsonPath', 'with-drawing.json', '-OutputPath', $tpl1) $Work).ExitCode 'compile t1'

    $badPng1 = Join-Path $Work 'bad1.png'
    $r1 = Invoke-Tool $MxlRender @('-TemplatePath', $tpl1, '-Area', 'NoSuchArea', '-OutputPath', $badPng1) $Work
    Assert-Equal 1 $r1.ExitCode 'unknown area must exit 1'
    Assert-True ($r1.StdErr -match "Area 'NoSuchArea' not found\. Named areas: Head") "stderr: $($r1.StdErr)"
    Assert-True (-not (Test-Path -LiteralPath $badPng1)) 'unknown area must not write PNG'

    $badPng2 = Join-Path $Work 'bad2.png'
    $r2 = Invoke-Tool $MxlRender @('-TemplatePath', $tpl1, '-Area', 'StampBox', '-OutputPath', $badPng2) $Work
    Assert-Equal 1 $r2.ExitCode 'NamedItemDrawing passed to -Area must exit 1'
    Assert-True ($r2.StdErr -match 'NamedItemDrawing') "stderr: $($r2.StdErr)"
    Assert-True (-not (Test-Path -LiteralPath $badPng2)) 'NamedItemDrawing error must not write PNG'

    Write-MxlJson (Join-Path $Work 'no-areas.json') '{ "columns": 1, "areas": [ { "rows": [ ["Only"] ] } ] }'
    $tpl2 = Join-Path $Work 't2\Ext\Template.xml'
    Assert-Equal 0 (Invoke-Tool $MxlCompile @('-JsonPath', 'no-areas.json', '-OutputPath', $tpl2) $Work).ExitCode 'compile t2'

    $badPng3 = Join-Path $Work 'bad3.png'
    $r3 = Invoke-Tool $MxlRender @('-TemplatePath', $tpl2, '-Area', 'Anything', '-OutputPath', $badPng3) $Work
    Assert-Equal 1 $r3.ExitCode 'missing area on empty-areas template must exit 1'
    Assert-True ($r3.StdErr -match 'Named areas: \(none\)') "stderr: $($r3.StdErr)"
    Assert-True (-not (Test-Path -LiteralPath $badPng3)) 'empty-areas error must not write PNG'
} -SkipReason $MxlRenderSkipReason

Register-Case 'mxl-render: EDT Template.mxlx paths (.mxlx, folder, .mdo, label) and binary .mxl refusal' {
    param($Work)
    Write-MxlJson (Join-Path $Work 'edt.json') '{ "columns": 2, "areas": [ { "name": "Head", "rows": [ ["Col1", "{Val}"] ] } ] }'
    $rawXml = Join-Path $Work 'raw\Template.xml'
    Assert-Equal 0 (Invoke-Tool $MxlCompile @('-JsonPath', 'edt.json', '-OutputPath', $rawXml) $Work).ExitCode 'compile edt sample'

    $edtObjDir = Join-Path $Work 'edt\src\Documents\Order\Templates\PrintForm'
    New-Item -ItemType Directory -Path $edtObjDir -Force | Out-Null
    $edtMxlx = Join-Path $edtObjDir 'Template.mxlx'
    $edtMdo  = Join-Path $edtObjDir 'PrintForm.mdo'
    Copy-Item -LiteralPath $rawXml -Destination $edtMxlx -Force
    [System.IO.File]::WriteAllText($edtMdo, '<?xml version="1.0" encoding="UTF-8"?><mdclass:Template xmlns:mdclass="http://g5.1c.ru/v8/dt/metadata/mdclass"><name>PrintForm</name></mdclass:Template>', (New-Object System.Text.UTF8Encoding($false)))

    $edtCtDir = Join-Path $Work 'edt\src\CommonTemplates\SharedTpl'
    New-Item -ItemType Directory -Path $edtCtDir -Force | Out-Null
    $edtCtMxlx = Join-Path $edtCtDir 'Template.mxlx'
    Copy-Item -LiteralPath $rawXml -Destination $edtCtMxlx -Force

    # The default output is %TEMP%\mxl-render\<label>.png, shared by every run on the machine:
    # the child gets a temp directory of its own, so nobody's previews are overwritten or removed.
    $childTemp = Join-Path $Work 'tmp'
    New-Item -ItemType Directory -Path $childTemp -Force | Out-Null
    $defOut1 = Join-Path $childTemp 'mxl-render\Order.PrintForm.png'
    $defOut2 = Join-Path $childTemp 'mxl-render\SharedTpl.png'
    $savedTemp = $env:TEMP; $savedTmp = $env:TMP
    try {
        $env:TEMP = $childTemp; $env:TMP = $childTemp
        $rDirect = Invoke-Tool $MxlRender @('-TemplatePath', $edtMxlx) $Work
        Assert-Equal 0 $rDirect.ExitCode "EDT direct .mxlx (stderr: $($rDirect.StdErr))"
        Assert-True ($rDirect.StdOut -match '=== MXL render: Order\.PrintForm ===') "EDT owner label: $($rDirect.StdOut)"
        Assert-True (Test-Path -LiteralPath $defOut1) "default PNG not at Order.PrintForm.png: $($rDirect.StdOut)"

        $rCommon = Invoke-Tool $MxlRender @('-TemplatePath', $edtCtMxlx) $Work
        Assert-Equal 0 $rCommon.ExitCode "EDT CommonTemplate .mxlx (stderr: $($rCommon.StdErr))"
        Assert-True ($rCommon.StdOut -match '=== MXL render: SharedTpl ===') "EDT CommonTemplate label: $($rCommon.StdOut)"
        Assert-True (Test-Path -LiteralPath $defOut2) "default PNG not at SharedTpl.png: $($rCommon.StdOut)"
    } finally {
        $env:TEMP = $savedTemp; $env:TMP = $savedTmp
    }

    $dirPng = Join-Path $Work 'edt-dir.png'
    $rDir = Invoke-Tool $MxlRender @('-TemplatePath', $edtObjDir, '-Area', 'Head', '-OutputPath', $dirPng) $Work
    Assert-Equal 0 $rDir.ExitCode "EDT directory resolve (stderr: $($rDir.StdErr))"
    Assert-True (Test-Path -LiteralPath $dirPng) 'EDT directory render did not write PNG'

    $mdoPng = Join-Path $Work 'edt-mdo.png'
    $rMdo = Invoke-Tool $MxlRender @('-TemplatePath', $edtMdo, '-OutputPath', $mdoPng) $Work
    Assert-Equal 0 $rMdo.ExitCode "EDT .mdo descriptor resolve (stderr: $($rMdo.StdErr))"
    Assert-True (Test-Path -LiteralPath $mdoPng) 'EDT .mdo render did not write PNG'

    $byNamePng = Join-Path $Work 'edt-byname.png'
    $rName = Invoke-Tool $MxlRender @('-ProcessorName', 'Order', '-TemplateName', 'PrintForm', '-SrcDir', (Join-Path $Work 'edt\src\Documents'), '-OutputPath', $byNamePng) $Work
    Assert-Equal 0 $rName.ExitCode "EDT name-based resolve (stderr: $($rName.StdErr))"
    Assert-True (Test-Path -LiteralPath $byNamePng) 'EDT name-based render did not write PNG'

    # A bare file name has no parent directory: every redirect must fall back to the current one.
    $cfgTplDir = Join-Path $Work 'cfg\Documents\Order\Templates'
    $cfgExtDir = Join-Path $cfgTplDir 'PrintForm\Ext'
    New-Item -ItemType Directory -Path $cfgExtDir -Force | Out-Null
    Copy-Item -LiteralPath $rawXml -Destination (Join-Path $cfgExtDir 'Template.xml') -Force
    [System.IO.File]::WriteAllText((Join-Path $cfgTplDir 'PrintForm.xml'), '<?xml version="1.0" encoding="UTF-8"?><MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses"/>', (New-Object System.Text.UTF8Encoding($false)))
    $bareCases = @(
        @{ Name = 'PrintForm.mdo'; Cwd = $edtObjDir },
        @{ Name = 'PrintForm.xml'; Cwd = $cfgTplDir },
        @{ Name = 'Template.xml';  Cwd = (Join-Path $cfgTplDir 'PrintForm') }
    )
    foreach ($bare in $bareCases) {
        $barePng = Join-Path $Work "bare-$($bare.Name).png"
        $rBare = Invoke-Tool $MxlRender @('-TemplatePath', $bare.Name, '-OutputPath', $barePng) $bare.Cwd
        Assert-Equal 0 $rBare.ExitCode "bare $($bare.Name) from its own directory (stderr: $($rBare.StdErr))"
        Assert-True ($rBare.StdOut -match '=== MXL render: Order\.PrintForm ===') "bare $($bare.Name) label: $($rBare.StdOut)"
        Assert-True (Test-Path -LiteralPath $barePng) "bare $($bare.Name) did not write PNG"
    }

    $binMxl = Join-Path $FixturesDir 'repo-ops\report-history-audit.mxl'
    $binPng = Join-Path $Work 'bin.png'
    $rBin = Invoke-Tool $MxlRender @('-TemplatePath', $binMxl, '-OutputPath', $binPng) $Work
    Assert-Equal 1 $rBin.ExitCode 'binary MOXCEL .mxl must exit 1'
    Assert-True ($rBin.StdErr -match 'Binary \.mxl \(MOXCEL\) is not supported') "binary .mxl stderr: $($rBin.StdErr)"
    Assert-True (-not (Test-Path -LiteralPath $binPng)) 'binary .mxl refusal must not write PNG'
} -SkipReason $MxlRenderSkipReason

Register-Case 'mxl-render: Columns area with beginColumn=-1 crops, intersects and labels columns like 1-N' {
    param($Work)
    $xmlHeader = @'
<?xml version="1.0" encoding="UTF-8"?>
<document xmlns="http://v8.1c.ru/8.2/data/spreadsheet" xmlns:v8="http://v8.1c.ru/8.1/data/core" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
	<columns><size>4</size></columns>
	<rowsItem><index>0</index><row>
		<c><c><tl><v8:item><v8:lang>ru</v8:lang><v8:content>C1</v8:content></v8:item></tl></c></c>
		<c><c><tl><v8:item><v8:lang>ru</v8:lang><v8:content>C2</v8:content></v8:item></tl></c></c>
		<c><c><tl><v8:item><v8:lang>ru</v8:lang><v8:content>C3</v8:content></v8:item></tl></c></c>
		<c><c><tl><v8:item><v8:lang>ru</v8:lang><v8:content>C4</v8:content></v8:item></tl></c></c>
	</row></rowsItem>
	<rowsItem><index>1</index><row>
		<c><c><parameter>P1</parameter></c></c>
		<c><c><parameter>P2</parameter></c></c>
		<c><c><parameter>P3</parameter></c></c>
		<c><c><parameter>P4</parameter></c></c>
	</row></rowsItem>
	<height>2</height>
	<namedItem xsi:type="NamedItemCells"><name>Head</name><area><type>Rows</type><beginRow>0</beginRow><endRow>0</endRow><beginColumn>-1</beginColumn><endColumn>-1</endColumn></area></namedItem>
	<namedItem xsi:type="NamedItemCells"><name>Line</name><area><type>Rows</type><beginRow>1</beginRow><endRow>1</endRow><beginColumn>-1</beginColumn><endColumn>-1</endColumn></area></namedItem>
'@
    $sentXml = $xmlHeader + @'
	<namedItem xsi:type="NamedItemCells"><name>Cols02</name><area><type>Columns</type><beginRow>-1</beginRow><endRow>-1</endRow><beginColumn>-1</beginColumn><endColumn>1</endColumn></area></namedItem>
</document>
'@
    $normXml = $xmlHeader + @'
	<namedItem xsi:type="NamedItemCells"><name>Cols02</name><area><type>Columns</type><beginRow>-1</beginRow><endRow>-1</endRow><beginColumn>0</beginColumn><endColumn>1</endColumn></area></namedItem>
</document>
'@
    $combXml = $xmlHeader + @'
	<namedItem xsi:type="NamedItemCells"><name>Cols02</name><area><type>Columns</type><beginRow>-1</beginRow><endRow>-1</endRow><beginColumn>-1</beginColumn><endColumn>1</endColumn></area></namedItem>
	<namedItem xsi:type="NamedItemCells"><name>Cols01</name><area><type>Columns</type><beginRow>-1</beginRow><endRow>-1</endRow><beginColumn>-1</beginColumn><endColumn>0</endColumn></area></namedItem>
	<namedItem xsi:type="NamedItemCells"><name>Cols12</name><area><type>Columns</type><beginRow>-1</beginRow><endRow>-1</endRow><beginColumn>0</beginColumn><endColumn>1</endColumn></area></namedItem>
	<namedItem xsi:type="NamedItemCells"><name>Cols34</name><area><type>Columns</type><beginRow>-1</beginRow><endRow>-1</endRow><beginColumn>2</beginColumn><endColumn>3</endColumn></area></namedItem>
	<namedItem xsi:type="NamedItemCells"><name>Box</name><area><type>Rectangle</type><beginRow>0</beginRow><endRow>1</endRow><beginColumn>2</beginColumn><endColumn>3</endColumn></area></namedItem>
	<namedItem xsi:type="NamedItemCells"><name>UnboundCols</name><area><type>Columns</type><beginRow>-1</beginRow><endRow>-1</endRow><beginColumn>-1</beginColumn><endColumn>-1</endColumn></area></namedItem>
</document>
'@
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $sentTpl = Join-Path $Work 'sent\Ext\Template.xml'
    $normTpl = Join-Path $Work 'norm\Ext\Template.xml'
    $combTpl = Join-Path $Work 'comb\Ext\Template.xml'
    foreach ($pair in @(@($sentTpl, $sentXml), @($normTpl, $normXml), @($combTpl, $combXml))) {
        New-Item -ItemType Directory -Path (Split-Path $pair[0] -Parent) -Force | Out-Null
        [System.IO.File]::WriteAllText($pair[0], $pair[1], $utf8NoBom)
    }

    # Whole layout: beginColumn=-1 must get the exact same top column-area label band as beginColumn=0.
    $sentWhole = Join-Path $Work 'sent-whole.png'
    $normWhole = Join-Path $Work 'norm-whole.png'
    Assert-Equal 0 (Invoke-Tool $MxlRender @('-TemplatePath', $sentTpl, '-OutputPath', $sentWhole) $Work).ExitCode 'render sent whole'
    Assert-Equal 0 (Invoke-Tool $MxlRender @('-TemplatePath', $normTpl, '-OutputPath', $normWhole) $Work).ExitCode 'render norm whole'
    $szSW = Get-PngSize $sentWhole; $szNW = Get-PngSize $normWhole
    Assert-Equal $szNW.Width $szSW.Width 'whole width with beginColumn=-1'
    Assert-Equal $szNW.Height $szSW.Height 'whole height with beginColumn=-1 (column label lane)'
    Assert-Equal 0 (Get-PixelDiffCount (Get-PngRegion $sentWhole 0 0 $szSW.Width $szSW.Height) (Get-PngRegion $normWhole 0 0 $szNW.Width $szNW.Height)) 'whole PNG differs between 0-2 and 1-2'

    # -Area for Columns 0-2 must crop to columns 1-2 and match 1-2 pixel-for-pixel (cells, col numbers, col area band).
    $sentArea = Join-Path $Work 'sent-area.png'
    $normArea = Join-Path $Work 'norm-area.png'
    $rSA = Invoke-Tool $MxlRender @('-TemplatePath', $sentTpl, '-Area', 'Cols02', '-OutputPath', $sentArea) $Work
    $rNA = Invoke-Tool $MxlRender @('-TemplatePath', $normTpl, '-Area', 'Cols02', '-OutputPath', $normArea) $Work
    Assert-Equal 0 $rSA.ExitCode "render sent -Area Cols02 ($($rSA.StdErr))"
    Assert-Equal 0 $rNA.ExitCode "render norm -Area Cols02 ($($rNA.StdErr))"
    Assert-True ($rSA.StdOut -match 'Rows drawn: 1-2 of 2 \(area Cols02, Columns\)') "sent -Area rows: $($rSA.StdOut)"
    Assert-True ($rSA.StdOut -match 'Columns drawn: 1-2 of 4') "sent -Area cols: $($rSA.StdOut)"
    $szSA = Get-PngSize $sentArea; $szNA = Get-PngSize $normArea
    Assert-True ($szSA.Width -lt $szSW.Width) "sent -Area Cols02 width $($szSA.Width) was not cropped from $($szSW.Width)"
    Assert-Equal $szNA.Width $szSA.Width 'cropped width 0-2 vs 1-2'
    Assert-Equal $szNA.Height $szSA.Height 'cropped height 0-2 vs 1-2'
    Assert-Equal 0 (Get-PixelDiffCount (Get-PngRegion $sentArea 0 0 $szSA.Width $szSA.Height) (Get-PngRegion $normArea 0 0 $szNA.Width $szNA.Height)) 'cropped PNG differs between 0-2 and 1-2'

    # Rows|Columns intersection with beginColumn=-1 must also crop columns 1-2 and match 1-2.
    $sentInt = Join-Path $Work 'sent-int.png'
    $normInt = Join-Path $Work 'norm-int.png'
    $rSI = Invoke-Tool $MxlRender @('-TemplatePath', $sentTpl, '-Area', 'Head|Cols02', '-OutputPath', $sentInt) $Work
    $rNI = Invoke-Tool $MxlRender @('-TemplatePath', $normTpl, '-Area', 'Head|Cols02', '-OutputPath', $normInt) $Work
    Assert-Equal 0 $rSI.ExitCode "render sent intersection ($($rSI.StdErr))"
    Assert-Equal 0 $rNI.ExitCode "render norm intersection ($($rNI.StdErr))"
    Assert-True ($rSI.StdOut -match 'Rows drawn: 1-1 of 2 \(area Head\|Cols02, Intersection\)') "sent intersection rows: $($rSI.StdOut)"
    Assert-True ($rSI.StdOut -match 'Columns drawn: 1-2 of 4') "sent intersection cols: $($rSI.StdOut)"
    $szSI = Get-PngSize $sentInt; $szNI = Get-PngSize $normInt
    Assert-Equal $szNI.Width $szSI.Width 'intersection width 0-2 vs 1-2'
    Assert-Equal $szNI.Height $szSI.Height 'intersection height 0-2 vs 1-2'
    Assert-Equal 0 (Get-PixelDiffCount (Get-PngRegion $sentInt 0 0 $szSI.Width $szSI.Height) (Get-PngRegion $normInt 0 0 $szNI.Width $szNI.Height)) 'intersection PNG differs between 0-2 and 1-2'

    # Single-column sentinel (0-1), ordinary Columns (1-2, 3-4), Rows, Rectangle, and unbounded (-1..-1) guard.
    $combWhole = Join-Path $Work 'comb-whole.png'
    Assert-Equal 0 (Invoke-Tool $MxlRender @('-TemplatePath', $combTpl, '-OutputPath', $combWhole) $Work).ExitCode 'render comb whole'
    $szCW = Get-PngSize $combWhole

    $rC01 = Invoke-Tool $MxlRender @('-TemplatePath', $combTpl, '-Area', 'Cols01', '-OutputPath', (Join-Path $Work 'comb-c01.png')) $Work
    Assert-Equal 0 $rC01.ExitCode "Cols01 ($($rC01.StdErr))"
    Assert-True ($rC01.StdOut -match 'Columns drawn: 1-1 of 4') "Cols01 output: $($rC01.StdOut)"
    Assert-True ((Get-PngSize (Join-Path $Work 'comb-c01.png')).Width -lt $szSA.Width) 'Cols01 should be narrower than Cols02'

    $rC12 = Invoke-Tool $MxlRender @('-TemplatePath', $combTpl, '-Area', 'Cols12', '-OutputPath', (Join-Path $Work 'comb-c12.png')) $Work
    Assert-Equal 0 $rC12.ExitCode "Cols12 ($($rC12.StdErr))"
    Assert-True ($rC12.StdOut -match 'Columns drawn: 1-2 of 4') "Cols12 output: $($rC12.StdOut)"

    $rC34 = Invoke-Tool $MxlRender @('-TemplatePath', $combTpl, '-Area', 'Cols34', '-OutputPath', (Join-Path $Work 'comb-c34.png')) $Work
    Assert-Equal 0 $rC34.ExitCode "Cols34 ($($rC34.StdErr))"
    Assert-True ($rC34.StdOut -match 'Columns drawn: 3-4 of 4') "Cols34 output: $($rC34.StdOut)"
    Assert-True ((Get-PngSize (Join-Path $Work 'comb-c34.png')).Width -lt $szCW.Width) 'Cols34 width not cropped'

    $rRow = Invoke-Tool $MxlRender @('-TemplatePath', $combTpl, '-Area', 'Head', '-OutputPath', (Join-Path $Work 'comb-row.png')) $Work
    Assert-Equal 0 $rRow.ExitCode "Head ($($rRow.StdErr))"
    Assert-True ($rRow.StdOut -match 'Rows drawn: 1-1 of 2 \(area Head, Rows\)') "Head output: $($rRow.StdOut)"
    Assert-True ($rRow.StdOut -notmatch 'Columns drawn:') "Rows area must not crop columns: $($rRow.StdOut)"
    Assert-Equal $szCW.Width (Get-PngSize (Join-Path $Work 'comb-row.png')).Width 'Rows area must keep full width'

    $rBox = Invoke-Tool $MxlRender @('-TemplatePath', $combTpl, '-Area', 'Box', '-OutputPath', (Join-Path $Work 'comb-box.png')) $Work
    Assert-Equal 0 $rBox.ExitCode "Box ($($rBox.StdErr))"
    Assert-True ($rBox.StdOut -match 'Rows drawn: 1-2 of 2 \(area Box, Rectangle\)') "Box rows: $($rBox.StdOut)"
    Assert-True ($rBox.StdOut -match 'Columns drawn: 3-4 of 4') "Box cols: $($rBox.StdOut)"

    $rUnb = Invoke-Tool $MxlRender @('-TemplatePath', $combTpl, '-Area', 'UnboundCols', '-OutputPath', (Join-Path $Work 'comb-unb.png')) $Work
    Assert-Equal 0 $rUnb.ExitCode "UnboundCols ($($rUnb.StdErr))"
    Assert-True ($rUnb.StdOut -notmatch 'Columns drawn:') "UnboundCols (-1..-1) must not emit reversed Columns drawn: $($rUnb.StdOut)"
    Assert-Equal $szCW.Width (Get-PngSize (Join-Path $Work 'comb-unb.png')).Width 'UnboundCols should keep full width'
} -SkipReason $MxlRenderSkipReason

# ---------------------------------------------------------------- meta-remove reference checks

function Write-RemoveTestFile([string]$Path, [string]$Text) {
    New-Item -ItemType Directory -Path (Split-Path $Path -Parent) -Force | Out-Null
    [System.IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding($true)))
}

function New-MetaRemoveDump([string]$Dir, [string]$ExtraProps = '', [string[]]$ChildEntries = @()) {
    $xmlns = 'xmlns="http://v8.1c.ru/8.3/MDClasses" xmlns:cfg="http://v8.1c.ru/8.1/data/enterprise/current-config" xmlns:v8="http://v8.1c.ru/8.1/data/core" xmlns:xr="http://v8.1c.ru/8.3/xcf/readable" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"'
    $childrenXml = if ($ChildEntries.Count -gt 0) {
        "`r`n" + (($ChildEntries | ForEach-Object { "`t`t`t$_" }) -join "`r`n") + "`r`n`t`t"
    } else { '' }
    $cfgXml = @"
<?xml version="1.0" encoding="UTF-8"?>
<MetaDataObject $xmlns version="2.17">
	<Configuration uuid="11111111-1111-4111-8111-111111111111">
		<Properties>
			<Name>ProbeCfg</Name>
			<Synonym/>
			<Comment/>
$ExtraProps
		</Properties>
		<ChildObjects>$childrenXml</ChildObjects>
	</Configuration>
</MetaDataObject>
"@
    Write-RemoveTestFile (Join-Path $Dir 'Configuration.xml') $cfgXml
}

Register-Case 'meta-remove: BSL references are matched case-insensitively with identifier boundaries' {
    param($Work)
    $tovar = [regex]::Unescape('\u0422\u043e\u0432\u0430\u0440')
    $tovarLower = [regex]::Unescape('\u0442\u043e\u0432\u0430\u0440')
    $spravochnikiLower = [regex]::Unescape('\u0441\u043f\u0440\u0430\u0432\u043e\u0447\u043d\u0438\u043a\u0438')
    $spravochnikLower = [regex]::Unescape('\u0441\u043f\u0440\u0430\u0432\u043e\u0447\u043d\u0438\u043a')
    $vybrat = [regex]::Unescape('\u0432\u044b\u0431\u0440\u0430\u0442\u044c * \u0438\u0437')
    $dump = Join-Path $Work 'cfg'
    New-MetaRemoveDump $dump '' @(
        "<Catalog>$tovar</Catalog>",
        '<Catalog>Items</Catalog>',
        '<Catalog>ItemsExtra</Catalog>',
        '<CommonModule>SyncMod</CommonModule>',
        '<CommonModule>Consumer</CommonModule>'
    )
    Write-RemoveTestFile (Join-Path $dump "Catalogs\$tovar.xml") "<MetaDataObject><Catalog><Properties><Name>$tovar</Name></Properties></Catalog></MetaDataObject>"
    Write-RemoveTestFile (Join-Path $dump 'Catalogs\Items.xml') '<MetaDataObject><Catalog><Properties><Name>Items</Name></Properties></Catalog></MetaDataObject>'
    Write-RemoveTestFile (Join-Path $dump 'Catalogs\Items\Ext\ObjectModule.bsl') '// self'
    Write-RemoveTestFile (Join-Path $dump 'Catalogs\ItemsExtra.xml') '<MetaDataObject><Catalog><Properties><Name>ItemsExtra</Name></Properties></Catalog></MetaDataObject>'
    Write-RemoveTestFile (Join-Path $dump 'Catalogs\ItemsExtra\Ext\ObjectModule.bsl') '// sibling'
    Write-RemoveTestFile (Join-Path $dump 'CommonModules\SyncMod.xml') '<MetaDataObject><CommonModule><Properties><Name>SyncMod</Name></Properties></CommonModule></MetaDataObject>'
    Write-RemoveTestFile (Join-Path $dump 'CommonModules\SyncMod\Ext\Module.bsl') '// sync'
    Write-RemoveTestFile (Join-Path $dump 'CommonModules\Consumer.xml') '<MetaDataObject><CommonModule><Properties><Name>Consumer</Name></Properties></CommonModule></MetaDataObject>'

    $consumerBsl = Join-Path $dump 'CommonModules\Consumer\Ext\Module.bsl'

    # 1. Lowercase Russian plural manager blocks Cyrillic catalog removal
    Write-RemoveTestFile $consumerBsl "Ref = ${spravochnikiLower}.${tovarLower}.EmptyRef();"
    $r1 = Invoke-Tool $MetaRemove @('-ConfigDir', $dump, '-Object', "Catalog.$tovar") $Work
    Assert-Equal 1 $r1.ExitCode "lowercase Cyrillic BSL manager should block removal: $($r1.StdOut)"
    Assert-True ($r1.StdOut -match 'Consumer\\Ext\\Module\.bsl') "expected Consumer module in report: $($r1.StdOut)"
    Assert-True (Test-Path -LiteralPath (Join-Path $dump "Catalogs\$tovar.xml")) 'blocked removal deleted XML'

    # 2. Lowercase Russian singular query blocks Cyrillic catalog removal
    Write-RemoveTestFile $consumerBsl "Q = `"$vybrat ${spravochnikLower}.${tovarLower}`";"
    $r2 = Invoke-Tool $MetaRemove @('-ConfigDir', $dump, '-Object', "Catalog.$tovar") $Work
    Assert-Equal 1 $r2.ExitCode "lowercase Cyrillic query should block removal: $($r2.StdOut)"

    # 3. Uppercase English plural manager blocks removal
    Write-RemoveTestFile $consumerBsl 'Ref = CATALOGS.ITEMS.EmptyRef();'
    $r3 = Invoke-Tool $MetaRemove @('-ConfigDir', $dump, '-Object', 'Catalog.Items') $Work
    Assert-Equal 1 $r3.ExitCode "uppercase English BSL manager should block removal: $($r3.StdOut)"

    # 4. Sibling directory with shared prefix (Catalogs\ItemsExtra\) is NOT skipped as own dir
    Write-RemoveTestFile $consumerBsl '// clean'
    Write-RemoveTestFile (Join-Path $dump 'Catalogs\ItemsExtra\Ext\ObjectModule.bsl') 'Ref = catalogs.items.EmptyRef();'
    $r4 = Invoke-Tool $MetaRemove @('-ConfigDir', $dump, '-Object', 'Catalog.Items') $Work
    Assert-Equal 1 $r4.ExitCode "sibling directory ItemsExtra referencing Items must block: $($r4.StdOut)"
    Assert-True ($r4.StdOut -match 'ItemsExtra\\Ext\\ObjectModule\.bsl') "expected ItemsExtra module in report: $($r4.StdOut)"

    # 5. Lowercase CommonModule call blocks removal
    Write-RemoveTestFile (Join-Path $dump 'Catalogs\ItemsExtra\Ext\ObjectModule.bsl') '// clean'
    Write-RemoveTestFile $consumerBsl 'syncmod.Run();'
    $r5 = Invoke-Tool $MetaRemove @('-ConfigDir', $dump, '-Object', 'CommonModule.SyncMod') $Work
    Assert-Equal 1 $r5.ExitCode "lowercase CommonModule call should block removal: $($r5.StdOut)"

    # 6. Identifier boundary check: longer names and dotted properties do NOT falsely block
    Write-RemoveTestFile $consumerBsl "A = catalogs.itemsextra.EmptyRef();`r`nB = mysyncmod.Run();`r`nC = Obj.SyncMod.Prop;"
    $r6 = Invoke-Tool $MetaRemove @('-ConfigDir', $dump, '-Object', 'Catalog.Items') $Work
    Assert-Equal 0 $r6.ExitCode "boundary collision on ItemsExtra should not block Items: $($r6.StdOut) $($r6.StdErr)"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $dump 'Catalogs\Items.xml'))) 'Catalog.Items XML was not deleted'

    $r7 = Invoke-Tool $MetaRemove @('-ConfigDir', $dump, '-Object', 'CommonModule.SyncMod') $Work
    Assert-Equal 0 $r7.ExitCode "boundary collision on mysyncmod / Obj.SyncMod should not block SyncMod: $($r7.StdOut) $($r7.StdErr)"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $dump 'CommonModules\SyncMod.xml'))) 'CommonModule.SyncMod XML was not deleted'
}

Register-Case 'meta-remove: derived XML types block deletion (*Manager, *List, *Selection, *RecordSet, *TabularSection, Characteristic)' {
    param($Work)
    $dump = Join-Path $Work 'cfg'
    New-MetaRemoveDump $dump '' @(
        '<Catalog>Items</Catalog>',
        '<Catalog>ItemsExtra</Catalog>',
        '<InformationRegister>Rates</InformationRegister>',
        '<ChartOfCharacteristicTypes>ExtraDims</ChartOfCharacteristicTypes>',
        '<Constant>MainCurrency</Constant>',
        '<DataProcessor>Holder</DataProcessor>'
    )
    Write-RemoveTestFile (Join-Path $dump 'Catalogs\Items.xml') '<MetaDataObject><Catalog><Properties><Name>Items</Name></Properties></Catalog></MetaDataObject>'
    Write-RemoveTestFile (Join-Path $dump 'Catalogs\ItemsExtra.xml') '<MetaDataObject><Catalog><Properties><Name>ItemsExtra</Name></Properties></Catalog></MetaDataObject>'
    Write-RemoveTestFile (Join-Path $dump 'InformationRegisters\Rates.xml') '<MetaDataObject><InformationRegister><Properties><Name>Rates</Name></Properties></InformationRegister></MetaDataObject>'
    Write-RemoveTestFile (Join-Path $dump 'ChartsOfCharacteristicTypes\ExtraDims.xml') '<MetaDataObject><ChartOfCharacteristicTypes><Properties><Name>ExtraDims</Name></Properties></ChartOfCharacteristicTypes></MetaDataObject>'
    Write-RemoveTestFile (Join-Path $dump 'Constants\MainCurrency.xml') '<MetaDataObject><Constant><Properties><Name>MainCurrency</Name></Properties></Constant></MetaDataObject>'
    $holderForm = Join-Path $dump 'DataProcessors\Holder\Forms\Main\Ext\Form.xml'

    foreach ($derived in @(
        @{ Obj = 'Catalog.Items'; XmlType = 'cfg:CatalogManager.Items'; Pat = 'CatalogManager.Items' },
        @{ Obj = 'Catalog.Items'; XmlType = 'cfg:CatalogList.Items'; Pat = 'CatalogList.Items' },
        @{ Obj = 'Catalog.Items'; XmlType = 'cfg:CatalogSelection.Items'; Pat = 'CatalogSelection.Items' },
        @{ Obj = 'Catalog.Items'; XmlType = 'cfg:CatalogTabularSection.Items.Lines'; Pat = 'CatalogTabularSection.Items' },
        @{ Obj = 'InformationRegister.Rates'; XmlType = 'cfg:InformationRegisterRecordSet.Rates'; Pat = 'InformationRegisterRecordSet.Rates' },
        @{ Obj = 'InformationRegister.Rates'; XmlType = 'cfg:InformationRegisterRecordManager.Rates'; Pat = 'InformationRegisterRecordManager.Rates' },
        @{ Obj = 'ChartOfCharacteristicTypes.ExtraDims'; XmlType = 'cfg:Characteristic.ExtraDims'; Pat = 'Characteristic.ExtraDims' },
        @{ Obj = 'Constant.MainCurrency'; XmlType = 'cfg:ConstantValueManager.MainCurrency'; Pat = 'ConstantValueManager.MainCurrency' }
    )) {
        Write-RemoveTestFile $holderForm "<Form><Attributes><Attribute><Type><v8:Type>$($derived.XmlType)</v8:Type></Type></Attribute></Attributes></Form>"
        $res = Invoke-Tool $MetaRemove @('-ConfigDir', $dump, '-Object', $derived.Obj) $Work
        Assert-Equal 1 $res.ExitCode "derived XML type $($derived.XmlType) should block $($derived.Obj): $($res.StdOut)"
        Assert-True ($res.StdOut.Contains($derived.Pat)) "expected pattern $($derived.Pat) in output: $($res.StdOut)"
    }

    # Boundary check: CatalogManager.ItemsExtra must not block Catalog.Items
    Write-RemoveTestFile $holderForm '<Form><Attributes><Attribute><Type><v8:Type>cfg:CatalogManager.ItemsExtra</v8:Type></Type></Attribute></Attributes></Form>'
    $ok = Invoke-Tool $MetaRemove @('-ConfigDir', $dump, '-Object', 'Catalog.Items') $Work
    Assert-Equal 0 $ok.ExitCode "CatalogManager.ItemsExtra should not block Catalog.Items: $($ok.StdOut) $($ok.StdErr)"
}

Register-Case 'meta-remove: -Force never bypasses protected references, including UUID-only forms and subsystem content' {
    param($Work)
    $dump = Join-Path $Work 'cfg'
    $cmd = '12345678-1234-4567-89ab-123456789abc'
    $pic = 'abcdef01-1234-4567-89ab-123456789abc'
    $cases = @(
        @{ Kind='CommonCommand'; Uuid=$cmd; Ref="0:$cmd" }
        @{ Kind='CommonPicture'; Uuid=$pic; Ref="0:$pic" }
        @{ Kind='Style'; Ref='<DefaultStyle>Style.Target' }
        @{ Kind='PaletteColor'; Ref='pal:Target' }
        @{ Kind='StyleItem'; Ref='style:Target' }
        @{ Kind='CommonAttribute'; Ref='CommonAttribute.Target' }
        @{ Kind='FunctionalOption'; Ref='FunctionalOption.Target' }
        @{ Kind='FunctionalOptionsParameter'; Ref='FunctionalOptionsParameter.Target' }
        @{ Kind='XDTOPackage'; Ref='XDTOPackage.Target' }
        @{ Kind='Subsystem'; Ref='Subsystem.Target' }
    )
    $children = foreach ($item in $cases) { "<$($item.Kind)>Target</$($item.Kind)>" }
    New-MetaRemoveDump $dump '<DefaultStyle>Style.Target</DefaultStyle>' $children
    foreach ($item in $cases) {
        $id = if ($item.Uuid) { $item.Uuid } else { [guid]::NewGuid() }
        $kind = $item.Kind
        Write-RemoveTestFile (Join-Path $dump "$($kind)s\Target.xml") "<MetaDataObject><$kind uuid='$id'/></MetaDataObject>"
    }
    $form = Join-Path $dump 'CommonForms\Other\Ext\Form.xml'
    Write-RemoveTestFile $form "<Form xmlns:xr='urn:probe'><CommandName>0:$($cmd.ToUpperInvariant())</CommandName><xr:Ref>0:$pic</xr:Ref></Form>"
    Write-RemoveTestFile (Join-Path $dump 'Styles\Other.xml') '<Values><Color>PAL:target</Color><Text>style:Target</Text></Values>'
    Write-RemoveTestFile (Join-Path $dump 'Subsystems\Other.xml') '<Content>CommonAttribute.Target</Content>'
    Write-RemoveTestFile (Join-Path $dump 'Roles\Other\Ext\Rights.xml') '<Names>FunctionalOptionsParameter.Target XDTOPackage.Target Subsystem.Target</Names>'
    Write-RemoveTestFile (Join-Path $dump 'Ext\Module.bsl') 'FunctionalOption.Target'
    $snapshot = Get-TreeSnapshot $dump
    foreach ($item in $cases) {
        $target = "$($item.Kind).Target"
        $run = Invoke-Tool $MetaRemove @('-ConfigDir', $dump, '-Object', $target, '-Force') $Work
        Assert-Equal 1 $run.ExitCode "$target should block -Force: $($run.StdOut) $($run.StdErr)"
        Assert-True ($run.StdOut.Contains($item.Ref) -and $run.StdOut.Contains('-Force cannot override')) "$target missing diagnostic: $($run.StdOut)"
    }
    Assert-TreeIdentical $snapshot (Get-TreeSnapshot $dump) 'refused removal'
    Write-RemoveTestFile $form "<Form><Value>0:${cmd}a</Value><Value>1:$cmd</Value><Value>pal:Target2</Value></Form>"
    Write-RemoveTestFile (Join-Path $dump 'Styles\Other.xml') '<Color>pal:Target_2</Color>'
    foreach ($target in 'CommonCommand.Target','PaletteColor.Target') {
        $run = Invoke-Tool $MetaRemove @('-ConfigDir', $dump, '-Object', $target, '-Force') $Work
        Assert-Equal 0 $run.ExitCode "unreferenced $target rejected: $($run.StdOut) $($run.StdErr)"
    }
}

Register-Case 'meta-edit: compile, replace and validate Sequence.Documents and FunctionalOptionsParameter.Use' {
    param($Work)
    Copy-Fixture 'config-dump' $Work "`n"
    foreach ($case in @(
        @{ Type='Sequence'; Prop='Documents'; Initial='Document.Old'; Values=@('Document.First','Document.Second'); Bad='Catalog.Bad' }
        @{ Type='FunctionalOptionsParameter'; Prop='Use'; Initial='Catalog.Old'; Values=@('Catalog.New','InformationRegister.Settings.Dimension.Store'); Bad='Document.Bad' }
    )) {
        $kind = $case.Type
        $prop = $case.Prop
        $def = @{ type=$kind; name='Probe'; $prop=@($case.Initial) } | ConvertTo-Json -Compress
        $run = Invoke-MetaCompileJson $Work $def
        Assert-Equal 0 $run.ExitCode "$kind compile: $($run.StdOut) $($run.StdErr)"
        $path = Join-Path $Work "$($kind)s\Probe.xml"
        Assert-True ((Get-FileFacts $path).Text.Contains(">$($case.Initial)</xr:Item>")) "$kind.$prop compile lost the reference"
        $op = 'set-' + $prop.ToLowerInvariant()
        $run = Invoke-Tool $MetaEdit @('-ObjectPath', $path, '-Operation', $op, '-Value', ($case.Values -join ';;')) $Work
        Assert-Equal 0 $run.ExitCode "$op failed: $($run.StdOut) $($run.StdErr)"
        [xml]$doc = (Get-FileFacts $path).Text
        $items = $doc.SelectNodes("//*[local-name()='$prop']/*")
        Assert-Equal ($case.Values -join ';') (($items | ForEach-Object { $_.InnerText }) -join ';') "$kind.$prop replacement"
        $bad = (Get-FileFacts $path).Text.Replace($case.Values[0], $case.Bad)
        Write-RemoveTestFile $path $bad
        $run = Invoke-Tool $MetaValidate @('-ObjectPath', $path) $Work
        Assert-True ($run.ExitCode -ne 0 -and $run.StdOut.Contains("$kind.$prop invalid MDObjectRef")) "wrong reference accepted: $($run.StdOut) $($run.StdErr)"
    }
}

Register-Case 'meta-remove: root Configuration.xml assignments block deletion while Comment does not' {
    param($Work)
    $dump = Join-Path $Work 'cfg'
    $extraProps = @'
			<DefaultRoles>
				<xr:Item xsi:type="mdclass:MDObjectRef">Role.AdminRole</xr:Item>
			</DefaultRoles>
			<StandaloneConfigurationRestrictionRoles>
				<xr:Item xsi:type="mdclass:MDObjectRef">Role.OfflineRole</xr:Item>
			</StandaloneConfigurationRestrictionRoles>
			<CommonSettingsStorage>SettingsStorage.CommonStore</CommonSettingsStorage>
			<ReportsVariantsStorage>SettingsStorage.CommonStore</ReportsVariantsStorage>
			<DefaultReportAppearanceTemplate>CommonTemplate.ReportStyle</DefaultReportAppearanceTemplate>
			<DefaultLanguage>Language.Russian</DefaultLanguage>
'@
    New-MetaRemoveDump $dump $extraProps @(
        '<Language>Russian</Language>',
        '<Role>AdminRole</Role>',
        '<Role>OfflineRole</Role>',
        '<SettingsStorage>CommonStore</SettingsStorage>',
        '<CommonTemplate>ReportStyle</CommonTemplate>',
        '<Catalog>CommentedCat</Catalog>'
    )
    # Put Catalog.CommentedCat inside <Comment> - must NOT block deletion
    $cfgFile = Join-Path $dump 'Configuration.xml'
    $cfgText = [System.IO.File]::ReadAllText($cfgFile) -replace '<Comment/>', '<Comment>Catalog.CommentedCat</Comment>'
    Write-RemoveTestFile $cfgFile $cfgText

    Write-RemoveTestFile (Join-Path $dump 'Languages\Russian.xml') '<MetaDataObject><Language><Properties><Name>Russian</Name></Properties></Language></MetaDataObject>'
    Write-RemoveTestFile (Join-Path $dump 'Roles\AdminRole.xml') '<MetaDataObject><Role><Properties><Name>AdminRole</Name></Properties></Role></MetaDataObject>'
    Write-RemoveTestFile (Join-Path $dump 'Roles\OfflineRole.xml') '<MetaDataObject><Role><Properties><Name>OfflineRole</Name></Properties></Role></MetaDataObject>'
    Write-RemoveTestFile (Join-Path $dump 'SettingsStorages\CommonStore.xml') '<MetaDataObject><SettingsStorage><Properties><Name>CommonStore</Name></Properties></SettingsStorage></MetaDataObject>'
    Write-RemoveTestFile (Join-Path $dump 'CommonTemplates\ReportStyle.xml') '<MetaDataObject><CommonTemplate><Properties><Name>ReportStyle</Name></Properties></CommonTemplate></MetaDataObject>'
    Write-RemoveTestFile (Join-Path $dump 'Catalogs\CommentedCat.xml') '<MetaDataObject><Catalog><Properties><Name>CommentedCat</Name></Properties></Catalog></MetaDataObject>'

    foreach ($check in @(
        @{ Obj = 'Role.AdminRole'; Expect = '<DefaultRoles>Role.AdminRole' },
        @{ Obj = 'Role.OfflineRole'; Expect = '<StandaloneConfigurationRestrictionRoles>Role.OfflineRole' },
        @{ Obj = 'Language.Russian'; Expect = '<DefaultLanguage>Language.Russian' },
        @{ Obj = 'CommonTemplate.ReportStyle'; Expect = '<DefaultReportAppearanceTemplate>CommonTemplate.ReportStyle' }
    )) {
        $res = Invoke-Tool $MetaRemove @('-ConfigDir', $dump, '-Object', $check.Obj) $Work
        Assert-Equal 1 $res.ExitCode "root Configuration.xml reference $($check.Expect) should block $($check.Obj): $($res.StdOut)"
        Assert-True ($res.StdOut.Contains($check.Expect)) "expected $($check.Expect) in output: $($res.StdOut)"
    }

    # SettingsStorage referenced in TWO root slots reports BOTH slots
    $stRes = Invoke-Tool $MetaRemove @('-ConfigDir', $dump, '-Object', 'SettingsStorage.CommonStore') $Work
    Assert-Equal 1 $stRes.ExitCode "SettingsStorage root slots should block: $($stRes.StdOut)"
    Assert-True ($stRes.StdOut.Contains('<CommonSettingsStorage>SettingsStorage.CommonStore')) "missing CommonSettingsStorage: $($stRes.StdOut)"
    Assert-True ($stRes.StdOut.Contains('<ReportsVariantsStorage>SettingsStorage.CommonStore')) "missing ReportsVariantsStorage: $($stRes.StdOut)"

    # Comment mention in Configuration.xml must NOT block deletion
    $cmtRes = Invoke-Tool $MetaRemove @('-ConfigDir', $dump, '-Object', 'Catalog.CommentedCat') $Work
    Assert-Equal 0 $cmtRes.ExitCode "Comment in Configuration.xml should not block deletion: $($cmtRes.StdOut) $($cmtRes.StdErr)"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $dump 'Catalogs\CommentedCat.xml'))) 'CommentedCat was not deleted'
}

Register-Case 'meta-remove: existing scenarios stay intact (subsystem clean, -DryRun, form slot -Force, same-name CommonForm isolation)' {
    param($Work)
    $dump = Join-Path $Work 'cfg'
    $extraProps = @'
			<DefaultReportForm>CommonForm.SharedForm</DefaultReportForm>
			<DefaultSearchForm>CommonForm.SameName</DefaultSearchForm>
'@
    New-MetaRemoveDump $dump $extraProps @(
        '<Catalog>FreeCat</Catalog>',
        '<Catalog>SameName</Catalog>',
        '<CommonForm>SharedForm</CommonForm>',
        '<CommonForm>SameName</CommonForm>',
        '<Subsystem>MainSub</Subsystem>'
    )
    Write-RemoveTestFile (Join-Path $dump 'Catalogs\FreeCat.xml') '<MetaDataObject><Catalog><Properties><Name>FreeCat</Name></Properties></Catalog></MetaDataObject>'
    Write-RemoveTestFile (Join-Path $dump 'Catalogs\FreeCat\Ext\ObjectModule.bsl') '// free'
    Write-RemoveTestFile (Join-Path $dump 'Catalogs\SameName.xml') '<MetaDataObject><Catalog><Properties><Name>SameName</Name></Properties></Catalog></MetaDataObject>'
    Write-RemoveTestFile (Join-Path $dump 'CommonForms\SharedForm.xml') '<MetaDataObject><CommonForm><Properties><Name>SharedForm</Name></Properties></CommonForm></MetaDataObject>'
    Write-RemoveTestFile (Join-Path $dump 'CommonForms\SameName.xml') '<MetaDataObject><CommonForm><Properties><Name>SameName</Name></Properties></CommonForm></MetaDataObject>'
    $subXml = @'
<?xml version="1.0" encoding="UTF-8"?>
<MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses" xmlns:xr="http://v8.1c.ru/8.3/xcf/readable" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" version="2.17">
	<Subsystem uuid="22222222-2222-4222-8222-222222222222">
		<Properties>
			<Name>MainSub</Name>
			<Content>
				<xr:Item xsi:type="xr:MDObjectRef">Catalog.FreeCat</xr:Item>
				<xr:Item xsi:type="xr:MDObjectRef">Catalog.SameName</xr:Item>
			</Content>
		</Properties>
		<ChildObjects/>
	</Subsystem>
</MetaDataObject>
'@
    Write-RemoveTestFile (Join-Path $dump 'Subsystems\MainSub.xml') $subXml

    # 1. -DryRun makes no changes
    $dry = Invoke-Tool $MetaRemove @('-ConfigDir', $dump, '-Object', 'Catalog.FreeCat', '-DryRun') $Work
    Assert-Equal 0 $dry.ExitCode "DryRun failed: $($dry.StdOut) $($dry.StdErr)"
    Assert-True (Test-Path -LiteralPath (Join-Path $dump 'Catalogs\FreeCat.xml')) 'DryRun deleted object XML'

    # 2. Subsystem reference auto-cleans without blocking
    $clean = Invoke-Tool $MetaRemove @('-ConfigDir', $dump, '-Object', 'Catalog.FreeCat') $Work
    Assert-Equal 0 $clean.ExitCode "clean delete with subsystem ref failed: $($clean.StdOut) $($clean.StdErr)"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $dump 'Catalogs\FreeCat.xml'))) 'FreeCat XML still exists'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $dump 'Catalogs\FreeCat'))) 'FreeCat dir still exists'
    Assert-True (-not ([System.IO.File]::ReadAllText((Join-Path $dump 'Subsystems\MainSub.xml')).Contains('Catalog.FreeCat'))) 'FreeCat still in subsystem'
    Assert-True (-not ([System.IO.File]::ReadAllText((Join-Path $dump 'Configuration.xml')).Contains('<Catalog>FreeCat</Catalog>'))) 'FreeCat still in Configuration.xml'

    # 3. Deleting Catalog.SameName must NOT match or clear <DefaultSearchForm>CommonForm.SameName</DefaultSearchForm>
    $same = Invoke-Tool $MetaRemove @('-ConfigDir', $dump, '-Object', 'Catalog.SameName') $Work
    Assert-Equal 0 $same.ExitCode "Catalog.SameName should not collide with CommonForm.SameName: $($same.StdOut) $($same.StdErr)"
    Assert-True ([System.IO.File]::ReadAllText((Join-Path $dump 'Configuration.xml')).Contains('<DefaultSearchForm>CommonForm.SameName</DefaultSearchForm>')) 'CommonForm.SameName slot was clobbered'

    # 4. Form slot in Configuration.xml: reported once (not duplicated), blocks without -Force, cleared with -Force
    $formBlock = Invoke-Tool $MetaRemove @('-ConfigDir', $dump, '-Object', 'CommonForm.SharedForm') $Work
    Assert-Equal 1 $formBlock.ExitCode "CommonForm.SharedForm slot should block without -Force: $($formBlock.StdOut)"
    Assert-True ($formBlock.StdOut -match 'Found 1 reference\(s\)') "expected exactly 1 reference (no duplicate): $($formBlock.StdOut)"

    $formForce = Invoke-Tool $MetaRemove @('-ConfigDir', $dump, '-Object', 'CommonForm.SharedForm', '-Force') $Work
    Assert-Equal 0 $formForce.ExitCode "CommonForm.SharedForm -Force failed: $($formForce.StdOut) $($formForce.StdErr)"
    $cfgAfter = [System.IO.File]::ReadAllText((Join-Path $dump 'Configuration.xml'))
    Assert-True ($cfgAfter.Contains('<DefaultReportForm/>')) "DefaultReportForm was not cleared to self-closing tag: $cfgAfter"
    Assert-True (-not $cfgAfter.Contains('<CommonForm>SharedForm</CommonForm>')) 'SharedForm still in ChildObjects'
}

Register-Case 'meta-remove: the plan names every file, subsystem and reference; -DryRun reports a blocked removal without failing' {
    param($Work)
    $dump = Join-Path $Work 'cfg'
    New-MetaRemoveDump $dump '<DefaultSearchForm>Catalog.Goods.Form.Pick</DefaultSearchForm>' @('<Catalog>Goods</Catalog>', '<Style>Used</Style>')
    Write-RemoveTestFile (Join-Path $dump 'Catalogs\Goods.xml') '<MetaDataObject><Catalog><Properties><Name>Goods</Name></Properties></Catalog></MetaDataObject>'
    Write-RemoveTestFile (Join-Path $dump 'Catalogs\Goods\Ext\ObjectModule.bsl') '// own'
    Write-RemoveTestFile (Join-Path $dump 'Styles\Used.xml') '<MetaDataObject><Style><Properties><Name>Used</Name></Properties></Style></MetaDataObject>'
    Write-RemoveTestFile (Join-Path $dump 'CommonForms\Holder\Ext\Form.xml') '<Form><Style>Style.Used</Style></Form>'
    $sub = '<MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses" xmlns:xr="http://v8.1c.ru/8.3/xcf/readable"><Subsystem><Properties><Name>{0}</Name><Content><xr:Item>Catalog.Goods</xr:Item><xr:Item>Catalog.GoodsExtra</xr:Item></Content></Properties><ChildObjects/></Subsystem></MetaDataObject>'
    Write-RemoveTestFile (Join-Path $dump 'Subsystems\Top.xml') ($sub -f 'Top')
    Write-RemoveTestFile (Join-Path $dump 'Subsystems\Top\Subsystems\Nested.xml') ($sub -f 'Nested')
    # More than the 20 lines the old output was cut at.
    foreach ($i in 1..25) {
        Write-RemoveTestFile (Join-Path $dump ('CommonModules\M{0:00}\Ext\Module.bsl' -f $i)) 'A = Catalogs.Goods.EmptyRef();'
    }
    $before = Get-TreeSnapshot $dump
    $common = @('-ConfigDir', $dump, '-Object', 'Catalog.Goods')

    $dry = Invoke-Tool $MetaRemove ($common + @('-DryRun')) $Work
    Assert-Equal 0 $dry.ExitCode "-DryRun with references is a report, not a failure: $($dry.StdOut) $($dry.StdErr)"
    foreach ($expect in 'Catalogs\Goods\Ext\ObjectModule.bsl', "Subsystems\Top.xml: remove from subsystem 'Top'", "Subsystems\Top\Subsystems\Nested.xml: remove from subsystem 'Nested'",
        'Found 26 reference(s)', '[clearable] Configuration.xml', '[unresolved] CommonModules\M25\Ext\Module.bsl', 'would be blocked by 26 reference(s)', 'Would remove <Catalog>Goods</Catalog>') {
        Assert-True ($dry.StdOut.Contains($expect)) "the dry run lacks '$expect': $($dry.StdOut)"
    }
    Assert-True (-not $dry.StdOut.Contains('[OK]    Removed')) "a dry run reported a removal as done: $($dry.StdOut)"

    $blocked = Invoke-Tool $MetaRemove $common $Work
    Assert-Equal 1 $blocked.ExitCode "references must block without -Force: $($blocked.StdOut)"
    Assert-True ($blocked.StdOut.Contains('-Force would clear 1 form slot') -and $blocked.StdOut.Contains('-Force would NOT fix 25 reference(s)') -and $blocked.StdOut.Contains('re-run with -Force')) "blocked message: $($blocked.StdOut)"
    $protected = Invoke-Tool $MetaRemove @('-ConfigDir', $dump, '-Object', 'Style.Used', '-DryRun', '-Force') $Work
    Assert-Equal 1 $protected.ExitCode "protected dry run: $($protected.StdOut) $($protected.StdErr)"
    Assert-True ($protected.StdOut.Contains('Delete file: Styles/Used.xml') -and $protected.StdOut.Contains('-Force cannot override')) "protected dry run message: $($protected.StdOut)"
    Assert-TreeIdentical $before (Get-TreeSnapshot $dump) 'dry runs and the refusal'

    $run = Invoke-Tool $MetaRemove ($common + @('-Force')) $Work
    Assert-Equal 0 $run.ExitCode "-Force: $($run.StdOut) $($run.StdErr)"
    Assert-True ($run.StdOut -match 'were NOT modified and remain broken:(\r?\n\s+CommonModules\\M\d\d\\\S+ — pattern: \S+){25}') "the references left broken are not listed: $($run.StdOut)"
    foreach ($file in 'Subsystems\Top.xml', 'Subsystems\Top\Subsystems\Nested.xml') {
        $text = [System.IO.File]::ReadAllText((Join-Path $dump $file))
        Assert-True (-not $text.Contains('>Catalog.Goods<') -and $text.Contains('>Catalog.GoodsExtra<')) "$file after removal: $text"
    }
    Assert-True ([System.IO.File]::ReadAllText((Join-Path $dump 'Configuration.xml')).Contains('<DefaultSearchForm/>')) 'the form slot was not cleared'
}

Register-Case 'meta tools: a trailing separator in -ConfigDir does not change the plan or the reference scan' {
    param($Work)
    $dump = Join-Path $Work 'cfg'
    New-MetaRemoveDump $dump '' @('<Catalog>Goods</Catalog>', '<CommonModule>Caller</CommonModule>')
    $ns = 'xmlns="http://v8.1c.ru/8.3/MDClasses" xmlns:xr="http://v8.1c.ru/8.3/xcf/readable"'
    Write-RemoveTestFile (Join-Path $dump 'Catalogs\Goods.xml') "<MetaDataObject $ns><Catalog uuid='33333333-3333-4333-8333-333333333333'><Properties><Name>Goods</Name></Properties></Catalog></MetaDataObject>"
    Write-RemoveTestFile (Join-Path $dump 'Catalogs\Goods\Ext\ObjectModule.bsl') '// own'
    Write-RemoveTestFile (Join-Path $dump 'CommonModules\Caller\Ext\Module.bsl') 'A = 1;'
    Write-RemoveTestFile (Join-Path $dump 'Subsystems\Top.xml') "<MetaDataObject $ns><Subsystem><Properties><Name>Top</Name><Content><xr:Item>Catalog.Goods</xr:Item></Content></Properties><ChildObjects/></Subsystem></MetaDataObject>"
    Write-RemoveTestFile (Join-Path $dump 'ConfigDumpInfo.xml') '<ConfigDumpInfo><Metadata name="Catalog.Goods" id="1"/></ConfigDumpInfo>'
    foreach ($tool in @(
        @{ Path = $MetaRemove; Extra = @('-Object', 'Catalog.Goods', '-DryRun') }
        @{ Path = $MetaRename; Extra = @('-Object', 'Catalog.Goods', '-NewName', 'Items', '-DryRun') }
    )) {
        $name = Split-Path $tool.Path -Leaf
        $plain = Invoke-Tool $tool.Path (@('-ConfigDir', $dump) + $tool.Extra) $Work
        Assert-Equal 0 $plain.ExitCode "${name}: $($plain.StdOut) $($plain.StdErr)"
        Assert-True ($plain.StdOut.Contains('Subsystems\Top.xml') -or $plain.StdOut.Contains('Subsystems/Top.xml')) "$name does not name the subsystem: $($plain.StdOut)"
        # A relative path: a quoted absolute one with a trailing backslash would escape its closing quote.
        foreach ($tail in 'cfg\', 'cfg/') {
            $run = Invoke-Tool $tool.Path (@('-ConfigDir', $tail) + $tool.Extra) $Work
            Assert-Equal 0 $run.ExitCode "$name '$tail': $($run.StdOut) $($run.StdErr)"
            Assert-Equal $plain.StdOut $run.StdOut "$name '$tail': the plan differs"
        }
    }
    $run = Invoke-Tool $MetaRemove @('-ConfigDir', 'cfg\', '-Object', 'Catalog.Goods') $Work
    Assert-Equal 0 $run.ExitCode "subsystem membership blocked the removal: $($run.StdOut)"
}

# ---------------------------------------------------------------- uuid-check

Register-Case 'uuid-check: local and inherited namespace declarations give the same collisions' {
    param($Work)
    $objectId = '11111111-1111-4111-8111-111111111111'
    $typeId   = '22222222-2222-4222-8222-222222222222'
    $valueId  = '33333333-3333-4333-8333-333333333333'
    $ns = 'http://v8.1c.ru/8.3/xcf/readable'
    Write-DumpTestXml (Join-Path $Work 'root.xml') @"
<Sample uuid="$objectId" xmlns:xr="$ns">
  <xr:TypeId>$typeId</xr:TypeId>
  <xr:ValueId>$valueId</xr:ValueId>
</Sample>
"@
    Write-DumpTestXml (Join-Path $Work 'local.xml') @"
<Sample uuid="$objectId">
  <xr:TypeId xmlns:xr="$ns">$typeId</xr:TypeId>
  <xr:ValueId
    xmlns:xr = '$ns' > $valueId </xr:ValueId>
</Sample>
"@
    $check = Invoke-Tool $UuidCheck @('-ConfigPath', $Work) $Work
    Assert-Equal 1 $check.ExitCode "Expected collisions. $($check.StdErr)"
    Assert-True ($check.StdOut.Contains('Duplicate UUIDs: 3 (cross-file: 3, intra-file: 0)')) $check.StdOut
    $lines = @{
        $objectId = @('root.xml:1  [uuid]', 'local.xml:1  [uuid]')
        $typeId   = @('root.xml:2  [TypeId]', 'local.xml:2  [TypeId]')
        $valueId  = @('root.xml:3  [ValueId]', 'local.xml:4  [ValueId]')
    }
    foreach ($id in $lines.Keys) {
        $group = ($check.StdOut -split '  UUID: ') | Where-Object { $_.StartsWith($id) }
        foreach ($line in $lines[$id]) {
            Assert-True ($group -and $group.Contains($line)) "Missing $line for $id in $($check.StdOut)"
        }
    }
}

Register-Case 'uuid-check: repair only the second occurrence with a local namespace' {
    param($Work)
    $path = Join-Path $Work 'sample.xml'
    $id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
    $ns = 'xmlns:xr="http://v8.1c.ru/8.3/xcf/readable"'
    $first = "<Sample><xr:TypeId $ns>$id</xr:TypeId>`n<xr:TypeId $ns>"
    $last = "</xr:TypeId><xr:TypeIdExtra $ns>$id</xr:TypeIdExtra></Sample>"
    Write-DumpTestXml $path ($first + $id + $last)
    $check = Invoke-Tool $UuidCheck @('-ConfigPath', $path, '-Fix') $Work
    Assert-Equal 0 $check.ExitCode $check.StdErr
    Assert-True ($check.StdOut.Contains('1 intra-file duplicate(s) suppressed')) $check.StdOut
    Assert-Equal ($first + $id + $last) (Get-FileFacts $path).Text 'Suppressed duplicate was changed'
    $fix = Invoke-Tool $UuidCheck @('-ConfigPath', $path, '-IncludeIntra', '-Fix') $Work
    Assert-Equal 0 $fix.ExitCode $fix.StdErr
    Assert-True ($fix.StdOut.Contains('Regenerated UUIDs: 1')) $fix.StdOut
    $after = Get-FileFacts $path
    $newId = [guid]::ParseExact($after.Text.Substring($first.Length, 36), 'D')
    Assert-True ($after.Bom -and $newId.ToString() -ne $id) 'Expected a new UUID and the original BOM'
    Assert-Equal ($first + $newId + $last) $after.Text 'Only the second GUID may change'
    $clean = Invoke-Tool $UuidCheck @('-ConfigPath', $path, '-IncludeIntra') $Work
    Assert-Equal 0 $clean.ExitCode $clean.StdOut
}

Register-Case 'uuid-check: local declaration examples in XML text cannot trigger a repair' {
    param($Work)
    $path = Join-Path $Work 'sample.xml'
    $id = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
    $open = '<xr:ValueId xmlns:xr="http://v8.1c.ru/8.3/xcf/readable">'
    $example = "$open$id</xr:ValueId>"
    $body = @"
<Sample>
  $open$id<!-- $example --></xr:ValueId>
  <![CDATA[
    $example
  ]]>
  <?example $example ?>
</Sample>
"@
    Write-DumpTestXml $path $body
    $before = (Get-FileHash -LiteralPath $path).Hash
    $result = Invoke-Tool $UuidCheck @('-ConfigPath', $path, '-IncludeIntra', '-Fix') $Work
    Assert-Equal 0 $result.ExitCode $result.StdErr
    Assert-True ($result.StdOut.Contains('No duplicate UUIDs found')) $result.StdOut
    Assert-Equal $before (Get-FileHash -LiteralPath $path).Hash 'Clean XML was changed'
}

# ---------------------------------------------------------------- meta-copy & meta-rename

Register-Case 'meta-copy: clones Document with managed form, ordinary Form.bin, templates and tabular section with fresh UUIDs' {
    param($Work)
    $dump = Join-Path $Work 'cfg'
    $cfInit = Join-Path $ToolsDir '1c-cf-manage\scripts\cf-init.ps1'
    $addTemplate = Join-Path $ToolsDir '1c-template-manage\scripts\add-template.ps1'

    $rInit = Invoke-Tool $cfInit @('-Name', 'CopyTestCfg', '-OutputDir', $dump) $Work
    Assert-Equal 0 $rInit.ExitCode "cf-init failed: $($rInit.StdOut) $($rInit.StdErr)"

    $docDef = Join-Path $Work 'order.json'
    [System.IO.File]::WriteAllText($docDef, @'
{
  "type": "Document",
  "name": "OrderDoc",
  "attributes": ["CommentText: String(100)"],
  "tabularSections": {
    "Lines": ["ItemName: String(50)", "Qty: Number(15,3)"]
  }
}
'@, (New-Object System.Text.UTF8Encoding($false)))
    $rDoc = Invoke-Tool $MetaCompile @('-JsonPath', $docDef, '-OutputDir', $dump) $Work
    Assert-Equal 0 $rDoc.ExitCode "meta-compile OrderDoc failed: $($rDoc.StdOut) $($rDoc.StdErr)"

    $srcXml = Join-Path $dump 'Documents\OrderDoc.xml'
    $rForm = Invoke-Tool $FormAdd @('-ObjectPath', $srcXml, '-FormName', 'OrderForm', '-Purpose', 'Object', '-SetDefault') $Work
    Assert-Equal 0 $rForm.ExitCode "form-add failed: $($rForm.StdOut) $($rForm.StdErr)"

    # Add SpreadsheetDocument and BinaryData templates
    $rTpl1 = Invoke-Tool $addTemplate @('-ObjectName', $srcXml, '-TemplateName', 'PrintForm', '-TemplateType', 'SpreadsheetDocument') $Work
    Assert-Equal 0 $rTpl1.ExitCode "add-template MXL failed: $($rTpl1.StdOut) $($rTpl1.StdErr)"
    $rTpl2 = Invoke-Tool $addTemplate @('-ObjectName', $srcXml, '-TemplateName', 'BinPayload', '-TemplateType', 'BinaryData') $Work
    Assert-Equal 0 $rTpl2.ExitCode "add-template BinaryData failed: $($rTpl2.StdOut) $($rTpl2.StdErr)"
    $binTplBytes = [byte[]](0x00, 0x01, 0x02, 0xFE, 0xFF, 0x42, 0x99)
    [System.IO.File]::WriteAllBytes((Join-Path $dump 'Documents\OrderDoc\Templates\BinPayload\Ext\Template.bin'), $binTplBytes)

    # Add an Ordinary form descriptor + Form.bin payload and register it in ChildObjects
    $ordFormUuid = '99999999-1111-4111-8111-999999999991'
    $ordDescPath = Join-Path $dump 'Documents\OrderDoc\Forms\OrdinaryOrderForm.xml'
    $ordDescXml = @"
<?xml version="1.0" encoding="UTF-8"?>
<MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses" xmlns:v8="http://v8.1c.ru/8.1/data/core" xmlns:app="http://v8.1c.ru/8.2/managed-application/core" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" version="2.17">
	<Form uuid="$ordFormUuid">
		<InternalInfo/>
		<Properties>
			<Name>OrdinaryOrderForm</Name>
			<Synonym>
				<v8:item>
					<v8:lang>ru</v8:lang>
					<v8:content>OrdinaryOrderForm</v8:content>
				</v8:item>
			</Synonym>
			<Comment/>
			<FormType>Ordinary</FormType>
			<IncludeHelpInContents>false</IncludeHelpInContents>
			<UsePurposes>
				<v8:Value xsi:type="app:ApplicationUsePurpose">PlatformApplication</v8:Value>
			</UsePurposes>
		</Properties>
	</Form>
</MetaDataObject>
"@
    Write-RemoveTestFile $ordDescPath $ordDescXml
    $ordBinDir = Join-Path $dump 'Documents\OrderDoc\Forms\OrdinaryOrderForm\Ext'
    New-Item -ItemType Directory -Path $ordBinDir -Force | Out-Null
    $ordBinBytes = [byte[]](0xDE, 0xAD, 0xBE, 0xEF, 0x00, 0x10, 0x20, 0x30)
    [System.IO.File]::WriteAllBytes((Join-Path $ordBinDir 'Form.bin'), $ordBinBytes)
    $srcXmlText = [System.IO.File]::ReadAllText($srcXml)
    $srcXmlText = $srcXmlText.Replace('<Form>OrderForm</Form>', "<Form>OrderForm</Form>`r`n`t`t`t<Form>OrdinaryOrderForm</Form>")
    Write-RemoveTestFile $srcXml $srcXmlText

    # Put self-references in ObjectModule.bsl (code + comment) and own Ext/CommandInterface.xml
    $objModPath = Join-Path $dump 'Documents\OrderDoc\Ext\ObjectModule.bsl'
    Write-RemoveTestFile $objModPath "T = Documents.OrderDoc.GetTemplate(`"PrintForm`");`r`n// Documents.OrderDoc comment stays intact`r`n"
    $ownCiXml = @'
<?xml version="1.0" encoding="UTF-8"?>
<CommandInterface xmlns="http://v8.1c.ru/8.3/xcf/extrnprops" xmlns:xr="http://v8.1c.ru/8.3/xcf/readable" xmlns:xs="http://www.w3.org/2001/XMLSchema" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" version="2.17">
	<CommandsVisibility>
		<Command name="Document.OrderDoc.StandardCommand.OpenList">
			<Visibility>
				<xr:Common>true</xr:Common>
			</Visibility>
		</Command>
	</CommandsVisibility>
</CommandInterface>
'@
    Write-RemoveTestFile (Join-Path $dump 'Documents\OrderDoc\Ext\CommandInterface.xml') $ownCiXml

    # 1. DryRun creates nothing
    $dry = Invoke-Tool $MetaCopy @('-ConfigDir', $dump, '-Object', 'Document.OrderDoc', '-NewName', 'SupplierOrder', '-DryRun') $Work
    Assert-Equal 0 $dry.ExitCode "meta-copy -DryRun failed: $($dry.StdOut) $($dry.StdErr)"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $dump 'Documents\SupplierOrder.xml'))) 'DryRun created target XML'

    # 2. Real copy
    $cp = Invoke-Tool $MetaCopy @('-ConfigDir', $dump, '-Object', 'Document.OrderDoc', '-NewName', 'SupplierOrder', '-Synonym', 'Supplier Order') $Work
    Assert-Equal 0 $cp.ExitCode "meta-copy failed: $($cp.StdOut) $($cp.StdErr)"
    Assert-True (-not ("$($cp.StdErr)").Contains('[ERROR]')) "meta-copy printed unexpected error on stderr: $($cp.StdErr)"

    $dstXml = Join-Path $dump 'Documents\SupplierOrder.xml'
    Assert-True (Test-Path -LiteralPath $dstXml -PathType Leaf) 'target XML missing'
    Assert-True (Test-Path -LiteralPath (Join-Path $dump 'Documents\SupplierOrder\Forms\OrderForm\Ext\Form.xml') -PathType Leaf) 'managed form missing'
    Assert-True (Test-Path -LiteralPath (Join-Path $dump 'Documents\SupplierOrder\Forms\OrdinaryOrderForm\Ext\Form.bin') -PathType Leaf) 'ordinary Form.bin missing'
    Assert-True (Test-Path -LiteralPath (Join-Path $dump 'Documents\SupplierOrder\Templates\PrintForm\Ext\Template.xml') -PathType Leaf) 'MXL template missing'
    Assert-True (Test-Path -LiteralPath (Join-Path $dump 'Documents\SupplierOrder\Templates\BinPayload\Ext\Template.bin') -PathType Leaf) 'BinaryData template missing'

    # Binary files preserved byte-for-byte
    $copiedOrdBin = [System.IO.File]::ReadAllBytes((Join-Path $dump 'Documents\SupplierOrder\Forms\OrdinaryOrderForm\Ext\Form.bin'))
    Assert-Equal ([BitConverter]::ToString($ordBinBytes)) ([BitConverter]::ToString($copiedOrdBin)) 'Form.bin bytes altered'
    $copiedBinTpl = [System.IO.File]::ReadAllBytes((Join-Path $dump 'Documents\SupplierOrder\Templates\BinPayload\Ext\Template.bin'))
    Assert-Equal ([BitConverter]::ToString($binTplBytes)) ([BitConverter]::ToString($copiedBinTpl)) 'Template.bin bytes altered'

    # Ordinary form descriptor UUID regenerated
    $copiedOrdDesc = [System.IO.File]::ReadAllText((Join-Path $dump 'Documents\SupplierOrder\Forms\OrdinaryOrderForm.xml'))
    Assert-True (-not $copiedOrdDesc.Contains($ordFormUuid)) 'ordinary form UUID was not regenerated'

    # Main XML GeneratedType & DefaultObjectForm retargeted
    $dstText = [System.IO.File]::ReadAllText($dstXml)
    Assert-True ($dstText.Contains('<Name>SupplierOrder</Name>')) 'Name not updated'
    Assert-True ($dstText.Contains('<v8:content>Supplier Order</v8:content>')) 'Synonym not updated'
    Assert-True ($dstText.Contains('name="DocumentObject.SupplierOrder"')) 'GeneratedType DocumentObject not updated'
    Assert-True ($dstText.Contains('name="DocumentTabularSection.SupplierOrder.Lines"')) 'TabularSection GeneratedType not updated'
    Assert-True ($dstText.Contains('<DefaultObjectForm>Document.SupplierOrder.Form.OrderForm</DefaultObjectForm>')) 'DefaultObjectForm not retargeted'
    Assert-True (-not $dstText.Contains('OrderDoc')) 'stale OrderDoc reference remained in copied XML'

    # Managed form retargeted
    $dstFormText = [System.IO.File]::ReadAllText((Join-Path $dump 'Documents\SupplierOrder\Forms\OrderForm\Ext\Form.xml'))
    Assert-True ($dstFormText.Contains('cfg:DocumentObject.SupplierOrder')) 'managed form MainAttribute type not retargeted'
    Assert-True (-not $dstFormText.Contains('OrderDoc')) 'stale OrderDoc remained in copied Form.xml'

    # ObjectModule self-ref updated in code, untouched in comment
    $dstModText = [System.IO.File]::ReadAllText((Join-Path $dump 'Documents\SupplierOrder\Ext\ObjectModule.bsl'))
    Assert-True ($dstModText.Contains('Documents.SupplierOrder.GetTemplate')) 'BSL self-ref not updated'
    Assert-True ($dstModText.Contains('// Documents.OrderDoc comment stays intact')) 'BSL comment was altered'

    # Own Ext/CommandInterface.xml attribute reference retargeted and valid
    $dstCiPath = Join-Path $dump 'Documents\SupplierOrder\Ext\CommandInterface.xml'
    Assert-True (Test-Path -LiteralPath $dstCiPath -PathType Leaf) 'copied CommandInterface.xml missing'
    $dstCiText = [System.IO.File]::ReadAllText($dstCiPath)
    Assert-True ($dstCiText.Contains('name="Document.SupplierOrder.StandardCommand.OpenList"')) 'copied CommandInterface Command/@name not retargeted'
    Assert-True (-not $dstCiText.Contains('OrderDoc')) 'stale OrderDoc remained in copied CommandInterface.xml'
    $ifaceVal = Join-Path $ToolsDir '1c-interface-manage\scripts\interface-validate.ps1'
    $rCiVal = Invoke-Tool $ifaceVal @('-CIPath', $dstCiPath) $Work
    Assert-Equal 0 $rCiVal.ExitCode "interface-validate failed on copied CommandInterface.xml: $($rCiVal.StdOut) $($rCiVal.StdErr)"

    # Configuration.xml registration
    $cfgText = [System.IO.File]::ReadAllText((Join-Path $dump 'Configuration.xml'))
    Assert-True ($cfgText.Contains('<Document>SupplierOrder</Document>')) 'not registered in Configuration.xml'

    # Whole-dump UUID check: ZERO collisions
    $uc = Invoke-Tool $UuidCheck @('-ConfigPath', $dump, '-IncludeIntra') $Work
    Assert-Equal 0 $uc.ExitCode "uuid-check found duplicates after meta-copy: $($uc.StdOut) $($uc.StdErr)"
}

Register-Case 'meta-copy: clones Catalog with Predefined.xml, accepts -ObjectPath and refuses collisions, adopted and read-only configs' {
    param($Work)
    $dump = Join-Path $Work 'cfg'
    $cfInit = Join-Path $ToolsDir '1c-cf-manage\scripts\cf-init.ps1'
    Assert-Equal 0 (Invoke-Tool $cfInit @('-Name', 'CatCopyCfg', '-OutputDir', $dump) $Work).ExitCode 'cf-init failed'

    $catDef = Join-Path $Work 'cat.json'
    [System.IO.File]::WriteAllText($catDef, '{ "type": "Catalog", "name": "BaseCat", "attributes": ["Code2: String(20)"], "predefined": ["(001) MainItem"] }', (New-Object System.Text.UTF8Encoding($false)))
    Assert-Equal 0 (Invoke-Tool $MetaCompile @('-JsonPath', $catDef, '-OutputDir', $dump) $Work).ExitCode 'meta-compile BaseCat failed'

    $srcPredef = [System.IO.File]::ReadAllText((Join-Path $dump 'Catalogs\BaseCat\Ext\Predefined.xml'))
    $predefMatch = [regex]::Match($srcPredef, 'id="([0-9a-fA-F-]+)"')
    Assert-True $predefMatch.Success 'source Predefined.xml has no Item id'
    $origItemId = $predefMatch.Groups[1].Value

    # Copy via -ObjectPath (also verifies auto-synonym & Predefined Item id regeneration)
    $cp = Invoke-Tool $MetaCopy @('-ObjectPath', (Join-Path $dump 'Catalogs\BaseCat.xml'), '-NewName', 'ClonedCat') $Work
    Assert-Equal 0 $cp.ExitCode "meta-copy via -ObjectPath failed: $($cp.StdOut) $($cp.StdErr)"

    $dstPredef = [System.IO.File]::ReadAllText((Join-Path $dump 'Catalogs\ClonedCat\Ext\Predefined.xml'))
    Assert-True (-not $dstPredef.Contains($origItemId)) 'Predefined.xml Item id GUID was not regenerated'
    Assert-Equal 0 (Invoke-Tool $UuidCheck @('-ConfigPath', $dump, '-IncludeIntra') $Work).ExitCode 'uuid-check failed on catalog copy'

    # Refusal: existing target
    $dup = Invoke-Tool $MetaCopy @('-ConfigDir', $dump, '-Object', 'Catalog.BaseCat', '-NewName', 'ClonedCat') $Work
    Assert-Equal 1 $dup.ExitCode 'copying onto an existing target must fail'

    # Refusal: invalid identifier / reserved Windows device name
    $bad = Invoke-Tool $MetaCopy @('-ConfigDir', $dump, '-Object', 'Catalog.BaseCat', '-NewName', 'con') $Work
    Assert-Equal 1 $bad.ExitCode 'reserved Windows name must be refused'

    # Refusal: adopted object
    $adoptedXml = (Join-Path $dump 'Catalogs\AdoptedCat.xml')
    $baseText = [System.IO.File]::ReadAllText((Join-Path $dump 'Catalogs\BaseCat.xml'))
    $adoptedText = $baseText.Replace('<Name>BaseCat</Name>', "<Name>AdoptedCat</Name>`r`n`t`t`t<ObjectBelonging>Adopted</ObjectBelonging>")
    Write-RemoveTestFile $adoptedXml $adoptedText
    $refAdopted = Invoke-Tool $MetaCopy @('-ConfigDir', $dump, '-Object', 'Catalog.AdoptedCat', '-NewName', 'AdoptedClone') $Work
    Assert-Equal 1 $refAdopted.ExitCode 'copying an adopted object must be refused'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $dump 'Catalogs\AdoptedClone.xml'))) 'refused adopted copy wrote a file'
}

Register-Case 'meta-rename: renames Cyrillic Catalog preserving all UUIDs and updating XML, BSL, Roles, Subsystems, Configuration.xml and ConfigDumpInfo.xml' {
    param($Work)
    $tovar = [regex]::Unescape('\u0422\u043e\u0432\u0430\u0440')
    $tovarLower = [regex]::Unescape('\u0442\u043e\u0432\u0430\u0440')
    $tovarDop = [regex]::Unescape('\u0422\u043e\u0432\u0430\u0440\u0414\u043e\u043f')
    $nomen = [regex]::Unescape('\u041d\u043e\u043c\u0435\u043d\u043a\u043b\u0430\u0442\u0443\u0440\u0430')
    $spravochnikiLower = [regex]::Unescape('\u0441\u043f\u0440\u0430\u0432\u043e\u0447\u043d\u0438\u043a\u0438')
    $spravochnik = [regex]::Unescape('\u0421\u043f\u0440\u0430\u0432\u043e\u0447\u043d\u0438\u043a')
    $spravochnikRef = [regex]::Unescape('\u0421\u043f\u0440\u0430\u0432\u043e\u0447\u043d\u0438\u043a\u0421\u0441\u044b\u043b\u043a\u0430')
    $vybrat = [regex]::Unescape('\u0412\u042b\u0411\u0420\u0410\u0422\u042c * \u0418\u0417')

    $dump = Join-Path $Work 'cfg'
    $cfInit = Join-Path $ToolsDir '1c-cf-manage\scripts\cf-init.ps1'
    $addTemplate = Join-Path $ToolsDir '1c-template-manage\scripts\add-template.ps1'
    Assert-Equal 0 (Invoke-Tool $cfInit @('-Name', 'RenameTestCfg', '-OutputDir', $dump) $Work).ExitCode 'cf-init failed'

    # Compile Catalog.Tovar, Catalog.TovarDop, Document.SaleDoc (referencing CatalogRef.Tovar), CommonModule.ConsumerMod
    $batchDef = Join-Path $Work 'batch.json'
    $batchJson = @"
[
  { "type": "Catalog", "name": "$tovar", "attributes": ["Art: String(30)"], "predefined": ["(001) DefItem"] },
  { "type": "Catalog", "name": "$tovarDop" },
  { "type": "Document", "name": "SaleDoc", "attributes": ["MainItem: CatalogRef.$tovar"] },
  { "type": "CommonModule", "name": "ConsumerMod", "context": "server" }
]
"@
    [System.IO.File]::WriteAllText($batchDef, $batchJson, (New-Object System.Text.UTF8Encoding($false)))
    $rComp = Invoke-Tool $MetaCompile @('-JsonPath', $batchDef, '-OutputDir', $dump) $Work
    Assert-Equal 0 $rComp.ExitCode "meta-compile batch failed: $($rComp.StdOut) $($rComp.StdErr)"

    $catXml = Join-Path $dump "Catalogs\$tovar.xml"
    Assert-Equal 0 (Invoke-Tool $FormAdd @('-ObjectPath', $catXml, '-FormName', 'ItemForm', '-Purpose', 'Object', '-SetDefault') $Work).ExitCode 'form-add failed'
    Assert-Equal 0 (Invoke-Tool $addTemplate @('-ObjectName', $catXml, '-TemplateName', 'LabelTpl', '-TemplateType', 'SpreadsheetDocument') $Work).ExitCode 'add-template failed'

    # Capture all original UUIDs of Catalog.Tovar
    $origCatText = [System.IO.File]::ReadAllText($catXml)
    $origRootUuid = ([regex]::Match($origCatText, '<Catalog uuid="([^"]+)"')).Groups[1].Value
    $origFormUuid = ([regex]::Match([System.IO.File]::ReadAllText((Join-Path $dump "Catalogs\$tovar\Forms\ItemForm.xml")), '<Form uuid="([^"]+)"')).Groups[1].Value
    $origTplUuid  = ([regex]::Match([System.IO.File]::ReadAllText((Join-Path $dump "Catalogs\$tovar\Templates\LabelTpl.xml")), '<Template uuid="([^"]+)"')).Groups[1].Value
    $origPredefId = ([regex]::Match([System.IO.File]::ReadAllText((Join-Path $dump "Catalogs\$tovar\Ext\Predefined.xml")), 'id="([^"]+)"')).Groups[1].Value
    Assert-True ([bool]$origRootUuid -and [bool]$origFormUuid -and [bool]$origTplUuid -and [bool]$origPredefId) 'missing source UUIDs'

    # Add Subsystem, Role Rights.xml, ConfigDumpInfo.xml, and rich BSL references
    $subXml = @"
<?xml version="1.0" encoding="UTF-8"?>
<MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses" xmlns:xr="http://v8.1c.ru/8.3/xcf/readable" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" version="2.17">
	<Subsystem uuid="22222222-2222-4222-8222-222222222221">
		<Properties>
			<Name>SalesSub</Name>
			<Content>
				<xr:Item xsi:type="xr:MDObjectRef">Catalog.$tovar</xr:Item>
				<xr:Item xsi:type="xr:MDObjectRef">Catalog.$tovarDop</xr:Item>
			</Content>
		</Properties>
		<ChildObjects/>
	</Subsystem>
</MetaDataObject>
"@
    Write-RemoveTestFile (Join-Path $dump 'Subsystems\SalesSub.xml') $subXml

    $subCiXml = @"
<?xml version="1.0" encoding="UTF-8"?>
<CommandInterface xmlns="http://v8.1c.ru/8.3/xcf/extrnprops" xmlns:xr="http://v8.1c.ru/8.3/xcf/readable" xmlns:xs="http://www.w3.org/2001/XMLSchema" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" version="2.17">
	<CommandsVisibility>
		<Command name="Catalog.$tovar.StandardCommand.OpenList">
			<Visibility>
				<xr:Common>false</xr:Common>
			</Visibility>
		</Command>
		<Command name="Catalog.$tovarDop.StandardCommand.OpenList">
			<Visibility>
				<xr:Common>true</xr:Common>
			</Visibility>
		</Command>
	</CommandsVisibility>
	<CommandsPlacement>
		<Command name="Catalog.$tovar.StandardCommand.Create">
			<CommandGroup>ActionsPanelCreate</CommandGroup>
			<Placement>Auto</Placement>
		</Command>
	</CommandsPlacement>
	<CommandsOrder>
		<Command name="Catalog.$tovar.StandardCommand.OpenList">
			<CommandGroup>NavigationPanelOrdinary</CommandGroup>
		</Command>
		<Command name="Catalog.$tovarDop.StandardCommand.OpenList">
			<CommandGroup>NavigationPanelOrdinary</CommandGroup>
		</Command>
	</CommandsOrder>
</CommandInterface>
"@
    Write-RemoveTestFile (Join-Path $dump 'Subsystems\SalesSub\Ext\CommandInterface.xml') $subCiXml

    $hpwaXml = @"
<?xml version="1.0" encoding="UTF-8"?>
<HomePageWorkArea xmlns="http://v8.1c.ru/8.3/xcf/extrnprops" xmlns:xr="http://v8.1c.ru/8.3/xcf/readable" xmlns:xs="http://www.w3.org/2001/XMLSchema" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" version="2.17">
	<WorkingAreaTemplate>OneColumn</WorkingAreaTemplate>
	<Column>
		<Item>
			<Form>Catalog.$tovar.Form.ItemForm</Form>
			<Height>10</Height>
			<Visibility>
				<xr:Common>true</xr:Common>
			</Visibility>
		</Item>
	</Column>
</HomePageWorkArea>
"@
    Write-RemoveTestFile (Join-Path $dump 'Ext\HomePageWorkArea.xml') $hpwaXml

    $rightsXml = @"
<?xml version="1.0" encoding="UTF-8"?>
<Rights xmlns="http://v8.1c.ru/8.2/roles" xmlns:xs="http://www.w3.org/2001/XMLSchema" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xsi:type="Rights" version="2.17">
	<object>
		<name>Catalog.$tovar</name>
		<right><name>Read</name><value>true</value></right>
	</object>
	<object>
		<name>Catalog.$tovar.Attribute.Art</name>
		<right><name>View</name><value>true</value></right>
	</object>
	<object>
		<name>Catalog.$tovarDop</name>
		<right><name>Read</name><value>true</value></right>
	</object>
</Rights>
"@
    Write-RemoveTestFile (Join-Path $dump 'Roles\AdminRole\Ext\Rights.xml') $rightsXml

    $dumpInfoXml = @"
<?xml version="1.0" encoding="UTF-8"?>
<ConfigDumpInfo xmlns="http://v8.1c.ru/8.3/xcf/dumpinfo" format="Hierarchical" version="2.17">
	<ConfigVersions>
		<Metadata name="Catalog.$tovar" id="$origRootUuid" configVersion="1111111100000000000000000000000000000000"/>
		<Metadata name="Catalog.$tovar.Form.ItemForm" id="$origFormUuid"/>
		<Metadata name="Catalog.$tovarDop" id="33333333-3333-4333-8333-333333333333"/>
	</ConfigVersions>
</ConfigDumpInfo>
"@
    Write-RemoveTestFile (Join-Path $dump 'ConfigDumpInfo.xml') $dumpInfoXml

    $bslCode = @"
// ${spravochnikiLower}.${tovar} comment must not change
Procedure Test()
	R1 = ${spravochnikiLower}.${tovarLower}.EmptyRef();
	R2 = CATALOGS.${tovar}.EmptyRef();
	R3 = ${spravochnikiLower}.${tovarDop}.EmptyRef();
	T1 = Type("${spravochnikRef}.${tovar}");
	Q = "$vybrat
		|	${spravochnik}.${tovar} AS T";
EndProcedure
"@
    $consumerBsl = Join-Path $dump 'CommonModules\ConsumerMod\Ext\Module.bsl'
    Write-RemoveTestFile $consumerBsl $bslCode

    # 1. DryRun touches nothing
    $dry = Invoke-Tool $MetaRename @('-ConfigDir', $dump, '-Object', "Catalog.$tovar", '-NewName', $nomen, '-DryRun') $Work
    Assert-Equal 0 $dry.ExitCode "meta-rename -DryRun failed: $($dry.StdOut) $($dry.StdErr)"
    Assert-True (Test-Path -LiteralPath $catXml -PathType Leaf) 'DryRun moved source XML'

    # 2. Real rename
    $rn = Invoke-Tool $MetaRename @('-ConfigDir', $dump, '-Object', "Catalog.$tovar", '-NewName', $nomen) $Work
    Assert-Equal 0 $rn.ExitCode "meta-rename failed: $($rn.StdOut) $($rn.StdErr)"
    Assert-True (-not ("$($rn.StdErr)").Contains('[ERROR]')) "meta-rename printed unexpected error on stderr: $($rn.StdErr)"

    $newCatXml = Join-Path $dump "Catalogs\$nomen.xml"
    Assert-True (-not (Test-Path -LiteralPath $catXml)) 'old XML still exists'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $dump "Catalogs\$tovar"))) 'old dir still exists'
    Assert-True (Test-Path -LiteralPath $newCatXml -PathType Leaf) 'renamed XML missing'

    # Verify ALL UUIDs preserved identically
    $newCatText = [System.IO.File]::ReadAllText($newCatXml)
    Assert-True ($newCatText.Contains("<Catalog uuid=`"$origRootUuid`">")) 'root UUID changed on rename'
    Assert-True (([System.IO.File]::ReadAllText((Join-Path $dump "Catalogs\$nomen\Forms\ItemForm.xml"))).Contains("<Form uuid=`"$origFormUuid`">")) 'form UUID changed on rename'
    Assert-True (([System.IO.File]::ReadAllText((Join-Path $dump "Catalogs\$nomen\Templates\LabelTpl.xml"))).Contains("<Template uuid=`"$origTplUuid`">")) 'template UUID changed on rename'
    Assert-True (([System.IO.File]::ReadAllText((Join-Path $dump "Catalogs\$nomen\Ext\Predefined.xml"))).Contains("id=`"$origPredefId`"")) 'predefined item id changed on rename'

    # Own XML & Form updated
    Assert-True ($newCatText.Contains("<Name>$nomen</Name>")) 'Name not updated'
    Assert-True ($newCatText.Contains("name=`"CatalogObject.$nomen`"")) 'GeneratedType not updated'
    Assert-True ($newCatText.Contains("<DefaultObjectForm>Catalog.$nomen.Form.ItemForm</DefaultObjectForm>")) 'DefaultObjectForm not updated'
    Assert-True (([System.IO.File]::ReadAllText((Join-Path $dump "Catalogs\$nomen\Forms\ItemForm\Ext\Form.xml"))).Contains("cfg:CatalogObject.$nomen")) 'own Form.xml not updated'

    # Configuration.xml, Subsystem, Rights.xml, Document, BSL, ConfigDumpInfo updated; sibling TovarDop untouched
    $cfgAfter = [System.IO.File]::ReadAllText((Join-Path $dump 'Configuration.xml'))
    Assert-True ($cfgAfter.Contains("<Catalog>$nomen</Catalog>")) 'Configuration.xml ChildObjects not updated'
    Assert-True (-not $cfgAfter.Contains("<Catalog>$tovar</Catalog>")) 'old entry still in Configuration.xml'
    Assert-True ($cfgAfter.Contains("<Catalog>$tovarDop</Catalog>")) 'sibling TovarDop was clobbered'

    $subAfter = [System.IO.File]::ReadAllText((Join-Path $dump 'Subsystems\SalesSub.xml'))
    Assert-True ($subAfter.Contains(">Catalog.$nomen<")) 'Subsystem not updated'
    Assert-True ($subAfter.Contains(">Catalog.$tovarDop<")) 'Subsystem sibling clobbered'

    $subCiPath = Join-Path $dump 'Subsystems\SalesSub\Ext\CommandInterface.xml'
    $subCiAfter = [System.IO.File]::ReadAllText($subCiPath)
    Assert-True ($subCiAfter.Contains("name=`"Catalog.$nomen.StandardCommand.OpenList`"")) 'Subsystem CommandInterface OpenList Command/@name not updated'
    Assert-True ($subCiAfter.Contains("name=`"Catalog.$nomen.StandardCommand.Create`"")) 'Subsystem CommandInterface Create Command/@name not updated'
    Assert-True (-not $subCiAfter.Contains("Catalog.$tovar.")) 'stale Catalog.<old> remained in Subsystem CommandInterface.xml'
    Assert-True ($subCiAfter.Contains("name=`"Catalog.$tovarDop.StandardCommand.OpenList`"")) 'Subsystem CommandInterface sibling TovarDop was clobbered'
    $ifaceVal = Join-Path $ToolsDir '1c-interface-manage\scripts\interface-validate.ps1'
    $rSubCiVal = Invoke-Tool $ifaceVal @('-CIPath', $subCiPath) $Work
    Assert-Equal 0 $rSubCiVal.ExitCode "interface-validate failed on Subsystem CommandInterface.xml after rename: $($rSubCiVal.StdOut) $($rSubCiVal.StdErr)"

    $hpwaAfter = [System.IO.File]::ReadAllText((Join-Path $dump 'Ext\HomePageWorkArea.xml'))
    Assert-True ($hpwaAfter.Contains("<Form>Catalog.$nomen.Form.ItemForm</Form>")) 'HomePageWorkArea Form slot not updated'

    $rightsAfter = [System.IO.File]::ReadAllText((Join-Path $dump 'Roles\AdminRole\Ext\Rights.xml'))
    Assert-True ($rightsAfter.Contains("<name>Catalog.$nomen</name>")) 'Rights.xml object not updated'
    Assert-True ($rightsAfter.Contains("<name>Catalog.$nomen.Attribute.Art</name>")) 'Rights.xml attribute not updated'
    Assert-True ($rightsAfter.Contains("<name>Catalog.$tovarDop</name>")) 'Rights.xml sibling clobbered'

    $docAfter = [System.IO.File]::ReadAllText((Join-Path $dump 'Documents\SaleDoc.xml'))
    Assert-True ($docAfter.Contains("cfg:CatalogRef.$nomen")) 'Document attribute type not updated'

    $bslAfter = [System.IO.File]::ReadAllText($consumerBsl)
    Assert-True ($bslAfter.Contains("// ${spravochnikiLower}.${tovar} comment must not change")) 'BSL comment was modified'
    Assert-True ($bslAfter.Contains("R1 = ${spravochnikiLower}.${nomen}.EmptyRef();")) 'lowercase Russian manager not updated'
    Assert-True ($bslAfter.Contains("R2 = CATALOGS.${nomen}.EmptyRef();")) 'uppercase English manager not updated'
    Assert-True ($bslAfter.Contains("R3 = ${spravochnikiLower}.${tovarDop}.EmptyRef();")) 'BSL boundary sibling TovarDop was clobbered'
    Assert-True ($bslAfter.Contains("Type(`"${spravochnikRef}.${nomen}`")")) 'Russian derived type not updated'
    Assert-True ($bslAfter.Contains("${spravochnik}.${nomen} AS T")) 'multiline query ref not updated'

    $diAfter = [System.IO.File]::ReadAllText((Join-Path $dump 'ConfigDumpInfo.xml'))
    Assert-True ($diAfter.Contains("name=`"Catalog.$nomen`" id=`"$origRootUuid`"")) 'ConfigDumpInfo root entry not updated'
    Assert-True ($diAfter.Contains("name=`"Catalog.$nomen.Form.ItemForm`" id=`"$origFormUuid`"")) 'ConfigDumpInfo form entry not updated'
    Assert-True ($diAfter.Contains("name=`"Catalog.$tovarDop`"")) 'ConfigDumpInfo sibling clobbered'

    # Foreign object SaleDoc still validates cleanly after rename
    Assert-Equal 0 (Invoke-Tool $MetaValidate @('-ObjectPath', (Join-Path $dump 'Documents\SaleDoc.xml')) $Work).ExitCode 'SaleDoc failed meta-validate after Catalog rename'
    Assert-Equal 0 (Invoke-Tool $UuidCheck @('-ConfigPath', $dump, '-IncludeIntra') $Work).ExitCode 'uuid-check failed after rename'
}

Register-Case 'meta-rename: updates CommonModule handlers/calls, Configuration.xml root slots, case-only rename and enforces support guard' {
    param($Work)
    $dump = Join-Path $Work 'cfg'
    $extraProps = @'
			<DefaultRoles>
				<xr:Item xsi:type="mdclass:MDObjectRef">Role.OldAdmin</xr:Item>
			</DefaultRoles>
			<Comment>Role.OldAdmin note</Comment>
'@
    New-MetaRemoveDump $dump $extraProps @(
        '<Role>OldAdmin</Role>',
        '<CommonModule>SyncMod</CommonModule>',
        '<CommonModule>CallerMod</CommonModule>',
        '<EventSubscription>OnWrite</EventSubscription>',
        '<ScheduledJob>DailyJob</ScheduledJob>',
        '<Catalog>mycat</Catalog>'
    )
    Write-RemoveTestFile (Join-Path $dump 'Roles\OldAdmin.xml') '<MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses" version="2.17"><Role uuid="44444444-1111-4111-8111-444444444441"><Properties><Name>OldAdmin</Name></Properties></Role></MetaDataObject>'
    Write-RemoveTestFile (Join-Path $dump 'CommonModules\SyncMod.xml') '<MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses" version="2.17"><CommonModule uuid="44444444-1111-4111-8111-444444444442"><Properties><Name>SyncMod</Name><Server>true</Server></Properties></CommonModule></MetaDataObject>'
    Write-RemoveTestFile (Join-Path $dump 'CommonModules\SyncMod\Ext\Module.bsl') 'Procedure Run() Export EndProcedure'
    Write-RemoveTestFile (Join-Path $dump 'CommonModules\CallerMod.xml') '<MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses" version="2.17"><CommonModule uuid="44444444-1111-4111-8111-444444444443"><Properties><Name>CallerMod</Name><Server>true</Server></Properties></CommonModule></MetaDataObject>'
    $callerBsl = Join-Path $dump 'CommonModules\CallerMod\Ext\Module.bsl'
    Write-RemoveTestFile $callerBsl "If IsInRole(`"OldAdmin`") Then`r`n`tsyncmod.Run();`r`n`tmysyncmod.Run();`r`n`tObj.SyncMod.Run();`r`nEndIf;"
    Write-RemoveTestFile (Join-Path $dump 'EventSubscriptions\OnWrite.xml') '<MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses" version="2.17"><EventSubscription uuid="44444444-1111-4111-8111-444444444444"><Properties><Name>OnWrite</Name><Handler>SyncMod.Run</Handler></Properties></EventSubscription></MetaDataObject>'
    Write-RemoveTestFile (Join-Path $dump 'ScheduledJobs\DailyJob.xml') '<MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses" version="2.17"><ScheduledJob uuid="44444444-1111-4111-8111-444444444445"><Properties><Name>DailyJob</Name><MethodName>SyncMod.Run</MethodName></Properties></ScheduledJob></MetaDataObject>'
    Write-RemoveTestFile (Join-Path $dump 'Catalogs\mycat.xml') '<MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses" version="2.17"><Catalog uuid="44444444-1111-4111-8111-444444444446"><Properties><Name>mycat</Name></Properties></Catalog></MetaDataObject>'

    # Attribute-based Role.OldAdmin and table="Catalog.mycat" refs across CommandInterface, HomePageWorkArea, and Form.xml
    Write-RemoveTestFile (Join-Path $dump 'Ext\CommandInterface.xml') @'
<?xml version="1.0" encoding="UTF-8"?>
<CommandInterface xmlns="http://v8.1c.ru/8.3/xcf/extrnprops" xmlns:xr="http://v8.1c.ru/8.3/xcf/readable" xmlns:xs="http://www.w3.org/2001/XMLSchema" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" version="2.17">
	<CommandsVisibility>
		<Command name="Catalog.mycat.StandardCommand.OpenList">
			<Visibility>
				<xr:Common>false</xr:Common>
				<xr:Value name="Role.OldAdmin">true</xr:Value>
			</Visibility>
		</Command>
	</CommandsVisibility>
</CommandInterface>
'@
    Write-RemoveTestFile (Join-Path $dump 'Ext\HomePageWorkArea.xml') @'
<?xml version="1.0" encoding="UTF-8"?>
<HomePageWorkArea xmlns="http://v8.1c.ru/8.3/xcf/extrnprops" xmlns:xr="http://v8.1c.ru/8.3/xcf/readable" xmlns:xs="http://www.w3.org/2001/XMLSchema" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" version="2.17">
	<WorkingAreaTemplate>OneColumn</WorkingAreaTemplate>
	<Column>
		<Item>
			<Form>Catalog.mycat.Form.ListForm</Form>
			<Height>10</Height>
			<Visibility>
				<xr:Common>false</xr:Common>
				<xr:Value name="Role.OldAdmin">true</xr:Value>
			</Visibility>
		</Item>
	</Column>
</HomePageWorkArea>
'@
    Write-RemoveTestFile (Join-Path $dump 'Catalogs\mycat\Forms\ListForm\Ext\Form.xml') @'
<?xml version="1.0" encoding="UTF-8"?>
<Form xmlns="http://v8.1c.ru/8.3/xcf/logform" xmlns:xr="http://v8.1c.ru/8.3/xcf/readable" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" version="2.17">
	<ChildItems>
		<Table name="List" id="1">
			<UserVisible>
				<xr:Common>false</xr:Common>
				<xr:Value name="Role.OldAdmin">true</xr:Value>
			</UserVisible>
		</Table>
	</ChildItems>
	<Attributes>
		<Attribute name="List" id="1">
			<AdditionalColumns table="Catalog.mycat"/>
		</Attribute>
	</Attributes>
</Form>
'@

    # 1. Rename CommonModule.SyncMod -> ExchangeMod
    $rCm = Invoke-Tool $MetaRename @('-ConfigDir', $dump, '-Object', 'CommonModule.SyncMod', '-NewName', 'ExchangeMod', '-NoValidate') $Work
    Assert-Equal 0 $rCm.ExitCode "CommonModule rename failed: $($rCm.StdOut) $($rCm.StdErr)"
    Assert-True (([System.IO.File]::ReadAllText((Join-Path $dump 'EventSubscriptions\OnWrite.xml'))).Contains('<Handler>ExchangeMod.Run</Handler>')) 'EventSubscription Handler not updated'
    Assert-True (([System.IO.File]::ReadAllText((Join-Path $dump 'ScheduledJobs\DailyJob.xml'))).Contains('<MethodName>ExchangeMod.Run</MethodName>')) 'ScheduledJob MethodName not updated'
    $callerAfter = [System.IO.File]::ReadAllText($callerBsl)
    Assert-True ($callerAfter.Contains("`tExchangeMod.Run();")) 'lowercase CommonModule call not updated'
    Assert-True ($callerAfter.Contains("`tmysyncmod.Run();")) 'prefix-colliding mysyncmod was clobbered'
    Assert-True ($callerAfter.Contains("`tObj.SyncMod.Run();")) 'dotted property Obj.SyncMod was clobbered'

    # 2. Rename Role.OldAdmin -> FullAdmin (updates Configuration.xml DefaultRoles, IsInRole, and xr:Value/@name attrs; skips Comment)
    $rRole = Invoke-Tool $MetaRename @('-ConfigDir', $dump, '-Object', 'Role.OldAdmin', '-NewName', 'FullAdmin', '-NoValidate') $Work
    Assert-Equal 0 $rRole.ExitCode "Role rename failed: $($rRole.StdOut) $($rRole.StdErr)"
    $cfgAfter = [System.IO.File]::ReadAllText((Join-Path $dump 'Configuration.xml'))
    Assert-True ($cfgAfter.Contains('>Role.FullAdmin<')) 'DefaultRoles not updated'
    Assert-True ($cfgAfter.Contains('<Comment>Role.OldAdmin note</Comment>')) 'Configuration.xml Comment was modified'
    Assert-True (([System.IO.File]::ReadAllText($callerBsl)).Contains('IsInRole("FullAdmin")')) 'IsInRole string literal not updated'
    $rootCiAfterRole = [System.IO.File]::ReadAllText((Join-Path $dump 'Ext\CommandInterface.xml'))
    Assert-True ($rootCiAfterRole.Contains('name="Role.FullAdmin"')) 'CommandInterface xr:Value/@name for Role not updated'
    Assert-True (-not $rootCiAfterRole.Contains('Role.OldAdmin')) 'stale Role.OldAdmin remained in CommandInterface.xml'
    $hpwaAfterRole = [System.IO.File]::ReadAllText((Join-Path $dump 'Ext\HomePageWorkArea.xml'))
    Assert-True ($hpwaAfterRole.Contains('name="Role.FullAdmin"')) 'HomePageWorkArea xr:Value/@name for Role not updated'
    $formAfterRole = [System.IO.File]::ReadAllText((Join-Path $dump 'Catalogs\mycat\Forms\ListForm\Ext\Form.xml'))
    Assert-True ($formAfterRole.Contains('name="Role.FullAdmin"')) 'Form.xml UserVisible xr:Value/@name for Role not updated'

    # 3. Case-only rename on Windows (mycat -> MyCat) also updates Command/@name and table="..." attributes
    $rCase = Invoke-Tool $MetaRename @('-ConfigDir', $dump, '-Object', 'Catalog.mycat', '-NewName', 'MyCat', '-NoValidate') $Work
    Assert-Equal 0 $rCase.ExitCode "case-only rename failed: $($rCase.StdOut) $($rCase.StdErr)"
    Assert-True (([System.IO.File]::ReadAllText((Join-Path $dump 'Catalogs\MyCat.xml'))).Contains('<Name>MyCat</Name>')) 'case-only rename did not update Name'
    $rootCiAfterCase = [System.IO.File]::ReadAllText((Join-Path $dump 'Ext\CommandInterface.xml'))
    Assert-True ($rootCiAfterCase.Contains('name="Catalog.MyCat.StandardCommand.OpenList"')) 'case-only rename did not update CommandInterface Command/@name'
    $ifaceVal = Join-Path $ToolsDir '1c-interface-manage\scripts\interface-validate.ps1'
    Assert-Equal 0 (Invoke-Tool $ifaceVal @('-CIPath', (Join-Path $dump 'Ext\CommandInterface.xml')) $Work).ExitCode 'interface-validate failed on root CommandInterface.xml after role + case rename'
    $formAfterCase = [System.IO.File]::ReadAllText((Join-Path $dump 'Catalogs\MyCat\Forms\ListForm\Ext\Form.xml'))
    Assert-True ($formAfterCase.Contains('table="Catalog.MyCat"')) 'case-only rename did not update Form.xml table="..." attribute'

    # 4. Support guard refuses locked vendor object
    $supDump = Join-Path $Work 'sup'
    Copy-Fixture 'on-support' $supDump "`r`n"
    $rLock = Invoke-Tool $MetaRename @('-ConfigDir', $supDump, '-Object', 'Catalog.Locked', '-NewName', 'LockedRenamed', '-NoValidate') $Work
    Assert-Equal 1 $rLock.ExitCode 'locked vendor object must be refused by meta-rename'
    Assert-True ($rLock.StdErr -match 'support-guard') "stderr missing support-guard notice: $($rLock.StdErr)"
    Assert-True (Test-Path -LiteralPath (Join-Path $supDump 'Catalogs\Locked.xml')) 'refused rename moved locked file'
}

Register-Case 'mxl-info: EDT Template.mxlx name, directory resolution, and -Area filter' {
    param($Work)
    $mxlInfo = Join-Path $ToolsDir '1c-mxl-info\scripts\mxl-info.ps1'
    $tplDir = Join-Path $Work 'src\Catalogs\Orders\Templates\PrintForm'
    New-Item -ItemType Directory -Path $tplDir -Force | Out-Null
    $mxlx = Join-Path $tplDir 'Template.mxlx'
    $xml = @'
<?xml version="1.0" encoding="UTF-8"?>
<document xmlns="http://v8.1c.ru/8.2/data/spreadsheet" xmlns:v8="http://v8.1c.ru/8.1/data/core" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
	<columns><size>2</size></columns>
	<rowsItem><index>0</index><row><c><c><parameter>TitleParam</parameter></c></c></row></rowsItem>
	<rowsItem><index>1</index><row><c><c><parameter>RowParam</parameter></c></c></row></rowsItem>
	<height>2</height>
	<namedItem xsi:type="NamedItemCells">
		<name>Header</name>
		<area><type>Rows</type><beginRow>0</beginRow><endRow>0</endRow><beginColumn>-1</beginColumn><endColumn>-1</endColumn></area>
	</namedItem>
	<namedItem xsi:type="NamedItemCells">
		<name>Line</name>
		<area><type>Rows</type><beginRow>1</beginRow><endRow>1</endRow><beginColumn>-1</beginColumn><endColumn>-1</endColumn></area>
	</namedItem>
</document>
'@
    [System.IO.File]::WriteAllText($mxlx, $xml, (New-Object System.Text.UTF8Encoding($false)))

    $rFile = Invoke-Tool $mxlInfo @('-TemplatePath', $mxlx) $Work
    Assert-Equal 0 $rFile.ExitCode "mxl-info on .mxlx failed: $($rFile.StdOut) $($rFile.StdErr)"
    Assert-True ($rFile.StdOut.Contains('=== PrintForm ===')) "expected EDT template name PrintForm: $($rFile.StdOut)"
    Assert-True ($rFile.StdOut.Contains('Поддержка: не определена (EDT)')) "expected EDT support status: $($rFile.StdOut)"
    Assert-True (-not $rFile.StdOut.Contains('не на поддержке')) "EDT template must not report Designer support status: $($rFile.StdOut)"

    $rDir = Invoke-Tool $mxlInfo @('-TemplatePath', $tplDir, '-Area', 'Line', '-Format', 'json') $Work
    Assert-Equal 0 $rDir.ExitCode "mxl-info on EDT dir with -Area failed: $($rDir.StdOut) $($rDir.StdErr)"
    $parsed = $rDir.StdOut | ConvertFrom-Json
    Assert-Equal 'PrintForm' $parsed.name 'JSON name from EDT dir'
    Assert-Equal 1 @($parsed.areas).Count 'filtered JSON area count'
    Assert-Equal 'Line' @($parsed.areas)[0].name 'filtered JSON area name'
    Assert-Equal 'RowParam' @($parsed.areas)[0].params[0] 'filtered JSON area param'

    $rMiss = Invoke-Tool $mxlInfo @('-TemplatePath', $mxlx, '-Area', 'MissingArea') $Work
    Assert-Equal 1 $rMiss.ExitCode 'missing -Area must exit 1'
    Assert-True (($rMiss.StdErr + $rMiss.StdOut) -match 'MissingArea' -and ($rMiss.StdErr + $rMiss.StdOut) -match 'Header') "missing area error should list available areas: $($rMiss.StdErr)"
}

Register-Case 'mxl-info: Columns area with beginColumn=-1 displays 0-based range without negative coordinate' {
    param($Work)
    $mxlInfo = Join-Path $ToolsDir '1c-mxl-info\scripts\mxl-info.ps1'
    $tpl = Join-Path $Work 'Catalogs\Orders\Templates\FourCols\Ext\Template.xml'
    New-Item -ItemType Directory -Path (Split-Path $tpl -Parent) -Force | Out-Null
    $xml = @'
<?xml version="1.0" encoding="UTF-8"?>
<document xmlns="http://v8.1c.ru/8.2/data/spreadsheet" xmlns:v8="http://v8.1c.ru/8.1/data/core" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
	<columns><size>4</size></columns>
	<rowsItem><index>0</index><row><c><c><tl><v8:item><v8:lang>ru</v8:lang><v8:content>C1</v8:content></v8:item></tl></c></c></row></rowsItem>
	<rowsItem><index>1</index><row><c><c><parameter>P1</parameter></c></c></row></rowsItem>
	<height>2</height>
	<namedItem xsi:type="NamedItemCells"><name>Head</name><area><type>Rows</type><beginRow>0</beginRow><endRow>0</endRow><beginColumn>-1</beginColumn><endColumn>-1</endColumn></area></namedItem>
	<namedItem xsi:type="NamedItemCells"><name>Line</name><area><type>Rows</type><beginRow>1</beginRow><endRow>1</endRow><beginColumn>-1</beginColumn><endColumn>-1</endColumn></area></namedItem>
	<namedItem xsi:type="NamedItemCells"><name>Cols02</name><area><type>Columns</type><beginRow>-1</beginRow><endRow>-1</endRow><beginColumn>-1</beginColumn><endColumn>1</endColumn></area></namedItem>
	<namedItem xsi:type="NamedItemCells"><name>Cols01</name><area><type>Columns</type><beginRow>-1</beginRow><endRow>-1</endRow><beginColumn>-1</beginColumn><endColumn>0</endColumn></area></namedItem>
	<namedItem xsi:type="NamedItemCells"><name>Cols12</name><area><type>Columns</type><beginRow>-1</beginRow><endRow>-1</endRow><beginColumn>0</beginColumn><endColumn>1</endColumn></area></namedItem>
	<namedItem xsi:type="NamedItemCells"><name>Cols34</name><area><type>Columns</type><beginRow>-1</beginRow><endRow>-1</endRow><beginColumn>2</beginColumn><endColumn>3</endColumn></area></namedItem>
	<namedItem xsi:type="NamedItemCells"><name>Box</name><area><type>Rectangle</type><beginRow>0</beginRow><endRow>1</endRow><beginColumn>2</beginColumn><endColumn>3</endColumn></area></namedItem>
</document>
'@
    [System.IO.File]::WriteAllText($tpl, $xml, (New-Object System.Text.UTF8Encoding($false)))

    $rText = Invoke-Tool $mxlInfo @('-TemplatePath', $tpl) $Work
    Assert-Equal 0 $rText.ExitCode "mxl-info text failed: $($rText.StdOut) $($rText.StdErr)"
    Assert-True (-not $rText.StdOut.Contains('cols -1-')) "negative column coordinate leaked into output: $($rText.StdOut)"
    Assert-True ($rText.StdOut -match 'Cols02\s+Columns\s+cols 0-1\s+\(') "Cols02 (0-2 sentinel) expected cols 0-1: $($rText.StdOut)"
    Assert-True ($rText.StdOut -match 'Cols01\s+Columns\s+cols 0-0\s+\(') "Cols01 (0-1 sentinel) expected cols 0-0: $($rText.StdOut)"
    Assert-True ($rText.StdOut -match 'Cols12\s+Columns\s+cols 0-1\s+\(') "ordinary Cols12 expected cols 0-1: $($rText.StdOut)"
    Assert-True ($rText.StdOut -match 'Cols34\s+Columns\s+cols 2-3\s+\(') "ordinary Cols34 expected cols 2-3: $($rText.StdOut)"
    Assert-True ($rText.StdOut -match 'Head\s+Rows\s+rows 0-0\s+\(') "ordinary Head expected rows 0-0: $($rText.StdOut)"
    Assert-True ($rText.StdOut -match 'Line\s+Rows\s+rows 1-1\s+\(') "ordinary Line expected rows 1-1: $($rText.StdOut)"
    Assert-True ($rText.StdOut -match 'Box\s+Rectangle\s+rows 0-1, cols 2-3\s+\(') "ordinary Box expected rows 0-1, cols 2-3: $($rText.StdOut)"
    Assert-True ($rText.StdOut.IndexOf('  Box ') -lt $rText.StdOut.IndexOf('  Cols02 ')) "Cols02 should sort at col 0 with Box, not at -1: $($rText.StdOut)"

    $rArea = Invoke-Tool $mxlInfo @('-TemplatePath', $tpl, '-Area', 'Cols02') $Work
    Assert-Equal 0 $rArea.ExitCode "mxl-info -Area Cols02 failed: $($rArea.StdErr)"
    Assert-True ($rArea.StdOut -match 'Cols02\s+Columns\s+cols 0-1\s+\(') "filtered Cols02 expected cols 0-1: $($rArea.StdOut)"
    Assert-True (-not $rArea.StdOut.Contains('cols -1-')) "filtered Cols02 leaked negative coordinate: $($rArea.StdOut)"

    $rJson = Invoke-Tool $mxlInfo @('-TemplatePath', $tpl, '-Format', 'json') $Work
    Assert-Equal 0 $rJson.ExitCode "mxl-info json failed: $($rJson.StdErr)"
    $parsed = $rJson.StdOut | ConvertFrom-Json
    $byName = @{}
    foreach ($a in @($parsed.areas)) { $byName[$a.name] = $a }
    Assert-Equal -1 $byName['Cols02'].beginCol 'JSON keeps raw XML beginCol=-1 for Cols02'
    Assert-Equal 1  $byName['Cols02'].endCol   'JSON Cols02 endCol'
    Assert-Equal -1 $byName['Cols01'].beginCol 'JSON keeps raw XML beginCol=-1 for Cols01'
    Assert-Equal 0  $byName['Cols01'].endCol   'JSON Cols01 endCol'
    Assert-Equal 0  $byName['Cols12'].beginCol 'JSON Cols12 beginCol'
    Assert-Equal 1  $byName['Cols12'].endCol   'JSON Cols12 endCol'
    Assert-Equal 2  $byName['Cols34'].beginCol 'JSON Cols34 beginCol'
    Assert-Equal 3  $byName['Cols34'].endCol   'JSON Cols34 endCol'
    Assert-Equal 0  $byName['Head'].beginRow   'JSON Head beginRow'
    Assert-Equal 0  $byName['Box'].beginRow    'JSON Box beginRow'
    Assert-Equal 2  $byName['Box'].beginCol    'JSON Box beginCol'

    # Cross-check with mxl-compile / mxl-decompile 1-based "0-2" vs "1-2" DSL notation.
    Write-MxlJson (Join-Path $Work 'dsl4.json') @'
{ "columns": 4,
  "areas": [ { "name": "Head", "rows": [["C1", "C2", "C3", "C4"]] }, { "name": "Line", "rows": [["{P1}", "{P2}", "{P3}", "{P4}"]] } ],
  "namedAreas": [ { "name": "Cols02", "cols": "0-2" }, { "name": "Cols12", "cols": "1-2" } ] }
'@
    $compiled = Join-Path $Work 'compiled\Ext\Template.xml'
    Assert-Equal 0 (Invoke-Tool $MxlCompile @('-JsonPath', 'dsl4.json', '-OutputPath', $compiled) $Work).ExitCode 'compile dsl4'
    $rDec = Invoke-Tool $MxlDecompile @('-TemplatePath', $compiled) $Work
    Assert-Equal 0 $rDec.ExitCode "decompile dsl4 ($($rDec.StdErr))"
    $dsl = $rDec.StdOut | ConvertFrom-Json
    Assert-Equal '0-2' (@($dsl.namedAreas | Where-Object { $_.name -eq 'Cols02' })[0]).cols 'decompile keeps 0-2'
    Assert-Equal '1-2' (@($dsl.namedAreas | Where-Object { $_.name -eq 'Cols12' })[0]).cols 'decompile keeps 1-2'
    $rInfoDsl = Invoke-Tool $mxlInfo @('-TemplatePath', $compiled) $Work
    Assert-Equal 0 $rInfoDsl.ExitCode "mxl-info on compiled dsl4 ($($rInfoDsl.StdErr))"
    Assert-True (-not $rInfoDsl.StdOut.Contains('cols -1-')) "mxl-info leaked negative coord on compiled dsl4: $($rInfoDsl.StdOut)"
    Assert-True ($rInfoDsl.StdOut -match 'Cols02\s+Columns\s+cols 0-1\s+\(') "compiled Cols02 expected cols 0-1: $($rInfoDsl.StdOut)"
    Assert-True ($rInfoDsl.StdOut -match 'Cols12\s+Columns\s+cols 0-1\s+\(') "compiled Cols12 expected cols 0-1: $($rInfoDsl.StdOut)"
}

Register-Case 'cfe-patch-method: refuses unborrowed object/form without writing orphan bsl, succeeds when borrowed' {
    param($Work)
    $cfePatch = Join-Path $ToolsDir '1c-cfe-manage\scripts\cfe-patch-method.ps1'
    $cfgDir = Join-Path $Work 'cf'
    $extDir = Join-Path $Work 'cfe'
    New-Item -ItemType Directory -Path (Join-Path $cfgDir 'CommonModules\DemoMod\Ext') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $cfgDir 'Catalogs\Goods\Forms\ItemForm\Ext\Form') -Force | Out-Null
    New-Item -ItemType Directory -Path $extDir -Force | Out-Null
    $utf8Bom = New-Object System.Text.UTF8Encoding($true)
    [System.IO.File]::WriteAllText((Join-Path $cfgDir 'Configuration.xml'), '<MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses"><Configuration><Properties><Name>BaseCfg</Name></Properties></Configuration></MetaDataObject>', $utf8Bom)
    [System.IO.File]::WriteAllText((Join-Path $extDir 'Configuration.xml'), '<MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses"><Configuration><Properties><Name>Ext1</Name><NamePrefix>Ext1_</NamePrefix></Properties></Configuration></MetaDataObject>', $utf8Bom)
    $srcMod = "&НаСервере`r`nПроцедура ТестПроцедура() Экспорт`r`n`tСообщить(""ok"");`r`nКонецПроцедуры`r`n"
    [System.IO.File]::WriteAllText((Join-Path $cfgDir 'CommonModules\DemoMod\Ext\Module.bsl'), $srcMod, $utf8Bom)
    [System.IO.File]::WriteAllText((Join-Path $cfgDir 'Catalogs\Goods\Forms\ItemForm\Ext\Form\Module.bsl'), $srcMod, $utf8Bom)

    # Unborrowed common module -> must exit 1 and create no orphan Module.bsl
    $rUnb = Invoke-Tool $cfePatch @('-ExtensionPath', $extDir, '-ConfigPath', $cfgDir, '-ModulePath', 'CommonModule.DemoMod', '-MethodName', 'ТестПроцедура', '-InterceptorType', 'After') $Work
    Assert-Equal 1 $rUnb.ExitCode "unborrowed object must fail: $($rUnb.StdOut) $($rUnb.StdErr)"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $extDir 'CommonModules\DemoMod\Ext\Module.bsl'))) 'orphan Module.bsl created for unborrowed object'

    # Borrowed catalog without borrowed form -> must exit 1 and create no orphan form Module.bsl
    New-Item -ItemType Directory -Path (Join-Path $extDir 'Catalogs') -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $extDir 'Catalogs\Goods.xml'), '<MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses"><Catalog><Properties><Name>Goods</Name></Properties></Catalog></MetaDataObject>', $utf8Bom)
    $rUnbForm = Invoke-Tool $cfePatch @('-ExtensionPath', $extDir, '-ConfigPath', $cfgDir, '-ModulePath', 'Catalog.Goods.Form.ItemForm', '-MethodName', 'ТестПроцедура', '-InterceptorType', 'After') $Work
    Assert-Equal 1 $rUnbForm.ExitCode "unborrowed form must fail: $($rUnbForm.StdOut) $($rUnbForm.StdErr)"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $extDir 'Catalogs\Goods\Forms\ItemForm\Ext\Form\Module.bsl'))) 'orphan form Module.bsl created for unborrowed form'

    # Borrowed common module -> must succeed
    New-Item -ItemType Directory -Path (Join-Path $extDir 'CommonModules') -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $extDir 'CommonModules\DemoMod.xml'), '<MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses"><CommonModule><Properties><Name>DemoMod</Name></Properties></CommonModule></MetaDataObject>', $utf8Bom)
    $rOk = Invoke-Tool $cfePatch @('-ExtensionPath', $extDir, '-ConfigPath', $cfgDir, '-ModulePath', 'CommonModule.DemoMod', '-MethodName', 'ТестПроцедура', '-InterceptorType', 'After') $Work
    Assert-Equal 0 $rOk.ExitCode "borrowed object patch failed: $($rOk.StdOut) $($rOk.StdErr)"
    Assert-True (Test-Path -LiteralPath (Join-Path $extDir 'CommonModules\DemoMod\Ext\Module.bsl')) 'expected generated Module.bsl'
}

# ---------------------------------------------------------------- run

$root = Join-Path ([System.IO.Path]::GetTempPath()) ("1c-rules-regr-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $root -Force | Out-Null
$script:ToolRunIndex = 0
$script:ToolEvidenceDir = Join-Path $root 'tool-output'
if ($KeepWorkDir) { New-Item -ItemType Directory -Path $script:ToolEvidenceDir -Force | Out-Null }
Write-Host "Work dir: $root" -ForegroundColor DarkGray
Write-Host ''

$index = 0
foreach ($case in $script:Cases) {
    if ($case.Name -notlike $Filter) { continue }
    $index++
    if ($case.SkipReason) {
        $script:Skipped += $case.Name
        Write-Host "[SKIP] $($case.Name): $($case.SkipReason)" -ForegroundColor Yellow
        continue
    }
    $work = Join-Path $root ("case{0:d2}" -f $index)
    New-Item -ItemType Directory -Path $work -Force | Out-Null
    $previousGitCeiling = $env:GIT_CEILING_DIRECTORIES
    try {
        # Temp may be under this checkout. Do not discover that ancestor repository;
        # repositories explicitly initialized below this case remain discoverable.
        $env:GIT_CEILING_DIRECTORIES = $work
        & $case.Body $work
        Write-Host "[PASS] $($case.Name)" -ForegroundColor Green
    } catch {
        $script:Failures += "$($case.Name): $($_.Exception.Message)"
        Write-Host "[FAIL] $($case.Name)" -ForegroundColor Red
        Write-Host "       $($_.Exception.Message)" -ForegroundColor Red
    } finally {
        $env:GIT_CEILING_DIRECTORIES = $previousGitCeiling
    }
}

Write-Host ''
if ($index -eq 0) {
    Write-Host "No case matched filter '$Filter'." -ForegroundColor Yellow
    exit 1
}
$passed = $index - $script:Failures.Count - $script:Skipped.Count
if ($script:Failures.Count -eq 0) {
    Write-Host "$passed/$index passed, $($script:Skipped.Count) skipped, 0 failed." -ForegroundColor Green
    if (-not $KeepWorkDir) { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue }
    exit 0
}
Write-Host "$passed/$index passed, $($script:Skipped.Count) skipped, $($script:Failures.Count) failed." -ForegroundColor Red
Write-Host "Work dir kept for inspection: $root" -ForegroundColor Yellow
exit 1
