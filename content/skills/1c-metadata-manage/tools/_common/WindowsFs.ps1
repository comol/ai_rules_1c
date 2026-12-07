# WindowsFs.ps1 - Windows filesystem lock retry and locking-process diagnostics.
#
# On Windows, directory renames/moves/deletes and file overwrites fail with
# Win32 ERROR_ACCESS_DENIED (5), ERROR_SHARING_VIOLATION (32) or
# ERROR_LOCK_VIOLATION (33) whenever another process (Explorer, IDE, terminal,
# 1C Configurator/Enterprise, Windows Defender, search indexer) holds a handle
# to the directory or any file inside it.
#
# This shared helper (dot-sourced from scripts under tools/*/) provides:
#   - bounded retry with backoff for transient antivirus / indexer locks;
#   - Restart Manager (rstrtmgr.dll) + process command-line inspection to name
#     the exact locking process(es) and PID(s) without admin rights;
#   - clear, actionable diagnostics naming the operation, paths, Win32 code,
#     detected holder(s) and next steps.
#
# Compatible with Windows PowerShell 5.1 and PowerShell 7+. Degrades cleanly
# when Add-Type is blocked (AppLocker / Constrained Language Mode) or off Windows.

function Get-1CRootException {
    param([Exception]$Exception)
    $cur = $Exception
    while ($cur -and $cur.InnerException -and (
        $cur -is [System.Management.Automation.MethodInvocationException] -or
        $cur -is [System.Reflection.TargetInvocationException] -or
        $cur -is [System.AggregateException])) {
        $cur = $cur.InnerException
    }
    return $cur
}

function Test-1CWinLockException {
    param([Exception]$Exception)
    $root = Get-1CRootException $Exception
    if (-not $root) {
        return [pscustomobject]@{ IsLock = $false; Win32Code = 0; Message = '' }
    }
    $hr = [int]$root.HResult
    $win32 = $hr -band 0xFFFF
    $isLock = $false
    if ($win32 -in @(5, 32, 33, 145)) {
        $isLock = $true
    } elseif ($root -is [System.UnauthorizedAccessException]) {
        $isLock = $true
        if ($win32 -eq 0) { $win32 = 5 }
    } elseif ($root -is [System.IO.IOException] -and $root.Message -match '(?i)(being used by another process|sharing violation|access.*denied|занят другим процессом|отказано в доступе|нарушение совместного доступа)') {
        $isLock = $true
    }
    return [pscustomobject]@{
        IsLock    = $isLock
        Win32Code = $win32
        Message   = [string]$root.Message
    }
}

function Initialize-1CRestartManager {
    if ($env:OS -ne 'Windows_NT') { return $false }
    if ($null -ne $script:oneCRestartManagerReady) { return $script:oneCRestartManagerReady }
    $script:oneCRestartManagerReady = $false
    if (([System.Management.Automation.PSTypeName]'OneCRestartManager').Type) {
        $script:oneCRestartManagerReady = $true
        return $true
    }
    try {
        Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class OneCRestartManager {
    [StructLayout(LayoutKind.Sequential)]
    struct RM_UNIQUE_PROCESS {
        public int dwProcessId;
        public System.Runtime.InteropServices.ComTypes.FILETIME ProcessStartTime;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct RM_PROCESS_INFO {
        public RM_UNIQUE_PROCESS Process;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] public string strAppName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)]  public string strServiceShortName;
        public int ApplicationType;
        public uint AppStatus;
        public uint TSSessionId;
        [MarshalAs(UnmanagedType.Bool)] public bool bRestartable;
    }

    [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)]
    static extern int RmStartSession(out uint handle, int flags, string key);
    [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)]
    static extern int RmRegisterResources(uint handle, uint nFiles, string[] files, uint nApps, IntPtr apps, uint nServices, string[] services);
    [DllImport("rstrtmgr.dll")]
    static extern int RmGetList(uint handle, out uint needed, ref uint count, [In, Out] RM_PROCESS_INFO[] info, ref uint reasons);
    [DllImport("rstrtmgr.dll")]
    static extern int RmEndSession(uint handle);

    const int ERROR_MORE_DATA = 234;

    public static string[] GetLockingProcesses(string[] files, int selfPid) {
        var result = new List<string>();
        if (files == null || files.Length == 0) return result.ToArray();
        var seen = new HashSet<int>();
        const int batchSize = 64;
        for (int offset = 0; offset < files.Length; offset += batchSize) {
            int take = Math.Min(batchSize, files.Length - offset);
            var batch = new string[take];
            Array.Copy(files, offset, batch, 0, take);
            uint handle;
            if (RmStartSession(out handle, 0, Guid.NewGuid().ToString("N")) != 0) continue;
            try {
                if (RmRegisterResources(handle, (uint)batch.Length, batch, 0, IntPtr.Zero, 0, null) != 0) continue;
                uint needed = 0, count = 0, reasons = 0;
                int rc = RmGetList(handle, out needed, ref count, null, ref reasons);
                if (rc == ERROR_MORE_DATA && needed > 0) {
                    var info = new RM_PROCESS_INFO[needed];
                    count = needed;
                    rc = RmGetList(handle, out needed, ref count, info, ref reasons);
                    if (rc == 0) {
                        for (int i = 0; i < count; i++) {
                            int pid = info[i].Process.dwProcessId;
                            if (pid <= 0 || pid == selfPid || !seen.Add(pid)) continue;
                            string name = string.IsNullOrEmpty(info[i].strAppName) ? "unknown" : info[i].strAppName.Trim();
                            if (!string.IsNullOrEmpty(info[i].strServiceShortName)) {
                                name += " [" + info[i].strServiceShortName.Trim() + "]";
                            }
                            result.Add(name + " (PID " + pid + ")");
                        }
                    }
                }
            } finally {
                RmEndSession(handle);
            }
        }
        return result.ToArray();
    }
}
'@
        $script:oneCRestartManagerReady = $true
    } catch { }
    return $script:oneCRestartManagerReady
}

function Get-1CPathLockHolders {
    # Identify processes holding files at/inside $Path (Restart Manager) or referencing $Path
    # in their command line (e.g., 1cv8 / 1cv8c / ibcmd / ibsrv / shells). Never throws.
    param(
        [string]$Path,
        [int]$MaxFiles = 200
    )
    if ($env:OS -ne 'Windows_NT' -or -not $Path) { return @() }
    $holders = New-Object 'System.Collections.Generic.List[string]'
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

    $full = $Path
    try { $full = [System.IO.Path]::GetFullPath($Path).TrimEnd('\', '/') } catch { }

    if (Initialize-1CRestartManager) {
        $files = New-Object 'System.Collections.Generic.List[string]'
        try {
            if ([System.IO.File]::Exists($full)) {
                [void]$files.Add($full)
            } elseif ([System.IO.Directory]::Exists($full)) {
                $dirs = New-Object 'System.Collections.Generic.Queue[string]'
                $dirs.Enqueue($full)
                while ($dirs.Count -gt 0 -and $files.Count -lt $MaxFiles) {
                    $d = $dirs.Dequeue()
                    try {
                        foreach ($f in [System.IO.Directory]::EnumerateFiles($d)) {
                            [void]$files.Add($f)
                            if ($files.Count -ge $MaxFiles) { break }
                        }
                    } catch { }
                    if ($files.Count -ge $MaxFiles) { break }
                    try {
                        foreach ($sub in [System.IO.Directory]::EnumerateDirectories($d)) {
                            $dirs.Enqueue($sub)
                        }
                    } catch { }
                }
            }
        } catch { }

        if ($files.Count -gt 0) {
            try {
                foreach ($h in [OneCRestartManager]::GetLockingProcesses($files.ToArray(), $PID)) {
                    if ($h -and $seen.Add($h)) { [void]$holders.Add($h) }
                }
            } catch { }
        }
    }

    # Fallback / supplement: a process may hold a directory handle (CWD or /F) with no file
    # registered in Restart Manager. Match processes whose command line references $full.
    if ($holders.Count -eq 0 -and $full.Length -ge 4) {
        try {
            $procs = $null
            if (Get-Command Get-CimInstance -ErrorAction SilentlyContinue) {
                $procs = Get-CimInstance -ClassName Win32_Process -Property Name, ProcessId, CommandLine -ErrorAction SilentlyContinue
            } elseif (Get-Command Get-WmiObject -ErrorAction SilentlyContinue) {
                $procs = Get-WmiObject -Class Win32_Process -ErrorAction SilentlyContinue
            }
            foreach ($p in @($procs)) {
                if (-not $p -or $p.ProcessId -eq $PID -or -not $p.CommandLine) { continue }
                $cmd = [string]$p.CommandLine
                if ($cmd.IndexOf($full, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                    $label = "$($p.Name) (PID $($p.ProcessId))"
                    if ($seen.Add($label)) { [void]$holders.Add($label) }
                }
            }
        } catch { }
    }

    return @($holders)
}

function Format-1CFsLockError {
    param(
        [string]$Operation,
        [string]$SourcePath,
        [string]$DestinationPath,
        [Exception]$Exception,
        [int]$Attempts = 1,
        [string[]]$Holders = @()
    )
    $info = Test-1CWinLockException $Exception
    $codePart = if ($info.Win32Code -gt 0) { " (Win32=$($info.Win32Code))" } else { '' }
    $targetDesc = if ($DestinationPath) { "'$SourcePath' -> '$DestinationPath'" } else { "'$SourcePath'" }
    $retryDesc = if ($Attempts -gt 1) { " после $Attempts попыток" } else { '' }
    $lines = @()
    $lines += "Не удалось выполнить $Operation для $targetDesc$retryDesc$codePart`: $($info.Message)"
    if ($Holders -and $Holders.Count -gt 0) {
        $lines += "Заблокировано процессом: $($Holders -join ', ')."
        $lines += "Что сделать: закройте указанный процесс (или открытые файлы/сеанс 1С в этом каталоге) и повторите операцию."
    } else {
        $lines += "Блокирующий процесс через Restart Manager не определён (каталог может быть открыт в Проводнике, терминале, IDE/DSH, 1С или проверяться антивирусом/индексатором Windows; также проверьте права доступа)."
        $lines += "Что сделать: закройте окна Проводника, терминалы, редакторы и сеансы 1С в этом каталоге, проверьте права доступа и повторите операцию."
    }
    return ($lines -join "`n")
}

function Move-1CPathWithLockDiag {
    param(
        [Parameter(Mandatory = $true)][string]$Source,
        [Parameter(Mandatory = $true)][string]$Destination,
        [switch]$IsDirectory,
        [switch]$Force,
        [string]$Operation,
        [int[]]$RetryDelaysMs = @(100, 200, 400, 800, 1000)
    )
    if (-not $Operation) {
        $Operation = if ($IsDirectory) { 'переименование/перемещение каталога' } else { 'перемещение файла' }
    }
    $attempt = 0
    while ($true) {
        $attempt++
        try {
            if ($IsDirectory) {
                [System.IO.Directory]::Move($Source, $Destination)
            } elseif ($Force) {
                $prevEap = $ErrorActionPreference
                $ErrorActionPreference = 'Stop'
                try {
                    Move-Item -LiteralPath $Source -Destination $Destination -Force
                } finally {
                    $ErrorActionPreference = $prevEap
                }
            } else {
                [System.IO.File]::Move($Source, $Destination)
            }
            return
        } catch {
            $ex = $_.Exception
            $lockInfo = Test-1CWinLockException $ex
            if ($lockInfo.IsLock -and $attempt -le $RetryDelaysMs.Count) {
                Start-Sleep -Milliseconds $RetryDelaysMs[$attempt - 1]
                continue
            }
            if ($lockInfo.IsLock) {
                $holders = @(Get-1CPathLockHolders -Path $Source)
                if ($holders.Count -eq 0 -and (Test-Path -LiteralPath $Destination)) {
                    $holders = @(Get-1CPathLockHolders -Path $Destination)
                }
                $msg = Format-1CFsLockError -Operation $Operation -SourcePath $Source -DestinationPath $Destination -Exception $ex -Attempts $attempt -Holders $holders
                throw [System.IO.IOException]::new($msg, (Get-1CRootException $ex))
            }
            throw
        }
    }
}

function Copy-1CFileWithLockDiag {
    param(
        [Parameter(Mandatory = $true)][string]$Source,
        [Parameter(Mandatory = $true)][string]$Destination,
        [bool]$Overwrite = $true,
        [int[]]$RetryDelaysMs = @(100, 200, 400, 800, 1000)
    )
    $attempt = 0
    while ($true) {
        $attempt++
        try {
            [System.IO.File]::Copy($Source, $Destination, $Overwrite)
            return
        } catch {
            $ex = $_.Exception
            $lockInfo = Test-1CWinLockException $ex
            if ($lockInfo.IsLock -and $attempt -le $RetryDelaysMs.Count) {
                Start-Sleep -Milliseconds $RetryDelaysMs[$attempt - 1]
                continue
            }
            if ($lockInfo.IsLock) {
                $holders = @(Get-1CPathLockHolders -Path $Destination)
                if ($holders.Count -eq 0) { $holders = @(Get-1CPathLockHolders -Path $Source) }
                $msg = Format-1CFsLockError -Operation 'копирование/перезапись файла' -SourcePath $Source -DestinationPath $Destination -Exception $ex -Attempts $attempt -Holders $holders
                throw [System.IO.IOException]::new($msg, (Get-1CRootException $ex))
            }
            throw
        }
    }
}

function Remove-1CPathWithLockDiag {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [switch]$Recurse,
        [string]$Operation,
        [int[]]$RetryDelaysMs = @(100, 200, 400, 800, 1000)
    )
    if (-not $Operation) {
        $Operation = if ($Recurse) { 'удаление каталога' } else { 'удаление файла' }
    }
    $attempt = 0
    while ($true) {
        $attempt++
        try {
            Remove-Item -LiteralPath $Path -Recurse:$Recurse -Force -ErrorAction Stop
            return
        } catch {
            $ex = $_.Exception
            $lockInfo = Test-1CWinLockException $ex
            if ($lockInfo.IsLock -and $attempt -le $RetryDelaysMs.Count) {
                Start-Sleep -Milliseconds $RetryDelaysMs[$attempt - 1]
                continue
            }
            if ($lockInfo.IsLock) {
                $holders = @(Get-1CPathLockHolders -Path $Path)
                $msg = Format-1CFsLockError -Operation $Operation -SourcePath $Path -DestinationPath '' -Exception $ex -Attempts $attempt -Holders $holders
                throw [System.IO.IOException]::new($msg, (Get-1CRootException $ex))
            }
            throw
        }
    }
}

function Write-1CLockHintIfApplicable {
    # Inspect platform / robocopy error output for access/lock failures and, if a process
    # currently holds the target path (file infobase 1Cv8.1CD, output file or directory),
    # print an actionable [hint] naming that process and PID. Never throws.
    [CmdletBinding()]
    param(
        [string]$LogText,
        [string[]]$CandidatePaths
    )
    if ($env:OS -ne 'Windows_NT' -or -not $CandidatePaths) { return }
    $lockPattern = '(?i)(заблокирован|блокировк|отказано в доступе|занят другим процессом|исключительн\S* блокировк|access.*denied|sharing violation|being used by another process|database is locked|exclusive lock|cannot open file|не удалось открыть файл|невозможно открыть файл|ошибка доступа к файлу)'
    if ($LogText -and ($LogText -notmatch $lockPattern)) { return }
    foreach ($p in $CandidatePaths) {
        if (-not $p) { continue }
        $holders = @(Get-1CPathLockHolders -Path $p)
        if ($holders.Count -gt 0) {
            Write-Host "[hint] Путь '$p' занят процессом: $($holders -join ', ')." -ForegroundColor Yellow
            Write-Host "       Закройте указанный процесс (сеанс 1С, Конфигуратор, Проводник, редактор) и повторите операцию." -ForegroundColor Yellow
            return
        }
    }
}

