# db-cfe-admin v1.12 — Configuration extensions in a 1C infobase: list, check, create, properties, delete
# Source: https://github.com/Nikolay-Shirokov/cc-1c-skills
# Local (1c-rules): .dev.env first — PLATFORM_PATH (an install dir resolves to bin\1cv8.exe) before
#   the v8path of the .v8-project.json record / root, PLATFORM_ARGS / IBCMD_ARGS before v8args /
#   ibcmdargs, the .dev.env directory is a project root for relative infobase paths;
#   /ConfigurationRepositoryP is masked like /P.
#   Every Designer launch passes /DumpResult and fails on a non-zero or missing result (Get-DumpResultError).
#   Repository credentials: .dev.env REPOSITORY_* before the registry record (main configuration only).
#   -Extension is an alias of -Name; delete and set-properties need -Force, -DryRun prints the plan
#   (exit 2 without either); an empty name never reaches /DeleteCfg.
#   create (COM-13419): ibcmd infobase config extension create on file infobases with existence
#   pre-check (existing left untouched) and post-check re-read (never trusts exit 0 alone).
#   applied check (COM-13419): check -Checks applied / list -CheckApplied compare loaded editable
#   extension against applied database extension to distinguish "загружено, но не применено" vs "применено".
# NB: *nix-раскладку платформы (/opt/1cv8/<ver>/1cv8, без .exe) знает только .py-порт — PS на *nix не исполняется.
<#
.SYNOPSIS
    Расширения конфигурации в информационной базе 1С

.DESCRIPTION
    list — что за расширения в базе и в каком они состоянии (-CheckApplied проверяет применение)
    check — применимость, синтаксический контроль и фактическое применение (applied)
    create — создание отсутствующего расширения на файловой ИБ через ibcmd
    set-properties — активность, безопасный режим, защита от опасных действий и прочие свойства
    delete — удаление расширения из базы

.PARAMETER Command
    list | check | create | set-properties | delete

.EXAMPLE
    .\db-cfe-admin.ps1 -Command list -InfoBasePath "C:\Bases\MyDB"

.EXAMPLE
    .\db-cfe-admin.ps1 -Command check -InfoBasePath "C:\Bases\MyDB" -Name "МоёРасширение"

.EXAMPLE
    .\db-cfe-admin.ps1 -Command set-properties -InfoBasePath "C:\Bases\MyDB" -Name "МоёРасширение" -SafeMode "-"
#>

[CmdletBinding(PositionalBinding=$false)]
param(
    # Не Mandatory: обязательный параметр PowerShell запрашивает интерактивно, а в пакетном
    # запуске это зависание. Пустое значение проверяем сами.
    [Parameter(Mandatory=$false)]
    [string]$Command,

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

    # 1c-rules: -Extension — the name the other db-* tools give the same parameter.
    [Parameter(Mandatory=$false)]
    [Alias('Extension')]
    [string]$Name,

    [Parameter(Mandatory=$false)]
    [switch]$All,

    # 1c-rules: delete and set-properties change the infobase: -DryRun prints the plan, -Force applies it.
    [Parameter(Mandatory=$false)]
    [switch]$DryRun,

    [Parameter(Mandatory=$false)]
    [switch]$Force,

    [Parameter(Mandatory=$false)]
    [string]$Checks,

    [Parameter(Mandatory=$false)]
    [string]$Context,

    # 1c-rules (COM-13419): list -CheckApplied checks whether each extension's loaded version is applied.
    [Parameter(Mandatory=$false)]
    [switch]$CheckApplied,

    # 1c-rules (COM-13419): create parameters for ibcmd infobase config extension create.
    [Parameter(Mandatory=$false)]
    [string]$NamePrefix,

    [Parameter(Mandatory=$false)]
    [ValidateSet("customization", "add-on", "patch")]
    [string]$Purpose,

    # Тристабильные флаги: on включить, off выключить, не указан — не трогать.
    # Значение "-" через powershell.exe -File парсер съедает молча (проверено), поэтому
    # каноническая форма словесная; "+"/"-" принимаются, но в инструкции не значатся.
    [Parameter(Mandatory=$false)]
    [ValidateSet("on", "off", "yes", "no", "+", "-")]
    [string]$SafeMode,

    [Parameter(Mandatory=$false)]
    [ValidateSet("on", "off", "yes", "no", "+", "-")]
    [string]$Active,

    [Parameter(Mandatory=$false)]
    [ValidateSet("on", "off", "yes", "no", "+", "-")]
    [string]$UnsafeActionProtection,

    [Parameter(Mandatory=$false)]
    [ValidateSet("on", "off", "yes", "no", "+", "-")]
    [string]$UsedInDistributedInfobase,

    [Parameter(Mandatory=$false)]
    [ValidateSet("infobase", "data-separation")]
    [string]$Scope,

    [Parameter(Mandatory=$false)]
    [string]$SecurityProfile,

    [Parameter(Mandatory=$false)]
    [string]$RepositoryPath,

    [Parameter(Mandatory=$false)]
    [string]$RepositoryUser,

    [Parameter(Mandatory=$false)]
    [string]$RepositoryPassword,

    [Parameter(Mandatory=$false)]
    [string]$UnlockCode,

    [Parameter(Mandatory=$false)]
    [string[]]$AdditionalV8Arguments = @(),

    [Parameter(Mandatory=$false)]
    [string[]]$AdditionalIbcmdArguments = @()
)

# Необработанная ошибка (напр. привязка параметра) внутри try/finally без catch завершала
# скрипт с кодом 0 — ложный успех без запуска платформы. Любая такая ошибка — код 1.
# py-порт: необработанное исключение и так даёт код 1.
trap { Write-Host "Error: $($_.Exception.Message) ($($_.InvocationInfo.ScriptName):$($_.InvocationInfo.ScriptLineNumber))" -ForegroundColor Red; exit 1 }

$OutputEncoding = [System.Text.Encoding]::UTF8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

# Общий блок группы db-*: реквизиты хранилища, дополнительные аргументы, запуск платформы.
# Копии держит одинаковыми tests/skills/check-inline-drift.mjs — правку вносить в навык-эталон.
$Extension = $Name

# --- Запись базы в .v8-project.json ---
# Модель не передаёт ни путь к платформе конкретной базы, ни реквизиты хранилища: скрипт
# сопоставляет параметры соединения с записью в databases[] и берёт их оттуда. Тот же приём,
# что в cf-edit.ps1 (сопоставление по configSrc).
function Find-V8Project([string]$startDir) {
	$d = $startDir
	for ($i = 0; $i -lt 20 -and $d; $i++) {
		$pj = Join-Path $d ".v8-project.json"
		if (Test-Path $pj) { return $pj }
		$parent = [System.IO.Path]::GetDirectoryName($d)
		if ($parent -eq $d) { break }
		$d = $parent
	}
	return $null
}
function Test-SamePath {
    param([string]$A, [string]$B)
    if (-not $A -or -not $B) { return $false }
    try {
        $na = [System.IO.Path]::GetFullPath($A).TrimEnd('\', '/')
        $nb = [System.IO.Path]::GetFullPath($B).TrimEnd('\', '/')
        return $na.Equals($nb, [System.StringComparison]::OrdinalIgnoreCase)
    } catch { return $false }
}

function Find-ProjectDatabase {
    # Запись базы в реестре, соответствующая переданному соединению. $null, если не найдена.
    $pf = Find-V8Project (Get-Location).ProviderPath
    if (-not $pf) { return $null }
    try { $proj = Get-Content -LiteralPath $pf -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return $null }
    if (-not $proj.databases) { return $null }
    foreach ($db in $proj.databases) {
        if ($InfoBasePath -and $db.path) {
            try { $dbPath = [System.IO.Path]::Combine((Split-Path $pf -Parent), $db.path) } catch { $dbPath = $null }
            if ($dbPath -and (Test-SamePath $dbPath $InfoBasePath)) { return $db }
        }
        if ($InfoBaseServer -and $InfoBaseRef -and $db.server -and $db.ref) {
            if ($db.server.Equals($InfoBaseServer, [System.StringComparison]::OrdinalIgnoreCase) -and
                $db.ref.Equals($InfoBaseRef, [System.StringComparison]::OrdinalIgnoreCase)) { return $db }
        }
    }
    return $null
}

function Resolve-RepositorySettings {
    # Возвращает @{ Path; User; Password; FromRegistry }. Явные -Repository* всегда сильнее реестра.
    $dbRec = Find-ProjectDatabase
    $rec = $null
    if ($dbRec) {
        if ($Extension) {
            # У расширения СВОЁ хранилище со своим путём (проверено): выбирается парой
            # /ConfigurationRepositoryF"<путь расширения>" + -Extension "<Имя>".
            if ($dbRec.extensions) {
                foreach ($ext in $dbRec.extensions) {
                    if ($ext.name -and $ext.name.Equals($Extension, [System.StringComparison]::OrdinalIgnoreCase)) {
                        $rec = $ext.repository
                        break
                    }
                }
            }
        } else {
            $rec = $dbRec.repository
        }
    }
    # 1c-rules: .dev.env REPOSITORY_PATH / REPOSITORY_USER / REPOSITORY_PASSWORD (the repository of
    # the main configuration) win over the registry record; explicit -Repository* still win over
    # both. An extension's own repository is described only by the registry (extensions[].repository).
    if (-not $Extension) {
        $__devEnvHelper = Join-Path $PSScriptRoot '../../_common/DevEnv.ps1'
        if (Test-Path -LiteralPath $__devEnvHelper) {
            . $__devEnvHelper
            $__devEnvRepo = Get-1CDevEnvValue 'REPOSITORY_PATH'
            if ($__devEnvRepo) {
                $rec = [pscustomobject]@{
                    path     = $__devEnvRepo
                    user     = (Get-1CDevEnvValue 'REPOSITORY_USER')
                    password = (Get-1CDevEnvValue 'REPOSITORY_PASSWORD')
                }
            }
        }
    }
    $path = if ($RepositoryPath) { $RepositoryPath } elseif ($rec -and $rec.path) { [string]$rec.path } else { $null }
    $user = if ($RepositoryUser) { $RepositoryUser } elseif ($rec -and $rec.user) { [string]$rec.user } else { $null }
    # Пустой пароль = отсутствующий: 1С требует опускать ключ целиком, а не передавать пустое значение.
    $pwd  = if ($RepositoryPassword) { $RepositoryPassword } elseif ($rec -and $rec.password) { [string]$rec.password } else { $null }
    return @{
        Path         = if ($path) {
            $rp = $path.Trim()
            if ($rp.Length -ge 2 -and $rp[0] -eq $rp[-1] -and ($rp[0] -eq '"' -or $rp[0] -eq "'")) {
                $rp = $rp.Substring(1, $rp.Length - 2).Trim()
            }
            if ($rp -notmatch '^(?i)tcp://') {
                while ($rp.Length -gt 3 -and ($rp[-1] -eq '\' -or $rp[-1] -eq '/')) { $rp = $rp.Substring(0, $rp.Length - 1) }
            }
            if ($rp.Contains('"')) {
                Write-Host "Error: repository path contains a quote character: $path" -ForegroundColor Red
                exit 1
            }
            $rp
        } else { $null }
        User         = $user
        Password     = $pwd
        FromRegistry = [bool]($rec -and $rec.path)
        DbRecord     = $dbRec
    }
}

function Get-RepositoryArgs {
    # Ключи доступа к хранилищу. Форма — кавычки ВНУТРИ токена, как у /N и /P.
    param([hashtable]$Repo)
    $a = @()
    if (-not $Repo -or -not $Repo.Path) { return $a }
    $a += "/ConfigurationRepositoryF`"$($Repo.Path)`""
    if ($Repo.User) { $a += ("/ConfigurationRepositoryN" + (ConvertTo-QuotedText $Repo.User)) }
    if ($Repo.Password) { $a += ("/ConfigurationRepositoryP" + (ConvertTo-QuotedText $Repo.Password)) }
    return $a
}

function Protect-Secrets {
    # Redact literal secret values from a display string (String.Replace is literal, not regex).
    param([string]$Text, [string[]]$Secrets)
    # A secret with a quote reaches the command line doubled (ConvertTo-QuotedText), so both
    # forms are redacted. Longest first: a shorter form replaced earlier could break a longer
    # one that contains it and leave part of that secret visible. (No -Unique: it ignores case.)
    $forms = @(foreach ($s in $Secrets) { if ($s) { $s; $s.Replace('"', '""') } }) | Sort-Object -Property Length -Descending
    foreach ($f in $forms) { $Text = $Text.Replace($f, '***') }
    return $Text
}

function Get-ExitAnnotation {
    # Annotate an abnormal process exit code so a crash isn't reported as a bare number.
    # A batch DESIGNER that crashes (e.g. missing license) may leave the infobase locked or
    # half-updated — surface that instead of a plain code. (Windows exception codes only;
    # POSIX signals are handled in the .py port.)
    param([int]$Code)
    $win = @{
        -1073741819 = "0xC0000005 (access violation)"
        -1073741515 = "0xC0000135 (missing DLL)"
        -1073740791 = "0xC0000409 (stack overrun)"
    }
    if ($win.ContainsKey($Code)) {
        return " — abnormal termination, exception $($win[$Code]); the infobase may be left in an inconsistent state; verify it before retrying"
    }
    return ""
}

# --- Additional platform arguments ---
$script:V8OwnedKeys = @(
    'DESIGNER', 'ENTERPRISE', 'CREATEINFOBASE', 'CONFIG',
    '/F', '/S', '/N', '/P', '/Out', '/DisableStartupDialogs',
    '/UseTemplate', '/AddToList', '/Execute', '/C', '/URL', '/UC',
    '/DumpIB', '/RestoreIB', '/DumpCfg', '/LoadCfg',
    '/DumpConfigToFiles', '/LoadConfigFromFiles', '/UpdateDBCfg',
    '/DumpExternalDataProcessorOrReportToFiles', '/LoadExternalDataProcessorOrReportFromFiles'
)
# Пакетные команды платформы. В одной командной строке DESIGNER выполняет ТОЛЬКО ПОСЛЕДНЮЮ,
# остальные молча отбрасывает (проверено на 8.3.24: /LoadConfigFromFiles вместе с
# /CheckCanApplyConfigurationExtensions завершились кодом 0 с пустым логом, и загрузка НЕ
# состоялась). Такая команда в дополнительных аргументах подменяет собой операцию навыка, а навык
# отчитывается успехом. Дополнительные аргументы — это опции, а не режимы.
$script:V8BatchKeys = @(
    '/CheckConfig', '/CheckModules', '/CheckCanApplyConfigurationExtensions',
    '/DumpDBCfgList', '/DeleteCfg', '/UpdateCfg', '/CompareCfg', '/MergeCfg',
    '/ManageCfgSupport', '/RollbackCfg', '/ConvertFiles'
)

$script:IbcmdOwnedKeys = @(
    '--db-path', '--data', '--out', '--file', '--load', '--restore',
    '--import', '--export', '--apply', '--force', '--create-database',
    '--user', '--password'
)
$script:V8SecretKeys = @('/P', '/UC', '/WSP', '/AWSP', '/ConfigurationRepositoryP')
$script:IbcmdSecretKeys = @('--password', '--token', '--db-pwd')

function Test-ArgKeyMatch {
    # A token matches a key when it equals the key, or starts with it and the next
    # character is not a letter — catches glued /N"user" and --password=x, while
    # keeping /ClearCache distinct from /C.
    param([string]$Token, [string]$Key)
    if ($Token.Length -lt $Key.Length) { return $false }
    if (-not $Token.Substring(0, $Key.Length).Equals($Key, [System.StringComparison]::OrdinalIgnoreCase)) { return $false }
    if ($Token.Length -eq $Key.Length) { return $true }
    return -not [char]::IsLetter($Token[$Key.Length])
}

function Get-ProjectExtraArgs {
    # v8args / ibcmdargs from .v8-project.json — same upward walk as v8path.
    param([string]$Name)
    # 1c-rules: .dev.env wins over .v8-project.json (single source of truth).
    $__devEnvHelper = Join-Path $PSScriptRoot '../../_common/DevEnv.ps1'
    if (Test-Path -LiteralPath $__devEnvHelper) {
        . $__devEnvHelper
        $__devEnvKey = if ($Name -eq 'ibcmdargs') { 'IBCMD_ARGS' } else { 'PLATFORM_ARGS' }
        $__devEnvArgs = @(Get-1CDevEnvArgs $__devEnvKey)
        if ($__devEnvArgs.Count -gt 0) { return $__devEnvArgs }
    }
    $dir = (Get-Location).ProviderPath
    while ($dir) {
        $pf = Join-Path $dir ".v8-project.json"
        if (Test-Path -LiteralPath $pf) {
            try {
                $j = Get-Content -LiteralPath $pf -Raw -Encoding UTF8 | ConvertFrom-Json
                if ($j.$Name) { return @($j.$Name | ForEach-Object { [string]$_ }) }
            } catch {}
            return @()
        }
        $parent = Split-Path $dir -Parent
        if (-not $parent -or $parent -eq $dir) { break }
        $dir = $parent
    }
    return @()
}

function ConvertTo-QuotedIfNeeded {
    # Extra arguments come from the caller unquoted; the 1cv8 command line is joined
    # verbatim, so a token with a space needs quotes of its own. Без кавычек платформа молча
    # режет значение по пробелу (замер 2026-11-10: «/Out C:\a b\x.txt» пишет лог в «C:\a»).
    param([string]$Token)
    if ($Token -and ($Token.Contains(' ') -or $Token.Contains("`t")) -and -not $Token.Contains('"')) {
        return '"' + $Token + '"'
    }
    return $Token
}

function ConvertTo-QuotedText {
    # Free text (user, password, comment, label, list name) framed in quotes for the 1cv8
    # command line. 1C reads a doubled quote inside the value as one; a lone quote ends the
    # value, and the rest is dropped silently (замер 2026-11-14: «-comment» хранилища
    # сохраняется до кавычки, exit 0). «\"» 1C не понимает.
    param([string]$Value)
    return '"' + $Value.Replace('"', '""') + '"'
}

function Assert-ExtraArgs {
    # The platform accepts only one batch operation, and a duplicate connection or
    # output key fails with an opaque 1C error — reject what the skill owns itself.
    param([string[]]$ExtraArgs, [string]$Engine, [hashtable]$Hints)
    $paramName = if ($Engine -eq 'ibcmd') { '-AdditionalIbcmdArguments' } else { '-AdditionalV8Arguments' }
    $owned = if ($Engine -eq 'ibcmd') { $script:IbcmdOwnedKeys } else { $script:V8OwnedKeys }
    foreach ($tok in $ExtraArgs) {
        if ($Engine -eq 'ibcmd' -and $tok -notmatch '^-') {
            Write-Host "Error: '$tok' is a positional token — pass values as --key=value ($paramName cannot extend the ibcmd command)" -ForegroundColor Red
            exit 1
        }
        if ($Engine -ne 'ibcmd') {
            foreach ($b in $script:V8BatchKeys) {
                if (Test-ArgKeyMatch $tok $b) {
                    Write-Host "Error: $b is a batch command; passed via $paramName it would replace the skill's own operation (a command line runs only its last batch command)" -ForegroundColor Red
                    exit 1
                }
            }
        }
        foreach ($k in $owned) {
            if (Test-ArgKeyMatch $tok $k) {
                $hint = ''
                if ($Hints -and $Hints.ContainsKey($k)) { $hint = " (use $($Hints[$k]))" }
                Write-Host "Error: $k is controlled by the skill and cannot be passed via $paramName$hint" -ForegroundColor Red
                exit 1
            }
        }
    }
}

function Resolve-ExtraArgs {
    # Pick the argument list for the selected engine and validate it. An explicitly passed
    # parameter for the other engine is an error; the same keys coming from .v8-project.json
    # simply do not apply — a project may describe both engines.
    param([string]$Engine, [string[]]$V8Extra, [string[]]$IbcmdExtra, [hashtable]$Hints)
    # powershell.exe -File — how skills are invoked — cannot bind an array parameter:
    # space-separated values spill into positional ones, a comma-joined list arrives as a
    # single token. So accept the repo's list convention (comma-separated) and split here;
    # a native array call keeps working.
    $__devEnvHelper = Join-Path $PSScriptRoot '../../_common/DevEnv.ps1'
    $__hasDevEnv = Test-Path -LiteralPath $__devEnvHelper
    if ($__hasDevEnv) { . $__devEnvHelper }
    if ($__hasDevEnv -and (Get-Command Split-1CDevEnvArgList -ErrorAction SilentlyContinue)) {
        $V8Extra = @($V8Extra | ForEach-Object { Split-1CDevEnvArgList $_ } | Where-Object { $_ -ne '' })
        $IbcmdExtra = @($IbcmdExtra | ForEach-Object { Split-1CDevEnvArgList $_ } | Where-Object { $_ -ne '' })
    } else {
        $V8Extra = @($V8Extra | ForEach-Object { $_ -split ',' } | Where-Object { $_ -ne '' })
        $IbcmdExtra = @($IbcmdExtra | ForEach-Object { $_ -split ',' } | Where-Object { $_ -ne '' })
    }
    if ($Engine -eq 'ibcmd' -and $V8Extra.Count -gt 0) {
        Write-Host "Error: -AdditionalV8Arguments applies to 1cv8 only; the selected engine is ibcmd (use -AdditionalIbcmdArguments)" -ForegroundColor Red
        exit 1
    }
    if ($Engine -ne 'ibcmd' -and $IbcmdExtra.Count -gt 0) {
        Write-Host "Error: -AdditionalIbcmdArguments applies to ibcmd only; the selected engine is 1cv8 (use -AdditionalV8Arguments)" -ForegroundColor Red
        exit 1
    }
    if ($Engine -eq 'ibcmd') {
        $extra = @(Get-ProjectExtraArgs 'ibcmdargs') + @($IbcmdExtra)
    } else {
        $projV8 = @(Get-ProjectExtraArgs 'v8args')
        $script:ExtractedCliUnlockCode = ''
        $script:HasExtractedCliUnlockCode = $false
        $script:ExtractedProjectUnlockCode = ''
        $script:HasExtractedProjectUnlockCode = $false
        $script:CleanedCliV8Args = @($V8Extra)
        if ($__hasDevEnv -and (Get-Command Split-1CUnlockCodeFromArgs -ErrorAction SilentlyContinue)) {
            $projSplit = Split-1CUnlockCodeFromArgs $projV8 'PLATFORM_ARGS'
            if ($projSplit.Error) {
                Write-Host "Error: $($projSplit.Error)" -ForegroundColor Red
                exit 1
            }
            $cliSplit = Split-1CUnlockCodeFromArgs $V8Extra '-AdditionalV8Arguments'
            if ($cliSplit.Error) {
                Write-Host "Error: $($cliSplit.Error)" -ForegroundColor Red
                exit 1
            }
            $projV8 = @($projSplit.CleanArgs)
            $V8Extra = @($cliSplit.CleanArgs)
            $script:CleanedCliV8Args = @($V8Extra)
            if ($cliSplit.Found) {
                $script:HasExtractedCliUnlockCode = $true
                $script:ExtractedCliUnlockCode = $cliSplit.Value
            }
            if ($projSplit.Found) {
                $script:HasExtractedProjectUnlockCode = $true
                $script:ExtractedProjectUnlockCode = $projSplit.Value
            }
        }
        $extra = @($projV8) + @($V8Extra)
    }
    if ($extra.Count -gt 0) { Assert-ExtraArgs $extra $Engine $Hints }
    # Plain return, no comma trick: the caller re-collects with @(...), and ,@() there
    # would nest the array — the tokens would then be glued into one argument.
    return $extra
}

function Format-ArgsForDisplay {
    # Redact values of secret-prone keys in glued, =-joined and separate forms.
    # Matching here is a plain prefix (no letter rule): over-masking costs nothing,
    # a leaked password does.
    param([string[]]$ArgList, [string]$Engine)
    $keys = if ($Engine -eq 'ibcmd') { $script:IbcmdSecretKeys } else { $script:V8SecretKeys }
    $res = @()
    $maskNext = $false
    foreach ($tok in $ArgList) {
        if ($maskNext) { $res += '***'; $maskNext = $false; continue }
        $check = $tok
        $outerQuoted = ($check.Length -ge 2 -and $check[0] -eq '"' -and $check[-1] -eq '"')
        if ($outerQuoted) { $check = $check.Substring(1, $check.Length - 2) }
        $hit = $null
        foreach ($k in $keys) {
            if ($check.Length -ge $k.Length -and $check.Substring(0, $k.Length).Equals($k, [System.StringComparison]::OrdinalIgnoreCase)) { $hit = $k; break }
        }
        if (-not $hit) { $res += $tok; continue }
        if ($check.Length -eq $hit.Length) { $res += $tok; $maskNext = $true }
        elseif ($check[$hit.Length] -eq '=') { $res += ($hit + '=***') }
        else { $res += ($hit + '***') }
    }
    return ,$res
}

function ConvertTo-CleanPath {
    # Forgive what is unambiguous in a path the caller passed: surrounding whitespace,
    # surrounding quotes that survived shell parsing, a trailing separator. A quote left
    # inside afterwards cannot be part of a real path — reject it by name instead of letting
    # 1C answer with its opaque "Неверные или отсутствующие параметры соединения".
    param([string]$Value, [string]$ParamName)
    if (-not $Value) { return $Value }
    $v = $Value.Trim()
    if ($v.Length -ge 2 -and $v[0] -eq $v[-1] -and ($v[0] -eq '"' -or $v[0] -eq "'")) {
        $v = $v.Substring(1, $v.Length - 2).Trim()
    }
    if ($ParamName -in @('-InfoBasePath', 'INFOBASE_PATH', '-TempBasePath') -and $v -match '^(?i)File\s*=') {
        # Accept a bare File="..." / File=...; connection string (including ';' inside quotes);
        # reject compound strings carrying extra keys (Locale=, Usr=, ...) so nothing is silently dropped.
        if ($v -match '^(?i)File\s*=\s*"([^"]+)"\s*;?$') {
            $v = $Matches[1].Trim()
        } elseif ($v -match '^(?i)File\s*=\s*([^;"'']+)\s*;?$') {
            $v = $Matches[1].Trim()
        } else {
            Write-Host "Error: $ParamName expects a file infobase directory path (or bare File=`"...`"), not a compound connection string: $Value" -ForegroundColor Red
            exit 1
        }
    }
    # «C:x» — от текущего каталога диска C, своего у каждого процесса: смысл не угадать, почти
    # всегда это опечатка в «C:\x». Отказ с подсказкой, а не путь «где-то» у платформы.
    if ($v -match '^[A-Za-z]:(?![\\/])') {
        $drive = $v.Substring(0, 2)
        Write-Host "Error: $ParamName is relative to the current directory of drive $drive ($Value) - use $drive\$($v.Substring(2)) or a path without a drive" -ForegroundColor Red
        exit 1
    }
    while ($v.Length -gt 3 -and ($v[-1] -eq '\' -or $v[-1] -eq '/')) { $v = $v.Substring(0, $v.Length - 1) }
    if ($v.Contains('"')) {
        Write-Host "Error: $ParamName contains a quote character: $Value" -ForegroundColor Red
        exit 1
    }
    return $v
}

$V8Path = ConvertTo-CleanPath $V8Path '-V8Path'
$InfoBasePath = ConvertTo-CleanPath $InfoBasePath '-InfoBasePath'
function Resolve-InfoBasePath {
    # Относительный путь к базе — от корня проекта (каталог .v8-project.json, вверх от рабочего
    # каталога), как configSrc; без файла проекта — от рабочего каталога. Платформе уходит только
    # абсолютный: ibcmd считает относительный --db-path от каталога --data, а он у навыков временный.
    # Абсолютный — только с диском и разделителем или UNC: «\x» .NET считает корневым, а платформа
    # разрешила бы его от своего каталога; «\x» берёт диск базового каталога. «C:x» отклоняет ещё
    # ConvertTo-CleanPath. Хвостовые разделители срезаются, но корень («C:\») остаётся корнем.
    param([string]$Path)
    if (-not $Path) { return $Path }
    if ($Path -notmatch '^([A-Za-z]:[\\/]|[\\/]{2})') {
        $cwd = (Get-Location).ProviderPath
        $base = $cwd
        $d = $cwd
        for ($i = 0; $i -lt 20 -and $d; $i++) {
            # 1c-rules: the project root is the nearest directory with .dev.env or .v8-project.json.
            if ((Test-Path -LiteralPath (Join-Path $d ".dev.env")) -or (Test-Path -LiteralPath (Join-Path $d ".v8-project.json"))) { $base = $d; break }
            $parent = [System.IO.Path]::GetDirectoryName($d)
            if ($parent -eq $d) { break }
            $d = $parent
        }
        $joined = if ($Path -match '^[\\/]') { [System.IO.Path]::GetPathRoot($base).TrimEnd('\', '/') + $Path }
            else { [System.IO.Path]::Combine($base, $Path) }
        $Path = [System.IO.Path]::GetFullPath($joined)
    }
    while ($Path.Length -gt 3 -and ($Path[-1] -eq '\' -or $Path[-1] -eq '/')) { $Path = $Path.Substring(0, $Path.Length - 1) }
    return $Path
}
$InfoBasePath = Resolve-InfoBasePath $InfoBasePath

function Assert-InfoBaseExists {
    # These skills work on a ready infobase. Saying so up front beats the platform's
    # "Неверные или отсутствующие параметры соединения" after a launch.
    param([string]$Path)
    if (-not $Path) { return }
    if (-not (Test-Path -LiteralPath (Join-Path $Path "1Cv8.1CD"))) {
        Write-Host "Error: information base not found at $Path (no 1Cv8.1CD)" -ForegroundColor Red
        exit 1
    }
}

Assert-InfoBaseExists $InfoBasePath

# --- Resolve V8Path ---
function Find-ProjectV8Path {
    # 1c-rules: -V8Path (caller) -> .dev.env PLATFORM_PATH -> v8path of the matching .v8-project.json
    # database record -> root v8path -> auto-detect. .dev.env is this project's single source of
    # truth; .v8-project.json stays supported as the upstream fallback below.
    $__devEnvHelper = Join-Path $PSScriptRoot '../../_common/DevEnv.ps1'
    if (Test-Path -LiteralPath $__devEnvHelper) {
        . $__devEnvHelper
        $__devEnvV8 = Get-1CDevEnvValue 'PLATFORM_PATH'
        if ($__devEnvV8) { return $__devEnvV8 }
    }
    # v8path записи базы сильнее корневого: в одном проекте базы живут на разных версиях
    # платформы, а версию формата выгрузки задаёт та платформа, которая выгружает.
    $dbRec = Find-ProjectDatabase
    if ($dbRec -and $dbRec.v8path) { return [string]$dbRec.v8path }
    $dir = (Get-Location).ProviderPath
    while ($dir) {
        $pf = Join-Path $dir ".v8-project.json"
        if (Test-Path -LiteralPath $pf) {
            try {
                $j = Get-Content -LiteralPath $pf -Raw -Encoding UTF8 | ConvertFrom-Json
                if ($j.v8path) { return [string]$j.v8path }
            } catch {}
            return $null
        }
        $parent = Split-Path $dir -Parent
        if (-not $parent -or $parent -eq $dir) { break }
        $dir = $parent
    }
    return $null
}

if (-not $V8Path) {
    $V8Path = Find-ProjectV8Path
}
if (-not $V8Path) {
    $found = Get-ChildItem @("C:\Program Files\1cv8\*\bin\1cv8.exe", "C:\Program Files (x86)\1cv8\*\bin\1cv8.exe") -ErrorAction SilentlyContinue |
        Sort-Object { try { [version]$_.Directory.Parent.Name } catch { [version]"0.0" } } -Descending |
        Select-Object -First 1
    if ($found) {
        $V8Path = $found.FullName
        Write-Host "Auto-selected platform $($found.Directory.Parent.Name): $V8Path" -ForegroundColor Yellow
    } else {
        Write-Host "Error: 1C executable not found. Specify -V8Path" -ForegroundColor Red
        exit 1
    }
}
if (Test-Path -LiteralPath $V8Path -PathType Container) {
    # PLATFORM_PATH (.dev.env) may point at the platform install dir — 1cv8.exe lives in bin.
    $v8Candidate = Join-Path $V8Path "1cv8.exe"
    if (-not (Test-Path -LiteralPath $v8Candidate)) { $v8Candidate = Join-Path $V8Path "bin\1cv8.exe" }
    $V8Path = $v8Candidate
}

if (-not (Test-Path -LiteralPath $V8Path)) {
    Write-Host "Error: 1C executable not found at $V8Path" -ForegroundColor Red
    exit 1
}

# --- Detect engine (ibcmd vs 1cv8) by exe name ---
function ConvertFrom-PlatformBytes {
    # ibcmd writes UTF-8 (checked on 8.3.24, 8.3.27, 8.5), a crashing 1cv8 may still emit
    # OEM text. Decode strictly as UTF-8 and fall back to cp866 on invalid bytes — guessing
    # one of them outright mangles Cyrillic.
    param([byte[]]$Bytes)
    if (-not $Bytes -or $Bytes.Length -eq 0) { return '' }
    try {
        $strict = New-Object System.Text.UTF8Encoding($false, $true)
        return $strict.GetString($Bytes)
    } catch {
        return [System.Text.Encoding]::GetEncoding(866).GetString($Bytes)
    }
}

function Initialize-PlatformProcess {
    # Process.Start hands the child EVERY inheritable handle we hold, not only the pipes made
    # for it, and PowerShell keeps copies of its own stdout among them. A process the platform
    # leaves behind (crashpad_handler on 8.5) would then hold our caller's pipe open long after
    # we exit, and the caller hangs. PlatformProcess starts the platform the way Python does:
    # with an explicit list of the three handles it may inherit. Compiled once per run; if the
    # compiler is unavailable, $false sends the caller back to Process.Start.
    if ($null -ne $script:platformProcessReady) { return $script:platformProcessReady }
    $script:platformProcessReady = $false
    try {
        Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using Microsoft.Win32.SafeHandles;

public static class PlatformProcess {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct STARTUPINFO {
        public int cb; public string lpReserved; public string lpDesktop; public string lpTitle;
        public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
        public short wShowWindow, cbReserved2;
        public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct STARTUPINFOEX { public STARTUPINFO StartupInfo; public IntPtr lpAttributeList; }
    [StructLayout(LayoutKind.Sequential)]
    struct PROCESS_INFORMATION { public IntPtr hProcess, hThread; public int dwProcessId, dwThreadId; }
    [StructLayout(LayoutKind.Sequential)]
    struct SECURITY_ATTRIBUTES { public int nLength; public IntPtr lpSecurityDescriptor; public bool bInheritHandle; }

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool CreatePipe(out IntPtr read, out IntPtr write, ref SECURITY_ATTRIBUTES sa, int size);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool SetHandleInformation(IntPtr h, int mask, int flags);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool InitializeProcThreadAttributeList(IntPtr list, int count, int flags, ref IntPtr size);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool UpdateProcThreadAttribute(IntPtr list, int flags, IntPtr attr, IntPtr value, IntPtr size, IntPtr prev, IntPtr retSize);
    [DllImport("kernel32.dll")]
    static extern void DeleteProcThreadAttributeList(IntPtr list);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool CreateProcess(string app, StringBuilder cmd, IntPtr pa, IntPtr ta, bool inherit, int flags, IntPtr env, string cwd, ref STARTUPINFOEX si, out PROCESS_INFORMATION pi);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern int WaitForSingleObject(IntPtr h, int ms);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool GetExitCodeProcess(IntPtr h, out int code);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool CloseHandle(IntPtr h);

    const int HANDLE_FLAG_INHERIT = 1;
    const int STARTF_USESTDHANDLES = 0x100;
    const int EXTENDED_STARTUPINFO_PRESENT = 0x80000;
    const int CREATE_NO_WINDOW = 0x8000000;
    static readonly IntPtr PROC_THREAD_ATTRIBUTE_HANDLE_LIST = (IntPtr)0x20002;

    // Runs "exe" arguments with stdin at EOF and both output pipes captured. Waits for the
    // process itself, then gives the readers drainMs to collect what is already buffered.
    public static int Run(string exe, string arguments, int drainMs, out byte[] stdout, out byte[] stderr) {
        var sa = new SECURITY_ATTRIBUTES();
        sa.nLength = Marshal.SizeOf(sa);
        sa.bInheritHandle = true;
        IntPtr inR = IntPtr.Zero, inW = IntPtr.Zero, outR = IntPtr.Zero, outW = IntPtr.Zero, errR = IntPtr.Zero, errW = IntPtr.Zero;
        IntPtr attrs = IntPtr.Zero, handles = IntPtr.Zero;
        bool attrsReady = false, started = false;
        var pi = new PROCESS_INFORMATION();
        try {
            if (!CreatePipe(out inR, out inW, ref sa, 0) || !CreatePipe(out outR, out outW, ref sa, 0)
                || !CreatePipe(out errR, out errW, ref sa, 0)) throw new Win32Exception();
            // Our ends of the pipes stay with us
            SetHandleInformation(inW, HANDLE_FLAG_INHERIT, 0);
            SetHandleInformation(outR, HANDLE_FLAG_INHERIT, 0);
            SetHandleInformation(errR, HANDLE_FLAG_INHERIT, 0);

            var size = IntPtr.Zero;
            InitializeProcThreadAttributeList(IntPtr.Zero, 1, 0, ref size);
            attrs = Marshal.AllocHGlobal(size);
            if (!InitializeProcThreadAttributeList(attrs, 1, 0, ref size)) throw new Win32Exception();
            attrsReady = true;
            handles = Marshal.AllocHGlobal(3 * IntPtr.Size);
            Marshal.WriteIntPtr(handles, 0, inR);
            Marshal.WriteIntPtr(handles, IntPtr.Size, outW);
            Marshal.WriteIntPtr(handles, 2 * IntPtr.Size, errW);
            if (!UpdateProcThreadAttribute(attrs, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST, handles,
                (IntPtr)(3 * IntPtr.Size), IntPtr.Zero, IntPtr.Zero)) throw new Win32Exception();

            var si = new STARTUPINFOEX();
            si.StartupInfo.cb = Marshal.SizeOf(si);
            si.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
            si.StartupInfo.hStdInput = inR;
            si.StartupInfo.hStdOutput = outW;
            si.StartupInfo.hStdError = errW;
            si.lpAttributeList = attrs;
            // Same command line as Process.Start builds: quoted program (left as is if already
            // quoted), then the arguments
            var program = exe.Length > 1 && exe[0] == '"' && exe[exe.Length - 1] == '"' ? exe : "\"" + exe + "\"";
            var cmd = new StringBuilder(program + (string.IsNullOrEmpty(arguments) ? "" : " " + arguments));
            if (!CreateProcess(null, cmd, IntPtr.Zero, IntPtr.Zero, true,
                EXTENDED_STARTUPINFO_PRESENT | CREATE_NO_WINDOW, IntPtr.Zero, null, ref si, out pi)) {
                // System messages for a bad executable carry a %1 placeholder for its name
                var e = new Win32Exception();
                throw new Win32Exception(e.NativeErrorCode, e.Message.Replace("%1", exe));
            }
            started = true;
        } finally {
            // The child's ends are its own now; closing stdin's write end gives it EOF
            foreach (var h in new[] { inR, outW, errW, inW }) if (h != IntPtr.Zero) CloseHandle(h);
            if (!started) {
                if (outR != IntPtr.Zero) CloseHandle(outR);
                if (errR != IntPtr.Zero) CloseHandle(errR);
            }
            if (attrsReady) DeleteProcThreadAttributeList(attrs);
            if (attrs != IntPtr.Zero) Marshal.FreeHGlobal(attrs);
            if (handles != IntPtr.Zero) Marshal.FreeHGlobal(handles);
        }
        CloseHandle(pi.hThread);

        var outBuf = new MemoryStream();
        var errBuf = new MemoryStream();
        var readers = new[] { Drain(outR, outBuf), Drain(errR, errBuf) };
        int code;
        try {
            WaitForSingleObject(pi.hProcess, -1);
            if (!GetExitCodeProcess(pi.hProcess, out code)) throw new Win32Exception();
        } finally {
            CloseHandle(pi.hProcess);
        }
        var deadline = DateTime.UtcNow.AddMilliseconds(drainMs);
        foreach (var t in readers) t.Join(Math.Max(0, (int)(deadline - DateTime.UtcNow).TotalMilliseconds));
        lock (outBuf) stdout = outBuf.ToArray();
        lock (errBuf) stderr = errBuf.ToArray();
        return code;
    }

    // Reads in chunks: a held pipe never reaches EOF, so whatever arrived must already be in buf
    static Thread Drain(IntPtr handle, MemoryStream buf) {
        var t = new Thread(() => {
            try {
                using (var fs = new FileStream(new SafeFileHandle(handle, true), FileAccess.Read, 4096, false)) {
                    var chunk = new byte[65536];
                    int n;
                    while ((n = fs.Read(chunk, 0, chunk.Length)) > 0) lock (buf) buf.Write(chunk, 0, n);
                }
            } catch (Exception) { }   // anything escaping a background thread kills powershell
        });
        t.IsBackground = true;
        t.Start();
        return t;
    }
}
'@
        $script:platformProcessReady = $true
    } catch { }
    return $script:platformProcessReady
}

function Invoke-PlatformProcess {
    # Run the platform non-interactively and capture its console output. A closed stdin pipe
    # (EOF) makes an auth prompt fast-fail instead of hanging; capturing keeps the child's
    # text out of our stream until we print it labelled (and out of the wrong encoding).
    # Returns @{ Output; ExitCode }.
    #
    # Quoting differs by engine, so the caller says which it built:
    #   ibcmd    — tokens are bare (--db-path=C:\a b), the whole token gets quoted here;
    #   1cv8     — -PreQuoted: the caller already put quotes inside the token (File="C:\a b"),
    #              which is where 1C's own parser expects them; quoting again breaks the value.
    param([string]$Exe, [string[]]$ProcArgs, [switch]$PreQuoted)
    $arguments = if ($PreQuoted) {
        $ProcArgs -join ' '
    } else {
        ($ProcArgs | ForEach-Object {
            if ($_ -eq '' -or $_ -match '[\s"]') {
                '"' + (($_ -replace '(\\*)(")', '$1$1\"') -replace '(\\+)$', '$1$1') + '"'
            } else {
                $_
            }
        }) -join ' '
    }
    # Wait for the process, not for EOF: a child it leaves behind (crashpad_handler on 8.5)
    # inherits the pipes and keeps them open. By the time the platform exits, what it wrote
    # is already buffered and drains at once; the 1 s only covers a held pipe.
    if (Initialize-PlatformProcess) {
        $outBytes = $null
        $errBytes = $null
        $code = [PlatformProcess]::Run($Exe, $arguments, 1000, [ref]$outBytes, [ref]$errBytes)
    } else {
        # No compiler: Process.Start leaks our handles to the platform, but we still never
        # hang on a held pipe ourselves.
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $Exe
        $psi.Arguments = $arguments
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardInput = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        $p.StandardInput.Close()
        # Both streams are drained in parallel: reading them one after another deadlocks
        # as soon as the other one fills its pipe buffer.
        $errMs = New-Object System.IO.MemoryStream
        $errTask = $p.StandardError.BaseStream.CopyToAsync($errMs)
        $outMs = New-Object System.IO.MemoryStream
        $outTask = $p.StandardOutput.BaseStream.CopyToAsync($outMs)
        $p.WaitForExit()
        [void][System.Threading.Tasks.Task]::WaitAll(@($outTask, $errTask), 1000)
        $outBytes = $outMs.ToArray()
        $errBytes = $errMs.ToArray()
        $code = $p.ExitCode
    }
    $out = ConvertFrom-PlatformBytes $outBytes
    $err = ConvertFrom-PlatformBytes $errBytes
    if ($err) { $out += $err }
    return [pscustomobject]@{ Output = $out; ExitCode = $code }
}

function Write-PlatformOutput {
    # Print what the platform wrote to the console as its own labelled block. Silence stays
    # silent: in batch mode 1cv8 reports through /Out and prints nothing here.
    param([string]$Text)
    if (-not $Text) { return }
    if ($script:PlatformOutputSecrets -and $script:PlatformOutputSecrets.Count -gt 0) {
        $__devEnvHelper = Join-Path $PSScriptRoot '../../_common/DevEnv.ps1'
        if (Test-Path -LiteralPath $__devEnvHelper) {
            . $__devEnvHelper
            if (Get-Command Protect-1CSecretText -ErrorAction SilentlyContinue) {
                $Text = Protect-1CSecretText $Text $script:PlatformOutputSecrets
            }
        }
    }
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

# 1c-rules: batch verdict. /DumpResult receives the result of the batch command (0 = success).
# Read it before trusting exit code 0: a batch command can fail while 1cv8 exits 0, and a missing
# file means the command never completed (content/rules/designer-batch-checks.md -> The verdict is
# three signals). Returns '' on success, otherwise the reason to report.
function Get-DumpResultError {
    param([string]$ResultFile)
    $code = ''
    if ($ResultFile -and (Test-Path -LiteralPath $ResultFile)) {
        $text = Get-Content -LiteralPath $ResultFile -Raw -ErrorAction SilentlyContinue
        if ($text) { $code = ($text -replace '[^\d\-]', '') }
    }
    if ($code -eq '0') { return '' }
    if ($code) { return "batch result $code reported by /DumpResult (0 = success)" }
    return "/DumpResult wrote no result - the batch command did not complete"
}

# --- Утилиты платформы: нужны обе, выбор по команде ---
# -V8Path указывает на каталог bin либо на любой из двух исполняемых файлов; второй берётся соседом.
$binDir = Split-Path $V8Path -Parent
$exeLeaf = Split-Path $V8Path -Leaf
# Расширение файла сохраняем: на Windows это .exe, на *nix его нет, в тестах — .cmd/.sh.
$exeSuffix = [System.IO.Path]::GetExtension($V8Path)
if ($exeLeaf -match '^ibcmd') {
    $ibcmdExe = $V8Path
    $v8Exe = Join-Path $binDir ("1cv8" + $exeSuffix)
} else {
    $v8Exe = $V8Path
    $ibcmdExe = Join-Path $binDir ("ibcmd" + $exeSuffix)
}
$hasV8 = Test-Path -LiteralPath $v8Exe
$hasIbcmd = Test-Path -LiteralPath $ibcmdExe

# --- Разбор и проверка команды ---
$knownCommands = @('list', 'check', 'create', 'set-properties', 'delete')
$cmd = if ($Command) { $Command.Trim().ToLower() } else { '' }
if (-not $cmd) {
    Write-Host "Error: specify a command: $($knownCommands -join ' | ')" -ForegroundColor Red
    exit 1
}
if ($knownCommands -notcontains $cmd) {
    Write-Host "Error: unknown command '$Command' (expected: $($knownCommands -join ' | '))" -ForegroundColor Red
    exit 1
}

# Пустое имя платформа трактует разрушительно: /DeleteCfg -Extension "" удаляет первое расширение
# из списка и рапортует успех. Поэтому пустое значение не доходит до платформы ни в одной команде.
if ($PSBoundParameters.ContainsKey('Name') -and [string]::IsNullOrWhiteSpace($Name)) {
    Write-Host "Error: -Name is empty; omit it to address all extensions, or pass a name" -ForegroundColor Red
    exit 1
}
$hasName = -not [string]::IsNullOrWhiteSpace($Name)
if ($hasName) { $Name = $Name.Trim() }

if ($DryRun -and @('delete', 'set-properties', 'create') -notcontains $cmd) {
    Write-Host "Error: -DryRun applies to create, delete and set-properties only" -ForegroundColor Red
    exit 1
}
if ($Force -and @('delete', 'set-properties') -notcontains $cmd) {
    Write-Host "Error: -Force applies to delete and set-properties only" -ForegroundColor Red
    exit 1
}
if ($CheckApplied -and $cmd -ne 'list') {
    Write-Host "Error: -CheckApplied applies to list only (use -Command check -Checks applied for check)" -ForegroundColor Red
    exit 1
}
if (($PSBoundParameters.ContainsKey('NamePrefix') -or $Purpose) -and $cmd -ne 'create') {
    Write-Host "Error: -NamePrefix and -Purpose apply to create only" -ForegroundColor Red
    exit 1
}
if ($PSBoundParameters.ContainsKey('NamePrefix')) {
    $NamePrefix = $NamePrefix.Trim()
    if (-not $NamePrefix -or $NamePrefix -notmatch '^[\p{L}_][\p{L}\p{Nd}_]*$') {
        Write-Host "Error: -NamePrefix must be a valid 1C identifier without spaces or quotes: '$NamePrefix'" -ForegroundColor Red
        exit 1
    }
}
if ($All -and $cmd -ne 'delete') {
    Write-Host "Error: -All applies to delete only (list and check address all extensions when -Name is omitted)" -ForegroundColor Red
    exit 1
}
if ($cmd -eq 'delete') {
    if ($hasName -and $All) {
        Write-Host "Error: -Name and -All are mutually exclusive - pass one or the other" -ForegroundColor Red
        exit 1
    }
    if (-not $hasName -and -not $All) {
        Write-Host "Error: specify -Name <extension> or -All (an omitted name never means all)" -ForegroundColor Red
        exit 1
    }
}
if ($cmd -eq 'set-properties' -and -not $hasName) {
    Write-Host "Error: set-properties needs -Name <extension>" -ForegroundColor Red
    exit 1
}
if ($cmd -eq 'create' -and -not $hasName) {
    Write-Host "Error: create needs -Name <extension>" -ForegroundColor Red
    exit 1
}

# --- Проверки (-Checks) и контексты (-Context) ---
$knownChecks = @('apply', 'modules', 'config', 'applied')
$checkList = @()
if ($Checks) {
    $checkList = @($Checks -split ',' | ForEach-Object { $_.Trim().ToLower() } | Where-Object { $_ })
    foreach ($c in $checkList) {
        if ($knownChecks -notcontains $c) {
            Write-Host "Error: unknown check '$c' (expected: $($knownChecks -join ', '))" -ForegroundColor Red
            exit 1
        }
    }
}
if ($checkList.Count -eq 0) { $checkList = @('apply', 'modules') }

$knownContexts = @('ThinClient', 'WebClient', 'MobileClient', 'MobileClientStandalone', 'MobileAppClient',
    'Server', 'MobileAppServer', 'ExternalConnection', 'ExternalConnectionServer',
    'ThickClientManagedApplication', 'ThickClientServerManagedApplication',
    'ThickClientOrdinaryApplication', 'ThickClientServerOrdinaryApplication')
$contextList = @()
if ($Context) {
    foreach ($c in @($Context -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
        $match = $knownContexts | Where-Object { $_.Equals($c, [System.StringComparison]::OrdinalIgnoreCase) } | Select-Object -First 1
        if (-not $match) {
            Write-Host "Error: unknown context '$c' (expected: $($knownContexts -join ', '))" -ForegroundColor Red
            exit 1
        }
        $contextList += $match
    }
}
if ($Context -and $checkList.Count -gt 0 -and $checkList -notcontains 'modules') {
    Write-Host "Error: -Context applies to the syntax check - add 'modules' to -Checks" -ForegroundColor Red
    exit 1
}
if ($contextList.Count -eq 0) { $contextList = @('ThinClient', 'Server') }

# --- Свойства для set-properties ---
$script:propRu = @{
    'safe-mode' = 'безопасный режим'
    'active' = 'активно'
    'unsafe-action-protection' = 'защита от опасных действий'
    'used-in-distributed-infobase' = 'используется в РИБ'
    'scope' = 'область действия'
    'security-profile-name' = 'профиль безопасности'
    'purpose' = 'назначение'
    'version' = 'версия'
}
function Get-PropRu {
    param([string]$Key)
    if ($script:propRu.ContainsKey($Key)) { return $script:propRu[$Key] }
    return $Key
}

function Convert-FlagValue {
    param([string]$Value)
    if (@('on', 'yes', '+') -contains $Value.ToLower()) { return 'yes' }
    return 'no'
}

$propFlags = [ordered]@{}
if ($SafeMode) { $propFlags['safe-mode'] = (Convert-FlagValue $SafeMode) }
if ($Active) { $propFlags['active'] = (Convert-FlagValue $Active) }
if ($UnsafeActionProtection) { $propFlags['unsafe-action-protection'] = (Convert-FlagValue $UnsafeActionProtection) }
if ($UsedInDistributedInfobase) { $propFlags['used-in-distributed-infobase'] = (Convert-FlagValue $UsedInDistributedInfobase) }
if ($Scope) { $propFlags['scope'] = $Scope }
if ($PSBoundParameters.ContainsKey('SecurityProfile')) { $propFlags['security-profile-name'] = $SecurityProfile }
if ($cmd -eq 'set-properties' -and $propFlags.Count -eq 0) {
    Write-Host "Error: set-properties needs at least one property (-SafeMode, -Active, -UnsafeActionProtection, -UsedInDistributedInfobase, -Scope, -SecurityProfile)" -ForegroundColor Red
    exit 1
}

# --- Соединение ---
if ($InfoBaseServer) { $InfoBaseServer = $InfoBaseServer.Trim().Trim('"', "'").Trim() }
if ($InfoBaseRef)    { $InfoBaseRef    = $InfoBaseRef.Trim().Trim('"', "'").Trim() }
if (($InfoBaseServer -and $InfoBaseServer.Contains('"')) -or ($InfoBaseRef -and $InfoBaseRef.Contains('"'))) {
    Write-Host "Error: -InfoBaseServer / -InfoBaseRef contains a quote character" -ForegroundColor Red
    exit 1
}
if (-not $InfoBasePath -and (-not $InfoBaseServer -or -not $InfoBaseRef)) {
    Write-Host "Error: specify -InfoBasePath or -InfoBaseServer + -InfoBaseRef" -ForegroundColor Red
    exit 1
}

# --- Дополнительные аргументы: у каждой утилиты свои ---
$argHints = @{ '/F' = '-InfoBasePath'; '/S' = '-InfoBaseServer + -InfoBaseRef'; '/N' = '-UserName'; '/P' = '-Password'; '/UC' = '-UnlockCode'; '--db-path' = '-InfoBasePath'; '--user' = '-UserName'; '--password' = '-Password' }
$v8Extra = @(Resolve-ExtraArgs '1cv8' $AdditionalV8Arguments @() $argHints)
$ibExtra = @(Resolve-ExtraArgs 'ibcmd' @() $AdditionalIbcmdArguments $argHints)
if ($AdditionalIbcmdArguments.Count -gt 0 -and ($cmd -eq 'delete' -or ($cmd -eq 'check' -and $checkList -notcontains 'applied'))) {
    Write-Host "Error: -AdditionalIbcmdArguments does not apply to '$cmd' - it runs the Designer only" -ForegroundColor Red
    exit 1
}
if ($AdditionalV8Arguments.Count -gt 0 -and @('create', 'set-properties') -contains $cmd) {
    Write-Host "Error: -AdditionalV8Arguments does not apply to '$cmd' - it runs ibcmd only" -ForegroundColor Red
    exit 1
}

# --- Resolve /UC unlock code (CLI -UnlockCode > matching .dev.env IB_UNLOCK_CODE > single extra /UC) ---
$__ucSecrets = @()
$__ucDevEnv = Join-Path $PSScriptRoot '../../_common/DevEnv.ps1'
if (Test-Path -LiteralPath $__ucDevEnv) {
    . $__ucDevEnv
    $__ucRes = Resolve-1CUnlockCode `
        -ExplicitUnlockCode $UnlockCode `
        -InfoBasePath $InfoBasePath `
        -InfoBaseServer $InfoBaseServer `
        -InfoBaseRef $InfoBaseRef `
        -CliExtraUnlockCode $script:ExtractedCliUnlockCode `
        -HasCliExtraUnlockCode ([bool]$script:HasExtractedCliUnlockCode) `
        -ProjectExtraUnlockCode $script:ExtractedProjectUnlockCode `
        -HasProjectExtraUnlockCode ([bool]$script:HasExtractedProjectUnlockCode) `
        -OpensExistingInfobase
    if ($__ucRes.Error) {
        Write-Host "Error: $($__ucRes.Error)" -ForegroundColor Red
        exit 1
    }
    $UnlockCode = $__ucRes.Value
    $__ucSecrets = @($__ucRes.Secrets)
}
$script:PlatformOutputSecrets = @($Password, $UnlockCode) + $__ucSecrets

$script:repoSettings = Resolve-RepositorySettings
if ($script:repoSettings.Password) { $script:PlatformOutputSecrets += $script:repoSettings.Password }
$baseLabel = if ($InfoBasePath) { $InfoBasePath } else { "$InfoBaseServer/$InfoBaseRef" }

# --- Запуск Конфигуратора: соединение, реквизиты хранилища и /Out навык держит сам ---
function Invoke-Designer {
    param([string[]]$OpArgs)
    if (-not $hasV8) {
        Write-Host "Error: 1C executable not found at $v8Exe" -ForegroundColor Red
        exit 1
    }
    $tempDir = Join-Path ([IO.Path]::GetTempPath()) "db_cfe_admin_$(Get-Random)"
    [void][System.IO.Directory]::CreateDirectory($tempDir)
    try {
        $arguments = @("DESIGNER")
        if ($InfoBaseServer -and $InfoBaseRef) {
            $arguments += "/S", "`"$InfoBaseServer/$InfoBaseRef`""
        } else {
            $arguments += "/F", "`"$InfoBasePath`""
        }
        if ($UserName) { $arguments += ("/N" + (ConvertTo-QuotedText $UserName)) }
        if ($Password) { $arguments += ("/P" + (ConvertTo-QuotedText $Password)) }
        if ($UnlockCode) { $arguments += ("/UC" + (ConvertTo-QuotedText $UnlockCode)) }
        # База под хранилищем не примет НИ ОДНОЙ операции конфигуратора без этих реквизитов.
        $arguments += Get-RepositoryArgs $script:repoSettings
        $arguments += $OpArgs
        $outFile = Join-Path $tempDir "out.txt"
        $arguments += "/Out", "`"$outFile`""
        # 1c-rules: /DumpResult beside /Out - the batch verdict (Get-DumpResultError).
        $resultFile = Join-Path $tempDir "result.txt"
        $arguments += "/DumpResult", "`"$resultFile`""
        $arguments += "/DisableStartupDialogs"
        $arguments += @($v8Extra | ForEach-Object { ConvertTo-QuotedIfNeeded $_ })
        Write-Host "Running: 1cv8.exe $(Protect-Secrets ((Format-ArgsForDisplay $arguments '1cv8') -join ' ') (@($Password, $UserName, $UnlockCode, $script:repoSettings.Password) + $__ucSecrets))"
        $res = Invoke-PlatformProcess $v8Exe $arguments -PreQuoted
        $log = ''
        if (Test-Path -LiteralPath $outFile) {
            $raw = Get-Content -LiteralPath $outFile -Raw -ErrorAction SilentlyContinue
            if ($raw) { $log = Protect-1CSecretText $raw.Trim() $script:PlatformOutputSecrets }
        }
        # Only an exit-0 run needs the second signal: a non-zero code is already a failure.
        $dumpError = if ($res.ExitCode -eq 0) { Get-DumpResultError $resultFile } else { '' }
        return @{
            ExitCode  = $res.ExitCode
            Log       = $log
            Output    = $res.Output
            DumpError = $dumpError
        }
    } finally {
        if ($tempDir -and (Test-Path -LiteralPath $tempDir)) { Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

function Invoke-Ibcmd {
    param(
        [string[]]$OpArgs,
        [string[]]$PositionalArgs = @()
    )
    $tempDir = Join-Path ([IO.Path]::GetTempPath()) "db_cfe_admin_ibcmd_$(Get-Random)"
    [void][System.IO.Directory]::CreateDirectory($tempDir)
    try {
        $arguments = @($OpArgs)
        $arguments += "--db-path=$InfoBasePath"
        if ($UserName) { $arguments += "--user=$UserName" }
        if ($Password) { $arguments += "--password=$Password" }
        $arguments += "--data=$tempDir"
        $arguments += $ibExtra
        if ($PositionalArgs -and $PositionalArgs.Count -gt 0) { $arguments += $PositionalArgs }
        Write-Host "Running: ibcmd $(Protect-Secrets ((Format-ArgsForDisplay $arguments 'ibcmd') -join ' ') (@($Password, $UserName, $UnlockCode) + $__ucSecrets))"
        $res = Invoke-PlatformProcess $ibcmdExe $arguments
        return @{ ExitCode = $res.ExitCode; Output = $res.Output }
    } finally {
        if ($tempDir -and (Test-Path -LiteralPath $tempDir)) { Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

function Write-PlatformFailure {
    # Единый разбор неуспеха: что запускали, чем ответила платформа.
    param($Result, [string]$What)
    Write-Host "Error: $What (code: $($Result.ExitCode))$(Get-ExitAnnotation $Result.ExitCode)" -ForegroundColor Red
    if ($Result.DumpError) { Write-Host "  $($Result.DumpError)" -ForegroundColor Red }
    if ($Result.Log) {
        Write-Host "--- Log ---"
        Write-Host (Protect-1CSecretText $Result.Log $script:PlatformOutputSecrets)
        Write-Host "--- End ---"
    }
    Write-PlatformOutput $Result.Output
    if ($InfoBasePath) {
        $__winFs = Join-Path $PSScriptRoot '../../_common/WindowsFs.ps1'
        if (Test-Path -LiteralPath $__winFs) {
            . $__winFs
            Write-1CLockHintIfApplicable -LogText "$($Result.Log)`n$($Result.Output)" -CandidatePaths @((Join-Path $InfoBasePath '1Cv8.1CD'))
        }
    }
}

# --- Свойства расширений: только ibcmd, и только для файловой базы ---
function Get-PropertiesUnavailableReason {
    if (-not $InfoBasePath) { return "свойства читает ibcmd, а он подключается к файловой базе (--db-path)" }
    if (-not $hasIbcmd) { return "рядом с 1cv8 нет ibcmd ($ibcmdExe) - эта установка платформы его не содержит" }
    return $null
}

function ConvertFrom-IbcmdRecords {
    # Вывод ibcmd: строки «ключ : значение», записи разделены пустой строкой.
    param([string]$Text)
    $records = @()
    $cur = [ordered]@{}
    foreach ($line in ($Text -split "`r?`n")) {
        if ([string]::IsNullOrWhiteSpace($line)) {
            if ($cur.Count -gt 0) { $records += ,$cur; $cur = [ordered]@{} }
            continue
        }
        $idx = $line.IndexOf(':')
        if ($idx -lt 0) { continue }
        $key = $line.Substring(0, $idx).Trim()
        $val = $line.Substring($idx + 1).Trim().Trim('"')
        if ($key) { $cur[$key] = $val }
    }
    if ($cur.Count -gt 0) { $records += ,$cur }
    return $records
}

function Get-ExtensionPropertiesStrict {
    # Strict reader: distinguishes a failed ibcmd call from an empty extension list.
    $map = New-Object System.Collections.Hashtable ([System.StringComparer]::OrdinalIgnoreCase)
    $reason = Get-PropertiesUnavailableReason
    if ($reason) { return @{ Ok = $false; Map = $map; Reason = $reason; Result = $null } }
    $r = Invoke-Ibcmd @('infobase', 'config', 'extension', 'list')
    if ($r.ExitCode -ne 0) {
        return @{ Ok = $false; Map = $map; Reason = "ibcmd extension list failed (code $($r.ExitCode))"; Result = $r }
    }
    foreach ($rec in (ConvertFrom-IbcmdRecords $r.Output)) {
        if ($rec['name']) { $map[[string]$rec['name']] = $rec }
    }
    return @{ Ok = $true; Map = $map; Reason = $null; Result = $r }
}

function Get-ExtensionProperties {
    # Хеш «имя расширения» -> запись свойств. Пустой, если ibcmd недоступен.
    $strict = Get-ExtensionPropertiesStrict
    if (-not $strict.Ok) { return (New-Object System.Collections.Hashtable ([System.StringComparer]::OrdinalIgnoreCase)) }
    return $strict.Map
}

function Test-DumpFileNonEmpty {
    param([string]$Path)
    return (Test-Path -LiteralPath $Path -PathType Leaf) -and ((Get-Item -LiteralPath $Path -ErrorAction SilentlyContinue).Length -gt 0)
}

function Get-FileSha256 {
    param([string]$Path)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $fs = [System.IO.File]::OpenRead($Path)
        try {
            $hash = $sha.ComputeHash($fs)
            return [System.BitConverter]::ToString($hash).Replace('-', '').ToLowerInvariant()
        } finally {
            $fs.Dispose()
        }
    } finally {
        $sha.Dispose()
    }
}

function Get-ExtensionAppliedState {
    # Verify whether the loaded (editable) extension version matches the applied (database)
    # version without trusting process exit code 0 alone. Both dumps go to fresh empty files.
    param([string]$ExtName)
    $cmpDir = Join-Path ([IO.Path]::GetTempPath()) ("db_cfe_applied_" + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void][System.IO.Directory]::CreateDirectory($cmpDir)
    try {
        $editFile = Join-Path $cmpDir "edit.cfe"
        $dbFile = Join-Path $cmpDir "db.cfe"
        # Platform (1cv8/ibcmd) returns ConfigCAS/0{40} when an extension has never been applied
        # to the database configuration (language-independent). Explicit DB-config-absent phrases
        # stay narrow so unrelated "not found"/"empty"/"missing" errors are never misclassified.
        $configCasNullPattern = '(?i)ConfigCAS[/\\]0{40}'
        $absentPattern = '(?i)(конфигураци\S*\s+базы\s+данных[^\r\n]*(?:отсутств|не\s+создан|не\s+найден|не\s+обнаружен|не\s+существ|не\s+применен)|(?:отсутств|не\s+создан|не\s+найден|не\s+обнаружен|не\s+применен)\S*[^\r\n]*конфигураци\S*\s+базы\s+данных|database\s+configuration[^\r\n]*(?:not\s+found|does\s+not\s+exist|absent|missing|not\s+created|not\s+applied)|(?:no|missing|absent)\s+database\s+configuration)'
        $hardErrPattern = '(?i)(unknown|unrecognized|неизвестн\S*\s+параметр|заблокирован|блокировк|locked|denied|аутентифик|парол|usage|invalid)'

        if ($InfoBasePath -and $hasIbcmd) {
            $listRes = Get-ExtensionPropertiesStrict
            if (-not $listRes.Ok) {
                return [pscustomobject]@{ State = 'error'; Label = 'ошибка проверки'; Detail = $listRes.Reason }
            }
            if (-not $listRes.Map.ContainsKey($ExtName)) {
                return [pscustomobject]@{ State = 'missing'; Label = 'не найдено'; Detail = "расширение '$ExtName' в базе не найдено" }
            }
            $rEdit = Invoke-Ibcmd @('infobase', 'config', 'save', "--extension=$ExtName") @($editFile)
            if ($rEdit.ExitCode -ne 0) {
                return [pscustomobject]@{ State = 'error'; Label = 'ошибка проверки'; Detail = "не удалось выгрузить загруженную версию (код $($rEdit.ExitCode))" }
            }
            if (-not (Test-DumpFileNonEmpty $editFile)) {
                return [pscustomobject]@{ State = 'error'; Label = 'ошибка проверки'; Detail = 'exit 0 без непустого файла загруженной версии — состояние не подтверждено' }
            }
            $rDb = Invoke-Ibcmd @('infobase', 'config', 'save', '--db', "--extension=$ExtName") @($dbFile)
            if ($rDb.ExitCode -eq 0) {
                if (-not (Test-DumpFileNonEmpty $dbFile)) {
                    return [pscustomobject]@{ State = 'error'; Label = 'ошибка проверки'; Detail = 'exit 0 без непустого файла конфигурации БД — применение не подтверждено' }
                }
                if ((Get-FileSha256 $editFile) -eq (Get-FileSha256 $dbFile)) {
                    return [pscustomobject]@{ State = 'applied'; Label = 'применено'; Detail = '' }
                }
                return [pscustomobject]@{ State = 'unapplied'; Label = 'загружено, но не применено'; Detail = 'загруженная версия отличается от конфигурации базы данных' }
            }
            $dbText = [string]$rDb.Output
            if ($dbText -match $configCasNullPattern) {
                return [pscustomobject]@{ State = 'unapplied'; Label = 'загружено, но не применено'; Detail = 'расширение ещё не применено к конфигурации базы данных' }
            }
            if ($dbText -match $hardErrPattern) {
                return [pscustomobject]@{ State = 'error'; Label = 'ошибка проверки'; Detail = "ошибка чтения конфигурации БД (код $($rDb.ExitCode)): $($dbText.Trim())" }
            }
            if ($dbText -match $absentPattern) {
                return [pscustomobject]@{ State = 'unapplied'; Label = 'загружено, но не применено'; Detail = 'расширение ещё не применено к конфигурации базы данных' }
            }
            $dbFirst = @($dbText -split "`r?`n" | Where-Object { $_.Trim() -ne '' } | Select-Object -First 1)
            $dbSnippet = if ($dbFirst.Count -gt 0) { ": $($dbFirst[0].Trim())" } else { '' }
            return [pscustomobject]@{ State = 'error'; Label = 'ошибка проверки'; Detail = "не удалось прочитать конфигурацию БД расширения (код $($rDb.ExitCode))$dbSnippet" }
        }

        if (-not $hasV8) {
            return [pscustomobject]@{ State = 'error'; Label = 'ошибка проверки'; Detail = "1C executable not found at $v8Exe" }
        }
        $rEdit = Invoke-Designer @('/DumpCfg', "`"$editFile`"", '-Extension', "`"$ExtName`"")
        $editCombined = "$($rEdit.Log)`n$($rEdit.Output)"
        if ($rEdit.ExitCode -ne 0 -or $rEdit.DumpError) {
            if ($editCombined -match '(?i)(расширени\S*\s+.*не найден|extension\s+.*not found)') {
                return [pscustomobject]@{ State = 'missing'; Label = 'не найдено'; Detail = "расширение '$ExtName' в базе не найдено" }
            }
            $why = if ($rEdit.DumpError) { $rEdit.DumpError } else { "код $($rEdit.ExitCode)" }
            return [pscustomobject]@{ State = 'error'; Label = 'ошибка проверки'; Detail = "не удалось выгрузить загруженную версию ($why)" }
        }
        if (-not (Test-DumpFileNonEmpty $editFile)) {
            return [pscustomobject]@{ State = 'error'; Label = 'ошибка проверки'; Detail = 'exit 0 без непустого файла загруженной версии — состояние не подтверждено' }
        }
        $rDb = Invoke-Designer @('/DumpDBCfg', "`"$dbFile`"", '-Extension', "`"$ExtName`"")
        if ($rDb.ExitCode -eq 0 -and -not $rDb.DumpError) {
            if (-not (Test-DumpFileNonEmpty $dbFile)) {
                return [pscustomobject]@{ State = 'error'; Label = 'ошибка проверки'; Detail = 'exit 0 без непустого файла конфигурации БД — применение не подтверждено' }
            }
            if ((Get-FileSha256 $editFile) -eq (Get-FileSha256 $dbFile)) {
                return [pscustomobject]@{ State = 'applied'; Label = 'применено'; Detail = '' }
            }
            return [pscustomobject]@{ State = 'unapplied'; Label = 'загружено, но не применено'; Detail = 'загруженная версия отличается от конфигурации базы данных' }
        }
        $dbCombined = "$($rDb.Log)`n$($rDb.Output)"
        if ($rDb.DumpError -and $rDb.DumpError -match 'wrote no result') {
            return [pscustomobject]@{ State = 'error'; Label = 'ошибка проверки'; Detail = "ошибка чтения конфигурации БД ($($rDb.DumpError))" }
        }
        if ($dbCombined -match $configCasNullPattern) {
            return [pscustomobject]@{ State = 'unapplied'; Label = 'загружено, но не применено'; Detail = 'расширение ещё не применено к конфигурации базы данных' }
        }
        if ($dbCombined -match $hardErrPattern) {
            $why = if ($rDb.DumpError) { $rDb.DumpError } else { "код $($rDb.ExitCode)" }
            return [pscustomobject]@{ State = 'error'; Label = 'ошибка проверки'; Detail = "ошибка чтения конфигурации БД ($why)" }
        }
        if ($dbCombined -match $absentPattern) {
            return [pscustomobject]@{ State = 'unapplied'; Label = 'загружено, но не применено'; Detail = 'расширение ещё не применено к конфигурации базы данных' }
        }
        $why = if ($rDb.DumpError) { $rDb.DumpError } else { "код $($rDb.ExitCode)" }
        $dbFirst = @($dbCombined -split "`r?`n" | Where-Object { $_.Trim() -ne '' } | Select-Object -First 1)
        $dbSnippet = if ($dbFirst.Count -gt 0) { ": $($dbFirst[0].Trim())" } else { '' }
        return [pscustomobject]@{ State = 'error'; Label = 'ошибка проверки'; Detail = "не удалось прочитать конфигурацию БД расширения ($why)$dbSnippet" }
    } finally {
        if ($cmpDir -and (Test-Path -LiteralPath $cmpDir)) { Remove-Item -LiteralPath $cmpDir -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

function Get-ExtensionNames {
    # When invoked via ibcmd (or without 1cv8 on a file infobase), enumerate through ibcmd;
    # otherwise use Designer /DumpDBCfgList (file or server infobase).
    if ($InfoBasePath -and $hasIbcmd -and (-not $hasV8 -or $exeLeaf -match '^ibcmd')) {
        $strict = Get-ExtensionPropertiesStrict
        if (-not $strict.Ok) {
            Write-Host "Error: cannot list extensions - $($strict.Reason)" -ForegroundColor Red
            if ($strict.Result) { Write-PlatformOutput $strict.Result.Output }
            exit 1
        }
        return @($strict.Map.Keys | Sort-Object)
    }
    $r = Invoke-Designer @('/DumpDBCfgList', '-AllExtensions')
    if ($r.ExitCode -ne 0 -or $r.DumpError) {
        Write-PlatformFailure $r "cannot list extensions"
        exit 1
    }
    return @($r.Log -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

# --- Человекочитаемые значения свойств ---
$script:flagRu = @{ 'yes' = 'да'; 'no' = 'нет' }
$script:scopeRu = @{ 'infobase' = 'Информационная база'; 'data-separation' = 'Область данных' }
$script:purposeRu = @{ 'customization' = 'Адаптация'; 'add-on' = 'Дополнение'; 'patch' = 'Исправление' }

function Format-PropValue {
    param([string]$Key, $Value)
    if ($null -eq $Value -or $Value -eq '') { return '' }
    $v = [string]$Value
    if ($Key -eq 'scope' -and $script:scopeRu.ContainsKey($v)) { return $script:scopeRu[$v] }
    if ($Key -eq 'purpose' -and $script:purposeRu.ContainsKey($v)) { return $script:purposeRu[$v] }
    if ($script:flagRu.ContainsKey($v)) { return $script:flagRu[$v] }
    return $v
}

function Get-PropCell {
    # Значение свойства для таблицы: «—», когда свойства вообще не читались.
    param($Record, [string]$Key)
    if (-not $Record) { return '—' }
    if ($Record[$Key]) { return (Format-PropValue $Key $Record[$Key]) }
    return ''
}

function Write-Table {
    param([string[]]$Headers, $Rows)
    $widths = @()
    for ($i = 0; $i -lt $Headers.Count; $i++) {
        $w = $Headers[$i].Length
        foreach ($row in $Rows) { if (([string]$row[$i]).Length -gt $w) { $w = ([string]$row[$i]).Length } }
        $widths += $w
    }
    $line = '  '
    for ($i = 0; $i -lt $Headers.Count; $i++) { $line += $Headers[$i].PadRight($widths[$i] + 2) }
    Write-Host $line.TrimEnd()
    foreach ($row in $Rows) {
        $l = '  '
        for ($i = 0; $i -lt $Headers.Count; $i++) { $l += ([string]$row[$i]).PadRight($widths[$i] + 2) }
        Write-Host $l.TrimEnd()
    }
}

# ============================================================================
# Команды
# ============================================================================

if ($cmd -eq 'list') {
    $names = @(Get-ExtensionNames)
    $props = $null
    if ($CheckApplied -and $InfoBasePath -and $hasIbcmd) {
        $props = Get-ExtensionProperties
        foreach ($k in $props.Keys) {
            if (-not ($names | Where-Object { $_.Equals($k, [System.StringComparison]::OrdinalIgnoreCase) })) {
                $names += $k
            }
        }
    }
    if ($hasName) {
        $names = @($names | Where-Object { $_.Equals($Name, [System.StringComparison]::OrdinalIgnoreCase) })
        if ($names.Count -eq 0) {
            Write-Host "[РАСШИРЕНИЯ] $baseLabel   (0)"
            Write-Host "  расширение '$Name' в базе не найдено"
            exit 1
        }
    }
    Write-Host "[РАСШИРЕНИЯ] $baseLabel   ($($names.Count))"
    if ($names.Count -eq 0) {
        Write-Host "  расширений нет"
        exit 0
    }
    if ($null -eq $props) { $props = Get-ExtensionProperties }
    $reason = Get-PropertiesUnavailableReason
    $headers = @('Имя', 'Назначение', 'Активно', 'Безопасный режим', 'Защита', 'РИБ', 'Область')
    if ($CheckApplied) { $headers += 'Применение' }
    $rows = @()
    $appliedErrors = @()
    foreach ($n in $names) {
        $rec = $props[$n]
        $row = @($n,
            (Get-PropCell $rec 'purpose'),
            (Get-PropCell $rec 'active'),
            (Get-PropCell $rec 'safe-mode'),
            (Get-PropCell $rec 'unsafe-action-protection'),
            (Get-PropCell $rec 'used-in-distributed-infobase'),
            (Get-PropCell $rec 'scope'))
        if ($CheckApplied) {
            $st = Get-ExtensionAppliedState $n
            $row += $st.Label
            if ($st.State -eq 'error' -or $st.State -eq 'missing') {
                $appliedErrors += "${n}: $($st.Detail)"
            }
        }
        $rows += ,$row
    }
    Write-Table $headers $rows
    if ($reason) { Write-Host "  свойства недоступны: $reason" }
    if ($appliedErrors.Count -gt 0) {
        foreach ($e in $appliedErrors) { Write-Host "Error: проверка применения — $e" -ForegroundColor Red }
        exit 1
    }
    exit 0
}

if ($cmd -eq 'create') {
    $reason = Get-PropertiesUnavailableReason
    if ($reason) {
        Write-Host "Error: cannot create extension - $reason" -ForegroundColor Red
        exit 1
    }
    $beforeRes = Get-ExtensionPropertiesStrict
    if (-not $beforeRes.Ok) {
        Write-Host "Error: cannot inspect existing extensions before create - $($beforeRes.Reason)" -ForegroundColor Red
        if ($beforeRes.Result) { Write-PlatformOutput $beforeRes.Result.Output }
        exit 1
    }
    if ($beforeRes.Map.ContainsKey($Name)) {
        Write-Host "[СОЗДАНИЕ] $baseLabel · $Name"
        Write-Host "  расширение '$Name' уже существует — оставлено без изменений"
        exit 0
    }
    if ($DryRun) {
        Write-Host "[СОЗДАНИЕ] $baseLabel · $Name   (план)"
        Write-Host "  будет создано: $Name"
        if ($NamePrefix) { Write-Host "  префикс имён: $NamePrefix" }
        if ($Purpose) { Write-Host "  назначение:    $(Format-PropValue 'purpose' $Purpose)" }
        Write-Host "[DRY-RUN] Nothing changed."
        exit 0
    }
    $opArgs = @('infobase', 'config', 'extension', 'create', "--name=$Name")
    if ($NamePrefix) { $opArgs += "--name-prefix=$NamePrefix" }
    if ($Purpose) { $opArgs += "--purpose=$Purpose" }
    $r = Invoke-Ibcmd $opArgs
    if ($r.ExitCode -ne 0) {
        Write-Host "Error: cannot create extension '$Name' (code: $($r.ExitCode))$(Get-ExitAnnotation $r.ExitCode)" -ForegroundColor Red
        Write-PlatformOutput $r.Output
        exit 1
    }
    # Постусловие: наличие расширения перечитывается, один код выхода 0 успехом не считается.
    $afterRes = Get-ExtensionPropertiesStrict
    if (-not $afterRes.Ok) {
        Write-Host "Error: ibcmd reported success, but extension list could not be verified after create - $($afterRes.Reason)" -ForegroundColor Red
        if ($afterRes.Result) { Write-PlatformOutput $afterRes.Result.Output }
        exit 1
    }
    if (-not $afterRes.Map.ContainsKey($Name)) {
        Write-Host "Error: ibcmd reported success (exit 0), but extension '$Name' was not found in the infobase after create" -ForegroundColor Red
        Write-PlatformOutput $r.Output
        exit 1
    }
    Write-Host "[СОЗДАНИЕ] $baseLabel · $Name"
    Write-Host "  создано: $Name"
    Write-Host "  применение не проверялось (для проверки используйте -Command check -Checks applied; для применения загрузите исходники и выполните db-update)"
    exit 0
}

if ($cmd -eq 'check') {
    # Список расширений заранее не запрашиваем: платформа сама отвечает «расширение не найдено»,
    # а лишний запуск конфигуратора стоит дороже, чем разница в формулировке.
    $target = if ($hasName) { $Name } else { $null }
    if ($target) {
        Write-Host "[ПРОВЕРКА] $baseLabel · $target"
    } else {
        Write-Host "[ПРОВЕРКА] $baseLabel · все расширения"
    }

    $failed = 0
    $done = 0
    $rows = @()

    # Тот же вопрос платформе задаёт постусловие загрузчиков (семья Invoke-ApplyCheck в
    # db-load-xml): там ответ нужен одной строкой предупреждения, здесь — строкой отчёта
    # рядом с остальными проверками, поэтому запуск идёт своим Invoke-Designer.
    if ($checkList -contains 'apply') {
        $opArgs = @('/CheckCanApplyConfigurationExtensions')
        if ($target) { $opArgs += '-Extension', "`"$target`"" }
        $r = Invoke-Designer $opArgs
        $done++
        $logLines = @($r.Log -split "`r?`n" | Where-Object { $_.Trim() -ne '' })
        # Код возврата этой команды ненадёжен: часть отказов (&Вместо на несуществующий метод)
        # приходит с кодом 0 и только строкой в /Out, а у применимого расширения лог пуст.
        # Поэтому отказ — любая строка лога, как и в Invoke-ApplyCheckReport загрузчиков.
        if ($r.ExitCode -eq 0 -and $logLines.Count -eq 0 -and -not $r.DumpError) {
            $rows += ,@{ Label = 'применимость'; Status = 'ОК'; Note = ''; Lines = @() }
        } elseif ($r.ExitCode -eq 0 -or $r.ExitCode -eq 1) {
            $failed++
            $note = if ($logLines.Count -eq 0) { $r.DumpError } else { '' }
            $rows += ,@{ Label = 'применимость'; Status = 'ОШИБКА'; Note = $note; Lines = $logLines }
        } else {
            $failed++
            $rows += ,@{ Label = 'применимость'; Status = 'СБОЙ'; Note = "код $($r.ExitCode)$(Get-ExitAnnotation $r.ExitCode)"; Lines = $logLines }
        }
    }

    # modules и config - одна и та же команда платформы с разным набором флагов, поэтому при
    # запросе обеих делается ОДИН запуск. Без флагов контекста платформа рапортует «ошибок не
    # обнаружено» на заведомо сломанном модуле - набор всегда явный.
    $wantModules = $checkList -contains 'modules'
    $wantConfig = $checkList -contains 'config'
    if ($wantModules -or $wantConfig) {
        $opArgs = @('/CheckConfig')
        if ($wantModules) { foreach ($c in $contextList) { $opArgs += "-$c" } }
        if ($wantConfig) {
            $opArgs += '-ConfigLogIntegrity', '-IncorrectReferences', '-UnreferenceProcedures', '-HandlersExistence', '-EmptyHandlers'
        }
        if ($target) { $opArgs += '-Extension', "`"$target`"" } else { $opArgs += '-AllExtensions' }
        $r = Invoke-Designer $opArgs
        $label = if ($wantModules -and $wantConfig) { 'модули и конфигурация' } elseif ($wantModules) { 'модули' } else { 'конфигурация' }
        $done++
        $logLines = @($r.Log -split "`r?`n" | Where-Object { $_.Trim() -ne '' })
        if ($r.ExitCode -eq 0 -and -not $r.DumpError) {
            $note = if ($wantModules) { "($($contextList -join ', '))" } else { '' }
            $rows += ,@{ Label = $label; Status = 'ОК'; Note = $note; Lines = @() }
        } elseif ($r.ExitCode -eq 0 -or $r.ExitCode -eq 1 -or $r.ExitCode -eq 101) {
            $failed++
            $rows += ,@{ Label = $label; Status = 'ОШИБКА'; Note = $r.DumpError; Lines = $logLines }
        } else {
            $failed++
            $rows += ,@{ Label = $label; Status = 'СБОЙ'; Note = "код $($r.ExitCode)$(Get-ExitAnnotation $r.ExitCode)"; Lines = $logLines }
        }
    }

    if ($checkList -contains 'applied') {
        $appliedTargets = if ($target) { @($target) } else { @(Get-ExtensionNames) }
        if ($appliedTargets.Count -eq 0) {
            $done++
            $rows += ,@{ Label = 'применение'; Status = 'ОК'; Note = 'расширений нет'; Lines = @() }
        } else {
            foreach ($t in $appliedTargets) {
                $done++
                $st = Get-ExtensionAppliedState $t
                $lbl = if ($appliedTargets.Count -gt 1) { "применение ($t)" } else { 'применение' }
                if ($st.State -eq 'applied') {
                    $rows += ,@{ Label = $lbl; Status = 'ОК'; Note = $st.Label; Lines = @() }
                } elseif ($st.State -eq 'unapplied') {
                    $failed++
                    $note = if ($st.Detail) { "$($st.Label) ($($st.Detail))" } else { $st.Label }
                    $rows += ,@{ Label = $lbl; Status = 'ОШИБКА'; Note = $note; Lines = @() }
                } else {
                    $failed++
                    $rows += ,@{ Label = $lbl; Status = 'СБОЙ'; Note = $st.Detail; Lines = @() }
                }
            }
        }
    }

    # Сообщения платформы печатаются построчно под своей проверкой: они называют расширение и
    # место ошибки, и при нескольких расширениях склейка в одну строку нечитаема.
    $w = 0
    foreach ($row in $rows) { if ($row.Label.Length -gt $w) { $w = $row.Label.Length } }
    foreach ($row in $rows) {
        $l = '  ' + $row.Label.PadRight($w + 2) + $row.Status.PadRight(9)
        if ($row.Note) { $l += $row.Note }
        Write-Host $l.TrimEnd()
        foreach ($line in $row.Lines) { Write-Host ("      " + $line.Trim()) }
    }
    if ($failed -gt 0) {
        Write-Host "Итог: провалено $failed из $done"
        exit 1
    }
    Write-Host "Итог: пройдено $done из $done"
    exit 0
}

if ($cmd -eq 'set-properties') {
    $reason = Get-PropertiesUnavailableReason
    if ($reason) {
        Write-Host "Error: cannot set properties - $reason" -ForegroundColor Red
        exit 1
    }
    $beforeRes = Get-ExtensionPropertiesStrict
    if (-not $beforeRes.Ok) {
        Write-Host "Error: cannot read extension properties - $($beforeRes.Reason)" -ForegroundColor Red
        if ($beforeRes.Result) { Write-PlatformOutput $beforeRes.Result.Output }
        exit 1
    }
    $before = $beforeRes.Map
    if (-not $before.ContainsKey($Name)) {
        Write-Host "Error: extension '$Name' not found in the infobase" -ForegroundColor Red
        exit 1
    }
    # 1c-rules: the change is shown before it is made; only -Force makes it.
    if ($DryRun -or -not $Force) {
        Write-Host "[СВОЙСТВА] $baseLabel · $Name   (план)"
        foreach ($k in $propFlags.Keys) {
            Write-Host ('  ' + (Get-PropRu $k).PadRight(30) + "$(Format-PropValue $k $before[$Name][$k]) → $(Format-PropValue $k $propFlags[$k])")
        }
        if ($DryRun) { Write-Host "[DRY-RUN] Nothing changed."; exit 0 }
        Write-Host "Error: set-properties changes the infobase - pass -Force (review the plan with -DryRun first)" -ForegroundColor Red
        exit 2
    }
    $opArgs = @('infobase', 'config', 'extension', 'update', "--name=$Name")
    foreach ($k in $propFlags.Keys) { $opArgs += "--$k=$($propFlags[$k])" }
    $r = Invoke-Ibcmd $opArgs
    if ($r.ExitCode -ne 0) {
        Write-Host "Error: cannot set properties (code: $($r.ExitCode))$(Get-ExitAnnotation $r.ExitCode)" -ForegroundColor Red
        Write-PlatformOutput $r.Output
        exit 1
    }
    # Постусловие: состояние перечитывается, а не берётся из кода возврата.
    $afterRes = Get-ExtensionPropertiesStrict
    if (-not $afterRes.Ok) {
        Write-Host "Error: cannot verify extension properties after update - $($afterRes.Reason)" -ForegroundColor Red
        if ($afterRes.Result) { Write-PlatformOutput $afterRes.Result.Output }
        exit 1
    }
    $after = $afterRes.Map
    if (-not $after.ContainsKey($Name)) {
        Write-Host "Error: extension '$Name' disappeared after the update" -ForegroundColor Red
        exit 1
    }
    Write-Host "[СВОЙСТВА] $baseLabel · $Name"
    $changed = 0
    $stale = @()
    foreach ($k in $propFlags.Keys) {
        $was = Format-PropValue $k $before[$Name][$k]
        $now = Format-PropValue $k $after[$Name][$k]
        $want = Format-PropValue $k $propFlags[$k]
        if ($was -ne $now) {
            Write-Host ('  ' + (Get-PropRu $k).PadRight(30) + "$was → $now")
            $changed++
        } elseif ($now -ne $want) {
            $stale += "$(Get-PropRu $k): просили '$want', в базе осталось '$now'"
        }
    }
    if ($stale.Count -gt 0) {
        foreach ($s in $stale) { Write-Host "  $s" -ForegroundColor Yellow }
        Write-Host "Итог: изменено $changed, не применено $($stale.Count)"
        exit 1
    }
    if ($changed -eq 0) { Write-Host "  свойства уже в этом состоянии" }
    Write-Host "Итог: изменено $changed"
    exit 0
}

if ($cmd -eq 'delete') {
    $names = @(Get-ExtensionNames)
    if ($names.Count -eq 0) {
        Write-Host "[УДАЛЕНИЕ] $baseLabel"
        Write-Host "  расширений нет - удалять нечего"
        exit 0
    }
    $targets = @()
    if ($hasName) {
        $match = @($names | Where-Object { $_.Equals($Name, [System.StringComparison]::OrdinalIgnoreCase) })
        if ($match.Count -eq 0) {
            Write-Host "Error: extension '$Name' not found in the infobase" -ForegroundColor Red
            exit 1
        }
        $targets = $match
    } else {
        $targets = $names
    }
    Write-Host "[УДАЛЕНИЕ] $baseLabel   (будет удалено: $($targets.Count))"
    # 1c-rules: the plan first; only -Force deletes. Extension data goes with the extension.
    if ($DryRun -or -not $Force) {
        foreach ($t in $targets) { Write-Host "  будет удалено: $t" }
        if ($DryRun) { Write-Host "[DRY-RUN] Nothing deleted."; exit 0 }
        Write-Host "Error: delete removes the extension and its data from the infobase - pass -Force (review the plan with -DryRun first)" -ForegroundColor Red
        exit 2
    }
    foreach ($t in $targets) {
        # Имя непустое по построению: пустое отбито разбором параметров, список получен от платформы.
        $r = Invoke-Designer @('/DeleteCfg', '-Extension', "`"$t`"")
        if ($r.ExitCode -ne 0 -or $r.DumpError) {
            Write-PlatformFailure $r "cannot delete extension '$t'"
            exit 1
        }
        Write-Host "  удалено: $t"
    }
    # Постусловие: список перечитывается - код возврата платформы сам по себе ничего не доказывает.
    $rest = @(Get-ExtensionNames)
    foreach ($t in $targets) {
        if ($rest | Where-Object { $_.Equals($t, [System.StringComparison]::OrdinalIgnoreCase) }) {
            Write-Host "Error: platform reported success, but '$t' is still in the infobase" -ForegroundColor Red
            exit 1
        }
    }
    Write-Host "Итог: удалено $($targets.Count), осталось $($rest.Count)"
    exit 0
}
