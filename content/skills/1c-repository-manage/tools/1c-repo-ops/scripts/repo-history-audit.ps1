# repo-history-audit v1.0 — offline audit of 1C /ConfigurationRepositoryReport output
# Part of the 1c-repository-manage skill (1c-rules).
# Audit checks and MXL cell parsing adapted from vgtitov/bsl-ai-toolkit v2.10.0 (MIT;
# see content/skills/1c-repository-manage/NOTICE.md), extended for 1C -ReportFormat txt
# plain-text reports and consecutive multi-author transition detection.
<#
.SYNOPSIS
    Аудит отчёта по версиям хранилища конфигурации 1С (/ConfigurationRepositoryReport).

.DESCRIPTION
    Разбирает текстовый (-ReportFormat txt) и внутренний табличный (MXL, {"#","..."})
    отчёт /ConfigurationRepositoryReport без запуска платформы 1С и находит:
      - пустые комментарии к помещениям;
      - комментарии без номера задачи (-TicketPattern);
      - удаления объектов метаданных;
      - правки одного объекта разными авторами подряд (с исключением массовых версий);
      - расхождения с файлом одобренных задач (-ApprovedTasksFile).

    Коды возврата:
      0 — отчёт разобран и проверен (при -FailOnFindings — замечаний нет);
      1 — ошибка параметров, чтения файла или нераспознанный формат отчёта;
      2 — найдены замечания аудита (только при -FailOnFindings).

.EXAMPLE
    .\repo-history-audit.ps1 -ReportFile "C:\Temp\history.txt"

.EXAMPLE
    .\repo-history-audit.ps1 -ReportFile "C:\Temp\history.txt" -TicketPattern "COM-\d+" -ApprovedTasksFile "approved.txt" -MarkdownOut "audit.md"
#>

[CmdletBinding(PositionalBinding = $false)]
param(
    [Parameter(Mandatory = $false)]
    [string]$ReportFile,

    [Parameter(Mandatory = $false)]
    [int]$BeginVersion = 0,

    [Parameter(Mandatory = $false)]
    [int]$EndVersion = 0,

    [Parameter(Mandatory = $false)]
    [string]$Since = '',

    [Parameter(Mandatory = $false)]
    [string]$TicketPattern = '[A-Z][A-Z0-9]+-\d+',

    [Parameter(Mandatory = $false)]
    [string]$ApprovedTasksFile = '',

    [Parameter(Mandatory = $false)]
    [int]$MassThreshold = 100,

    [Parameter(Mandatory = $false)]
    [string]$MarkdownOut = '',

    [Parameter(Mandatory = $false)]
    [switch]$Json,

    [Parameter(Mandatory = $false)]
    [switch]$FailOnFindings
)

trap {
    Write-Host "Error: $($_.Exception.Message) ($($_.InvocationInfo.ScriptName):$($_.InvocationInfo.ScriptLineNumber))" -ForegroundColor Red
    exit 1
}

$ErrorActionPreference = 'Stop'
$OutputEncoding = [System.Text.Encoding]::UTF8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

function Read-PlatformTextFile {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    $bytes = [System.IO.File]::ReadAllBytes($Path)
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

function Read-MxlCells {
    param([string]$Text)
    $cells = New-Object System.Collections.Generic.List[string]
    $matches = [regex]::Matches($Text, '\{"#","((?:[^"]|"")*)"\}')
    foreach ($m in $matches) {
        $cells.Add($m.Groups[1].Value.Replace('""', '"'))
    }
    return $cells.ToArray()
}

function Parse-MxlRepoReport {
    param([string]$Text)
    $fieldMap = @{
        'Пользователь:'         = 'user'
        'Дата создания:'        = 'date'
        'Время создания:'       = 'time'
        'Версия конфигурации:'  = 'cfg_version'
        'Комментарий:'          = 'comment'
    }
    $kindMap = @{
        'Добавлены:' = '+'
        'Добавлены'  = '+'
        'Изменены:'  = '~'
        'Изменены'   = '~'
        'Удалены:'   = '-'
        'Удалены'    = '-'
    }
    $cells = Read-MxlCells $Text
    $versions = New-Object System.Collections.Generic.List[object]
    $cur = $null
    $field = $null
    $kind = $null

    foreach ($c in $cells) {
        $trimmed = $c.Trim()
        if ($trimmed -eq 'Версия:') {
            $cur = [pscustomobject]@{
                ver         = $null
                user        = ''
                date        = ''
                time        = ''
                cfg_version = ''
                comment     = ''
                tickets     = @()
                objects     = New-Object System.Collections.Generic.List[object]
            }
            $versions.Add($cur)
            $field = 'ver'
            $kind = $null
            continue
        }
        if ($null -eq $cur) { continue }
        if ($fieldMap.ContainsKey($trimmed)) {
            $field = $fieldMap[$trimmed]
            $kind = $null
            continue
        }
        if ($kindMap.ContainsKey($trimmed)) {
            $field = $null
            $kind = $kindMap[$trimmed]
            continue
        }
        if ($null -ne $kind) {
            if ($trimmed -match '^\d+$') { continue }
            if ($trimmed) {
                $cur.objects.Add([pscustomobject]@{ kind = $kind; name = $trimmed })
            }
            continue
        }
        if ($field -eq 'ver') {
            if ($trimmed -match '^\d+$') { $cur.ver = [int]$trimmed }
            $field = $null
            continue
        }
        if ($null -ne $field) {
            $cur.$field = $c
            $field = $null
        }
    }
    return $versions.ToArray()
}

function Test-StrictTxtObjectSections {
    param(
        [System.Collections.Generic.List[string]]$BodyLines,
        [int]$StartIdx,
        [int]$LastNonEmpty
    )
    $objects = New-Object System.Collections.Generic.List[object]
    $pos = $StartIdx
    while ($pos -le $LastNonEmpty) {
        $ln = $BodyLines[$pos]
        if ($ln -notmatch '^\t+(Добавлены|Изменены|Удалены)\t+(\d+)\s*$') {
            return $null
        }
        $secName = $Matches[1]
        $count = [int]$Matches[2]
        if ($count -lt 1) { return $null }
        $secKind = switch ($secName) {
            'Добавлены' { '+' }
            'Изменены'  { '~' }
            'Удалены'   { '-' }
        }
        $pos++
        if (($pos + $count - 1) -gt $LastNonEmpty) { return $null }
        for ($k = 0; $k -lt $count; $k++) {
            $objLine = $BodyLines[$pos + $k]
            if ($objLine -notmatch '^\t+\S') { return $null }
            if ($objLine -match '^\t+(Добавлены|Изменены|Удалены)\t+\d+\s*$') { return $null }
            $objects.Add([pscustomobject]@{ kind = $secKind; name = $objLine.Trim() })
        }
        $pos += $count
    }
    if ($objects.Count -eq 0) { return $null }
    return ,$objects
}

function Parse-TxtRepoReport {
    param([string]$Text)
    $lines = ($Text -replace "`r`n", "`n" -replace "`r", "`n") -split "`n"
    $versions = New-Object System.Collections.Generic.List[object]
    $cur = $null
    $inComment = $false
    $inlineComment = ''
    $bodyLines = $null
    $kind = $null

    $flushVersion = {
        if ($null -ne $cur -and $inComment -and $null -ne $bodyLines) {
            $lastNonEmpty = $bodyLines.Count - 1
            while ($lastNonEmpty -ge 0 -and [string]::IsNullOrWhiteSpace($bodyLines[$lastNonEmpty])) {
                $lastNonEmpty--
            }

            $splitIdx = -1
            $tailObjects = $null

            if ($lastNonEmpty -ge 0) {
                # Pass 1: standard 1C -ReportFormat txt — tab-delimited counted sections
                # preceded by a blank line (or start of body when inline comment is empty).
                for ($idx = 0; $idx -le $lastNonEmpty; $idx++) {
                    if ($bodyLines[$idx] -notmatch '^\t+(Добавлены|Изменены|Удалены)\t+\d+\s*$') { continue }
                    $hasBoundary = if ($idx -eq 0) { -not $inlineComment } else { [string]::IsNullOrWhiteSpace($bodyLines[$idx - 1]) }
                    if (-not $hasBoundary) { continue }
                    $cand = Test-StrictTxtObjectSections -BodyLines $bodyLines -StartIdx $idx -LastNonEmpty $lastNonEmpty
                    if ($null -ne $cand) {
                        $splitIdx = $idx
                        $tailObjects = $cand
                        break
                    }
                }

                # Pass 2: fallback without blank separator line before strict tab+count sections.
                if ($null -eq $tailObjects) {
                    for ($idx = 0; $idx -le $lastNonEmpty; $idx++) {
                        if ($bodyLines[$idx] -notmatch '^\t+(Добавлены|Изменены|Удалены)\t+\d+\s*$') { continue }
                        if ($idx -gt 0 -and $bodyLines[$idx - 1] -match '^\t') { continue }
                        $cand = Test-StrictTxtObjectSections -BodyLines $bodyLines -StartIdx $idx -LastNonEmpty $lastNonEmpty
                        if ($null -ne $cand) {
                            $splitIdx = $idx
                            $tailObjects = $cand
                            break
                        }
                    }
                }
            }

            if ($null -ne $tailObjects) {
                foreach ($objItem in $tailObjects) {
                    $cur.objects.Add($objItem)
                }
            }

            $commentAll = New-Object System.Collections.Generic.List[string]
            if ($inlineComment) { $commentAll.Add($inlineComment) }
            $commentLimit = if ($splitIdx -ge 0) { $splitIdx } else { $bodyLines.Count }
            for ($idx = 0; $idx -lt $commentLimit; $idx++) {
                $commentAll.Add($bodyLines[$idx])
            }

            $start = 0
            while ($start -lt $commentAll.Count -and [string]::IsNullOrWhiteSpace($commentAll[$start])) { $start++ }
            $end = $commentAll.Count - 1
            while ($end -ge $start -and [string]::IsNullOrWhiteSpace($commentAll[$end])) { $end-- }
            if ($start -le $end) {
                $slice = @(for ($idx = $start; $idx -le $end; $idx++) { $commentAll[$idx].TrimEnd() })
                $cur.comment = ($slice -join "`n")
            } else {
                $cur.comment = ''
            }

            $bodyLines = $null
            $inlineComment = ''
        }
        $inComment = $false
    }

    foreach ($rawLine in $lines) {
        $line = $rawLine.TrimStart([char]0xFEFF)
        if ($line -match '^Версия:\s*(\d+)\s*$') {
            $verNum = [int]$Matches[1]
            . $flushVersion
            $cur = [pscustomobject]@{
                ver         = $verNum
                user        = ''
                date        = ''
                time        = ''
                cfg_version = ''
                comment     = ''
                tickets     = @()
                objects     = New-Object System.Collections.Generic.List[object]
            }
            $versions.Add($cur)
            $kind = $null
            $inComment = $false
            $inlineComment = ''
            $bodyLines = $null
            continue
        }
        if ($null -eq $cur) { continue }

        if ($inComment) {
            $bodyLines.Add($line)
            continue
        }

        if ($null -eq $kind) {
            if ($line -match '^Версия конфигурации:\s*(.*)$') { $cur.cfg_version = $Matches[1].Trim(); continue }
            if ($line -match '^Пользователь:\s*(.*)$')        { $cur.user = $Matches[1].Trim(); continue }
            if ($line -match '^Дата создания:\s*(.*)$')       { $cur.date = $Matches[1].Trim(); continue }
            if ($line -match '^Время создания:\s*(.*)$')      { $cur.time = $Matches[1].Trim(); continue }
            if ($line -match '^Комментарий:\s*(.*)$') {
                $inComment = $true
                $inlineComment = $Matches[1].Trim()
                $bodyLines = New-Object System.Collections.Generic.List[string]
                continue
            }
        }

        if ($line -match '^\t+(Добавлены|Изменены|Удалены)\t+\d+\s*$') {
            $kind = switch ($Matches[1]) {
                'Добавлены' { '+' }
                'Изменены'  { '~' }
                'Удалены'   { '-' }
            }
            continue
        }

        if ($null -ne $kind) {
            $obj = $line.Trim()
            if ($obj) {
                $cur.objects.Add([pscustomobject]@{ kind = $kind; name = $obj })
            }
        }
    }
    . $flushVersion
    return $versions.ToArray()
}

function Parse-RepoReport {
    param([string]$Text)
    if ($null -eq $Text -or -not $Text.Trim()) {
        return [pscustomobject]@{ Format = 'empty'; HasTitle = $false; Versions = @() }
    }
    $norm = $Text.Replace('ё', 'е').Replace('Ё', 'Е')
    $hasTitle = ($norm -match 'Отчет по версиям хранилища')
    $isMxl = ($Text.StartsWith('MOXCEL') -or ($Text -match '\{"#","Версия:"\}') -or (($Text -match '\{"#","') -and -not ($Text -match '(?m)^Версия:\s*\d+')))
    if ($isMxl) {
        $vs = @(Parse-MxlRepoReport $Text)
        return [pscustomobject]@{ Format = 'mxl'; HasTitle = $hasTitle; Versions = $vs }
    }
    $vs = @(Parse-TxtRepoReport $Text)
    return [pscustomobject]@{ Format = 'txt'; HasTitle = $hasTitle; Versions = $vs }
}

function ConvertTo-VersionDate {
    param([string]$DateStr, [string]$TimeStr)
    if (-not $DateStr) { return $null }
    $combined = ($DateStr.Trim() + ' ' + ($TimeStr.Trim())).Trim()
    $formats = @('dd.MM.yyyy H:mm:ss', 'dd.MM.yyyy HH:mm:ss', 'd.M.yyyy H:mm:ss', 'dd.MM.yyyy', 'd.M.yyyy')
    $dt = [datetime]::MinValue
    foreach ($fmt in $formats) {
        if ([datetime]::TryParseExact($combined, $fmt, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$dt)) {
            return $dt
        }
    }
    return $null
}

# --- Validate arguments ---
if (-not $ReportFile) {
    Write-Host "Error: -ReportFile is required (path to /ConfigurationRepositoryReport output)" -ForegroundColor Red
    exit 1
}
if (-not (Test-Path -LiteralPath $ReportFile -PathType Leaf)) {
    Write-Host "Error: report file not found: $ReportFile" -ForegroundColor Red
    exit 1
}
if ($BeginVersion -lt 0 -or $EndVersion -lt 0) {
    Write-Host "Error: -BeginVersion and -EndVersion must be >= 0" -ForegroundColor Red
    exit 1
}
if ($BeginVersion -gt 0 -and $EndVersion -gt 0 -and $BeginVersion -gt $EndVersion) {
    Write-Host "Error: -BeginVersion ($BeginVersion) cannot exceed -EndVersion ($EndVersion)" -ForegroundColor Red
    exit 1
}
if ($MassThreshold -lt 0) {
    Write-Host "Error: -MassThreshold must be >= 0" -ForegroundColor Red
    exit 1
}

$sinceDate = $null
if ($Since) {
    $parsedSince = [datetime]::MinValue
    if (-not [datetime]::TryParseExact($Since.Trim(), 'dd.MM.yyyy', [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$parsedSince)) {
        Write-Host "Error: -Since expects dd.MM.yyyy (got '$Since')" -ForegroundColor Red
        exit 1
    }
    $sinceDate = $parsedSince
}

$ticketRegex = $null
if ($TicketPattern) {
    try {
        $ticketRegex = New-Object System.Text.RegularExpressions.Regex($TicketPattern)
    } catch {
        Write-Host "Error: invalid -TicketPattern regex '$TicketPattern': $($_.Exception.Message)" -ForegroundColor Red
        exit 1
    }
}

$approvedSet = $null
if ($ApprovedTasksFile) {
    if (-not (Test-Path -LiteralPath $ApprovedTasksFile -PathType Leaf)) {
        Write-Host "Error: -ApprovedTasksFile not found: $ApprovedTasksFile" -ForegroundColor Red
        exit 1
    }
    $approvedText = Read-PlatformTextFile $ApprovedTasksFile
    $approvedSet = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::Ordinal)
    foreach ($ln in (($approvedText -replace "`r`n", "`n") -split "`n")) {
        $t = $ln.Trim()
        if (-not $t -or $t.StartsWith('#')) { continue }
        [void]$approvedSet.Add($t)
    }
}

# --- Read and parse report ---
$rawText = Read-PlatformTextFile $ReportFile
$parsed = Parse-RepoReport $rawText
$allVersions = @($parsed.Versions)

$hasUnparsedVer = @($allVersions | Where-Object { $null -eq $_.ver }).Count -gt 0
if (($allVersions.Count -eq 0 -and -not $parsed.HasTitle) -or $hasUnparsedVer) {
    Write-Host "Error: repository report could not be parsed (expected Russian /ConfigurationRepositoryReport in txt or mxl format): $ReportFile" -ForegroundColor Red
    exit 1
}

# Sort ascending by version number for chronological analysis
$versions = @($allVersions | Sort-Object { $_.ver })

if ($BeginVersion -gt 0) {
    $versions = @($versions | Where-Object { $_.ver -ge $BeginVersion })
}
if ($EndVersion -gt 0) {
    $versions = @($versions | Where-Object { $_.ver -le $EndVersion })
}
if ($null -ne $sinceDate) {
    $versions = @($versions | Where-Object {
        $dt = ConvertTo-VersionDate $_.date $_.time
        if ($null -eq $dt) { $true } else { $dt -ge $sinceDate }
    })
}

# --- Audit checks ---
$findings = New-Object System.Collections.Generic.List[object]
$notices  = New-Object System.Collections.Generic.List[object]
$tickets  = [ordered]@{}
$touched  = @{}

foreach ($v in $versions) {
    $commentText = if ($null -ne $v.comment) { [string]$v.comment } else { '' }
    $verTickets = New-Object System.Collections.Generic.List[string]
    if ($null -ne $ticketRegex -and $commentText) {
        $seenTk = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::Ordinal)
        foreach ($m in $ticketRegex.Matches($commentText)) {
            if ($seenTk.Add($m.Value)) { $verTickets.Add($m.Value) }
        }
        $verTickets.Sort([System.StringComparer]::Ordinal)
    }
    $v.tickets = $verTickets.ToArray()

    foreach ($tk in $verTickets) {
        if (-not $tickets.Contains($tk)) {
            $tickets[$tk] = New-Object System.Collections.Generic.List[int]
        }
        $tickets[$tk].Add([int]$v.ver)
    }

    if (-not $commentText.Trim()) {
        $findings.Add([pscustomobject]@{
            rule     = 'empty_comment'
            severity = 'warning'
            version  = $v.ver
            user     = $v.user
            object   = $null
            message  = "v$($v.ver) ($($v.user)): пустой комментарий"
        })
    } elseif ($null -ne $ticketRegex -and $verTickets.Count -eq 0) {
        $findings.Add([pscustomobject]@{
            rule     = 'missing_ticket'
            severity = 'warning'
            version  = $v.ver
            user     = $v.user
            object   = $null
            message  = "v$($v.ver) ($($v.user)): в комментарии нет номера задачи"
        })
    }

    $deleted = @($v.objects | Where-Object { $_.kind -eq '-' } | ForEach-Object { $_.name })
    if ($deleted.Count -gt 0) {
        $findings.Add([pscustomobject]@{
            rule     = 'deleted_objects'
            severity = 'warning'
            version  = $v.ver
            user     = $v.user
            object   = ($deleted -join ', ')
            message  = "v$($v.ver) ($($v.user)): удалены объекты: $($deleted -join ', ')"
        })
    }

    if ($MassThreshold -gt 0 -and $v.objects.Count -ge $MassThreshold) {
        $notices.Add([pscustomobject]@{
            rule     = 'mass_version'
            severity = 'info'
            version  = $v.ver
            user     = $v.user
            object   = $null
            message  = "v$($v.ver) ($($v.user)): массовая версия ($($v.objects.Count) объектов) — исключена из проверки пересечений авторов"
        })
        continue
    }

    # Deduplicate same object within a single version before tracking consecutive authors
    $seenInVer = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($obj in $v.objects) {
        if (-not $seenInVer.Add($obj.name)) { continue }
        if (-not $touched.ContainsKey($obj.name)) {
            $touched[$obj.name] = New-Object System.Collections.Generic.List[object]
        }
        $touched[$obj.name].Add($v)
    }
}

foreach ($objName in ($touched.Keys | Sort-Object)) {
    $vs = $touched[$objName]
    if ($vs.Count -lt 2) { continue }
    $handoffs = New-Object System.Collections.Generic.List[string]
    for ($i = 1; $i -lt $vs.Count; $i++) {
        $prev = $vs[$i - 1]
        $curr = $vs[$i]
        $u1 = ($prev.user).Trim()
        $u2 = ($curr.user).Trim()
        if ($u1 -ine $u2) {
            $handoffs.Add("v$($prev.ver) $u1 -> v$($curr.ver) $u2")
        }
    }
    if ($handoffs.Count -gt 0) {
        $who = (@($vs | ForEach-Object { "v$($_.ver) $($_.user)" }) -join ', ')
        $findings.Add([pscustomobject]@{
            rule     = 'different_authors_consecutive'
            severity = 'warning'
            version  = $vs[$vs.Count - 1].ver
            user     = $vs[$vs.Count - 1].user
            object   = $objName
            message  = "${objName}: правки разными авторами подряд ($($handoffs -join '; '); все версии: $who) — проверить, что правки не затёрли друг друга"
        })
    }
}

if ($null -ne $approvedSet) {
    foreach ($tk in ($tickets.Keys | Sort-Object)) {
        if (-not $approvedSet.Contains($tk)) {
            $vlist = (@($tickets[$tk] | ForEach-Object { "v$_" }) -join ', ')
            $findings.Add([pscustomobject]@{
                rule     = 'unapproved_ticket'
                severity = 'warning'
                version  = $tickets[$tk][0]
                user     = ''
                object   = $tk
                message  = "${tk}: помещено ($vlist), но нет в одобренном списке"
            })
        }
    }
    foreach ($tk in ($approvedSet | Sort-Object)) {
        if (-not $tickets.Contains($tk)) {
            $findings.Add([pscustomobject]@{
                rule     = 'missing_approved_ticket'
                severity = 'warning'
                version  = $null
                user     = ''
                object   = $tk
                message  = "${tk}: есть в одобренном списке, но в хранилище за период версий нет"
            })
        }
    }
}

# --- Build Markdown report ---
function Build-MarkdownReport {
    param($Versions, $Findings, $Notices, $Tickets, [string]$SourcePath)
    $md = New-Object System.Collections.Generic.List[string]
    $md.Add("# Аудит истории хранилища 1С")
    $md.Add("")
    $md.Add("Источник: ``$SourcePath``")
    if ($Versions.Count -eq 0) {
        $md.Add("")
        $md.Add("Версий за выбранный период нет.")
        return ($md -join "`n") + "`n"
    }
    $first = $Versions[0]
    $last  = $Versions[$Versions.Count - 1]
    $md.Add("Версий: $($Versions.Count) (v$($first.ver)–v$($last.ver)), $($first.date) — $($last.date).")
    $md.Add("")
    $md.Add("## Замечания ($($Findings.Count))")
    $md.Add("")
    if ($Findings.Count -eq 0) {
        $md.Add("- замечаний нет")
    } else {
        foreach ($f in $Findings) { $md.Add("- [$($f.rule)] $($f.message)") }
    }
    if ($Notices.Count -gt 0) {
        $md.Add("")
        $md.Add("## Сведения")
        $md.Add("")
        foreach ($n in $Notices) { $md.Add("- $($n.message)") }
    }
    $md.Add("")
    $md.Add("## По задачам")
    $md.Add("")
    if ($Tickets.Count -eq 0) {
        $md.Add("Номера задач в комментариях не найдены.")
    } else {
        $byVer = @{}
        foreach ($v in $Versions) { $byVer[$v.ver] = $v }
        $md.Add("| Задача | Версии | Авторы |")
        $md.Add("|---|---|---|")
        foreach ($tk in ($Tickets.Keys | Sort-Object)) {
            $vnums = $Tickets[$tk].ToArray()
            $vstr = (@($vnums | ForEach-Object { "v$_" }) -join ', ')
            $authors = (@($vnums | ForEach-Object { $byVer[$_].user } | Select-Object -Unique | Sort-Object) -join ', ')
            $md.Add("| $tk | $vstr | $authors |")
        }
    }
    $md.Add("")
    $md.Add("## Версии")
    $md.Add("")
    foreach ($v in $Versions) {
        $cOneLine = if ($v.comment -and $v.comment.Trim()) { (($v.comment -split "`n") -join ' / ') } else { '—' }
        $md.Add("### v$($v.ver) — $($v.user), $($v.date) $($v.time)")
        $md.Add("")
        $md.Add($cOneLine)
        $md.Add("")
        foreach ($o in $v.objects) {
            $md.Add("- ``$($o.kind)`` $($o.name)")
        }
        $md.Add("")
    }
    return ($md -join "`n") + "`n"
}

if ($MarkdownOut) {
    $mdFull = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine((Get-Location).ProviderPath, $MarkdownOut))
    $mdDir = Split-Path $mdFull -Parent
    if ($mdDir) { [void][System.IO.Directory]::CreateDirectory($mdDir) }
    $mdText = Build-MarkdownReport $versions $findings $notices $tickets $ReportFile
    [System.IO.File]::WriteAllText($mdFull, $mdText, (New-Object System.Text.UTF8Encoding($false)))
    if (-not $Json) {
        Write-Host "Markdown report written: $mdFull" -ForegroundColor Green
    }
}

# --- Output ---
if ($Json) {
    $ticketsOut = [ordered]@{}
    foreach ($tk in ($tickets.Keys | Sort-Object)) {
        $ticketsOut[$tk] = $tickets[$tk].ToArray()
    }
    $versionsOut = @(foreach ($v in $versions) {
        [pscustomobject]@{
            ver         = $v.ver
            user        = $v.user
            date        = $v.date
            time        = $v.time
            cfg_version = $v.cfg_version
            comment     = $v.comment
            tickets     = @($v.tickets)
            objects     = @(foreach ($o in $v.objects) { [pscustomobject]@{ kind = $o.kind; name = $o.name } })
        }
    })
    $payload = [pscustomobject]@{
        reportFile    = $ReportFile
        format        = $parsed.Format
        versionCount  = $versions.Count
        findingCount  = $findings.Count
        noticeCount   = $notices.Count
        findings      = $findings.ToArray()
        notices       = $notices.ToArray()
        tickets       = $ticketsOut
        versions      = $versionsOut
    }
    Write-Output ($payload | ConvertTo-Json -Depth 6)
} else {
    Write-Host "=== Аудит истории хранилища 1С ===" -ForegroundColor Cyan
    Write-Host "Отчёт: $ReportFile (формат: $($parsed.Format))"
    if ($versions.Count -eq 0) {
        Write-Host "Версий за выбранный период нет." -ForegroundColor Green
    } else {
        $first = $versions[0]
        $last  = $versions[$versions.Count - 1]
        Write-Host "Версий: $($versions.Count) (v$($first.ver)–v$($last.ver)), $($first.date) — $($last.date)"
    }
    if ($findings.Count -eq 0) {
        Write-Host "Замечаний нет." -ForegroundColor Green
    } else {
        Write-Host "Замечания ($($findings.Count)):" -ForegroundColor Yellow
        foreach ($f in $findings) {
            Write-Host "  [$($f.rule)] $($f.message)" -ForegroundColor Yellow
        }
    }
    if ($notices.Count -gt 0) {
        Write-Host "Сведения ($($notices.Count)):" -ForegroundColor Cyan
        foreach ($n in $notices) {
            Write-Host "  [info] $($n.message)"
        }
    }
    if ($tickets.Count -gt 0) {
        Write-Host "Задачи ($($tickets.Count)):"
        foreach ($tk in ($tickets.Keys | Sort-Object)) {
            $vstr = (@($tickets[$tk] | ForEach-Object { "v$_" }) -join ', ')
            Write-Host "  ${tk}: $vstr"
        }
    }
}

if ($FailOnFindings -and $findings.Count -gt 0) {
    exit 2
}
exit 0
