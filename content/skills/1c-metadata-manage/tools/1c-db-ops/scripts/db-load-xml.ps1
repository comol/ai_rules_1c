# db-load-xml v1.48 — Load 1C configuration from XML files
# Source: https://github.com/Nikolay-Shirokov/cc-1c-skills
# Local (1c-rules): .dev.env first — PLATFORM_PATH (an install dir resolves to bin\1cv8.exe) before
#   the v8path of the .v8-project.json record / root, PLATFORM_ARGS / IBCMD_ARGS before v8args /
#   ibcmdargs, the .dev.env directory is a project root for relative infobase paths;
#   /ConfigurationRepositoryP is masked like /P.
#   Every Designer launch passes /DumpResult and fails on a non-zero or missing result (Get-DumpResultError).
#   Repository credentials: .dev.env REPOSITORY_* before the registry record (main configuration only).
#   Extension applicability check is opt-in (-ApplyCheck): /update1cbase Step 2c is the gate.
#   Repository hints point at 1c-repository-manage and .dev.env.
#   Platform 8.5.4+: -Format is not passed and Plain is refused (Test-FormatKeyRemoved).
# NB: *nix-раскладку платформы (/opt/1cv8/<ver>/1cv8, без .exe) знает только .py-порт — PS на *nix не исполняется.
<#
.SYNOPSIS
    Загрузка конфигурации 1С из XML-файлов

.DESCRIPTION
    Загружает конфигурацию в информационную базу из XML-файлов.
    Поддерживает полную и частичную загрузку.

.PARAMETER V8Path
    Путь к каталогу bin платформы или к 1cv8.exe

.PARAMETER InfoBasePath
    Путь к файловой информационной базе

.PARAMETER InfoBaseServer
    Сервер 1С (для серверной базы)

.PARAMETER InfoBaseRef
    Имя базы на сервере

.PARAMETER UserName
    Имя пользователя 1С

.PARAMETER Password
    Пароль пользователя

.PARAMETER ConfigDir
    Каталог XML-исходников конфигурации

.PARAMETER Mode
    Режим загрузки: Full или Partial (по умолчанию Full)

.PARAMETER Files
    Относительные пути файлов через запятую (для режима Partial)

.PARAMETER ListFile
    Путь к файлу со списком файлов (альтернатива -Files, для режима Partial)

.PARAMETER Extension
    Имя расширения для загрузки

.PARAMETER AllExtensions
    Загрузить все расширения

.PARAMETER Format
    Формат файлов: Hierarchical или Plain (по умолчанию Hierarchical)

.PARAMETER UnlockCode
    Код разрешения начала сеансов (/UC) при установленной блокировке; по умолчанию читается из .dev.env (IB_UNLOCK_CODE) для выбранной ИБ

.PARAMETER AdditionalV8Arguments
    Дополнительные аргументы запуска 1cv8.exe (например /UseHwLicenses+)

.PARAMETER AdditionalIbcmdArguments
    Дополнительные аргументы запуска ibcmd (форма --ключ=значение)

.EXAMPLE
    .\db-load-xml.ps1 -InfoBasePath "C:\Bases\MyDB" -ConfigDir "C:\src" -Mode Full

.EXAMPLE
    .\db-load-xml.ps1 -InfoBasePath "C:\Bases\MyDB" -ConfigDir "C:\src" -Mode Partial -Files "Catalogs/Номенклатура.xml,Catalogs/Номенклатура/Ext/ObjectModule.bsl"
#>

[CmdletBinding(PositionalBinding=$false)]
param(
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

    [Parameter(Mandatory=$true)]
    [string]$ConfigDir,

    [Parameter(Mandatory=$false)]
    # Пустое значение = режим не задан. Прежнее умолчание Full подставляется ниже, после того
    # как станет видно, перечислены ли файлы.
    [ValidateSet("", "Full", "Partial")]
    [string]$Mode = "",

    [Parameter(Mandatory=$false)]
    [string]$Files,

    [Parameter(Mandatory=$false)]
    [string]$ListFile,

    [Parameter(Mandatory=$false)]
    [string]$Extension,

    [Parameter(Mandatory=$false)]
    [switch]$AllExtensions,

    [Parameter(Mandatory=$false)]
    [ValidateSet("Hierarchical", "Plain")]
    [string]$Format = "Hierarchical",

    [Parameter(Mandatory=$false)]
    [switch]$UpdateDB,

    [Parameter(Mandatory=$false)]
    [switch]$StrictLog,

    # Пропустить проверку применимости расширения после загрузки.
    [Parameter(Mandatory=$false)]
    [switch]$NoApplyCheck,

    # 1c-rules: проверить применимость расширения после загрузки. По умолчанию выключено — гейт
    # применимости /update1cbase Step 2c; с ключом отказ платформы даёт код 1.
    [Parameter(Mandatory=$false)]
    [switch]$ApplyCheck,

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

# Сообщения платформы про хранилище конфигурации называют причину, но не действие. Действие
# дописываем сами: без него модель упирается в отказ и не знает, чем его лечить.
# 1c-rules: действие — через навык 1c-repository-manage (repo-ops.ps1), реквизиты — в .dev.env.
function Write-RepositoryHints {
    param([string]$LogText)
    if (-not $LogText) { return }
    if ($LogText -match 'текущая конфигурация помещена в хранилище') {
        Write-Host "[hint] полная загрузка в базу, подключённую к хранилищу, невозможна." -ForegroundColor Yellow
        Write-Host "       Используйте -Mode Partial, предварительно захватив объекты: 1c-repository-manage, repo-ops -Operation lock -Objects <...>" -ForegroundColor Yellow
    }
    foreach ($m in [regex]::Matches($LogText, 'объект метаданных ([^\s]+) не захвачен в хранилище')) {
        $obj = $m.Groups[1].Value
        if ($obj -eq 'Configuration') {
            Write-Host "[hint] не захвачен корень конфигурации — он нужен, чтобы добавить или удалить объект верхнего уровня." -ForegroundColor Yellow
            Write-Host "       Захватите «Конфигурация» через 1c-repository-manage; если инструмент корень не берёт — попросите пользователя захватить его в Конфигураторе" -ForegroundColor Yellow
        } else {
            Write-Host "[hint] объект не захвачен в хранилище: 1c-repository-manage, repo-ops -Operation lock -Objects `"$obj`"" -ForegroundColor Yellow
        }
    }
    if ($LogText -match 'Соединение с хранилищем конфигурации не установлено') {
        Write-Host "[hint] соединение с хранилищем не установлено. Две причины:" -ForegroundColor Yellow
        Write-Host "       реквизиты неизвестны — задайте REPOSITORY_PATH / REPOSITORY_USER / REPOSITORY_PASSWORD в .dev.env (или -RepositoryPath / -RepositoryUser / -RepositoryPassword);" -ForegroundColor Yellow
        Write-Host "       либо хранилище недоступно — для сетевого проверьте сервер хранилища и порт." -ForegroundColor Yellow
    }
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
    '-Extension', '-AllExtensions',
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
    '--user', '--password', '--extension'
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
function Resolve-WorkPath {
    # Путь файла или каталога — от рабочего каталога. Платформе уходит только абсолютный: ibcmd
    # отбрасывает ведущие «..» относительного пути и читает или пишет не там.
    # Абсолютный — как в Resolve-InfoBasePath: диск с разделителем или UNC.
    param([string]$Path)
    if (-not $Path) { return $Path }
    if ($Path -notmatch '^([A-Za-z]:[\\/]|[\\/]{2})') {
        $cwd = (Get-Location).ProviderPath
        $joined = if ($Path -match '^[\\/]') { [System.IO.Path]::GetPathRoot($cwd).TrimEnd('\', '/') + $Path }
            else { [System.IO.Path]::Combine($cwd, $Path) }
        $Path = [System.IO.Path]::GetFullPath($joined)
    }
    while ($Path.Length -gt 3 -and ($Path[-1] -eq '\' -or $Path[-1] -eq '/')) { $Path = $Path.Substring(0, $Path.Length - 1) }
    return $Path
}
$ConfigDir = ConvertTo-CleanPath $ConfigDir '-ConfigDir'
$ConfigDir = Resolve-WorkPath $ConfigDir
$ListFile = ConvertTo-CleanPath $ListFile '-ListFile'
$ListFile = Resolve-WorkPath $ListFile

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

function Write-WholeConfigScopeHint {
    # Список задаёт объекты метаданных, а не только файлы: вместе с объектом платформа грузит его
    # дочерние объекты. Корневой Configuration.xml — это объект «Конфигурация», поэтому список с ним
    # загружает конфигурацию целиком. Замерено на 1cv8 и ibcmd; см. docs по навыку.
    param([string[]]$FileList, [string]$Extension)
    $hasRoot = @($FileList | Where-Object { ($_ -replace '\\', '/') -ieq 'Configuration.xml' }).Count -gt 0
    if (-not $hasRoot) { return }
    $what = if ($Extension) { "расширения" } else { "конфигурации" }
    Write-Host "[ВНИМАНИЕ] В списке Configuration.xml — платформа выполнит ПОЛНУЮ загрузку $what," -ForegroundColor Yellow
    Write-Host "  а не только перечисленных объектов." -ForegroundColor Yellow
}

# Строки лога, о которых платформа сообщает, НЕ поднимая код возврата: метаданные отброшены или
# конфигурация нерабочая, а операция при этом «успешна». Возвращает подошедшие строки.
#
# Копия этой функции есть в каждом навыке, который читает /Out-лог загрузки (навыки автономны).
# Держать копии одинаковыми — сознательно: разошедшиеся копии сводят на нет весь смысл.
function Find-SilentRejections {
    param([string]$LogText)
    $patterns = @(
        'Неверное свойство объекта метаданных',
        'не входит в состав объекта метаданных',
        'Неизвестное имя типа',
        'Неизвестный объект метаданных',
        'Ни один из документов не является регистратором для регистра',
        'Неверное значение перечисления',
        'не может быть приведен к типу',
        # Режим совместимости выше платформы: объекты в базу не попадают, отказ приходит в рантайме.
        # Обрезано до инвариантной части — конкретная версия в сообщении меняется.
        'Для работы с конфигурацией необходима версия платформы не меньше'
    )
    $found = @()
    if ($LogText) {
        foreach ($line in ($LogText -split "`r?`n")) {
            foreach ($pat in $patterns) {
                if ($line -match [regex]::Escape($pat)) {
                    $found += $line.Trim()
                    break
                }
            }
        }
    }
    # Возвращаем массив БЕЗ запятой-обёртки: вызывающий берёт результат в @(), а `return ,$found`
    # дал бы массив из одного пустого массива — фантомное срабатывание на чистом логе.
    return $found
}


# Постусловие применимости расширения: платформа отчитывается успехом и о расширении, которое
# не применит — отказ всплывает лениво, при первом вызове метода, записью в журнал регистрации.
#
# Запуск ОБЯЗАТЕЛЬНО отдельный. Дописать эту команду в строку операции нельзя: в одной командной
# строке DESIGNER выполняет только ПОСЛЕДНЮЮ пакетную команду, остальные молча отбрасывает —
# проверено на 8.3.24, /LoadConfigFromFiles вместе с /CheckCanApplyConfigurationExtensions
# завершились кодом 0 с пустым логом, и загрузка не состоялась.
#
# Проверку умеет только 1cv8; если навык работал через ibcmd, берём соседний исполняемый файл.
function Invoke-ApplyCheck {
    param([string]$Exe, [string[]]$ConnArgs, [string]$Extension, [string[]]$ExtraArgs)
    $exeDir = Split-Path $Exe -Parent
    $exeLeaf = Split-Path $Exe -Leaf
    $v8 = if ($exeLeaf -match '^ibcmd') { Join-Path $exeDir ("1cv8" + [System.IO.Path]::GetExtension($Exe)) } else { $Exe }
    if (-not (Test-Path -LiteralPath $v8)) { return @{ Skipped = $true; Reason = "1cv8 not found at $v8"; ExitCode = 0; Lines = @(); DumpError = '' } }
    $dir = Join-Path ([IO.Path]::GetTempPath()) "apply_check_$(Get-Random)"
    [void][System.IO.Directory]::CreateDirectory($dir)
    try {
        $a = @("DESIGNER") + $ConnArgs + @("/CheckCanApplyConfigurationExtensions")
        if ($Extension) { $a += "-Extension", "`"$Extension`"" }
        $outFile = Join-Path $dir "check_log.txt"
        $resultFile = Join-Path $dir "check_result.txt"
        $a += "/Out", "`"$outFile`"", "/DumpResult", "`"$resultFile`"", "/DisableStartupDialogs"
        $a += @($ExtraArgs | ForEach-Object { ConvertTo-QuotedIfNeeded $_ })
        $res = Invoke-PlatformProcess $v8 $a -PreQuoted
        $lines = @()
        if (Test-Path -LiteralPath $outFile) {
            $raw = Get-Content -LiteralPath $outFile -Raw -ErrorAction SilentlyContinue
            if ($raw) { $lines = @($raw -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' }) }
        }
        return @{ Skipped = $false; Reason = ''; ExitCode = $res.ExitCode; Lines = $lines; DumpError = (Get-DumpResultError $resultFile) }
    } finally {
        if ($dir -and (Test-Path -LiteralPath $dir)) { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

# Проверить и напечатать. $true, если платформа сообщила о проблемах применимости — вызывающий решает,
# поднимать ли код возврата (строгий режим).
function Invoke-ApplyCheckReport {
    param([string]$Exe, [string[]]$ConnArgs, [string]$Extension, [string[]]$ExtraArgs)
    $ac = Invoke-ApplyCheck $Exe $ConnArgs $Extension $ExtraArgs
    if ($ac.Skipped) {
        Write-Host "[note] applicability check skipped: $($ac.Reason)" -ForegroundColor Yellow
        return $false
    }
    if ($ac.ExitCode -ne 0 -or $ac.Lines.Count -gt 0 -or $ac.DumpError) {
        Write-Host "[warning] applicability check reports problems; the extension may not be applied or may be applied partially:" -ForegroundColor Yellow
        foreach ($l in $ac.Lines) { Write-Host ("  " + (Protect-1CSecretText $l $script:PlatformOutputSecrets)) -ForegroundColor Yellow }
        if ($ac.DumpError -and $ac.Lines.Count -eq 0) { Write-Host "  $($ac.DumpError)" -ForegroundColor Yellow }
        return $true
    }
    return $false
}

# Проверять ли применимость: -NoApplyCheck сильнее настройки проекта.
# 1c-rules: off by default. /update1cbase Step 2c runs the applicability gate (/CheckModules, then
# /CheckCanApplyConfigurationExtensions) between load and update; a second Designer pass from the
# loader would only double it. -ApplyCheck or .v8-project.json extensionApplyCheck=true turn it on.
function Get-ApplyCheckEnabled {
    param([switch]$Disabled, [switch]$Requested)
    if ($Disabled) { return $false }
    if ($Requested) { return $true }
    $pf = Find-V8Project (Get-Location).ProviderPath
    if ($pf) {
        try {
            $proj = Get-Content -LiteralPath $pf -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($null -ne $proj.extensionApplyCheck) { return [bool]$proj.extensionApplyCheck }
        } catch {}
    }
    return $false
}


function Get-ExtensionSources {
    # Имена берём из Configuration.xml: имя каталога и имя расширения могут различаться.
    param([string]$Root)
    $sources = @()
    foreach ($d in @(Get-ChildItem -LiteralPath $Root -Directory -ErrorAction SilentlyContinue)) {
        $cfg = Join-Path $d.FullName 'Configuration.xml'
        if (-not (Test-Path -LiteralPath $cfg)) {
            Write-Host "Error: '$($d.Name)' has no Configuration.xml; -AllExtensions expects one subdirectory per extension" -ForegroundColor Red
            Write-Host "  Use -Extension <name> for a single extension source." -ForegroundColor Yellow
            exit 1
        }
        $doc = New-Object System.Xml.XmlDocument
        try { $doc.Load($cfg) } catch {
            Write-Host "Error: cannot read $cfg" -ForegroundColor Red
            exit 1
        }
        $node = $doc.SelectSingleNode("/*[local-name()='MetaDataObject']/*[local-name()='Configuration']/*[local-name()='Properties']/*[local-name()='Name']")
        $name = if ($node) { $node.InnerText.Trim() } else { '' }
        if (-not $name) {
            Write-Host "Error: no extension Name in $cfg" -ForegroundColor Red
            exit 1
        }
        $sources += [pscustomobject]@{ Name = $name; Dir = $d.FullName }
    }
    if ($sources.Count -eq 0) {
        Write-Host "Error: -AllExtensions expects one subdirectory per extension with Configuration.xml under $Root" -ForegroundColor Red
        Write-Host "  Pass a directory of extension subdirectories, or load them one by one with -Extension <name>." -ForegroundColor Yellow
        exit 1
    }
    $dups = @($sources | Group-Object Name | Where-Object { $_.Count -gt 1 })
    if ($dups.Count -gt 0) {
        Write-Host "Error: duplicate extension name(s): $(($dups | ForEach-Object Name) -join ', ')" -ForegroundColor Red
        exit 1
    }
    return @($sources | Sort-Object { $_.Name.ToLowerInvariant() })
}

function Invoke-UpdateRun {
    # Отдельный /UpdateDBCfg: своя область расширения, свой /Out, свой /DumpResult.
    param(
        [string]$Extension,
        [string[]]$ConnArgs,
        [string[]]$ExtraArgs,
        [string]$TempDir
    )
    $a = @("DESIGNER") + $ConnArgs + @("/UpdateDBCfg")
    if ($Extension) { $a += "-Extension", "`"$Extension`"" }
    $outFile = Join-Path $TempDir ("update_" + [guid]::NewGuid().ToString('N') + ".txt")
    $resultFile = Join-Path $TempDir ("result_" + [guid]::NewGuid().ToString('N') + ".txt")
    $a += "/DumpResult", "`"$resultFile`""
    $a += "/Out", "`"$outFile`"", "/DisableStartupDialogs"
    $a += @($ExtraArgs | ForEach-Object { ConvertTo-QuotedIfNeeded $_ })
    Write-Host "Running: 1cv8.exe $(Protect-Secrets ((Format-ArgsForDisplay $a '1cv8') -join ' ') (@($Password, $UserName, $UnlockCode, $__repo.Password) + $__ucSecrets))"
    $res = Invoke-PlatformProcess $V8Path $a -PreQuoted
    if ($res.ExitCode -eq 0) {
        $dumpError = Get-DumpResultError $resultFile
        if ($dumpError) { Write-Host "[error] $dumpError" -ForegroundColor Red; $res.ExitCode = 1 }
    }
    $log = $null
    if (Test-Path -LiteralPath $outFile) {
        $log = Get-Content -LiteralPath $outFile -Raw -ErrorAction SilentlyContinue
        if ($log) {
            Write-Host "--- Update log ---"
            Write-Host (Protect-1CSecretText $log $script:PlatformOutputSecrets)
            Write-Host "--- End ---"
        }
    }
    Write-PlatformOutput $res.Output
    if ($res.ExitCode -eq 0 -and $log) {
        $failures = @(Find-SilentRejections $log)
        foreach ($line in ($log -split "`r?`n")) {
            if ($line -match 'Ошибка (при )?обновлени[яи] конфигурации базы данных') { $failures += $line.Trim() }
        }
        if ($failures.Count -gt 0) {
            foreach ($f in $failures) { Write-Host "[error] $f" -ForegroundColor Red }
            return 1
        }
    }
    return $res.ExitCode
}

# 1c-rules: platform 8.5.4 removed -format from /DumpConfigToFiles and /LoadConfigFromFiles together
# with the flat format (1C release notes V8Update 8.5.4). The build is read from the platform path;
# a path without a build number keeps the earlier behaviour.
function Test-FormatKeyRemoved([string]$Exe) {
    $builds = [regex]::Matches($Exe, '(?<=^|[\\/])\d+\.\d+\.\d+\.\d+(?=[\\/])')
    if ($builds.Count -eq 0) { return $false }
    return ([version]$builds[$builds.Count - 1].Value) -ge ([version]'8.5.4')
}

$engine = if ((Split-Path $V8Path -Leaf) -match '^ibcmd') { "ibcmd" } else { "1cv8" }
$formatKeyRemoved = Test-FormatKeyRemoved $V8Path
if ($formatKeyRemoved -and $Format -eq "Plain") {
    Write-Host "Error: platform 8.5.4+ has no Plain (flat) format. Use -Format Hierarchical, or a platform before 8.5.4 for a flat source tree" -ForegroundColor Red
    exit 1
}

# --- Resolve additional arguments for the selected engine ---
$argHints = @{ '/F' = '-InfoBasePath'; '/S' = '-InfoBaseServer + -InfoBaseRef'; '/N' = '-UserName'; '/P' = '-Password'; '/UC' = '-UnlockCode'; '--db-path' = '-InfoBasePath'; '--user' = '-UserName'; '--password' = '-Password'; '-Extension' = '-Extension <name>'; '-AllExtensions' = '-AllExtensions'; '--extension' = '-Extension <name>' }
$extraArgs = @(Resolve-ExtraArgs $engine $AdditionalV8Arguments $AdditionalIbcmdArguments $argHints)

# --- Validate connection ---
if ($InfoBaseServer) { $InfoBaseServer = $InfoBaseServer.Trim().Trim('"', "'").Trim() }
if ($InfoBaseRef)    { $InfoBaseRef    = $InfoBaseRef.Trim().Trim('"', "'").Trim() }
if (($InfoBaseServer -and $InfoBaseServer.Contains('"')) -or ($InfoBaseRef -and $InfoBaseRef.Contains('"'))) {
    Write-Host "Error: -InfoBaseServer / -InfoBaseRef contains a quote character" -ForegroundColor Red
    exit 1
}
if ($engine -eq "ibcmd") {
    if (-not $InfoBasePath) {
        Write-Host "Error: ibcmd supports file infobases only (use -InfoBasePath)" -ForegroundColor Red
        exit 1
    }
} elseif (-not $InfoBasePath -and (-not $InfoBaseServer -or -not $InfoBaseRef)) {
    Write-Host "Error: specify -InfoBasePath or -InfoBaseServer + -InfoBaseRef" -ForegroundColor Red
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

# --- Validate config dir ---
if (-not (Test-Path -LiteralPath $ConfigDir)) {
    Write-Host "Error: config directory not found: $ConfigDir" -ForegroundColor Red
    exit 1
}

# Перечислены файлы — загрузка частичная. Иначе список молча игнорировался бы, а умолчание Full
# заменило бы всю конфигурацию базы.
if ($Files -or $ListFile) {
    if ($Mode -eq "Full") {
        Write-Host "[note] перечислены файлы — загружаются только они; -Mode Full не применён" -ForegroundColor Yellow
    }
    $Mode = "Partial"
}
if (-not $Mode) { $Mode = "Full" }

# --- Validate Partial mode ---
if ($Mode -eq "Partial" -and -not $Files -and -not $ListFile) {
    Write-Host "Error: -Files or -ListFile required for Partial mode" -ForegroundColor Red
    exit 1
}
# Частями грузится одно расширение за раз: конфигуратор такое сочетание отвергает сам, а ibcmd
# молча загрузил бы все расширения целиком, не глядя в список.
if ($Mode -eq "Partial" -and $AllExtensions) {
    Write-Host "Error: -AllExtensions cannot be combined with a partial load (-Files/-ListFile)" -ForegroundColor Red
    Write-Host "  Загружайте расширения по одному: -Extension <имя>, -ConfigDir — каталог этого расширения." -ForegroundColor Yellow
    exit 1
}

if ($Extension -and $AllExtensions) {
    Write-Host "Error: -Extension and -AllExtensions are mutually exclusive; pass one" -ForegroundColor Red
    exit 1
}

$extensionSources = @()
if ($AllExtensions) {
    $extensionSources = @(Get-ExtensionSources -Root $ConfigDir)
}

# Select the same partial input before building either engine's command line.
if ($Mode -eq "Partial") {
    if ($ListFile) {
        if (-not (Test-Path -LiteralPath $ListFile)) {
            Write-Host "Error: list file not found: $ListFile" -ForegroundColor Red
            exit 1
        }
        $rawList = Get-Content -LiteralPath $ListFile -Encoding UTF8 -ErrorAction Stop
    } else {
        $rawList = $Files -split ','
    }

    $supportSkipped = @()
    $fileList = @(foreach ($entry in $rawList) {
        $file = $entry.Trim()
        if (-not $file) { continue }
        if ($file -match '^(?:\.[\\/])*Ext[\\/]ParentConfigurations(?:\.bin$|[\\/].+)') {
            $supportSkipped += $file
            continue
        }
        if ($engine -eq '1cv8' -and $file -match '(^|[\\/])ConfigDumpInfo\.xml$') {
            Write-Host "[note] Служебный файл исключён из частичной загрузки: $file" -ForegroundColor Yellow
            continue
        }
        $file
    })
    if ($supportSkipped.Count -gt 0) {
        Write-Host "[ВНИМАНИЕ] Настройки поддержки не применены. Из частичной загрузки исключены:" -ForegroundColor Yellow
        foreach ($sf in $supportSkipped) { Write-Host "  - $sf" -ForegroundColor Yellow }
        Write-Host "  Для применения настроек поддержки явно запустите db-load-xml -Mode Full без -Files и -ListFile." -ForegroundColor Yellow
    }
    if ($fileList.Count -eq 0) {
        Write-Host "Error: нет файлов для частичной загрузки." -ForegroundColor Red
        exit 1
    }
    Write-WholeConfigScopeHint -FileList $fileList -Extension $Extension
}

# --- Temp dir ---
$tempDir = Join-Path ([IO.Path]::GetTempPath()) "db_load_xml_$(Get-Random)"
[void][System.IO.Directory]::CreateDirectory($tempDir)

try {
    if ($engine -eq "ibcmd") {
        # --- ibcmd branch (file infobase only; hierarchical full-directory import) ---
        if ($Format -eq "Plain") {
            Write-Host "Error: ibcmd config import supports hierarchical format only (use -Format Hierarchical or 1cv8)" -ForegroundColor Red
            exit 1
        }
        if ($AllExtensions) {
            # import all-extensions на проверенных сборках падает даже на точном
            # export→import round-trip; именованный импорт работает — грузим по одному.
            $total = $extensionSources.Count
            $i = 0
            foreach ($src in $extensionSources) {
                $i++
                $staging = Join-Path $tempDir ("ext_" + $i)
                New-Item -ItemType Directory -Path $staging -Force | Out-Null
                $arguments = @("infobase", "config", "import", "--db-path=$InfoBasePath", "--extension=$($src.Name)", $src.Dir)
                if ($UserName) { $arguments += "--user=$UserName" }
                if ($Password) { $arguments += "--password=$Password" }
                $arguments += "--data=$staging"
                $arguments += $extraArgs
                Write-Host "Loading extension '$($src.Name)' ($i/$total)..."
                Write-Host "Running: ibcmd $(Protect-Secrets ((Format-ArgsForDisplay $arguments $engine) -join ' ') (@($Password, $UserName, $UnlockCode) + $__ucSecrets))"
                $__ib = Invoke-PlatformProcess $V8Path $arguments
                $output = $__ib.Output
                $exitCode = $__ib.ExitCode
                Write-PlatformOutput $output
                if ($exitCode -ne 0) {
                    Write-Host "Error loading extension '$($src.Name)' (code: $exitCode)$(Get-ExitAnnotation $exitCode)" -ForegroundColor Red
                    exit $exitCode
                }
            }
            Write-Host "All extensions loaded successfully from: $ConfigDir" -ForegroundColor Green
            $strictApplyFailed = $false
            if ($UpdateDB) {
                $i = 0
                foreach ($src in $extensionSources) {
                    $i++
                    $staging = Join-Path $tempDir ("ext_" + $i)
                    $applyArgs = @("infobase", "config", "apply", "--db-path=$InfoBasePath", "--force", "--extension=$($src.Name)")
                    if ($UserName) { $applyArgs += "--user=$UserName" }
                    if ($Password) { $applyArgs += "--password=$Password" }
                    $applyArgs += "--data=$staging"
                    $applyArgs += $extraArgs
                    Write-Host "Updating extension '$($src.Name)' ($i/$total)..."
                    Write-Host "Running: ibcmd $(Protect-Secrets ((Format-ArgsForDisplay $applyArgs $engine) -join ' ') (@($Password, $UserName, $UnlockCode) + $__ucSecrets))"
                    $__ib = Invoke-PlatformProcess $V8Path $applyArgs
                    $applyOut = $__ib.Output
                    $exitCode = $__ib.ExitCode
                    Write-PlatformOutput $applyOut
                    if ($exitCode -ne 0) {
                        Write-Host "Error updating extension '$($src.Name)' (code: $exitCode)$(Get-ExitAnnotation $exitCode)" -ForegroundColor Red
                        exit $exitCode
                    }
                    Write-Host "Extension '$($src.Name)' updated successfully" -ForegroundColor Green
                    if (Get-ApplyCheckEnabled -Disabled:$NoApplyCheck -Requested:$ApplyCheck) {
                        $acConn = @("/F", "`"$InfoBasePath`"")
                        if ($UserName) { $acConn += ("/N" + (ConvertTo-QuotedText $UserName)) }
                        if ($Password) { $acConn += ("/P" + (ConvertTo-QuotedText $Password)) }
                        if ($UnlockCode) { $acConn += ("/UC" + (ConvertTo-QuotedText $UnlockCode)) }
                        # Strict-предупреждение не обрывает остальные расширения.
                        if ((Invoke-ApplyCheckReport $V8Path $acConn $src.Name @()) -and ($StrictLog -or $ApplyCheck)) {
                            $strictApplyFailed = $true
                        }
                    }
                }
            } elseif (Get-ApplyCheckEnabled -Disabled:$NoApplyCheck -Requested:$ApplyCheck) {
                $acConn = @("/F", "`"$InfoBasePath`"")
                if ($UserName) { $acConn += ("/N" + (ConvertTo-QuotedText $UserName)) }
                if ($Password) { $acConn += ("/P" + (ConvertTo-QuotedText $Password)) }
                if ($UnlockCode) { $acConn += ("/UC" + (ConvertTo-QuotedText $UnlockCode)) }
                foreach ($src in $extensionSources) {
                    Write-Host "Checking extension '$($src.Name)'..."
                    if ((Invoke-ApplyCheckReport $V8Path $acConn $src.Name @()) -and ($StrictLog -or $ApplyCheck)) {
                        $strictApplyFailed = $true
                    }
                }
            }
            if ($strictApplyFailed -and $exitCode -eq 0) {
                Write-Host "[strict] applicability warnings were found; the exit code is 1" -ForegroundColor Yellow
                $exitCode = 1
            }
            exit $exitCode
        } elseif ($Mode -eq "Partial") {
            $arguments = @("infobase", "config", "import", "files") + $fileList
            $arguments += "--base-dir=$ConfigDir", "--db-path=$InfoBasePath"
            if ($Extension) { $arguments += "--extension=$Extension" }
        } else {
            $arguments = @("infobase", "config", "import", "--db-path=$InfoBasePath")
            if ($Extension) { $arguments += "--extension=$Extension" }
            $arguments += "$ConfigDir"
        }
        if ($UserName) { $arguments += "--user=$UserName" }
        if ($Password) { $arguments += "--password=$Password" }
        $arguments += "--data=$tempDir"
        $arguments += $extraArgs
        Write-Host "Running: ibcmd $(Protect-Secrets ((Format-ArgsForDisplay $arguments $engine) -join ' ') (@($Password, $UserName, $UnlockCode) + $__ucSecrets))"
        $__ib = Invoke-PlatformProcess $V8Path $arguments
        $output = $__ib.Output
        $exitCode = $__ib.ExitCode
        if ($exitCode -ne 0) {
            Write-Host "Error loading configuration from files (code: $exitCode)$(Get-ExitAnnotation $exitCode)" -ForegroundColor Red
            Write-PlatformOutput $output
            exit $exitCode
        }
        Write-Host "Configuration loaded successfully from: $ConfigDir" -ForegroundColor Green
        Write-PlatformOutput $output

        if ($UpdateDB) {
            $applyArgs = @("infobase", "config", "apply", "--db-path=$InfoBasePath", "--force")
            if ($Extension) { $applyArgs += "--extension=$Extension" }
            if ($UserName) { $applyArgs += "--user=$UserName" }
            if ($Password) { $applyArgs += "--password=$Password" }
            $applyArgs += "--data=$tempDir"
            $applyArgs += $extraArgs
            Write-Host "Running: ibcmd $(Protect-Secrets ((Format-ArgsForDisplay $applyArgs $engine) -join ' ') (@($Password, $UserName, $UnlockCode) + $__ucSecrets))"
            $__ib = Invoke-PlatformProcess $V8Path $applyArgs
            $applyOut = $__ib.Output
            $exitCode = $__ib.ExitCode
            if ($exitCode -eq 0) {
                if ($Extension) { Write-Host "Extension '$Extension' updated successfully" -ForegroundColor Green }
                else { Write-Host "Database configuration updated successfully" -ForegroundColor Green }
            } else {
                Write-Host "Error updating database configuration (code: $exitCode)$(Get-ExitAnnotation $exitCode)" -ForegroundColor Red
            }
            Write-PlatformOutput $applyOut
        }
        # Проверку применимости умеет только 1cv8 — соединение для неё собираем в его форме.
        if ($exitCode -eq 0 -and ($Extension -or $AllExtensions) -and (Get-ApplyCheckEnabled -Disabled:$NoApplyCheck -Requested:$ApplyCheck)) {
            $acConn = @("/F", "`"$InfoBasePath`"")
            if ($UserName) { $acConn += ("/N" + (ConvertTo-QuotedText $UserName)) }
            if ($Password) { $acConn += ("/P" + (ConvertTo-QuotedText $Password)) }
            if ($UnlockCode) { $acConn += ("/UC" + (ConvertTo-QuotedText $UnlockCode)) }
            if ((Invoke-ApplyCheckReport $V8Path $acConn $Extension @()) -and ($StrictLog -or $ApplyCheck)) { $exitCode = 1 }
        }
        exit $exitCode
    }

    # --- 1cv8 branch ---
    # --- Build arguments ---
    # Аргументы соединения собираем отдельно: тем же набором пойдёт запуск проверки применимости.
    $connArgs = @()

    if ($InfoBaseServer -and $InfoBaseRef) {
        $connArgs += "/S", "`"$InfoBaseServer/$InfoBaseRef`""
    } else {
        $connArgs += "/F", "`"$InfoBasePath`""
    }

    if ($UserName) { $connArgs += ("/N" + (ConvertTo-QuotedText $UserName)) }
    if ($Password) { $connArgs += ("/P" + (ConvertTo-QuotedText $Password)) }
    if ($UnlockCode) { $connArgs += ("/UC" + (ConvertTo-QuotedText $UnlockCode)) }

    # База под хранилищем не примет НИ ОДНОЙ операции конфигуратора без этих реквизитов, а для
    # базы вне хранилища они безвредны — поэтому подставляем всегда, когда они известны.
    $__repo = Resolve-RepositorySettings
    if ($__repo.Password) { $script:PlatformOutputSecrets += $__repo.Password }
    $connArgs += Get-RepositoryArgs $__repo

    $arguments = @("DESIGNER") + $connArgs

    $arguments += "/LoadConfigFromFiles", "`"$ConfigDir`""

    if ($Mode -eq "Full") {
        Write-Host "Executing full configuration load..."
    } else {
        Write-Host "Executing partial configuration load..."

        $generatedListFile = Join-Path $tempDir "load_list.txt"
        $utf8Bom = New-Object System.Text.UTF8Encoding($true)
        [System.IO.File]::WriteAllLines($generatedListFile, $fileList, $utf8Bom)
        Write-Host "Files to load: $($fileList.Count)"
        foreach ($f in $fileList) { Write-Host "  $f" }

        $arguments += "-listFile", "`"$generatedListFile`""
        $arguments += "-partial"
        $arguments += "-updateConfigDumpInfo"
    }

    if (-not $formatKeyRemoved) { $arguments += "-Format", $Format }

    # --- Extensions ---
    if ($Extension) {
        $arguments += "-Extension", "`"$Extension`""
    } elseif ($AllExtensions) {
        $arguments += "-AllExtensions"
    }

    # Extension loads need a separate, explicitly scoped update.
    if ($UpdateDB -and -not $Extension -and -not $AllExtensions) {
        $arguments += "/UpdateDBCfg"
    }

    # --- Output ---
    $outFile = Join-Path $tempDir "load_log.txt"
    $arguments += "/Out", "`"$outFile`""
    # 1c-rules: /DumpResult beside /Out - the batch verdict, read right after the launch.
    $resultFile = Join-Path $tempDir "batch_result.txt"
    $arguments += "/DumpResult", "`"$resultFile`""
    $arguments += "/DisableStartupDialogs"
    $arguments += @($extraArgs | ForEach-Object { ConvertTo-QuotedIfNeeded $_ })

    # --- Execute ---
    Write-Host "Running: 1cv8.exe $(Protect-Secrets ((Format-ArgsForDisplay $arguments $engine) -join ' ') (@($Password, $UserName, $UnlockCode, $__repo.Password) + $__ucSecrets))"
    $__v8 = Invoke-PlatformProcess $V8Path $arguments -PreQuoted
    $exitCode = $__v8.ExitCode
    if ($exitCode -eq 0) {
        $__dumpError = Get-DumpResultError $resultFile
        if ($__dumpError) { Write-Host "[error] $__dumpError" -ForegroundColor Red; $exitCode = 1 }
    }

    # --- Read log ---
    $logContent = $null
    if (Test-Path -LiteralPath $outFile) {
        $logContent = Get-Content -LiteralPath $outFile -Raw -ErrorAction SilentlyContinue
    }

    # --- Scan log for silent rejections ---
    $silentFailures = @(Find-SilentRejections $logContent)

    # --- Result ---
    # Default: mirror platform's verdict via exit code. Log content (including any
    # rejection warnings) is always printed to stdout for visibility. With -StrictLog,
    # elevate exit code to 1 when rejection patterns are found even if platform said 0.
    if ($exitCode -eq 0) {
        Write-Host "Load completed successfully" -ForegroundColor Green
    } else {
        Write-Host "Error loading configuration (code: $exitCode)$(Get-ExitAnnotation $exitCode)" -ForegroundColor Red
    }

    if ($logContent) {
        Write-Host "--- Log ---"
        Write-Host (Protect-1CSecretText $logContent $script:PlatformOutputSecrets)
        Write-Host "--- End ---"
    }
    Write-PlatformOutput $__v8.Output
    Write-RepositoryHints $logContent
    if ($exitCode -ne 0) {
        $__winFs = Join-Path $PSScriptRoot '../../_common/WindowsFs.ps1'
        if (Test-Path -LiteralPath $__winFs) {
            . $__winFs
            $__cands = @($ConfigDir)
            if ($InfoBasePath) { $__cands += (Join-Path $InfoBasePath '1Cv8.1CD') }
            Write-1CLockHintIfApplicable -LogText "$logContent`n$($__v8.Output)" -CandidatePaths $__cands
        }
    }

    # Причину не называем: строки лога печатаются следом и говорят за себя, а класс проблемы
    # разный — от отброшенного свойства до нерабочей на этой платформе конфигурации. Подсказку
    # про -StrictLog не даём: загрузка уже выполнена, повторять её ради того же текста незачем.
    # Только при успехе: при провале лог уже выведен целиком, а блок повторял бы его строки
    # под заголовком «reported success» — неправдой рядом с «Error … (code: N)».
    if ($exitCode -eq 0 -and $silentFailures.Count -gt 0) {
        Write-Host "[warning] platform reported success, but the log contains $($silentFailures.Count) problem(s):" -ForegroundColor Yellow
        foreach ($f in $silentFailures) { Write-Host "  $f" -ForegroundColor Yellow }
        if ($StrictLog) { $exitCode = 1 }
    }

    # --- UpdateDB для расширений: отдельным запуском, своя область ---
    $updateChecked = $false
    $strictApplyFailed = $false
    if ($exitCode -eq 0 -and $UpdateDB -and ($Extension -or $AllExtensions)) {
        $scopes = @($Extension)
        if ($AllExtensions) { $scopes = @($extensionSources | ForEach-Object { $_.Name }) }
        $i = 0
        foreach ($scope in $scopes) {
            $i++
            Write-Host "Updating extension '$scope' ($i/$($scopes.Count))..."
            $updExit = Invoke-UpdateRun -Extension $scope -ConnArgs $connArgs -ExtraArgs $extraArgs -TempDir $tempDir
            if ($updExit -ne 0) {
                Write-Host "Error updating extension '$scope' (code: $updExit)$(Get-ExitAnnotation $updExit)" -ForegroundColor Red
                $exitCode = $updExit
                break
            }
            Write-Host "Extension '$scope' updated successfully" -ForegroundColor Green
            if (Get-ApplyCheckEnabled -Disabled:$NoApplyCheck -Requested:$ApplyCheck) {
                $updateChecked = $true
                # Предупреждение strict не обрывает остальные расширения: сначала применяем всё,
                # код возврата поднимаем после цикла.
                if ((Invoke-ApplyCheckReport $V8Path $connArgs $scope $extraArgs) -and ($StrictLog -or $ApplyCheck)) {
                    $strictApplyFailed = $true
                }
            }
        }
        if ($strictApplyFailed -and $exitCode -eq 0) {
            Write-Host "[strict] applicability warnings were found; the exit code is 1" -ForegroundColor Yellow
            $exitCode = 1
        }
    }

    # Расширение могло загрузиться «успешно» и при этом остаться неприменимым — спрашиваем платформу.
    # Scoped-обновления уже проверили каждое имя в цикле; здесь — только путь без -UpdateDB.
    if (-not $updateChecked -and $exitCode -eq 0 -and ($Extension -or $AllExtensions) -and (Get-ApplyCheckEnabled -Disabled:$NoApplyCheck -Requested:$ApplyCheck)) {
        if ($AllExtensions) {
            foreach ($src in $extensionSources) {
                Write-Host "Checking extension '$($src.Name)'..."
                if ((Invoke-ApplyCheckReport $V8Path $connArgs $src.Name $extraArgs) -and ($StrictLog -or $ApplyCheck)) { $strictApplyFailed = $true }
            }
        } elseif ($Extension) {
            if ((Invoke-ApplyCheckReport $V8Path $connArgs $Extension $extraArgs) -and ($StrictLog -or $ApplyCheck)) { $strictApplyFailed = $true }
        }
        if ($strictApplyFailed) {
            Write-Host "[strict] applicability warnings were found; the exit code is 1" -ForegroundColor Yellow
            $exitCode = 1
        }
    }

    exit $exitCode

} finally {
    if ($tempDir -and (Test-Path -LiteralPath $tempDir)) {
        Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
