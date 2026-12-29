#Requires -Version 5.1
<#
.SYNOPSIS
    No-platform regressions for the db-* / epf-* launch tools of the 1c-metadata-manage skill.

.DESCRIPTION
    The tools under content/skills/1c-metadata-manage/tools/1c-db-ops (and epf-build / epf-dump)
    launch the 1C platform. These cases run the real scripts against a FAKE platform: a tiny
    console program compiled here and named 1cv8.exe. It records its command line, writes the
    /DumpResult and /Out files the way the platform does, and exits with a chosen code. No 1C
    platform, licence or infobase is needed, and nothing outside the temp work dir is touched.

    Pinned behaviour:
      - an unhandled error inside try/finally exits 1 (top-level trap), not 0;
      - db-load-xml -Files without -Mode is a partial load, never a full one;
      - partial XML and Git loads exclude only root support paths and never fall back to Full;
      - source selection and validation at ordinary, 260 and longer Windows path lengths;
      - a batch command smuggled through .dev.env PLATFORM_ARGS is refused before any launch;
      - repository credentials come from .dev.env REPOSITORY_*, /ConfigurationRepositoryP is
        masked in the printed command line and passed unmasked to the platform;
      - /DumpResult: a non-zero or missing result fails an exit-0 launch;
      - db-update -Dynamic auto/disable, and log failure lines raise its exit code;
      - db-update -SessionTerminate sits right after /UpdateDBCfg (1cv8) / is --session-terminate= (ibcmd)
        and is refused through the additional-argument parameters;
      - the extension applicability check is opt-in (-ApplyCheck);
      - db-cfe-admin refuses an empty -Name/-Extension and gates delete behind -DryRun/-Force.

    NOTE: pure ASCII on purpose (Windows PowerShell 5.1 reads a BOM-less .ps1 as ANSI); Cyrillic
    platform messages are written as \u escapes and decoded at run time.

.PARAMETER Filter
    Run only cases whose name matches this wildcard pattern.

.PARAMETER KeepWorkDir
    Do not delete the temp working directory.

.EXAMPLE
    powershell -NoProfile -File tools\tests\db-tools-regression.ps1
#>
[CmdletBinding()]
param(
    [string]$Filter = '*',
    [switch]$KeepWorkDir
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$RepoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$ToolsDir = Join-Path $RepoRoot 'content\skills\1c-metadata-manage\tools'
$DbOps    = Join-Path $ToolsDir '1c-db-ops\scripts'
$Create   = Join-Path $DbOps 'db-create.ps1'
$LoadGit  = Join-Path $DbOps 'db-load-git.ps1'
$LoadXml  = Join-Path $DbOps 'db-load-xml.ps1'
$DumpXml  = Join-Path $DbOps 'db-dump-xml.ps1'
$DbFetch  = Join-Path $DbOps 'db-fetch.ps1'
$DumpCf   = Join-Path $DbOps 'db-dump-cf.ps1'
$LoadCf   = Join-Path $DbOps 'db-load-cf.ps1'
$DumpDt   = Join-Path $DbOps 'db-dump-dt.ps1'
$LoadDt   = Join-Path $DbOps 'db-load-dt.ps1'
$Update   = Join-Path $DbOps 'db-update.ps1'
$CfeAdmin = Join-Path $DbOps 'db-cfe-admin.ps1'
$CfeFromBin = Join-Path $ToolsDir '1c-cfe-manage\scripts\cfe-update-from-bin.ps1'
$EpfBuild = Join-Path $ToolsDir '1c-epf-build\scripts\epf-build.ps1'
$EpfDump  = Join-Path $ToolsDir '1c-epf-dump\scripts\epf-dump.ps1'
foreach ($required in @($Create, $LoadGit, $LoadXml, $DumpXml, $DbFetch, $DumpCf, $LoadCf, $DumpDt, $LoadDt, $Update, $CfeAdmin, $CfeFromBin, $EpfBuild, $EpfDump)) {
    if (-not (Test-Path -LiteralPath $required)) { throw "Missing prerequisite: $required" }
}

function U([string]$Escaped) { return [regex]::Unescape($Escaped) }

# ---------------------------------------------------------------- infrastructure

$script:Cases    = @()
$script:Failures = @()

function Register-Case([string]$Name, [scriptblock]$Body) {
    $script:Cases += [pscustomobject]@{ Name = $Name; Body = $Body }
}
function Fail([string]$Message) { throw [System.Exception]::new($Message) }
function Assert-True([bool]$Condition, [string]$Message) { if (-not $Condition) { Fail $Message } }
function Assert-Equal($Expected, $Actual, [string]$What) {
    if ("$Expected" -ne "$Actual") { Fail "$What : expected [$Expected], got [$Actual]" }
}

$FakeSource = @'
using System;
using System.IO;
using System.Text;
public static class FakePlatform {
    // FAKE1C_LOG         - append the command line here (one launch per line)
    // FAKE1C_ARGV        - append tab-separated parsed args[] here (one launch per line)
    // FAKE1C_RESULT      - text written to the /DumpResult file ("none" = do not write it)
    // FAKE1C_OUT         - UTF-8 file copied into the /Out file
    // FAKE1C_EXIT        - exit code
    // FAKE1C_CREATE_IB   - "1" => CREATEINFOBASE creates 1Cv8.1CD at File="..."
    // FAKE1C_DUMP_SAMPLE - file name created inside /DumpConfigToFiles target directory
    // FAKE1C_DUMP_DIR    - directory tree copied into /DumpConfigToFiles (or ibcmd export) target directory
    // FAKE1C_CREATE_OUT  - "1" => create non-empty files for /DumpCfg, /DumpIB, /LoadExternal..., ibcmd save/dump/import --out
    // FAKE1C_CREATE_EMPTY_OUT - "1" => create 0-byte output file
    // FAKE1C_OUT_CONTENT - custom payload for created output files
    // FAKE1C_DB_CONTENT  - payload or mode ("absent"|"empty"|"missing"|"error") for /DumpDBCfg and ibcmd save --db
    // FAKE1C_DB_RESULT   - /DumpResult text for /DumpDBCfg
    // FAKE1C_EXT_STATE   - file storing created extensions (name|prefix|purpose) for ibcmd extension list/create
    // FAKE1C_CREATE_NOOP - "1" => ibcmd extension create returns 0 without updating FAKE1C_EXT_STATE
    // FAKE1C_LIST_EXIT   - exit code for ibcmd extension list
    static void CopyTree(string src, string dst) {
        Directory.CreateDirectory(dst);
        string srcRoot = Path.GetFullPath(src).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
        foreach (string f in Directory.EnumerateFiles(srcRoot, "*", SearchOption.AllDirectories)) {
            string rel = f.Substring(srcRoot.Length + 1);
            string target = Path.Combine(dst, rel);
            Directory.CreateDirectory(Path.GetDirectoryName(target));
            File.Copy(f, target, true);
        }
    }
    static void WriteOutputTarget(string target, string payload, bool empty) {
        string dir = Path.GetDirectoryName(target);
        if (!String.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
        File.WriteAllText(target, empty ? "" : payload, new UTF8Encoding(false));
    }
    public static int Main(string[] args) {
        string log = Environment.GetEnvironmentVariable("FAKE1C_LOG");
        if (!String.IsNullOrEmpty(log)) File.AppendAllText(log, Environment.CommandLine + "\n", new UTF8Encoding(false));
        string argvLog = Environment.GetEnvironmentVariable("FAKE1C_ARGV");
        if (!String.IsNullOrEmpty(argvLog)) File.AppendAllText(argvLog, String.Join("\t", args) + "\n", new UTF8Encoding(false));
        int sleepMs = 0;
        if (Int32.TryParse(Environment.GetEnvironmentVariable("FAKE1C_SLEEP_MS") ?? "0", out sleepMs) && sleepMs > 0)
            System.Threading.Thread.Sleep(sleepMs);
        string echoStdout = Environment.GetEnvironmentVariable("FAKE1C_STDOUT");
        if (!String.IsNullOrEmpty(echoStdout)) Console.WriteLine(echoStdout);
        if (Environment.GetEnvironmentVariable("FAKE1C_CREATE_IB") == "1" && args.Length >= 2
            && String.Equals(args[0], "CREATEINFOBASE", StringComparison.OrdinalIgnoreCase)) {
            string conn = args[1];
            int p = conn.IndexOf("File=", StringComparison.OrdinalIgnoreCase);
            if (p >= 0) {
                string rest = conn.Substring(p + 5).Trim().TrimEnd(';');
                if (rest.Length >= 2 && rest[0] == '"' && rest[rest.Length - 1] == '"') rest = rest.Substring(1, rest.Length - 2);
                Directory.CreateDirectory(rest);
                File.WriteAllText(Path.Combine(rest, "1Cv8.1CD"), "fake 1cd", new UTF8Encoding(false));
            }
        }
        string result = Environment.GetEnvironmentVariable("FAKE1C_RESULT");
        string outSrc = Environment.GetEnvironmentVariable("FAKE1C_OUT");
        // Model each stage separately, including a failed update after a successful load.
        if (Array.IndexOf(args, "/UpdateDBCfg") >= 0)
            result = Environment.GetEnvironmentVariable("FAKE1C_UPDATE_RESULT") ?? result;
        if (Array.IndexOf(args, "/CheckCanApplyConfigurationExtensions") >= 0)
            result = Environment.GetEnvironmentVariable("FAKE1C_CHECK_RESULT") ?? result;
        bool isDumpDbCfg = Array.IndexOf(args, "/DumpDBCfg") >= 0;
        if (isDumpDbCfg)
            result = Environment.GetEnvironmentVariable("FAKE1C_DB_RESULT") ?? result;

        string extStateFile = Environment.GetEnvironmentVariable("FAKE1C_EXT_STATE");
        if (Array.IndexOf(args, "extension") >= 0 && Array.IndexOf(args, "list") >= 0) {
            string listExit = Environment.GetEnvironmentVariable("FAKE1C_LIST_EXIT");
            if (!String.IsNullOrEmpty(listExit) && listExit != "0") {
                Console.Error.WriteLine("database is locked");
                return Int32.Parse(listExit);
            }
            if (!String.IsNullOrEmpty(extStateFile) && File.Exists(extStateFile)) {
                foreach (string line in File.ReadAllLines(extStateFile, Encoding.UTF8)) {
                    if (String.IsNullOrWhiteSpace(line)) continue;
                    string[] parts = line.Split('|');
                    Console.WriteLine("name : " + parts[0]);
                    if (parts.Length > 2 && !String.IsNullOrEmpty(parts[2])) Console.WriteLine("purpose : " + parts[2]);
                    Console.WriteLine("active : yes");
                    Console.WriteLine("safe-mode : yes");
                    Console.WriteLine("unsafe-action-protection : yes");
                    Console.WriteLine("used-in-distributed-infobase : no");
                    Console.WriteLine("scope : infobase");
                    Console.WriteLine("");
                }
            } else {
                Console.Write(Environment.GetEnvironmentVariable("FAKE1C_EXTENSIONS") ?? "");
            }
            return 0;
        }
        if (Array.IndexOf(args, "extension") >= 0 && Array.IndexOf(args, "create") >= 0) {
            string codeCreate = Environment.GetEnvironmentVariable("FAKE1C_EXIT");
            if (!String.IsNullOrEmpty(codeCreate) && codeCreate != "0") {
                Console.Error.WriteLine("create failed");
                return Int32.Parse(codeCreate);
            }
            if (Environment.GetEnvironmentVariable("FAKE1C_CREATE_NOOP") != "1" && !String.IsNullOrEmpty(extStateFile)) {
                string extName = "", extPrefix = "", extPurpose = "customization";
                foreach (string a in args) {
                    if (a.StartsWith("--name=")) extName = a.Substring(7);
                    else if (a.StartsWith("--name-prefix=")) extPrefix = a.Substring(14);
                    else if (a.StartsWith("--purpose=")) extPurpose = a.Substring(10);
                }
                if (!String.IsNullOrEmpty(extName))
                    File.AppendAllText(extStateFile, extName + "|" + extPrefix + "|" + extPurpose + "\n", new UTF8Encoding(false));
            }
            return 0;
        }

        string dumpSample = Environment.GetEnvironmentVariable("FAKE1C_DUMP_SAMPLE");
        string dumpDir = Environment.GetEnvironmentVariable("FAKE1C_DUMP_DIR");
        bool createOut = Environment.GetEnvironmentVariable("FAKE1C_CREATE_OUT") == "1";
        bool createEmpty = Environment.GetEnvironmentVariable("FAKE1C_CREATE_EMPTY_OUT") == "1";
        string customContent = Environment.GetEnvironmentVariable("FAKE1C_OUT_CONTENT");
        string dbContent = Environment.GetEnvironmentVariable("FAKE1C_DB_CONTENT");
        int forcedDbExit = -1;
        string forcedDbOutText = null;
        if (isDumpDbCfg && !String.IsNullOrEmpty(dbContent)) {
            if (dbContent == "absent") {
                forcedDbExit = 1;
                forcedDbOutText = "\u0424\u0430\u0439\u043b \u043d\u0435 \u043e\u0431\u043d\u0430\u0440\u0443\u0436\u0435\u043d 'v8srvr://dbeng8/f0929CA00/ConfigCAS/0000000000000000000000000000000000000000'";
                result = "1";
            } else if (dbContent == "absent_en") {
                forcedDbExit = 1;
                forcedDbOutText = "File not found 'v8srvr://dbeng8/f0929CA00/ConfigCAS/0000000000000000000000000000000000000000'";
                result = "1";
            } else if (dbContent == "unrelated_notfound") {
                forcedDbExit = 1;
                forcedDbOutText = "\u0424\u0430\u0439\u043b \u043d\u0435 \u043d\u0430\u0439\u0434\u0435\u043d 'C:\\tmp\\other.cfe'";
                result = "1";
            } else if (dbContent == "unrelated_empty") {
                forcedDbExit = 1;
                forcedDbOutText = "\u041a\u0430\u0442\u0430\u043b\u043e\u0433 \u043f\u0443\u0441\u0442";
                result = "1";
            } else if (dbContent == "unrelated_absent") {
                forcedDbExit = 1;
                forcedDbOutText = "\u041e\u0442\u0441\u0443\u0442\u0441\u0442\u0432\u0443\u0435\u0442 \u043b\u0438\u0446\u0435\u043d\u0437\u0438\u044f";
                result = "1";
            } else if (dbContent == "error") {
                forcedDbExit = 1;
                forcedDbOutText = "database is locked";
                result = "1";
            }
        }
        for (int i = 0; i + 1 < args.Length; i++) {
            if (!String.IsNullOrEmpty(argvLog) && String.Equals(args[i], "-listFile", StringComparison.OrdinalIgnoreCase))
                File.Copy(args[i + 1], argvLog + ".list", true);
            if (String.Equals(args[i], "/DumpResult", StringComparison.OrdinalIgnoreCase) && result != "none")
                File.WriteAllText(args[i + 1], String.IsNullOrEmpty(result) ? "0" : result);
            if (String.Equals(args[i], "/Out", StringComparison.OrdinalIgnoreCase)) {
                string text = forcedDbOutText != null ? forcedDbOutText : ((!String.IsNullOrEmpty(outSrc) && File.Exists(outSrc)) ? File.ReadAllText(outSrc, Encoding.UTF8) : "");
                File.WriteAllText(args[i + 1], text, new UTF8Encoding(true));
            }
            if (String.Equals(args[i], "/DumpConfigToFiles", StringComparison.OrdinalIgnoreCase)) {
                if (!String.IsNullOrEmpty(dumpDir) && Directory.Exists(dumpDir)) {
                    CopyTree(dumpDir, args[i + 1]);
                } else if (!String.IsNullOrEmpty(dumpSample)) {
                    Directory.CreateDirectory(args[i + 1]);
                    File.WriteAllText(Path.Combine(args[i + 1], dumpSample), "<dump/>", new UTF8Encoding(true));
                }
            }
            if ((createOut || createEmpty) && (
                String.Equals(args[i], "/DumpCfg", StringComparison.OrdinalIgnoreCase) ||
                String.Equals(args[i], "/DumpIB", StringComparison.OrdinalIgnoreCase))) {
                WriteOutputTarget(args[i + 1], String.IsNullOrEmpty(customContent) ? "fake binary" : customContent, createEmpty);
            }
            if (String.Equals(args[i], "/DumpDBCfg", StringComparison.OrdinalIgnoreCase)) {
                if (dbContent == "empty") {
                    WriteOutputTarget(args[i + 1], "", true);
                } else if (dbContent == "missing" || dbContent == "absent" || dbContent == "absent_en" || dbContent == "unrelated_notfound" || dbContent == "unrelated_empty" || dbContent == "unrelated_absent" || dbContent == "error") {
                    // no file written
                } else if (!String.IsNullOrEmpty(dbContent)) {
                    WriteOutputTarget(args[i + 1], dbContent, false);
                } else if (createOut || createEmpty) {
                    WriteOutputTarget(args[i + 1], String.IsNullOrEmpty(customContent) ? "fake binary" : customContent, createEmpty);
                }
            }
            if ((createOut || createEmpty) && String.Equals(args[i], "/LoadExternalDataProcessorOrReportFromFiles", StringComparison.OrdinalIgnoreCase) && i + 2 < args.Length) {
                WriteOutputTarget(args[i + 2], String.IsNullOrEmpty(customContent) ? "fake epf" : customContent, createEmpty);
            }
            if (createOut && String.Equals(args[i], "/DumpExternalDataProcessorOrReportToFiles", StringComparison.OrdinalIgnoreCase)) {
                Directory.CreateDirectory(args[i + 1]);
                File.WriteAllText(Path.Combine(args[i + 1], "Proc.xml"), "<x/>", new UTF8Encoding(true));
            }
        }
        // ibcmd binary outputs: infobase config save [--db], infobase dump, infobase config import --out=...
        if (args.Length >= 3 && String.Equals(args[0], "infobase", StringComparison.OrdinalIgnoreCase)
            && String.Equals(args[1], "config", StringComparison.OrdinalIgnoreCase)
            && String.Equals(args[2], "save", StringComparison.OrdinalIgnoreCase)) {
            bool hasDb = Array.IndexOf(args, "--db") >= 0;
            string target = null;
            for (int j = 3; j < args.Length; j++) {
                if (!args[j].StartsWith("-")) { target = args[j]; break; }
            }
            if (hasDb && !String.IsNullOrEmpty(dbContent)) {
                if (dbContent == "absent") { Console.Error.WriteLine("\u0424\u0430\u0439\u043b \u043d\u0435 \u043e\u0431\u043d\u0430\u0440\u0443\u0436\u0435\u043d 'v8srvr://dbeng8/f0929CA00/ConfigCAS/0000000000000000000000000000000000000000'"); return 1; }
                if (dbContent == "absent_en") { Console.Error.WriteLine("File not found 'v8srvr://dbeng8/f0929CA00/ConfigCAS/0000000000000000000000000000000000000000'"); return 1; }
                if (dbContent == "unrelated_notfound") { Console.Error.WriteLine("\u0424\u0430\u0439\u043b \u043d\u0435 \u043d\u0430\u0439\u0434\u0435\u043d 'C:\\tmp\\other.cfe'"); return 1; }
                if (dbContent == "unrelated_empty") { Console.Error.WriteLine("\u041a\u0430\u0442\u0430\u043b\u043e\u0433 \u043f\u0443\u0441\u0442"); return 1; }
                if (dbContent == "unrelated_absent") { Console.Error.WriteLine("\u041e\u0442\u0441\u0443\u0442\u0441\u0442\u0432\u0443\u0435\u0442 \u043b\u0438\u0446\u0435\u043d\u0437\u0438\u044f"); return 1; }
                if (dbContent == "error") { Console.Error.WriteLine("database is locked"); return 1; }
                if (dbContent == "missing") { return 0; }
                if (dbContent == "empty" && target != null) { WriteOutputTarget(target, "", true); return 0; }
                if (target != null) { WriteOutputTarget(target, dbContent, false); }
            } else if ((createOut || createEmpty) && target != null) {
                WriteOutputTarget(target, String.IsNullOrEmpty(customContent) ? "fake binary" : customContent, createEmpty);
            }
        }
        if (args.Length >= 2 && String.Equals(args[0], "infobase", StringComparison.OrdinalIgnoreCase)
            && String.Equals(args[1], "dump", StringComparison.OrdinalIgnoreCase) && (createOut || createEmpty)) {
            for (int j = 2; j < args.Length; j++) {
                if (!args[j].StartsWith("-")) {
                    WriteOutputTarget(args[j], String.IsNullOrEmpty(customContent) ? "fake dt" : customContent, createEmpty);
                    break;
                }
            }
        }
        if (args.Length >= 3 && String.Equals(args[0], "infobase", StringComparison.OrdinalIgnoreCase)
            && String.Equals(args[1], "config", StringComparison.OrdinalIgnoreCase)
            && String.Equals(args[2], "import", StringComparison.OrdinalIgnoreCase) && (createOut || createEmpty)) {
            foreach (string a in args) {
                if (a.StartsWith("--out=", StringComparison.OrdinalIgnoreCase)) {
                    WriteOutputTarget(a.Substring(6), String.IsNullOrEmpty(customContent) ? "fake epf" : customContent, createEmpty);
                    break;
                }
            }
        }
        if ((!String.IsNullOrEmpty(dumpSample) || (!String.IsNullOrEmpty(dumpDir) && Directory.Exists(dumpDir))) && args.Length >= 4
            && String.Equals(args[0], "infobase", StringComparison.OrdinalIgnoreCase)
            && String.Equals(args[1], "config", StringComparison.OrdinalIgnoreCase)
            && String.Equals(args[2], "export", StringComparison.OrdinalIgnoreCase)) {
            for (int j = 3; j < args.Length; j++) {
                if (!args[j].StartsWith("-") && !String.Equals(args[j], "all-extensions", StringComparison.OrdinalIgnoreCase) && !String.Equals(args[j], "objects", StringComparison.OrdinalIgnoreCase)) {
                    if (!String.IsNullOrEmpty(dumpDir) && Directory.Exists(dumpDir)) {
                        CopyTree(dumpDir, args[j]);
                    } else {
                        Directory.CreateDirectory(args[j]);
                        File.WriteAllText(Path.Combine(args[j], dumpSample), "<dump/>", new UTF8Encoding(true));
                    }
                    break;
                }
            }
        }
        if (forcedDbExit >= 0) return forcedDbExit;
        string code = Environment.GetEnvironmentVariable("FAKE1C_EXIT");
        return String.IsNullOrEmpty(code) ? 0 : Int32.Parse(code);
    }
}
'@

# A fake platform install: <root>\fake-platform\bin\1cv8.exe. The install-dir shape is the one
# .dev.env PLATFORM_PATH uses, so it also exercises the bin\1cv8.exe resolution.
function New-FakePlatform([string]$Root) {
    $bin = Join-Path $Root 'fake-platform\bin'
    New-Item -ItemType Directory -Path $bin -Force | Out-Null
    $exe = Join-Path $bin '1cv8.exe'
    Add-Type -TypeDefinition $FakeSource -OutputAssembly $exe -OutputType ConsoleApplication
    return (Split-Path $bin -Parent)
}

# A project dir with .dev.env and an "infobase" that only has to pass the 1Cv8.1CD existence check.
function New-Project([string]$Work, [string[]]$DevEnvLines) {
    $proj = Join-Path $Work 'project'
    New-Item -ItemType Directory -Path (Join-Path $proj 'ib') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $proj 'ib\1Cv8.1CD'), 'not a real infobase')
    New-Item -ItemType Directory -Path (Join-Path $proj 'src\Catalogs') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $proj 'src\Catalogs\Item.xml'), '<x/>')
    $lines = @("PLATFORM_PATH=$($script:FakeInstall)") + @($DevEnvLines)
    [IO.File]::WriteAllText((Join-Path $proj '.dev.env'), (($lines -join "`r`n") + "`r`n"), (New-Object System.Text.UTF8Encoding($false)))
    return $proj
}

function Invoke-Tool([string]$Script, [string[]]$ToolArgs, [string]$WorkDir, [hashtable]$Fake = @{}) {
    $stdout = [System.IO.Path]::GetTempFileName()
    $stderr = [System.IO.Path]::GetTempFileName()
    $log = Join-Path $WorkDir ('fake-' + [guid]::NewGuid().ToString('N').Substring(0, 6) + '.log')
    $argvLog = $log + '.argv'
    $saved = @{}
    $vars = @{ FAKE1C_EXTENSIONS = ''; FAKE1C_CHECK_RESULT = ''; FAKE1C_UPDATE_RESULT = ''; FAKE1C_LOG = $log; FAKE1C_ARGV = $argvLog; FAKE1C_RESULT = ''; FAKE1C_OUT = ''; FAKE1C_EXIT = ''; FAKE1C_CREATE_IB = ''; FAKE1C_DUMP_SAMPLE = ''; FAKE1C_DUMP_DIR = ''; FAKE1C_CREATE_OUT = ''; FAKE1C_CREATE_EMPTY_OUT = ''; FAKE1C_OUT_CONTENT = ''; FAKE1C_DB_CONTENT = ''; FAKE1C_DB_RESULT = ''; FAKE1C_EXT_STATE = ''; FAKE1C_CREATE_NOOP = ''; FAKE1C_LIST_EXIT = ''; FAKE1C_SLEEP_MS = ''; FAKE1C_STDOUT = '' }
    foreach ($k in $Fake.Keys) { $vars[$k] = $Fake[$k] }
    try {
        foreach ($k in $vars.Keys) {
            $saved[$k] = [Environment]::GetEnvironmentVariable($k)
            [Environment]::SetEnvironmentVariable($k, $vars[$k])
        }
        $psArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$Script`"")
        foreach ($a in $ToolArgs) {
            if ($a -eq '""') {
                $psArgs += '""'
            } elseif ($a -eq '' -or $a -match '[\s"]') {
                $esc = [regex]::Replace($a, '(\\*)"', '$1$1\"')
                $esc = [regex]::Replace($esc, '(\\+)$', '$1$1')
                $psArgs += ('"' + $esc + '"')
            } else {
                $psArgs += $a
            }
        }
        $proc = Start-Process -FilePath 'powershell.exe' -ArgumentList $psArgs `
            -WorkingDirectory $WorkDir -NoNewWindow -Wait -PassThru `
            -RedirectStandardOutput $stdout -RedirectStandardError $stderr
        $launches = @()
        if (Test-Path -LiteralPath $log) {
            $launches = @([IO.File]::ReadAllLines($log, [System.Text.Encoding]::UTF8) | Where-Object { $_ })
        }
        $argvs = @()
        if (Test-Path -LiteralPath $argvLog) {
            $argvs = @([IO.File]::ReadAllLines($argvLog, [System.Text.Encoding]::UTF8) | Where-Object { $_ })
        }
        return [pscustomobject]@{
            ExitCode = $proc.ExitCode
            StdOut   = [string](Get-Content -LiteralPath $stdout -Raw -Encoding UTF8)
            StdErr   = [string](Get-Content -LiteralPath $stderr -Raw -Encoding UTF8)
            Launches = $launches
            Argvs    = $argvs
            Listed   = @(if ([IO.File]::Exists("$argvLog.list")) { [IO.File]::ReadAllLines("$argvLog.list") })
        }
    } finally {
        foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }
        Remove-Item -LiteralPath $stdout, $stderr -Force -ErrorAction SilentlyContinue
    }
}

function Write-Utf8([string]$Path, [string]$Text) {
    [IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding($false)))
}

# ---------------------------------------------------------------- cases

Register-Case 'trap: an unhandled error inside try/finally exits 1, not 0' {
    param($Work)
    # Not an executable: CreateProcess throws inside the script's try/finally. Without the
    # top-level trap PowerShell 5.1 runs finally, continues, and exits 0 with nothing done.
    $bad = Join-Path $Work 'broken\1cv8.exe'
    New-Item -ItemType Directory -Path (Split-Path $bad -Parent) -Force | Out-Null
    Write-Utf8 $bad 'this is not a program'
    New-Item -ItemType Directory -Path (Join-Path $Work 'ib') -Force | Out-Null
    Write-Utf8 (Join-Path $Work 'ib\1Cv8.1CD') 'x'
    $run = Invoke-Tool $DumpCf @('-V8Path', $bad, '-InfoBasePath', (Join-Path $Work 'ib'), '-OutputFile', (Join-Path $Work 'out.cf')) $Work
    Assert-Equal 1 $run.ExitCode "exit code (stdout: $($run.StdOut))"
    Assert-True ($run.StdOut -match 'Error: .*db-dump-cf\.ps1:\d+') "trap message with script:line missing: $($run.StdOut)"
}

Register-Case 'db-load-xml: -Files without -Mode is a partial load' {
    param($Work)
    $proj = New-Project $Work @()
    $run = Invoke-Tool $LoadXml @('-InfoBasePath', 'ib', '-ConfigDir', 'src', '-Files', 'Catalogs/Item.xml') $proj
    Assert-Equal 0 $run.ExitCode "exit code (stdout: $($run.StdOut))"
    Assert-Equal 1 $run.Launches.Count 'platform launches'
    $cmd = $run.Launches[0]
    Assert-True ($cmd -match '/LoadConfigFromFiles' -and $cmd -match '-listFile' -and $cmd -match '-partial') "not a partial load: $cmd"
    Assert-True ($cmd -match '/DumpResult') "no /DumpResult on the launch: $cmd"
    Assert-True ($cmd -match [regex]::Escape((Join-Path $proj 'ib'))) "relative -InfoBasePath not resolved from the .dev.env root: $cmd"
}

function Assert-PartialSelection($Run, [string[]]$Expected, [string]$Engine) {
    Assert-Equal 0 $Run.ExitCode "$Engine load: $($Run.StdOut) $($Run.StdErr)"
    Assert-Equal 1 $Run.Launches.Count "$Engine launches"
    $argv = $Run.Argvs[0] -split "\t"
    if ($Engine -eq 'ibcmd') {
        Assert-Equal 'infobase config import files' ($argv[0..3] -join ' ') 'ibcmd partial import'
        $actual = @($argv[4..($argv.Count - 1)] | Where-Object { $_ -notlike '--*' })
    } else {
        Assert-True ($argv -contains '/LoadConfigFromFiles' -and $argv -contains '-partial' -and $argv -contains '-listFile') "not partial: $argv"
        $actual = $Run.Listed
    }
    Assert-Equal (($Expected | Sort-Object) -join ',') (($actual | Sort-Object) -join ',') "$Engine selected files"
}

function Test-SupportSelection($Work, $Loader, $Engine) {
    $exe = Join-Path $script:FakeInstall "bin\$Engine.exe"
    if ($Engine -eq 'ibcmd') { Copy-Item (Join-Path $script:FakeInstall 'bin\1cv8.exe') $exe -Force }
    $base = @('-V8Path', $exe, '-InfoBasePath', 'ib', '-ConfigDir', 'src')
    $ordinary = 'Catalogs/Item.xml'
    $namesakes = @('Catalogs/Item/Ext/ParentConfigurations.bin', 'Catalogs/Item/Ext/ParentConfigurations/vendor/data.xml',
        'Catalogs/Item/Ext/OtherParentConfigurations.bin', 'Ext/ParentConfigurationsX/data.xml', 'Ext/ParentConfigurations.bin.xml')
    $support = @('Ext/ParentConfigurations.bin', 'Ext/ParentConfigurations/vendor/data.xml')
    $index = 0
    $cases = @(
        @{ Keep = @($ordinary); Skip = @() },
        @{ Keep = @($ordinary) + $namesakes; Skip = @() },
        @{ Keep = @($ordinary); Skip = $support; List = $true },
        @{ Keep = @(); Skip = $support }
    )
    if ($Loader -eq $LoadXml) {
        $cases += @{ Keep = @($ordinary); Skip = @('./Ext/ParentConfigurations.bin', '.\Ext\ParentConfigurations\vendor\data.xml') }
    }
    foreach ($caseData in $cases) {
        $index++
        $proj = New-Project "$Work\$index" @()
        $src = Join-Path $proj 'src'
        $skip = $caseData.Skip
        if ($Loader -eq $LoadXml -and $caseData.List) { $skip = @($skip | ForEach-Object { $_.Replace('/', '\') }) }
        $paths = $caseData.Keep + $skip
        foreach ($path in $paths) {
            $dest = Join-Path $src $path
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dest))
            Write-Utf8 $dest 'fixture'
        }
        if ($Loader -eq $LoadGit) {
            git -C $src init -q
            Assert-Equal 0 $LASTEXITCODE 'init fixture'
            git -C $src add -f -- @paths
            Assert-Equal 0 $LASTEXITCODE 'stage changes'
            $params = $base + @('-Source', 'Staged')
        } else {
            $params = $base + @('-Mode', 'Partial')
            if ($caseData.List) {
                $list = Join-Path $proj 'input.txt'
                Write-Utf8 $list ($paths -join [Environment]::NewLine)
                $params += '-ListFile', $list
            } else { $params += '-Files', ($paths -join ',') }
        }
        $run = Invoke-Tool $Loader $params $proj
        Assert-Equal ($skip.Count -gt 0) ($run.StdOut -match '-Mode Full') "support warning for $paths ($($run.StdOut))"
        foreach ($path in $skip) { Assert-True ($run.StdOut.Contains($path)) "missing warning for $path" }
        if ($caseData.Keep.Count) {
            Assert-PartialSelection $run $caseData.Keep $Engine
        } else {
            Assert-Equal 1 $run.ExitCode 'support-only must not report success'
            Assert-Equal 0 $run.Launches.Count 'support-only must not launch the platform'
        }
    }
}

Register-Case 'source files: XML 1cv8 support selection' { param($Work) Test-SupportSelection $Work $LoadXml '1cv8' }
Register-Case 'source files: XML ibcmd support selection' { param($Work) Test-SupportSelection $Work $LoadXml 'ibcmd' }
Register-Case 'source files: Git 1cv8 support selection' { param($Work) Test-SupportSelection $Work $LoadGit '1cv8' }
Register-Case 'source files: Git ibcmd support selection' { param($Work) Test-SupportSelection $Work $LoadGit 'ibcmd' }

# Pad directories, not the file name. Every script receives a normal absolute path.
function New-SourcePath([string]$Root, [string]$Leaf, [int]$Length) {
    $pad = $Length - $Root.Length - $Leaf.Length - 3
    $half = [int][Math]::Floor($pad / 2)
    $path = "$Root\$('p' * $half)\$('x' * ($pad - $half))\$Leaf"
    Assert-Equal $Length $path.Length 'absolute source path length'
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
    return $path
}

Register-Case 'source files: Windows path lengths in XML list and Git selection' {
    param($Work)
    $ibcmd = Join-Path $script:FakeInstall 'bin\ibcmd.exe'
    Copy-Item (Join-Path $script:FakeInstall 'bin\1cv8.exe') $ibcmd -Force
    $base = @('-InfoBasePath', 'ib', '-ConfigDir', 'src')
    foreach ($n in @(180, 260, 317)) {
        $proj = New-Project "$Work\$n" @()
        $src = Join-Path $proj 'src'
        git -C $src init -q
        Assert-Equal 0 $LASTEXITCODE 'init fixture'
        $file = New-SourcePath "$src\Catalogs" 'Item.xml' $n
        $rel = $file.Substring($src.Length + 1).Replace('\', '/')
        [IO.File]::Copy("$src\Catalogs\Item.xml", $file)
        $list = New-SourcePath $proj 'files.txt' $n
        Write-Utf8 $list $rel
        $xmlArgs = $base + @('-Mode', 'Partial', '-ListFile', $list)
        $gitArgs = $base + @('-Source', 'Staged')
        # A missing child forces Get-DeletionVerdicts to actually read its staged owner.
        $child = $rel.Substring(0, $rel.Length - 4) + '/Forms/Gone.xml'
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName("$src\$child"))
        [IO.File]::Copy($file, "$src\$child")
        git -C $src -c core.longpaths=true add -f -- $rel $child
        Assert-Equal 0 $LASTEXITCODE "stage $n"
        [IO.File]::Delete("$src\$child")
        $run = Invoke-Tool $LoadGit $gitArgs $proj
        Assert-PartialSelection $run @($rel) '1cv8'
        Assert-True ($run.StdOut -match '\[note\].*' + [regex]::Escape($child)) "owner read $n : $($run.StdOut)"
        Assert-PartialSelection (Invoke-Tool $LoadXml $xmlArgs $proj) @($rel) '1cv8'
        Assert-PartialSelection (Invoke-Tool $LoadXml ($xmlArgs + @('-V8Path', $ibcmd)) $proj) @($rel) 'ibcmd'
        [IO.File]::Delete($file)
        # XML delegates listed sources to the engine. Simulate a rejection and check propagation.
        $run = Invoke-Tool $LoadXml $xmlArgs $proj @{ FAKE1C_EXIT = '1' }
        Assert-True ($run.ExitCode -eq 1 -and $run.Listed -contains $rel) "missing XML source $n : $($run.StdOut)"
        [IO.File]::Delete($list)
        $run = Invoke-Tool $LoadGit $gitArgs $proj
        Assert-True ($run.ExitCode -eq 1 -and !$run.Launches.Count -and $run.StdOut.Contains($rel)) "missing Git source $n : $($run.StdOut)"
        $run = Invoke-Tool $LoadXml $xmlArgs $proj
        Assert-True ($run.ExitCode -eq 1 -and !$run.Launches.Count -and $run.StdOut -match 'list file not found') "missing list $n : $($run.StdOut)"
        Write-Host "  $n chars: XML (both engines), Git owner, missing list and sources"
    }
}

Register-Case 'source files: Windows path lengths in CF, dump, metadata and form validation' {
    param($Work)
    $fixtures = Join-Path $PSScriptRoot 'fixtures'
    $checks = @(
        @('1c-cf-manage\scripts\cf-validate.ps1', '-ConfigPath', 'config-dump\Configuration.xml', 'Validation.*Configuration\.'),
        @('1c-meta-validate\scripts\meta-validate.ps1', '-ObjectPath', 'config-dump\Catalogs\TestCatalog.xml', 'Catalog\.TestCatalog'),
        @('1c-form-validate\scripts\form-validate.ps1', '-FormPath', 'epf-with-form\Obrabotka\Forms\MainForm\Ext\Form.xml', 'Form\.MainForm')
    )
    $dump = Join-Path $ToolsDir '1c-cf-manage\scripts\dump-validate.ps1'
    foreach ($n in @(180, 260, 317)) {
        foreach ($check in $checks) {
            $validator = Join-Path $ToolsDir $check[0]
            $leaf = if ($check[1] -eq '-FormPath') { 'MainForm\Ext\Form.xml' } else { Split-Path $check[2] -Leaf }
            $file = New-SourcePath $Work $leaf $n
            [IO.File]::Copy((Join-Path $fixtures $check[2]), $file)
            $run = Invoke-Tool $validator @($check[1], $file) $Work
            Assert-True ($run.ExitCode -eq 0 -and $run.StdOut -match $check[3]) "$leaf $n : $($run.StdOut) $($run.StdErr)"
            if ($check[1] -eq '-ConfigPath') {
                # This fixture is deliberately incomplete. Verify the scan, not just its exit code.
                $dir = [IO.Path]::GetDirectoryName($file)
                [void][IO.Directory]::CreateDirectory("$dir\Catalogs")
                [IO.File]::Copy("$fixtures\config-dump\Catalogs\TestCatalog.xml", "$dir\Catalogs\TestCatalog.xml")
                $scan = Invoke-Tool $dump @('-ConfigPath', $dir, '-Format', 'Json') $Work
                $report = $scan.StdOut | ConvertFrom-Json
                Assert-Equal 1 $scan.ExitCode "incomplete dump $n"
                Assert-Equal 2 $report.objects_checked "objects read $n"
                Assert-True ($report.findings.kind -contains 'missing-file' -and $report.findings.kind -notcontains 'xml-unreadable' -and $report.status -eq 'invalid') "dump $n : $($scan.StdOut)"
            }
            [IO.File]::Delete($file)
            $run = Invoke-Tool $validator @($check[1], $file) $Work
            Assert-True ($run.ExitCode -eq 1 -and "$($run.StdOut)$($run.StdErr)" -match 'File not found') "missing $leaf $n : $($run.StdOut) $($run.StdErr)"
            if ($check[1] -eq '-ConfigPath') {
                $scan = Invoke-Tool $dump @('-ConfigPath', $dir, '-Format', 'Json') $Work
                Assert-True ($scan.ExitCode -eq 1 -and ($scan.StdOut | ConvertFrom-Json).findings.kind -contains 'configuration-missing') "missing configuration $n"
            }
        }
        Write-Host "  $n chars: CF, dump, metadata, form (present and missing)"
    }
}

Register-Case 'db-load-xml: -AllExtensions with -Files is refused before any launch' {
    param($Work)
    $proj = New-Project $Work @()
    $run = Invoke-Tool $LoadXml @('-InfoBasePath', 'ib', '-ConfigDir', 'src', '-Files', 'Catalogs/Item.xml', '-AllExtensions') $proj
    Assert-Equal 1 $run.ExitCode 'exit code'
    Assert-Equal 0 $run.Launches.Count 'platform launches'
}

Register-Case 'db-dump-xml: -Objects with -Mode Changes dumps only the objects' {
    param($Work)
    $proj = New-Project $Work @()
    $out = Join-Path $proj 'dump'
    New-Item -ItemType Directory -Path $out -Force | Out-Null
    Write-Utf8 (Join-Path $out 'Configuration.xml') '<x/>'
    $run = Invoke-Tool $DumpXml @('-InfoBasePath', 'ib', '-ConfigDir', $out, '-Mode', 'Changes', '-Objects', 'Catalog.Item') $proj
    Assert-Equal 0 $run.ExitCode "exit code (stdout: $($run.StdOut))"
    Assert-True ($run.Launches[0] -match '-listFile' -and $run.Launches[0] -notmatch '-update') "not a partial dump: $($run.Launches[0])"
}

Register-Case 'platform 8.5.4: -Format is not passed, Plain is refused before any launch; 8.5.1 is unchanged' {
    param($Work)
    $proj = New-Project $Work @()
    $src = Join-Path $proj 'src'
    git -C $src init -q
    git -C $src add -- Catalogs/Item.xml
    Assert-Equal 0 $LASTEXITCODE 'stage mock input'
    $exe = @{}
    foreach ($build in @('8.5.1.1522', '8.5.4.2072', '8.10.1.5')) {
        $bin = Join-Path $Work "1cv8\$build\bin"
        New-Item -ItemType Directory -Path $bin -Force | Out-Null
        $exe[$build] = Join-Path $bin '1cv8.exe'
        Copy-Item -LiteralPath (Join-Path $script:FakeInstall 'bin\1cv8.exe') -Destination $exe[$build] -Force
    }
    $relBin = Join-Path $proj '8.5.4.2072\bin'
    New-Item -ItemType Directory -Path $relBin -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $script:FakeInstall 'bin\1cv8.exe') -Destination (Join-Path $relBin '1cv8.exe') -Force
    $exe['8.5.4.2072-rel'] = '8.5.4.2072\bin\1cv8.exe'
    $out = Join-Path $proj 'dump'
    $tools = @(
        @{ Script = $DumpXml; Args = @('-InfoBasePath', 'ib', '-ConfigDir', $out, '-Mode', 'Full') },
        @{ Script = $LoadXml; Args = @('-InfoBasePath', 'ib', '-ConfigDir', 'src', '-Files', 'Catalogs/Item.xml') },
        @{ Script = $LoadGit; Args = @('-InfoBasePath', 'ib', '-ConfigDir', 'src', '-Source', 'Staged') }
    )
    foreach ($tool in $tools) {
        $name = Split-Path $tool.Script -Leaf
        foreach ($build in @('8.5.4.2072', '8.5.4.2072-rel', '8.10.1.5')) {
            $run = Invoke-Tool $tool.Script ($tool.Args + @('-Format', 'Plain', '-V8Path', $exe[$build])) $proj
            Assert-Equal 1 $run.ExitCode "$name $build Plain exit code"
            Assert-Equal 0 $run.Launches.Count "$name $build Plain launches"
            Assert-True ($run.StdOut -match 'no Plain') "$name $build refusal text: $($run.StdOut)"
            Assert-True (-not (Test-Path -LiteralPath $out)) "$name $build refusal created the dump directory"
        }
        foreach ($build in @('8.5.4.2072', '8.5.4.2072-rel', '8.10.1.5')) {
            $run = Invoke-Tool $tool.Script ($tool.Args + @('-V8Path', $exe[$build])) $proj @{ FAKE1C_DUMP_SAMPLE = '1' }
            Assert-Equal 0 $run.ExitCode "$name $build exit code (stdout: $($run.StdOut))"
            Assert-Equal 1 $run.Launches.Count "$name $build launches"
            Assert-True ($run.Launches[0] -notmatch '-Format') "$name $build still passes -Format: $($run.Launches[0])"
        }
        foreach ($format in @('Hierarchical', 'Plain')) {
            $run = Invoke-Tool $tool.Script ($tool.Args + @('-Format', $format, '-V8Path', $exe['8.5.1.1522'])) $proj @{ FAKE1C_DUMP_SAMPLE = '1' }
            Assert-Equal 0 $run.ExitCode "$name 8.5.1 $format exit code (stdout: $($run.StdOut))"
            Assert-True ($run.Launches[0] -match "-Format $format") "$name 8.5.1 lost -Format ${format}: $($run.Launches[0])"
        }
        Remove-Item -LiteralPath $out -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Register-Case 'PLATFORM_ARGS: a smuggled batch command is refused' {
    param($Work)
    $proj = New-Project $Work @('PLATFORM_ARGS=/CheckConfig')
    $run = Invoke-Tool $LoadXml @('-InfoBasePath', 'ib', '-ConfigDir', 'src', '-Files', 'Catalogs/Item.xml') $proj
    Assert-Equal 1 $run.ExitCode 'exit code'
    Assert-True ($run.StdOut -match '/CheckConfig is a batch command') "refusal message missing: $($run.StdOut)"
    Assert-Equal 0 $run.Launches.Count 'platform launches'
}

Register-Case 'repository: .dev.env credentials are passed, the password is masked on screen' {
    param($Work)
    $proj = New-Project $Work @('REPOSITORY_PATH=C:\fake\repo', 'REPOSITORY_USER=dev', 'REPOSITORY_PASSWORD=Pw-31337')
    $run = Invoke-Tool $LoadXml @('-InfoBasePath', 'ib', '-ConfigDir', 'src', '-Files', 'Catalogs/Item.xml') $proj
    Assert-Equal 0 $run.ExitCode "exit code (stdout: $($run.StdOut))"
    $cmd = $run.Launches[0]
    Assert-True ($cmd.Contains('/ConfigurationRepositoryF"C:\fake\repo"')) "repository path not passed: $cmd"
    Assert-True ($cmd.Contains('/ConfigurationRepositoryN"dev"')) "repository user not passed: $cmd"
    Assert-True ($cmd.Contains('/ConfigurationRepositoryP"Pw-31337"')) "repository password not passed: $cmd"
    Assert-True ($run.StdOut.Contains('/ConfigurationRepositoryP***')) "masked token missing: $($run.StdOut)"
    Assert-True (-not $run.StdOut.Contains('Pw-31337')) 'repository password echoed'
}

Register-Case 'repository: an explicit -RepositoryPassword is masked as well' {
    param($Work)
    $proj = New-Project $Work @()
    $run = Invoke-Tool $Update @('-InfoBasePath', 'ib', '-RepositoryPath', 'C:\r', '-RepositoryPassword', 'Xy-777') $proj
    Assert-Equal 0 $run.ExitCode "exit code (stdout: $($run.StdOut))"
    Assert-True ($run.Launches[0].Contains('/ConfigurationRepositoryP"Xy-777"')) "password not passed: $($run.Launches[0])"
    Assert-True (-not $run.StdOut.Contains('Xy-777')) 'repository password echoed'
}

Register-Case 'repository: the hint names the action for a repository-bound infobase' {
    param($Work)
    $proj = New-Project $Work @()
    $logFile = Join-Path $Work 'out.txt'
    Write-Utf8 $logFile (U '\u0442\u0435\u043a\u0443\u0449\u0430\u044f \u043a\u043e\u043d\u0444\u0438\u0433\u0443\u0440\u0430\u0446\u0438\u044f \u043f\u043e\u043c\u0435\u0449\u0435\u043d\u0430 \u0432 \u0445\u0440\u0430\u043d\u0438\u043b\u0438\u0449\u0435')
    $run = Invoke-Tool $LoadXml @('-InfoBasePath', 'ib', '-ConfigDir', 'src', '-Mode', 'Full') $proj @{ FAKE1C_OUT = $logFile; FAKE1C_EXIT = '1'; FAKE1C_RESULT = '1' }
    Assert-Equal 1 $run.ExitCode 'exit code'
    Assert-True ($run.StdOut -match '\[hint\].*\r?\n.*1c-repository-manage') "repository hint missing: $($run.StdOut)"
}

Register-Case 'DumpResult: a non-zero or missing batch result fails an exit-0 launch' {
    param($Work)
    $proj = New-Project $Work @()
    $run = Invoke-Tool $DumpCf @('-InfoBasePath', 'ib', '-OutputFile', 'x.cf') $proj @{ FAKE1C_RESULT = '1' }
    Assert-Equal 1 $run.ExitCode 'exit code with result 1'
    Assert-True ($run.StdOut -match 'batch result 1 reported by /DumpResult') "verdict message missing: $($run.StdOut)"
    $run = Invoke-Tool $DumpCf @('-InfoBasePath', 'ib', '-OutputFile', 'x.cf') $proj @{ FAKE1C_RESULT = 'none' }
    Assert-Equal 1 $run.ExitCode 'exit code without a result file'
    Assert-True ($run.StdOut -match '/DumpResult wrote no result') "missing-result message missing: $($run.StdOut)"
}

Register-Case 'DumpResult: every Designer tool of the family passes it' {
    param($Work)
    $proj = New-Project $Work @()
    foreach ($f in @('in.cf', 'in.dt', 'in.epf')) { Write-Utf8 (Join-Path $proj $f) 'x' }
    $calls = @(
        @{ Script = 'db-dump-dt.ps1'; Args = @('-OutputFile', 'x.dt') },
        @{ Script = 'db-load-dt.ps1'; Args = @('-InputFile', 'in.dt') },
        @{ Script = 'db-load-cf.ps1'; Args = @('-InputFile', 'in.cf') },
        @{ Script = '..\..\1c-epf-dump\scripts\epf-dump.ps1'; Args = @('-InputFile', 'in.epf', '-OutputDir', 'out') },
        @{ Script = '..\..\1c-epf-build\scripts\epf-build.ps1'; Args = @('-SourceFile', 'src\Catalogs\Item.xml', '-OutputFile', 'x.epf', '-Checks', 'off') }
    )
    foreach ($c in $calls) {
        $run = Invoke-Tool (Join-Path $DbOps $c.Script) (@('-InfoBasePath', 'ib') + $c.Args) $proj
        Assert-True ($run.Launches.Count -ge 1) "$($c.Script): no platform launch (stdout: $($run.StdOut))"
        Assert-True ($run.Launches[-1] -match '^"[^"]+1cv8\.exe" DESIGNER ' -and $run.Launches[-1] -match '/DumpResult "') "$($c.Script): $($run.Launches[-1])"
    }
}

Register-Case 'db-update: -Dynamic auto / disable reach the platform as -Dynamic+ / -Dynamic-' {
    param($Work)
    $proj = New-Project $Work @()
    $run = Invoke-Tool $Update @('-InfoBasePath', 'ib', '-Dynamic', 'auto') $proj
    Assert-Equal 0 $run.ExitCode "exit code (stdout: $($run.StdOut))"
    Assert-True ($run.Launches[0] -match '-Dynamic\+') "auto: $($run.Launches[0])"
    $run = Invoke-Tool $Update @('-InfoBasePath', 'ib', '-Dynamic', 'disable') $proj
    Assert-True ($run.Launches[0] -match '-Dynamic-(\s|$)') "disable: $($run.Launches[0])"
    $run = Invoke-Tool $Update @('-InfoBasePath', 'ib', '-Dynamic', 'off') $proj
    Assert-True ($run.Launches[0] -match '-Dynamic-(\s|$)') "off: $($run.Launches[0])"
}

Register-Case 'db-update: -SessionTerminate lands right after /UpdateDBCfg (1cv8) and as --session-terminate= (ibcmd)' {
    param($Work)
    $proj = New-Project $Work @()
    $run = Invoke-Tool $Update @('-InfoBasePath', 'ib', '-Dynamic', 'auto', '-SessionTerminate', 'force') $proj
    Assert-Equal 0 $run.ExitCode "1cv8 exit code (stdout: $($run.StdOut))"
    Assert-True ($run.Launches[0] -match '/UpdateDBCfg -Dynamic\+ -SessionTerminate force /Out ') "1cv8 command line: $($run.Launches[0])"
    # The same fake program, named ibcmd.exe, selects the ibcmd branch.
    $ibcmd = Join-Path $script:FakeInstall 'bin\ibcmd.exe'
    Copy-Item -LiteralPath (Join-Path $script:FakeInstall 'bin\1cv8.exe') -Destination $ibcmd -Force
    $run = Invoke-Tool $Update @('-V8Path', $ibcmd, '-InfoBasePath', 'ib', '-SessionTerminate', 'force') $proj
    Assert-Equal 0 $run.ExitCode "ibcmd exit code (stdout: $($run.StdOut))"
    Assert-True ($run.Launches[0] -match 'config apply .*--session-terminate=force') "ibcmd command line: $($run.Launches[0])"
    $run = Invoke-Tool $Update @('-InfoBasePath', 'ib', '-AdditionalV8Arguments:-SessionTerminate,force') $proj
    Assert-True ($run.ExitCode -ne 0) 'a duplicate -SessionTerminate through the additional arguments was accepted'
    Assert-Equal 0 $run.Launches.Count 'the platform was launched despite the refused argument'
    Assert-True ("$($run.StdOut)$($run.StdErr)" -match 'use -SessionTerminate') "no hint to the new parameter: $($run.StdOut)"
    $run = Invoke-Tool $Update @('-V8Path', $ibcmd, '-InfoBasePath', 'ib', '-AdditionalIbcmdArguments:--session-terminate=force') $proj
    Assert-True ($run.ExitCode -ne 0) 'a duplicate --session-terminate through the additional arguments was accepted'
    Assert-True ("$($run.StdOut)$($run.StdErr)" -match 'use -SessionTerminate') "no hint for the ibcmd spelling: $($run.StdOut)"
    $run = Invoke-Tool $Update @('-InfoBasePath', 'ib', '-SessionTerminate', 'maybe') $proj
    Assert-True ($run.ExitCode -ne 0) 'an unknown -SessionTerminate mode was accepted'
    Assert-Equal 0 $run.Launches.Count 'the platform was launched with an unknown mode'
}

Register-Case 'db-update: a failure line in the log raises the exit code' {
    param($Work)
    $proj = New-Project $Work @()
    foreach ($msg in @(
            (U '\u0414\u043b\u044f \u0440\u0430\u0431\u043e\u0442\u044b \u0441 \u043a\u043e\u043d\u0444\u0438\u0433\u0443\u0440\u0430\u0446\u0438\u0435\u0439 \u043d\u0435\u043e\u0431\u0445\u043e\u0434\u0438\u043c\u0430 \u0432\u0435\u0440\u0441\u0438\u044f \u043f\u043b\u0430\u0442\u0444\u043e\u0440\u043c\u044b \u043d\u0435 \u043c\u0435\u043d\u044c\u0448\u0435, \u0447\u0435\u043c 8.3.27'),
            (U '\u041e\u0448\u0438\u0431\u043a\u0430 \u043f\u0440\u0438 \u043e\u0431\u043d\u043e\u0432\u043b\u0435\u043d\u0438\u0438 \u043a\u043e\u043d\u0444\u0438\u0433\u0443\u0440\u0430\u0446\u0438\u0438 \u0431\u0430\u0437\u044b \u0434\u0430\u043d\u043d\u044b\u0445'))) {
        $logFile = Join-Path $Work 'update-out.txt'
        Write-Utf8 $logFile $msg
        $run = Invoke-Tool $Update @('-InfoBasePath', 'ib') $proj @{ FAKE1C_OUT = $logFile }
        Assert-Equal 1 $run.ExitCode "exit code for a log line (stdout: $($run.StdOut))"
        Assert-True ($run.StdOut -match 'failure line') "failure block missing: $($run.StdOut)"
    }
}

# Scenarios and sample descriptors from cc-1c-skills abc5c3d, tests/skills/cases/db-* (MIT).
Register-Case 'extension scope: XML and Git loads keep the name on both engines' {
    param($Work)
    $proj = New-Project $Work @()
    $ibcmd = Join-Path $script:FakeInstall 'bin\ibcmd.exe'
    Copy-Item -LiteralPath (Join-Path $script:FakeInstall 'bin\1cv8.exe') -Destination $ibcmd -Force
    $src = Join-Path $proj 'src'
    git -C $src init -q
    git -C $src add -- Catalogs/Item.xml
    Assert-Equal 0 $LASTEXITCODE 'stage mock input'
    foreach ($loader in @($LoadXml, $LoadGit)) {
        $params = @('-InfoBasePath', 'ib', '-ConfigDir', 'src', '-Extension', 'ExtA')
        if ($loader -eq $LoadGit) { $params += '-Source', 'Staged' }
        $run = Invoke-Tool $loader ($params + '-UpdateDB') $proj
        Assert-Equal 0 $run.ExitCode "$loader Designer $($run.StdOut) $($run.StdErr)"
        Assert-Equal 2 $run.Launches.Count "$loader separate update"
        Assert-True ($run.Argvs[0] -match '/LoadConfigFromFiles.*-Extension\tExtA' -and $run.Argvs[0] -notmatch '/UpdateDBCfg') 'load scope'
        Assert-True ($run.Argvs[1] -match '/UpdateDBCfg\t-Extension\tExtA.*?/DumpResult') 'update scope or batch verdict'
        $run = Invoke-Tool $loader ($params + @('-UpdateDB', '-V8Path', $ibcmd)) $proj
        Assert-Equal 0 $run.ExitCode "$loader ibcmd $($run.StdOut)"
        Assert-Equal 2 $run.Launches.Count "$loader ibcmd import then apply"
        Assert-True ($run.Argvs[0] -match 'config\timport.*--extension=ExtA') 'ibcmd import scope'
        Assert-True ($run.Argvs[1] -match 'config\tapply.*--extension=ExtA') 'ibcmd apply scope'
        $run = Invoke-Tool $loader ($params + @('-V8Path', $ibcmd, '-ApplyCheck')) $proj
        Assert-Equal 0 $run.ExitCode "$loader load only"
        Assert-Equal 2 $run.Launches.Count "$loader opt-in check without update"
        Assert-True ($run.Argvs[1] -match '/CheckCanApplyConfigurationExtensions\t-Extension\tExtA') 'check scope'
    }
}

Register-Case 'extension scope: Designer batch failures and main configuration path' {
    param($Work)
    $proj = New-Project $Work @()
    $params = @('-InfoBasePath', 'ib', '-ConfigDir', 'src', '-UpdateDB')
    $run = Invoke-Tool $LoadXml $params $proj
    Assert-Equal 0 $run.ExitCode 'main update'
    Assert-Equal 1 $run.Launches.Count 'combined main update'
    Assert-True ($run.Argvs[0] -match '/LoadConfigFromFiles.*?/UpdateDBCfg') 'main update missing'
    $run = Invoke-Tool $LoadXml ($params + @('-Extension', 'ExtA', '-ApplyCheck')) $proj @{ FAKE1C_UPDATE_RESULT = 'none' }
    Assert-Equal 1 $run.ExitCode 'missing update verdict'
    Assert-Equal 2 $run.Launches.Count 'stop before check'
    Assert-True ($run.StdOut -match '/DumpResult wrote no result') 'load verdict reused for update'
}

Register-Case 'extension scope: all XML sources, per-name update, delayed check failure' {
    param($Work)
    $proj = New-Project $Work @()
    $ibcmd = Join-Path $script:FakeInstall 'bin\ibcmd.exe'
    Copy-Item -LiteralPath (Join-Path $script:FakeInstall 'bin\1cv8.exe') -Destination $ibcmd -Force
    $params = @('-InfoBasePath', 'ib', '-ConfigDir', 'ext', '-AllExtensions', '-UpdateDB')
    foreach ($dir in @('ext\one', 'ext\two')) {
        New-Item -ItemType Directory -Path (Join-Path $proj $dir) -Force | Out-Null
    }
    Write-Utf8 (Join-Path $proj 'ext\one\Configuration.xml') '<?xml version="1.0" encoding="UTF-8"?><MetaDataObject><Configuration><Properties><Name>ExtA</Name></Properties></Configuration></MetaDataObject>'
    $run = Invoke-Tool $LoadXml $params $proj
    Assert-Equal 1 $run.ExitCode 'missing descriptor'
    Assert-Equal 0 $run.Launches.Count 'validate the whole list before loading'
    Write-Utf8 (Join-Path $proj 'ext\two\Configuration.xml') '<?xml version="1.0" encoding="UTF-8"?><MetaDataObject><Configuration><Properties><Name>ExtB</Name></Properties></Configuration></MetaDataObject>'
    $run = Invoke-Tool $LoadXml ($params + '-ApplyCheck') $proj @{ FAKE1C_CHECK_RESULT = '1' }
    Assert-Equal 1 $run.ExitCode "check failure $($run.StdOut)"
    Assert-Equal 5 $run.Launches.Count 'load and two pairs of update and check'
    Assert-True ($run.Argvs[0] -notmatch '/UpdateDBCfg') 'unscoped update'
    Assert-True ($run.Argvs[1] -match '/UpdateDBCfg\t-Extension\tExtA' -and $run.Argvs[3] -match '/UpdateDBCfg\t-Extension\tExtB') 'both updates'
    Assert-True ($run.Argvs[2] -match '/CheckCanApplyConfigurationExtensions\t-Extension\tExtA' -and $run.Argvs[4] -match '/CheckCanApplyConfigurationExtensions\t-Extension\tExtB') 'both checks'
    Assert-True ($run.StdOut -match '\[strict\]') 'missing final warning'
    $run = Invoke-Tool $LoadXml ($params + @('-V8Path', $ibcmd)) $proj
    Assert-Equal 0 $run.ExitCode "all XML ibcmd $($run.StdOut)"
    Assert-Equal 4 $run.Launches.Count 'two imports and two updates'
    Assert-True ($run.Argvs[0] -match 'config\timport.*--extension=ExtA' -and $run.Argvs[1] -match 'config\timport.*--extension=ExtB') 'import names'
    Assert-True ($run.Argvs[2] -match 'config\tapply.*--extension=ExtA' -and $run.Argvs[3] -match 'config\tapply.*--extension=ExtB') 'apply names'
}

Register-Case 'extension scope: db-update enumerates installed extensions on both engines' {
    param($Work)
    $proj = New-Project $Work @()
    $ibcmd = Join-Path $script:FakeInstall 'bin\ibcmd.exe'
    Copy-Item -LiteralPath (Join-Path $script:FakeInstall 'bin\1cv8.exe') -Destination $ibcmd -Force
    $list = Join-Path $Work 'names.txt'
    Write-Utf8 $list "ExtA`r`nExtB`r`n"
    $params = @('-InfoBasePath', 'ib', '-AllExtensions', '-SessionTerminate', 'disable')
    $run = Invoke-Tool $Update $params $proj @{ FAKE1C_OUT = $list }
    Assert-Equal 0 $run.ExitCode "Designer update $($run.StdOut)"
    Assert-Equal 3 $run.Launches.Count 'Designer list + two updates'
    Assert-True ($run.Argvs[0] -match '/DumpDBCfgList\t-AllExtensions.*?/DumpResult') 'list verdict'
    Assert-True ($run.Argvs[1] -match '/UpdateDBCfg\t-SessionTerminate\tdisable\t-Extension\tExtA' -and $run.Argvs[2] -match '-Extension\tExtB') 'Designer scopes'
    $params += '-V8Path', $ibcmd
    $run = Invoke-Tool $Update $params $proj
    Assert-Equal 0 $run.ExitCode 'empty extension list'
    Assert-Equal 1 $run.Launches.Count 'empty list must not update the main configuration'
    $run = Invoke-Tool $Update ($params + '-ApplyCheck') $proj @{
        FAKE1C_EXTENSIONS = "name : `"ExtA`"`nname : `"ExtB`"`n"
        FAKE1C_CHECK_RESULT = '1'
    }
    Assert-Equal 1 $run.ExitCode "ibcmd delayed check refusal $($run.StdOut)"
    Assert-Equal 5 $run.Launches.Count 'ibcmd list and two pairs of apply and check'
    Assert-True ($run.Argvs[0] -match 'extension\tlist') 'ibcmd list'
    Assert-True ($run.Argvs[1] -match '--session-terminate=disable.*--extension=ExtA' -and $run.Argvs[3] -match '--extension=ExtB') 'ibcmd scopes'
    Assert-True ($run.StdOut -match '\[strict\]') 'missing final warning'
}

Register-Case 'extension scope: disallow mixed or extra scope arguments before launch' {
    param($Work)
    $proj = New-Project $Work @('PLATFORM_ARGS=-AllExtensions')
    $run = Invoke-Tool $LoadXml @('-InfoBasePath', 'ib', '-ConfigDir', 'src', '-Extension', 'ExtA') $proj
    Assert-Equal 1 $run.ExitCode 'extra scope'
    Assert-Equal 0 $run.Launches.Count 'extra scope reached Designer'
    Assert-True ($run.StdOut -match 'controlled by the skill') "unexpected refusal $($run.StdOut)"
    $proj = New-Project $Work @()
    foreach ($tool in @($LoadXml, $Update)) {
        $params = @('-InfoBasePath', 'ib', '-Extension', 'ExtA', '-AllExtensions')
        if ($tool -eq $LoadXml) { $params += '-ConfigDir', 'src' }
        $run = Invoke-Tool $tool $params $proj
        Assert-Equal 1 $run.ExitCode 'mixed scope'
        Assert-Equal 0 $run.Launches.Count 'mixed scope reached Designer'
        Assert-True ($run.StdOut -match 'mutually exclusive') "unexpected refusal $($run.StdOut)"
    }
}

Register-Case 'applicability check: off by default, -ApplyCheck runs it with /DumpResult' {
    param($Work)
    $proj = New-Project $Work @()
    $run = Invoke-Tool $LoadXml @('-InfoBasePath', 'ib', '-ConfigDir', 'src', '-Files', 'Catalogs/Item.xml', '-Extension', 'Ext1') $proj
    Assert-Equal 0 $run.ExitCode "exit code (stdout: $($run.StdOut))"
    Assert-Equal 1 $run.Launches.Count 'launches without -ApplyCheck'
    $run = Invoke-Tool $LoadXml @('-InfoBasePath', 'ib', '-ConfigDir', 'src', '-Files', 'Catalogs/Item.xml', '-Extension', 'Ext1', '-ApplyCheck') $proj
    Assert-Equal 0 $run.ExitCode "exit code with -ApplyCheck (stdout: $($run.StdOut))"
    Assert-Equal 2 $run.Launches.Count 'launches with -ApplyCheck'
    Assert-True ($run.Launches[1] -match '/CheckCanApplyConfigurationExtensions' -and $run.Launches[1] -match '/DumpResult') "check launch: $($run.Launches[1])"
    # A refusal fails the run when the check was asked for. The fake writes the same /Out text for
    # both launches: harmless in the load log, a refusal line for the applicability check.
    $refusal = Join-Path $Work 'refusal.txt'
    Write-Utf8 $refusal 'Extension Ext1: method Item.OnWrite not found'
    $run = Invoke-Tool $LoadXml @('-InfoBasePath', 'ib', '-ConfigDir', 'src', '-Files', 'Catalogs/Item.xml', '-Extension', 'Ext1', '-ApplyCheck') $proj @{ FAKE1C_OUT = $refusal }
    Assert-Equal 1 $run.ExitCode "exit code for a refused extension (stdout: $($run.StdOut))"
    Assert-True ($run.StdOut -match 'applicability check reports problems') "refusal block missing: $($run.StdOut)"
}

Register-Case 'db-cfe-admin: empty extension name never reaches the platform' {
    param($Work)
    $proj = New-Project $Work @()
    foreach ($param in @('-Name', '-Extension')) {
        $run = Invoke-Tool $CfeAdmin @('-Command', 'delete', '-InfoBasePath', 'ib', $param, '""', '-Force') $proj
        Assert-Equal 1 $run.ExitCode "exit code for $param empty"
        Assert-Equal 0 $run.Launches.Count "launches for $param empty"
    }
    $run = Invoke-Tool $CfeAdmin @('-Command', 'delete', '-InfoBasePath', 'ib', '-Force') $proj
    Assert-Equal 1 $run.ExitCode 'exit code without a name'
    Assert-Equal 0 $run.Launches.Count 'launches without a name'
}

Register-Case 'db-cfe-admin: delete prints the plan with -DryRun and needs -Force' {
    param($Work)
    $proj = New-Project $Work @()
    $listOut = Join-Path $Work 'list.txt'
    Write-Utf8 $listOut "Ext1`r`nExt2`r`n"
    $run = Invoke-Tool $CfeAdmin @('-Command', 'delete', '-InfoBasePath', 'ib', '-Extension', 'Ext2', '-DryRun') $proj @{ FAKE1C_OUT = $listOut }
    Assert-Equal 0 $run.ExitCode "dry-run exit code (stdout: $($run.StdOut))"
    Assert-True ($run.StdOut -match 'Ext2' -and $run.StdOut -match 'DRY-RUN') "plan missing: $($run.StdOut)"
    Assert-True (-not ($run.Launches -match '/DeleteCfg')) 'dry-run deleted'
    $run = Invoke-Tool $CfeAdmin @('-Command', 'delete', '-InfoBasePath', 'ib', '-Extension', 'Ext2') $proj @{ FAKE1C_OUT = $listOut }
    Assert-Equal 2 $run.ExitCode 'exit code without -Force'
    Assert-True (-not ($run.Launches -match '/DeleteCfg')) 'deleted without -Force'
    Assert-True ($run.Launches[0] -match '/DumpDBCfgList' -and $run.Launches[0] -match '/DumpResult') "list launch: $($run.Launches[0])"
}

Register-Case 'paths: spaces, Cyrillic, brackets and semicolons work across db-* and epf-* tools' {
    param($Work)
    $proj = New-Project $Work @()
    $ibName = U '\u0411\u0430\u0437\u0430 1\u0421 [\u0442\u0435\u0441\u0442]; \u043f\u0440\u043e\u0431\u0435\u043b'
    $srcName = U '\u041a\u043e\u043d\u0444\u0438\u0433\u0443\u0440\u0430\u0446\u0438\u044f [1\u0421] \u043f\u0440\u043e\u0431\u0435\u043b'
    $outName = U '\u0412\u044b\u0432\u043e\u0434 [1\u0421] \u043f\u0440\u043e\u0431\u0435\u043b'
    $ibPath = Join-Path $proj $ibName
    $srcDir = Join-Path $proj $srcName
    $outDir = Join-Path $proj $outName
    [void][System.IO.Directory]::CreateDirectory((Join-Path $srcDir 'Catalogs'))
    [void][System.IO.Directory]::CreateDirectory($outDir)
    Write-Utf8 (Join-Path $srcDir 'Configuration.xml') '<x/>'
    Write-Utf8 (Join-Path $srcDir 'Catalogs\Item.xml') '<x/>'
    $inCf = Join-Path $outDir 'in [1].cf'
    $inDt = Join-Path $outDir 'in [1].dt'
    $inEpf = Join-Path $outDir 'in [1].epf'
    foreach ($f in @($inCf, $inDt, $inEpf)) { Write-Utf8 $f 'fake' }

    # db-create on a spaced/Cyrillic/bracketed/semicolon path
    $run = Invoke-Tool $Create @('-InfoBasePath', $ibPath) $proj @{ FAKE1C_CREATE_IB = '1' }
    Assert-Equal 0 $run.ExitCode "db-create exit code (stdout: $($run.StdOut))"
    Assert-True ($run.Launches[0].Contains("CREATEINFOBASE File=`"$ibPath`"")) "db-create cmdline: $($run.Launches[0])"

    # All remaining Designer tools against that infobase
    $calls = @(
        @{ Script = $LoadXml;  Args = @('-ConfigDir', $srcDir, '-Files', 'Catalogs/Item.xml'); Fake = @{} },
        @{ Script = $DumpXml;  Args = @('-ConfigDir', (Join-Path $outDir 'dump [1]')); Fake = @{ FAKE1C_DUMP_SAMPLE = 'ConfigDumpInfo.xml' } },
        @{ Script = $Update;   Args = @(); Fake = @{} },
        @{ Script = $DumpCf;   Args = @('-OutputFile', (Join-Path $outDir 'out [1].cf')); Fake = @{ FAKE1C_CREATE_OUT = '1' } },
        @{ Script = $LoadCf;   Args = @('-InputFile', $inCf); Fake = @{} },
        @{ Script = $DumpDt;   Args = @('-OutputFile', (Join-Path $outDir 'out [1].dt')); Fake = @{ FAKE1C_CREATE_OUT = '1' } },
        @{ Script = $LoadDt;   Args = @('-InputFile', $inDt); Fake = @{} },
        @{ Script = $CfeAdmin; Args = @('-Command', 'list'); Fake = @{} },
        @{ Script = $EpfBuild; Args = @('-SourceFile', (Join-Path $srcDir 'Catalogs\Item.xml'), '-OutputFile', (Join-Path $outDir 'built [1].epf'), '-Checks', 'off'); Fake = @{ FAKE1C_CREATE_OUT = '1' } },
        @{ Script = $EpfDump;  Args = @('-InputFile', $inEpf, '-OutputDir', (Join-Path $outDir 'epf-src [1]')); Fake = @{ FAKE1C_CREATE_OUT = '1' } }
    )
    foreach ($c in $calls) {
        $run = Invoke-Tool $c.Script (@('-InfoBasePath', $ibPath) + $c.Args) $proj $c.Fake
        $name = Split-Path $c.Script -Leaf
        Assert-Equal 0 $run.ExitCode "$name exit code (stdout: $($run.StdOut) stderr: $($run.StdErr))"
        Assert-True ($run.Launches.Count -ge 1) "$name did not launch platform"
        Assert-True ($run.Launches[-1].Contains("/F `"$ibPath`"")) "$name missing quoted /F path: $($run.Launches[-1])"
    }
}

Register-Case 'paths: bare File="..." wrapper and multiple trailing slashes unwrap, compound string and server quotes are refused' {
    param($Work)
    $proj = New-Project $Work @()
    $ibName = U '\u0411\u0430\u0437\u0430 [\u0442\u0435\u0441\u0442]; \u043f\u0440\u043e\u0431\u0435\u043b'
    $ibPath = Join-Path $proj $ibName
    [void][System.IO.Directory]::CreateDirectory($ibPath)
    Write-Utf8 (Join-Path $ibPath '1Cv8.1CD') 'x'

    $wrapped = "File=`"$ibPath\\\`";"
    $run = Invoke-Tool $Update @('-InfoBasePath', $wrapped) $proj
    Assert-Equal 0 $run.ExitCode "wrapped File=... exit code (stdout: $($run.StdOut))"
    Assert-True ($run.Launches[0].Contains("/F `"$ibPath`"")) "unwrapped /F mismatch: $($run.Launches[0])"

    $compound = "File=`"$ibPath`";Locale=`"ru_RU`""
    $run = Invoke-Tool $Update @('-InfoBasePath', $compound) $proj
    Assert-Equal 1 $run.ExitCode 'compound connection string should be refused'
    Assert-Equal 0 $run.Launches.Count 'compound string must not launch platform'
    Assert-True ($run.StdOut -match 'compound connection string') "compound refusal message missing: $($run.StdOut)"

    $run = Invoke-Tool $Update @('-InfoBaseServer', 'srv"bad', '-InfoBaseRef', 'db') $proj
    Assert-Equal 1 $run.ExitCode 'quote in -InfoBaseServer should be refused'
    Assert-Equal 0 $run.Launches.Count 'bad server must not launch platform'
}

Register-Case 'ibcmd: Windows CRT quoting preserves spaces, Cyrillic, brackets and embedded quotes in argv' {
    param($Work)
    $proj = New-Project $Work @()
    $ibcmd = Join-Path $script:FakeInstall 'bin\ibcmd.exe'
    Copy-Item -LiteralPath (Join-Path $script:FakeInstall 'bin\1cv8.exe') -Destination $ibcmd -Force
    $ibName = U '\u0411\u0430\u0437\u0430 1\u0421 [\u0442\u0435\u0441\u0442]'
    $ibPath = Join-Path $proj $ibName
    [void][System.IO.Directory]::CreateDirectory($ibPath)
    Write-Utf8 (Join-Path $ibPath '1Cv8.1CD') 'x'

    $run = Invoke-Tool $Update @('-V8Path', $ibcmd, '-InfoBasePath', $ibPath, '-AdditionalIbcmdArguments', '--note=a "b" c\') $proj
    Assert-Equal 0 $run.ExitCode "ibcmd exit code (stdout: $($run.StdOut))"
    Assert-Equal 1 $run.Argvs.Count 'ibcmd argv count'
    $parsed = @($run.Argvs[0] -split "`t")
    Assert-True ($parsed -contains "--db-path=$ibPath") "ibcmd --db-path corrupted: $($run.Argvs[0])"
    Assert-True ($parsed -contains '--note=a "b" c\') "ibcmd embedded quote/backslash corrupted: $($run.Argvs[0])"
}

Register-Case 'epf-build: stub launch via -EncodedCommand preserves quotes in extra args and bracketed Cyrillic paths' {
    param($Work)
    $proj = New-Project $Work @()
    $dirName = U '\u041e\u0431\u0440\u0430\u0431\u043e\u0442\u043a\u0430 [1\u0421] \u043f\u0440\u043e\u0431\u0435\u043b'
    $epfDir = Join-Path $proj $dirName
    [void][System.IO.Directory]::CreateDirectory($epfDir)
    $srcXml = Join-Path $epfDir 'TestProc.xml'
    $outEpf = Join-Path $epfDir 'Result [1].epf'
    Write-Utf8 $srcXml '<?xml version="1.0" encoding="UTF-8"?><MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses" version="2.17"><ExternalDataProcessor uuid="11111111-1111-1111-1111-111111111111"><Properties><Name>TestProc</Name></Properties></ExternalDataProcessor></MetaDataObject>'

    $run = Invoke-Tool $EpfBuild @('-SourceFile', $srcXml, '-OutputFile', $outEpf, '-Checks', 'off', '-AdditionalV8Arguments', '/L"ru"') $proj @{ FAKE1C_CREATE_IB = '1'; FAKE1C_CREATE_OUT = '1' }
    Assert-Equal 0 $run.ExitCode "epf-build stub exit code (stdout: $($run.StdOut) stderr: $($run.StdErr))"
    Assert-True ($run.Launches.Count -ge 2) "expected stub create + build launches, got $($run.Launches.Count)"
    Assert-True ($run.Launches[0] -match 'CREATEINFOBASE File="') "stub create launch missing: $($run.Launches[0])"
    Assert-True ($run.Launches[-1].Contains('/L"ru"')) "quotes in -AdditionalV8Arguments lost across stub launch: $($run.Launches[-1])"
    Assert-True ($run.Launches[-1].Contains("/LoadExternalDataProcessorOrReportFromFiles `"$srcXml`" `"")) "bracketed source path lost in epf-build: $($run.Launches[-1])"
    Assert-True ($run.Launches[-1].Contains('Result [1].epf"')) "staged output leaf lost in epf-build: $($run.Launches[-1])"
    Assert-True ((Test-Path -LiteralPath $outEpf -PathType Leaf) -and ((Get-Item -LiteralPath $outEpf).Length -gt 0)) "published bracketed EPF missing: $outEpf"
}

Register-Case 'staged output: CF, CFE, EPF, ERF reject exit-0 missing, empty, stale; rebuild identical content; preserve last good on failure' {
    param($Work)
    $proj = New-Project $Work @()
    $ibcmd = Join-Path $script:FakeInstall 'bin\ibcmd.exe'
    Copy-Item -LiteralPath (Join-Path $script:FakeInstall 'bin\1cv8.exe') -Destination $ibcmd -Force
    $procXml = Join-Path $proj 'src\Proc.xml'
    $repXml = Join-Path $proj 'src\Rep.xml'
    Write-Utf8 $procXml '<ExternalDataProcessor/>'
    Write-Utf8 $repXml '<ExternalReport/>'

    $targets = @(
        @{ Kind = 'CF';  Script = $DumpCf;   Ext = 'cf';  ExtraArgs = @() },
        @{ Kind = 'CFE'; Script = $DumpCf;   Ext = 'cfe'; ExtraArgs = @('-Extension', 'MyExt') },
        @{ Kind = 'EPF'; Script = $EpfBuild; Ext = 'epf'; ExtraArgs = @('-SourceFile', $procXml, '-Checks', 'off') },
        @{ Kind = 'ERF'; Script = $EpfBuild; Ext = 'erf'; ExtraArgs = @('-SourceFile', $repXml, '-Checks', 'off') }
    )
    foreach ($engine in @('1cv8', 'ibcmd')) {
        $v8Arg = if ($engine -eq 'ibcmd') { @('-V8Path', $ibcmd) } else { @() }
        foreach ($t in $targets) {
            $tag = "$($t.Kind)/$engine"
            $outDir = Join-Path $proj "out_$($t.Kind)_$engine"
            [void][IO.Directory]::CreateDirectory($outDir)
            $outFile = Join-Path $outDir "artifact.$($t.Ext)"
            $baseArgs = $v8Arg + @('-InfoBasePath', 'ib', '-OutputFile', $outFile) + $t.ExtraArgs

            # 1) Exit 0 with no file when no previous file exists -> exit 1, no output file
            $rMiss = Invoke-Tool $t.Script $baseArgs $proj @{}
            Assert-Equal 1 $rMiss.ExitCode "$tag exit-0 missing must fail ($($rMiss.StdOut))"
            Assert-True (-not (Test-Path -LiteralPath $outFile)) "$tag missing case created output"

            # 2) Valid initial build -> exit 0, published with v1 content, no stage dirs left
            $rV1 = Invoke-Tool $t.Script $baseArgs $proj @{ FAKE1C_CREATE_OUT = '1'; FAKE1C_OUT_CONTENT = "VALID_V1_$tag" }
            Assert-Equal 0 $rV1.ExitCode "$tag initial valid build failed ($($rV1.StdOut))"
            Assert-Equal "VALID_V1_$tag" ([IO.File]::ReadAllText($outFile, [Text.Encoding]::UTF8)) "$tag v1 payload"
            Assert-Equal 0 @(Get-ChildItem -LiteralPath $outDir -Directory -Filter '_s_*').Count "$tag stage dir leaked after v1"

            # 3) Exit 0 without producing a new file while v1 exists -> exit 1, v1 preserved intact (stale rejected)
            $rStale = Invoke-Tool $t.Script $baseArgs $proj @{}
            Assert-Equal 1 $rStale.ExitCode "$tag exit-0 stale must fail ($($rStale.StdOut))"
            Assert-True ($rStale.StdOut -match 'pre-existing file left untouched') "$tag stale message missing: $($rStale.StdOut)"
            Assert-Equal "VALID_V1_$tag" ([IO.File]::ReadAllText($outFile, [Text.Encoding]::UTF8)) "$tag stale run altered last good"

            # 4) Exit 0 producing a 0-byte empty file while v1 exists -> exit 1, v1 preserved intact
            $rEmpty = Invoke-Tool $t.Script $baseArgs $proj @{ FAKE1C_CREATE_EMPTY_OUT = '1' }
            Assert-Equal 1 $rEmpty.ExitCode "$tag exit-0 empty must fail ($($rEmpty.StdOut))"
            Assert-True ($rEmpty.StdOut -match 'empty \(0-byte\)') "$tag empty message missing: $($rEmpty.StdOut)"
            Assert-Equal "VALID_V1_$tag" ([IO.File]::ReadAllText($outFile, [Text.Encoding]::UTF8)) "$tag empty run altered last good"

            # 5) Failure (exit 1) after writing partial corrupt bytes -> exit 1, v1 preserved intact
            $rFail = Invoke-Tool $t.Script $baseArgs $proj @{ FAKE1C_CREATE_OUT = '1'; FAKE1C_OUT_CONTENT = 'CORRUPT_PARTIAL'; FAKE1C_EXIT = '1'; FAKE1C_RESULT = '1' }
            Assert-Equal 1 $rFail.ExitCode "$tag non-zero failure must fail"
            Assert-Equal "VALID_V1_$tag" ([IO.File]::ReadAllText($outFile, [Text.Encoding]::UTF8)) "$tag failed build corrupted last good"

            # 6) Repeated build of identical content -> exit 0, valid file kept, no stage dir left
            $rSame = Invoke-Tool $t.Script $baseArgs $proj @{ FAKE1C_CREATE_OUT = '1'; FAKE1C_OUT_CONTENT = "VALID_V1_$tag" }
            Assert-Equal 0 $rSame.ExitCode "$tag identical-content rebuild failed ($($rSame.StdOut))"
            Assert-Equal "VALID_V1_$tag" ([IO.File]::ReadAllText($outFile, [Text.Encoding]::UTF8)) "$tag identical rebuild payload"
            Assert-Equal 0 @(Get-ChildItem -LiteralPath $outDir -Directory -Filter '_s_*').Count "$tag stage dir leaked after identical rebuild"

            # 7) Valid build of updated v2 content -> exit 0, v2 published
            $rV2 = Invoke-Tool $t.Script $baseArgs $proj @{ FAKE1C_CREATE_OUT = '1'; FAKE1C_OUT_CONTENT = "VALID_V2_$tag" }
            Assert-Equal 0 $rV2.ExitCode "$tag v2 build failed ($($rV2.StdOut))"
            Assert-Equal "VALID_V2_$tag" ([IO.File]::ReadAllText($outFile, [Text.Encoding]::UTF8)) "$tag v2 payload"
        }
    }
}

Register-Case 'db-cfe-admin: create via ibcmd creates missing extension, leaves existing untouched, refuses exit-0 no-op' {
    param($Work)
    $proj = New-Project $Work @()
    $ibcmd = Join-Path $script:FakeInstall 'bin\ibcmd.exe'
    Copy-Item -LiteralPath (Join-Path $script:FakeInstall 'bin\1cv8.exe') -Destination $ibcmd -Force
    $state = Join-Path $Work 'ext-state.txt'
    Write-Utf8 $state ''

    # 1) DryRun shows plan and does not invoke create
    $rDry = Invoke-Tool $CfeAdmin @('-Command', 'create', '-V8Path', $ibcmd, '-InfoBasePath', 'ib', '-Name', 'ExtNew', '-NamePrefix', 'ExtNew_', '-Purpose', 'customization', '-DryRun') $proj @{ FAKE1C_EXT_STATE = $state }
    Assert-Equal 0 $rDry.ExitCode "create dry-run exit ($($rDry.StdOut))"
    Assert-True ($rDry.StdOut -match 'DRY-RUN') "dry-run marker missing: $($rDry.StdOut)"
    Assert-True (-not ($rDry.Launches -match 'extension create')) "dry-run launched create: $($rDry.Launches -join '; ')"

    # 2) Missing extension -> creates via ibcmd extension create and confirms via post-check list
    $rCreate = Invoke-Tool $CfeAdmin @('-Command', 'create', '-V8Path', $ibcmd, '-InfoBasePath', 'ib', '-Name', 'ExtNew', '-NamePrefix', 'ExtNew_', '-Purpose', 'customization') $proj @{ FAKE1C_EXT_STATE = $state }
    Assert-Equal 0 $rCreate.ExitCode "create missing failed ($($rCreate.StdOut) $($rCreate.StdErr))"
    Assert-Equal 3 $rCreate.Launches.Count 'expected pre-list + create + post-list launches'
    Assert-True ($rCreate.Launches[1] -match 'infobase config extension create --name=ExtNew --name-prefix=ExtNew_ --purpose=customization') "create args: $($rCreate.Launches[1])"
    Assert-True ($rCreate.StdOut.Contains((U '\u043f\u0440\u0438\u043c\u0435\u043d\u0435\u043d\u0438\u0435 \u043d\u0435 \u043f\u0440\u043e\u0432\u0435\u0440\u044f\u043b\u043e\u0441\u044c'))) "unchecked-apply note missing after create: $($rCreate.StdOut)"
    Assert-True (-not $rCreate.StdOut.Contains((U '\u0437\u0430\u0433\u0440\u0443\u0436\u0435\u043d\u043e, \u043d\u043e \u043d\u0435 \u043f\u0440\u0438\u043c\u0435\u043d\u0435\u043d\u043e'))) "create must not claim unapplied without checking: $($rCreate.StdOut)"

    # 3) Repeated call -> detects existing, prints "already exists" (RU), does NOT invoke create
    $stateBefore = [IO.File]::ReadAllText($state, [Text.Encoding]::UTF8)
    $rDup = Invoke-Tool $CfeAdmin @('-Command', 'create', '-V8Path', $ibcmd, '-InfoBasePath', 'ib', '-Name', 'ExtNew') $proj @{ FAKE1C_EXT_STATE = $state }
    Assert-Equal 0 $rDup.ExitCode "repeated create exit ($($rDup.StdOut))"
    Assert-Equal 1 $rDup.Launches.Count 'repeated create must stop after pre-check list'
    Assert-True ($rDup.StdOut.Contains((U '\u0443\u0436\u0435 \u0441\u0443\u0449\u0435\u0441\u0442\u0432\u0443\u0435\u0442'))) "already-exists text missing: $($rDup.StdOut)"
    Assert-Equal $stateBefore ([IO.File]::ReadAllText($state, [Text.Encoding]::UTF8)) 'existing extension modified'

    # 4) Exit 0 without actually creating extension -> post-check fails with exit 1
    $rNoop = Invoke-Tool $CfeAdmin @('-Command', 'create', '-V8Path', $ibcmd, '-InfoBasePath', 'ib', '-Name', 'GhostExt') $proj @{ FAKE1C_EXT_STATE = $state; FAKE1C_CREATE_NOOP = '1' }
    Assert-Equal 1 $rNoop.ExitCode "exit-0 no-op create must fail ($($rNoop.StdOut))"
    Assert-True ($rNoop.StdOut -match 'not found in the infobase after create') "post-check error missing: $($rNoop.StdOut)"

    # 5) Failed pre-check list -> fails before calling create (never mistakes failed list for absent)
    $rListFail = Invoke-Tool $CfeAdmin @('-Command', 'create', '-V8Path', $ibcmd, '-InfoBasePath', 'ib', '-Name', 'ExtNew') $proj @{ FAKE1C_EXT_STATE = $state; FAKE1C_LIST_EXIT = '1' }
    Assert-Equal 1 $rListFail.ExitCode 'failed pre-check list must fail'
    Assert-Equal 1 $rListFail.Launches.Count 'failed pre-check must not call create'
}

Register-Case 'db-cfe-admin: applied status distinguishes loaded-not-applied from applied on unchanged sources (ibcmd and 1cv8)' {
    param($Work)
    $proj = New-Project $Work @()
    $ibcmd = Join-Path $script:FakeInstall 'bin\ibcmd.exe'
    Copy-Item -LiteralPath (Join-Path $script:FakeInstall 'bin\1cv8.exe') -Destination $ibcmd -Force
    $state = Join-Path $Work 'ext-state.txt'
    Write-Utf8 $state "ExtA|ExtA_|customization`n"
    $listOut = Join-Path $Work 'ext-list.txt'
    Write-Utf8 $listOut "ExtA`r`n"
    $lblUnapplied = U '\u0437\u0430\u0433\u0440\u0443\u0436\u0435\u043d\u043e, \u043d\u043e \u043d\u0435 \u043f\u0440\u0438\u043c\u0435\u043d\u0435\u043d\u043e'
    $lblApplied   = U '\u043f\u0440\u0438\u043c\u0435\u043d\u0435\u043d\u043e'

    # Test both engines: ibcmd (file IB with ibcmd) and 1cv8-only (without ibcmd beside 1cv8.exe)
    $v8OnlyDir = Join-Path $Work 'v8only\bin'
    [void][IO.Directory]::CreateDirectory($v8OnlyDir)
    $v8OnlyExe = Join-Path $v8OnlyDir '1cv8.exe'
    Copy-Item -LiteralPath (Join-Path $script:FakeInstall 'bin\1cv8.exe') -Destination $v8OnlyExe -Force

    foreach ($mode in @(
        @{ Name = 'ibcmd'; V8 = $ibcmd; BaseFake = @{ FAKE1C_EXT_STATE = $state } },
        @{ Name = '1cv8';  V8 = $v8OnlyExe; BaseFake = @{ FAKE1C_OUT = $listOut } }
    )) {
        $srcFile = Join-Path $proj 'src\Catalogs\Item.xml'
        $srcBefore = [IO.File]::ReadAllText($srcFile, [Text.Encoding]::UTF8)

        # 1) Never applied (real platform ConfigCAS/0{40} in RU and EN) -> unapplied (check exits 1, list exits 0 with unapplied)
        foreach ($absMode in @('absent', 'absent_en')) {
            $f1 = $mode.BaseFake.Clone(); $f1.FAKE1C_CREATE_OUT = '1'; $f1.FAKE1C_OUT_CONTENT = 'EXT_V1'; $f1.FAKE1C_DB_CONTENT = $absMode
            $rNew = Invoke-Tool $CfeAdmin @('-Command', 'check', '-Checks', 'applied', '-V8Path', $mode.V8, '-InfoBasePath', 'ib', '-Name', 'ExtA') $proj $f1
            Assert-Equal 1 $rNew.ExitCode "$($mode.Name)/$absMode never-applied check must exit 1 ($($rNew.StdOut))"
            Assert-True ($rNew.StdOut.Contains($lblUnapplied)) "$($mode.Name)/$absMode never-applied label missing: $($rNew.StdOut)"

            $rListNew = Invoke-Tool $CfeAdmin @('-Command', 'list', '-CheckApplied', '-V8Path', $mode.V8, '-InfoBasePath', 'ib', '-Name', 'ExtA') $proj $f1
            Assert-Equal 0 $rListNew.ExitCode "$($mode.Name)/$absMode list -CheckApplied never-applied exit ($($rListNew.StdOut))"
            Assert-True ($rListNew.StdOut.Contains($lblUnapplied)) "$($mode.Name)/$absMode list -CheckApplied never-applied label missing: $($rListNew.StdOut)"
        }

        # 2) Loaded v2, applied still v1 (unchanged sources!) -> loaded, not applied (check exits 1, list shows unapplied)
        $f2 = $mode.BaseFake.Clone(); $f2.FAKE1C_CREATE_OUT = '1'; $f2.FAKE1C_OUT_CONTENT = 'EXT_V2'; $f2.FAKE1C_DB_CONTENT = 'EXT_V1'
        $rDiff = Invoke-Tool $CfeAdmin @('-Command', 'check', '-Checks', 'applied', '-V8Path', $mode.V8, '-InfoBasePath', 'ib', '-Name', 'ExtA') $proj $f2
        Assert-Equal 1 $rDiff.ExitCode "$($mode.Name) loaded-not-applied check must exit 1 ($($rDiff.StdOut))"
        Assert-True ($rDiff.StdOut.Contains($lblUnapplied)) "$($mode.Name) loaded-not-applied label missing: $($rDiff.StdOut)"

        $rListUn = Invoke-Tool $CfeAdmin @('-Command', 'list', '-CheckApplied', '-V8Path', $mode.V8, '-InfoBasePath', 'ib', '-Name', 'ExtA') $proj $f2
        Assert-Equal 0 $rListUn.ExitCode "$($mode.Name) list -CheckApplied unapplied exit ($($rListUn.StdOut))"
        Assert-True ($rListUn.StdOut.Contains($lblUnapplied)) "$($mode.Name) list -CheckApplied unapplied label missing: $($rListUn.StdOut)"

        # 3) Same v2 applied -> applied (check exits 0, list shows applied)
        $f3 = $mode.BaseFake.Clone(); $f3.FAKE1C_CREATE_OUT = '1'; $f3.FAKE1C_OUT_CONTENT = 'EXT_V2'; $f3.FAKE1C_DB_CONTENT = 'EXT_V2'
        $rApp = Invoke-Tool $CfeAdmin @('-Command', 'check', '-Checks', 'applied', '-V8Path', $mode.V8, '-InfoBasePath', 'ib', '-Name', 'ExtA') $proj $f3
        Assert-Equal 0 $rApp.ExitCode "$($mode.Name) applied check must exit 0 ($($rApp.StdOut))"
        Assert-True ($rApp.StdOut.Contains($lblApplied) -and -not $rApp.StdOut.Contains($lblUnapplied)) "$($mode.Name) applied label mismatch: $($rApp.StdOut)"

        $rListApp = Invoke-Tool $CfeAdmin @('-Command', 'list', '-CheckApplied', '-V8Path', $mode.V8, '-InfoBasePath', 'ib', '-Name', 'ExtA') $proj $f3
        Assert-Equal 0 $rListApp.ExitCode "$($mode.Name) list -CheckApplied applied exit ($($rListApp.StdOut))"
        Assert-True ($rListApp.StdOut.Contains($lblApplied) -and -not $rListApp.StdOut.Contains($lblUnapplied)) "$($mode.Name) list -CheckApplied applied label mismatch: $($rListApp.StdOut)"

        # 4) Exit 0 without producing DB dump file -> fails with exit 1 (never declares applied on exit 0 alone)
        $f4 = $mode.BaseFake.Clone(); $f4.FAKE1C_CREATE_OUT = '1'; $f4.FAKE1C_OUT_CONTENT = 'EXT_V2'; $f4.FAKE1C_DB_CONTENT = 'missing'
        $rFalse = Invoke-Tool $CfeAdmin @('-Command', 'check', '-Checks', 'applied', '-V8Path', $mode.V8, '-InfoBasePath', 'ib', '-Name', 'ExtA') $proj $f4
        Assert-Equal 1 $rFalse.ExitCode "$($mode.Name) exit-0 missing DB dump must fail ($($rFalse.StdOut))"
        Assert-True (-not $rFalse.StdOut.Contains($lblApplied)) "$($mode.Name) must not declare applied on missing DB dump: $($rFalse.StdOut)"

        # 5) Hard and unrelated errors (locked DB, unrelated not-found/empty/absent text) -> error, NEVER misclassified
        foreach ($errMode in @('error', 'unrelated_notfound', 'unrelated_empty', 'unrelated_absent')) {
            $f5 = $mode.BaseFake.Clone(); $f5.FAKE1C_CREATE_OUT = '1'; $f5.FAKE1C_OUT_CONTENT = 'EXT_V2'; $f5.FAKE1C_DB_CONTENT = $errMode
            $rErr = Invoke-Tool $CfeAdmin @('-Command', 'check', '-Checks', 'applied', '-V8Path', $mode.V8, '-InfoBasePath', 'ib', '-Name', 'ExtA') $proj $f5
            Assert-Equal 1 $rErr.ExitCode "$($mode.Name)/$errMode must fail ($($rErr.StdOut))"
            Assert-True (-not $rErr.StdOut.Contains($lblUnapplied) -and -not $rErr.StdOut.Contains($lblApplied)) "$($mode.Name)/$errMode error misclassified: $($rErr.StdOut)"
        }

        # Sources untouched throughout
        Assert-Equal $srcBefore ([IO.File]::ReadAllText($srcFile, [Text.Encoding]::UTF8)) "$($mode.Name) sources modified"
    }
}

Register-Case 'staged output: Publish-StagedOutput restores _prev.bak on partial replace failure or preserves staging dir' {
    param($Work)
    # Extract the real function definitions from db-dump-cf.ps1 and run them against the real WindowsFs.ps1
    $tokens = $null; $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($DumpCf, [ref]$tokens, [ref]$parseErrors)
    Assert-Equal 0 $parseErrors.Count 'db-dump-cf.ps1 parse errors'
    $fnNames = @('Test-OutputNonEmpty', 'New-StagedOutput', 'Publish-StagedOutput')
    $defs = @()
    foreach ($n in $fnNames) {
        $fn = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $n }, $true) | Select-Object -First 1
        Assert-True ($null -ne $fn) "function $n missing in db-dump-cf.ps1"
        $defs += $fn.Extent.Text
    }
    $harnessDir = Join-Path $Work 't\s'
    $commonDir = Join-Path $Work '_common'
    [void][IO.Directory]::CreateDirectory($harnessDir)
    [void][IO.Directory]::CreateDirectory($commonDir)
    Copy-Item -LiteralPath (Join-Path $ToolsDir '_common\WindowsFs.ps1') -Destination (Join-Path $commonDir 'WindowsFs.ps1') -Force
    $harnessPath = Join-Path $harnessDir 'harness.ps1'
    $body = @'
param([string]$Mode, [string]$OutDir)
$ErrorActionPreference = 'Stop'
'@ + "`r`n" + ($defs -join "`r`n") + "`r`n" + @'
$target = Join-Path $OutDir 'artifact.cf'
$staged = New-StagedOutput $target
[IO.File]::WriteAllText($staged.StagedFile, 'NEW_V2', [Text.Encoding]::UTF8)
$bak = Join-Path $staged.StageDir '_prev.bak'
[IO.File]::WriteAllText($bak, 'GOOD_V1', [Text.Encoding]::UTF8)

$lockStaged = [IO.File]::Open($staged.StagedFile, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
$lockBak = $null
try {
    if ($Mode -eq 'preserve') {
        $lockBak = [IO.File]::Open($bak, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    }
    $err = Publish-StagedOutput $staged.StagedFile $target $staged
    [pscustomobject]@{
        Error        = $err
        KeepStageDir = [bool]$staged.KeepStageDir
        StageDir     = $staged.StageDir
        BackupPath   = $bak
        TargetExists = (Test-Path -LiteralPath $target -PathType Leaf)
        TargetText   = if (Test-Path -LiteralPath $target -PathType Leaf) { [IO.File]::ReadAllText($target, [Text.Encoding]::UTF8) } else { '' }
        BackupExists = (Test-Path -LiteralPath $bak -PathType Leaf)
    } | ConvertTo-Json -Compress
} finally {
    if ($lockBak) { $lockBak.Dispose() }
    $lockStaged.Dispose()
}
'@
    [IO.File]::WriteAllText($harnessPath, $body, (New-Object System.Text.UTF8Encoding($true)))

    # 1) Simulated Win32 1177 state (target missing, _prev.bak exists) where restore succeeds -> target restored, KeepStageDir = false
    $dirA = Join-Path $Work 'case_restore'
    [void][IO.Directory]::CreateDirectory($dirA)
    $rawA = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $harnessPath -Mode restore -OutDir $dirA
    Assert-Equal 0 $LASTEXITCODE "harness restore exit ($rawA)"
    $resA = $rawA | ConvertFrom-Json
    Assert-True ($resA.Error -match 'previous file restored') "restore note missing: $($resA.Error)"
    Assert-True $resA.TargetExists 'target not restored from _prev.bak'
    Assert-Equal 'GOOD_V1' $resA.TargetText 'restored target payload mismatch'
    Assert-True (-not $resA.BackupExists) '_prev.bak should be moved back'
    Assert-True (-not $resA.KeepStageDir) 'KeepStageDir should stay false after successful restore'

    # 2) Simulated Win32 1177 state where restore ALSO fails -> KeepStageDir = true, backup path printed, _prev.bak intact
    $dirB = Join-Path $Work 'case_preserve'
    [void][IO.Directory]::CreateDirectory($dirB)
    $rawB = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $harnessPath -Mode preserve -OutDir $dirB
    Assert-Equal 0 $LASTEXITCODE "harness preserve exit ($rawB)"
    $resB = $rawB | ConvertFrom-Json
    Assert-True ($resB.Error -match 'backup preserved at:' -and $resB.Error.Contains($resB.BackupPath)) "backup path missing in error: $($resB.Error)"
    Assert-True $resB.KeepStageDir 'KeepStageDir must be true when restore fails'
    Assert-True (-not $resB.TargetExists) 'target should remain absent when restore fails'
    Assert-True $resB.BackupExists '_prev.bak must survive when restore fails'
    Assert-Equal 'GOOD_V1' ([IO.File]::ReadAllText($resB.BackupPath, [Text.Encoding]::UTF8)) 'preserved _prev.bak payload mismatch'

    # 3) All 3 staged-output scripts pass $staged to Publish-StagedOutput and guard finally cleanup
    foreach ($sc in @($DumpCf, $EpfBuild, $DumpDt)) {
        $src = [IO.File]::ReadAllText($sc, [Text.Encoding]::UTF8)
        Assert-True ($src.Contains('Publish-StagedOutput $staged.StagedFile $OutputFile $staged')) "missing `$staged arg in $(Split-Path $sc -Leaf)"
        Assert-True ($src.Contains('$staged.KeepStageDir') -and $src.Contains("'_prev.bak'")) "missing finally backup guard in $(Split-Path $sc -Leaf)"
    }
}

Register-Case 'db-load-dt: -UnlockCode doubles embedded quotes and is redacted in output' {
    param($Work)
    $proj = New-Project $Work @()
    Write-Utf8 (Join-Path $proj 'in.dt') 'fake'
    $run = Invoke-Tool $LoadDt @('-InfoBasePath', 'ib', '-InputFile', 'in.dt', '-UnlockCode', 'code"Secret123') $proj
    Assert-Equal 0 $run.ExitCode "db-load-dt exit code (stdout: $($run.StdOut))"
    Assert-True ($run.Launches[0].Contains('/UC"code""Secret123"')) "UnlockCode quote doubling missing: $($run.Launches[0])"
    Assert-True (-not $run.StdOut.Contains('Secret123')) "UnlockCode leaked in output: $($run.StdOut)"
}

Register-Case 'db-dump-xml: Copy-TreeOver retries transient Windows file lock and diagnoses persistent lock with PID' {
    param($Work)
    $proj = New-Project $Work @()
    $ibcmd = Join-Path $script:FakeInstall 'bin\ibcmd.exe'
    Copy-Item -LiteralPath (Join-Path $script:FakeInstall 'bin\1cv8.exe') -Destination $ibcmd -Force
    $targetDir = Join-Path $proj (U '\u0412\u044b\u0433\u0440\u0443\u0437\u043a\u0430 [1\u0421]')
    [void][System.IO.Directory]::CreateDirectory($targetDir)
    $targetFile = Join-Path $targetDir 'ConfigDumpInfo.xml'
    Write-Utf8 $targetFile '<old/>'

    # 1) Transient lock (400 ms) during ibcmd Full overlay -> Copy-1CFileWithLockDiag retries and succeeds
    $ready1 = Join-Path $Work 'ready1.flag'
    $lockScript1 = "`$fs = [System.IO.File]::Open('$($targetFile.Replace("'", "''"))', [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None); [System.IO.File]::WriteAllText('$($ready1.Replace("'", "''"))', 'ok'); Start-Sleep -Milliseconds 400; `$fs.Dispose()"
    $enc1 = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($lockScript1))
    $p1 = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-EncodedCommand', $enc1) -WindowStyle Hidden -PassThru
    try {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while (-not (Test-Path -LiteralPath $ready1) -and $sw.ElapsedMilliseconds -lt 5000) { Start-Sleep -Milliseconds 30 }
        Assert-True (Test-Path -LiteralPath $ready1) 'transient locker did not acquire lock'
        $run1 = Invoke-Tool $DumpXml @('-V8Path', $ibcmd, '-InfoBasePath', 'ib', '-ConfigDir', $targetDir, '-Mode', 'Full') $proj @{ FAKE1C_DUMP_SAMPLE = 'ConfigDumpInfo.xml' }
        Assert-Equal 0 $run1.ExitCode "transient lock should succeed after retry (stdout: $($run1.StdOut))"
        Assert-Equal '<dump/>' ([System.IO.File]::ReadAllText($targetFile, [System.Text.Encoding]::UTF8).TrimStart([char]0xFEFF)) 'updated content after retry'
    } finally {
        if ($p1 -and -not $p1.HasExited) { try { Stop-Process -Id $p1.Id -Force } catch {} }
    }

    # 2) Persistent lock -> fails with Win32 code + exact locking PID + hint
    $ready2 = Join-Path $Work 'ready2.flag'
    $lockScript2 = "`$fs = [System.IO.File]::Open('$($targetFile.Replace("'", "''"))', [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None); [System.IO.File]::WriteAllText('$($ready2.Replace("'", "''"))', 'ok'); Start-Sleep -Seconds 30; `$fs.Dispose()"
    $enc2 = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($lockScript2))
    $p2 = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-EncodedCommand', $enc2) -WindowStyle Hidden -PassThru
    try {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while (-not (Test-Path -LiteralPath $ready2) -and $sw.ElapsedMilliseconds -lt 5000) { Start-Sleep -Milliseconds 30 }
        Assert-True (Test-Path -LiteralPath $ready2) 'persistent locker did not acquire lock'
        $run2 = Invoke-Tool $DumpXml @('-V8Path', $ibcmd, '-InfoBasePath', 'ib', '-ConfigDir', $targetDir, '-Mode', 'Full') $proj @{ FAKE1C_DUMP_SAMPLE = 'ConfigDumpInfo.xml' }
        Assert-Equal 1 $run2.ExitCode "persistent lock must fail (stdout: $($run2.StdOut))"
        $allOut = "$($run2.StdOut)`n$($run2.StdErr)"
        Assert-True ($allOut.Contains("PID $($p2.Id)")) "lock diagnostic missing locking PID $($p2.Id): $allOut"
        Assert-True ($allOut -match 'Win32=(5|32|33)') "lock diagnostic missing Win32 code: $allOut"
    } finally {
        if ($p2 -and -not $p2.HasExited) { try { Stop-Process -Id $p2.Id -Force } catch {} }
    }
}

Register-Case 'WindowsFs: failed 1cv8 launch prints lock hint with locking PID when 1Cv8.1CD is held open' {
    param($Work)
    $proj = New-Project $Work @()
    $ibFile = Join-Path $proj 'ib\1Cv8.1CD'
    $logFile = Join-Path $Work 'locked-out.txt'
    Write-Utf8 $logFile (U '\u0411\u0430\u0437\u0430 \u0434\u0430\u043d\u043d\u044b\u0445 \u0437\u0430\u0431\u043b\u043e\u043a\u0438\u0440\u043e\u0432\u0430\u043d\u0430')
    $ready = Join-Path $Work 'ready-ib.flag'
    $lockScript = "`$fs = [System.IO.File]::Open('$($ibFile.Replace("'", "''"))', [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::Read); [System.IO.File]::WriteAllText('$($ready.Replace("'", "''"))', 'ok'); Start-Sleep -Seconds 30; `$fs.Dispose()"
    $enc = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($lockScript))
    $p = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-EncodedCommand', $enc) -WindowStyle Hidden -PassThru
    try {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while (-not (Test-Path -LiteralPath $ready) -and $sw.ElapsedMilliseconds -lt 5000) { Start-Sleep -Milliseconds 30 }
        Assert-True (Test-Path -LiteralPath $ready) '1Cv8.1CD locker did not start'
        $run = Invoke-Tool $Update @('-InfoBasePath', 'ib') $proj @{ FAKE1C_OUT = $logFile; FAKE1C_EXIT = '1'; FAKE1C_RESULT = '1' }
        Assert-Equal 1 $run.ExitCode 'locked IB failure exit code'
        Assert-True ($run.StdOut.Contains('[hint]') -and $run.StdOut.Contains("PID $($p.Id)")) "lock hint missing PID $($p.Id): $($run.StdOut)"
    } finally {
        if ($p -and -not $p.HasExited) { try { Stop-Process -Id $p.Id -Force } catch {} }
    }
}

Register-Case 'db-fetch: isolated snapshot lands in .build/ without touching working copy, ignores EXTENSION_NAME and swaps atomically' {
    param($Work)
    $proj = New-Project $Work @('INFOBASE_KIND=file', 'INFOBASE_PATH=ib', 'IB_USER=Admin', 'IB_PASSWORD=SecretFetchPwd', 'EXPORT_PATH=src', 'EXTENSION_NAME=IgnoredDefaultExt')
    $workFile = Join-Path $proj 'src\Catalogs\Item.xml'
    $workBefore = [IO.File]::ReadAllText($workFile, [Text.Encoding]::UTF8)

    $mainXml = '<?xml version="1.0" encoding="UTF-8"?><MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses" version="2.20"><Configuration uuid="11111111-1111-1111-1111-111111111111"><Properties><Name>TestBase</Name></Properties></Configuration></MetaDataObject>'
    $dump1 = Join-Path $Work 'dump1'
    [void][IO.Directory]::CreateDirectory((Join-Path $dump1 'Catalogs'))
    Write-Utf8 (Join-Path $dump1 'Configuration.xml') $mainXml
    Write-Utf8 (Join-Path $dump1 'ConfigDumpInfo.xml') '<ConfigDumpInfo/>'
    Write-Utf8 (Join-Path $dump1 'Catalogs\FromIb.xml') '<v1/>'
    Write-Utf8 (Join-Path $dump1 'Catalogs\Stale.xml') '<stale/>'

    $run1 = Invoke-Tool $DbFetch @('-Json') $proj @{ FAKE1C_DUMP_DIR = $dump1 }
    Assert-Equal 0 $run1.ExitCode "db-fetch run1 exit code (stdout: $($run1.StdOut) stderr: $($run1.StdErr))"
    Assert-Equal 1 $run1.Launches.Count 'db-fetch run1 launch count'
    Assert-True ($run1.Launches[0] -notmatch '-Extension') "main fetch must not inherit EXTENSION_NAME from .dev.env: $($run1.Launches[0])"
    Assert-True (-not $run1.StdOut.Contains('SecretFetchPwd')) 'password leaked in -Json stdout'

    $meta = $run1.StdOut | ConvertFrom-Json
    $expectedSnap = Join-Path $proj '.build\snapshots\cf'
    Assert-Equal $expectedSnap $meta.snapshotDir 'snapshotDir'
    Assert-Equal 'main' $meta.target 'target'
    Assert-Equal 'full' $meta.scope 'scope'
    Assert-Equal 'TestBase' $meta.descriptorName 'descriptorName'
    Assert-Equal '.dev.env' $meta.connectionSource 'connectionSource'
    Assert-Equal 4 $meta.fileCount 'fileCount'

    # Self-protecting .build/.gitignore and sidecars outside dump dir
    Assert-True (Test-Path -LiteralPath (Join-Path $proj '.build\.gitignore')) '.build/.gitignore missing'
    Assert-True ((Get-Content -LiteralPath (Join-Path $proj '.build\.gitignore') -Raw) -match '(?m)^\*$') '.build/.gitignore missing *'
    Assert-True (Test-Path -LiteralPath (Join-Path $proj '.build\snapshot-meta.json')) 'snapshot-meta.json missing'
    Assert-True (Test-Path -LiteralPath (Join-Path $proj '.build\snapshots\cf.meta.json')) 'cf.meta.json missing'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $expectedSnap 'snapshot-meta.json'))) 'metadata must stay outside XML dump dir'
    Assert-True (-not ((Get-Content -LiteralPath (Join-Path $proj '.build\snapshot-meta.json') -Raw).Contains('SecretFetchPwd'))) 'password leaked in snapshot-meta.json'

    # Working copy completely untouched
    Assert-Equal $workBefore ([IO.File]::ReadAllText($workFile, [Text.Encoding]::UTF8)) 'working copy modified'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $proj 'src\Catalogs\FromIb.xml'))) 'snapshot leaked into working copy'

    # Second full fetch replaces snapshot atomically (stale file disappears)
    $dump2 = Join-Path $Work 'dump2'
    [void][IO.Directory]::CreateDirectory((Join-Path $dump2 'Catalogs'))
    Write-Utf8 (Join-Path $dump2 'Configuration.xml') $mainXml
    Write-Utf8 (Join-Path $dump2 'ConfigDumpInfo.xml') '<ConfigDumpInfo/>'
    Write-Utf8 (Join-Path $dump2 'Catalogs\Fresh.xml') '<v2/>'

    $run2 = Invoke-Tool $DbFetch @('-Json') $proj @{ FAKE1C_DUMP_DIR = $dump2 }
    Assert-Equal 0 $run2.ExitCode "db-fetch run2 exit code (stdout: $($run2.StdOut))"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $expectedSnap 'Catalogs\Stale.xml'))) 'stale file survived atomic snapshot swap'
    Assert-True (Test-Path -LiteralPath (Join-Path $expectedSnap 'Catalogs\Fresh.xml')) 'fresh file missing after swap'
}

Register-Case 'db-fetch: extension label, -Incremental, overlap guards and descriptor kind guard' {
    param($Work)
    $proj = New-Project $Work @('EXPORT_PATH=src', 'EXTENSIONS_PATH=cfe')
    $extXml = '<?xml version="1.0" encoding="UTF-8"?><MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses" version="2.20"><Configuration uuid="22222222-2222-2222-2222-222222222222"><Properties><Name>MyExt</Name><ObjectBelonging>Adopted</ObjectBelonging><ConfigurationExtensionPurpose>Customization</ConfigurationExtensionPurpose></Properties></Configuration></MetaDataObject>'
    $extDump = Join-Path $Work 'ext_dump'
    [void][IO.Directory]::CreateDirectory($extDump)
    Write-Utf8 (Join-Path $extDump 'Configuration.xml') $extXml
    Write-Utf8 (Join-Path $extDump 'ConfigDumpInfo.xml') '<ConfigDumpInfo/>'

    # Labeled extension snapshot
    $rExt = Invoke-Tool $DbFetch @('-InfoBasePath', 'ib', '-Extension', 'MyExt', '-SnapshotName', 'before-merge', '-Json') $proj @{ FAKE1C_DUMP_DIR = $extDump }
    Assert-Equal 0 $rExt.ExitCode "extension snapshot exit code (stdout: $($rExt.StdOut))"
    $metaExt = $rExt.StdOut | ConvertFrom-Json
    Assert-Equal (Join-Path $proj '.build\snapshots\before-merge\cfe\MyExt') $metaExt.snapshotDir 'labeled extension path'
    Assert-True ($rExt.Launches[0] -match '-Extension "MyExt"') "extension flag missing: $($rExt.Launches[0])"

    # Incremental refresh reuses existing snapshot ConfigDumpInfo.xml via -update
    $rInc = Invoke-Tool $DbFetch @('-InfoBasePath', 'ib', '-Extension', 'MyExt', '-SnapshotName', 'before-merge', '-Incremental') $proj @{ FAKE1C_DUMP_DIR = $extDump }
    Assert-Equal 0 $rInc.ExitCode "incremental snapshot exit code (stdout: $($rInc.StdOut))"
    Assert-True ($rInc.Launches[0] -match '-update') "incremental run did not pass -update: $($rInc.Launches[0])"

    # Refuses overlap with working EXPORT_PATH and file IB before launching platform
    foreach ($badBuild in @('src', 'ib', '.')) {
        $rBad = Invoke-Tool $DbFetch @('-InfoBasePath', 'ib', '-BuildDir', $badBuild) $proj @{ FAKE1C_DUMP_DIR = $extDump }
        Assert-Equal 1 $rBad.ExitCode "expected refusal for -BuildDir $badBuild"
        Assert-Equal 0 $rBad.Launches.Count "platform launched despite invalid -BuildDir $badBuild"
    }

    # Refuses empty -Extension and -Extension + -AllExtensions
    $rEmpty = Invoke-Tool $DbFetch @('-InfoBasePath', 'ib', '-Extension', '""') $proj
    Assert-Equal 1 $rEmpty.ExitCode 'empty -Extension should fail'
    Assert-Equal 0 $rEmpty.Launches.Count 'empty -Extension must not launch platform'

    $rBoth = Invoke-Tool $DbFetch @('-InfoBasePath', 'ib', '-Extension', 'MyExt', '-AllExtensions') $proj
    Assert-Equal 1 $rBoth.ExitCode 'mutually exclusive flags should fail'
    Assert-Equal 0 $rBoth.Launches.Count 'mutually exclusive flags must not launch platform'

    # Descriptor kind guard: main fetch rejects an extension descriptor
    $rMismatch = Invoke-Tool $DbFetch @('-InfoBasePath', 'ib') $proj @{ FAKE1C_DUMP_DIR = $extDump }
    Assert-Equal 1 $rMismatch.ExitCode 'main fetch should reject extension descriptor'
    Assert-True ($rMismatch.StdOut -match 'expected main configuration') "kind guard message missing: $($rMismatch.StdOut)"
}

Register-Case 'cfe-update-from-bin: -DryRun and apply update extension sources, remove stale 1C files, preserve non-1C files' {
    param($Work)
    $proj = New-Project $Work @()
    $cfeBin = Join-Path $proj 'release\MyExt.cfe'
    [void][IO.Directory]::CreateDirectory((Split-Path $cfeBin -Parent))
    Write-Utf8 $cfeBin 'fake-cfe-binary-payload'

    $extUuid = '33333333-3333-3333-3333-333333333333'
    $extXmlOld = "<?xml version=`"1.0`" encoding=`"UTF-8`"?><MetaDataObject xmlns=`"http://v8.1c.ru/8.3/MDClasses`" version=`"2.20`"><Configuration uuid=`"$extUuid`"><Properties><Name>MyExt</Name><ObjectBelonging>Adopted</ObjectBelonging><ConfigurationExtensionPurpose>Customization</ConfigurationExtensionPurpose><NamePrefix>MyExt_</NamePrefix><Version>1.0</Version></Properties></Configuration></MetaDataObject>"
    $extXmlNew = $extXmlOld.Replace('<Version>1.0</Version>', '<Version>1.1</Version>')

    $extDir = Join-Path $proj 'src_cfe\MyExt'
    [void][IO.Directory]::CreateDirectory((Join-Path $extDir 'Catalogs'))
    [void][IO.Directory]::CreateDirectory((Join-Path $extDir 'Documents'))
    Write-Utf8 (Join-Path $extDir 'Configuration.xml') $extXmlOld
    Write-Utf8 (Join-Path $extDir 'Catalogs\Keep.xml') '<same/>'
    Write-Utf8 (Join-Path $extDir 'Catalogs\Mod.xml') '<old/>'
    Write-Utf8 (Join-Path $extDir 'Documents\Obsolete.xml') '<gone/>'
    Write-Utf8 (Join-Path $extDir 'README.md') '# Keep my docs'
    Write-Utf8 (Join-Path $extDir '.gitignore') '*.tmp'

    $stagedNew = Join-Path $Work 'staged_cfe'
    [void][IO.Directory]::CreateDirectory((Join-Path $stagedNew 'Catalogs'))
    Write-Utf8 (Join-Path $stagedNew 'Configuration.xml') $extXmlNew
    Write-Utf8 (Join-Path $stagedNew 'ConfigDumpInfo.xml') '<ConfigDumpInfo/>'
    Write-Utf8 (Join-Path $stagedNew 'Catalogs\Keep.xml') '<same/>'
    Write-Utf8 (Join-Path $stagedNew 'Catalogs\Mod.xml') '<new/>'
    Write-Utf8 (Join-Path $stagedNew 'Catalogs\Added.xml') '<added/>'

    # 1) Dry-run computes exact diff and touches nothing
    $rDry = Invoke-Tool $CfeFromBin @('-InputFile', $cfeBin, '-ExtensionPath', $extDir, '-DryRun', '-Json') $proj @{ FAKE1C_CREATE_IB = '1'; FAKE1C_DUMP_DIR = $stagedNew }
    Assert-Equal 0 $rDry.ExitCode "dry-run exit code (stdout: $($rDry.StdOut) stderr: $($rDry.StdErr))"
    Assert-Equal 3 $rDry.Launches.Count 'expected create + load-cf + dump-xml launches'
    Assert-True ($rDry.Launches[0] -match 'CREATEINFOBASE') "launch 0 not create: $($rDry.Launches[0])"
    Assert-True ($rDry.Launches[1] -match '/LoadCfg' -and $rDry.Launches[1] -match '-Extension "MyExt"') "launch 1 not load-cf: $($rDry.Launches[1])"
    Assert-True ($rDry.Launches[2] -match '/DumpConfigToFiles' -and $rDry.Launches[2] -match '-Extension "MyExt"') "launch 2 not dump-xml: $($rDry.Launches[2])"
    $dryJson = $rDry.StdOut | ConvertFrom-Json
    Assert-Equal 'dry-run' $dryJson.status 'dry-run status'
    Assert-Equal 'update' $dryJson.mode 'dry-run mode'
    Assert-Equal 2 @($dryJson.added).Count 'dry-run added count (ConfigDumpInfo + Added)'
    Assert-Equal 2 @($dryJson.modified).Count 'dry-run modified count (Configuration + Mod)'
    Assert-Equal 1 @($dryJson.removed).Count 'dry-run removed count (Obsolete)'
    Assert-Equal 1 $dryJson.unchangedCount 'dry-run unchanged count (Keep)'
    Assert-Equal 2 $dryJson.preservedCount 'dry-run preserved count (README + .gitignore)'
    Assert-Equal '<old/>' ([IO.File]::ReadAllText((Join-Path $extDir 'Catalogs\Mod.xml'), [Text.Encoding]::UTF8)) 'dry-run modified target'

    # 2) Apply updates changed/added, removes obsolete + empty Documents dir, preserves non-1C files
    $rApply = Invoke-Tool $CfeFromBin @('-InputFile', $cfeBin, '-ExtensionPath', $extDir, '-NoValidate', '-Json') $proj @{ FAKE1C_CREATE_IB = '1'; FAKE1C_DUMP_DIR = $stagedNew }
    Assert-Equal 0 $rApply.ExitCode "apply exit code (stdout: $($rApply.StdOut) stderr: $($rApply.StdErr))"
    $applyJson = $rApply.StdOut | ConvertFrom-Json
    Assert-Equal 'ok' $applyJson.status 'apply status'
    Assert-Equal '<new/>' ([IO.File]::ReadAllText((Join-Path $extDir 'Catalogs\Mod.xml'), [Text.Encoding]::UTF8)) 'Mod.xml not updated'
    Assert-Equal '<added/>' ([IO.File]::ReadAllText((Join-Path $extDir 'Catalogs\Added.xml'), [Text.Encoding]::UTF8)) 'Added.xml missing'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $extDir 'Documents\Obsolete.xml'))) 'Obsolete.xml not removed'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $extDir 'Documents'))) 'empty managed Documents dir not pruned'
    Assert-Equal '# Keep my docs' ([IO.File]::ReadAllText((Join-Path $extDir 'README.md'), [Text.Encoding]::UTF8)) 'README.md was touched'
    Assert-Equal '*.tmp' ([IO.File]::ReadAllText((Join-Path $extDir '.gitignore'), [Text.Encoding]::UTF8)) '.gitignore was touched'
}

Register-Case 'cfe-update-from-bin: guards main config, UUID/name mismatch without -Force, and rolls back on Windows lock' {
    param($Work)
    $proj = New-Project $Work @()
    $cfeBin = Join-Path $proj 'ext.cfe'
    Write-Utf8 $cfeBin 'fake-cfe-bytes'

    $mainXml = '<?xml version="1.0" encoding="UTF-8"?><MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses" version="2.20"><Configuration uuid="11111111-1111-1111-1111-111111111111"><Properties><Name>MainCfg</Name></Properties></Configuration></MetaDataObject>'
    $extXmlA = '<?xml version="1.0" encoding="UTF-8"?><MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses" version="2.20"><Configuration uuid="44444444-4444-4444-4444-444444444444"><Properties><Name>ExtA</Name><ObjectBelonging>Adopted</ObjectBelonging><ConfigurationExtensionPurpose>Customization</ConfigurationExtensionPurpose></Properties></Configuration></MetaDataObject>'
    $extXmlB = '<?xml version="1.0" encoding="UTF-8"?><MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses" version="2.20"><Configuration uuid="55555555-5555-5555-5555-555555555555"><Properties><Name>ExtA</Name><ObjectBelonging>Adopted</ObjectBelonging><ConfigurationExtensionPurpose>Customization</ConfigurationExtensionPurpose></Properties></Configuration></MetaDataObject>'

    # 1) Refuses overwriting main configuration directory BEFORE launching platform
    $mainDir = Join-Path $proj 'main_cf'
    [void][IO.Directory]::CreateDirectory($mainDir)
    Write-Utf8 (Join-Path $mainDir 'Configuration.xml') $mainXml
    $rMain = Invoke-Tool $CfeFromBin @('-InputFile', $cfeBin, '-ExtensionPath', $mainDir) $proj
    Assert-Equal 1 $rMain.ExitCode 'must refuse main configuration target'
    Assert-Equal 0 $rMain.Launches.Count 'must not launch platform for main configuration target'

    # 2) Refuses when binary unpacks as main configuration
    $stagedMain = Join-Path $Work 'staged_main'
    [void][IO.Directory]::CreateDirectory($stagedMain)
    Write-Utf8 (Join-Path $stagedMain 'Configuration.xml') $mainXml
    $newExtDir = Join-Path $proj 'new_ext'
    $rNotExt = Invoke-Tool $CfeFromBin @('-InputFile', $cfeBin, '-ExtensionPath', $newExtDir) $proj @{ FAKE1C_CREATE_IB = '1'; FAKE1C_DUMP_DIR = $stagedMain }
    Assert-Equal 1 $rNotExt.ExitCode 'must refuse non-extension binary'
    Assert-True (-not (Test-Path -LiteralPath $newExtDir)) 'target dir must not be created on non-extension refusal'

    # 3) Refuses UUID mismatch without -Force, succeeds with -Force
    $extDir = Join-Path $proj 'ext_a'
    [void][IO.Directory]::CreateDirectory((Join-Path $extDir 'Catalogs'))
    [void][IO.Directory]::CreateDirectory((Join-Path $extDir 'Documents'))
    Write-Utf8 (Join-Path $extDir 'Configuration.xml') $extXmlA
    Write-Utf8 (Join-Path $extDir 'Catalogs\AMod.xml') '<before/>'
    Write-Utf8 (Join-Path $extDir 'Documents\ZLockMe.xml') '<original/>'

    $stagedB = Join-Path $Work 'staged_b'
    [void][IO.Directory]::CreateDirectory((Join-Path $stagedB 'Catalogs'))
    [void][IO.Directory]::CreateDirectory((Join-Path $stagedB 'Documents'))
    Write-Utf8 (Join-Path $stagedB 'Configuration.xml') $extXmlB
    Write-Utf8 (Join-Path $stagedB 'Catalogs\AMod.xml') '<after/>'
    Write-Utf8 (Join-Path $stagedB 'Catalogs\NewFile.xml') '<new/>'
    Write-Utf8 (Join-Path $stagedB 'Documents\ZLockMe.xml') '<updated/>'

    $rUuid = Invoke-Tool $CfeFromBin @('-InputFile', $cfeBin, '-ExtensionPath', $extDir, '-NoValidate') $proj @{ FAKE1C_CREATE_IB = '1'; FAKE1C_DUMP_DIR = $stagedB }
    Assert-Equal 1 $rUuid.ExitCode 'must refuse UUID mismatch without -Force'
    Assert-True ($rUuid.StdOut -match 'UUID changed') "UUID guard message missing: $($rUuid.StdOut)"

    # 4) Persistent Windows write-lock (FileShare.Read lets diff read pass, then fails on copy -> triggers rollback of added + modified files + PID diagnostic)
    $lockTarget = Join-Path $extDir 'Documents\ZLockMe.xml'
    $ready = Join-Path $Work 'ready-cfe.flag'
    $lockScript = "`$fs = [System.IO.File]::Open('$($lockTarget.Replace("'", "''"))', [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read); [System.IO.File]::WriteAllText('$($ready.Replace("'", "''"))', 'ok'); Start-Sleep -Seconds 30; `$fs.Dispose()"
    $enc = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($lockScript))
    $p = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-EncodedCommand', $enc) -WindowStyle Hidden -PassThru
    try {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while (-not (Test-Path -LiteralPath $ready) -and $sw.ElapsedMilliseconds -lt 5000) { Start-Sleep -Milliseconds 30 }
        Assert-True (Test-Path -LiteralPath $ready) 'locker did not acquire lock'
        $rLock = Invoke-Tool $CfeFromBin @('-InputFile', $cfeBin, '-ExtensionPath', $extDir, '-Force', '-NoValidate') $proj @{ FAKE1C_CREATE_IB = '1'; FAKE1C_DUMP_DIR = $stagedB }
        Assert-Equal 1 $rLock.ExitCode 'locked apply must fail'
        Assert-True ($rLock.StdOut.Contains("PID $($p.Id)")) "lock error missing PID $($p.Id): $($rLock.StdOut)"
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $extDir 'Catalogs\NewFile.xml'))) 'rollback did not remove newly added file'
        Assert-Equal '<before/>' ([IO.File]::ReadAllText((Join-Path $extDir 'Catalogs\AMod.xml'), [Text.Encoding]::UTF8)) 'rollback did not restore modified AMod.xml'
        Assert-Equal $extXmlA ([IO.File]::ReadAllText((Join-Path $extDir 'Configuration.xml'), [Text.Encoding]::UTF8)) 'rollback did not restore Configuration.xml'
    } finally {
        if ($p -and -not $p.HasExited) { try { Stop-Process -Id $p.Id -Force } catch {} }
    }

    # 5) After lock released, -Force succeeds cleanly
    $rForce = Invoke-Tool $CfeFromBin @('-InputFile', $cfeBin, '-ExtensionPath', $extDir, '-Force', '-NoValidate', '-Json') $proj @{ FAKE1C_CREATE_IB = '1'; FAKE1C_DUMP_DIR = $stagedB }
    Assert-Equal 0 $rForce.ExitCode "apply with -Force failed (stdout: $($rForce.StdOut))"
    $forceJson = $rForce.StdOut | ConvertFrom-Json
    Assert-Equal '55555555-5555-5555-5555-555555555555' $forceJson.extensionUuid 'updated UUID'
    Assert-True (@($forceJson.warnings).Count -ge 1) 'UUID change warning missing'
}

Register-Case 'cfe-update-from-bin: fresh import into empty directory uses TempCfeImport slot and auto-detects Name' {
    param($Work)
    $proj = New-Project $Work @()
    $cfeBin = Join-Path $proj 'fresh.cfe'
    Write-Utf8 $cfeBin 'fake-fresh-cfe'

    $staged = Join-Path $Work 'staged_fresh'
    [void][IO.Directory]::CreateDirectory((Join-Path $staged 'Catalogs'))
    $extXml = '<?xml version="1.0" encoding="UTF-8"?><MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses" version="2.20"><Configuration uuid="66666666-6666-6666-6666-666666666666"><Properties><Name>ImportedExt</Name><ObjectBelonging>Adopted</ObjectBelonging><ConfigurationExtensionPurpose>Customization</ConfigurationExtensionPurpose><NamePrefix>Imp_</NamePrefix></Properties></Configuration></MetaDataObject>'
    Write-Utf8 (Join-Path $staged 'Configuration.xml') $extXml
    Write-Utf8 (Join-Path $staged 'ConfigDumpInfo.xml') '<ConfigDumpInfo/>'
    Write-Utf8 (Join-Path $staged 'Catalogs\Cat1.xml') '<cat/>'

    $emptyTarget = Join-Path $proj 'src_cfe\FreshNewDir'
    $run = Invoke-Tool $CfeFromBin @('-InputFile', $cfeBin, '-ExtensionPath', $emptyTarget, '-NoValidate', '-Json') $proj @{ FAKE1C_CREATE_IB = '1'; FAKE1C_DUMP_DIR = $staged }
    Assert-Equal 0 $run.ExitCode "fresh import exit code (stdout: $($run.StdOut) stderr: $($run.StdErr))"
    Assert-Equal 3 $run.Launches.Count 'expected create + load-cf + dump-xml'
    Assert-True ($run.Launches[1] -match '/LoadCfg' -and $run.Launches[1] -match '-Extension "TempCfeImport"') "load-cf slot mismatch: $($run.Launches[1])"
    Assert-True ($run.Launches[2] -match '/DumpConfigToFiles' -and $run.Launches[2] -match '-Extension "TempCfeImport"') "dump-xml slot mismatch: $($run.Launches[2])"
    $res = $run.StdOut | ConvertFrom-Json
    Assert-Equal 'ok' $res.status 'fresh import status'
    Assert-Equal 'import' $res.mode 'fresh import mode'
    Assert-Equal 'ImportedExt' $res.extensionName 'auto-detected extensionName'
    Assert-Equal '66666666-6666-6666-6666-666666666666' $res.extensionUuid 'auto-detected extensionUuid'
    Assert-Equal 3 @($res.added).Count 'added count'
    Assert-Equal 0 @($res.removed).Count 'removed count'
    Assert-True (Test-Path -LiteralPath (Join-Path $emptyTarget 'Catalogs\Cat1.xml')) 'imported file missing'
}

Register-Case 'cfe-update-from-bin: -Format Plain deletes only 1C <Kind>.<Name>.* files and preserves user root files' {
    param($Work)
    $proj = New-Project $Work @()
    $cfeBin = Join-Path $proj 'plain.cfe'
    Write-Utf8 $cfeBin 'fake-plain-cfe'

    $extUuid = '77777777-7777-7777-7777-777777777777'
    $extXml = "<?xml version=`"1.0`" encoding=`"UTF-8`"?><MetaDataObject xmlns=`"http://v8.1c.ru/8.3/MDClasses`" version=`"2.20`"><Configuration uuid=`"$extUuid`"><Properties><Name>PlainExt</Name><ObjectBelonging>Adopted</ObjectBelonging><ConfigurationExtensionPurpose>Customization</ConfigurationExtensionPurpose></Properties></Configuration></MetaDataObject>"

    $plainDir = Join-Path $proj 'plain_ext'
    [void][IO.Directory]::CreateDirectory($plainDir)
    Write-Utf8 (Join-Path $plainDir 'Configuration.xml') $extXml
    Write-Utf8 (Join-Path $plainDir 'CommonModule.OldMod.xml') '<old-mod/>'
    Write-Utf8 (Join-Path $plainDir 'CommonModule.OldMod.Module.txt') '// old bsl'
    Write-Utf8 (Join-Path $plainDir 'Configuration.ManagedApplicationModule.txt') '// old app'
    # User files and user folders (even with 1C-like names!) that MUST NOT be deleted in -Format Plain
    Write-Utf8 (Join-Path $plainDir 'notes.txt') 'keep notes'
    Write-Utf8 (Join-Path $plainDir 'report.html') '<html>keep report</html>'
    Write-Utf8 (Join-Path $plainDir 'custom.xml') '<keep-custom/>'
    Write-Utf8 (Join-Path $plainDir 'README.md') '# keep readme'
    [void][IO.Directory]::CreateDirectory((Join-Path $plainDir 'Documents'))
    [void][IO.Directory]::CreateDirectory((Join-Path $plainDir 'Reports'))
    Write-Utf8 (Join-Path $plainDir 'Documents\user-doc.txt') 'keep user doc'
    Write-Utf8 (Join-Path $plainDir 'Reports\summary.md') '# keep report'

    $stagedPlain = Join-Path $Work 'staged_plain'
    [void][IO.Directory]::CreateDirectory($stagedPlain)
    Write-Utf8 (Join-Path $stagedPlain 'Configuration.xml') $extXml
    Write-Utf8 (Join-Path $stagedPlain 'ConfigDumpInfo.xml') '<ConfigDumpInfo/>'
    Write-Utf8 (Join-Path $stagedPlain 'Catalog.KeepCat.xml') '<cat/>'
    Write-Utf8 (Join-Path $stagedPlain 'Catalog.KeepCat.ObjectModule.txt') '// cat bsl'

    $run = Invoke-Tool $CfeFromBin @('-InputFile', $cfeBin, '-ExtensionPath', $plainDir, '-Format', 'Plain', '-NoValidate', '-Json') $proj @{ FAKE1C_CREATE_IB = '1'; FAKE1C_DUMP_DIR = $stagedPlain }
    Assert-Equal 0 $run.ExitCode "plain update exit code (stdout: $($run.StdOut) stderr: $($run.StdErr))"
    Assert-True ($run.Launches[2] -match '-Format Plain') "Plain format flag missing: $($run.Launches[2])"
    $res = $run.StdOut | ConvertFrom-Json
    Assert-Equal 3 @($res.added).Count 'plain added count'
    Assert-Equal 3 @($res.removed).Count 'plain removed count (stale 1C files only)'
    Assert-Equal 6 $res.preservedCount 'plain preserved count (4 root user files + Documents/user-doc.txt + Reports/summary.md)'

    # Stale 1C Plain files deleted
    foreach ($gone in @('CommonModule.OldMod.xml', 'CommonModule.OldMod.Module.txt', 'Configuration.ManagedApplicationModule.txt')) {
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $plainDir $gone))) "stale Plain file not removed: $gone"
    }
    # User files and directories preserved verbatim
    Assert-Equal 'keep notes' ([IO.File]::ReadAllText((Join-Path $plainDir 'notes.txt'), [Text.Encoding]::UTF8)) 'notes.txt altered'
    Assert-Equal '<html>keep report</html>' ([IO.File]::ReadAllText((Join-Path $plainDir 'report.html'), [Text.Encoding]::UTF8)) 'report.html altered'
    Assert-Equal '<keep-custom/>' ([IO.File]::ReadAllText((Join-Path $plainDir 'custom.xml'), [Text.Encoding]::UTF8)) 'custom.xml altered'
    Assert-Equal '# keep readme' ([IO.File]::ReadAllText((Join-Path $plainDir 'README.md'), [Text.Encoding]::UTF8)) 'README.md altered'
    Assert-Equal 'keep user doc' ([IO.File]::ReadAllText((Join-Path $plainDir 'Documents\user-doc.txt'), [Text.Encoding]::UTF8)) 'Documents/user-doc.txt altered'
    Assert-Equal '# keep report' ([IO.File]::ReadAllText((Join-Path $plainDir 'Reports\summary.md'), [Text.Encoding]::UTF8)) 'Reports/summary.md altered'
}

Register-Case 'unlock-code: ordinary launch, empty code, every source, DSH priority, spaces and quotes' {
    param($Work)
    $proj = New-Project $Work @('INFOBASE_KIND=file', 'INFOBASE_PATH=ib')
    Write-Utf8 (Join-Path $proj 'in.dt') 'fake dt'
    Write-Utf8 (Join-Path $proj 'in.cf') 'fake cf'
    Write-Utf8 (Join-Path $proj 'in.epf') 'fake epf'
    Write-Utf8 (Join-Path $proj 'src\Configuration.xml') '<MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses" version="2.17"><Configuration uuid="00000000-0000-0000-0000-000000000001"><Properties><Name>Cfg</Name></Properties></Configuration></MetaDataObject>'
    $epfXml = Join-Path $proj 'epfsrc\MyProc.xml'
    New-Item -ItemType Directory -Path (Split-Path $epfXml -Parent) -Force | Out-Null
    Write-Utf8 $epfXml '<MetaDataObject><ExternalDataProcessor><Properties><Name>MyProc</Name></Properties></ExternalDataProcessor></MetaDataObject>'

    # 1) Ordinary launch and empty -UnlockCode / empty IB_UNLOCK_CODE omit /UC
    $rOrd = Invoke-Tool $Update @('-InfoBasePath', 'ib') $proj
    Assert-Equal 0 $rOrd.ExitCode "ordinary launch failed: $($rOrd.StdOut)"
    Assert-True (-not ($rOrd.Launches[0] -match '/UC')) "ordinary launch must omit /UC: $($rOrd.Launches[0])"

    Write-Utf8 (Join-Path $proj '.dev.env') "PLATFORM_PATH=$($script:FakeInstall)`r`nINFOBASE_KIND=file`r`nINFOBASE_PATH=ib`r`nIB_UNLOCK_CODE=`r`n"
    $rEmpty = Invoke-Tool $Update @('-InfoBasePath', 'ib', '-UnlockCode', '') $proj
    Assert-Equal 0 $rEmpty.ExitCode "empty unlock code failed: $($rEmpty.StdOut)"
    Assert-True (-not ($rEmpty.Launches[0] -match '/UC')) "empty unlock code must omit /UC: $($rEmpty.Launches[0])"

    # 2) Explicit -UnlockCode with spaces and quotes across db-* / epf-* / db-fetch / db-run
    $qCode = 'code "quoted" 42'
    $qExpected = '/UC"code ""quoted"" 42"'
    $rUpd = Invoke-Tool $Update @('-InfoBasePath', 'ib', '-UnlockCode', $qCode) $proj
    Assert-Equal 0 $rUpd.ExitCode "db-update -UnlockCode failed: $($rUpd.StdOut)"
    Assert-Equal 1 ([regex]::Matches($rUpd.Launches[0], '/UC').Count) "single /UC expected: $($rUpd.Launches[0])"
    Assert-True ($rUpd.Launches[0].Contains($qExpected)) "quoted /UC mismatch: $($rUpd.Launches[0])"
    Assert-True (-not $rUpd.StdOut.Contains('quoted')) "secret leaked in db-update stdout: $($rUpd.StdOut)"

    $rDumpCf = Invoke-Tool $DumpCf @('-InfoBasePath', 'ib', '-OutputFile', 'out.cf', '-UnlockCode', $qCode) $proj @{ FAKE1C_CREATE_OUT = '1' }
    Assert-Equal 0 $rDumpCf.ExitCode "db-dump-cf -UnlockCode failed: $($rDumpCf.StdOut)"
    Assert-True ($rDumpCf.Launches[0].Contains($qExpected)) "db-dump-cf /UC mismatch"
    Assert-True (-not $rDumpCf.StdOut.Contains('quoted')) "db-dump-cf leaked secret"

    $rLoadCf = Invoke-Tool $LoadCf @('-InfoBasePath', 'ib', '-InputFile', 'in.cf', '-UnlockCode', $qCode) $proj
    Assert-Equal 0 $rLoadCf.ExitCode "db-load-cf -UnlockCode failed: $($rLoadCf.StdOut)"
    Assert-True ($rLoadCf.Launches[0].Contains($qExpected)) "db-load-cf /UC mismatch"

    $rDumpDt = Invoke-Tool $DumpDt @('-InfoBasePath', 'ib', '-OutputFile', 'out.dt', '-UnlockCode', $qCode) $proj @{ FAKE1C_CREATE_OUT = '1' }
    Assert-Equal 0 $rDumpDt.ExitCode "db-dump-dt -UnlockCode failed: $($rDumpDt.StdOut)"
    Assert-True ($rDumpDt.Launches[0].Contains($qExpected)) "db-dump-dt /UC mismatch"

    $rEpfDump = Invoke-Tool $EpfDump @('-InfoBasePath', 'ib', '-InputFile', 'in.epf', '-OutputDir', 'epfdump', '-UnlockCode', $qCode) $proj @{ FAKE1C_CREATE_OUT = '1' }
    Assert-Equal 0 $rEpfDump.ExitCode "epf-dump -UnlockCode failed: $($rEpfDump.StdOut)"
    Assert-True ($rEpfDump.Launches[0].Contains($qExpected)) "epf-dump /UC mismatch"
    Assert-True (-not $rEpfDump.StdOut.Contains('quoted')) "epf-dump leaked secret"

    $rCfe = Invoke-Tool $CfeAdmin @('-Command', 'list', '-InfoBasePath', 'ib', '-UnlockCode', $qCode) $proj
    Assert-Equal 0 $rCfe.ExitCode "db-cfe-admin -UnlockCode failed: $($rCfe.StdOut)"
    Assert-True ($rCfe.Launches[0].Contains($qExpected)) "db-cfe-admin /UC mismatch"
    Assert-True (-not $rCfe.StdOut.Contains('quoted')) "db-cfe-admin leaked secret"

    $rRun = Invoke-Tool (Join-Path $DbOps 'db-run.ps1') @('-InfoBasePath', 'ib', '-UnlockCode', $qCode) $proj @{ FAKE1C_SLEEP_MS = '2200' }
    Assert-Equal 0 $rRun.ExitCode "db-run -UnlockCode failed: $($rRun.StdOut)"
    Assert-True ($rRun.Launches[0].Contains('ENTERPRISE') -and $rRun.Launches[0].Contains($qExpected)) "db-run /UC mismatch: $($rRun.Launches[0])"
    Assert-True (-not $rRun.StdOut.Contains('quoted')) "db-run leaked secret: $($rRun.StdOut)"

    # 3) Matching .dev.env IB_UNLOCK_CODE (incl. spaces/quotes and db-load-dt + db-fetch JSON)
    $envCode = 'env "secret" 77'
    Write-Utf8 (Join-Path $proj '.dev.env') "PLATFORM_PATH=$($script:FakeInstall)`r`nINFOBASE_KIND=file`r`nINFOBASE_PATH=ib`r`nIB_UNLOCK_CODE='$envCode'`r`n"
    $rDtEnv = Invoke-Tool $LoadDt @('-InfoBasePath', 'ib', '-InputFile', 'in.dt') $proj
    Assert-Equal 0 $rDtEnv.ExitCode "db-load-dt IB_UNLOCK_CODE failed: $($rDtEnv.StdOut)"
    Assert-True ($rDtEnv.Launches[0].Contains('/UC"env ""secret"" 77"')) "db-load-dt did not read IB_UNLOCK_CODE: $($rDtEnv.Launches[0])"
    Assert-True (-not $rDtEnv.StdOut.Contains('secret')) "db-load-dt leaked IB_UNLOCK_CODE"

    $rFetch = Invoke-Tool $DbFetch @('-Json') $proj @{ FAKE1C_DUMP_DIR = (Join-Path $proj 'src') }
    Assert-Equal 0 $rFetch.ExitCode "db-fetch IB_UNLOCK_CODE failed: $($rFetch.StdOut) $($rFetch.StdErr)"
    Assert-True ($rFetch.Launches[0].Contains('/UC"env ""secret"" 77"')) "db-fetch did not forward IB_UNLOCK_CODE: $($rFetch.Launches[0])"
    Assert-True (-not $rFetch.StdOut.Contains('secret')) "db-fetch JSON stdout leaked secret: $($rFetch.StdOut)"
    $metaText = [IO.File]::ReadAllText((Join-Path $proj '.build\snapshot-meta.json'), [Text.Encoding]::UTF8)
    Assert-True (-not $metaText.Contains('secret') -and -not $metaText.Contains('unlockCode')) "snapshot-meta.json leaked secret"

    # 4) DSH priority: explicit -UnlockCode overrides matching .dev.env IB_UNLOCK_CODE
    $rPrio = Invoke-Tool $DumpXml @('-InfoBasePath', 'ib', '-ConfigDir', 'dump_prio', '-Mode', 'Full', '-UnlockCode', 'CliWins99') $proj @{ FAKE1C_DUMP_SAMPLE = 'Configuration.xml' }
    Assert-Equal 0 $rPrio.ExitCode "priority override failed: $($rPrio.StdOut)"
    Assert-Equal 1 ([regex]::Matches($rPrio.Launches[0], '/UC').Count) "priority override emitted duplicate /UC: $($rPrio.Launches[0])"
    Assert-True ($rPrio.Launches[0].Contains('/UC"CliWins99"')) "explicit -UnlockCode must override IB_UNLOCK_CODE: $($rPrio.Launches[0])"
    Assert-True (-not $rPrio.StdOut.Contains('CliWins99') -and -not $rPrio.StdOut.Contains('secret')) "priority override leaked secret"

    # 5) Single /UC via -AdditionalV8Arguments and via PLATFORM_ARGS (no false refusal!)
    Write-Utf8 (Join-Path $proj '.dev.env') "PLATFORM_PATH=$($script:FakeInstall)`r`nINFOBASE_KIND=file`r`nINFOBASE_PATH=ib`r`n"
    $rExtraGlued = Invoke-Tool $Update @('-InfoBasePath', 'ib', '-AdditionalV8Arguments', '/UC"arg ""q"" 1"') $proj
    Assert-Equal 0 $rExtraGlued.ExitCode "single /UC in -AdditionalV8Arguments failed: $($rExtraGlued.StdOut)"
    Assert-Equal 1 ([regex]::Matches($rExtraGlued.Launches[0], '/UC').Count) "expected 1 /UC: $($rExtraGlued.Launches[0])"
    Assert-True ($rExtraGlued.Launches[0].Contains('/UC"arg ""q"" 1"')) "extra arg /UC mismatch: $($rExtraGlued.Launches[0])"

    $rExtraSep = Invoke-Tool $Update @('-InfoBasePath', 'ib', '-AdditionalV8Arguments', '/UC my space code') $proj
    Assert-Equal 0 $rExtraSep.ExitCode "space-separated /UC in -AdditionalV8Arguments failed: $($rExtraSep.StdOut)"
    Assert-True ($rExtraSep.Launches[0].Contains('/UC"my space code"')) "space /UC mismatch: $($rExtraSep.Launches[0])"

    Write-Utf8 (Join-Path $proj '.dev.env') "PLATFORM_PATH=$($script:FakeInstall)`r`nINFOBASE_KIND=file`r`nINFOBASE_PATH=ib`r`nPLATFORM_ARGS=/UseHwLicenses+,/UC`"plat code 5`"`r`n"
    $rPlat = Invoke-Tool $DumpXml @('-InfoBasePath', 'ib', '-ConfigDir', 'dump_plat', '-Mode', 'Full') $proj @{ FAKE1C_DUMP_SAMPLE = 'Configuration.xml' }
    Assert-Equal 0 $rPlat.ExitCode "single /UC in PLATFORM_ARGS failed: $($rPlat.StdOut)"
    Assert-Equal 1 ([regex]::Matches($rPlat.Launches[0], '/UC').Count) "expected 1 /UC from PLATFORM_ARGS: $($rPlat.Launches[0])"
    Assert-True ($rPlat.Launches[0].Contains('/UC"plat code 5"') -and $rPlat.Launches[0].Contains('/UseHwLicenses+')) "PLATFORM_ARGS /UC + flag mismatch: $($rPlat.Launches[0])"
    Assert-True (-not $rPlat.StdOut.Contains('plat code 5')) "PLATFORM_ARGS secret leaked"
}

Register-Case 'unlock-code: matching sources, conflicts, missing value, duplicates and log redaction' {
    param($Work)
    $proj = New-Project $Work @('INFOBASE_KIND=file', 'INFOBASE_PATH=ib', 'IB_UNLOCK_CODE=SameSecret88', 'PLATFORM_ARGS=/UC"SameSecret88"')

    # 1) Matching IB_UNLOCK_CODE + PLATFORM_ARGS -> OK, single /UC
    $rMatch1 = Invoke-Tool $Update @('-InfoBasePath', 'ib') $proj
    Assert-Equal 0 $rMatch1.ExitCode "matching IB_UNLOCK_CODE + PLATFORM_ARGS failed: $($rMatch1.StdOut)"
    Assert-Equal 1 ([regex]::Matches($rMatch1.Launches[0], '/UC').Count) "matching sources emitted 2 /UC"
    Assert-True ($rMatch1.Launches[0].Contains('/UC"SameSecret88"')) "matching value mismatch"

    # 2) Matching -UnlockCode + -AdditionalV8Arguments -> OK, single /UC
    Write-Utf8 (Join-Path $proj '.dev.env') "PLATFORM_PATH=$($script:FakeInstall)`r`nINFOBASE_KIND=file`r`nINFOBASE_PATH=ib`r`n"
    $rMatch2 = Invoke-Tool $Update @('-InfoBasePath', 'ib', '-UnlockCode', 'SameCli77', '-AdditionalV8Arguments', '/UC"SameCli77"') $proj
    Assert-Equal 0 $rMatch2.ExitCode "matching -UnlockCode + extra /UC failed: $($rMatch2.StdOut)"
    Assert-Equal 1 ([regex]::Matches($rMatch2.Launches[0], '/UC').Count) "matching CLI emitted 2 /UC"

    # 3) Conflicts rejected with -UnlockCode hint and ZERO secret echo
    $rConf1 = Invoke-Tool $Update @('-InfoBasePath', 'ib', '-UnlockCode', 'CliSecretAAA', '-AdditionalV8Arguments', '/UC"ExtraSecretBBB"') $proj
    Assert-Equal 1 $rConf1.ExitCode 'CLI conflict must exit 1'
    Assert-Equal 0 $rConf1.Launches.Count 'CLI conflict must not launch 1C'
    Assert-True ($rConf1.StdOut.Contains('-UnlockCode')) "conflict must hint -UnlockCode: $($rConf1.StdOut)"
    Assert-True (-not $rConf1.StdOut.Contains('CliSecretAAA') -and -not $rConf1.StdOut.Contains('ExtraSecretBBB')) "conflict leaked secrets: $($rConf1.StdOut)"

    Write-Utf8 (Join-Path $proj '.dev.env') "PLATFORM_PATH=$($script:FakeInstall)`r`nINFOBASE_KIND=file`r`nINFOBASE_PATH=ib`r`nIB_UNLOCK_CODE=EnvSecretCCC`r`nPLATFORM_ARGS=/UC`"PlatSecretDDD`"`r`n"
    $rConf2 = Invoke-Tool $Update @('-InfoBasePath', 'ib') $proj
    Assert-Equal 1 $rConf2.ExitCode 'env vs PLATFORM_ARGS conflict must exit 1'
    Assert-Equal 0 $rConf2.Launches.Count 'env conflict must not launch 1C'
    Assert-True ($rConf2.StdOut.Contains('-UnlockCode')) "env conflict must hint -UnlockCode: $($rConf2.StdOut)"
    Assert-True (-not $rConf2.StdOut.Contains('EnvSecretCCC') -and -not $rConf2.StdOut.Contains('PlatSecretDDD')) "env conflict leaked secrets: $($rConf2.StdOut)"

    Write-Utf8 (Join-Path $proj '.dev.env') "PLATFORM_PATH=$($script:FakeInstall)`r`nINFOBASE_KIND=file`r`nINFOBASE_PATH=ib`r`nIB_UNLOCK_CODE=EnvSecretCCC`r`n"
    $rConf3 = Invoke-Tool $Update @('-InfoBasePath', 'ib', '-AdditionalV8Arguments', '/UC"ExtraSecretEEE"') $proj
    Assert-Equal 1 $rConf3.ExitCode 'env vs extra arg conflict must exit 1'
    Assert-Equal 0 $rConf3.Launches.Count 'env vs extra conflict must not launch 1C'
    Assert-True ($rConf3.StdOut.Contains('-UnlockCode')) "env vs extra conflict must hint -UnlockCode: $($rConf3.StdOut)"
    Assert-True (-not $rConf3.StdOut.Contains('EnvSecretCCC') -and -not $rConf3.StdOut.Contains('ExtraSecretEEE')) "env vs extra conflict leaked secrets"

    # 4) Missing /UC value and duplicate /UC in extra args -> exit 1, hint -UnlockCode, no raw arg echo
    Write-Utf8 (Join-Path $proj '.dev.env') "PLATFORM_PATH=$($script:FakeInstall)`r`nINFOBASE_KIND=file`r`nINFOBASE_PATH=ib`r`n"
    foreach ($badArg in @('/UC', '/UC""', '/UC,/ClearCache', '/UCDupAlpha,/UCDupBeta', '/UCDupAlpha,/UCDupAlpha')) {
        $rBad = Invoke-Tool $Update @('-InfoBasePath', 'ib', '-AdditionalV8Arguments', $badArg) $proj
        Assert-Equal 1 $rBad.ExitCode "bad extra arg '$badArg' must exit 1"
        Assert-Equal 0 $rBad.Launches.Count "bad extra arg '$badArg' must not launch 1C"
        Assert-True ($rBad.StdOut.Contains('-UnlockCode')) "bad extra arg '$badArg' must hint -UnlockCode: $($rBad.StdOut)"
        Assert-True (-not $rBad.StdOut.Contains('DupAlpha') -and -not $rBad.StdOut.Contains('DupBeta')) "bad extra arg leaked value: $($rBad.StdOut)"
    }

    # 5) Redaction in /Out log and platform stdout
    $outSample = Join-Path $Work 'echo_secret.log'
    Write-Utf8 $outSample 'Connection refused for /UC"LogSecretXYZ" (raw LogSecretXYZ) and /P"PwdSecretXYZ"'
    $rLog = Invoke-Tool $LoadDt @('-InfoBasePath', 'ib', '-InputFile', (Join-Path $Work 'echo_secret.log'), '-Password', 'PwdSecretXYZ', '-UnlockCode', 'LogSecretXYZ') $proj @{ FAKE1C_OUT = $outSample; FAKE1C_STDOUT = 'stdout leaked LogSecretXYZ /UCLogSecretXYZ' }
    Assert-Equal 0 $rLog.ExitCode "log redaction run failed: $($rLog.StdOut)"
    Assert-True (-not $rLog.StdOut.Contains('LogSecretXYZ') -and -not $rLog.StdOut.Contains('PwdSecretXYZ')) "secret leaked in log/stdout output: $($rLog.StdOut)"
}

Register-Case 'unlock-code: two-base isolation, non-IB paths, ibcmd + ApplyCheck, and epf-build stub separation' {
    param($Work)
    # Two file projects: projA (ibA -> SecretBaseA) and projB (ibB -> SecretBaseB), plus unbound external ibC
    $projA = Join-Path $Work 'projA'
    $projB = Join-Path $Work 'projB'
    $ibA = Join-Path $projA 'ibA'
    $ibB = Join-Path $projB 'ibB'
    $ibC = Join-Path $Work 'external_ibC'
    foreach ($d in @($ibA, $ibB, $ibC)) {
        New-Item -ItemType Directory -Path $d -Force | Out-Null
        Write-Utf8 (Join-Path $d '1Cv8.1CD') 'fake'
    }
    Write-Utf8 (Join-Path $projA '.dev.env') "PLATFORM_PATH=$($script:FakeInstall)`r`nINFOBASE_KIND=file`r`nINFOBASE_PATH=ibA`r`nIB_UNLOCK_CODE=SecretBaseA`r`nPLATFORM_ARGS=/UC`"SecretBaseA`"`r`n"
    Write-Utf8 (Join-Path $projB '.dev.env') "PLATFORM_PATH=$($script:FakeInstall)`r`nINFOBASE_KIND=file`r`nINFOBASE_PATH=ibB`r`nIB_UNLOCK_CODE=SecretBaseB`r`n"

    # From projA targeting ibA -> gets SecretBaseA
    $rA = Invoke-Tool $Update @('-InfoBasePath', $ibA) $projA
    Assert-Equal 0 $rA.ExitCode "ibA failed: $($rA.StdOut)"
    Assert-True ($rA.Launches[0].Contains('/UC"SecretBaseA"')) "ibA missing SecretBaseA: $($rA.Launches[0])"

    # From projA targeting external ibC (no .dev.env) -> MUST NOT get SecretBaseA
    $rC = Invoke-Tool $Update @('-InfoBasePath', $ibC) $projA
    Assert-Equal 0 $rC.ExitCode "ibC failed: $($rC.StdOut)"
    Assert-True (-not ($rC.Launches[0] -match '/UC')) "Base A secret leaked into Base C: $($rC.Launches[0])"

    # From projA targeting projB\ibB -> MUST get SecretBaseB from ibB's own .dev.env, NEVER SecretBaseA
    $rB = Invoke-Tool $Update @('-InfoBasePath', $ibB) $projA
    Assert-Equal 0 $rB.ExitCode "ibB from projA failed: $($rB.StdOut)"
    Assert-True ($rB.Launches[0].Contains('/UC"SecretBaseB"') -and -not $rB.Launches[0].Contains('SecretBaseA')) "two-base mixing detected: $($rB.Launches[0])"

    # Server two-base isolation
    $projSrv = Join-Path $Work 'projSrv'
    New-Item -ItemType Directory -Path $projSrv -Force | Out-Null
    Write-Utf8 (Join-Path $projSrv '.dev.env') "PLATFORM_PATH=$($script:FakeInstall)`r`nINFOBASE_KIND=server`r`nINFOBASE_PATH=Srvr=`"srv1c`";Ref=`"BaseOne`";`r`nIB_UNLOCK_CODE=SecretSrvOne`r`n"
    $rS1 = Invoke-Tool $Update @('-InfoBaseServer', 'srv1c', '-InfoBaseRef', 'BaseOne') $projSrv
    Assert-Equal 0 $rS1.ExitCode "server BaseOne failed: $($rS1.StdOut)"
    Assert-True ($rS1.Launches[0].Contains('/UC"SecretSrvOne"')) "server BaseOne missing /UC: $($rS1.Launches[0])"
    $rS2 = Invoke-Tool $Update @('-InfoBaseServer', 'srv1c', '-InfoBaseRef', 'BaseTwo') $projSrv
    Assert-Equal 0 $rS2.ExitCode "server BaseTwo failed: $($rS2.StdOut)"
    Assert-True (-not ($rS2.Launches[0] -match '/UC')) "server BaseOne secret leaked into BaseTwo: $($rS2.Launches[0])"

    # db-create with PLATFORM_ARGS=/UC -> succeeds without passing /UC to CREATEINFOBASE
    $newIb = Join-Path $Work 'created_ib'
    $rCreate = Invoke-Tool $Create @('-InfoBasePath', $newIb) $projA @{ FAKE1C_CREATE_IB = '1' }
    Assert-Equal 0 $rCreate.ExitCode "db-create with PLATFORM_ARGS /UC failed: $($rCreate.StdOut)"
    Assert-True (-not ($rCreate.Launches[0] -match '/UC')) "CREATEINFOBASE must not receive /UC: $($rCreate.Launches[0])"

    # ibcmd does NOT receive /UC, while neighbor 1cv8 ApplyCheck DOES receive /UC
    $ibcmd = Join-Path $script:FakeInstall 'bin\ibcmd.exe'
    Copy-Item -LiteralPath (Join-Path $script:FakeInstall 'bin\1cv8.exe') -Destination $ibcmd -Force
    New-Item -ItemType Directory -Path (Join-Path $projA 'extsrc\CommonModules') -Force | Out-Null
    Write-Utf8 (Join-Path $projA 'extsrc\Configuration.xml') '<MetaDataObject><Configuration/></MetaDataObject>'
    $rIbcmd = Invoke-Tool $LoadXml @('-V8Path', $ibcmd, '-InfoBasePath', $ibA, '-ConfigDir', 'extsrc', '-Mode', 'Full', '-Extension', 'MyExt', '-ApplyCheck') $projA
    Assert-Equal 0 $rIbcmd.ExitCode "ibcmd + ApplyCheck failed: $($rIbcmd.StdOut)"
    Assert-Equal 2 $rIbcmd.Launches.Count "expected ibcmd + 1cv8 ApplyCheck launches: $($rIbcmd.Launches -join ' || ')"
    Assert-True (-not ($rIbcmd.Launches[0] -match '/UC')) "ibcmd must not receive /UC: $($rIbcmd.Launches[0])"
    Assert-True ($rIbcmd.Launches[1].Contains('/CheckCanApplyConfigurationExtensions') -and $rIbcmd.Launches[1].Contains('/UC"SecretBaseA"')) "ApplyCheck 1cv8 missing /UC: $($rIbcmd.Launches[1])"

    # epf-build with external IB + source check: stub-db-create & /CheckConfig get NO /UC, final target IB build gets /UC ONCE
    $epfDir = Join-Path $projA 'epfsrc'
    New-Item -ItemType Directory -Path $epfDir -Force | Out-Null
    $epfXml = Join-Path $epfDir 'TestProc.xml'
    Write-Utf8 $epfXml '<MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses" version="2.17"><ExternalDataProcessor uuid="00000000-0000-0000-0000-000000000002"><Properties><Name>TestProc</Name></Properties></ExternalDataProcessor></MetaDataObject>'
    $epfOut = Join-Path $Work 'TestProc.epf'
    $rEpfExt = Invoke-Tool $EpfBuild @('-InfoBasePath', $ibA, '-SourceFile', $epfXml, '-OutputFile', $epfOut, '-Checks', 'modules') $projA @{ FAKE1C_CREATE_OUT = '1' }
    Assert-Equal 0 $rEpfExt.ExitCode "epf-build external IB failed: $($rEpfExt.StdOut)"
    $stubLaunches = @($rEpfExt.Launches | Where-Object { $_ -notmatch '/LoadExternalDataProcessorOrReportFromFiles' })
    $buildLaunches = @($rEpfExt.Launches | Where-Object { $_ -match '/LoadExternalDataProcessorOrReportFromFiles' })
    Assert-True ($stubLaunches.Count -ge 2) "expected stub + check launches"
    foreach ($sl in $stubLaunches) {
        Assert-True (-not ($sl -match '/UC')) "stub/check launch must not receive target IB /UC: $sl"
    }
    Assert-Equal 1 $buildLaunches.Count 'expected 1 external build launch'
    Assert-Equal 1 ([regex]::Matches($buildLaunches[0], '/UC').Count) "expected 1 /UC on target build: $($buildLaunches[0])"
    Assert-True ($buildLaunches[0].Contains('/UC"SecretBaseA"')) "target epf-build missing /UC: $($buildLaunches[0])"

    # epf-build WITHOUT external IB (auto temp stub): succeeds and NEVER passes /UC
    $epfOut2 = Join-Path $Work 'TestProcStub.epf'
    $rEpfStub = Invoke-Tool $EpfBuild @('-SourceFile', $epfXml, '-OutputFile', $epfOut2, '-Checks', 'off') $projA @{ FAKE1C_CREATE_OUT = '1' }
    Assert-Equal 0 $rEpfStub.ExitCode "epf-build auto-stub failed: $($rEpfStub.StdOut)"
    foreach ($l in $rEpfStub.Launches) {
        Assert-True (-not ($l -match '/UC')) "auto-stub epf-build must never pass /UC: $l"
    }
}

Register-Case 'unlock-code: ibcmd reads cwd PLATFORM_ARGS for ApplyCheck and conflicts, and DevEnv resolves relative paths via StartDir/Push-Location' {
    param($Work)
    $ibcmd = Join-Path $script:FakeInstall 'bin\ibcmd.exe'
    Copy-Item -LiteralPath (Join-Path $script:FakeInstall 'bin\1cv8.exe') -Destination $ibcmd -Force

    # 1) ibcmd + -ApplyCheck from cwd when .dev.env defines ONLY PLATFORM_ARGS=/UC (no IB_UNLOCK_CODE)
    $projPlat = Join-Path $Work 'ibcmd_plat_only'
    $ibPlat = Join-Path $projPlat 'ib'
    New-Item -ItemType Directory -Path $ibPlat -Force | Out-Null
    Write-Utf8 (Join-Path $ibPlat '1Cv8.1CD') 'fake'
    New-Item -ItemType Directory -Path (Join-Path $projPlat 'extsrc') -Force | Out-Null
    Write-Utf8 (Join-Path $projPlat 'extsrc\Configuration.xml') '<MetaDataObject><Configuration/></MetaDataObject>'
    Write-Utf8 (Join-Path $projPlat '.dev.env') "PLATFORM_PATH=$($script:FakeInstall)`r`nINFOBASE_KIND=file`r`nINFOBASE_PATH=ib`r`nPLATFORM_ARGS=/UC`"OnlyPlatSecret91`"`r`n"

    $rPlat = Invoke-Tool $LoadXml @('-V8Path', $ibcmd, '-InfoBasePath', 'ib', '-ConfigDir', 'extsrc', '-Mode', 'Full', '-Extension', 'MyExt', '-ApplyCheck') $projPlat
    Assert-Equal 0 $rPlat.ExitCode "ibcmd + ApplyCheck with PLATFORM_ARGS only failed: $($rPlat.StdOut)"
    Assert-Equal 2 $rPlat.Launches.Count "expected ibcmd + 1cv8 ApplyCheck launches: $($rPlat.Launches -join ' || ')"
    Assert-True (-not ($rPlat.Launches[0] -match '/UC')) "ibcmd must not receive /UC: $($rPlat.Launches[0])"
    Assert-True ($rPlat.Launches[1].Contains('/CheckCanApplyConfigurationExtensions') -and $rPlat.Launches[1].Contains('/UC"OnlyPlatSecret91"')) "ApplyCheck missed PLATFORM_ARGS /UC: $($rPlat.Launches[1])"
    Assert-True (-not $rPlat.StdOut.Contains('OnlyPlatSecret91')) "PLATFORM_ARGS secret leaked in stdout: $($rPlat.StdOut)"

    # 2) ibcmd + -ApplyCheck from cwd when .dev.env has conflicting IB_UNLOCK_CODE and PLATFORM_ARGS /UC -> fail closed before launch
    Write-Utf8 (Join-Path $projPlat '.dev.env') "PLATFORM_PATH=$($script:FakeInstall)`r`nINFOBASE_KIND=file`r`nINFOBASE_PATH=ib`r`nIB_UNLOCK_CODE=IbcmdEnvA`r`nPLATFORM_ARGS=/UC`"IbcmdPlatB`"`r`n"
    $rConf = Invoke-Tool $LoadXml @('-V8Path', $ibcmd, '-InfoBasePath', 'ib', '-ConfigDir', 'extsrc', '-Mode', 'Full', '-Extension', 'MyExt', '-ApplyCheck') $projPlat
    Assert-Equal 1 $rConf.ExitCode "ibcmd conflict between IB_UNLOCK_CODE and PLATFORM_ARGS must exit 1 (stdout: $($rConf.StdOut))"
    Assert-Equal 0 $rConf.Launches.Count "ibcmd conflict must not launch ibcmd or 1cv8"
    Assert-True ($rConf.StdOut.Contains('-UnlockCode')) "ibcmd conflict must hint -UnlockCode: $($rConf.StdOut)"
    Assert-True (-not $rConf.StdOut.Contains('IbcmdEnvA') -and -not $rConf.StdOut.Contains('IbcmdPlatB')) "ibcmd conflict leaked secrets: $($rConf.StdOut)"

    # 3) Neighboring case: ibcmd + -ApplyCheck with unbound .dev.env (no INFOBASE_PATH) + PLATFORM_ARGS=/UC
    Write-Utf8 (Join-Path $projPlat '.dev.env') "PLATFORM_PATH=$($script:FakeInstall)`r`nPLATFORM_ARGS=/UC`"UnboundPlat88`"`r`n"
    $rUnb = Invoke-Tool $LoadXml @('-V8Path', $ibcmd, '-InfoBasePath', 'ib', '-ConfigDir', 'extsrc', '-Mode', 'Full', '-Extension', 'MyExt', '-ApplyCheck') $projPlat
    Assert-Equal 0 $rUnb.ExitCode "ibcmd unbound PLATFORM_ARGS failed: $($rUnb.StdOut)"
    Assert-Equal 2 $rUnb.Launches.Count 'expected ibcmd + 1cv8 ApplyCheck launches for unbound .dev.env'
    Assert-True (-not ($rUnb.Launches[0] -match '/UC')) 'ibcmd must not receive /UC'
    Assert-True ($rUnb.Launches[1].Contains('/UC"UnboundPlat88"')) "ApplyCheck missed unbound PLATFORM_ARGS /UC: $($rUnb.Launches[1])"

    # 4) Neighboring case: ibcmd + -ApplyCheck from projPlat (mismatch) against external ibOther must NOT inherit projPlat's /UC
    Write-Utf8 (Join-Path $projPlat '.dev.env') "PLATFORM_PATH=$($script:FakeInstall)`r`nINFOBASE_KIND=file`r`nINFOBASE_PATH=ib`r`nIB_UNLOCK_CODE=ProjASecret`r`nPLATFORM_ARGS=/UC`"ProjASecret`"`r`n"
    $ibOther = Join-Path $Work 'ibcmd_other_ib'
    New-Item -ItemType Directory -Path $ibOther -Force | Out-Null
    Write-Utf8 (Join-Path $ibOther '1Cv8.1CD') 'fake'
    $rMis = Invoke-Tool $LoadXml @('-V8Path', $ibcmd, '-InfoBasePath', $ibOther, '-ConfigDir', 'extsrc', '-Mode', 'Full', '-Extension', 'MyExt', '-ApplyCheck') $projPlat
    Assert-Equal 0 $rMis.ExitCode "ibcmd mismatch external IB failed: $($rMis.StdOut)"
    Assert-Equal 2 $rMis.Launches.Count 'expected ibcmd + 1cv8 ApplyCheck launches for external IB'
    Assert-True (-not ($rMis.Launches[0] -match '/UC') -and -not ($rMis.Launches[1] -match '/UC')) "mismatched projA secret leaked into external IB: $($rMis.Launches -join ' || ')"

    # 5) Direct DevEnv.ps1 probe: Push-Location (differs from [Environment]::CurrentDirectory) + relative InfoBasePath + StartDir
    $devEnvPath = Join-Path $ToolsDir '_common\DevEnv.ps1'
    $relA = Join-Path $Work 'rel_projA'
    $relB = Join-Path $Work 'rel_projB'
    New-Item -ItemType Directory -Path (Join-Path $relA 'ib') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $relB 'ibB') -Force | Out-Null
    Write-Utf8 (Join-Path $relA '.dev.env') "INFOBASE_KIND=file`r`nINFOBASE_PATH=ib`r`nIB_UNLOCK_CODE=RelSecretA`r`n"
    Write-Utf8 (Join-Path $relB '.dev.env') "INFOBASE_KIND=file`r`nINFOBASE_PATH=ibB`r`nIB_UNLOCK_CODE=RelSecretB`r`n"

    . $devEnvPath
    # Without Push-Location (process cwd != relA): explicit -StartDir must resolve relative 'ib' cleanly
    $bOut = Find-1CDevEnvForInfoBase -InfoBasePath 'ib' -StartDir $relA
    Assert-Equal 'match' $bOut.State "Find-1CDevEnvForInfoBase with -StartDir and relative 'ib' gave $($bOut.State)"
    $mOut = Test-1CDevEnvInfoBaseMatch -EnvFile (Join-Path $relA '.dev.env') -InfoBasePath 'ib' -StartDir $relA
    Assert-Equal 'match' $mOut "Test-1CDevEnvInfoBaseMatch with -StartDir and relative 'ib' gave $mOut"
    $uOut = Resolve-1CUnlockCode -InfoBasePath 'ib' -StartDir $relA -OpensExistingInfobase
    Assert-Equal '' $uOut.Error "Resolve-1CUnlockCode -StartDir error: $($uOut.Error)"
    Assert-Equal 'RelSecretA' $uOut.Value 'Resolve-1CUnlockCode -StartDir value'

    # With Push-Location (PowerShell ProviderPath != [Environment]::CurrentDirectory): relative 'ib' and '..\rel_projB\ibB'
    Push-Location -LiteralPath $relA
    try {
        $bPush = Find-1CDevEnvForInfoBase -InfoBasePath 'ib'
        Assert-Equal 'match' $bPush.State "Find-1CDevEnvForInfoBase under Push-Location gave $($bPush.State)"
        $mPush = Test-1CDevEnvInfoBaseMatch -EnvFile (Join-Path $relA '.dev.env') -InfoBasePath 'ib'
        Assert-Equal 'match' $mPush "Test-1CDevEnvInfoBaseMatch under Push-Location gave $mPush"
        $uPush = Resolve-1CUnlockCode -InfoBasePath 'ib' -OpensExistingInfobase
        Assert-Equal 'RelSecretA' $uPush.Value 'Resolve-1CUnlockCode under Push-Location value'

        $uSibling = Resolve-1CUnlockCode -InfoBasePath '..\rel_projB\ibB' -OpensExistingInfobase
        Assert-Equal '' $uSibling.Error "sibling relative IB error: $($uSibling.Error)"
        Assert-Equal 'RelSecretB' $uSibling.Value 'relative sibling IB must resolve Base B secret, not Base A'

        # Conflict inside relA detected even when caller did not pre-parse PLATFORM_ARGS
        Write-Utf8 (Join-Path $relA '.dev.env') "INFOBASE_KIND=file`r`nINFOBASE_PATH=ib`r`nIB_UNLOCK_CODE=DirectEnvX`r`nPLATFORM_ARGS=/UC`"DirectPlatY`"`r`n"
        $uDirectConf = Resolve-1CUnlockCode -InfoBasePath 'ib' -StartDir $relA -OpensExistingInfobase
        Assert-True ($uDirectConf.Error -match '-UnlockCode') "direct Resolve-1CUnlockCode conflict not detected: $($uDirectConf.Error)"
        Assert-True (-not $uDirectConf.Error.Contains('DirectEnvX') -and -not $uDirectConf.Error.Contains('DirectPlatY')) 'direct conflict leaked secrets'
    } finally {
        Pop-Location
    }
}

# ---------------------------------------------------------------- run

$root = Join-Path ([System.IO.Path]::GetTempPath()) ("1c-rules-dbregr-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $root -Force | Out-Null
Write-Host "Work dir: $root" -ForegroundColor DarkGray
$script:FakeInstall = New-FakePlatform $root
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
