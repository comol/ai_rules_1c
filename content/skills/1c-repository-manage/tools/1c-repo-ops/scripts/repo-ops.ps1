# repo-ops v1.6 — 1C configuration repository (хранилище конфигурации) operations
# Part of the 1c-repository-manage skill (1c-rules).
# Conventions follow 1c-metadata-manage/tools/1c-db-ops (encoding fallback,
# non-interactive launch, secret masking, exit-0 log-lie detection, /DumpResult).
# v1.1 (2026-11-01) ports the platform-log learnings of upstream db-repo
# (Nikolay-Shirokov/cc-1c-skills, MIT; 478e7489 and later): line-by-line verdict per
# object, root-only capture, owner substitution, received-objects list, connection hints.
# v1.2 (2026-11-12) fixes found on a live repository (8.3.27): diff without -Version
# resolves the head first, a forced unlock that leaves another user's lock in place is
# a failure.
# v1.3 (2026-11-25): -CommentFile, a 600 s default timeout for the operations that are safe
# to repeat, short passwords masked by their key.
# v1.4 (2026-11-29): the printed db-dump-xml command carries -ExecutionPolicy Bypass.
# v1.5 (2026-12-07): history audit (-Operation audit offline or -Operation history -Audit),
# delegated to repo-history-audit.ps1 (adapted from vgtitov/bsl-ai-toolkit v2.10.0, MIT).
# v1.6 (2026-12-07): follow-up /UpdateDBCfg after forced unlock (-SkipDbUpdate to opt out),
# background full configuration update (-Operation update -FullConfig -ConfirmFullUpdate /
# -Background) and offline -Operation job-status -JobDir inspection.
<#
.SYNOPSIS
    Операции с хранилищем конфигурации 1С в пакетном режиме Конфигуратора.

.DESCRIPTION
    Единственная санкционированная точка выполнения команд хранилища
    (/ConfigurationRepository*) в наборе 1c-rules. Скрипт инкапсулирует то, что
    теряет ad-hoc командная строка: точный XML списка объектов, кодировки /Out,
    ложный код возврата 0, построчный разбор лога захвата / помещения, маскирование
    паролей, запрет операций над всей конфигурацией и двойное подтверждение -force.

    Параметры подключения по умолчанию читаются из .dev.env (поиск вверх от
    текущего каталога): PLATFORM_PATH, INFOBASE_KIND, INFOBASE_PATH, INFOBASE_ROLE,
    IB_USER, IB_PASSWORD, REPOSITORY_PATH, REPOSITORY_USER, REPOSITORY_PASSWORD,
    REPOSITORY_ALLOW_FORCE, EXPORT_PATH. Явные параметры скрипта имеют приоритет.

.PARAMETER Operation
    status     — отчёт по последней версии хранилища (проверка подключения)
    history    — отчёт по истории версий (BeginVersion/EndVersion/GroupBy; с -Audit — аудит)
    audit      — офлайн-аудит готового файла /ConfigurationRepositoryReport (-ReportFile)
    diff       — сравнение основной конфигурации с версией хранилища
    lock       — захват точного списка объектов
    update     — получение точного списка объектов из хранилища (или всей конфигурации в фоне с -FullConfig -ConfirmFullUpdate)
    job-status — проверка статуса и итогового вердикта фонового получения (-JobDir)
    commit     — помещение точного списка объектов (Comment обязателен)
    unlock     — отмена захвата точного списка объектов (с -Force также обновляет БД отдельным /UpdateDBCfg, если не указан -SkipDbUpdate)
    dump       — выгрузка версии хранилища в CF/CFE

.PARAMETER Objects
    Точные полные имена метаданных (Справочник.Номенклатура,
    Document.SalesOrder). Обязателен для lock/commit/unlock/update, опционален
    для diff. Пустой список и `*` запрещены: без -Objects платформа применяет
    операцию ко ВСЕЙ конфигурации. Корень «Конфигурация» допустим только сам по
    себе (без -IncludeChildObjects): он нужен, чтобы добавить объект верхнего
    уровня. Реквизит, табличная часть, измерение, ресурс заменяются владельцем.

.EXAMPLE
    .\repo-ops.ps1 -Operation status

.EXAMPLE
    .\repo-ops.ps1 -Operation lock -Objects "Справочник.Номенклатура,Документ.ЗаказКлиента"

.EXAMPLE
    .\repo-ops.ps1 -Operation lock -Objects "Конфигурация"

.EXAMPLE
    .\repo-ops.ps1 -Operation commit -Objects "Справочник.Номенклатура" -Comment "Задача 123: новый реквизит"

.EXAMPLE
    .\repo-ops.ps1 -Operation commit -Objects "Справочник.Номенклатура" -CommentFile "C:\Temp\comment.txt"
#>

[CmdletBinding(PositionalBinding=$false)]
param(
    # Not Mandatory: a mandatory parameter is prompted for interactively, which hangs a
    # batch launch. The empty value is checked below.
    [Parameter(Mandatory=$false)]
    [ValidateSet("status", "history", "audit", "diff", "lock", "update", "job-status", "commit", "unlock", "dump")]
    [string]$Operation,

    [Parameter(Mandatory=$false)]
    [string[]]$Objects = @(),

    [Parameter(Mandatory=$false)]
    [string]$Comment,

    # UTF-8 text file with the commit comment: Windows PowerShell 5.1 drops the quotes of a
    # -Comment value passed through powershell -File and breaks on a multi-line one.
    [Parameter(Mandatory=$false)]
    [string]$CommentFile,

    # -1 = latest version: -v is omitted (the platform takes the head); diff reads the head
    # number first, because /CompareCfg requires -SecondVersion for the repository side
    [Parameter(Mandatory=$false)]
    [int]$Version = -1,

    # history bounds; 0 = unset (key omitted). status always reports -NBegin -1.
    [Parameter(Mandatory=$false)]
    [int]$BeginVersion = 0,

    [Parameter(Mandatory=$false)]
    [int]$EndVersion = 0,

    [Parameter(Mandatory=$false)]
    [ValidateSet("", "version", "object", "comment")]
    [string]$GroupBy = "",

    [Parameter(Mandatory=$false)]
    [switch]$IncludeChildObjects,

    [Parameter(Mandatory=$false)]
    [switch]$Revised,

    [Parameter(Mandatory=$false)]
    [switch]$KeepLocked,

    # Force is double-gated: REPOSITORY_ALLOW_FORCE=true in .dev.env AND the
    # per-call confirmation switch. Both must be present.
    [Parameter(Mandatory=$false)]
    [switch]$Force,

    [Parameter(Mandatory=$false)]
    [switch]$ConfirmForce,

    # unlock -Force discards other people's / local uncommitted changes — its
    # confirmation switch is named after the consequence, not the mechanism.
    [Parameter(Mandatory=$false)]
    [switch]$ConfirmDiscardChanges,

    # unlock -Force normally follows up with a separate /UpdateDBCfg launch so the DB
    # configuration does not keep discarded changes; pass -SkipDbUpdate to opt out.
    [Parameter(Mandatory=$false)]
    [switch]$SkipDbUpdate,

    # Full configuration update from repository: explicitly gated, always launched in
    # background (never blocks synchronously). -Background can also detach a large
    # -Objects update; -JobDir inspects a background job via -Operation job-status.
    [Parameter(Mandatory=$false)]
    [switch]$FullConfig,

    [Parameter(Mandatory=$false)]
    [switch]$ConfirmFullUpdate,

    [Parameter(Mandatory=$false)]
    [switch]$Background,

    [Parameter(Mandatory=$false)]
    [string]$JobDir,

    # dump target (.cf / .cfe)
    [Parameter(Mandatory=$false)]
    [string]$OutputFile,

    # report target for status/history/diff; default: %TEMP%\1c-repo-reports\<op>-<stamp>.txt (kept)
    [Parameter(Mandatory=$false)]
    [string]$ReportFile,

    # how much of the report to print inline; the full file always stays on disk
    [Parameter(Mandatory=$false)]
    [int]$MaxReportChars = 16000,

    # On expiry the Designer process is killed and exit is 1; 0 = no timeout. Not given:
    # 600 for status / history / lock / unlock (short and safe to repeat), no timeout for
    # diff / update / commit / dump - they take as long as the configuration is large, and
    # killing a commit half-way leaves its result unknown.
    [Parameter(Mandatory=$false)]
    [int]$TimeoutSeconds = 0,

    # connection overrides (.dev.env wins otherwise)
    [Parameter(Mandatory=$false)]
    [string]$V8Path,

    [Parameter(Mandatory=$false)]
    [string]$InfoBasePath,

    [Parameter(Mandatory=$false)]
    [string]$InfoBaseServer,

    [Parameter(Mandatory=$false)]
    [string]$InfoBaseRef,

    [Parameter(Mandatory=$false)]
    [string]$UserName,

    [Parameter(Mandatory=$false)]
    [string]$Password,

    [Parameter(Mandatory=$false)]
    [string]$UnlockCode,

    [Parameter(Mandatory=$false)]
    [string]$RepositoryPath,

    [Parameter(Mandatory=$false)]
    [string]$RepositoryUser,

    [Parameter(Mandatory=$false)]
    [string]$RepositoryPassword,

    # extension repository (adds -Extension to /ConfigurationRepository* commands)
    [Parameter(Mandatory=$false)]
    [string]$Extension,

    # history audit switches (with -Operation history -Audit or -Operation audit -ReportFile)
    [Parameter(Mandatory=$false)]
    [switch]$Audit,

    [Parameter(Mandatory=$false)]
    [string]$Since,

    [Parameter(Mandatory=$false)]
    [string]$TicketPattern = '[A-Z][A-Z0-9]+-\d+',

    [Parameter(Mandatory=$false)]
    [string]$ApprovedTasksFile,

    [Parameter(Mandatory=$false)]
    [int]$MassThreshold = 100,

    [Parameter(Mandatory=$false)]
    [string]$MarkdownOut,

    [Parameter(Mandatory=$false)]
    [switch]$Json,

    [Parameter(Mandatory=$false)]
    [switch]$FailOnFindings
)

# An unhandled error inside try/finally without catch ended the script with exit 0 —
# a false success without the platform ever running. Any such error is exit 1.
trap { Write-Host "Error: $($_.Exception.Message) ($($_.InvocationInfo.ScriptName):$($_.InvocationInfo.ScriptLineNumber))" -ForegroundColor Red; exit 1 }

$OutputEncoding = [System.Text.Encoding]::UTF8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

if (-not $Operation) {
    Write-Host "Error: -Operation is required (status, history, audit, diff, lock, update, job-status, commit, unlock, dump)" -ForegroundColor Red
    exit 1
}

# --- .dev.env (self-contained copy of the DevEnv contract: nearest file walking
# up, '' when absent, quotes stripped, never throws) ---
function Resolve-TargetFullPath {
    param([string]$Path, [string]$BaseDir)
    if ([string]::IsNullOrWhiteSpace($Path)) { return '' }
    $p = $Path.Trim()
    if ($p -notmatch '^([A-Za-z]:[\\/]|[\\/]{2})') {
        $base = if ($BaseDir) { $BaseDir.Trim() } else { (Get-Location).ProviderPath }
        if ($base -and $base -notmatch '^([A-Za-z]:[\\/]|[\\/]{2})') {
            $base = [System.IO.Path]::Combine((Get-Location).ProviderPath, $base)
        }
        try { if ($base) { $base = [System.IO.Path]::GetFullPath($base) } } catch {}
        if ($base) {
            if ($p -match '^[\\/]') {
                $root = [System.IO.Path]::GetPathRoot($base)
                $p = if ($root) { $root.TrimEnd('\', '/') + $p } else { [System.IO.Path]::Combine($base, $p.TrimStart('\', '/')) }
            } elseif ($p -notmatch '^[A-Za-z]:') {
                $p = [System.IO.Path]::Combine($base, $p)
            }
        }
    }
    try { $p = [System.IO.Path]::GetFullPath($p) } catch {}
    while ($p.Length -gt 3 -and ($p[-1] -eq '\' -or $p[-1] -eq '/')) { $p = $p.Substring(0, $p.Length - 1) }
    return $p
}

function Find-DevEnvFile {
    param([string]$StartDir)
    $dir = if ($StartDir) { Resolve-TargetFullPath -Path $StartDir } else { (Get-Location).ProviderPath }
    for ($i = 0; $i -lt 20 -and $dir; $i++) {
        $candidate = Join-Path $dir '.dev.env'
        if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
        $parent = Split-Path $dir -Parent
        if (-not $parent -or $parent -eq $dir) { break }
        $dir = $parent
    }
    return $null
}

function Get-DevEnvValueFromFile {
    param(
        [Parameter(Mandatory = $true)][string]$File,
        [Parameter(Mandatory = $true)][string]$Name,
        [switch]$PreserveInnerSpace
    )
    try {
        if (-not $File -or -not (Test-Path -LiteralPath $File -PathType Leaf)) { return '' }
        foreach ($line in (Get-Content -LiteralPath $File -Encoding UTF8 -ErrorAction Stop)) {
            if ([string]::IsNullOrWhiteSpace($line)) { continue }
            $trim = $line.TrimStart()
            if ($trim.StartsWith('#')) { continue }
            if ($trim -match '^([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$') {
                if ($Matches[1] -ne $Name) { continue }
                $val = $Matches[2].Trim()
                if ($val.Length -ge 2 -and
                    (($val.StartsWith('"') -and $val.EndsWith('"')) -or
                     ($val.StartsWith("'") -and $val.EndsWith("'")))) {
                    $val = $val.Substring(1, $val.Length - 2)
                    if (-not $PreserveInnerSpace) { $val = $val.Trim() }
                }
                return $val
            }
        }
    } catch { }
    return ''
}

function Get-DevEnvValue {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [switch]$PreserveInnerSpace
    )
    $file = Find-DevEnvFile
    if (-not $file) { return '' }
    return (Get-DevEnvValueFromFile -File $file -Name $Name -PreserveInnerSpace:$PreserveInnerSpace)
}

function Split-DevEnvArgList {
    param([string]$Raw)
    if (-not $Raw) { return @() }
    $items = New-Object System.Collections.Generic.List[string]
    $sb = New-Object System.Text.StringBuilder
    $inDouble = $false
    $inSingle = $false
    $i = 0
    while ($i -lt $Raw.Length) {
        $ch = $Raw[$i]
        if ($ch -eq '"' -and -not $inSingle) {
            if ($inDouble -and ($i + 1) -lt $Raw.Length -and $Raw[$i + 1] -eq '"') {
                [void]$sb.Append('""')
                $i += 2
                continue
            }
            $inDouble = -not $inDouble
            [void]$sb.Append($ch)
            $i++
            continue
        }
        if ($ch -eq "'" -and -not $inDouble) {
            $inSingle = -not $inSingle
            [void]$sb.Append($ch)
            $i++
            continue
        }
        if ($ch -eq ',' -and -not $inDouble -and -not $inSingle) {
            $tok = $sb.ToString().Trim()
            if ($tok -ne '') { [void]$items.Add($tok) }
            $sb.Length = 0
            $i++
            continue
        }
        [void]$sb.Append($ch)
        $i++
    }
    $last = $sb.ToString().Trim()
    if ($last -ne '') { [void]$items.Add($last) }
    return @($items.ToArray())
}

function ConvertFrom-InfoBaseSpec {
    param([string]$PathValue, [string]$KindValue, [string]$BaseDir)
    $raw = if ($null -eq $PathValue) { '' } else { $PathValue.Trim() }
    if (-not $raw) { return @{ Kind = ''; FilePath = ''; Server = ''; Ref = '' } }
    if ($raw.Length -ge 2 -and $raw[0] -eq $raw[-1] -and ($raw[0] -eq '"' -or $raw[0] -eq "'")) {
        $raw = $raw.Substring(1, $raw.Length - 2).Trim()
    }
    if (-not $raw) { return @{ Kind = ''; FilePath = ''; Server = ''; Ref = '' } }
    $fileVal = $null
    if ($raw -match '^(?i)(?:^|;)\s*File\s*=\s*"([^"]+)"(?:\s*;|\s*$)') { $fileVal = $Matches[1].Trim() }
    elseif ($raw -match '^(?i)(?:^|;)\s*File\s*=\s*([^;"'']+)(?:\s*;|\s*$)') { $fileVal = $Matches[1].Trim() }
    if ($null -ne $fileVal) {
        $fp = Resolve-TargetFullPath -Path $fileVal -BaseDir $BaseDir
        return @{ Kind = 'file'; FilePath = $fp; Server = ''; Ref = '' }
    }
    $mSrv = [regex]::Match($raw, '(?i)(?:^|;)\s*Srvr\s*=\s*"?([^";]+)"?')
    $mRef = [regex]::Match($raw, '(?i)(?:^|;)\s*Ref\s*=\s*"?([^";]+)"?')
    if ($mSrv.Success -and $mRef.Success) {
        return @{ Kind = 'server'; FilePath = ''; Server = $mSrv.Groups[1].Value.Trim(); Ref = $mRef.Groups[1].Value.Trim() }
    }
    $k = if ($KindValue) { $KindValue.Trim().ToLowerInvariant() } else { 'file' }
    if ($k -eq 'server') {
        $parts = $raw -split '[\\/]', 2
        if ($parts.Count -eq 2 -and $parts[0].Trim() -and $parts[1].Trim()) {
            return @{ Kind = 'server'; FilePath = ''; Server = $parts[0].Trim(); Ref = $parts[1].Trim() }
        }
        return @{ Kind = ''; FilePath = ''; Server = ''; Ref = '' }
    }
    $fp = Resolve-TargetFullPath -Path $raw -BaseDir $BaseDir
    return @{ Kind = 'file'; FilePath = $fp; Server = ''; Ref = '' }
}

function Find-DevEnvForTarget {
    param([string]$TargetFile, [string]$TargetServer, [string]$TargetRef, [string]$StartDir)
    $baseDir = if ($StartDir) { Resolve-TargetFullPath -Path $StartDir } else { (Get-Location).ProviderPath }
    $resolvedTargetFile = if ($TargetFile) { Resolve-TargetFullPath -Path $TargetFile -BaseDir $baseDir } else { '' }
    $checkFile = {
        param([string]$EnvPath)
        $ep = Get-DevEnvValueFromFile -File $EnvPath -Name 'INFOBASE_PATH'
        if (-not $ep) { return 'unbound' }
        $ek = Get-DevEnvValueFromFile -File $EnvPath -Name 'INFOBASE_KIND'
        $spec = ConvertFrom-InfoBaseSpec -PathValue $ep -KindValue $ek -BaseDir (Split-Path $EnvPath -Parent)
        if (-not $spec.Kind) { return 'mismatch' }
        if ($TargetServer -and $TargetRef) {
            if ($spec.Kind -eq 'server' -and
                $spec.Server.Equals($TargetServer.Trim(), [System.StringComparison]::OrdinalIgnoreCase) -and
                $spec.Ref.Equals($TargetRef.Trim(), [System.StringComparison]::OrdinalIgnoreCase)) { return 'match' }
            return 'mismatch'
        }
        if ($resolvedTargetFile) {
            if ($spec.Kind -eq 'file' -and $spec.FilePath.Equals($resolvedTargetFile, [System.StringComparison]::OrdinalIgnoreCase)) { return 'match' }
            return 'mismatch'
        }
        return 'mismatch'
    }
    $cwdEnv = Find-DevEnvFile -StartDir $baseDir
    if ($resolvedTargetFile) {
        $d = $resolvedTargetFile
        for ($i = 0; $i -lt 20 -and $d; $i++) {
            $cand = Join-Path $d '.dev.env'
            if (Test-Path -LiteralPath $cand -PathType Leaf) {
                if ((& $checkFile $cand) -eq 'match') { return @{ State = 'match'; File = $cand } }
                break
            }
            $parent = Split-Path $d -Parent
            if (-not $parent -or $parent -eq $d) { break }
            $d = $parent
        }
    }
    if (-not $cwdEnv) { return @{ State = 'none'; File = $null } }
    return @{ State = (& $checkFile $cwdEnv); File = $cwdEnv }
}

function ConvertFrom-UnlockTokenValue {
    param([string]$Raw)
    if ($null -eq $Raw) { return @{ Valid = $false; Value = ''; Duplicate = $false } }
    $s = $Raw.Trim()
    if ($s.Length -eq 0) { return @{ Valid = $false; Value = ''; Duplicate = $false } }
    if ($s[0] -eq '"') {
        $sb = New-Object System.Text.StringBuilder
        $closed = $false
        $i = 1
        while ($i -lt $s.Length) {
            if ($s[$i] -eq '"') {
                if (($i + 1) -lt $s.Length -and $s[$i + 1] -eq '"') { [void]$sb.Append('"'); $i += 2; continue }
                $closed = $true; $i++; break
            }
            [void]$sb.Append($s[$i]); $i++
        }
        if (-not $closed) { return @{ Valid = $false; Value = ''; Duplicate = $false } }
        $tail = $s.Substring($i).Trim()
        if ($tail.Length -gt 0) { return @{ Valid = $false; Value = ''; Duplicate = ($tail -match '(?i)(?:^|\s)/UC') } }
        $val = $sb.ToString()
        if ([string]::IsNullOrWhiteSpace($val)) { return @{ Valid = $false; Value = ''; Duplicate = $false } }
        return @{ Valid = $true; Value = $val; Duplicate = $false }
    }
    if ($s.Length -ge 2 -and $s[0] -eq "'" -and $s[-1] -eq "'") {
        $val = $s.Substring(1, $s.Length - 2)
        if ([string]::IsNullOrWhiteSpace($val)) { return @{ Valid = $false; Value = ''; Duplicate = $false } }
        return @{ Valid = $true; Value = $val; Duplicate = $false }
    }
    if ($s -eq "'" -or $s -eq '"') { return @{ Valid = $false; Value = ''; Duplicate = $false } }
    if ($s -match '(?i)(?:^|\s)/UC') { return @{ Valid = $false; Value = ''; Duplicate = $true } }
    return @{ Valid = $true; Value = $s; Duplicate = $false }
}

function Split-UnlockCodeFromArgs {
    param([string[]]$ArgList, [string]$SourceLabel = 'PLATFORM_ARGS')
    $ucValues = New-Object System.Collections.Generic.List[string]
    $count = if ($ArgList) { $ArgList.Count } else { 0 }
    $i = 0
    while ($i -lt $count) {
        $tok = [string]$ArgList[$i]
        $checkTok = $tok.Trim()
        if ($checkTok.Length -ge 5 -and $checkTok[0] -eq '"' -and $checkTok[-1] -eq '"' -and
            $checkTok.Substring(1, 3).Equals('/UC', [System.StringComparison]::OrdinalIgnoreCase)) {
            $checkTok = $checkTok.Substring(1, $checkTok.Length - 2)
        }
        if ($checkTok.Length -ge 3 -and $checkTok.Substring(0, 3).Equals('/UC', [System.StringComparison]::OrdinalIgnoreCase)) {
            $rest = $checkTok.Substring(3)
            if ($rest.Length -eq 0) {
                if (($i + 1) -ge $count) { return @{ Found = $false; Value = ''; Error = "/UC in $SourceLabel is missing a value (use -UnlockCode or .dev.env IB_UNLOCK_CODE)" } }
                $nextRaw = [string]$ArgList[$i + 1]
                $nextTrim = $nextRaw.Trim()
                if (-not $nextTrim -or $nextTrim.StartsWith('/') -or $nextTrim.StartsWith('-')) {
                    $msg = if ($nextTrim -match '(?i)^/UC') { "duplicate /UC in $SourceLabel (pass a single unlock code via -UnlockCode or .dev.env IB_UNLOCK_CODE)" } else { "/UC in $SourceLabel is missing a value (use -UnlockCode or .dev.env IB_UNLOCK_CODE)" }
                    return @{ Found = $false; Value = ''; Error = $msg }
                }
                $parsed = ConvertFrom-UnlockTokenValue $nextRaw
                if (-not $parsed.Valid) {
                    $msg = if ($parsed.Duplicate) { "duplicate /UC in $SourceLabel (pass a single unlock code via -UnlockCode or .dev.env IB_UNLOCK_CODE)" } else { "/UC in $SourceLabel has an empty or malformed value (use -UnlockCode or .dev.env IB_UNLOCK_CODE)" }
                    return @{ Found = $false; Value = ''; Error = $msg }
                }
                [void]$ucValues.Add($parsed.Value)
                $i += 2; continue
            }
            if ([char]::IsWhiteSpace($rest[0])) {
                $afterWs = $rest.Trim()
                if (-not $afterWs -or $afterWs.StartsWith('/') -or $afterWs.StartsWith('-')) {
                    $msg = if ($afterWs -match '(?i)^/UC') { "duplicate /UC in $SourceLabel (pass a single unlock code via -UnlockCode or .dev.env IB_UNLOCK_CODE)" } else { "/UC in $SourceLabel is missing a value (use -UnlockCode or .dev.env IB_UNLOCK_CODE)" }
                    return @{ Found = $false; Value = ''; Error = $msg }
                }
                $parsed = ConvertFrom-UnlockTokenValue $afterWs
                if (-not $parsed.Valid) {
                    $msg = if ($parsed.Duplicate) { "duplicate /UC in $SourceLabel (pass a single unlock code via -UnlockCode or .dev.env IB_UNLOCK_CODE)" } else { "/UC in $SourceLabel has an empty or malformed value (use -UnlockCode or .dev.env IB_UNLOCK_CODE)" }
                    return @{ Found = $false; Value = ''; Error = $msg }
                }
                [void]$ucValues.Add($parsed.Value)
                $i++; continue
            }
            $parsed = ConvertFrom-UnlockTokenValue $rest
            if (-not $parsed.Valid) {
                $msg = if ($parsed.Duplicate) { "duplicate /UC in $SourceLabel (pass a single unlock code via -UnlockCode or .dev.env IB_UNLOCK_CODE)" } else { "/UC in $SourceLabel has an empty or malformed value (use -UnlockCode or .dev.env IB_UNLOCK_CODE)" }
                return @{ Found = $false; Value = ''; Error = $msg }
            }
            [void]$ucValues.Add($parsed.Value)
            $i++; continue
        }
        if ($checkTok -match '(?i)\s/UC(?:\s|"|''|\S|$)') {
            return @{ Found = $false; Value = ''; Error = "/UC in $SourceLabel must be passed via -UnlockCode or .dev.env IB_UNLOCK_CODE" }
        }
        $i++
    }
    if ($ucValues.Count -gt 1) {
        return @{ Found = $false; Value = ''; Error = "duplicate /UC in $SourceLabel (pass a single unlock code via -UnlockCode or .dev.env IB_UNLOCK_CODE)" }
    }
    return @{ Found = ($ucValues.Count -eq 1); Value = if ($ucValues.Count -eq 1) { $ucValues[0] } else { '' }; Error = '' }
}

# --- Shared helpers (same contracts as 1c-db-ops) ---
function Protect-Secrets {
    # Redact secrets from display command lines, logs and error output. Secret keys (/P,
    # /UC, /ConfigurationRepositoryP, -UnlockCode, Pwd=) are masked by key at any length.
    # Passed literal secrets are also replaced (including 1C doubled-quote form) from 4
    # characters on so echoed unlock codes/passwords cannot leak while 1-3 char digits stay safe.
    param([string]$Text, [string[]]$Secrets)
    if (-not $Text) { return $Text }
    $Text = [regex]::Replace($Text, '(?i)((?:^|[\s"''])/(?:ConfigurationRepository)?(?:P|UC|WSP|AWSP)")(?:[^"]|"")*(?=")', '$1***')
    $Text = [regex]::Replace($Text, '(?i)((?:^|[\s"''])/UC'')[^'']*(?='')', '$1***')
    $Text = [regex]::Replace($Text, '(?i)((?:^|[\s"''])/UC)(?!")(?!'')\S+', '$1***')
    $Text = [regex]::Replace($Text, '(?i)((?:^|[\s"''])/UC\s+)(?:"(?:[^"]|"")*"|''[^'']*''|\S+)', '$1***')
    $Text = [regex]::Replace($Text, '(?i)((?:^|\s)-UnlockCode\s+)(?:"(?:[^"]|"")*"|''[^'']*''|\S+)', '$1***')
    $Text = [regex]::Replace($Text, '(?i)((?:^|[;\s])(?:Pwd|Password)\s*=\s*"?)[^;"\s]+', '$1***')
    $forms = @(foreach ($s in $Secrets) { if ($s -and $s.Length -ge 4) { $s; if ($s.Contains('"')) { $s.Replace('"', '""') } } }) | Sort-Object -Property Length -Descending
    foreach ($f in $forms) { $Text = $Text.Replace($f, '***') }
    return $Text
}

function ConvertTo-QuotedText {
    # Free text (user, password, comment) framed in quotes for the 1cv8 command line.
    # 1C reads a doubled quote inside the value as one; a lone quote ends the value, and the
    # rest is dropped silently (upstream measurement 2026-11-14 on the repository -comment).
    # A backslash before a quote is not an escape.
    param([string]$Value)
    return '"' + $Value.Replace('"', '""') + '"'
}

function ConvertTo-CleanPath {
    param([string]$Value, [string]$ParamName)
    if (-not $Value) { return $Value }
    $v = $Value.Trim()
    if ($v.Length -ge 2 -and $v[0] -eq $v[-1] -and ($v[0] -eq '"' -or $v[0] -eq "'")) {
        $v = $v.Substring(1, $v.Length - 2).Trim()
    }
    if ($ParamName -in @('-InfoBasePath', 'INFOBASE_PATH') -and $v -match '^(?i)File\s*=') {
        if ($v -match '^(?i)File\s*=\s*"([^"]+)"\s*;?$') {
            $v = $Matches[1].Trim()
        } elseif ($v -match '^(?i)File\s*=\s*([^;"'']+)\s*;?$') {
            $v = $Matches[1].Trim()
        } else {
            Write-Host "Error: $ParamName expects a file infobase directory path (or bare File=`"...`"), not a compound connection string: $Value" -ForegroundColor Red
            exit 1
        }
    }
    while ($v.Length -gt 3 -and ($v[-1] -eq '\' -or $v[-1] -eq '/') -and $v -notmatch '^[A-Za-z][A-Za-z0-9+.-]*://$') {
        $v = $v.Substring(0, $v.Length - 1)
    }
    if ($v.Contains('"')) {
        Write-Host "Error: $ParamName contains a quote character: $Value" -ForegroundColor Red
        exit 1
    }
    return $v
}

function Resolve-InfoBasePath {
    # The platform resolves a relative /F path against its own current directory, which a
    # PowerShell Set-Location does not change. A relative infobase path is anchored at the
    # project root (the .dev.env directory), else at the working directory. "C:x" (relative
    # to drive C's current directory) is refused: its meaning differs per process.
    param([string]$Path)
    if (-not $Path) { return $Path }
    if ($Path -match '^[A-Za-z]:(?![\\/])') {
        Write-Host "Error: infobase path '$Path' is relative to the current directory of drive $($Path.Substring(0, 2)) - use a full path" -ForegroundColor Red
        exit 1
    }
    if ($Path -notmatch '^([A-Za-z]:[\\/]|[\\/]{2})') {
        $base = (Get-Location).ProviderPath
        $envFile = Find-DevEnvFile
        if ($envFile) { $base = [System.IO.Path]::GetDirectoryName($envFile) }
        $joined = if ($Path -match '^[\\/]') { [System.IO.Path]::GetPathRoot($base).TrimEnd('\', '/') + $Path }
            else { [System.IO.Path]::Combine($base, $Path) }
        $Path = [System.IO.Path]::GetFullPath($joined)
    }
    while ($Path.Length -gt 3 -and ($Path[-1] -eq '\' -or $Path[-1] -eq '/')) { $Path = $Path.Substring(0, $Path.Length - 1) }
    return $Path
}

function Get-ExitAnnotation {
    param([int]$Code)
    $win = @{
        -1073741819 = "0xC0000005 (access violation)"
        -1073741515 = "0xC0000135 (missing DLL)"
        -1073740791 = "0xC0000409 (stack overrun)"
    }
    if ($win.ContainsKey($Code)) {
        return " — abnormal termination, exception $($win[$Code]); repository locks may be left half-applied; run -Operation status before retrying"
    }
    return ""
}

function ConvertFrom-PlatformBytes {
    # Strict UTF-8 first, cp866 fallback — guessing outright mangles Cyrillic.
    param([byte[]]$Bytes)
    if (-not $Bytes -or $Bytes.Length -eq 0) { return '' }
    try {
        $strict = New-Object System.Text.UTF8Encoding($false, $true)
        return $strict.GetString($Bytes)
    } catch {
        return [System.Text.Encoding]::GetEncoding(866).GetString($Bytes)
    }
}

function Read-PlatformTextFile {
    # /Out logs and txt reports: BOM decides when present; otherwise strict UTF-8
    # with cp1251 fallback (older platforms write ANSI). Uses FileShare.ReadWrite|Delete so
    # in-progress logs can be read while 1cv8.exe still holds the file open.
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    $fs = $null
    $ms = $null
    try {
        $share = [System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete
        $fs = New-Object System.IO.FileStream($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, $share)
        $ms = New-Object System.IO.MemoryStream
        $fs.CopyTo($ms)
        $bytes = $ms.ToArray()
    } finally {
        if ($ms) { $ms.Dispose() }
        if ($fs) { $fs.Dispose() }
    }
    if ($bytes.Length -eq 0) { return '' }
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        return [System.Text.Encoding]::UTF8.GetString($bytes, 3, $bytes.Length - 3)
    }
    if ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) {
        return [System.Text.Encoding]::Unicode.GetString($bytes, 2, $bytes.Length - 2)
    }
    try {
        $strict = New-Object System.Text.UTF8Encoding($false, $true)
        return $strict.GetString($bytes)
    } catch {
        return [System.Text.Encoding]::GetEncoding(1251).GetString($bytes)
    }
}

function Start-PlatformProcessBackground {
    # Truly detached launch for long-running repository updates: CreateProcessW with
    # bInheritHandles = false guarantees the child never inherits the caller's redirected
    # stdout/stderr pipes (Start-Process -RedirectStandard* sets bInheritHandles = true,
    # which blocks AI agent harnesses and CI runners until 1cv8 exits). Falls back to
    # Start-Process without stream redirection (UseShellExecute = true) if Add-Type is blocked.
    param([string]$Exe, [string[]]$ProcArgs)
    $argLine = $ProcArgs -join ' '
    $procName = [System.IO.Path]::GetFileNameWithoutExtension($Exe)

    $useWin32 = $false
    if ($env:OS -eq 'Windows_NT') {
        if (([System.Management.Automation.PSTypeName]'OneCRepoDetachedLauncher').Type) {
            $useWin32 = $true
        } else {
            try {
                Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;

public static class OneCRepoDetachedLauncher {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct STARTUPINFO {
        public int cb;
        public string lpReserved, lpDesktop, lpTitle;
        public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
        public short wShowWindow, cbReserved2;
        public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct PROCESS_INFORMATION {
        public IntPtr hProcess, hThread;
        public int dwProcessId, dwThreadId;
    }
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool CreateProcessW(
        string lpApplicationName, StringBuilder lpCommandLine,
        IntPtr lpProcessAttributes, IntPtr lpThreadAttributes,
        bool bInheritHandles, uint dwCreationFlags,
        IntPtr lpEnvironment, string lpCurrentDirectory,
        ref STARTUPINFO lpStartupInfo, out PROCESS_INFORMATION lpProcessInformation);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool GetProcessTimes(
        IntPtr hProcess, out long lpCreationTime, out long lpExitTime,
        out long lpKernelTime, out long lpUserTime);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool CloseHandle(IntPtr hObject);

    public static long[] StartDetached(string exe, string argLine) {
        var si = new STARTUPINFO();
        si.cb = Marshal.SizeOf(typeof(STARTUPINFO));
        var pi = new PROCESS_INFORMATION();
        var cmd = new StringBuilder("\"" + exe + "\" " + argLine);
        const uint CREATE_NO_WINDOW = 0x08000000;
        const uint CREATE_NEW_PROCESS_GROUP = 0x00000200;
        if (!CreateProcessW(exe, cmd, IntPtr.Zero, IntPtr.Zero, false, CREATE_NO_WINDOW | CREATE_NEW_PROCESS_GROUP, IntPtr.Zero, null, ref si, out pi)) {
            throw new Win32Exception(Marshal.GetLastWin32Error());
        }
        long startTicks = 0;
        try {
            long ct, et, kt, ut;
            if (GetProcessTimes(pi.hProcess, out ct, out et, out kt, out ut) && ct > 0) {
                startTicks = DateTime.FromFileTimeUtc(ct).Ticks;
            }
        } finally {
            CloseHandle(pi.hThread);
            CloseHandle(pi.hProcess);
        }
        return new long[] { pi.dwProcessId, startTicks };
    }
}
'@
                $useWin32 = $true
            } catch {
                $useWin32 = $false
            }
        }
    }

    if ($useWin32) {
        $info = [OneCRepoDetachedLauncher]::StartDetached($Exe, $argLine)
        return [pscustomobject]@{
            Id                = [int]$info[0]
            ProcessName       = $procName
            StartTimeUtcTicks = [long]$info[1]
        }
    }

    $p = Start-Process -FilePath $Exe -ArgumentList $argLine -WindowStyle Hidden -PassThru
    $startTicks = 0L
    try { $startTicks = $p.StartTime.ToUniversalTime().Ticks } catch { }
    try { if ($p.ProcessName) { $procName = $p.ProcessName } } catch { }
    return [pscustomobject]@{
        Id                = $p.Id
        ProcessName       = $procName
        StartTimeUtcTicks = $startTicks
    }
}

function Invoke-PlatformProcess {
    # Non-interactive launch: closed stdin makes an auth prompt fast-fail instead
    # of hanging; both pipes are drained async (sequential reads deadlock).
    # The caller pre-quotes tokens the 1C way (File="C:\a b", /N"user").
    param([string]$Exe, [string[]]$ProcArgs, [int]$TimeoutSec)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Exe
    $psi.Arguments = $ProcArgs -join ' '
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $p.StandardInput.Close()
    $outMs = New-Object System.IO.MemoryStream
    $errMs = New-Object System.IO.MemoryStream
    $outTask = $p.StandardOutput.BaseStream.CopyToAsync($outMs)
    $errTask = $p.StandardError.BaseStream.CopyToAsync($errMs)
    $timedOut = $false
    if ($TimeoutSec -gt 0) {
        if (-not $p.WaitForExit($TimeoutSec * 1000)) {
            $timedOut = $true
            try { $p.Kill() } catch { }
            $p.WaitForExit()
        }
    } else {
        $p.WaitForExit()
    }
    # Bounded drain: a grandchild that inherited the pipes (crashpad_handler on 8.5) keeps
    # them open after the Designer exits, and reading to EOF would wait forever. The
    # verdict comes from /Out and /DumpResult; stdout is diagnostics only.
    [void][System.Threading.Tasks.Task]::WaitAll(@($outTask, $errTask), 10000)
    $out = ConvertFrom-PlatformBytes $outMs.ToArray()
    $err = ConvertFrom-PlatformBytes $errMs.ToArray()
    if ($err) { $out += $err }
    return [pscustomobject]@{ Output = $out; ExitCode = $p.ExitCode; TimedOut = $timedOut }
}

function Write-PlatformOutput {
    param([string]$Text)
    if (-not $Text) { return }
    $t = $Text.TrimEnd()
    if (-not $t) { return }
    $limit = 65536
    if ($t.Length -gt $limit) {
        $t = "[... обрезано, показаны последние $limit символов ...]`r`n" + $t.Substring($t.Length - $limit)
    }
    Write-Host "--- Вывод платформы ---"
    Write-Host $t
    Write-Host "--- End ---"
}

# --- Object names ---
# The configuration root: alone it is one object (needed to add or remove a top-level
# object); with child objects it is the WHOLE configuration.
$script:ConfigRootAliases = @('Конфигурация', 'Configuration')

# Parts that are NOT repository objects: they live inside the owner's XML, with no file or
# UUID of their own. Asked for one, the platform answers «Загруженный список объектов пуст»
# without a name or a reason. Forms, templates and commands ARE separate objects.
$script:InlineChildKinds = @(
    'Реквизит', 'Attribute',
    'СтандартныйРеквизит', 'StandardAttribute',
    'РеквизитАдресации', 'AddressingAttribute',
    'ТабличнаяЧасть', 'TabularSection',
    'Измерение', 'Dimension',
    'Ресурс', 'Resource',
    'Графа', 'Column',
    'ЗначениеПеречисления', 'EnumValue',
    'ПризнакУчета', 'ПризнакУчёта', 'AccountingFlag',
    'ПризнакУчетаСубконто', 'ПризнакУчётаСубконто', 'ExtDimensionAccountingFlag'
)

function Test-ConfigRoot {
    param([string]$Name)
    foreach ($a in $script:ConfigRootAliases) { if ($Name -ieq $a) { return $true } }
    return $false
}

function Get-ObjectKey {
    # Matches a requested name with the name the platform prints. The platform ACCEPTS
    # Catalog.Номенклатура but always ANSWERS Справочник.Номенклатура, so only the own
    # names (odd path segments) are compared; they are the same in both spellings.
    param([string]$Name)
    $segs = $Name -split '\.'
    $own = @()
    for ($i = 1; $i -lt $segs.Count; $i += 2) { $own += $segs[$i] }
    if ($own.Count -eq 0) { $own = @($segs[0]) }
    return ($own -join '.').ToLowerInvariant()
}

# --- Platform log, line by line ---
# The exit code does not tell what happened: a lock is not atomic (exit 1 with part of the
# objects captured), and "already locked by you" prints nothing at all. Texts as the
# platform writes them (upstream db-repo, verified on 8.3.24 / 8.3.27).
function Read-RepoLog {
    param([string]$LogText)
    $r = @{
        Locked = @(); LockedByOther = @(); Received = @(); Committed = @()
        Unchanged = @(); Unlocked = @(); NotLocked = @(); Modified = @(); Missing = @()
        EmptyList = $false; HasOperationBlock = $false
    }
    if (-not $LogText) { return $r }
    $inMissing = $false
    foreach ($rawLine in ($LogText -split "`r?`n")) {
        $line = $rawLine.Trim().TrimStart([char]0xFEFF)
        if (-not $line) { $inMissing = $false; continue }
        if ($line -match '^-+\s*Начало операции с хранилищем') { $r.HasOperationBlock = $true; $inMissing = $false; continue }
        if ($line -match '^-+\s*Операция с хранилищем') { $inMissing = $false; continue }
        if ($line -match '^Объекты, отсутствующие в обеих конфигурациях') { $inMissing = $true; continue }
        if ($inMissing) { $r.Missing += $line; continue }
        if ($line -match 'Загруженный список объектов пуст') { $r.EmptyList = $true }
        elseif ($line -match '^Объект захвачен для редактирования другим пользователем:\s*(.+?)\s*\((.+?)\)\s*$') {
            $r.LockedByOther += [pscustomobject]@{ Name = $Matches[1]; Holder = $Matches[2] }
        }
        elseif ($line -match '^Объект захвачен для редактирования:\s*(.+)$')       { $r.Locked += $Matches[1].Trim() }
        elseif ($line -match '^Объект получен из хранилища:\s*(.+)$')              { $r.Received += $Matches[1].Trim() }
        elseif ($line -match '^Объект помещен в хранилище:\s*(.+)$')               { $r.Committed += $Matches[1].Trim() }
        elseif ($line -match '^Объект не был изменен:\s*(.+)$')                    { $r.Unchanged += $Matches[1].Trim() }
        elseif ($line -match '^Захват объекта отменен:\s*(.+)$')                   { $r.Unlocked += $Matches[1].Trim() }
        elseif ($line -match '^Объект не захвачен для редактирования:\s*(.+)$')    { $r.NotLocked += $Matches[1].Trim() }
        elseif ($line -match "^Объект '(.+?)' был изменен")                        { $r.Modified += $Matches[1] }
    }
    return $r
}

# Long lists: the head inline, the whole list in a file the agent can read.
$script:ListLimit = 20
$script:ReportRoot = Join-Path ([System.IO.Path]::GetTempPath()) "1c-repo-reports"

function Save-NameList {
    param([string[]]$Names, [string]$Key)
    [void][System.IO.Directory]::CreateDirectory($script:ReportRoot)
    $path = Join-Path $script:ReportRoot ("{0}-{1}-{2}.txt" -f $Key, (Get-Date -Format "yyyyMMdd-HHmmss"), (Get-Random))
    [System.IO.File]::WriteAllLines($path, [string[]]$Names, (New-Object System.Text.UTF8Encoding($true)))
    return $path
}

function Write-NameList {
    param([string]$Title, [string[]]$Names, [string]$Color = 'Green', [string]$Key = 'objects')
    if (-not $Names -or $Names.Count -eq 0) { return }
    Write-Host "$Title ($($Names.Count)):" -ForegroundColor $Color
    $limit = [Math]::Min($Names.Count, $script:ListLimit)
    foreach ($n in $Names[0..($limit - 1)]) { Write-Host "  $n" }
    if ($Names.Count -gt $script:ListLimit) {
        Write-Host "  ... and $($Names.Count - $script:ListLimit) more; full list: $(Save-NameList $Names $Key)" -ForegroundColor Yellow
    }
}

function Get-OwnerObjects {
    # Exportable owners of the received names; the root is not exportable by name.
    param([string[]]$Names)
    $owners = New-Object System.Collections.Generic.List[string]
    foreach ($n in $Names) {
        $parts = $n -split '\.'
        if ($parts.Count -lt 2) { continue }
        $owner = "$($parts[0]).$($parts[1])"
        if (-not $owners.Contains($owner)) { $owners.Add($owner) }
    }
    return @($owners)
}

function Write-ReceivedObjects {
    # lock -Revised, update and unlock -Force silently bring newer versions into the
    # infobase. The source files of those objects are now stale: loading them later
    # reverts teammates' changes without any error. Name them, save the list, print the
    # export command — the export itself is not run here (it would overwrite local edits).
    param([string[]]$Received)
    if (-not $Received -or $Received.Count -eq 0) { return }
    Write-Host ""
    Write-NameList "[warning] the infobase configuration changed — objects received from the repository" $Received 'Yellow' 'received-all'
    $owners = Get-OwnerObjects $Received
    if ($owners.Count -gt 0) {
        $listPath = Save-NameList $owners 'received'
        $dumpScript = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\..\..\1c-metadata-manage\tools\1c-db-ops\scripts\db-dump-xml.ps1'))
        if (-not (Test-Path -LiteralPath $dumpScript)) { $dumpScript = 'skills/1c-metadata-manage/tools/1c-db-ops/scripts/db-dump-xml.ps1' }
        $connArg = if ($script:ConnServer) { "-InfoBaseServer `"$($script:ConnServer)`" -InfoBaseRef `"$($script:ConnRef)`"" } else { "-InfoBasePath `"$($script:ConnFile)`"" }
        $exportDir = if ($script:SavedExportPath) { $script:SavedExportPath } else { Get-DevEnvValue 'EXPORT_PATH' }
        if (-not $exportDir) { $exportDir = '<source dir>' }
        Write-Host "Received objects list (one owner per line): $listPath" -ForegroundColor Yellow
        Write-Host "The source files of these objects are older than the infobase now. Re-export them BEFORE editing" -ForegroundColor Yellow
        Write-Host "(docs/repo-sdlc.md -> Source files follow the infobase); loading the old files reverts teammates' changes silently:" -ForegroundColor Yellow
        Write-Host "  powershell -NoProfile -ExecutionPolicy Bypass -File `"$dumpScript`" $connArg -ConfigDir `"$exportDir`" -Mode Partial -ObjectsFile `"$listPath`""
        Write-Host "  (or /getconfigfiles selected-object export with this list). Stop if a file to refresh carries local edits." -ForegroundColor Yellow
    }
    if (@($Received | Where-Object { ($_ -split '\.').Count -eq 1 }).Count -gt 0) {
        Write-Host "The configuration root was received — it is not exportable by name; use an incremental export (/loadfrom1cbase changes)." -ForegroundColor Yellow
    }
}

# --- Verdict for the object operations ---
# Measures "is the requested state reached", not "did anything change". Exit 0 = reached
# (including already-there no-ops); exit 1 = not reached or reached only in part — a
# partial lock is a lock conflict (Safety invariant 3), so it is reported per object.
function Get-RepoVerdict {
    param([string]$Op, [hashtable]$Log, [int]$PlatformExit, [string[]]$Requested = @())

    if ($Log.Missing.Count -gt 0) {
        Write-NameList "Error: objects not found in the configuration" $Log.Missing 'Red' 'missing'
        Write-Host "Possible causes: a typo (Справочник.Номенклатура and Catalog.Номенклатура are both accepted);" -ForegroundColor Yellow
        Write-Host "  the infobase is behind the repository and the object appeared later (update first);" -ForegroundColor Yellow
        Write-Host "  not a repository object (attribute / tabular section / dimension / resource) — name its owner." -ForegroundColor Yellow
        return 1
    }
    if ($Log.EmptyList) {
        Write-Host "Error: the platform answered 'Загруженный список объектов пуст' — none of the names is a repository object it knows." -ForegroundColor Red
        Write-Host "  Check spelling and that the infobase is not behind the repository; parts of an object are locked through their owner." -ForegroundColor Yellow
        return 1
    }

    switch ($Op) {
        'lock' {
            $mentioned = @($Log.Locked | ForEach-Object { Get-ObjectKey $_ }) + @($Log.LockedByOther | ForEach-Object { Get-ObjectKey $_.Name })
            $silent = @($Requested | Where-Object { $mentioned -notcontains (Get-ObjectKey $_) })
            Write-NameList "Locked by you now" $Log.Locked 'Green' 'locked'
            if ($Log.LockedByOther.Count -gt 0) {
                Write-NameList "Locked by another user — NOT taken" @($Log.LockedByOther | ForEach-Object { "$($_.Name) — held by $($_.Holder)" }) 'Yellow' 'blocked'
                if ($Log.Locked.Count -gt 0 -or $silent.Count -gt 0) {
                    Write-Host "[partial] the lock is not atomic: the objects listed as locked by you$(if ($silent.Count -gt 0) { ' and the requested ones the platform did not mention (already yours)' }) ARE held by you now." -ForegroundColor Yellow
                    Write-Host "          Keep them for a re-scoped plan or release them with -Operation unlock." -ForegroundColor Yellow
                }
                Write-Host "Lock conflict: report the holder(s) to the user and stop that part of the work; never resolve it with -Force." -ForegroundColor Red
                Write-ReceivedObjects $Log.Received
                return 1
            }
            if ($Log.Locked.Count -eq 0) {
                if ($PlatformExit -eq 0) {
                    # The platform prints no line for an object you already hold.
                    Write-Host "Already locked by you — the platform reports nothing for objects you hold; nothing changed." -ForegroundColor Green
                    Write-ReceivedObjects $Log.Received
                    return 0
                }
                Write-Host "Lock failed (code $PlatformExit)$(Get-ExitAnnotation $PlatformExit)" -ForegroundColor Red
                Write-ReceivedObjects $Log.Received
                return 1
            }
            if ($silent.Count -gt 0 -and $PlatformExit -eq 0) {
                Write-NameList "Already yours (no platform line)" $silent 'Green' 'already-locked'
            }
            if ($PlatformExit -ne 0) {
                Write-Host "Lock reported failure (code $PlatformExit)$(Get-ExitAnnotation $PlatformExit) although the objects above were locked — read the log." -ForegroundColor Red
            }
            Write-ReceivedObjects $Log.Received
            if ($PlatformExit -ne 0) { return 1 }
            return 0
        }
        'unlock' {
            # A plain unlock is atomic: with local changes the platform refuses the whole call.
            if ($PlatformExit -ne 0) {
                if ($Log.Modified.Count -gt 0) {
                    Write-NameList "Unlock refused: these objects have local changes" $Log.Modified 'Red' 'modified'
                    Write-Host "Commit them, or — only with the user's explicit approval — discard them (-Force -ConfirmDiscardChanges)." -ForegroundColor Yellow
                } else {
                    Write-Host "Unlock failed (code $PlatformExit)$(Get-ExitAnnotation $PlatformExit)" -ForegroundColor Red
                }
                return 1
            }
            if ($Log.LockedByOther.Count -gt 0) {
                # Verified on 8.3.27: the platform names the holder, keeps the lock and still
                # reports «Отмена захвата объектов в хранилище успешно завершена» with exit 0 —
                # with -force too, and for a repository administrator too.
                $held = @($Log.LockedByOther | ForEach-Object { "$($_.Name) — held by $($_.Holder)" })
                if ($Force) {
                    Write-NameList "Locked by another user — NOT released (a batch -force does not release another user's lock)" $held 'Red' 'blocked'
                    Write-Host "Report the holder(s) to the user; the holder releases the lock." -ForegroundColor Yellow
                    Write-ReceivedObjects $Log.Received
                    return 1
                }
                Write-NameList "Locked by another user — not yours, nothing to release" $held 'Yellow' 'blocked'
            }
            Write-NameList "Lock released" $Log.Unlocked 'Green' 'unlocked'
            Write-NameList "Not locked by you — nothing to release (no-op)" $Log.NotLocked 'Yellow' 'not-locked'
            if ($Log.Unlocked.Count -eq 0) { Write-Host "Nothing was released — no change." -ForegroundColor Green }
            Write-ReceivedObjects $Log.Received
            return 0
        }
        'commit' {
            Write-NameList "Committed to the repository" $Log.Committed 'Green' 'committed'
            Write-NameList "Unchanged — not committed" $Log.Unchanged 'Yellow' 'unchanged'
            Write-NameList "Not locked by you — lock them first, then commit again" $Log.NotLocked 'Red' 'not-locked'
            if ($Log.LockedByOther.Count -gt 0) {
                Write-NameList "Locked by another user" @($Log.LockedByOther | ForEach-Object { "$($_.Name) — held by $($_.Holder)" }) 'Red' 'blocked'
            }
            if ($PlatformExit -ne 0) {
                # The platform prints a bare «Ошибка помещения изменений объектов в хранилище»
                # with no object and no reason, the same for every cause.
                Write-Host "Commit failed (code $PlatformExit)$(Get-ExitAnnotation $PlatformExit). The platform names no reason; check:" -ForegroundColor Red
                Write-Host "  - the objects are locked by you (-Operation lock);" -ForegroundColor Yellow
                Write-Host "  - no other user holds them;" -ForegroundColor Yellow
                Write-Host "  - the repository user has the right to commit; the repository did not move (update -Revised, re-verify)." -ForegroundColor Yellow
                return 1
            }
            if ($Log.NotLocked.Count -gt 0 -or $Log.LockedByOther.Count -gt 0) { return 1 }
            if ($Log.Committed.Count -eq 0) {
                Write-Host "No new repository version was created: there was nothing to commit." -ForegroundColor Yellow
            }
            return 0
        }
        'update' {
            if ($PlatformExit -ne 0) {
                Write-Host "Update from the repository failed (code $PlatformExit)$(Get-ExitAnnotation $PlatformExit)" -ForegroundColor Red
                return 1
            }
            if (-not $Log.HasOperationBlock) {
                # A bound infobase always logs the operation block, even with nothing to get.
                # Without it the infobase is most likely NOT bound, and UpdateCfg on an unbound
                # infobase replaces the whole configuration and still reports success.
                Write-Host "Error: the platform reported success but printed no repository operation block." -ForegroundColor Red
                Write-Host "       The infobase is probably NOT bound to the repository — check its state before any further call." -ForegroundColor Red
                return 1
            }
            Write-NameList "Received from the repository" $Log.Received 'Green' 'received-list'
            if ($Log.Received.Count -eq 0) {
                Write-Host "Nothing to receive — the objects are already current." -ForegroundColor Green
                return 0
            }
            Write-ReceivedObjects $Log.Received
            return 0
        }
    }
    return $PlatformExit
}

# --- Connection failures: name the cause, not just the symptom ---
function Write-ConnectionHint {
    param([string]$LogText, [string]$RepoPath, [string]$RepoUser)
    if (-not $LogText) { return }
    if ($LogText -match 'Неправильное имя или пароль пользователя|Идентификация пользователя не выполнена') {
        Write-Host "[connection] credentials rejected: IB_USER / IB_PASSWORD (infobase) or REPOSITORY_USER / REPOSITORY_PASSWORD (repository) are wrong — re-ask the user once (dev-standards-env.md credential policy)." -ForegroundColor Yellow
    }
    if ($LogText -match 'Соединение с хранилищем конфигурации не установлено') {
        # The same message covers missing credentials and an unreachable repository —
        # tell them apart by what is known: the user name and the address scheme.
        if (-not $RepoUser) {
            Write-Host "[connection] repository credentials missing: REPOSITORY_USER is empty, and the platform answers 'connection not established' for that too. Ask the user for the repository user and password." -ForegroundColor Yellow
        }
        if ($RepoPath -match '^tcp://([^/]+)') {
            $hostPort = $Matches[1]
            if ($hostPort -notmatch ':\d+$') { $hostPort += ':1542 (default port)' }
            Write-Host "[connection] repository server unreachable at $hostPort$(if ($RepoUser) { ' — the credentials are set, so the server is the suspect' }): check that the repository server (crserver) runs, the port, and that its version matches the platform." -ForegroundColor Yellow
        } elseif ($RepoPath -match '^https?://') {
            Write-Host "[connection] repository web publication unreachable at ${RepoPath}: check the web server and the repository publication." -ForegroundColor Yellow
        } elseif ($RepoUser) {
            Write-Host "[connection] repository not reachable at $RepoPath with the given user: check that the directory exists and is accessible (share, permissions), then REPOSITORY_USER / REPOSITORY_PASSWORD." -ForegroundColor Yellow
        }
    }
    if ($LogText -match 'Конфигурация не подключена к хранилищу|не подключена к хранилищу') {
        Write-Host "[connection] the infobase is not bound to the repository. Binding is a user-run act (SKILL.md -> Safety invariant 6)." -ForegroundColor Yellow
    }
}

$__winFsHelper = Join-Path $PSScriptRoot '..\..\..\..\1c-metadata-manage\tools\_common\WindowsFs.ps1'
if (Test-Path -LiteralPath $__winFsHelper -PathType Leaf) { . $__winFsHelper }

# --- Audit helper & early validation ---
$script:AuditExitCode = 0
function Invoke-HistoryAudit {
    param([string]$TargetReport)
    $auditScript = Join-Path $PSScriptRoot 'repo-history-audit.ps1'
    if (-not (Test-Path -LiteralPath $auditScript -PathType Leaf)) {
        Write-Host "Error: audit script not found: $auditScript" -ForegroundColor Red
        $script:AuditExitCode = 1
        return
    }
    $auditArgs = @{ ReportFile = $TargetReport }
    if ($Operation -eq 'audit' -and $BeginVersion -gt 0) { $auditArgs['BeginVersion'] = $BeginVersion }
    if ($Operation -eq 'audit' -and $EndVersion -gt 0)   { $auditArgs['EndVersion'] = $EndVersion }
    if ($Since)             { $auditArgs['Since'] = $Since }
    $auditArgs['TicketPattern'] = $TicketPattern
    if ($ApprovedTasksFile) { $auditArgs['ApprovedTasksFile'] = $ApprovedTasksFile }
    $auditArgs['MassThreshold'] = $MassThreshold
    if ($MarkdownOut)       { $auditArgs['MarkdownOut'] = $MarkdownOut }
    if ($Json)              { $auditArgs['Json'] = $true }
    if ($FailOnFindings)    { $auditArgs['FailOnFindings'] = $true }
    & $auditScript @auditArgs
    $script:AuditExitCode = $LASTEXITCODE
}

$script:FatalLogPatterns = @(
    'Ошибка работы с хранилищем конфигурации',
    'Ошибка соединения с хранилищем конфигурации',
    'Соединение с хранилищем конфигурации не установлено',
    'Не удалось подключиться к хранилищу',
    'не подключена к хранилищу',
    'Неправильное имя или пароль пользователя',
    'Идентификация пользователя не выполнена',
    'Ошибка формирования отчета',
    'Ошибка сравнения конфигураций',
    'Ошибка обновления конфигурации базы данных',
    'Ошибка при обновлении конфигурации базы данных',
    'В данной версии не существует указанных объектов',
    'Загруженный список объектов пуст'
)

$script:DbUpdateFatalLogPatterns = @(
    'Ошибка обновления конфигурации базы данных',
    'Ошибка при обновлении конфигурации базы данных',
    'Неправильное имя или пароль пользователя',
    'Идентификация пользователя не выполнена',
    'Недостаточно прав',
    'База данных заблокирована',
    'Информационная база заблокирована',
    'Ошибка монопольного доступа'
)

function Find-LogFailures {
    param([string]$LogText, [string[]]$Patterns)
    $hits = @()
    if (-not $LogText) { return $hits }
    foreach ($line in ($LogText -split "`r?`n")) {
        foreach ($pat in $Patterns) {
            if ($line -match [regex]::Escape($pat)) { $hits += $line.Trim(); break }
        }
    }
    return $hits
}

function Invoke-JobStatusCheck {
    param([string]$TargetJobDir)
    if (-not (Test-Path -LiteralPath $TargetJobDir -PathType Container)) {
        Write-Host "Error: -JobDir not found: $TargetJobDir" -ForegroundColor Red
        return 1
    }
    $metaPath = Join-Path $TargetJobDir 'meta.json'
    if (-not (Test-Path -LiteralPath $metaPath -PathType Leaf)) {
        Write-Host "Error: background job metadata not found: $metaPath" -ForegroundColor Red
        return 1
    }
    try {
        $meta = [System.IO.File]::ReadAllText($metaPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
    } catch {
        Write-Host "Error: invalid job metadata in ${metaPath}: $($_.Exception.Message)" -ForegroundColor Red
        return 1
    }

    $runningProc = $null
    if ($meta.pid) {
        $runningProc = Get-Process -Id ([int]$meta.pid) -ErrorAction SilentlyContinue
    }
    $isAlive = $false
    if ($runningProc) {
        $isAlive = $true
        if ($meta.startTimeUtcTicks -and [long]$meta.startTimeUtcTicks -gt 0) {
            try {
                $actualTicks = $runningProc.StartTime.ToUniversalTime().Ticks
                if ([Math]::Abs($actualTicks - [long]$meta.startTimeUtcTicks) -gt 20000000L) {
                    $isAlive = $false
                }
            } catch {
                $isAlive = $false
            }
        } elseif ($meta.processName -and $runningProc.ProcessName -ine [string]$meta.processName) {
            $isAlive = $false
        }
    }

    $logPath = [string]$meta.logFile
    $resPath = [string]$meta.resultFile

    if ($isAlive) {
        Write-Host "Background repository update is still running (PID $($meta.pid), started $($meta.startedAt))." -ForegroundColor Yellow
        Write-Host "Job dir : $TargetJobDir"
        Write-Host "Log     : $logPath"
        $logContent = $null
        $logLocked = $false
        try {
            $logContent = Read-PlatformTextFile $logPath
        } catch [System.IO.IOException] {
            $logLocked = $true
        }
        if ($logLocked) {
            Write-Host "(log file is currently locked by the running process)" -ForegroundColor Yellow
        } elseif ($logContent) {
            $lines = @($logContent.TrimEnd() -split "`r?`n")
            $tailCount = [Math]::Min($lines.Count, 20)
            Write-Host "--- Log tail (last $tailCount line(s)) ---"
            foreach ($l in $lines[($lines.Count - $tailCount)..($lines.Count - 1)]) { Write-Host (Protect-Secrets $l @()) }
            Write-Host "--- End ---"
        }
        return 2
    }

    $logContent = Read-PlatformTextFile $logPath

    # Process has exited: apply the same triple-signal verdict as synchronous update.
    $script:ConnServer = [string]$meta.connServer
    $script:ConnRef = [string]$meta.connRef
    $script:ConnFile = [string]$meta.connFile
    $script:SavedExportPath = [string]$meta.exportPath

    $exitCode = 0
    $resultText = Read-PlatformTextFile $resPath
    $resultCode = $null
    if ($null -ne $resultText -and $resultText.Trim() -match '^-?\d+') { $resultCode = [int]$Matches[0] }
    if ($null -eq $resultCode) {
        Write-Host "[error] background process (PID $($meta.pid)) exited, but /DumpResult was not written — verdict unknown or process terminated abnormally" -ForegroundColor Red
        $exitCode = 1
    } elseif ($resultCode -ne 0) {
        Write-Host "[error] background update /DumpResult reports $resultCode" -ForegroundColor Red
        $exitCode = $resultCode
    }

    $logFailures = Find-LogFailures $logContent $script:FatalLogPatterns
    if ($exitCode -eq 0 -and $logFailures.Count -gt 0) {
        Write-Host "[error] the /Out log contains $($logFailures.Count) failure line(s) although /DumpResult was 0:" -ForegroundColor Red
        foreach ($f in $logFailures) { Write-Host ("  " + (Protect-Secrets $f @())) -ForegroundColor Red }
        $exitCode = 1
    }

    $parsed = Read-RepoLog $logContent
    $reqObjs = @()
    if ($meta.objects) { $reqObjs = @($meta.objects | ForEach-Object { [string]$_ }) }
    $verdict = Get-RepoVerdict 'update' $parsed $exitCode $reqObjs
    if ($verdict -ne 0 -and $exitCode -eq 0) { $exitCode = 1 }

    if ($exitCode -eq 0) {
        Write-Host "Background repository update completed successfully (PID $($meta.pid))." -ForegroundColor Green
        if ($meta.fullConfig -or $parsed.Received.Count -gt 0) {
            Write-Host "[next] Run /UpdateDBCfg (db-update.ps1) if objects changed, refresh source files (/loadfrom1cbase changes or db-dump-xml), review 'git diff -- :!ConfigDumpInfo.xml', and commit the refreshed baseline (docs/repo-sdlc.md)." -ForegroundColor Yellow
        }
    } else {
        Write-Host "Background repository update failed (code: $exitCode)" -ForegroundColor Red
        Write-ConnectionHint $logContent ([string]$meta.repositoryPath) ([string]$meta.repositoryUser)
        if (Get-Command Write-1CLockHintIfApplicable -ErrorAction SilentlyContinue) {
            Write-1CLockHintIfApplicable -LogText $logContent -CandidatePaths @([string]$meta.connFile)
        }
    }

    if ($logContent) {
        Write-Host "--- Log (/Out) ---"
        $lt = (Protect-Secrets $logContent @()).TrimEnd()
        if ($lt.Length -gt 65536) { $lt = "[... обрезано ...]`r`n" + $lt.Substring($lt.Length - 65536) }
        Write-Host $lt
        Write-Host "--- End ---"
    }

    return $exitCode
}

$auditParamNames = @('Since', 'TicketPattern', 'ApprovedTasksFile', 'MassThreshold', 'MarkdownOut', 'Json', 'FailOnFindings')
$usedAuditParams = @($auditParamNames | Where-Object { $PSBoundParameters.ContainsKey($_) })
if ($Audit -and $Operation -ne 'history') {
    Write-Host "Error: -Audit applies only to -Operation history (for an existing report file use -Operation audit -ReportFile <path>)" -ForegroundColor Red
    exit 1
}
if ($usedAuditParams.Count -gt 0 -and $Operation -ne 'audit' -and -not ($Operation -eq 'history' -and $Audit)) {
    Write-Host "Error: audit parameter(s) (-$($usedAuditParams -join ', -')) require -Operation audit or -Operation history -Audit" -ForegroundColor Red
    exit 1
}
if ($Operation -eq 'history' -and $Audit -and $GroupBy -and $GroupBy -ne 'version') {
    Write-Host "Error: -Operation history -Audit requires version grouping (omit -GroupBy or pass -GroupBy version)" -ForegroundColor Red
    exit 1
}
if ($SkipDbUpdate -and -not ($Operation -eq 'unlock' -and $Force)) {
    Write-Host "Error: -SkipDbUpdate applies only to -Operation unlock -Force" -ForegroundColor Red
    exit 1
}
if ($FullConfig -and $Operation -ne 'update') {
    Write-Host "Error: -FullConfig applies only to -Operation update (lock / commit / unlock never accept whole-configuration scope)" -ForegroundColor Red
    exit 1
}
if ($ConfirmFullUpdate -and -not $FullConfig) {
    Write-Host "Error: -ConfirmFullUpdate applies only with -FullConfig" -ForegroundColor Red
    exit 1
}
if ($Background -and $Operation -ne 'update') {
    Write-Host "Error: -Background applies only to -Operation update" -ForegroundColor Red
    exit 1
}
if ($JobDir -and $Operation -ne 'job-status') {
    Write-Host "Error: -JobDir applies only to -Operation job-status" -ForegroundColor Red
    exit 1
}
if ($Operation -eq 'job-status') {
    if ($Objects.Count -gt 0) {
        Write-Host "Error: -Objects does not apply to 'job-status'" -ForegroundColor Red
        exit 1
    }
    $JobDir = ConvertTo-CleanPath $JobDir '-JobDir'
    if (-not $JobDir) {
        Write-Host "Error: -JobDir is required for -Operation job-status" -ForegroundColor Red
        exit 1
    }
    exit (Invoke-JobStatusCheck $JobDir)
}
if ($Operation -eq 'audit') {
    if ($Objects.Count -gt 0) {
        Write-Host "Error: -Objects does not apply to 'audit'" -ForegroundColor Red
        exit 1
    }
    $ReportFile = ConvertTo-CleanPath $ReportFile '-ReportFile'
    if (-not $ReportFile) {
        Write-Host "Error: -ReportFile is required for -Operation audit (to fetch and audit from the repository use -Operation history -Audit)" -ForegroundColor Red
        exit 1
    }
    $ApprovedTasksFile = ConvertTo-CleanPath $ApprovedTasksFile '-ApprovedTasksFile'
    $MarkdownOut = ConvertTo-CleanPath $MarkdownOut '-MarkdownOut'
    Invoke-HistoryAudit $ReportFile
    exit $script:AuditExitCode
}

# --- Resolve connection parameters (explicit > .dev.env > autodetect) ---
$V8Path = ConvertTo-CleanPath $V8Path '-V8Path'
$InfoBasePath = ConvertTo-CleanPath $InfoBasePath '-InfoBasePath'
$RepositoryPath = ConvertTo-CleanPath $RepositoryPath '-RepositoryPath'
$OutputFile = ConvertTo-CleanPath $OutputFile '-OutputFile'
$ReportFile = ConvertTo-CleanPath $ReportFile '-ReportFile'
$CommentFile = ConvertTo-CleanPath $CommentFile '-CommentFile'
$ApprovedTasksFile = ConvertTo-CleanPath $ApprovedTasksFile '-ApprovedTasksFile'
$MarkdownOut = ConvertTo-CleanPath $MarkdownOut '-MarkdownOut'
foreach ($pair in @(@($InfoBaseServer, '-InfoBaseServer'), @($InfoBaseRef, '-InfoBaseRef'), @($Extension, '-Extension'))) {
    if ($pair[0] -and $pair[0].Contains('"')) {
        Write-Host "Error: $($pair[1]) contains a quote character: $($pair[0])" -ForegroundColor Red
        exit 1
    }
}

if (-not $V8Path) { $V8Path = ConvertTo-CleanPath (Get-DevEnvValue 'PLATFORM_PATH') 'PLATFORM_PATH' }
if (-not $V8Path) {
    $found = Get-ChildItem @("C:\Program Files\1cv8\*\bin\1cv8.exe", "C:\Program Files (x86)\1cv8\*\bin\1cv8.exe") -ErrorAction SilentlyContinue |
        Sort-Object { try { [version]$_.Directory.Parent.Name } catch { [version]"0.0" } } -Descending |
        Select-Object -First 1
    if ($found) {
        $V8Path = $found.FullName
        Write-Host "Auto-selected platform $($found.Directory.Parent.Name): $V8Path" -ForegroundColor Yellow
    } else {
        Write-Host "Error: 1C executable not found. Set PLATFORM_PATH in .dev.env or pass -V8Path" -ForegroundColor Red
        exit 1
    }
}
if (Test-Path -LiteralPath $V8Path -PathType Container) {
    $v8Candidate = Join-Path $V8Path "1cv8.exe"
    if (-not (Test-Path -LiteralPath $v8Candidate)) { $v8Candidate = Join-Path $V8Path "bin\1cv8.exe" }
    $V8Path = $v8Candidate
}
if (-not (Test-Path -LiteralPath $V8Path)) {
    Write-Host "Error: 1C executable not found at $V8Path" -ForegroundColor Red
    exit 1
}
if ((Split-Path $V8Path -Leaf) -match '^ibcmd') {
    Write-Host "Error: repository operations require the Designer (1cv8.exe); ibcmd has no configuration-repository mode" -ForegroundColor Red
    exit 1
}

$devIbPath = Get-DevEnvValue 'INFOBASE_PATH'
$devIbKind = Get-DevEnvValue 'INFOBASE_KIND'
if (-not $devIbKind) { $devIbKind = 'file' }

$connectionToken = $null
$targetIsDevEnvBase = $false
$script:ConnServer = $null; $script:ConnRef = $null; $script:ConnFile = $null
if ($InfoBaseServer -and $InfoBaseRef) {
    $connectionToken = "/S `"$InfoBaseServer/$InfoBaseRef`""
    $script:ConnServer = $InfoBaseServer; $script:ConnRef = $InfoBaseRef
    $targetIsDevEnvBase = ($devIbKind -eq 'server' -and $devIbPath -and ($devIbPath -replace '\\', '/') -ieq "$InfoBaseServer/$InfoBaseRef")
} elseif ($InfoBasePath) {
    $InfoBasePath = Resolve-InfoBasePath $InfoBasePath
    $connectionToken = "/F `"$InfoBasePath`""
    $script:ConnFile = $InfoBasePath
    if ($devIbKind -ne 'server' -and $devIbPath) {
        $targetIsDevEnvBase = ((Resolve-InfoBasePath (ConvertTo-CleanPath $devIbPath 'INFOBASE_PATH')) -ieq $InfoBasePath)
    }
} else {
    if (-not $devIbPath) {
        Write-Host "Error: infobase connection is not configured. Set INFOBASE_PATH in .dev.env or pass -InfoBasePath / -InfoBaseServer + -InfoBaseRef" -ForegroundColor Red
        exit 1
    }
    $targetIsDevEnvBase = $true
    if ($devIbKind -eq 'server') {
        $devIbPath = ConvertTo-CleanPath $devIbPath 'INFOBASE_PATH'
        $connectionToken = "/S `"$devIbPath`""
        $srvParts = $devIbPath -split '[\\/]', 2
        $script:ConnServer = $srvParts[0]; $script:ConnRef = if ($srvParts.Count -gt 1) { $srvParts[1] } else { '' }
    } else {
        $InfoBasePath = Resolve-InfoBasePath (ConvertTo-CleanPath $devIbPath 'INFOBASE_PATH')
        $connectionToken = "/F `"$InfoBasePath`""
        $script:ConnFile = $InfoBasePath
    }
}
if ($InfoBasePath -and -not (Test-Path -LiteralPath (Join-Path $InfoBasePath "1Cv8.1CD"))) {
    Write-Host "Error: information base not found at $InfoBasePath (no 1Cv8.1CD)" -ForegroundColor Red
    exit 1
}

if (-not $UserName) { $UserName = Get-DevEnvValue 'IB_USER' }
if (-not $Password) { $Password = Get-DevEnvValue 'IB_PASSWORD' }

# --- Resolve /UC unlock code for the selected infobase (DSH priority: -UnlockCode > matching .dev.env IB_UNLOCK_CODE > single /UC in PLATFORM_ARGS) ---
$script:UnlockSecrets = @()
$paramUc = if ([string]::IsNullOrWhiteSpace($UnlockCode)) { '' } else { $UnlockCode }
if ($paramUc) { $script:UnlockSecrets += $paramUc }
$ucBinding = Find-DevEnvForTarget -TargetFile $script:ConnFile -TargetServer $script:ConnServer -TargetRef $script:ConnRef
$envUc = ''
$platUc = ''
if ($ucBinding.State -eq 'match' -and $ucBinding.File) {
    $rawEnvUc = Get-DevEnvValueFromFile -File $ucBinding.File -Name 'IB_UNLOCK_CODE' -PreserveInnerSpace
    if (-not [string]::IsNullOrWhiteSpace($rawEnvUc)) {
        $envUc = $rawEnvUc
        $script:UnlockSecrets += $envUc
    }
    $rawPlatArgs = Get-DevEnvValueFromFile -File $ucBinding.File -Name 'PLATFORM_ARGS' -PreserveInnerSpace
    if ($rawPlatArgs) {
        $platSplit = Split-UnlockCodeFromArgs (Split-DevEnvArgList $rawPlatArgs) 'PLATFORM_ARGS'
        if ($platSplit.Error) {
            Write-Host "Error: $($platSplit.Error)" -ForegroundColor Red
            exit 1
        }
        if ($platSplit.Found) {
            $platUc = $platSplit.Value
            $script:UnlockSecrets += $platUc
        }
    }
} elseif ($ucBinding.State -eq 'unbound' -and $ucBinding.File) {
    $rawPlatArgs = Get-DevEnvValueFromFile -File $ucBinding.File -Name 'PLATFORM_ARGS' -PreserveInnerSpace
    if ($rawPlatArgs) {
        $platSplit = Split-UnlockCodeFromArgs (Split-DevEnvArgList $rawPlatArgs) 'PLATFORM_ARGS'
        if ($platSplit.Error) {
            Write-Host "Error: $($platSplit.Error)" -ForegroundColor Red
            exit 1
        }
        if ($platSplit.Found) {
            $platUc = $platSplit.Value
            $script:UnlockSecrets += $platUc
        }
    }
}
if ($envUc -and $platUc -and $envUc -cne $platUc) {
    Write-Host "Error: conflicting unlock codes between .dev.env IB_UNLOCK_CODE and /UC in PLATFORM_ARGS (keep a single value in IB_UNLOCK_CODE or pass -UnlockCode)" -ForegroundColor Red
    exit 1
}
$UnlockCode = if ($paramUc) { $paramUc } elseif ($envUc) { $envUc } elseif ($platUc) { $platUc } else { '' }

if (-not $RepositoryPath) { $RepositoryPath = ConvertTo-CleanPath (Get-DevEnvValue 'REPOSITORY_PATH') 'REPOSITORY_PATH' }
if (-not $RepositoryUser) { $RepositoryUser = Get-DevEnvValue 'REPOSITORY_USER' }
if (-not $RepositoryPassword) { $RepositoryPassword = Get-DevEnvValue 'REPOSITORY_PASSWORD' }
$script:AllSecrets = @($Password, $RepositoryPassword, $UnlockCode) + $script:UnlockSecrets

if (-not $RepositoryPath) {
    Write-Host "Error: the configuration is not bound to a repository in this project (.dev.env REPOSITORY_PATH is empty and -RepositoryPath was not passed)." -ForegroundColor Red
    Write-Host "If the project does use a configuration repository, set REPOSITORY_PATH in .dev.env (local path or tcp://server/alias)." -ForegroundColor Red
    exit 1
}

# --- Operation-specific validation ---
$objectOps = @('lock', 'update', 'commit', 'unlock')

# Comma-separated convention: `powershell.exe -File` cannot bind arrays.
$Objects = @($Objects | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$seen = @{}
$objectList = @()
$substitutions = @()
foreach ($name in $Objects) {
    if ($name -eq '*') {
        Write-Host "Error: wildcard '*' is forbidden — repository operations run only on an explicit object list" -ForegroundColor Red
        exit 1
    }
    if ($name.Contains('"')) {
        Write-Host "Error: object name contains a quote character: $name" -ForegroundColor Red
        exit 1
    }
    if (Test-ConfigRoot $name) {
        # The root alone is one object — locking it lets a new top-level object be added.
        # The root WITH its child objects is the whole configuration: refused.
        if ($IncludeChildObjects) {
            Write-Host "Error: '$name' with -IncludeChildObjects means the WHOLE configuration, not just its root — forbidden." -ForegroundColor Red
            Write-Host "       To add or remove a top-level object, lock the root alone (without -IncludeChildObjects)." -ForegroundColor Yellow
            exit 1
        }
        $name = 'Конфигурация'
    } elseif ($name -notmatch '\.') {
        Write-Host "Error: '$name' is not a metadata full name (expected Type.Name, e.g. Справочник.Номенклатура / Catalog.Products, or the root Конфигурация)" -ForegroundColor Red
        exit 1
    } else {
        $segs = $name -split '\.'
        if ($segs.Count -ge 3 -and ($script:InlineChildKinds -contains $segs[2])) {
            # Owner substitution: an attribute / tabular section / dimension / resource is not a
            # repository object; its owner is the smallest unit that can be locked for it.
            $owner = "$($segs[0]).$($segs[1])"
            $substitutions += "$name -> $owner"
            $name = $owner
        }
    }
    if (-not $seen.ContainsKey($name.ToLowerInvariant())) {
        $seen[$name.ToLowerInvariant()] = $true
        $objectList += $name
    }
}
if ($substitutions.Count -gt 0) {
    Write-Host "[note] parts of an object are not repository objects — the owner object is used instead:" -ForegroundColor Yellow
    foreach ($s in $substitutions) { Write-Host "  $s" -ForegroundColor Yellow }
}

if ($FullConfig) {
    if ($objectList.Count -gt 0) {
        Write-Host "Error: pass either -Objects or -FullConfig for 'update', not both" -ForegroundColor Red
        exit 1
    }
    if (-not $ConfirmFullUpdate) {
        Write-Host "Error: -FullConfig fetches the WHOLE configuration from the repository and runs in the background. Re-run with -ConfirmFullUpdate only when a full refresh is explicitly intended." -ForegroundColor Red
        exit 1
    }
} elseif (($objectOps -contains $Operation) -and $objectList.Count -eq 0) {
    Write-Host "Error: -Objects is required for '$Operation'. An empty list is forbidden: the platform without -Objects applies the operation to the WHOLE configuration." -ForegroundColor Red
    exit 1
}
if ($objectList.Count -gt 0 -and -not (($objectOps + @('diff')) -contains $Operation)) {
    Write-Host "Error: -Objects does not apply to '$Operation'" -ForegroundColor Red
    exit 1
}

$runInBackground = ($Operation -eq 'update') -and ($Background.IsPresent -or $FullConfig.IsPresent)
if ($runInBackground -and $PSBoundParameters.ContainsKey('TimeoutSeconds') -and $TimeoutSeconds -gt 0) {
    Write-Host "Error: -TimeoutSeconds does not apply to background updates (-FullConfig / -Background)" -ForegroundColor Red
    exit 1
}
if ($FullConfig -and -not $Background) {
    Write-Host "[info] -FullConfig always runs in background mode (full repository updates are long-running)." -ForegroundColor Yellow
}

if (-not $PSBoundParameters.ContainsKey('TimeoutSeconds') -and @('status', 'history', 'lock', 'unlock') -contains $Operation) {
    $TimeoutSeconds = 600
}

if ($CommentFile) {
    if ($Operation -ne 'commit') {
        Write-Host "Error: -CommentFile does not apply to '$Operation'" -ForegroundColor Red
        exit 1
    }
    if ($Comment) {
        Write-Host "Error: pass either -Comment or -CommentFile, not both" -ForegroundColor Red
        exit 1
    }
    if (-not (Test-Path -LiteralPath $CommentFile -PathType Leaf)) {
        Write-Host "Error: -CommentFile not found: $CommentFile" -ForegroundColor Red
        exit 1
    }
    try {
        $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
        $Comment = [System.IO.File]::ReadAllText((Resolve-Path -LiteralPath $CommentFile).ProviderPath, $strictUtf8)
    } catch {
        Write-Host "Error: -CommentFile is not valid UTF-8: $CommentFile" -ForegroundColor Red
        exit 1
    }
}

if ($Operation -eq 'commit') {
    if (-not $Comment -or -not $Comment.Trim()) {
        Write-Host "Error: -Comment or -CommentFile is required for commit (task reference + what changed)" -ForegroundColor Red
        exit 1
    }
}

if ($Operation -eq 'dump') {
    if (-not $OutputFile) {
        Write-Host "Error: -OutputFile is required for dump" -ForegroundColor Red
        exit 1
    }
    $OutputFile = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine((Get-Location).ProviderPath, $OutputFile))
    $ext = [System.IO.Path]::GetExtension($OutputFile).ToLowerInvariant()
    if ($ext -ne '.cf' -and $ext -ne '.cfe') {
        Write-Host "Error: -OutputFile must have a .cf or .cfe extension" -ForegroundColor Red
        exit 1
    }
    $outDir = Split-Path $OutputFile -Parent
    if ($outDir) { [void][System.IO.Directory]::CreateDirectory($outDir) }
}

if ($Extension -and $Operation -eq 'diff') {
    Write-Host "Error: -Extension is not supported for diff; compare extension configurations via /CompareCfg with ConfigurationExtension types manually (see docs/repo-ops.md)" -ForegroundColor Red
    exit 1
}

# --- INFOBASE_ROLE=prod: only read-only operations through the project infobase ---
# lock / update / commit / unlock change that infobase or publish from it; they belong to
# the user (dev-standards-env.md -> INFOBASE_ROLE). A copy the user names explicitly is
# identified on its own terms.
if (($objectOps -contains $Operation) -and $targetIsDevEnvBase -and ((Get-DevEnvValue 'INFOBASE_ROLE') -ieq 'prod')) {
    Write-Host "Error: .dev.env INFOBASE_ROLE=prod — '$Operation' changes this infobase or publishes from it. Only status / history / diff / dump run here; hand the operation to the user." -ForegroundColor Red
    exit 1
}

# --- Force double opt-in ---
if ($Force) {
    $allowForce = (Get-DevEnvValue 'REPOSITORY_ALLOW_FORCE')
    if ($allowForce -ne 'true') {
        Write-Host "Error: -Force is disabled for this project. Set REPOSITORY_ALLOW_FORCE=true in .dev.env only for an approved maintenance window, with the user's explicit consent." -ForegroundColor Red
        exit 1
    }
    if ($Operation -eq 'unlock') {
        if (-not $ConfirmDiscardChanges) {
            Write-Host "Error: forced unlock can DISCARD uncommitted changes (yours or another developer's). Re-run with -ConfirmDiscardChanges only after the user explicitly approved losing them." -ForegroundColor Red
            exit 1
        }
    } elseif ($Operation -eq 'update' -or $Operation -eq 'commit') {
        if (-not $ConfirmForce) {
            Write-Host "Error: -Force for '$Operation' requires the explicit -ConfirmForce switch in the same call (approved by the user for this specific operation)." -ForegroundColor Red
            exit 1
        }
    } else {
        Write-Host "Error: -Force is not applicable to '$Operation'" -ForegroundColor Red
        exit 1
    }
}

# --- Temp workspace ---
$tempDir = Join-Path ([System.IO.Path]::GetTempPath()) "repo_ops_$(Get-Random)"
[void][System.IO.Directory]::CreateDirectory($tempDir)

# Reports survive the run: the agent reads the file instead of swallowing
# megabytes of history/diff into its context.
$reportOps = @('status', 'history', 'diff')
if ($reportOps -contains $Operation) {
    if (-not $ReportFile) {
        [void][System.IO.Directory]::CreateDirectory($script:ReportRoot)
        $ReportFile = Join-Path $script:ReportRoot ("{0}-{1}.txt" -f $Operation, (Get-Date -Format "yyyyMMdd-HHmmss"))
    } else {
        $ReportFile = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine((Get-Location).ProviderPath, $ReportFile))
        $repDir = Split-Path $ReportFile -Parent
        if ($repDir) { [void][System.IO.Directory]::CreateDirectory($repDir) }
    }
}

function Write-ObjectListXml {
    # Exact object list in the http://v8.1c.ru/8.3/config/objects format. UTF-8
    # with BOM; attribute values XML-escaped. includeChildObjects is explicit on
    # every entry so the file reads unambiguously. The root is its own element.
    param([string[]]$Names, [bool]$WithChildren, [string]$Path)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('<?xml version="1.0" encoding="UTF-8"?>')
    [void]$sb.AppendLine('<Objects xmlns="http://v8.1c.ru/8.3/config/objects" version="1.0">')
    $childFlag = 'false'
    if ($WithChildren) { $childFlag = 'true' }
    foreach ($n in $Names) {
        if (Test-ConfigRoot $n) {
            # Validation refused the root with children above; the root entry is root-only.
            [void]$sb.AppendLine('  <Configuration includeChildObjects="false"/>')
            continue
        }
        $esc = $n.Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;').Replace('"', '&quot;')
        [void]$sb.AppendLine("  <Object fullName=`"$esc`" includeChildObjects=`"$childFlag`"/>")
    }
    [void]$sb.AppendLine('</Objects>')
    $enc = New-Object System.Text.UTF8Encoding($true)
    [System.IO.File]::WriteAllText($Path, $sb.ToString(), $enc)
}

function Get-RepoHeadVersion {
    # /CompareCfg has no "latest" for a ConfigurationRepository side: without -SecondVersion
    # the platform answers «Не указана версия хранилища» (verified on 8.3.27). The head
    # number comes from a one-version report, the same call as -Operation status.
    # Returns -1 when the number cannot be read.
    param([string[]]$BaseArgs, [string]$WorkDir)
    $headReport = Join-Path $WorkDir "head_report.txt"
    $headLog = Join-Path $WorkDir "head_log.txt"
    $headArgs = $BaseArgs + @(
        "/ConfigurationRepositoryReport `"$headReport`"", "-NBegin -1", "-ReportFormat txt",
        "/Out `"$headLog`"", "/DisableStartupDialogs", "/DisableStartupMessages")
    $run = Invoke-PlatformProcess $V8Path $headArgs $TimeoutSeconds
    $report = Read-PlatformTextFile $headReport
    if (-not $run.TimedOut -and $run.ExitCode -eq 0 -and $report -match '(?m)^Версия:\s*(\d+)') {
        return [int]$Matches[1]
    }
    Write-Host "Error: the repository head version could not be read for diff (code $($run.ExitCode)); pass -Version explicitly or run -Operation status." -ForegroundColor Red
    $headLogText = Read-PlatformTextFile $headLog
    if ($headLogText) {
        Write-Host "--- Log (/Out) ---"
        Write-Host (Protect-Secrets $headLogText.TrimEnd() $script:AllSecrets)
        Write-Host "--- End ---"
    }
    return -1
}

try {
    # --- Build the argument line (pre-quoted, 1C style) ---
    $arguments = @("DESIGNER")
    $arguments += $connectionToken
    if ($UserName) { $arguments += "/N" + (ConvertTo-QuotedText $UserName) }
    if ($Password) { $arguments += "/P" + (ConvertTo-QuotedText $Password) }
    if ($UnlockCode) { $arguments += "/UC" + (ConvertTo-QuotedText $UnlockCode) }
    $arguments += "/ConfigurationRepositoryF `"$RepositoryPath`""
    if ($RepositoryUser) { $arguments += "/ConfigurationRepositoryN" + (ConvertTo-QuotedText $RepositoryUser) }
    if ($RepositoryPassword) { $arguments += "/ConfigurationRepositoryP" + (ConvertTo-QuotedText $RepositoryPassword) }

    $bgJobDir = $null
    if ($runInBackground) {
        [void][System.IO.Directory]::CreateDirectory($script:ReportRoot)
        $bgJobDir = Join-Path $script:ReportRoot ("bg-update-{0}-{1}" -f (Get-Date -Format "yyyyMMdd-HHmmss"), (Get-Random))
        [void][System.IO.Directory]::CreateDirectory($bgJobDir)
    }
    $workDir = if ($bgJobDir) { $bgJobDir } else { $tempDir }

    $objectsXml = $null
    if ($objectList.Count -gt 0) {
        $objectsXml = Join-Path $workDir "objects.xml"
        Write-ObjectListXml $objectList $IncludeChildObjects.IsPresent $objectsXml
    }

    switch ($Operation) {
        'status' {
            $arguments += "/ConfigurationRepositoryReport `"$ReportFile`""
            $arguments += "-NBegin -1"
            $arguments += "-ReportFormat txt"
        }
        'history' {
            $arguments += "/ConfigurationRepositoryReport `"$ReportFile`""
            if ($BeginVersion -gt 0) { $arguments += "-NBegin $BeginVersion" }
            if ($EndVersion -gt 0) { $arguments += "-NEnd $EndVersion" }
            if ($GroupBy -eq 'object') { $arguments += "-GroupByObject" }
            elseif ($GroupBy -eq 'comment') { $arguments += "-GroupByComment" }
            $arguments += "-ReportFormat txt"
        }
        'diff' {
            if ($Version -lt 0) {
                $Version = Get-RepoHeadVersion $arguments $tempDir
                if ($Version -lt 0) { exit 1 }
                Write-Host "Comparing with the repository head: version $Version"
            }
            $arguments += "/CompareCfg -FirstConfigurationType MainConfiguration -SecondConfigurationType ConfigurationRepository"
            if ($Version -ge 0) { $arguments += "-SecondVersion $Version" }
            if ($objectsXml) { $arguments += "-Objects `"$objectsXml`"" }
            $arguments += "-ReportType Brief -IncludeChangedObjects -IncludeDeletedObjects -IncludeAddedObjects"
            $arguments += "-ReportFormat txt -ReportFile `"$ReportFile`""
        }
        'lock' {
            $arguments += "/ConfigurationRepositoryLock -Objects `"$objectsXml`""
            if ($Revised) { $arguments += "-revised" }
        }
        'update' {
            $arguments += "/ConfigurationRepositoryUpdateCfg"
            if ($Version -ge 0) { $arguments += "-v $Version" }
            if ($objectsXml) { $arguments += "-Objects `"$objectsXml`"" }
            if ($Revised) { $arguments += "-revised" }
            if ($Force) { $arguments += "-force" }
        }
        'commit' {
            $arguments += "/ConfigurationRepositoryCommit -Objects `"$objectsXml`""
            # multi-line comments go as repeated -comment keys. A quote inside a line is
            # doubled: 1C reads "" as one quote and does not treat \" as an escape.
            foreach ($line in ($Comment.Trim() -replace "`r`n", "`n") -split "`n") {
                $arguments += "-comment " + (ConvertTo-QuotedText $line)
            }
            if ($KeepLocked) { $arguments += "-keepLocked" }
            if ($Force) { $arguments += "-force" }
        }
        'unlock' {
            $arguments += "/ConfigurationRepositoryUnLock -Objects `"$objectsXml`""
            if ($Force) { $arguments += "-force" }
        }
        'dump' {
            $arguments += "/ConfigurationRepositoryDumpCfg `"$OutputFile`""
            if ($Version -ge 0) { $arguments += "-v $Version" }
        }
    }

    if ($Extension -and $Operation -ne 'diff') {
        $arguments += "-Extension `"$Extension`""
    }

    $outFile = Join-Path $workDir "repo_log.txt"
    $resultFile = Join-Path $workDir "repo_result.txt"
    $arguments += "/Out `"$outFile`""
    # Batch verdict (content/rules/designer-batch-checks.md): the result number beside /Out.
    $arguments += "/DumpResult `"$resultFile`""
    $arguments += "/DisableStartupDialogs"
    $arguments += "/DisableStartupMessages"

    # --- Execute ---
    $display = Protect-Secrets ($arguments -join ' ') $script:AllSecrets
    Write-Host "Running: 1cv8.exe $display"

    if ($runInBackground) {
        $proc = Start-PlatformProcessBackground $V8Path $arguments
        $metaObj = [ordered]@{
            operation         = 'update'
            fullConfig        = $FullConfig.IsPresent
            pid               = $proc.Id
            processName       = $proc.ProcessName
            startedAt         = (Get-Date -Format 'o')
            startTimeUtcTicks = $proc.StartTimeUtcTicks
            logFile           = $outFile
            resultFile        = $resultFile
            objects           = @($objectList)
            extension         = [string]$Extension
            connServer        = [string]$script:ConnServer
            connRef           = [string]$script:ConnRef
            connFile          = [string]$script:ConnFile
            exportPath        = (Get-DevEnvValue 'EXPORT_PATH')
            repositoryPath    = [string]$RepositoryPath
            repositoryUser    = [string]$RepositoryUser
            displayCommand    = "1cv8.exe $display"
        }
        $metaPath = Join-Path $bgJobDir 'meta.json'
        $metaJson = $metaObj | ConvertTo-Json -Depth 4
        [System.IO.File]::WriteAllText($metaPath, $metaJson, (New-Object System.Text.UTF8Encoding($false)))
        $scopeText = if ($FullConfig) { 'full configuration' } else { "$($objectList.Count) object(s)" }
        Write-Host "Background repository update started (PID $($proc.Id), $scopeText)." -ForegroundColor Green
        Write-Host "Job dir : $bgJobDir"
        Write-Host "Log     : $outFile"
        Write-Host "Result  : $resultFile"
        Write-Host "Check status and verdict (exit 2 = still running, 0 = completed, 1 = failed):" -ForegroundColor Yellow
        Write-Host "  powershell -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Operation job-status -JobDir `"$bgJobDir`""
        Write-Host "After completion: run /UpdateDBCfg (db-update.ps1) if configuration changed, refresh git sources (/loadfrom1cbase changes), and commit the refreshed baseline (docs/repo-sdlc.md)." -ForegroundColor Yellow
        exit 0
    }

    $run = Invoke-PlatformProcess $V8Path $arguments $TimeoutSeconds
    $exitCode = $run.ExitCode

    if ($run.TimedOut) {
        Write-Host "Error: '$Operation' exceeded $TimeoutSeconds s and the Designer was terminated. The infobase or repository may hold a stale connection — run -Operation status before retrying." -ForegroundColor Red
        Write-PlatformOutput (Protect-Secrets $run.Output $script:AllSecrets)
        exit 1
    }

    # --- /DumpResult: exit 0 with a non-zero or missing result is a failed run ---
    $resultText = Read-PlatformTextFile $resultFile
    $resultCode = $null
    if ($null -ne $resultText -and $resultText.Trim() -match '^-?\d+') { $resultCode = [int]$Matches[0] }
    if ($exitCode -eq 0) {
        if ($null -eq $resultCode) {
            Write-Host "[error] the platform exited 0 but /DumpResult was not written — the batch verdict is unknown" -ForegroundColor Red
            $exitCode = 1
        } elseif ($resultCode -ne 0) {
            Write-Host "[error] the platform exited 0 but /DumpResult reports $resultCode" -ForegroundColor Red
            $exitCode = $resultCode
        }
    }

    # --- /Out log: the platform reports here in batch mode, and it can write a
    # failure while still exiting 0 — scan and elevate. Per-object lines (lock /
    # unlock / commit / update) are classified by Read-RepoLog below, not here:
    # «Объект не захвачен для редактирования» is an unlock no-op, not a failure. ---
    $logContent = Read-PlatformTextFile $outFile
    $logFailures = Find-LogFailures $logContent $script:FatalLogPatterns

    if ($exitCode -eq 0 -and $logFailures.Count -gt 0) {
        Write-Host "[error] the /Out log contains $($logFailures.Count) failure line(s) although the platform exited 0:" -ForegroundColor Red
        foreach ($f in $logFailures) { Write-Host ("  " + (Protect-Secrets $f $script:AllSecrets)) -ForegroundColor Red }
        $exitCode = 1
    }

    # --- Per-object verdict (object operations) ---
    $parsed = $null
    if ($objectOps -contains $Operation) {
        # The verdict gets the code after /DumpResult and the log scan, so it is 0 only
        # when all three signals agree; a non-zero platform code is kept for the report.
        $parsed = Read-RepoLog $logContent
        $verdict = Get-RepoVerdict $Operation $parsed $exitCode $objectList
        if ($verdict -ne 0 -and $exitCode -eq 0) { $exitCode = 1 }
    }

    # --- Follow-up /UpdateDBCfg after forced unlock ---
    # /ConfigurationRepositoryUnLock -force reverts the main configuration in the IB to the
    # repository version, but the DB configuration still holds discarded edits unless
    # /UpdateDBCfg runs as a SEPARATE Designer invocation (combining both switches in one
    # 1cv8.exe command skips /UpdateDBCfg on 8.3.27).
    $dbUpdateLogContent = $null
    $dbUpdateOutput = $null
    if ($Operation -eq 'unlock' -and $Force -and $exitCode -eq 0 -and $parsed -and ($parsed.Unlocked.Count -gt 0 -or $parsed.Received.Count -gt 0)) {
        if ($SkipDbUpdate) {
            Write-Host "[note] -SkipDbUpdate set: database configuration was NOT updated after forced unlock; run /UpdateDBCfg (db-update.ps1) when ready." -ForegroundColor Yellow
        } else {
            $dbArgs = @("DESIGNER", $connectionToken)
            if ($UserName) { $dbArgs += "/N" + (ConvertTo-QuotedText $UserName) }
            if ($Password) { $dbArgs += "/P" + (ConvertTo-QuotedText $Password) }
            if ($UnlockCode) { $dbArgs += "/UC" + (ConvertTo-QuotedText $UnlockCode) }
            $dbArgs += "/ConfigurationRepositoryF `"$RepositoryPath`""
            if ($RepositoryUser) { $dbArgs += "/ConfigurationRepositoryN" + (ConvertTo-QuotedText $RepositoryUser) }
            if ($RepositoryPassword) { $dbArgs += "/ConfigurationRepositoryP" + (ConvertTo-QuotedText $RepositoryPassword) }
            $dbArgs += "/UpdateDBCfg"
            if ($Extension) { $dbArgs += "-Extension `"$Extension`"" }
            $dbOutFile = Join-Path $tempDir "dbupdate_log.txt"
            $dbResultFile = Join-Path $tempDir "dbupdate_result.txt"
            $dbArgs += "/Out `"$dbOutFile`""
            $dbArgs += "/DumpResult `"$dbResultFile`""
            $dbArgs += "/DisableStartupDialogs"
            $dbArgs += "/DisableStartupMessages"

            $dbDisplay = Protect-Secrets ($dbArgs -join ' ') $script:AllSecrets
            Write-Host "Running follow-up DB update: 1cv8.exe $dbDisplay"
            $dbTimeout = if ($PSBoundParameters.ContainsKey('TimeoutSeconds')) { $TimeoutSeconds } else { 0 }
            $dbRun = Invoke-PlatformProcess $V8Path $dbArgs $dbTimeout
            $dbExit = $dbRun.ExitCode
            $dbUpdateOutput = $dbRun.Output
            $dbUpdateLogContent = Read-PlatformTextFile $dbOutFile

            if ($dbRun.TimedOut) {
                Write-Host "Error: repository unlock SUCCEEDED, but follow-up /UpdateDBCfg exceeded $dbTimeout s and was terminated. Do NOT repeat unlock -Force; run /UpdateDBCfg (db-update.ps1) after checking sessions." -ForegroundColor Red
                $exitCode = 1
            } else {
                $dbResText = Read-PlatformTextFile $dbResultFile
                $dbResCode = $null
                if ($null -ne $dbResText -and $dbResText.Trim() -match '^-?\d+') { $dbResCode = [int]$Matches[0] }
                if ($dbExit -eq 0) {
                    if ($null -eq $dbResCode) {
                        Write-Host "[error] follow-up /UpdateDBCfg exited 0 but /DumpResult was not written" -ForegroundColor Red
                        $dbExit = 1
                    } elseif ($dbResCode -ne 0) {
                        Write-Host "[error] follow-up /UpdateDBCfg exited 0 but /DumpResult reports $dbResCode" -ForegroundColor Red
                        $dbExit = $dbResCode
                    }
                }
                $dbLogFailures = Find-LogFailures $dbUpdateLogContent $script:DbUpdateFatalLogPatterns
                if ($dbExit -eq 0 -and $dbLogFailures.Count -gt 0) {
                    Write-Host "[error] follow-up /UpdateDBCfg /Out log contains $($dbLogFailures.Count) failure line(s) although the platform exited 0:" -ForegroundColor Red
                    foreach ($f in $dbLogFailures) { Write-Host ("  " + (Protect-Secrets $f $script:AllSecrets)) -ForegroundColor Red }
                    $dbExit = 1
                }
                if ($dbExit -eq 0) {
                    Write-Host "Database configuration updated (/UpdateDBCfg) after forced unlock." -ForegroundColor Green
                } else {
                    Write-Host "Error: repository unlock SUCCEEDED (main configuration reverted), but follow-up /UpdateDBCfg failed (code: $dbExit)$(Get-ExitAnnotation $dbExit)." -ForegroundColor Red
                    Write-Host "       Do NOT repeat unlock -Force; close competing sessions and run /UpdateDBCfg (db-update.ps1)." -ForegroundColor Yellow
                    if (Get-Command Write-1CLockHintIfApplicable -ErrorAction SilentlyContinue) {
                        Write-1CLockHintIfApplicable -LogText ("$dbUpdateLogContent`n$dbUpdateOutput") -CandidatePaths @($InfoBasePath)
                    }
                    $exitCode = 1
                }
            }
        }
        Write-Host "[git] Do NOT commit files of discarded objects to git; restore local source files by re-exporting from the infobase (db-dump-xml -Mode Partial / /getconfigfiles), not via git checkout (docs/repo-sdlc.md)." -ForegroundColor Yellow
    } elseif ($Operation -eq 'unlock' -and $Force -and $exitCode -ne 0 -and $parsed -and $parsed.Received.Count -gt 0) {
        Write-Host "[warning] forced unlock failed (code $exitCode), but $($parsed.Received.Count) object(s) were reverted in the main configuration; run /UpdateDBCfg (db-update.ps1) once the conflict is resolved." -ForegroundColor Yellow
    }

    # --- Result ---
    if ($exitCode -eq 0) {
        Write-Host "Repository operation '$Operation' completed successfully" -ForegroundColor Green
        if ($Operation -eq 'dump') {
            if (Test-Path -LiteralPath $OutputFile) {
                $size = (Get-Item -LiteralPath $OutputFile).Length
                Write-Host "Dump file: $OutputFile ($size bytes)"
            } else {
                Write-Host "[error] the platform exited 0 but $OutputFile was not created" -ForegroundColor Red
                $exitCode = 1
            }
        }
    } else {
        Write-Host "Repository operation '$Operation' failed (code: $exitCode)$(Get-ExitAnnotation $exitCode)" -ForegroundColor Red
        Write-ConnectionHint $logContent $RepositoryPath $RepositoryUser
        if (Get-Command Write-1CLockHintIfApplicable -ErrorAction SilentlyContinue) {
            Write-1CLockHintIfApplicable -LogText ("$logContent`n$($run.Output)") -CandidatePaths @($InfoBasePath, $OutputFile)
        }
    }

    if ($logContent) {
        Write-Host "--- Log (/Out) ---"
        $lt = (Protect-Secrets $logContent $script:AllSecrets).TrimEnd()
        if ($lt.Length -gt 65536) { $lt = "[... обрезано ...]`r`n" + $lt.Substring($lt.Length - 65536) }
        Write-Host $lt
        Write-Host "--- End ---"
    }
    Write-PlatformOutput (Protect-Secrets $run.Output $script:AllSecrets)
    if ($dbUpdateLogContent) {
        Write-Host "--- Follow-up /UpdateDBCfg Log (/Out) ---"
        $dlt = (Protect-Secrets $dbUpdateLogContent $script:AllSecrets).TrimEnd()
        if ($dlt.Length -gt 65536) { $dlt = "[... обрезано ...]`r`n" + $dlt.Substring($dlt.Length - 65536) }
        Write-Host $dlt
        Write-Host "--- End ---"
    }
    Write-PlatformOutput (Protect-Secrets $dbUpdateOutput $script:AllSecrets)

    # --- Report: print a bounded excerpt, keep the full file for targeted reads ---
    if (($reportOps -contains $Operation) -and $exitCode -eq 0) {
        $report = Read-PlatformTextFile $ReportFile
        if ($null -eq $report) {
            Write-Host "[error] the platform exited 0 but the report file was not created: $ReportFile" -ForegroundColor Red
            $exitCode = 1
        } else {
            Write-Host "Report file: $ReportFile ($($report.Length) chars)"
            Write-Host "--- Report ---"
            if ($report.Length -gt $MaxReportChars) {
                Write-Host $report.Substring(0, $MaxReportChars)
                Write-Host "[... обрезано: показаны первые $MaxReportChars из $($report.Length) символов; полный отчёт — в файле выше ...]"
            } else {
                Write-Host $report
            }
            Write-Host "--- End ---"
            if ($Operation -eq 'history' -and $Audit) {
                Invoke-HistoryAudit $ReportFile
                if ($script:AuditExitCode -ne 0) { $exitCode = $script:AuditExitCode }
            }
        }
    }

    exit $exitCode

} finally {
    if (Test-Path -LiteralPath $tempDir) {
        Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
