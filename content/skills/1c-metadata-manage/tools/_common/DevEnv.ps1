# DevEnv.ps1 - read project settings from `.dev.env`.
#
# In the 1c-rules toolkit `.dev.env` at the project root is the single source of
# truth for project parameters. The vendored cc-1c-skills scripts natively read
# `.v8-project.json`; a small patch inside their own lookup functions consults
# this helper first, so a project only ever maintains `.dev.env`.
#
# Dot-sourced from inside those functions (`. (Join-Path $PSScriptRoot
# '..\..\_common\DevEnv.ps1')`), which scopes the definitions to the caller and
# keeps the patch self-contained - no top-level ordering to preserve on the next
# upstream sync.
#
# NOTE: pure ASCII on purpose (Windows PowerShell 5.1 reads a BOM-less .ps1 as ANSI).

function Find-1CDevEnvFile {
    # Nearest `.dev.env` walking up from the working directory, like the
    # `.v8-project.json` lookup it complements. Returns $null when absent.
    param([string]$StartDir)

    $dir = if ($StartDir) { $StartDir } else { (Get-Location).ProviderPath }
    for ($i = 0; $i -lt 20 -and $dir; $i++) {
        $candidate = Join-Path $dir '.dev.env'
        if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
        $parent = Split-Path $dir -Parent
        if (-not $parent -or $parent -eq $dir) { break }
        $dir = $parent
    }
    return $null
}

function Get-1CDevEnvValueFromFile {
    # Single KEY value from an explicit `.dev.env` path. Returns '' when absent.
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
                # Quoted paths must still resolve with Test-Path: PLATFORM_PATH="C:\1cv8".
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

function Get-1CDevEnvValue {
    # Single KEY value from `.dev.env`. Returns '' when the file, the key or the
    # value is missing - every caller treats '' as "not configured" and falls
    # through to its own next source. Never throws: a malformed .dev.env must not
    # break a metadata operation.
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [string]$StartDir,
        [switch]$PreserveInnerSpace
    )

    $file = Find-1CDevEnvFile -StartDir $StartDir
    if (-not $file) { return '' }
    return (Get-1CDevEnvValueFromFile -File $file -Name $Name -PreserveInnerSpace:$PreserveInnerSpace)
}

function Split-1CDevEnvArgList {
    # Split a comma-separated argument string respecting single/double quotes (including
    # 1C doubled quotes "" inside double-quoted segments). Empty entries are dropped.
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

function Get-1CDevEnvArgsFromFile {
    param(
        [Parameter(Mandatory = $true)][string]$File,
        [Parameter(Mandatory = $true)][string]$Name
    )

    $raw = Get-1CDevEnvValueFromFile -File $File -Name $Name -PreserveInnerSpace
    if (-not $raw) { return @() }
    return @(Split-1CDevEnvArgList $raw)
}

function Get-1CDevEnvArgs {
    # Comma-separated argument list from `.dev.env` (PLATFORM_ARGS / IBCMD_ARGS)
    # as a string array. Empty array when unset - same contract as the
    # `.v8-project.json` v8args / ibcmdargs lookup this shadows.
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [string]$StartDir
    )

    $file = Find-1CDevEnvFile -StartDir $StartDir
    if (-not $file) { return @() }
    return @(Get-1CDevEnvArgsFromFile -File $file -Name $Name)
}

function ConvertFrom-1CInfoBaseSpec {
    # Normalize INFOBASE_KIND + INFOBASE_PATH (plain path, File="...", server/ref,
    # server\ref, or Srvr="...";Ref="...";) into a comparable record.
    param([string]$PathValue, [string]$KindValue, [string]$BaseDir)

    $raw = if ($null -eq $PathValue) { '' } else { $PathValue.Trim() }
    if (-not $raw) { return @{ Kind = ''; FilePath = ''; Server = ''; Ref = '' } }
    if ($raw.Length -ge 2 -and $raw[0] -eq $raw[-1] -and ($raw[0] -eq '"' -or $raw[0] -eq "'")) {
        $raw = $raw.Substring(1, $raw.Length - 2).Trim()
    }
    if (-not $raw) { return @{ Kind = ''; FilePath = ''; Server = ''; Ref = '' } }

    $fileVal = $null
    if ($raw -match '^(?i)(?:^|;)\s*File\s*=\s*"([^"]+)"(?:\s*;|\s*$)') {
        $fileVal = $Matches[1].Trim()
    } elseif ($raw -match '^(?i)(?:^|;)\s*File\s*=\s*([^;"'']+)(?:\s*;|\s*$)') {
        $fileVal = $Matches[1].Trim()
    }
    if ($null -ne $fileVal) {
        $fp = $fileVal
        if ($fp -notmatch '^([A-Za-z]:[\\/]|[\\/]{2})' -and $BaseDir) {
            $fp = if ($fp -match '^[\\/]') { [System.IO.Path]::GetPathRoot($BaseDir).TrimEnd('\', '/') + $fp } else { [System.IO.Path]::Combine($BaseDir, $fp) }
        }
        try { $fp = [System.IO.Path]::GetFullPath($fp) } catch {}
        while ($fp.Length -gt 3 -and ($fp[-1] -eq '\' -or $fp[-1] -eq '/')) { $fp = $fp.Substring(0, $fp.Length - 1) }
        return @{ Kind = 'file'; FilePath = $fp; Server = ''; Ref = '' }
    }

    $mSrv = [regex]::Match($raw, '(?i)(?:^|;)\s*Srvr\s*=\s*"?([^";]+)"?')
    $mRef = [regex]::Match($raw, '(?i)(?:^|;)\s*Ref\s*=\s*"?([^";]+)"?')
    if ($mSrv.Success -and $mRef.Success) {
        return @{ Kind = 'server'; FilePath = ''; Server = $mSrv.Groups[1].Value.Trim(); Ref = $mRef.Groups[1].Value.Trim() }
    }

    $kind = if ($KindValue) { $KindValue.Trim().ToLowerInvariant() } else { 'file' }
    if ($kind -eq 'server') {
        $parts = $raw -split '[\\/]', 2
        if ($parts.Count -eq 2 -and $parts[0].Trim() -and $parts[1].Trim()) {
            return @{ Kind = 'server'; FilePath = ''; Server = $parts[0].Trim(); Ref = $parts[1].Trim() }
        }
        return @{ Kind = ''; FilePath = ''; Server = ''; Ref = '' }
    }

    $fp = $raw
    if ($fp -notmatch '^([A-Za-z]:[\\/]|[\\/]{2})' -and $BaseDir) {
        $fp = if ($fp -match '^[\\/]') { [System.IO.Path]::GetPathRoot($BaseDir).TrimEnd('\', '/') + $fp } else { [System.IO.Path]::Combine($BaseDir, $fp) }
    }
    try { $fp = [System.IO.Path]::GetFullPath($fp) } catch {}
    while ($fp.Length -gt 3 -and ($fp[-1] -eq '\' -or $fp[-1] -eq '/')) { $fp = $fp.Substring(0, $fp.Length - 1) }
    return @{ Kind = 'file'; FilePath = $fp; Server = ''; Ref = '' }
}

function Test-1CDevEnvInfoBaseMatch {
    # Compare an explicit target infobase against a specific `.dev.env` file.
    # Returns 'match' | 'mismatch' | 'unbound'.
    param(
        [Parameter(Mandatory = $true)][string]$EnvFile,
        [string]$InfoBasePath,
        [string]$InfoBaseServer,
        [string]$InfoBaseRef
    )

    $envIbPath = Get-1CDevEnvValueFromFile -File $EnvFile -Name 'INFOBASE_PATH'
    if (-not $envIbPath) { return 'unbound' }
    $envIbKind = Get-1CDevEnvValueFromFile -File $EnvFile -Name 'INFOBASE_KIND'
    $envDir = Split-Path $EnvFile -Parent
    $spec = ConvertFrom-1CInfoBaseSpec -PathValue $envIbPath -KindValue $envIbKind -BaseDir $envDir
    if (-not $spec.Kind) { return 'mismatch' }

    if ($InfoBaseServer -and $InfoBaseRef) {
        if ($spec.Kind -eq 'server' -and
            $spec.Server.Equals($InfoBaseServer.Trim(), [System.StringComparison]::OrdinalIgnoreCase) -and
            $spec.Ref.Equals($InfoBaseRef.Trim(), [System.StringComparison]::OrdinalIgnoreCase)) {
            return 'match'
        }
        return 'mismatch'
    }
    if ($InfoBasePath) {
        $targetPath = $InfoBasePath.Trim()
        try { $targetPath = [System.IO.Path]::GetFullPath($targetPath) } catch {}
        while ($targetPath.Length -gt 3 -and ($targetPath[-1] -eq '\' -or $targetPath[-1] -eq '/')) {
            $targetPath = $targetPath.Substring(0, $targetPath.Length - 1)
        }
        if ($spec.Kind -eq 'file' -and
            $spec.FilePath.Equals($targetPath, [System.StringComparison]::OrdinalIgnoreCase)) {
            return 'match'
        }
        return 'mismatch'
    }
    return 'mismatch'
}

function Find-1CDevEnvForInfoBase {
    # Locate the `.dev.env` that owns the selected infobase without mixing two bases.
    # 1) For a file infobase, walk up from its directory first (finds Base B's own .dev.env
    #    even when invoked from Project A's working directory).
    # 2) Otherwise check the nearest `.dev.env` from StartDir / cwd.
    # Returns @{ State = 'match'|'mismatch'|'unbound'|'none'; File = <path|null>; CwdFile = <path|null> }.
    param(
        [string]$InfoBasePath,
        [string]$InfoBaseServer,
        [string]$InfoBaseRef,
        [string]$StartDir
    )

    $cwdEnv = Find-1CDevEnvFile -StartDir $StartDir
    if ($InfoBasePath) {
        $dir = $InfoBasePath.Trim()
        try { $dir = [System.IO.Path]::GetFullPath($dir) } catch {}
        for ($i = 0; $i -lt 20 -and $dir; $i++) {
            $cand = Join-Path $dir '.dev.env'
            if (Test-Path -LiteralPath $cand -PathType Leaf) {
                $st = Test-1CDevEnvInfoBaseMatch -EnvFile $cand -InfoBasePath $InfoBasePath
                if ($st -eq 'match') {
                    return @{ State = 'match'; File = $cand; CwdFile = $cwdEnv }
                }
                break
            }
            $parent = Split-Path $dir -Parent
            if (-not $parent -or $parent -eq $dir) { break }
            $dir = $parent
        }
    }

    if (-not $cwdEnv) {
        return @{ State = 'none'; File = $null; CwdFile = $null }
    }
    $cwdState = Test-1CDevEnvInfoBaseMatch -EnvFile $cwdEnv -InfoBasePath $InfoBasePath -InfoBaseServer $InfoBaseServer -InfoBaseRef $InfoBaseRef
    return @{ State = $cwdState; File = $cwdEnv; CwdFile = $cwdEnv }
}

function ConvertFrom-1CUnlockTokenValue {
    # Decode a single /UC value segment (double-quoted with 1C "" escapes, single-quoted,
    # or unquoted). Rejects empty/whitespace-only values and trailing tokens.
    param([string]$Raw)

    if ($null -eq $Raw) { return @{ Valid = $false; Value = ''; Duplicate = $false; Trailing = '' } }
    $s = $Raw.Trim()
    if ($s.Length -eq 0) { return @{ Valid = $false; Value = ''; Duplicate = $false; Trailing = '' } }

    if ($s[0] -eq '"') {
        $sb = New-Object System.Text.StringBuilder
        $closed = $false
        $i = 1
        while ($i -lt $s.Length) {
            if ($s[$i] -eq '"') {
                if (($i + 1) -lt $s.Length -and $s[$i + 1] -eq '"') {
                    [void]$sb.Append('"')
                    $i += 2
                    continue
                }
                $closed = $true
                $i++
                break
            }
            [void]$sb.Append($s[$i])
            $i++
        }
        if (-not $closed) { return @{ Valid = $false; Value = ''; Duplicate = $false; Trailing = '' } }
        $tail = $s.Substring($i).Trim()
        if ($tail.Length -gt 0) {
            return @{ Valid = $false; Value = ''; Duplicate = ($tail -match '(?i)(?:^|\s)/UC'); Trailing = $tail }
        }
        $val = $sb.ToString()
        if ([string]::IsNullOrWhiteSpace($val)) { return @{ Valid = $false; Value = ''; Duplicate = $false; Trailing = '' } }
        return @{ Valid = $true; Value = $val; Duplicate = $false; Trailing = '' }
    }

    if ($s.Length -ge 2 -and $s[0] -eq "'" -and $s[-1] -eq "'") {
        $val = $s.Substring(1, $s.Length - 2)
        if ([string]::IsNullOrWhiteSpace($val)) { return @{ Valid = $false; Value = ''; Duplicate = $false; Trailing = '' } }
        return @{ Valid = $true; Value = $val; Duplicate = $false; Trailing = '' }
    }

    if ($s -eq "'" -or $s -eq '"') { return @{ Valid = $false; Value = ''; Duplicate = $false; Trailing = '' } }
    if ($s -match '(?i)(?:^|\s)/UC') {
        return @{ Valid = $false; Value = ''; Duplicate = $true; Trailing = '' }
    }
    if ([string]::IsNullOrWhiteSpace($s)) { return @{ Valid = $false; Value = ''; Duplicate = $false; Trailing = '' } }
    return @{ Valid = $true; Value = $s; Duplicate = $false; Trailing = '' }
}

function Split-1CUnlockCodeFromArgs {
    # Extract a single /UC unlock code from a 1cv8 extra-arguments list (glued, space-separated
    # inside one token, or two consecutive tokens). Rejects missing/empty values and duplicates
    # without ever printing raw arguments or secret values.
    param(
        [string[]]$ArgList,
        [string]$SourceLabel = '-AdditionalV8Arguments'
    )

    $clean = New-Object System.Collections.Generic.List[string]
    $ucValues = New-Object System.Collections.Generic.List[string]
    $count = if ($ArgList) { $ArgList.Count } else { 0 }
    $i = 0
    while ($i -lt $count) {
        $tok = [string]$ArgList[$i]
        $trimTok = $tok.Trim()
        $checkTok = $trimTok
        if ($checkTok.Length -ge 5 -and $checkTok[0] -eq '"' -and $checkTok[-1] -eq '"' -and
            $checkTok.Substring(1, 3).Equals('/UC', [System.StringComparison]::OrdinalIgnoreCase)) {
            $checkTok = $checkTok.Substring(1, $checkTok.Length - 2)
        }
        if ($checkTok.Length -ge 3 -and $checkTok.Substring(0, 3).Equals('/UC', [System.StringComparison]::OrdinalIgnoreCase)) {
            $rest = $checkTok.Substring(3)
            if ($rest.Length -eq 0) {
                if (($i + 1) -ge $count) {
                    return @{ CleanArgs = @(); Found = $false; Value = ''; Error = "/UC in $SourceLabel is missing a value (use -UnlockCode or .dev.env IB_UNLOCK_CODE)" }
                }
                $nextRaw = [string]$ArgList[$i + 1]
                $nextTrim = $nextRaw.Trim()
                if (-not $nextTrim -or $nextTrim.StartsWith('/') -or $nextTrim.StartsWith('-')) {
                    $msg = if ($nextTrim -match '(?i)^/UC') {
                        "duplicate /UC in $SourceLabel (pass a single unlock code via -UnlockCode or .dev.env IB_UNLOCK_CODE)"
                    } else {
                        "/UC in $SourceLabel is missing a value (use -UnlockCode or .dev.env IB_UNLOCK_CODE)"
                    }
                    return @{ CleanArgs = @(); Found = $false; Value = ''; Error = $msg }
                }
                $parsed = ConvertFrom-1CUnlockTokenValue $nextRaw
                if (-not $parsed.Valid) {
                    $msg = if ($parsed.Duplicate) {
                        "duplicate /UC in $SourceLabel (pass a single unlock code via -UnlockCode or .dev.env IB_UNLOCK_CODE)"
                    } else {
                        "/UC in $SourceLabel has an empty or malformed value (use -UnlockCode or .dev.env IB_UNLOCK_CODE)"
                    }
                    return @{ CleanArgs = @(); Found = $false; Value = ''; Error = $msg }
                }
                [void]$ucValues.Add($parsed.Value)
                $i += 2
                continue
            }
            if ([char]::IsWhiteSpace($rest[0])) {
                $afterWs = $rest.Trim()
                if (-not $afterWs -or $afterWs.StartsWith('/') -or $afterWs.StartsWith('-')) {
                    $msg = if ($afterWs -match '(?i)^/UC') {
                        "duplicate /UC in $SourceLabel (pass a single unlock code via -UnlockCode or .dev.env IB_UNLOCK_CODE)"
                    } else {
                        "/UC in $SourceLabel is missing a value (use -UnlockCode or .dev.env IB_UNLOCK_CODE)"
                    }
                    return @{ CleanArgs = @(); Found = $false; Value = ''; Error = $msg }
                }
                $parsed = ConvertFrom-1CUnlockTokenValue $afterWs
                if (-not $parsed.Valid) {
                    $msg = if ($parsed.Duplicate) {
                        "duplicate /UC in $SourceLabel (pass a single unlock code via -UnlockCode or .dev.env IB_UNLOCK_CODE)"
                    } else {
                        "/UC in $SourceLabel has an empty or malformed value (use -UnlockCode or .dev.env IB_UNLOCK_CODE)"
                    }
                    return @{ CleanArgs = @(); Found = $false; Value = ''; Error = $msg }
                }
                [void]$ucValues.Add($parsed.Value)
                $i++
                continue
            }
            $parsed = ConvertFrom-1CUnlockTokenValue $rest
            if (-not $parsed.Valid) {
                $msg = if ($parsed.Duplicate) {
                    "duplicate /UC in $SourceLabel (pass a single unlock code via -UnlockCode or .dev.env IB_UNLOCK_CODE)"
                } else {
                    "/UC in $SourceLabel has an empty or malformed value (use -UnlockCode or .dev.env IB_UNLOCK_CODE)"
                }
                return @{ CleanArgs = @(); Found = $false; Value = ''; Error = $msg }
            }
            [void]$ucValues.Add($parsed.Value)
            $i++
            continue
        }
        if ($trimTok -match '(?i)\s/UC(?:\s|"|''|\S|$)') {
            return @{ CleanArgs = @(); Found = $false; Value = ''; Error = "/UC in $SourceLabel must be passed via -UnlockCode or .dev.env IB_UNLOCK_CODE" }
        }
        [void]$clean.Add($tok)
        $i++
    }

    if ($ucValues.Count -gt 1) {
        return @{ CleanArgs = @(); Found = $false; Value = ''; Error = "duplicate /UC in $SourceLabel (pass a single unlock code via -UnlockCode or .dev.env IB_UNLOCK_CODE)" }
    }
    return @{
        CleanArgs = @($clean.ToArray())
        Found     = ($ucValues.Count -eq 1)
        Value     = if ($ucValues.Count -eq 1) { $ucValues[0] } else { '' }
        Error     = ''
    }
}

function Resolve-1CUnlockCode {
    # Unified unlock-code resolver aligned with DSH priority and two-base isolation:
    #   1) Explicit -UnlockCode (CLI) > .dev.env IB_UNLOCK_CODE (for the matching IB) >
    #      single /UC in -AdditionalV8Arguments or PLATFORM_ARGS/v8args (for the matching IB).
    #   2) Same-layer or unstructured-vs-structured conflicts fail closed without printing secrets.
    #   3) Another infobase's .dev.env (IB_UNLOCK_CODE and /UC in PLATFORM_ARGS) is never mixed.
    #   4) Paths that do not open an existing IB (db-create, stub-db-create, stub epf-build) never pass /UC.
    param(
        [string]$ExplicitUnlockCode,
        [string]$InfoBasePath,
        [string]$InfoBaseServer,
        [string]$InfoBaseRef,
        [string]$CliExtraUnlockCode,
        [bool]$HasCliExtraUnlockCode = $false,
        [string]$ProjectExtraUnlockCode,
        [bool]$HasProjectExtraUnlockCode = $false,
        [string]$StartDir,
        [switch]$OpensExistingInfobase
    )

    $paramUc = if ([string]::IsNullOrWhiteSpace($ExplicitUnlockCode)) { '' } else { $ExplicitUnlockCode }
    $cliUc = if ($HasCliExtraUnlockCode -and -not [string]::IsNullOrWhiteSpace($CliExtraUnlockCode)) { $CliExtraUnlockCode } else { '' }
    $projUc = if ($HasProjectExtraUnlockCode -and -not [string]::IsNullOrWhiteSpace($ProjectExtraUnlockCode)) { $ProjectExtraUnlockCode } else { '' }

    $secretBag = New-Object System.Collections.Generic.List[string]
    foreach ($s in @($paramUc, $cliUc, $projUc)) { if ($s) { [void]$secretBag.Add($s) } }

    if (-not $OpensExistingInfobase) {
        if ($projUc -and $cliUc) {
            return @{ Value = ''; Secrets = @($secretBag.ToArray()); Note = ''; Error = "duplicate /UC across PLATFORM_ARGS and -AdditionalV8Arguments (pass a single unlock code via -UnlockCode or .dev.env IB_UNLOCK_CODE)" }
        }
        $note = ''
        if ($paramUc -or $cliUc) {
            $note = '/UC is not applicable when creating a new or temporary stub infobase and was omitted'
        }
        return @{ Value = ''; Secrets = @($secretBag.ToArray()); Note = $note; Error = '' }
    }

    $binding = Find-1CDevEnvForInfoBase -InfoBasePath $InfoBasePath -InfoBaseServer $InfoBaseServer -InfoBaseRef $InfoBaseRef -StartDir $StartDir
    $envUc = ''
    $effectiveProjUc = ''
    $matchedEnvFile = $null

    if ($binding.State -eq 'match') {
        $matchedEnvFile = $binding.File
        $rawEnvUc = Get-1CDevEnvValueFromFile -File $binding.File -Name 'IB_UNLOCK_CODE' -PreserveInnerSpace
        if (-not [string]::IsNullOrWhiteSpace($rawEnvUc)) {
            $envUc = $rawEnvUc
            [void]$secretBag.Add($envUc)
        }
        $sameAsCwd = $binding.CwdFile -and $binding.File.Equals($binding.CwdFile, [System.StringComparison]::OrdinalIgnoreCase)
        if ($sameAsCwd) {
            $effectiveProjUc = $projUc
        } else {
            # Target infobase has its own .dev.env in another project directory: read its PLATFORM_ARGS, never cwd's.
            $ownPlatArgs = @(Get-1CDevEnvArgsFromFile -File $binding.File -Name 'PLATFORM_ARGS')
            if ($ownPlatArgs.Count -gt 0) {
                $ownSplit = Split-1CUnlockCodeFromArgs $ownPlatArgs 'PLATFORM_ARGS'
                if ($ownSplit.Error) {
                    return @{ Value = ''; Secrets = @($secretBag.ToArray()); Note = ''; Error = $ownSplit.Error }
                }
                if ($ownSplit.Found) {
                    $effectiveProjUc = $ownSplit.Value
                    [void]$secretBag.Add($effectiveProjUc)
                }
            }
        }
    } elseif ($binding.State -eq 'mismatch') {
        # Cwd .dev.env belongs to a different infobase: do not inherit its IB_UNLOCK_CODE or /UC in PLATFORM_ARGS.
        $envUc = ''
        $effectiveProjUc = ''
    } else {
        # No .dev.env bound to a specific infobase: allow single /UC from project PLATFORM_ARGS / v8args only.
        $envUc = ''
        $effectiveProjUc = $projUc
    }

    # 1) Duplicate /UC across project extra args and CLI extra args for the same infobase
    if ($effectiveProjUc -and $cliUc) {
        return @{ Value = ''; Secrets = @($secretBag.ToArray()); Note = ''; Error = "duplicate /UC across PLATFORM_ARGS and -AdditionalV8Arguments (pass a single unlock code via -UnlockCode or .dev.env IB_UNLOCK_CODE)" }
    }
    # 2) Same-layer CLI conflict: -UnlockCode vs /UC in -AdditionalV8Arguments
    if ($paramUc -and $cliUc -and $paramUc -cne $cliUc) {
        return @{ Value = ''; Secrets = @($secretBag.ToArray()); Note = ''; Error = "conflicting unlock codes between -UnlockCode and /UC in -AdditionalV8Arguments (pass a single value via -UnlockCode)" }
    }
    # 3) Same-layer .dev.env conflict: IB_UNLOCK_CODE vs /UC in PLATFORM_ARGS
    if ($envUc -and $effectiveProjUc -and $envUc -cne $effectiveProjUc) {
        return @{ Value = ''; Secrets = @($secretBag.ToArray()); Note = ''; Error = "conflicting unlock codes between .dev.env IB_UNLOCK_CODE and /UC in PLATFORM_ARGS (keep a single value in IB_UNLOCK_CODE or pass -UnlockCode)" }
    }

    $resolved = ''
    if ($paramUc) {
        # DSH priority: explicit -UnlockCode overrides .dev.env IB_UNLOCK_CODE and PLATFORM_ARGS.
        $resolved = $paramUc
    } elseif ($envUc -and $cliUc) {
        if ($envUc -cne $cliUc) {
            return @{ Value = ''; Secrets = @($secretBag.ToArray()); Note = ''; Error = "conflicting unlock codes between .dev.env IB_UNLOCK_CODE and /UC in -AdditionalV8Arguments (use -UnlockCode to override IB_UNLOCK_CODE)" }
        }
        $resolved = $envUc
    } elseif ($envUc) {
        $resolved = $envUc
    } elseif ($cliUc) {
        $resolved = $cliUc
    } elseif ($effectiveProjUc) {
        $resolved = $effectiveProjUc
    }

    return @{
        Value          = $resolved
        Secrets        = @($secretBag.ToArray())
        Note           = ''
        Error          = ''
        MatchedEnvFile = $matchedEnvFile
    }
}

function Protect-1CSecretText {
    # Redact 1C secrets (/P, /UC, -UnlockCode, /ConfigurationRepositoryP, /WSP, /AWSP, Pwd=)
    # in logs, stdout/stderr, previews and error text. Key-context redaction works at any
    # secret length; literal replacement covers echoed secret values (incl. 1C doubled quotes).
    param([string]$Text, [string[]]$Secrets)

    if (-not $Text) { return $Text }
    $Text = [regex]::Replace($Text, '(?i)((?:^|[\s"''])/(?:ConfigurationRepository)?(?:P|UC|WSP|AWSP)")(?:[^"]|"")*(?=")', '$1***')
    $Text = [regex]::Replace($Text, '(?i)((?:^|[\s"''])/UC'')[^'']*(?='')', '$1***')
    $Text = [regex]::Replace($Text, '(?i)((?:^|[\s"''])/UC)(?!")(?!'')\S+', '$1***')
    $Text = [regex]::Replace($Text, '(?i)((?:^|[\s"''])/UC\s+)(?:"(?:[^"]|"")*"|''[^'']*''|\S+)', '$1***')
    $Text = [regex]::Replace($Text, '(?i)((?:^|\s)-UnlockCode\s+)(?:"(?:[^"]|"")*"|''[^'']*''|\S+)', '$1***')
    $Text = [regex]::Replace($Text, '(?i)((?:^|[;\s])(?:Pwd|Password)\s*=\s*"?)[^;"\s]+', '$1***')

    $forms = @(foreach ($s in $Secrets) {
        if ($s -and $s.Length -ge 3) {
            $s
            if ($s.Contains('"')) { $s.Replace('"', '""') }
        }
    }) | Sort-Object -Property Length -Descending
    foreach ($f in $forms) {
        if ($f) { $Text = $Text.Replace($f, '***') }
    }
    return $Text
}
