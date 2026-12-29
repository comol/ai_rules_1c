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
using System.Threading;

public static class Fake1cv8
{
    public static int Main(string[] args)
    {
        string outPath = null, resultPath = null, objectsPath = null, reportPath = null;
        bool isDbUpdate = false;
        for (int i = 0; i < args.Length; i++)
        {
            string a = args[i];
            if (string.Equals(a, "/UpdateDBCfg", StringComparison.OrdinalIgnoreCase)) isDbUpdate = true;
            if (i < args.Length - 1)
            {
                if (string.Equals(a, "/Out", StringComparison.OrdinalIgnoreCase)) outPath = args[i + 1];
                else if (string.Equals(a, "/DumpResult", StringComparison.OrdinalIgnoreCase)) resultPath = args[i + 1];
                else if (string.Equals(a, "-Objects", StringComparison.OrdinalIgnoreCase)) objectsPath = args[i + 1];
                else if (string.Equals(a, "/ConfigurationRepositoryReport", StringComparison.OrdinalIgnoreCase)) reportPath = args[i + 1];
                else if (string.Equals(a, "-ReportFile", StringComparison.OrdinalIgnoreCase)) reportPath = args[i + 1];
            }
        }
        int sleepMs = 0;
        int.TryParse(Environment.GetEnvironmentVariable("FAKE1C_SLEEP_MS") ?? "0", out sleepMs);
        if (sleepMs > 0) Thread.Sleep(sleepMs);
        string waitFile = Environment.GetEnvironmentVariable("FAKE1C_WAIT_FILE");
        if (!string.IsNullOrEmpty(waitFile))
        {
            for (int w = 0; w < 400 && !File.Exists(waitFile); w++) Thread.Sleep(50);
        }
        string capture = Environment.GetEnvironmentVariable("FAKE1C_CAPTURE");
        if (!string.IsNullOrEmpty(capture))
        {
            File.WriteAllText(capture, Environment.CommandLine, new UTF8Encoding(true));
            File.AppendAllText(capture + ".calls", Environment.CommandLine + Environment.NewLine, new UTF8Encoding(false));
            if (objectsPath != null && File.Exists(objectsPath)) File.Copy(objectsPath, capture + ".objects.xml", true);
        }
        string log = isDbUpdate ? Environment.GetEnvironmentVariable("FAKE1C_DBUPDATE_LOG") : Environment.GetEnvironmentVariable("FAKE1C_LOG");
        if (outPath != null && !string.IsNullOrEmpty(log) && File.Exists(log)) File.Copy(log, outPath, true);
        string report = Environment.GetEnvironmentVariable("FAKE1C_REPORT");
        if (reportPath != null)
        {
            if (!string.IsNullOrEmpty(report) && File.Exists(report)) File.Copy(report, reportPath, true);
            else File.WriteAllText(reportPath, "fake repository report", new UTF8Encoding(true));
        }
        int exit = 0;
        string exitEnv = isDbUpdate ? Environment.GetEnvironmentVariable("FAKE1C_DBUPDATE_EXIT") : Environment.GetEnvironmentVariable("FAKE1C_EXIT");
        int.TryParse(exitEnv ?? "0", out exit);
        string result = isDbUpdate ? Environment.GetEnvironmentVariable("FAKE1C_DBUPDATE_RESULT") : Environment.GetEnvironmentVariable("FAKE1C_RESULT");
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

function Invoke-RepoOps(
    $Case, [string[]]$ToolArgs, [string]$Log = '', [int]$Exit = 0, [string]$Result = '',
    [switch]$NoDefaults, [string]$Report = '',
    [string]$DbUpdateLog = '', [int]$DbUpdateExit = 0, [string]$DbUpdateResult = '', [int]$SleepMs = 0, [string]$WaitFile = ''
) {
    $stdout = Join-Path $Case.Work ('stdout-' + [guid]::NewGuid().ToString('N') + '.txt')
    $stderr = $stdout + '.err'
    Remove-Item -LiteralPath $Case.Capture, ($Case.Capture + '.calls'), ($Case.Capture + '.objects.xml') -Force -ErrorAction SilentlyContinue
    $saved = @{}
    foreach ($k in 'FAKE1C_LOG', 'FAKE1C_EXIT', 'FAKE1C_RESULT', 'FAKE1C_CAPTURE', 'FAKE1C_REPORT', 'FAKE1C_DBUPDATE_LOG', 'FAKE1C_DBUPDATE_EXIT', 'FAKE1C_DBUPDATE_RESULT', 'FAKE1C_SLEEP_MS', 'FAKE1C_WAIT_FILE', 'TEMP', 'TMP') { $saved[$k] = [Environment]::GetEnvironmentVariable($k) }
    try {
        $env:FAKE1C_LOG = if ($Log) { if ([System.IO.Path]::IsPathRooted($Log)) { $Log } else { Join-Path $FixturesDir $Log } } else { '' }
        $env:FAKE1C_REPORT = if ($Report) { Join-Path $FixturesDir $Report } else { '' }
        $env:FAKE1C_EXIT = "$Exit"
        $env:FAKE1C_RESULT = $Result
        $env:FAKE1C_DBUPDATE_LOG = if ($DbUpdateLog) { if ([System.IO.Path]::IsPathRooted($DbUpdateLog)) { $DbUpdateLog } else { Join-Path $FixturesDir $DbUpdateLog } } else { '' }
        $env:FAKE1C_DBUPDATE_EXIT = "$DbUpdateExit"
        $env:FAKE1C_DBUPDATE_RESULT = $DbUpdateResult
        $env:FAKE1C_SLEEP_MS = "$SleepMs"
        $env:FAKE1C_WAIT_FILE = $WaitFile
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
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = 'powershell.exe'
        $psi.Arguments = ($psArgs -join ' ')
        $psi.WorkingDirectory = $Case.Work
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardInput = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $swInvoke = [System.Diagnostics.Stopwatch]::StartNew()
        $proc = [System.Diagnostics.Process]::Start($psi)
        $proc.StandardInput.Close()
        $outMs = New-Object System.IO.MemoryStream
        $errMs = New-Object System.IO.MemoryStream
        $outTask = $proc.StandardOutput.BaseStream.CopyToAsync($outMs)
        $errTask = $proc.StandardError.BaseStream.CopyToAsync($errMs)
        $proc.WaitForExit()
        [void][System.Threading.Tasks.Task]::WaitAll(@($outTask, $errTask), 30000)
        $swInvoke.Stop()
        $out = [System.Text.Encoding]::UTF8.GetString($outMs.ToArray())
        $err = [System.Text.Encoding]::UTF8.GetString($errMs.ToArray())
        $outMs.Dispose()
        $errMs.Dispose()
        $objects = $null
        if (Test-Path -LiteralPath ($Case.Capture + '.objects.xml')) {
            $objects = [System.IO.File]::ReadAllText(($Case.Capture + '.objects.xml'), [System.Text.Encoding]::UTF8)
        }
        $cmd = $null
        if (Test-Path -LiteralPath $Case.Capture) { $cmd = [System.IO.File]::ReadAllText($Case.Capture, [System.Text.Encoding]::UTF8) }
        $calls = @()
        if (Test-Path -LiteralPath ($Case.Capture + '.calls')) {
            $calls = @([System.IO.File]::ReadAllLines(($Case.Capture + '.calls'), [System.Text.Encoding]::UTF8) | Where-Object { $_ })
        }
        return [pscustomobject]@{
            ExitCode = $proc.ExitCode; Out = ($out + $err); Objects = $objects
            CommandLine = $cmd; Calls = $calls; Launched = ($null -ne $cmd)
            ElapsedMs = $swInvoke.ElapsedMilliseconds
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

# ---------------------------------------------------------------- cases: unlock -Force /UpdateDBCfg & background full update

Register-Case 'unlock: -Force runs a separate /UpdateDBCfg after releasing locks and warns not to commit discarded files' {
    param($Work)
    $c = New-RepoCase $Work @('REPOSITORY_ALLOW_FORCE=true', 'EXPORT_PATH=src/cf')
    $r = Invoke-RepoOps $c @('-Operation', 'unlock', '-Objects', (N 'catalog'), '-Force', '-ConfirmDiscardChanges', '-RepositoryPassword', 'TopSecret99') 'unlock-released.log' 0
    Assert-Equal 0 $r.ExitCode "unlock -Force failed: $($r.Out)"
    Assert-Equal 2 $r.Calls.Count 'two separate Designer launches (unlock then /UpdateDBCfg)'
    Assert-Contains $r.Calls[0] '/ConfigurationRepositoryUnLock' 'first launch is unlock'
    Assert-Contains $r.Calls[0] '-force' 'first launch passes -force'
    Assert-NotContains $r.Calls[0] '/UpdateDBCfg' 'first launch does not combine /UpdateDBCfg'
    Assert-Contains $r.Calls[1] '/UpdateDBCfg' 'second launch runs /UpdateDBCfg'
    Assert-Contains $r.Calls[1] '/ConfigurationRepositoryF' 'second launch carries repository connection'
    Assert-Contains $r.Calls[1] '/DumpResult' 'second launch checks /DumpResult'
    Assert-Contains $r.Out 'Database configuration updated (/UpdateDBCfg) after forced unlock.' 'DB update confirmed'
    Assert-Contains $r.Out 'Do NOT commit files of discarded objects to git' 'git hygiene reminder printed'
    Assert-NotContains $r.Out 'TopSecret99' 'repository password masked on both launches'
}

Register-Case 'unlock: -Force -SkipDbUpdate skips follow-up /UpdateDBCfg and no-op unlock skips it too' {
    param($Work)
    $c = New-RepoCase $Work @('REPOSITORY_ALLOW_FORCE=true')
    $rSkip = Invoke-RepoOps $c @('-Operation', 'unlock', '-Objects', (N 'catalog'), '-Force', '-ConfirmDiscardChanges', '-SkipDbUpdate') 'unlock-released.log' 0
    Assert-Equal 0 $rSkip.ExitCode "unlock -Force -SkipDbUpdate failed: $($rSkip.Out)"
    Assert-Equal 1 $rSkip.Calls.Count 'only unlock launched when -SkipDbUpdate is set'
    Assert-Contains $rSkip.Out '-SkipDbUpdate set' 'skip note printed'
    Assert-NotContains $rSkip.Out 'Running follow-up DB update' 'no DB update launched'

    $rNoop = Invoke-RepoOps $c @('-Operation', 'unlock', '-Objects', (N 'catalog'), '-Force', '-ConfirmDiscardChanges') 'unlock-noop.log' 0
    Assert-Equal 0 $rNoop.ExitCode 'no-op forced unlock exits 0'
    Assert-Equal 1 $rNoop.Calls.Count 'no-op unlock does not trigger /UpdateDBCfg'
}

Register-Case 'unlock: -Force when follow-up /UpdateDBCfg fails reports unlock succeeded and exits 1' {
    param($Work)
    $c = New-RepoCase $Work @('REPOSITORY_ALLOW_FORCE=true')
    $dbFailLog = Join-Path $Work 'db-fail.log'
    [System.IO.File]::WriteAllText($dbFailLog, [regex]::Unescape('\u041e\u0448\u0438\u0431\u043a\u0430 \u043e\u0431\u043d\u043e\u0432\u043b\u0435\u043d\u0438\u044f \u043a\u043e\u043d\u0444\u0438\u0433\u0443\u0440\u0430\u0446\u0438\u0438 \u0431\u0430\u0437\u044b \u0434\u0430\u043d\u043d\u044b\u0445'), (New-Object System.Text.UTF8Encoding($true)))
    $r = Invoke-RepoOps $c @('-Operation', 'unlock', '-Objects', (N 'catalog'), '-Force', '-ConfirmDiscardChanges') 'unlock-released.log' 0 '' -DbUpdateLog $dbFailLog -DbUpdateExit 0 -DbUpdateResult '0'
    Assert-Equal 1 $r.ExitCode 'follow-up /UpdateDBCfg log error fails run'
    Assert-Equal 2 $r.Calls.Count 'both unlock and /UpdateDBCfg ran'
    Assert-Contains $r.Out 'repository unlock SUCCEEDED' 'unlock success clearly stated'
    Assert-Contains $r.Out 'Do NOT repeat unlock -Force' 'warns not to repeat forced unlock'
}

Register-Case 'update: -FullConfig -ConfirmFullUpdate launches in background and job-status reports running then done' {
    param($Work)
    $c = New-RepoCase $Work @('EXPORT_PATH=src/cf')
    $releaseFlag = Join-Path $Work 'release.flag'
    $r = Invoke-RepoOps $c @('-Operation', 'update', '-FullConfig', '-ConfirmFullUpdate', '-RepositoryPassword', 'SecretPwd88') 'lock-received.log' 0 '' -WaitFile $releaseFlag
    Assert-Equal 0 $r.ExitCode "background full update launch failed: $($r.Out)"
    Assert-True ($r.ElapsedMs -lt 8000) "background launch returned promptly without inheriting pipes ($($r.ElapsedMs) ms)"
    Assert-Contains $r.Out 'always runs in background mode' 'auto-background info printed'
    Assert-Contains $r.Out 'Background repository update started' 'launch message printed'
    Assert-Contains $r.Out '-Operation job-status -JobDir' 'check command printed'
    Assert-NotContains $r.Out 'SecretPwd88' 'password not printed'

    $m = [regex]::Match($r.Out, 'Job dir\s*:\s*(.+)')
    Assert-True $m.Success 'job dir printed'
    $jobDir = $m.Groups[1].Value.Trim()
    $metaPath = Join-Path $jobDir 'meta.json'
    Assert-True (Test-Path -LiteralPath $metaPath) 'meta.json written'
    $metaRaw = [System.IO.File]::ReadAllText($metaPath, [System.Text.Encoding]::UTF8)
    Assert-NotContains $metaRaw 'SecretPwd88' 'meta.json contains no password'
    $meta = $metaRaw | ConvertFrom-Json
    Assert-True ([bool]$meta.fullConfig) 'meta records fullConfig=true'
    Assert-True ([long]$meta.startTimeUtcTicks -gt 0) 'meta records startTimeUtcTicks from CreateProcess/GetProcessTimes'
    Assert-NotContains $meta.displayCommand '-Objects' 'full config update omits -Objects'

    $lockStream = $null
    try {
        $rRunning = Invoke-RepoOps $c @('-Operation', 'job-status', '-JobDir', $jobDir) '' 0 -NoDefaults
        Assert-Equal 2 $rRunning.ExitCode "expected exit 2 while running, got $($rRunning.ExitCode): $($rRunning.Out)"
        Assert-Contains $rRunning.Out 'still running' 'running status reported'

        # Exclusively lock repo_log.txt while child is alive: job-status must still return 2, not fail with 1
        $lockStream = New-Object System.IO.FileStream([string]$meta.logFile, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        $rLocked = Invoke-RepoOps $c @('-Operation', 'job-status', '-JobDir', $jobDir) '' 0 -NoDefaults
        Assert-Equal 2 $rLocked.ExitCode "expected exit 2 when log is exclusively locked, got $($rLocked.ExitCode): $($rLocked.Out)"
        Assert-Contains $rLocked.Out 'currently locked' 'locked log note printed'
    } finally {
        if ($lockStream) { $lockStream.Dispose() }
        [System.IO.File]::WriteAllText($releaseFlag, 'go')
    }

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt 10000) {
        if (-not (Get-Process -Id ([int]$meta.pid) -ErrorAction SilentlyContinue)) { break }
        Start-Sleep -Milliseconds 100
    }
    Assert-True (-not (Get-Process -Id ([int]$meta.pid) -ErrorAction SilentlyContinue)) 'background fake process finished'

    $rDone = Invoke-RepoOps $c @('-Operation', 'job-status', '-JobDir', $jobDir) '' 0 -NoDefaults
    Assert-Equal 0 $rDone.ExitCode "expected exit 0 after completion, got $($rDone.ExitCode): $($rDone.Out)"
    Assert-Contains $rDone.Out 'Background repository update completed successfully' 'completion reported'
    Assert-Contains $rDone.Out 'objects received from the repository (1):' 'received objects surfaced'
    Assert-Contains $rDone.Out 'db-dump-xml.ps1' 'refresh command printed'
    Assert-Contains $rDone.Out 'ConfigDumpInfo.xml' 'git diff hint printed'
}

Register-Case 'update: background job-status catches unbound infobase (missing operation block)' {
    param($Work)
    $c = New-RepoCase $Work
    $r = Invoke-RepoOps $c @('-Operation', 'update', '-FullConfig', '-ConfirmFullUpdate', '-Background') 'update-unbound.log' 0 '' -SleepMs 200
    Assert-Equal 0 $r.ExitCode "background launch failed: $($r.Out)"
    $m = [regex]::Match($r.Out, 'Job dir\s*:\s*(.+)')
    Assert-True $m.Success 'job dir printed'
    $jobDir = $m.Groups[1].Value.Trim()
    $meta = [System.IO.File]::ReadAllText((Join-Path $jobDir 'meta.json'), [System.Text.Encoding]::UTF8) | ConvertFrom-Json
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt 5000) {
        if (-not (Get-Process -Id ([int]$meta.pid) -ErrorAction SilentlyContinue)) { break }
        Start-Sleep -Milliseconds 100
    }
    $rCheck = Invoke-RepoOps $c @('-Operation', 'job-status', '-JobDir', $jobDir) '' 0 -NoDefaults
    Assert-Equal 1 $rCheck.ExitCode 'unbound background update fails verdict'
    Assert-Contains $rCheck.Out 'printed no repository operation block' 'unbound guard triggered'
}

Register-Case 'gates: -FullConfig, -ConfirmFullUpdate, -Background, -SkipDbUpdate, -JobDir invalid combinations refused' {
    param($Work)
    $c = New-RepoCase $Work @('REPOSITORY_ALLOW_FORCE=true')
    foreach ($callArgs in @(
            @('-Operation', 'update'),
            @('-Operation', 'update', '-FullConfig'),
            @('-Operation', 'update', '-FullConfig', '-ConfirmFullUpdate', '-Objects', (N 'catalog')),
            @('-Operation', 'lock', '-FullConfig', '-ConfirmFullUpdate'),
            @('-Operation', 'update', '-ConfirmFullUpdate', '-Objects', (N 'catalog')),
            @('-Operation', 'update', '-FullConfig', '-ConfirmFullUpdate', '-TimeoutSeconds', '30'),
            @('-Operation', 'lock', '-Objects', (N 'catalog'), '-Background'),
            @('-Operation', 'unlock', '-Objects', (N 'catalog'), '-SkipDbUpdate'),
            @('-Operation', 'lock', '-Objects', (N 'catalog'), '-SkipDbUpdate'),
            @('-Operation', 'job-status'),
            @('-Operation', 'status', '-JobDir', $Work))) {
        $r = Invoke-RepoOps $c $callArgs '' 0
        Assert-Equal 1 $r.ExitCode ("refused: " + ($callArgs -join ' '))
        Assert-True (-not $r.Launched) ("platform not started: " + ($callArgs -join ' '))
    }

    $cProd = New-RepoCase (Join-Path $Work 'prod') @('INFOBASE_PATH=ib', 'INFOBASE_ROLE=prod', 'REPOSITORY_PATH=repo', 'REPOSITORY_USER=Admin')
    $rProd = Invoke-RepoOps $cProd @('-V8Path', $script:FakeExe, '-Operation', 'update', '-FullConfig', '-ConfirmFullUpdate') '' 0 -NoDefaults
    Assert-Equal 1 $rProd.ExitCode 'prod refuses full background update'
    Assert-Contains $rProd.Out 'INFOBASE_ROLE=prod' 'prod role named'
    Assert-True (-not $rProd.Launched) 'prod does not launch platform'
}

Register-Case 'unlock-code: repo-ops supports -UnlockCode, IB_UNLOCK_CODE, priority, conflicts, nested launches, redaction and two-base isolation' {
    param($Work)
    # 1) Ordinary launch omits /UC; empty -UnlockCode omits /UC
    $c0 = New-RepoCase (Join-Path $Work 'ord') @('INFOBASE_PATH=ib', 'IB_UNLOCK_CODE=')
    $r0 = Invoke-RepoOps $c0 @('-Operation', 'status', '-UnlockCode', '') '' 0
    Assert-Equal 0 $r0.ExitCode "ordinary status failed: $($r0.Out)"
    Assert-NotContains $r0.CommandLine '/UC' 'ordinary status omits /UC'

    # 2) Matching .dev.env IB_UNLOCK_CODE with spaces and quotes -> diff head probe + main /CompareCfg both get /UC, masked in output
    $ucEnv = 'repo "code" 12'
    $cEnv = New-RepoCase (Join-Path $Work 'env') @('INFOBASE_KIND=file', 'INFOBASE_PATH=ib', "IB_UNLOCK_CODE='$ucEnv'", 'REPOSITORY_PATH=repo', 'REPOSITORY_USER=Admin')
    $rDiff = Invoke-RepoOps $cEnv @('-V8Path', $script:FakeExe, '-Operation', 'diff') '' 0 -NoDefaults -Report 'report-head.txt'
    Assert-Equal 0 $rDiff.ExitCode "diff with IB_UNLOCK_CODE failed: $($rDiff.Out)"
    Assert-Equal 2 $rDiff.Calls.Count 'diff without -Version makes 2 launches (head + compare)'
    foreach ($call in $rDiff.Calls) {
        Assert-Contains $call '/UC"repo ""code"" 12"' 'diff launch missing quoted /UC'
        Assert-Equal 1 ([regex]::Matches($call, '/UC').Count) 'single /UC per diff launch'
    }
    Assert-NotContains $rDiff.Out 'repo "code" 12' 'stdout leaked raw unlock code'
    Assert-NotContains $rDiff.Out 'repo ""code"" 12' 'stdout leaked doubled unlock code'

    # 3) DSH priority: explicit -UnlockCode overrides IB_UNLOCK_CODE; follow-up /UpdateDBCfg after forced unlock also gets /UC
    $cPrio = New-RepoCase (Join-Path $Work 'prio') @('INFOBASE_PATH=ib', 'IB_UNLOCK_CODE=EnvRepoOld99', 'REPOSITORY_ALLOW_FORCE=true')
    $rUnlock = Invoke-RepoOps $cPrio @('-Operation', 'unlock', '-Objects', (N 'catalog'), '-Force', '-ConfirmForce', '-ConfirmDiscardChanges', '-UnlockCode', 'CliRepoNew77') 'unlock-released.log' 0 '' -DbUpdateLog '' -DbUpdateExit 0 -DbUpdateResult '0'
    Assert-Equal 0 $rUnlock.ExitCode "forced unlock with -UnlockCode failed: $($rUnlock.Out)"
    Assert-Equal 2 $rUnlock.Calls.Count 'forced unlock runs unlock + follow-up /UpdateDBCfg'
    foreach ($call in $rUnlock.Calls) {
        Assert-Contains $call '/UC"CliRepoNew77"' 'unlock/dbupdate call missing override /UC'
        Assert-NotContains $call 'EnvRepoOld99' 'old env code must not appear'
    }
    Assert-NotContains $rUnlock.Out 'CliRepoNew77' 'override code leaked in stdout'
    Assert-NotContains $rUnlock.Out 'EnvRepoOld99' 'env code leaked in stdout'

    # 4) Background update meta.json masks /UC and job-status redacts /UC in /Out log
    $rBg = Invoke-RepoOps $cEnv @('-V8Path', $script:FakeExe, '-Operation', 'update', '-Objects', (N 'catalog'), '-Background') 'update-current.log' 0 -NoDefaults -SleepMs 200
    Assert-Equal 0 $rBg.ExitCode "background update failed: $($rBg.Out)"
    $mJob = [regex]::Match($rBg.Out, 'Job dir\s*:\s*(\S+)')
    Assert-True $mJob.Success "job dir printed: $($rBg.Out)"
    $metaRaw = [System.IO.File]::ReadAllText((Join-Path $mJob.Groups[1].Value 'meta.json'), [System.Text.Encoding]::UTF8)
    $metaObj = $metaRaw | ConvertFrom-Json
    Assert-Contains ([string]$metaObj.displayCommand) '/UC"***"' 'meta.json masks /UC'
    Assert-NotContains $metaRaw 'repo "code" 12' 'meta.json leaked raw unlock code'
    Assert-NotContains $metaRaw 'repo ""code"" 12' 'meta.json leaked doubled unlock code'

    # 5) Conflict between IB_UNLOCK_CODE and PLATFORM_ARGS /UC fails closed without leaking values
    $cConf = New-RepoCase (Join-Path $Work 'conf') @('INFOBASE_PATH=ib', 'IB_UNLOCK_CODE=ConfSecretA', 'PLATFORM_ARGS=/UC"ConfSecretB"')
    $rConf = Invoke-RepoOps $cConf @('-Operation', 'status') '' 0
    Assert-Equal 1 $rConf.ExitCode 'conflicting IB_UNLOCK_CODE and PLATFORM_ARGS must exit 1'
    Assert-True (-not $rConf.Launched) 'conflict must not launch 1C'
    Assert-Contains $rConf.Out '-UnlockCode' 'conflict hints -UnlockCode'
    Assert-NotContains $rConf.Out 'ConfSecretA' 'conflict leaked secret A'
    Assert-NotContains $rConf.Out 'ConfSecretB' 'conflict leaked secret B'

    # 6) Log redaction when /Out echoes /UC and literal code
    $leakLog = Join-Path $Work 'repo-leak.log'
    [System.IO.File]::WriteAllText($leakLog, 'Error with /UC"RepoLeakSec9" and raw RepoLeakSec9', (New-Object System.Text.UTF8Encoding($false)))
    $rLeak = Invoke-RepoOps $c0 @('-Operation', 'status', '-UnlockCode', 'RepoLeakSec9') $leakLog 1 '1'
    Assert-Equal 1 $rLeak.ExitCode 'failed status exits 1'
    Assert-NotContains $rLeak.Out 'RepoLeakSec9' 'repo-ops /Out log leaked unlock code'

    # 7) Two-base isolation: running from projA against external ibB must NOT inherit projA IB_UNLOCK_CODE
    $ibOther = Join-Path $Work 'other_ib'
    New-Item -ItemType Directory -Path $ibOther -Force | Out-Null
    [System.IO.File]::WriteAllBytes((Join-Path $ibOther '1Cv8.1CD'), [byte[]]@())
    $rOther = Invoke-RepoOps $cEnv @('-V8Path', $script:FakeExe, '-InfoBasePath', $ibOther, '-RepositoryPath', 'repo', '-Operation', 'status') '' 0 -NoDefaults
    Assert-Equal 0 $rOther.ExitCode "other IB status failed: $($rOther.Out)"
    Assert-NotContains $rOther.CommandLine '/UC' 'projA IB_UNLOCK_CODE leaked into other IB'

    # 8) Relative path resolution inside Push-Location (differs from [Environment]::CurrentDirectory) + explicit StartDir
    $tokens = $null; $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($RepoOps, [ref]$tokens, [ref]$parseErrors)
    Assert-Equal 0 $parseErrors.Count 'repo-ops.ps1 parse errors'
    $helperDefs = @()
    foreach ($fnName in @('Resolve-TargetFullPath', 'Find-DevEnvFile', 'Get-DevEnvValueFromFile', 'ConvertFrom-InfoBaseSpec', 'Find-DevEnvForTarget')) {
        $fnAst = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fnName }, $true) | Select-Object -First 1
        Assert-True ($null -ne $fnAst) "helper $fnName missing in repo-ops.ps1"
        $helperDefs += $fnAst.Extent.Text
    }
    $helperScript = Join-Path $Work 'repo-devenv-probe.ps1'
    [System.IO.File]::WriteAllText($helperScript, ($helperDefs -join "`r`n"), (New-Object System.Text.UTF8Encoding($false)))
    . $helperScript
    $bStartDir = Find-DevEnvForTarget -TargetFile 'ib' -StartDir $cEnv.Work
    Assert-Equal 'match' $bStartDir.State "Find-DevEnvForTarget with -StartDir and relative 'ib' gave $($bStartDir.State)"
    Push-Location -LiteralPath $cEnv.Work
    try {
        $bPush = Find-DevEnvForTarget -TargetFile 'ib'
        Assert-Equal 'match' $bPush.State "Find-DevEnvForTarget under Push-Location gave $($bPush.State)"
        $bMismatch = Find-DevEnvForTarget -TargetFile '..\other_ib'
        Assert-Equal 'mismatch' $bMismatch.State "Find-DevEnvForTarget relative mismatch gave $($bMismatch.State)"
    } finally {
        Pop-Location
    }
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
