#Requires -Version 5.1
<#
.SYNOPSIS
    Offline regression tests for repo-ops.ps1 of the 1c-repository-manage skill.

.DESCRIPTION
    No 1C platform and no repository: every case runs the real repo-ops.ps1 against a
    fake 1cv8.exe compiled here. The fake finds /Out, /DumpResult and -Objects in its
    command line, copies a sample /Out log into place, writes the /DumpResult number,
    keeps a copy of the command line and of the objects XML, and exits with the code the
    case asks for.

    The sample logs under fixtures/repo-ops are built from the exact message texts the
    platform writes for repository operations, as recorded by upstream db-repo
    (Nikolay-Shirokov/cc-1c-skills): the lock is not atomic, "already locked by you"
    prints nothing, an unlock of an object you do not hold is a no-op line.

    NOTE: this file is deliberately pure ASCII, like tools/validate-rules.ps1 - Windows
    PowerShell 5.1 reads a BOM-less .ps1 as ANSI. Every Cyrillic object name comes from
    fixtures/repo-ops/names.txt.

.PARAMETER Filter
    Run only cases whose name matches this wildcard pattern.

.PARAMETER KeepWorkDir
    Do not delete the temp working directory - useful when a case fails.

.EXAMPLE
    powershell -NoProfile -File tools\tests\repo-ops-regression.ps1
#>
[CmdletBinding()]
param(
    [string]$Filter = '*',
    [switch]$KeepWorkDir
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$RepoRoot    = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$FixturesDir = Join-Path $PSScriptRoot 'fixtures\repo-ops'
$RepoOps     = Join-Path $RepoRoot 'content\skills\1c-repository-manage\tools\1c-repo-ops\scripts\repo-ops.ps1'

foreach ($required in @($RepoOps, $FixturesDir)) {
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

function Assert-Contains([string]$Text, [string]$Needle, [string]$What) {
    if (-not $Text -or -not $Text.Contains($Needle)) { Fail "$What : output does not contain [$Needle]`n----`n$Text" }
}

function Assert-NotContains([string]$Text, [string]$Needle, [string]$What) {
    if ($Text -and $Text.Contains($Needle)) { Fail "$What : output unexpectedly contains [$Needle]" }
}

$script:Names = @{}
foreach ($line in [System.IO.File]::ReadAllLines((Join-Path $FixturesDir 'names.txt'), [System.Text.Encoding]::UTF8)) {
    if ($line -match '^\s*#' -or $line -notmatch '=') { continue }
    $k, $v = $line -split '=', 2
    $script:Names[$k.Trim()] = $v.Trim()
}
function N([string]$Key) {
    if (-not $script:Names.ContainsKey($Key)) { throw "names.txt has no key $Key" }
    return $script:Names[$Key]
}

$FakeSource = @'
using System;
using System.IO;
using System.Text;

public static class Fake1cv8
{
    public static int Main(string[] args)
    {
        string outPath = null, resultPath = null, objectsPath = null, reportPath = null;
        for (int i = 0; i < args.Length - 1; i++)
        {
            string a = args[i];
            if (string.Equals(a, "/Out", StringComparison.OrdinalIgnoreCase)) outPath = args[i + 1];
            else if (string.Equals(a, "/DumpResult", StringComparison.OrdinalIgnoreCase)) resultPath = args[i + 1];
            else if (string.Equals(a, "-Objects", StringComparison.OrdinalIgnoreCase)) objectsPath = args[i + 1];
            else if (string.Equals(a, "/ConfigurationRepositoryReport", StringComparison.OrdinalIgnoreCase)) reportPath = args[i + 1];
            else if (string.Equals(a, "-ReportFile", StringComparison.OrdinalIgnoreCase)) reportPath = args[i + 1];
        }
        string capture = Environment.GetEnvironmentVariable("FAKE1C_CAPTURE");
        if (!string.IsNullOrEmpty(capture))
        {
            File.WriteAllText(capture, Environment.CommandLine, new UTF8Encoding(true));
            if (objectsPath != null && File.Exists(objectsPath)) File.Copy(objectsPath, capture + ".objects.xml", true);
        }
        string log = Environment.GetEnvironmentVariable("FAKE1C_LOG");
        if (outPath != null && !string.IsNullOrEmpty(log) && File.Exists(log)) File.Copy(log, outPath, true);
        string report = Environment.GetEnvironmentVariable("FAKE1C_REPORT");
        if (reportPath != null)
        {
            if (!string.IsNullOrEmpty(report) && File.Exists(report)) File.Copy(report, reportPath, true);
            else File.WriteAllText(reportPath, "fake repository report", new UTF8Encoding(true));
        }
        int exit = 0;
        int.TryParse(Environment.GetEnvironmentVariable("FAKE1C_EXIT") ?? "0", out exit);
        string result = Environment.GetEnvironmentVariable("FAKE1C_RESULT");
        if (resultPath != null && result != "none")
            File.WriteAllText(resultPath, string.IsNullOrEmpty(result) ? exit.ToString() : result);
        return exit;
    }
}
'@

function New-FakePlatform([string]$Dir) {
    New-Item -ItemType Directory -Path $Dir -Force | Out-Null
    $exe = Join-Path $Dir '1cv8.exe'
    Add-Type -TypeDefinition $FakeSource -OutputAssembly $exe -OutputType ConsoleApplication
    return $exe
}

# One case = one work dir with a .dev.env (so discovery never walks into the real
# environment), a fake infobase and a private TEMP.
function New-RepoCase([string]$Work, [string[]]$DevEnv = @()) {
    $ib = Join-Path $Work 'ib'
    New-Item -ItemType Directory -Path $ib -Force | Out-Null
    [System.IO.File]::WriteAllBytes((Join-Path $ib '1Cv8.1CD'), [byte[]]@())
    $tmp = Join-Path $Work 'tmp'
    New-Item -ItemType Directory -Path $tmp -Force | Out-Null
    $lines = @('# repo-ops regression case') + $DevEnv
    [System.IO.File]::WriteAllText((Join-Path $Work '.dev.env'), (($lines -join "`n") + "`n"), (New-Object System.Text.UTF8Encoding($false)))
    return [pscustomobject]@{ Work = $Work; Ib = $ib; Tmp = $tmp; Capture = (Join-Path $Work 'capture.txt') }
}

function Invoke-RepoOps($Case, [string[]]$ToolArgs, [string]$Log = '', [int]$Exit = 0, [string]$Result = '', [switch]$NoDefaults, [string]$Report = '') {
    $stdout = Join-Path $Case.Work ('stdout-' + [guid]::NewGuid().ToString('N') + '.txt')
    $stderr = $stdout + '.err'
    Remove-Item -LiteralPath $Case.Capture, ($Case.Capture + '.objects.xml') -Force -ErrorAction SilentlyContinue
    $saved = @{}
    foreach ($k in 'FAKE1C_LOG', 'FAKE1C_EXIT', 'FAKE1C_RESULT', 'FAKE1C_CAPTURE', 'FAKE1C_REPORT', 'TEMP', 'TMP') { $saved[$k] = [Environment]::GetEnvironmentVariable($k) }
    try {
        $env:FAKE1C_LOG = if ($Log) { if ([System.IO.Path]::IsPathRooted($Log)) { $Log } else { Join-Path $FixturesDir $Log } } else { '' }
        $env:FAKE1C_REPORT = if ($Report) { Join-Path $FixturesDir $Report } else { '' }
        $env:FAKE1C_EXIT = "$Exit"
        $env:FAKE1C_RESULT = $Result
        $env:FAKE1C_CAPTURE = $Case.Capture
        $env:TEMP = $Case.Tmp
        $env:TMP = $Case.Tmp
        $all = @()
        if (-not $NoDefaults) {
            $all += @('-V8Path', $script:FakeExe, '-InfoBasePath', $Case.Ib, '-RepositoryPath', (Join-Path $Case.Work 'repo'), '-RepositoryUser', 'Admin')
        }
        $all += $ToolArgs
        $psArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$RepoOps`"")
        foreach ($a in $all) {
            if ($a -eq '' -or $a -match '[\s"]') {
                $esc = [regex]::Replace($a, '(\\*)"', '$1$1\"')
                $esc = [regex]::Replace($esc, '(\\+)$', '$1$1')
                $psArgs += ('"' + $esc + '"')
            } else {
                $psArgs += $a
            }
        }
        $proc = Start-Process -FilePath 'powershell.exe' -ArgumentList $psArgs `
            -WorkingDirectory $Case.Work -NoNewWindow -Wait -PassThru `
            -RedirectStandardOutput $stdout -RedirectStandardError $stderr
        $out = [System.IO.File]::ReadAllText($stdout, [System.Text.Encoding]::UTF8)
        $err = [System.IO.File]::ReadAllText($stderr, [System.Text.Encoding]::UTF8)
        $objects = $null
        if (Test-Path -LiteralPath ($Case.Capture + '.objects.xml')) {
            $objects = [System.IO.File]::ReadAllText(($Case.Capture + '.objects.xml'), [System.Text.Encoding]::UTF8)
        }
        $cmd = $null
        if (Test-Path -LiteralPath $Case.Capture) { $cmd = [System.IO.File]::ReadAllText($Case.Capture, [System.Text.Encoding]::UTF8) }
        return [pscustomobject]@{
            ExitCode = $proc.ExitCode; Out = ($out + $err); Objects = $objects
            CommandLine = $cmd; Launched = ($null -ne $cmd)
        }
    } finally {
        foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }
        Remove-Item -LiteralPath $stdout, $stderr -Force -ErrorAction SilentlyContinue
    }
}

# ---------------------------------------------------------------- cases: lock

Register-Case 'lock: a partial lock reports every object and fails as a conflict' {
    param($Work)
    $c = New-RepoCase $Work
    $r = Invoke-RepoOps $c @('-Operation', 'lock', '-Objects', (N 'catalog'), '-IncludeChildObjects') 'lock-partial.log' 1
    Assert-Equal 1 $r.ExitCode 'exit code'
    Assert-Contains $r.Out 'Locked by you now (1):' 'locked list'
    Assert-Contains $r.Out ("  " + (N 'catalog')) 'locked object named'
    Assert-Contains $r.Out ((N 'form') + ' ') 'blocked object named'
    Assert-Contains $r.Out 'held by Ivanov' 'holder named'
    Assert-Contains $r.Out '[partial]' 'partial lock called out'
    Assert-Contains $r.Out 'never resolve it with -Force' 'conflict rule'
}

Register-Case 'lock: every requested object held by another user is a plain conflict' {
    param($Work)
    $c = New-RepoCase $Work
    $r = Invoke-RepoOps $c @('-Operation', 'lock', '-Objects', (N 'catalog')) 'lock-all-blocked.log' 1
    Assert-Equal 1 $r.ExitCode 'exit code'
    Assert-Contains $r.Out 'held by Ivanov' 'holder named'
    Assert-NotContains $r.Out '[partial]' 'nothing of ours is held'
}

Register-Case 'lock: already locked by you prints nothing and is a no-op success' {
    param($Work)
    $c = New-RepoCase $Work
    $r = Invoke-RepoOps $c @('-Operation', 'lock', '-Objects', (N 'catalog')) '' 0
    Assert-Equal 0 $r.ExitCode 'exit code'
    Assert-Contains $r.Out 'Already locked by you' 'no-op named'
    Assert-Contains $r.CommandLine '/DumpResult' 'batch verdict file requested'
    Assert-Contains $r.CommandLine '/DisableStartupMessages' 'startup messages disabled'
}

Register-Case 'lock: received objects are listed, saved and get the export command' {
    param($Work)
    $c = New-RepoCase $Work @('EXPORT_PATH=src/cf')
    $r = Invoke-RepoOps $c @('-Operation', 'lock', '-Objects', (N 'catalog'), '-Revised') 'lock-received.log' 0
    Assert-Equal 0 $r.ExitCode 'exit code'
    Assert-Contains $r.Out 'objects received from the repository (1):' 'received named'
    Assert-Contains $r.Out 'db-dump-xml.ps1' 'export command printed'
    Assert-Contains $r.Out '-Mode Partial -ObjectsFile' 'objects file passed'
    Assert-Contains $r.Out '-ConfigDir "src/cf"' 'EXPORT_PATH used'
    Assert-Contains $r.CommandLine '-revised' 'revised passed'
    $m = [regex]::Match($r.Out, 'Received objects list \(one owner per line\): (\S+)')
    Assert-True $m.Success 'received list path printed'
    $listed = @([System.IO.File]::ReadAllLines($m.Groups[1].Value, [System.Text.Encoding]::UTF8))
    Assert-Equal (N 'catalog') ($listed -join '|') 'received list content'
}

Register-Case 'lock: a clean lock suggests no re-export' {
    param($Work)
    $c = New-RepoCase $Work
    $r = Invoke-RepoOps $c @('-Operation', 'lock', '-Objects', (N 'partner')) 'lock-owner.log' 0
    Assert-Equal 0 $r.ExitCode 'exit code'
    Assert-Contains $r.Out 'Locked by you now (1):' 'locked list'
    Assert-NotContains $r.Out 'received from the repository' 'no received warning'
    Assert-NotContains $r.Out 'db-dump-xml' 'no export command'
}

Register-Case 'lock: an attribute and a tabular section lock their owner once' {
    param($Work)
    $c = New-RepoCase $Work
    $objects = (N 'partnerAttr') + ',' + (N 'partnerTs')
    $r = Invoke-RepoOps $c @('-Operation', 'lock', '-Objects', $objects) 'lock-owner.log' 0
    Assert-Equal 0 $r.ExitCode 'exit code'
    Assert-Contains $r.Out ((N 'partnerAttr') + ' -> ' + (N 'partner')) 'substitution named'
    Assert-True ($null -ne $r.Objects) 'objects XML passed to the platform'
    Assert-Equal 1 ([regex]::Matches($r.Objects, '<Object ')).Count 'one object entry'
    Assert-Contains $r.Objects ('fullName="' + (N 'partner') + '"') 'owner in the list'
}

Register-Case 'lock: the root alone is allowed, the root with child objects is refused' {
    param($Work)
    $c = New-RepoCase $Work
    $r = Invoke-RepoOps $c @('-Operation', 'lock', '-Objects', (N 'root')) '' 0
    Assert-Equal 0 $r.ExitCode 'root-only lock'
    Assert-Contains $r.Objects '<Configuration includeChildObjects="false"/>' 'root element'
    Assert-NotContains $r.Objects 'fullName=' 'no object entry for the root'
    $r = Invoke-RepoOps $c @('-Operation', 'lock', '-Objects', 'Configuration', '-IncludeChildObjects') '' 0
    Assert-Equal 1 $r.ExitCode 'root with children'
    Assert-Contains $r.Out 'means the WHOLE configuration' 'refusal names the scope'
    Assert-True (-not $r.Launched) 'platform not started'
    $r = Invoke-RepoOps $c @('-Operation', 'commit', '-Objects', ((N 'root') + ',' + (N 'partner')), '-Comment', 'TASK-1: new catalog') 'commit-unchanged.log' 0
    Assert-Equal 0 $r.ExitCode 'root plus new object commit'
    Assert-Contains $r.Objects '<Configuration includeChildObjects="false"/>' 'root in the commit list'
    Assert-Contains $r.Objects ('fullName="' + (N 'partner') + '"') 'new object in the commit list'
}

# ---------------------------------------------------------------- cases: unlock / commit / update

Register-Case 'unlock: an object you do not hold is a no-op, not a failure' {
    param($Work)
    $c = New-RepoCase $Work
    $r = Invoke-RepoOps $c @('-Operation', 'unlock', '-Objects', (N 'catalog')) 'unlock-noop.log' 0
    Assert-Equal 0 $r.ExitCode 'exit code'
    Assert-Contains $r.Out 'nothing to release (no-op)' 'no-op named'
    Assert-NotContains $r.Out 'failure line' 'not elevated by the log scan'
}

Register-Case 'unlock: local changes refuse the unlock and name the objects' {
    param($Work)
    $c = New-RepoCase $Work
    $r = Invoke-RepoOps $c @('-Operation', 'unlock', '-Objects', (N 'catalog')) 'unlock-modified.log' 1
    Assert-Equal 1 $r.ExitCode 'exit code'
    Assert-Contains $r.Out 'Unlock refused: these objects have local changes (1):' 'refusal named'
}

Register-Case 'unlock: -Force that leaves another user''s lock in place is a failure' {
    param($Work)
    $c = New-RepoCase $Work @('REPOSITORY_ALLOW_FORCE=true')
    $r = Invoke-RepoOps $c @('-Operation', 'unlock', '-Objects', (N 'catalog'), '-Force', '-ConfirmDiscardChanges') 'unlock-other-holder.log' 0
    Assert-Equal 1 $r.ExitCode 'exit code'
    Assert-Contains $r.Out 'NOT released' 'not released named'
    Assert-Contains $r.Out 'held by Ivanov' 'holder named'
    Assert-Contains $r.CommandLine '-force' 'force passed'
}

Register-Case 'unlock: another user''s lock without -Force is a named no-op' {
    param($Work)
    $c = New-RepoCase $Work
    $r = Invoke-RepoOps $c @('-Operation', 'unlock', '-Objects', (N 'catalog')) 'unlock-other-holder.log' 0
    Assert-Equal 0 $r.ExitCode 'exit code'
    Assert-Contains $r.Out 'not yours, nothing to release' 'no-op named'
    Assert-Contains $r.Out 'held by Ivanov' 'holder named'
}

# ---------------------------------------------------------------- cases: diff

Register-Case 'diff: without -Version the head version is read first' {
    param($Work)
    $c = New-RepoCase $Work
    $r = Invoke-RepoOps $c @('-Operation', 'diff') '' 0 -Report 'report-head.txt'
    Assert-Equal 0 $r.ExitCode 'exit code'
    Assert-Contains $r.Out 'repository head: version 7' 'head named'
    Assert-Contains $r.CommandLine '/CompareCfg' 'comparison launched'
    Assert-Contains $r.CommandLine '-SecondVersion 7' 'head passed to the comparison'
}

Register-Case 'diff: an unreadable head stops before the comparison' {
    param($Work)
    $c = New-RepoCase $Work
    $r = Invoke-RepoOps $c @('-Operation', 'diff') '' 0
    Assert-Equal 1 $r.ExitCode 'exit code'
    Assert-Contains $r.Out 'head version could not be read' 'failure named'
    Assert-NotContains $r.CommandLine '/CompareCfg' 'comparison not launched'
}

Register-Case 'diff: an explicit -Version skips the head report' {
    param($Work)
    $c = New-RepoCase $Work
    $r = Invoke-RepoOps $c @('-Operation', 'diff', '-Version', '5') '' 0
    Assert-Equal 0 $r.ExitCode 'exit code'
    Assert-Contains $r.CommandLine '-SecondVersion 5' 'version passed'
    Assert-NotContains $r.Out 'repository head' 'no head lookup'
}

Register-Case 'commit: nothing changed creates no version and says so' {
    param($Work)
    $c = New-RepoCase $Work
    $r = Invoke-RepoOps $c @('-Operation', 'commit', '-Objects', (N 'catalog'), '-Comment', 'TASK-1: x') 'commit-unchanged.log' 0
    Assert-Equal 0 $r.ExitCode 'exit code'
    Assert-Contains $r.Out 'Unchanged - not committed (1):'.Replace(' - ', ' ' + [char]0x2014 + ' ') 'unchanged list'
    Assert-Contains $r.Out 'No new repository version was created' 'no version'
}

Register-Case 'commit: -CommentFile passes quotes and every line' {
    param($Work)
    $c = New-RepoCase $Work
    $file = Join-Path $Work 'comment.txt'
    $q = [string][char]34
    [System.IO.File]::WriteAllText($file, ('TASK-1: ' + $q + 'x' + $q + "`r`nsecond line`n"), (New-Object System.Text.UTF8Encoding($true)))
    $r = Invoke-RepoOps $c @('-Operation', 'commit', '-Objects', (N 'catalog'), '-CommentFile', $file) 'commit-unchanged.log' 0
    Assert-Equal 0 $r.ExitCode 'exit code'
    Assert-Contains $r.CommandLine ('-comment ' + $q + 'TASK-1: ' + $q + $q + 'x' + $q + $q + $q) 'quotes doubled, kept'
    Assert-Contains $r.CommandLine ('-comment ' + $q + 'second line' + $q) 'second line'
    $r = Invoke-RepoOps $c @('-Operation', 'commit', '-Objects', (N 'catalog'), '-CommentFile', $file, '-Comment', 'x') 'commit-unchanged.log' 0
    Assert-Equal 1 $r.ExitCode 'both comments refused'
    $r = Invoke-RepoOps $c @('-Operation', 'commit', '-Objects', (N 'catalog'), '-CommentFile', (Join-Path $Work 'missing.txt')) 'commit-unchanged.log' 0
    Assert-Equal 1 $r.ExitCode 'missing file refused'
    $r = Invoke-RepoOps $c @('-Operation', 'status', '-CommentFile', $file) '' 0
    Assert-Equal 1 $r.ExitCode 'not a commit'
    [System.IO.File]::WriteAllBytes($file, [byte[]](0xCF, 0xF0, 0xE8, 0xE2, 0xE5, 0xF2))
    $r = Invoke-RepoOps $c @('-Operation', 'commit', '-Objects', (N 'catalog'), '-CommentFile', $file) 'commit-unchanged.log' 0
    Assert-Equal 1 $r.ExitCode 'a file that is not UTF-8 is refused'
    [System.IO.File]::WriteAllText($file, "  `r`n")
    $r = Invoke-RepoOps $c @('-Operation', 'commit', '-Objects', (N 'catalog'), '-CommentFile', $file) 'commit-unchanged.log' 0
    Assert-Equal 1 $r.ExitCode 'an empty comment is refused'
}

Register-Case 'display: a short password is masked by its key, not as a substring' {
    param($Work)
    $c = New-RepoCase $Work
    $r = Invoke-RepoOps $c @('-Operation', 'commit', '-Objects', (N 'catalog'), '-Comment', 'TASK-1: version 2.1', '-RepositoryPassword', '1') 'commit-unchanged.log' 0
    Assert-Equal 0 $r.ExitCode 'exit code'
    Assert-Contains $r.Out '-comment "TASK-1: version 2.1"' 'comment intact in Running:'
    Assert-Contains $r.Out '/ConfigurationRepositoryP"***"' 'password masked by its key'
    Assert-NotContains $r.Out '/ConfigurationRepositoryP"1"' 'password not shown'
    Assert-NotContains $r.Out 'TASK-***' 'digits of the comment not masked'
    Assert-Contains $r.CommandLine '/ConfigurationRepositoryP"1"' 'the platform still gets the password'
}

Register-Case 'update: success without an operation block means an unbound infobase' {
    param($Work)
    $c = New-RepoCase $Work
    $r = Invoke-RepoOps $c @('-Operation', 'update', '-Objects', (N 'catalog')) 'update-unbound.log' 0
    Assert-Equal 1 $r.ExitCode 'exit code'
    Assert-Contains $r.Out 'printed no repository operation block' 'refusal named'
    $r = Invoke-RepoOps $c @('-Operation', 'update', '-Objects', (N 'catalog')) 'update-current.log' 0
    Assert-Equal 0 $r.ExitCode 'bound and current'
    Assert-Contains $r.Out 'already current' 'nothing to receive'
}

Register-Case 'missing objects and an empty platform list are errors' {
    param($Work)
    $c = New-RepoCase $Work
    $r = Invoke-RepoOps $c @('-Operation', 'lock', '-Objects', (N 'missing')) 'missing.log' 0
    Assert-Equal 1 $r.ExitCode 'exit code'
    Assert-Contains $r.Out 'objects not found in the configuration (1):' 'missing named'
    Assert-Contains $r.Out (N 'missing') 'missing object printed'
}

# ---------------------------------------------------------------- cases: verdict and connection

Register-Case 'verdict: /DumpResult decides when the exit code is 0' {
    param($Work)
    $c = New-RepoCase $Work
    $r = Invoke-RepoOps $c @('-Operation', 'commit', '-Objects', (N 'catalog'), '-Comment', 'TASK-1: x') 'commit-unchanged.log' 0 'none'
    Assert-Equal 1 $r.ExitCode 'result file missing'
    Assert-Contains $r.Out '/DumpResult was not written' 'missing result named'
    $r = Invoke-RepoOps $c @('-Operation', 'commit', '-Objects', (N 'catalog'), '-Comment', 'TASK-1: x') 'commit-unchanged.log' 0 '101'
    Assert-True ($r.ExitCode -ne 0) 'non-zero result fails the run'
    Assert-Contains $r.Out '/DumpResult reports 101' 'result value named'
}

Register-Case 'connection: tcp server unreachable versus missing credentials' {
    param($Work)
    $c = New-RepoCase $Work
    $r = Invoke-RepoOps $c @('-Operation', 'status', '-V8Path', $script:FakeExe, '-InfoBasePath', $c.Ib, '-RepositoryPath', 'tcp://srv01/app', '-RepositoryUser', 'Admin') 'connection.log' 1 -NoDefaults
    Assert-Equal 1 $r.ExitCode 'exit code'
    Assert-Contains $r.Out 'repository server unreachable at srv01:1542' 'server named'
    Assert-NotContains $r.Out 'credentials missing' 'credentials are set'
    $r = Invoke-RepoOps $c @('-Operation', 'status', '-V8Path', $script:FakeExe, '-InfoBasePath', $c.Ib, '-RepositoryPath', 'tcp://srv01:2541/app') 'connection.log' 1 -NoDefaults
    Assert-Contains $r.Out 'repository credentials missing' 'empty user named'
    Assert-Contains $r.Out 'srv01:2541' 'explicit port kept'
    $r = Invoke-RepoOps $c @('-Operation', 'status', '-V8Path', $script:FakeExe, '-InfoBasePath', $c.Ib, '-RepositoryPath', 'tcp://srv01/app', '-RepositoryUser', 'Admin') 'connection.log' 0 -NoDefaults
    Assert-Equal 1 $r.ExitCode 'exit 0 with the connection line is elevated'
}

# ---------------------------------------------------------------- cases: gates

Register-Case 'gates: empty list, wildcard and force stay refused before any launch' {
    param($Work)
    $c = New-RepoCase $Work
    foreach ($callArgs in @(
            @('-Operation', 'lock'),
            @('-Operation', 'commit', '-Objects', '*', '-Comment', 'x'),
            @('-Operation', 'commit', '-Objects', (N 'catalog')),
            @('-Operation', 'unlock', '-Objects', (N 'catalog'), '-Force', '-ConfirmDiscardChanges'),
            @('-Operation', 'status', '-Objects', (N 'catalog')))) {
        $r = Invoke-RepoOps $c $callArgs '' 0
        Assert-Equal 1 $r.ExitCode ("refused: " + ($callArgs -join ' '))
        Assert-True (-not $r.Launched) ("platform not started: " + ($callArgs -join ' '))
    }
    $c2 = New-RepoCase (Join-Path $Work 'allow') @('REPOSITORY_ALLOW_FORCE=true')
    $r = Invoke-RepoOps $c2 @('-Operation', 'update', '-Objects', (N 'catalog'), '-Force') '' 0
    Assert-Equal 1 $r.ExitCode 'force without confirmation'
    Assert-True (-not $r.Launched) 'platform not started without confirmation'
}

Register-Case 'gates: INFOBASE_ROLE=prod allows only read-only operations on the project base' {
    param($Work)
    $c = New-RepoCase $Work @('INFOBASE_PATH=ib', 'INFOBASE_ROLE=prod', 'REPOSITORY_PATH=repo', 'REPOSITORY_USER=Admin')
    $base = @('-V8Path', $script:FakeExe)
    $r = Invoke-RepoOps $c ($base + @('-Operation', 'lock', '-Objects', (N 'catalog'))) '' 0 -NoDefaults
    Assert-Equal 1 $r.ExitCode 'lock refused'
    Assert-Contains $r.Out 'INFOBASE_ROLE=prod' 'role named'
    Assert-True (-not $r.Launched) 'platform not started'
    $r = Invoke-RepoOps $c ($base + @('-Operation', 'lock', '-Objects', (N 'catalog'), '-InfoBasePath', $c.Ib)) '' 0 -NoDefaults
    Assert-Equal 1 $r.ExitCode 'the same base spelled explicitly is refused too'
    $r = Invoke-RepoOps $c ($base + @('-Operation', 'status')) '' 0 -NoDefaults
    Assert-Equal 0 $r.ExitCode 'status runs'
    Assert-Contains $r.CommandLine ('/F "' + $c.Ib + '"') 'relative INFOBASE_PATH anchored at the .dev.env root'
}

Register-Case 'paths: spaces, Cyrillic, brackets and File="..." wrapper work in repo-ops, compound string and quotes are refused' {
    param($Work)
    $cyr = [regex]::Unescape('\u0411\u0430\u0437\u0430 1\u0421 [\u0442\u0435\u0441\u0442]')
    $ibDir = Join-Path $Work $cyr
    $repoDir = Join-Path $Work ([regex]::Unescape('\u0425\u0440\u0430\u043d\u0438\u043b\u0438\u0449\u0435 [1\u0421] \u043f\u0440\u043e\u0431\u0435\u043b'))
    $reportFile = Join-Path (Join-Path $Work ([regex]::Unescape('\u041e\u0442\u0447\u0451\u0442\u044b [1\u0421]'))) 'status report.txt'
    [void][System.IO.Directory]::CreateDirectory($ibDir)
    [System.IO.File]::WriteAllBytes((Join-Path $ibDir '1Cv8.1CD'), [byte[]]@())
    $c = New-RepoCase $Work @()

    $wrappedIb = "File=`"$ibDir\\\`";"
    $r = Invoke-RepoOps $c @('-V8Path', $script:FakeExe, '-Operation', 'status', '-InfoBasePath', $wrappedIb, '-RepositoryPath', ($repoDir + '\\'), '-RepositoryUser', 'Admin', '-ReportFile', $reportFile) '' 0 -NoDefaults
    Assert-Equal 0 $r.ExitCode "spaced/bracketed status failed: $($r.Out)"
    Assert-Contains $r.CommandLine ('/F "' + $ibDir + '"') 'unwrapped /F path'
    Assert-Contains $r.CommandLine ('/ConfigurationRepositoryF "' + $repoDir + '"') 'cleaned repository path'
    Assert-True (Test-Path -LiteralPath $reportFile) 'report file in nested bracketed dir created'

    $rBad = Invoke-RepoOps $c @('-V8Path', $script:FakeExe, '-Operation', 'status', '-InfoBasePath', "File=`"$ibDir`";Locale=`"ru_RU`"", '-RepositoryPath', $repoDir) '' 0 -NoDefaults
    Assert-Equal 1 $rBad.ExitCode 'compound connection string refused'
    Assert-True (-not $rBad.Launched) 'compound string must not launch platform'

    $rSrv = Invoke-RepoOps $c @('-V8Path', $script:FakeExe, '-Operation', 'status', '-InfoBaseServer', 'srv"bad', '-InfoBaseRef', 'db', '-RepositoryPath', $repoDir) '' 0 -NoDefaults
    Assert-Equal 1 $rSrv.ExitCode 'quote in -InfoBaseServer refused'
    Assert-True (-not $rSrv.Launched) 'bad server must not launch platform'
}

Register-Case 'lock hint: failed run prints locking PID and still outputs the /Out log' {
    param($Work)
    $c = New-RepoCase $Work
    $ibFile = Join-Path $c.Ib '1Cv8.1CD'
    $lockLog = Join-Path $Work 'locked.log'
    [System.IO.File]::WriteAllText($lockLog, [regex]::Unescape('\u0411\u0430\u0437\u0430 \u0434\u0430\u043d\u043d\u044b\u0445 \u0437\u0430\u0431\u043b\u043e\u043a\u0438\u0440\u043e\u0432\u0430\u043d\u0430'), (New-Object System.Text.UTF8Encoding($true)))
    $ready = Join-Path $Work 'repo-lock-ready.flag'
    $lockScript = "`$fs = [System.IO.File]::Open('$($ibFile.Replace("'", "''"))', [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::Read); [System.IO.File]::WriteAllText('$($ready.Replace("'", "''"))', 'ok'); Start-Sleep -Seconds 30; `$fs.Dispose()"
    $enc = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($lockScript))
    $p = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-EncodedCommand', $enc) -WindowStyle Hidden -PassThru
    try {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while (-not (Test-Path -LiteralPath $ready) -and $sw.ElapsedMilliseconds -lt 5000) { Start-Sleep -Milliseconds 30 }
        Assert-True (Test-Path -LiteralPath $ready) '1Cv8.1CD locker did not acquire handle'
        $r = Invoke-RepoOps $c @('-Operation', 'status') $lockLog 1
        Assert-Equal 1 $r.ExitCode 'locked status exit code'
        Assert-NotContains $r.Out 'ParameterBindingException' 'no parameter binding error'
        Assert-NotContains $r.Out 'Cannot find a parameter' 'no unknown parameter error'
        Assert-Contains $r.Out '[hint]' 'lock hint printed'
        Assert-Contains $r.Out ("PID $($p.Id)") "locking PID $($p.Id) named"
        Assert-Contains $r.Out '--- Log (/Out) ---' '/Out log still printed after hint'
    } finally {
        if ($p -and -not $p.HasExited) { try { Stop-Process -Id $p.Id -Force } catch {} }
    }
}

# ---------------------------------------------------------------- cases: history audit

Register-Case 'audit: offline TXT report detects empty comment, missing ticket, deletions, consecutive different authors, mass exclusion and approved tasks' {
    param($Work)
    $c = New-RepoCase $Work
    $rep = Join-Path $FixturesDir 'report-history-audit.txt'
    $approved = Join-Path $Work 'approved.txt'
    [System.IO.File]::WriteAllText($approved, "COM-1`nCOM-3`nCOM-9`n", (New-Object System.Text.UTF8Encoding($false)))
    $mdOut = Join-Path $Work 'audit.md'

    # Offline audit needs no V8Path / IB / REPOSITORY_PATH
    $r = Invoke-RepoOps $c @('-Operation', 'audit', '-ReportFile', $rep, '-MassThreshold', '5', '-ApprovedTasksFile', $approved, '-MarkdownOut', $mdOut, '-Json') '' 0 -NoDefaults
    Assert-Equal 0 $r.ExitCode "offline audit exit code: $($r.Out)"
    Assert-True (-not $r.Launched) 'offline audit must not launch 1cv8.exe'
    $json = $r.Out | ConvertFrom-Json
    Assert-Equal 'txt' $json.format 'detected TXT format'
    Assert-Equal 6 $json.versionCount 'all 6 versions parsed'
    $rules = @($json.findings | ForEach-Object { $_.rule })
    Assert-True ($rules -contains 'empty_comment') 'v1 empty comment flagged'
    Assert-True ($rules -contains 'missing_ticket') 'v4 missing ticket flagged'
    Assert-True ($rules -contains 'deleted_objects') 'v5 deleted object flagged'
    Assert-True ($rules -contains 'different_authors_consecutive') 'consecutive different authors on module B flagged'
    Assert-True ($rules -contains 'unapproved_ticket') 'COM-2 unapproved flagged'
    Assert-True ($rules -contains 'missing_approved_ticket') 'COM-9 missing approved flagged'
    Assert-Equal 1 $json.noticeCount 'v1 mass version recorded as notice'
    $modA = [regex]::Unescape('\u041e\u0431\u0449\u0438\u0439\u041c\u043e\u0434\u0443\u043b\u044c.\u0410')
    $modB = [regex]::Unescape('\u041e\u0431\u0449\u0438\u0439\u041c\u043e\u0434\u0443\u043b\u044c.\u0411')
    $authorFindings = @($json.findings | Where-Object { $_.rule -eq 'different_authors_consecutive' })
    Assert-Equal 1 $authorFindings.Count 'only module B has consecutive different authors (v1 mass excluded, module A is single author)'
    Assert-Equal $modB $authorFindings[0].object 'module B flagged'
    Assert-NotContains $authorFindings[0].message $modA 'module A not falsely flagged'
    Assert-True (Test-Path -LiteralPath $mdOut) 'markdown report created'
    $mdText = [System.IO.File]::ReadAllText($mdOut, [System.Text.Encoding]::UTF8)
    Assert-Contains $mdText '| COM-1 | v2, v3 |' 'tickets table in markdown'

    $rFail = Invoke-RepoOps $c @('-Operation', 'audit', '-ReportFile', $rep, '-FailOnFindings') '' 0 -NoDefaults
    Assert-Equal 2 $rFail.ExitCode '-FailOnFindings returns exit 2 when findings exist'
}

Register-Case 'audit: MXL format handles escaped quotes, empty comment cells and consecutive authors' {
    param($Work)
    $c = New-RepoCase $Work
    $rep = Join-Path $FixturesDir 'report-history-audit.mxl'
    $r = Invoke-RepoOps $c @('-Operation', 'audit', '-ReportFile', $rep, '-Json') '' 0 -NoDefaults
    Assert-Equal 0 $r.ExitCode "mxl audit exit code: $($r.Out)"
    $json = $r.Out | ConvertFrom-Json
    Assert-Equal 'mxl' $json.format 'detected MXL format'
    Assert-Equal 2 $json.versionCount '2 MXL versions parsed'
    $q = [string][char]34
    Assert-Contains $json.versions[0].comment ('TASK-10 ' + $q) 'unescaped doubled quotes in MXL comment'
    $rules = @($json.findings | ForEach-Object { $_.rule })
    Assert-True ($rules -contains 'empty_comment') 'v11 empty {1,0} comment detected'
    Assert-True ($rules -contains 'deleted_objects') 'v10 deletion detected'
    Assert-True ($rules -contains 'different_authors_consecutive') 'v10->v11 consecutive author switch detected'
}

Register-Case 'audit: -Operation history -Audit runs designer report then audits it, rejects bad combinations' {
    param($Work)
    $c = New-RepoCase $Work
    $r = Invoke-RepoOps $c @('-Operation', 'history', '-Audit', '-MassThreshold', '5', '-FailOnFindings') '' 0 -Report 'report-history-audit.txt'
    Assert-Equal 2 $r.ExitCode 'history -Audit propagates -FailOnFindings exit 2'
    Assert-True $r.Launched 'designer launched for history -Audit'
    Assert-Contains $r.CommandLine '/ConfigurationRepositoryReport' 'report command issued'
    Assert-Contains $r.Out '[different_authors_consecutive]' 'audit output printed after report'

    $rGrp = Invoke-RepoOps $c @('-Operation', 'history', '-Audit', '-GroupBy', 'object') '' 0
    Assert-Equal 1 $rGrp.ExitCode 'GroupBy object refused with -Audit'
    Assert-True (-not $rGrp.Launched) 'platform not launched on GroupBy conflict'

    $rBadOp = Invoke-RepoOps $c @('-Operation', 'status', '-Audit') '' 0
    Assert-Equal 1 $rBadOp.ExitCode '-Audit refused on status'
    Assert-True (-not $rBadOp.Launched) 'platform not launched on -Audit with status'

    $junk = Join-Path $Work 'junk.txt'
    [System.IO.File]::WriteAllText($junk, 'not a repository report', (New-Object System.Text.UTF8Encoding($false)))
    $rJunk = Invoke-RepoOps $c @('-Operation', 'audit', '-ReportFile', $junk) '' 0 -NoDefaults
    Assert-Equal 1 $rJunk.ExitCode 'unrecognized report fails with exit 1'
}

Register-Case 'audit: TXT comment lines resembling object section headers do not truncate comment' {
    param($Work)
    $c = New-RepoCase $Work
    $rep = Join-Path $Work 'comment-sections.txt'
    $txt = @(
        ([regex]::Unescape('\u041e\u0442\u0447\u0435\u0442 \u043f\u043e \u0432\u0435\u0440\u0441\u0438\u044f\u043c \u0445\u0440\u0430\u043d\u0438\u043b\u0438\u0449\u0430:') + "`tC:\Repo")
        ''
        ([regex]::Unescape('\u0412\u0435\u0440\u0441\u0438\u044f:') + "`t12")
        ([regex]::Unescape('\u0412\u0435\u0440\u0441\u0438\u044f \u043a\u043e\u043d\u0444\u0438\u0433\u0443\u0440\u0430\u0446\u0438\u0438:') + "`t")
        ([regex]::Unescape('\u041f\u043e\u043b\u044c\u0437\u043e\u0432\u0430\u0442\u0435\u043b\u044c:') + "`t" + [regex]::Unescape('\u0410\u0432\u0442\u043e\u0440 \u0410'))
        ([regex]::Unescape('\u0414\u0430\u0442\u0430 \u0441\u043e\u0437\u0434\u0430\u043d\u0438\u044f:') + "`t07.12.2026")
        ([regex]::Unescape('\u0412\u0440\u0435\u043c\u044f \u0441\u043e\u0437\u0434\u0430\u043d\u0438\u044f:') + "`t10:00:00")
        ([regex]::Unescape('\u041a\u043e\u043c\u043c\u0435\u043d\u0442\u0430\u0440\u0438\u0439:'))
        ([regex]::Unescape('\u0418\u0437\u043c\u0435\u043d\u0435\u043d\u044b:'))
        '  - detail 1'
        ('  ' + [regex]::Unescape('\u0423\u0434\u0430\u043b\u0435\u043d\u044b:'))
        '  - detail 2'
        ('  ' + [regex]::Unescape('\u0418\u0437\u043c\u0435\u043d\u0435\u043d\u044b 2'))
        '  - detail 3'
        ("`t" + [regex]::Unescape('\u0423\u0434\u0430\u043b\u0435\u043d\u044b') + "`t1")
        ("`tnot-an-object")
        'COM-42: real ticket after fake section headers'
        ''
        ("`t" + [regex]::Unescape('\u0418\u0437\u043c\u0435\u043d\u0435\u043d\u044b') + "`t1")
        ("`t" + [regex]::Unescape('\u041e\u0431\u0449\u0438\u0439\u041c\u043e\u0434\u0443\u043b\u044c.\u0410'))
    ) -join "`r`n"
    [System.IO.File]::WriteAllText($rep, $txt, (New-Object System.Text.UTF8Encoding($true)))

    $r = Invoke-RepoOps $c @('-Operation', 'audit', '-ReportFile', $rep, '-Json', '-FailOnFindings') '' 0 -NoDefaults
    Assert-Equal 0 $r.ExitCode "expected zero findings (exit 0), got $($r.ExitCode): $($r.Out)"
    $json = $r.Out | ConvertFrom-Json
    Assert-Equal 1 $json.versionCount 'single version parsed'
    Assert-Equal 0 $json.findingCount 'no false missing_ticket or deleted_objects'
    Assert-Contains $json.versions[0].comment 'COM-42: real ticket after fake section headers' 'ticket preserved in full comment'
    $objs = @($json.versions[0].objects)
    Assert-Equal 1 $objs.Count 'only real modified object counted'
    $modA = [regex]::Unescape('\u041e\u0431\u0449\u0438\u0439\u041c\u043e\u0434\u0443\u043b\u044c.\u0410')
    Assert-Equal $modA $objs[0].name 'real object name parsed'
    Assert-Equal '~' $objs[0].kind 'real object kind is modified'
}

# ---------------------------------------------------------------- run

$root = Join-Path ([System.IO.Path]::GetTempPath()) ("1c-rules-repo-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $root -Force | Out-Null
Write-Host "Work dir: $root" -ForegroundColor DarkGray
$script:FakeExe = New-FakePlatform (Join-Path $root 'fake-platform\bin')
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
