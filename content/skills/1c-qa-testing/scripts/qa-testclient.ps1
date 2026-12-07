<#
.SYNOPSIS
  Start, capture and stop a 1C test client (/TestClient) for QA MCP in native mode.

.DESCRIPTION
  Shipped with the QA MCP rule qa-mcp-ui-testing. The agent runs it on the Windows
  machine of the test client; QA MCP itself never touches Windows.

    start   - start 1cv8c.exe /TestClient on -Port, visible or on a hidden desktop
              (-Hidden), and wait until the main window opens; -Execute adds
              /Execute for that file on the same client; -MaxSeconds closes it
              after a deadline; a failed start returns 1C's own message
    capture - save a PNG of the client's windows, also on the hidden desktop
    stop    - close a client that this script started through its main window,
              click «Завершить работу» when that exit question is a window, and
              report whether the port is free; it ends the process only with -Force
    status  - what this script started on -Port; forgets a client that is gone

  Every call prints one JSON object. On failure it has an "error" field and the
  exit code is 1.

.EXAMPLE
  .\qa-testclient.ps1 start -Base "C:\Bases\TestCopy" -User Admin -Hidden
  .\qa-testclient.ps1 capture
  .\qa-testclient.ps1 stop
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [ValidateSet('start', 'capture', 'stop', 'status')]
    [string]$Action,
    [int]$Port = 1538,
    # File infobase path (/F) or server infobase "server\infobase" (/S).
    [string]$Base,
    [string]$Server,
    [string]$User,
    # Name of the environment variable that holds the 1C password; never the password itself.
    [string]$PasswordEnv,
    [switch]$Hidden,
    # Optional exact version. Prefer the configured installation, then the newest standard one.
    [string]$Version,
    # capture: PNG path; default %TEMP%\mcp_qa_testclient\<port>-<time>.png
    [string]$Out,
    # start: close the client this many seconds after launch, startup included; 0 = no limit.
    [int]$MaxSeconds = 0,
    # start: external processor or report. 1C /Execute on the client this script tracks.
    [string]$Execute,
    [int]$TimeoutSec = 180,
    # stop: how long to wait for the client to close by itself.
    [int]$CloseTimeoutSec = 60,
    # stop: end the process when it has not closed in time (it may keep its licence place).
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
# The JSON carries window titles and 1C messages; the console code page would garble them.
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }
$StateDir = Join-Path $env:LOCALAPPDATA 'mcp_qa_testclient'
$StateFile = Join-Path $StateDir "$Port.json"

$nativeSource = @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

public static class QaTestClientNative {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct STARTUPINFO {
        public int cb; public string lpReserved; public string lpDesktop; public string lpTitle;
        public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
        public short wShowWindow, cbReserved2;
        public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct PROCESS_INFORMATION { public IntPtr hProcess, hThread; public int dwProcessId, dwThreadId; }
    [StructLayout(LayoutKind.Sequential)]
    struct RECT { public int Left, Top, Right, Bottom; }
    delegate bool EnumProc(IntPtr hwnd, IntPtr lParam);

    const uint GENERIC_ALL = 0x10000000;
    const uint PW_RENDERFULLCONTENT = 2;

    [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern IntPtr CreateDesktop(string name, IntPtr device, IntPtr devmode, int flags, uint access, IntPtr sa);
    [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern IntPtr OpenDesktop(string name, int flags, bool inherit, uint access);
    [DllImport("user32.dll", SetLastError = true)] static extern bool CloseDesktop(IntPtr desktop);
    [DllImport("user32.dll", SetLastError = true)] static extern bool SetThreadDesktop(IntPtr desktop);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool CreateProcess(string app, StringBuilder cmd, IntPtr pa, IntPtr ta, bool inherit,
        int flags, IntPtr env, string dir, ref STARTUPINFO si, out PROCESS_INFORMATION pi);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);
    [DllImport("user32.dll")] static extern bool EnumDesktopWindows(IntPtr desktop, EnumProc cb, IntPtr lParam);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr lParam);
    [DllImport("user32.dll")] static extern int GetWindowThreadProcessId(IntPtr hwnd, out int pid);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool IsZoomed(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr hwnd, int cmd);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr hwnd, out RECT rect);
    [DllImport("user32.dll")] static extern bool PrintWindow(IntPtr hwnd, IntPtr hdc, uint flags);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr hwnd, StringBuilder text, int max);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr hwnd, StringBuilder name, int max);
    [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr hwnd, uint cmd);
    [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr hwnd, int index);
    [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);

    // The caller keeps the handle until the client listens: a desktop without handles
    // or threads is destroyed, and the new process could not attach to it.
    public static IntPtr OpenHiddenDesktop(string name) {
        IntPtr desktop = CreateDesktop(name, IntPtr.Zero, IntPtr.Zero, 0, GENERIC_ALL, IntPtr.Zero);
        if (desktop == IntPtr.Zero) throw new Win32Exception(Marshal.GetLastWin32Error(), "CreateDesktop " + name);
        return desktop;
    }

    public static void Release(IntPtr desktop) { if (desktop != IntPtr.Zero) CloseDesktop(desktop); }

    public static int Spawn(string desktop, string commandLine, string dir) {
        STARTUPINFO si = new STARTUPINFO();
        si.cb = Marshal.SizeOf(typeof(STARTUPINFO));
        si.lpDesktop = "WinSta0\\" + desktop;
        PROCESS_INFORMATION pi;
        if (!CreateProcess(null, new StringBuilder(commandLine), IntPtr.Zero, IntPtr.Zero, false, 0,
                IntPtr.Zero, dir, ref si, out pi))
            throw new Win32Exception(Marshal.GetLastWin32Error(), "CreateProcess");
        CloseHandle(pi.hThread);
        CloseHandle(pi.hProcess);
        return pi.dwProcessId;
    }

    // Windows the last Capture restored from maximised before painting them.
    public static int Restored;

    // Both run on a fresh thread: SetThreadDesktop needs a thread without windows.
    public static string[] Capture(int pid, string desktop, string path, bool restoreMaximized) {
        return OnThread<string[]>(delegate() { return CaptureOnThread(pid, desktop, path, restoreMaximized); });
    }

    // The test port opens before the licence and sign-in checks; the main window means the client is up.
    public static bool HasMainWindow(int pid, string desktop) {
        return OnThread<bool>(delegate() {
            IntPtr handle = IntPtr.Zero;
            try {
                foreach (IntPtr hwnd in ClientWindows(pid, desktop, out handle)) {
                    if (IsMainWindow(hwnd)) return true;
                }
                return false;
            } finally {
                if (handle != IntPtr.Zero) CloseDesktop(handle);
            }
        });
    }

    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr hwnd, EnumProc cb, IntPtr lParam);

    // A client killed by force keeps its place in the developer licence count of a file
    // infobase while another process holds the base open, so the main window is closed first.
    public static int CloseMainWindows(int pid, string desktop) {
        return OnThread<int>(delegate() {
            IntPtr handle = IntPtr.Zero;
            int posted = 0;
            try {
                foreach (IntPtr hwnd in ClientWindows(pid, desktop, out handle)) {
                    if (IsMainWindow(hwnd)
                            && PostMessage(hwnd, 0x0010 /* WM_CLOSE */, IntPtr.Zero, IntPtr.Zero)) posted++;
                }
                return posted;
            } finally {
                if (handle != IntPtr.Zero) CloseDesktop(handle);
            }
        });
    }

    // A new owned SDI dialog after WM_CLOSE is a possible exit question. Do not
    // guess its text or click it: QA must inspect the same client's dialog.
    public static long[] ExitQuestionWindows(int pid, string desktop) {
        return OnThread<long[]>(delegate() {
            IntPtr handle = IntPtr.Zero;
            List<long> questions = new List<long>();
            try {
                foreach (IntPtr hwnd in ClientWindows(pid, desktop, out handle)) {
                    StringBuilder cls = new StringBuilder(256);
                    GetClassName(hwnd, cls, cls.Capacity);
                    if (cls.ToString() != "V8TopLevelFrameSDIsec") continue;
                    IntPtr owner = GetWindow(hwnd, 4 /* GW_OWNER */);
                    int ownerPid;
                    if (owner != IntPtr.Zero && IsMainWindow(owner)
                            && GetWindowThreadProcessId(owner, out ownerPid) != 0 && ownerPid == pid)
                        questions.Add(hwnd.ToInt64());
                }
                return questions.ToArray();
            } finally {
                if (handle != IntPtr.Zero) CloseDesktop(handle);
            }
        });
    }

    // The exit question is often an owned V8Window, so WM_CLOSE on the main window
    // leaves it open. Click only a child whose text is the exit button. A question
    // that is visible but has no such window stays for the caller to report.
    public static string DismissExitQuestion(int pid, string desktop) {
        return OnThread<string>(delegate() {
            IntPtr handle = IntPtr.Zero;
            try {
                bool sawQuestion = false;
                foreach (IntPtr hwnd in ClientWindows(pid, desktop, out handle)) {
                    if (TitleHas(hwnd, "Завершить работу с программой?")) sawQuestion = true;
                    List<IntPtr> children = new List<IntPtr>();
                    EnumChildWindows(hwnd, delegate(IntPtr child, IntPtr lParam) {
                        children.Add(child);
                        return true;
                    }, IntPtr.Zero);
                    foreach (IntPtr child in children) {
                        if (TitleHas(child, "Завершить работу с программой?")) sawQuestion = true;
                        if (!TitleIs(child, "Завершить работу")) continue;
                        sawQuestion = true;
                        if (PostMessage(child, 0x00F5 /* BM_CLICK */, IntPtr.Zero, IntPtr.Zero)) return "clicked";
                    }
                }
                return sawQuestion ? "unclickable" : "not-found";
            } finally {
                if (handle != IntPtr.Zero) CloseDesktop(handle);
            }
        });
    }

    static bool TitleIs(IntPtr hwnd, string expected) {
        return WindowTitle(hwnd) == expected;
    }

    static bool TitleHas(IntPtr hwnd, string expected) {
        return WindowTitle(hwnd).IndexOf(expected, StringComparison.Ordinal) >= 0;
    }

    static string WindowTitle(IntPtr hwnd) {
        StringBuilder text = new StringBuilder(512);
        GetWindowText(hwnd, text, text.Capacity);
        return text.ToString();
    }

    // 8.3 names the main window class V8TopLevelFrame*. In 8.5 every client window, a
    // question too, is V8Window0.<hash>; the main one has no owner, a minimise box and
    // the application-window flag (measured on 8.5.1.1522).
    static bool IsMainWindow(IntPtr hwnd) {
        StringBuilder cls = new StringBuilder(256);
        GetClassName(hwnd, cls, cls.Capacity);
        string name = cls.ToString();
        if (GetWindow(hwnd, 4 /* GW_OWNER */) != IntPtr.Zero) return false;
        if (name.StartsWith("V8TopLevelFrame", StringComparison.Ordinal)) return true;
        if (!name.StartsWith("V8Window", StringComparison.Ordinal)) return false;
        return (GetWindowLong(hwnd, -16 /* GWL_STYLE */) & 0x00020000 /* WS_MINIMIZEBOX */) != 0
            && (GetWindowLong(hwnd, -20 /* GWL_EXSTYLE */) & 0x00040000 /* WS_EX_APPWINDOW */) != 0;
    }

    delegate T Work<T>();

    static T OnThread<T>(Work<T> work) {
        T result = default(T);
        Exception error = null;
        Thread worker = new Thread(delegate() {
            try { result = work(); } catch (Exception e) { error = e; }
        });
        worker.Start();
        worker.Join();
        if (error != null) throw error;
        return result;
    }

    // Visible, not minimised top-level windows of the process, from the top of the z-order down.
    static List<IntPtr> ClientWindows(int pid, string desktop, out IntPtr handle) {
        try { SetThreadDpiAwarenessContext(new IntPtr(-4)); } catch (EntryPointNotFoundException) { }
        List<IntPtr> windows = new List<IntPtr>();
        EnumProc collect = delegate(IntPtr hwnd, IntPtr lParam) {
            int owner;
            GetWindowThreadProcessId(hwnd, out owner);
            if (owner != pid || !IsWindowVisible(hwnd) || IsIconic(hwnd)) return true;
            // Windows puts its UAC input indicator into the client process; it is not a 1C window.
            StringBuilder cls = new StringBuilder(256);
            GetClassName(hwnd, cls, cls.Capacity);
            if (!cls.ToString().StartsWith("UAC", StringComparison.Ordinal)) windows.Add(hwnd);
            return true;
        };
        handle = IntPtr.Zero;
        if (!String.IsNullOrEmpty(desktop)) {
            handle = OpenDesktop(desktop, 0, false, GENERIC_ALL);
            if (handle == IntPtr.Zero) throw new Win32Exception(Marshal.GetLastWin32Error(), "OpenDesktop " + desktop);
            if (!SetThreadDesktop(handle)) throw new Win32Exception(Marshal.GetLastWin32Error(), "SetThreadDesktop");
            EnumDesktopWindows(handle, collect, IntPtr.Zero);
        } else {
            EnumWindows(collect, IntPtr.Zero);
        }
        return windows;
    }

    static string[] CaptureOnThread(int pid, string desktop, string path, bool restoreMaximized) {
        IntPtr handle = IntPtr.Zero;
        List<IntPtr> zoomed = new List<IntPtr>();
        Restored = 0;
        try {
            List<IntPtr> windows = ClientWindows(pid, desktop, out handle);
            // An 8.5 client painted while maximised keeps a core busy and stops answering the
            // test manager (measured on 8.5.1.1522); a restored window is painted safely.
            if (restoreMaximized) {
                foreach (IntPtr hwnd in windows) {
                    if (IsZoomed(hwnd) && ShowWindow(hwnd, 9 /* SW_RESTORE */)) zoomed.Add(hwnd);
                }
                if (zoomed.Count > 0) Thread.Sleep(500);
                Restored = zoomed.Count;
            }
            List<IntPtr> shown = new List<IntPtr>();
            List<RECT> rects = new List<RECT>();
            int left = Int32.MaxValue, top = Int32.MaxValue, right = Int32.MinValue, bottom = Int32.MinValue;
            foreach (IntPtr hwnd in windows) {
                RECT r;
                if (!GetWindowRect(hwnd, out r)) continue;
                if (r.Right - r.Left < 2 || r.Bottom - r.Top < 2 || r.Left <= -30000) continue;
                shown.Add(hwnd);
                rects.Add(r);
                left = Math.Min(left, r.Left); top = Math.Min(top, r.Top);
                right = Math.Max(right, r.Right); bottom = Math.Max(bottom, r.Bottom);
            }
            if (shown.Count == 0)
                throw new InvalidOperationException("No visible windows of process " + pid + " (minimized, or the client has not opened a window yet)");
            string[] titles = new string[shown.Count];
            using (Bitmap canvas = new Bitmap(right - left, bottom - top))
            using (Graphics g = Graphics.FromImage(canvas)) {
                g.Clear(Color.Black);
                // Enumeration goes from the top of the z-order down; paint the bottom first.
                for (int i = shown.Count - 1; i >= 0; i--) {
                    RECT r = rects[i];
                    int w = r.Right - r.Left, h = r.Bottom - r.Top;
                    using (Bitmap one = new Bitmap(w, h)) {
                        using (Graphics gw = Graphics.FromImage(one)) {
                            IntPtr hdc = gw.GetHdc();
                            try { PrintWindow(shown[i], hdc, PW_RENDERFULLCONTENT); } finally { gw.ReleaseHdc(hdc); }
                        }
                        g.DrawImage(one, new Rectangle(r.Left - left, r.Top - top, w, h));
                    }
                    StringBuilder text = new StringBuilder(512);
                    GetWindowText(shown[i], text, text.Capacity);
                    titles[i] = text.ToString();
                }
                canvas.Save(path, ImageFormat.Png);
            }
            return titles;
        } finally {
            foreach (IntPtr hwnd in zoomed) ShowWindow(hwnd, 3 /* SW_MAXIMIZE */);
            if (handle != IntPtr.Zero) CloseDesktop(handle);
        }
    }
}
'@

# PowerShell 7 drops the default compile references when -ReferencedAssemblies is set,
# so List<> and System.Drawing fail together. 5.1 keeps the short System.Drawing reference.
if ($PSEdition -eq 'Core') {
    $refDir = Join-Path $PSHome 'ref'
    $refs = New-Object System.Collections.Generic.List[string]
    foreach ($assembly in Get-ChildItem -LiteralPath $refDir -Filter '*.dll') {
        [void]$refs.Add($assembly.FullName)
    }
    # A System.Drawing facade in ref does not implement Bitmap/Graphics.
    $drawing = Join-Path $PSHome 'System.Drawing.Common.dll'
    if (-not (Test-Path -LiteralPath $drawing)) { $drawing = Join-Path $refDir 'System.Drawing.Common.dll' }
    if (-not (Test-Path -LiteralPath $drawing)) {
        $desktopRoot = Join-Path $env:ProgramFiles 'dotnet\shared\Microsoft.WindowsDesktop.App'
        $desktop = Get-ChildItem -LiteralPath $desktopRoot -Directory -ErrorAction SilentlyContinue |
            Sort-Object { try { [version]$_.Name } catch { [version]'0.0' } } -Descending |
            Select-Object -First 1
        if ($desktop) { $drawing = Join-Path $desktop.FullName 'System.Drawing.Common.dll' }
    }
    if (-not (Test-Path -LiteralPath $drawing)) {
        throw "System.Drawing.Common was not found under $PSHome, $refDir or Microsoft.WindowsDesktop.App. PowerShell 7 needs it to compile the screenshot helper."
    }
    [void]$refs.Add($drawing)
    foreach ($name in @('System.Private.Windows.Core.dll', 'System.Private.Windows.GdiPlus.dll')) {
        $assembly = Join-Path $PSHome $name
        if (Test-Path -LiteralPath $assembly) { [void]$refs.Add($assembly) }
    }
    if ($refs.Count -lt 2) { throw "PowerShell 7 reference assemblies were not found under $refDir." }
    Add-Type -ReferencedAssemblies $refs.ToArray() -TypeDefinition $nativeSource
} else {
    Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition $nativeSource
}

function Write-Result([hashtable]$Data) {
    [pscustomobject]$Data | ConvertTo-Json -Compress -Depth 5
}

function Read-State {
    if (Test-Path -LiteralPath $StateFile) { return Get-Content -LiteralPath $StateFile -Raw | ConvertFrom-Json }
    return $null
}

function Test-Alive([int]$ProcessId) {
    return [bool](Get-Process -Id $ProcessId -ErrorAction SilentlyContinue)
}

function Test-ClientAlive($State) {
    $process = Get-Process -Id $State.pid -ErrorAction SilentlyContinue
    if (-not $process -or $process.ProcessName -notlike '1cv8*') { return $false }
    # A reused process id is another client: the start time tells them apart.
    if ($State.start_time) { return "$($process.StartTime.ToFileTimeUtc())" -eq "$($State.start_time)" }
    return $true
}

function Stop-Watchdog($State) {
    # When the watchdog itself runs 'stop', it is this process's parent and ends on its own.
    $parent = (Get-CimInstance Win32_Process -Filter "ProcessId=$PID").ParentProcessId
    if ($State.watchdog -and $State.watchdog -ne $parent) {
        # The id may belong to another process by now: only this script's watchdog is stopped.
        Get-CimInstance Win32_Process -Filter "ProcessId=$($State.watchdog)" |
            Where-Object { $_.Name -eq 'powershell.exe' -and $_.CommandLine -like '*-EncodedCommand*' } |
            ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    }
}

function Remove-StaleState($State) {
    # The client was closed by a person or exited: its state file and watchdog are leftovers.
    Stop-Watchdog $State
    Remove-Item -LiteralPath $StateFile -Force -ErrorAction SilentlyContinue
}

function Get-Listener {
    Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue | Select-Object -First 1
}

function Read-QaLogTail([string]$Path, [int]$TailLines = 5) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return '' }
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -eq 0) { return '' }
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        $text = [System.Text.Encoding]::UTF8.GetString($bytes, 3, $bytes.Length - 3)
    } elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) {
        $text = [System.Text.Encoding]::Unicode.GetString($bytes, 2, $bytes.Length - 2)
    } else {
        try {
            $text = (New-Object System.Text.UTF8Encoding($false, $true)).GetString($bytes)
        } catch {
            $text = [System.Text.Encoding]::GetEncoding(1251).GetString($bytes)
        }
    }
    $lines = @($text -split "`r?`n" | Where-Object { $_ -ne '' })
    if ($lines.Count -gt $TailLines) { $lines = $lines[($lines.Count - $TailLines)..($lines.Count - 1)] }
    return ($lines -join ' ')
}

function Resolve-QaPath([string]$Value, [string]$ParamName, [switch]$UnwrapFileConn) {
    if (-not $Value) { return $Value }
    $v = $Value.Trim()
    if ($v.Length -ge 2 -and $v[0] -eq $v[-1] -and ($v[0] -eq '"' -or $v[0] -eq "'")) {
        $v = $v.Substring(1, $v.Length - 2).Trim()
    }
    if ($UnwrapFileConn -and $v -match '^(?i)File\s*=') {
        if ($v -match '^(?i)File\s*=\s*"([^"]+)"\s*;?$') {
            $v = $Matches[1].Trim()
        } elseif ($v -match '^(?i)File\s*=\s*([^;"'']+)\s*;?$') {
            $v = $Matches[1].Trim()
        } else {
            throw "$ParamName expects a file infobase directory path (or bare File=`"...`"), not a compound connection string: $Value"
        }
    }
    if ($v -match '^[A-Za-z]:(?![\\/])') {
        throw "$ParamName is relative to the current directory of drive $($v.Substring(0, 2)) ($Value) - pass a full path"
    }
    if ($v.Contains('"')) {
        throw "$ParamName contains a quote character: $Value"
    }
    if ($v -notmatch '^([A-Za-z]:[\\/]|[\\/]{2})') {
        $baseDir = (Get-Location).ProviderPath
        $joined = if ($v -match '^[\\/]') { [System.IO.Path]::GetPathRoot($baseDir).TrimEnd('\', '/') + $v } else { [System.IO.Path]::Combine($baseDir, $v) }
        $v = [System.IO.Path]::GetFullPath($joined)
    }
    while ($v.Length -gt 3 -and ($v[-1] -eq '\' -or $v[-1] -eq '/')) { $v = $v.Substring(0, $v.Length - 1) }
    return $v
}

function Find-Client {
    $settingsHelper = Join-Path $PSScriptRoot '..\..\1c-metadata-manage\tools\_common\DevEnv.ps1'
    if (Test-Path -LiteralPath $settingsHelper -PathType Leaf) {
        . $settingsHelper
        $platformPath = Get-1CDevEnvValue 'PLATFORM_PATH'
        if ($platformPath) {
            if (-not (Split-Path -Path $platformPath -IsAbsolute)) {
                $platformPath = Join-Path (Split-Path -Parent (Find-1CDevEnvFile)) $platformPath
            }
            $platformPath = $platformPath.TrimEnd('\', '/')
            $client = Get-Item -LiteralPath (Join-Path $platformPath 'bin\1cv8c.exe') -ErrorAction SilentlyContinue
            if ($client -is [IO.FileInfo]) {
                $parsed = $null
                if (-not [version]::TryParse($client.VersionInfo.FileVersion, [ref]$parsed)) {
                    [void][version]::TryParse($client.Directory.Parent.Name, [ref]$parsed)
                }
                if (-not $Version -or $parsed -eq [version]$Version) {
                    return [pscustomobject]@{ Version = $parsed; Exe = $client.FullName }
                }
            }
        }
    }
    $found = foreach ($root in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) {
        if (-not $root) { continue }
        Get-ChildItem -LiteralPath (Join-Path $root '1cv8') -Directory -ErrorAction SilentlyContinue | ForEach-Object {
            $parsed = $null
            $exe = Join-Path $_.FullName 'bin\1cv8c.exe'
            if ([version]::TryParse($_.Name, [ref]$parsed) -and (Test-Path -LiteralPath $exe -PathType Leaf)) {
                [pscustomobject]@{ Version = $parsed; Exe = $exe }
            }
        }
    }
    if ($Version) { $found = $found | Where-Object { $_.Version -eq [version]$Version } }
    $pick = $found | Sort-Object Version -Descending | Select-Object -First 1
    if (-not $pick) { throw "1cv8c.exe $Version not found in the configured installation or under Program Files\1cv8" }
    return $pick
}

function Start-TestClient {
    if (-not $Base -and -not $Server) { throw 'Pass -Base <file infobase> or -Server <server\infobase>' }
    if ($Base) {
        $Base = Resolve-QaPath $Base '-Base' -UnwrapFileConn
    }
    if ($Server) {
        $Server = $Server.Trim()
        if ($Server.Length -ge 2 -and $Server[0] -eq $Server[-1] -and ($Server[0] -eq '"' -or $Server[0] -eq "'")) {
            $Server = $Server.Substring(1, $Server.Length - 2).Trim()
        }
        if ($Server.Contains('"')) { throw "-Server contains a quote character: $Server" }
    }
    if ($Execute) {
        $Execute = Resolve-QaPath $Execute '-Execute'
        if (-not (Test-Path -LiteralPath $Execute -PathType Leaf)) { throw "External file not found: $Execute" }
    }
    $state = Read-State
    if ($state) {
        if (Test-ClientAlive $state) { throw "A client started by this script already runs on port $Port (pid $($state.pid)); if it was just closed, it is still exiting - run 'status' again shortly" }
        Remove-StaleState $state
    }
    $listener = Get-Listener
    if ($listener) { throw "Port $Port is already listening (pid $($listener.OwningProcess))" }

    $client = Find-Client
    $arguments = @('ENTERPRISE')
    if ($Base) { $arguments += "/F `"$Base`"" } else { $arguments += "/S `"$Server`"" }
    if ($User) { $arguments += "/N`"$($User.Replace('"', '""'))`"" }
    if ($PasswordEnv) {
        $password = [Environment]::GetEnvironmentVariable($PasswordEnv)
        if ($password) { $arguments += "/P`"$($password.Replace('"', '""'))`"" }
    }
    [void][System.IO.Directory]::CreateDirectory($StateDir)
    # Start-up errors (licence, sign-in) are not shown with /DisableStartupDialogs; 1C writes them here.
    $log = Join-Path $StateDir "$Port.log"
    $arguments += @('/TestClient', "-TPort$Port", '/DisableStartupDialogs', '/DisableStartupMessages', "/Out `"$log`"")
    if ($Execute) { $arguments += "/Execute `"$Execute`"" }
    $workDir = Split-Path -Parent $client.Exe

    $desktop = ''
    $desktopHandle = [IntPtr]::Zero
    if ($Hidden) {
        $desktop = "mcpqa_$Port"
        $desktopHandle = [QaTestClientNative]::OpenHiddenDesktop($desktop)
    }
    try {
        $argLine = $arguments -join ' '
        if ($Hidden) {
            $commandLine = "`"$($client.Exe)`" $argLine"
            $processId = [QaTestClientNative]::Spawn($desktop, $commandLine, $workDir)
        } else {
            $processId = (Start-Process -FilePath $client.Exe -ArgumentList $argLine -WorkingDirectory $workDir -PassThru).Id
        }
        $state = [ordered]@{
            pid = $processId; port = $Port; hidden = [bool]$Hidden; desktop = $desktop
            base = $(if ($Base) { $Base } else { $Server }); version = "$($client.Version)"
            started = (Get-Date).ToString('s')
        }
        if ($Execute) { $state.execute = $Execute }
        $process = Get-Process -Id $processId -ErrorAction SilentlyContinue
        $startTime = if ($process) { $process.StartTime.ToFileTimeUtc() } else { 0 }
        if ($startTime) { $state.start_time = "$startTime" }
        if ($MaxSeconds -gt 0) {
            # The watchdog checks the start time, so a reused process id is never touched.
            # The deadline is hard: a client that does not close by itself is ended (-Force).
            $self = $PSCommandPath -replace "'", "''"
            $report = (Join-Path $StateDir "$Port-deadline.json") -replace "'", "''"
            $watch = "Start-Sleep -Seconds $MaxSeconds; `$p = Get-Process -Id $processId -ErrorAction SilentlyContinue; " +
                "if (`$p -and `$p.StartTime.ToFileTimeUtc() -eq $startTime) { " +
                "& powershell.exe -NoProfile -ExecutionPolicy Bypass -File '$self' stop -Port $Port -Force | Set-Content -LiteralPath '$report' }"
            $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($watch))
            $watchdog = Start-Process -FilePath 'powershell.exe' -WindowStyle Hidden -PassThru `
                -ArgumentList @('-NoProfile', '-NonInteractive', '-EncodedCommand', $encoded)
            $state.deadline = (Get-Date).AddSeconds($MaxSeconds).ToString('s')
            $state.watchdog = $watchdog.Id
        }
        $state | ConvertTo-Json | Set-Content -LiteralPath $StateFile -Encoding UTF8

        $deadline = (Get-Date).AddSeconds($TimeoutSec)
        $listening = $false
        $ready = $false
        while ((Get-Date) -lt $deadline) {
            if (-not (Test-Alive $processId)) {
                $message = Read-QaLogTail $log 5
                Stop-Watchdog $state
                Remove-Item -LiteralPath $StateFile -Force -ErrorAction SilentlyContinue
                throw "The client exited during start-up. $message"
            }
            if (-not $listening) {
                $listener = Get-Listener
                $listening = [bool]($listener -and $listener.OwningProcess -eq $processId)
            }
            if ($listening -and [QaTestClientNative]::HasMainWindow($processId, $desktop)) { $ready = $true; break }
            Start-Sleep -Seconds 2
        }
    } finally {
        [QaTestClientNative]::Release($desktopHandle)
    }
    $result = @{} + $state
    $result.listening = $listening
    $result.ready = $ready
    if (-not $ready) {
        $result.error = "No main window after $TimeoutSec s (port listening: $listening); a start-up dialog may be waiting - run 'capture', then 'stop'"
    }
    return $result
}

function Save-Capture {
    $state = Read-State
    if ($state -and (Test-ClientAlive $state)) {
        $processId = [int]$state.pid
        $desktop = [string]$state.desktop
    } else {
        $listener = Get-Listener
        if (-not $listener) { throw "Nothing listens on port $Port and this script started no client there" }
        $processId = [int]$listener.OwningProcess
        $desktop = ''
    }
    if (-not $Out) {
        $dir = Join-Path $env:TEMP 'mcp_qa_testclient'
        [void][System.IO.Directory]::CreateDirectory($dir)
        $Out = Join-Path $dir ("{0}-{1}.png" -f $Port, (Get-Date -Format 'yyyyMMdd-HHmmss'))
    } else {
        $Out = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine((Get-Location).ProviderPath, $Out))
        $outParent = Split-Path -Parent $Out
        if ($outParent) { [void][System.IO.Directory]::CreateDirectory($outParent) }
    }
    # 8.5 must not be painted while maximised; the version comes from the client's executable.
    $exe = (Get-Process -Id $processId -ErrorAction SilentlyContinue).Path
    $fileVersion = $null
    $restore = $exe -and [version]::TryParse([string](Get-Item -LiteralPath $exe).VersionInfo.FileVersion, [ref]$fileVersion) `
        -and $fileVersion -ge [version]'8.5'
    $titles = [QaTestClientNative]::Capture($processId, $desktop, $Out, [bool]$restore)
    $result = @{ path = $Out; pid = $processId; hidden = [bool]$desktop; windows = @($titles) }
    if ([QaTestClientNative]::Restored -gt 0) { $result.maximized_restored_for_capture = [QaTestClientNative]::Restored }
    return $result
}

function Stop-TestClient {
    $state = Read-State
    if (-not $state) { throw "This script started no client on port $Port; a client started by a person is closed by that person" }
    $alive = Test-ClientAlive $state
    $how = 'not running'
    if ($alive) {
        $how = 'closed'
        $questionsBefore = @([QaTestClientNative]::ExitQuestionWindows([int]$state.pid, [string]$state.desktop))
        $question = [QaTestClientNative]::DismissExitQuestion([int]$state.pid, [string]$state.desktop)
        $posted = [QaTestClientNative]::CloseMainWindows([int]$state.pid, [string]$state.desktop)
        $wait = (Get-Date).AddSeconds($CloseTimeoutSec)
        while ((Test-ClientAlive $state) -and (Get-Date) -lt $wait) {
            $seen = [QaTestClientNative]::DismissExitQuestion([int]$state.pid, [string]$state.desktop)
            if ($seen -eq 'clicked' -or $seen -eq 'unclickable') { $question = $seen }
            if (-not $Force -and $posted -gt 0 -and $seen -eq 'not-found') {
                $newQuestions = @([QaTestClientNative]::ExitQuestionWindows([int]$state.pid, [string]$state.desktop) |
                    Where-Object { $questionsBefore -notcontains $_ })
                if ($newQuestions.Count -gt 0) {
                    return @{
                        port = $Port; pid = $state.pid; stopped = $false; how = 'exit question'; port_free = -not (Get-Listener)
                        error = 'A new owned 1C dialog appeared after the close request. Connect to this same client with qa_start, inspect ui_dialog, and answer only the confirmed exit question; no key was sent.'
                    }
                }
            }
            if (-not (Test-ClientAlive $state)) { break }
            Start-Sleep -Milliseconds 500
        }
        if (Test-ClientAlive $state) {
            if (-not $Force) {
                # The state and the watchdog stay: the client is still this script's to close.
                $waiting = $question -eq 'unclickable'
                return @{
                    port = $Port; pid = $state.pid; stopped = $false
                    how = $(if ($waiting) { 'exit question' } else { 'still closing' })
                    port_free = -not (Get-Listener)
                    error = $(if ($waiting) {
                        "The exit question is open, but «Завершить работу» is not a window this script can click. Run 'capture', then 'stop' again; 'stop -Force' ends the process"
                    } else {
                        "The client has not closed in $CloseTimeoutSec s: it is still exiting or a question is waiting - run 'capture', then 'stop' again; 'stop -Force' ends the process"
                    })
                }
            }
            Stop-Process -Id $state.pid -Force
            $how = 'killed'
            $wait = (Get-Date).AddSeconds(10)
            while ((Test-ClientAlive $state) -and (Get-Date) -lt $wait) { Start-Sleep -Milliseconds 500 }
        }
    }
    Stop-Watchdog $state
    Remove-Item -LiteralPath $StateFile -Force
    return @{ port = $Port; pid = $state.pid; stopped = [bool]$alive; how = $how; port_free = -not (Get-Listener) }
}

function Get-TestClientStatus {
    $state = Read-State
    $listener = Get-Listener
    $result = @{ port = $Port; listening = [bool]$listener; started_here = $false }
    if ($listener) { $result.listener_pid = $listener.OwningProcess }
    if ($state) {
        if (Test-ClientAlive $state) {
            $result.started_here = $true; $result.alive = $true
            $result.pid = $state.pid; $result.hidden = $state.hidden; $result.base = $state.base
            if ($state.deadline) { $result.deadline = $state.deadline }
            if ($state.execute) { $result.execute = [string]$state.execute }
        } else {
            Remove-StaleState $state
            $result.gone = @{ pid = $state.pid; started = $state.started }
        }
    }
    return $result
}

try {
    switch ($Action) {
        'start' { $data = Start-TestClient }
        'capture' { $data = Save-Capture }
        'stop' { $data = Stop-TestClient }
        'status' { $data = Get-TestClientStatus }
    }
    Write-Result $data
    if ($data.error) { exit 1 }
} catch {
    Write-Result @{ error = $_.Exception.Message; action = $Action; port = $Port }
    exit 1
}
