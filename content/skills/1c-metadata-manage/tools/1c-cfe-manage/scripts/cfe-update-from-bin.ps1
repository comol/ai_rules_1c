# cfe-update-from-bin v1.0 — Update (or import) 1C extension XML sources from a binary .cfe file
# Local tool of ai_rules_1c (1c-metadata-manage / 1c-cfe-manage); clean-room implementation.
# Uses an isolated temporary file infobase via sibling 1c-db-ops scripts + tools/_common/WindowsFs.ps1.
<#
.SYNOPSIS
    Обновление (или первичный импорт) XML-исходников расширения 1С из бинарного файла .cfe

.DESCRIPTION
    Распаковывает бинарный файл расширения `.cfe` в XML-исходники формата Конфигуратора через
    изолированную временную файловую ИБ (без какого-либо обращения к рабочей или тестовой ИБ)
    и безопасно синхронизирует каталог исходников расширения:
      1. Создаёт временную пустую файловую ИБ в %TEMP% через `db-create.ps1`.
      2. Загружает `.cfe` в расширение временной ИБ через `db-load-cf.ps1 -NoApplyCheck`.
      3. Выгружает XML во временный staging-каталог через `db-dump-xml.ps1 -Mode Full`.
      4. Проверяет дескриптор (`ObjectBelonging=Adopted`, `ConfigurationExtensionPurpose`) и
         идентичность расширения (имя и корневой UUID `Configuration.xml` против существующего каталога).
      5. Считает точный diff (Added / Modified / Removed / Unchanged), при `-DryRun` печатает план
         без записи; при применении обновляет только изменившиеся файлы, удаляет устаревшие 1С-файлы
         метаданных (не трогая `.git/`, `.gitignore`, `README.md` и прочие пользовательские файлы),
         и откатывает каталог при сбое записи/блокировки (с диагностикой процесса через `WindowsFs.ps1`).
      6. При формате `Hierarchical` (если не указан `-NoValidate`) запускает `cfe-validate.ps1`.

.PARAMETER InputFile
    Путь к бинарному файлу расширения (.cfe) (обязателен; алиас -CfeFile)

.PARAMETER ExtensionPath
    Каталог XML-исходников расширения: существующий для обновления или новый/пустой для импорта (обязателен; алиас -OutputDir)

.PARAMETER V8Path
    Путь к каталогу установки платформы, bin, 1cv8.exe или ibcmd.exe (по умолчанию из .dev.env / автодетект)

.PARAMETER Extension
    Ожидаемое имя расширения (если указано и не совпадает с `<Name>` внутри `.cfe`, операция отклоняется без `-Force`)

.PARAMETER ConfigPath
    Каталог XML-исходников базовой конфигурации для проверки `cfe-validate.ps1` (по умолчанию из .dev.env EXPORT_PATH)

.PARAMETER Format
    Формат выгрузки: Hierarchical (по умолчанию) или Plain

.PARAMETER DryRun
    Распаковать `.cfe` во временный каталог, проверить идентичность и показать план изменений (Added/Modified/Removed) без изменения `-ExtensionPath`

.PARAMETER Force
    Разрешить обновление при несовпадении `<Name>` или корневого `uuid` расширения (перезапись основной конфигурации по-прежнему запрещена)

.PARAMETER NoValidate
    Пропустить постпроверку через `cfe-validate.ps1`

.PARAMETER AdditionalV8Arguments
    Дополнительные аргументы запуска 1cv8.exe (передаются во временные операции `db-*`)

.PARAMETER AdditionalIbcmdArguments
    Дополнительные аргументы запуска ibcmd (передаются во временные операции `db-*`)

.PARAMETER Json
    Вывести структурированный отчёт операции в формате JSON в stdout

.EXAMPLE
    .\cfe-update-from-bin.ps1 -InputFile "release\МоёРасширение.cfe" -ExtensionPath "src\cfe\МоёРасширение" -DryRun

.EXAMPLE
    .\cfe-update-from-bin.ps1 -InputFile "release\МоёРасширение.cfe" -ExtensionPath "src\cfe\МоёРасширение" -ConfigPath "src\cf"
#>

[CmdletBinding(PositionalBinding=$false)]
param(
    [Parameter(Mandatory=$true)]
    [Alias('CfeFile')]
    [string]$InputFile,

    [Parameter(Mandatory=$true)]
    [Alias('OutputDir')]
    [string]$ExtensionPath,

    [Parameter(Mandatory=$false)]
    [string]$V8Path,

    [Parameter(Mandatory=$false)]
    [string]$Extension,

    [Parameter(Mandatory=$false)]
    [string]$ConfigPath,

    [Parameter(Mandatory=$false)]
    [ValidateSet("Hierarchical", "Plain")]
    [string]$Format = "Hierarchical",

    [Parameter(Mandatory=$false)]
    [switch]$DryRun,

    [Parameter(Mandatory=$false)]
    [switch]$Force,

    [Parameter(Mandatory=$false)]
    [switch]$NoValidate,

    [Parameter(Mandatory=$false)]
    [string[]]$AdditionalV8Arguments = @(),

    [Parameter(Mandatory=$false)]
    [string[]]$AdditionalIbcmdArguments = @(),

    [Parameter(Mandatory=$false)]
    [switch]$Json
)

trap {
    Write-Host "Error: $($_.Exception.Message) ($($_.InvocationInfo.ScriptName):$($_.InvocationInfo.ScriptLineNumber))" -ForegroundColor Red
    exit 1
}

$ErrorActionPreference = 'Stop'
$OutputEncoding = [System.Text.Encoding]::UTF8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

# --- Helpers (local names to avoid colliding with vendored-drift.ps1 families) ---

function ConvertTo-CfeBinCleanPath {
    param([string]$Value, [string]$ParamName)
    if ($null -eq $Value) { return '' }
    $v = $Value.Trim()
    if ($v.Length -ge 2 -and $v[0] -eq $v[-1] -and ($v[0] -eq '"' -or $v[0] -eq "'")) {
        $v = $v.Substring(1, $v.Length - 2).Trim()
    }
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

function Resolve-CfeBinAbsPath {
    param([string]$Path, [string]$BaseDir)
    if (-not $Path) { return '' }
    if ($Path -notmatch '^([A-Za-z]:[\\/]|[\\/]{2})') {
        $base = if ($BaseDir) { $BaseDir } else { (Get-Location).ProviderPath }
        $joined = if ($Path -match '^[\\/]') {
            [System.IO.Path]::GetPathRoot($base).TrimEnd('\', '/') + $Path
        } else {
            [System.IO.Path]::Combine($base, $Path)
        }
        $Path = [System.IO.Path]::GetFullPath($joined)
    } else {
        $Path = [System.IO.Path]::GetFullPath($Path)
    }
    while ($Path.Length -gt 3 -and ($Path[-1] -eq '\' -or $Path[-1] -eq '/')) { $Path = $Path.Substring(0, $Path.Length - 1) }
    return $Path
}

function Assert-CfeBinNoReparsePoint {
    param([string]$Path)
    $cursor = $Path
    while ($cursor) {
        if (Test-Path -LiteralPath $cursor) {
            $item = Get-Item -LiteralPath $cursor -Force -ErrorAction SilentlyContinue
            if ($item -and ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) {
                Write-Host "Error: target path crosses a symlink or junction: $cursor" -ForegroundColor Red
                exit 1
            }
        }
        $parent = [System.IO.Path]::GetDirectoryName($cursor)
        if (-not $parent -or $parent -eq $cursor) { break }
        $cursor = $parent
    }
}

function Format-CfeBinCrtArg {
    param([string]$Arg)
    if ($Arg -eq '') { return '""' }
    if ($Arg -notmatch '[\s"]') { return $Arg }
    $esc = [regex]::Replace($Arg, '(\\*)"', '$1$1\"')
    $esc = [regex]::Replace($esc, '(\\+)$', '$1$1')
    return '"' + $esc + '"'
}

function Get-CfeBinPowerShellHost {
    if ($PSVersionTable.PSEdition -eq 'Core') {
        $pwsh = (Get-Process -Id $PID).Path
        if ($pwsh -and (Test-Path -LiteralPath $pwsh -PathType Leaf)) { return $pwsh }
        return 'pwsh'
    }
    $ps51 = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    if (Test-Path -LiteralPath $ps51 -PathType Leaf) { return $ps51 }
    return 'powershell.exe'
}

function Invoke-CfeBinChildScript {
    param(
        [string]$ScriptPath,
        [string[]]$ScriptArgs,
        [string]$WorkingDirectory
    )
    $hostExe = Get-CfeBinPowerShellHost
    $fullArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $ScriptPath) + @($ScriptArgs)
    $argLine = ($fullArgs | ForEach-Object { Format-CfeBinCrtArg $_ }) -join ' '

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $hostExe
    $psi.Arguments = $argLine
    $psi.WorkingDirectory = $WorkingDirectory
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8

    $proc = [System.Diagnostics.Process]::Start($psi)
    $proc.StandardInput.Close()
    $outTask = $proc.StandardOutput.ReadToEndAsync()
    $errTask = $proc.StandardError.ReadToEndAsync()
    $proc.WaitForExit()
    [void][System.Threading.Tasks.Task]::WaitAll(@($outTask, $errTask))

    return [pscustomobject]@{
        ExitCode = $proc.ExitCode
        StdOut   = [string]$outTask.Result
        StdErr   = [string]$errTask.Result
    }
}

function Read-CfeBinDescriptor {
    param([string]$Dir)
    $cfgFile = Join-Path $Dir 'Configuration.xml'
    if (-not (Test-Path -LiteralPath $cfgFile -PathType Leaf)) {
        return [pscustomobject]@{
            Exists = $false; ValidXml = $false; IsExtension = $false
            Name = ''; Uuid = ''; Purpose = ''; Prefix = ''; Version = ''; FormatVersion = ''
        }
    }
    try {
        $xml = New-Object System.Xml.XmlDocument
        $xml.XmlResolver = $null
        $xml.Load($cfgFile)
    } catch {
        return [pscustomobject]@{
            Exists = $true; ValidXml = $false; IsExtension = $false
            Name = ''; Uuid = ''; Purpose = ''; Prefix = ''; Version = ''; FormatVersion = ''
        }
    }
    $ns = New-Object System.Xml.XmlNamespaceManager($xml.NameTable)
    $ns.AddNamespace('md', 'http://v8.1c.ru/8.3/MDClasses')
    $cfgNode = $xml.SelectSingleNode('/md:MetaDataObject/md:Configuration', $ns)
    if (-not $cfgNode) {
        return [pscustomobject]@{
            Exists = $true; ValidXml = $true; IsExtension = $false
            Name = ''; Uuid = ''; Purpose = ''; Prefix = ''; Version = ''; FormatVersion = ''
        }
    }
    $belonging = $cfgNode.SelectSingleNode('md:Properties/md:ObjectBelonging', $ns)
    $purpose   = $cfgNode.SelectSingleNode('md:Properties/md:ConfigurationExtensionPurpose', $ns)
    $nameNode  = $cfgNode.SelectSingleNode('md:Properties/md:Name', $ns)
    $prefixNode = $cfgNode.SelectSingleNode('md:Properties/md:NamePrefix', $ns)
    $verNode   = $cfgNode.SelectSingleNode('md:Properties/md:Version', $ns)
    $isExt = ($belonging -and $belonging.InnerText.Trim() -eq 'Adopted') -and ($null -ne $purpose)
    return [pscustomobject]@{
        Exists        = $true
        ValidXml      = $true
        IsExtension   = [bool]$isExt
        Name          = if ($nameNode) { $nameNode.InnerText.Trim() } else { '' }
        Uuid          = [string]$cfgNode.GetAttribute('uuid')
        Purpose       = if ($purpose) { $purpose.InnerText.Trim() } else { '' }
        Prefix        = if ($prefixNode) { $prefixNode.InnerText.Trim() } else { '' }
        Version       = if ($verNode) { $verNode.InnerText.Trim() } else { '' }
        FormatVersion = [string]$xml.DocumentElement.GetAttribute('version')
    }
}

function Get-CfeBinFileSha256 {
    param(
        [string]$FilePath,
        [int[]]$RetryDelaysMs = @(100, 200, 400, 800, 1000)
    )
    $attempt = 0
    while ($true) {
        $attempt++
        $sha = [System.Security.Cryptography.SHA256]::Create()
        try {
            $fs = [System.IO.File]::Open($FilePath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
            try {
                return ([System.BitConverter]::ToString($sha.ComputeHash($fs))).Replace('-', '').ToLowerInvariant()
            } finally {
                $fs.Dispose()
            }
        } catch {
            $ex = $_.Exception
            if ($hasWinFs) {
                $lockInfo = Test-1CWinLockException $ex
                if ($lockInfo.IsLock -and $attempt -le $RetryDelaysMs.Count) {
                    Start-Sleep -Milliseconds $RetryDelaysMs[$attempt - 1]
                    continue
                }
                if ($lockInfo.IsLock) {
                    $holders = @(Get-1CPathLockHolders -Path $FilePath)
                    $msg = Format-1CFsLockError -Operation 'чтение файла для сравнения SHA-256' -SourcePath $FilePath -DestinationPath '' -Exception $ex -Attempts $attempt -Holders $holders
                    throw [System.IO.IOException]::new($msg, (Get-1CRootException $ex))
                }
            }
            throw
        } finally {
            $sha.Dispose()
        }
    }
}

function Get-CfeBinRelativeFiles {
    param([string]$RootDir)
    $map = [ordered]@{}
    if (-not (Test-Path -LiteralPath $RootDir -PathType Container)) { return $map }
    $base = [System.IO.Path]::GetFullPath($RootDir).TrimEnd('\', '/')
    $baseLen = $base.Length + 1
    $all = [System.IO.Directory]::EnumerateFiles($base, '*', [System.IO.SearchOption]::AllDirectories) | Sort-Object
    foreach ($f in $all) {
        $rel = $f.Substring($baseLen) -replace '\\', '/'
        $map[$rel] = $f
    }
    return $map
}

# Known 1C Configurator hierarchical metadata top-level directories (owned by a CFE dump).
$script:CfeMetadataTopDirs = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($d in @(
    'Ext', 'Languages', 'Subsystems', 'StyleItems', 'Styles', 'CommonPictures',
    'SessionParameters', 'Roles', 'CommonTemplates', 'FilterCriteria', 'CommonModules',
    'CommonAttributes', 'ExchangePlans', 'XDTOPackages', 'WebServices', 'HTTPServices',
    'WSReferences', 'IntegrationServices', 'EventSubscriptions', 'ScheduledJobs', 'Bots',
    'FunctionalOptions', 'FunctionalOptionsParameters', 'DefinedTypes', 'SettingsStorages',
    'CommonForms', 'CommonCommands', 'CommandGroups', 'Constants', 'Catalogs', 'Documents',
    'DocumentNumerators', 'Sequences', 'DocumentJournals', 'Enums', 'Reports', 'DataProcessors',
    'ChartsOfCharacteristicTypes', 'ChartsOfAccounts', 'ChartsOfCalculationTypes',
    'InformationRegisters', 'AccumulationRegisters', 'AccountingRegisters', 'CalculationRegisters',
    'BusinessProcesses', 'Tasks', 'ExternalDataSources', 'PaletteColors', 'Interfaces'
)) {
    [void]$script:CfeMetadataTopDirs.Add($d)
}

# Known 1C Configurator Plain-format root file prefixes (<MetadataKind>.<Name>.* and Configuration.<Part>.*).
$script:CfePlainMetadataPrefixes = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
foreach ($p in @(
    'Configuration', 'Language', 'Subsystem', 'StyleItem', 'Style', 'CommonPicture',
    'SessionParameter', 'Role', 'CommonTemplate', 'FilterCriterion', 'CommonModule',
    'CommonAttribute', 'ExchangePlan', 'XDTOPackage', 'WebService', 'HTTPService',
    'WSReference', 'IntegrationService', 'EventSubscription', 'ScheduledJob', 'Bot',
    'FunctionalOption', 'FunctionalOptionsParameter', 'DefinedType', 'SettingsStorage',
    'CommonForm', 'CommonCommand', 'CommandGroup', 'Constant', 'Catalog', 'Document',
    'DocumentNumerator', 'Sequence', 'DocumentJournal', 'Enum', 'Report', 'DataProcessor',
    'ChartOfCharacteristicTypes', 'ChartOfAccounts', 'ChartOfCalculationTypes',
    'InformationRegister', 'AccumulationRegister', 'AccountingRegister', 'CalculationRegister',
    'BusinessProcess', 'Task', 'ExternalDataSource', 'PaletteColor', 'Interface'
)) {
    [void]$script:CfePlainMetadataPrefixes.Add($p)
}

function Test-CfeBinManagedRelPath {
    param(
        [string]$RelPath,
        [string]$DumpFormat,
        [System.Collections.Generic.HashSet[string]]$StagedTopDirs
    )
    $parts = $RelPath.Split('/')
    $first = $parts[0]
    # Never delete dot-files/dot-directories (.git, .gitignore, .vscode, ...) or docs at root.
    if ($first.StartsWith('.')) { return $false }
    if ($parts.Count -eq 1) {
        if ($first -in @('Configuration.xml', 'ConfigDumpInfo.xml')) { return $true }
        if ($DumpFormat -eq 'Plain') {
            # In 1C Plain format every metadata file is <MetadataKind>.<Name>[.<Sub>...].<ext>
            # (or Configuration.<Sub>.<ext>) with at least 3 dot-separated segments, so user files
            # like notes.txt, report.html or custom.xml at root are never treated as managed dump files.
            $segs = $first.Split('.')
            if ($segs.Count -ge 3 -and
                $script:CfePlainMetadataPrefixes.Contains($segs[0]) -and
                $segs[-1] -match '^(?i)(xml|bsl|txt|bin|mxl|html|png|jpg|jpeg|gif|ico|bmp|svg|xsd)$') {
                return $true
            }
        }
        return $false
    }
    if ($DumpFormat -eq 'Plain') {
        return [bool]($StagedTopDirs -and $StagedTopDirs.Contains($first))
    }
    if ($script:CfeMetadataTopDirs.Contains($first)) { return $true }
    if ($StagedTopDirs -and $StagedTopDirs.Contains($first)) { return $true }
    return $false
}

function Remove-CfeBinEmptyManagedDirs {
    param(
        [string]$RootDir,
        [string]$DumpFormat,
        [System.Collections.Generic.HashSet[string]]$StagedTopDirs
    )
    if (-not (Test-Path -LiteralPath $RootDir -PathType Container)) { return }
    $topDirs = Get-ChildItem -LiteralPath $RootDir -Directory -Force -ErrorAction SilentlyContinue
    foreach ($top in @($topDirs)) {
        if ($top.Name.StartsWith('.')) { continue }
        $isManagedTop = if ($DumpFormat -eq 'Plain') {
            [bool]($StagedTopDirs -and $StagedTopDirs.Contains($top.Name))
        } else {
            $script:CfeMetadataTopDirs.Contains($top.Name) -or ($StagedTopDirs -and $StagedTopDirs.Contains($top.Name))
        }
        if (-not $isManagedTop) {
            continue
        }
        $subDirs = @(Get-ChildItem -LiteralPath $top.FullName -Directory -Recurse -Force -ErrorAction SilentlyContinue |
            Sort-Object { $_.FullName.Length } -Descending)
        foreach ($sd in $subDirs) {
            $hasAny = [bool](Get-ChildItem -LiteralPath $sd.FullName -Force -ErrorAction SilentlyContinue | Select-Object -First 1)
            if (-not $hasAny) {
                Remove-Item -LiteralPath $sd.FullName -Force -ErrorAction SilentlyContinue
            }
        }
        $topHasAny = [bool](Get-ChildItem -LiteralPath $top.FullName -Force -ErrorAction SilentlyContinue | Select-Object -First 1)
        if (-not $topHasAny) {
            Remove-Item -LiteralPath $top.FullName -Force -ErrorAction SilentlyContinue
        }
    }
}

# --- Resolve paths & sibling scripts ---

$cwd = (Get-Location).ProviderPath
$InputFile     = Resolve-CfeBinAbsPath (ConvertTo-CfeBinCleanPath $InputFile '-InputFile') $cwd
$ExtensionPath = Resolve-CfeBinAbsPath (ConvertTo-CfeBinCleanPath $ExtensionPath '-ExtensionPath') $cwd
$V8Path        = ConvertTo-CfeBinCleanPath $V8Path '-V8Path'
if ($V8Path) { $V8Path = Resolve-CfeBinAbsPath $V8Path $cwd }
$ConfigPath    = ConvertTo-CfeBinCleanPath $ConfigPath '-ConfigPath'
if ($ConfigPath) { $ConfigPath = Resolve-CfeBinAbsPath $ConfigPath $cwd }

if ($PSBoundParameters.ContainsKey('Extension') -and [string]::IsNullOrWhiteSpace($Extension)) {
    Write-Host "Error: -Extension must not be empty" -ForegroundColor Red
    exit 1
}
if ($Extension) {
    $Extension = $Extension.Trim()
    if ($Extension.Contains('"')) {
        Write-Host "Error: -Extension contains a quote character: $Extension" -ForegroundColor Red
        exit 1
    }
}

if (-not (Test-Path -LiteralPath $InputFile -PathType Leaf)) {
    Write-Host "Error: binary .cfe file not found: $InputFile" -ForegroundColor Red
    exit 1
}
$inputInfo = Get-Item -LiteralPath $InputFile
if ($inputInfo.Length -le 0) {
    Write-Host "Error: binary .cfe file is empty (0 bytes): $InputFile" -ForegroundColor Red
    exit 1
}
if (-not $Json -and ($inputInfo.Extension -notmatch '^(?i)\.cfe$')) {
    Write-Host "[WARN] Input file does not have .cfe extension: $InputFile" -ForegroundColor Yellow
}

$fsRoot = [System.IO.Path]::GetPathRoot($ExtensionPath).TrimEnd('\', '/')
if ($ExtensionPath.TrimEnd('\', '/').Equals($fsRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
    Write-Host "Error: -ExtensionPath cannot be a drive root: $ExtensionPath" -ForegroundColor Red
    exit 1
}
if (Test-Path -LiteralPath $ExtensionPath -PathType Leaf) {
    Write-Host "Error: -ExtensionPath points to a file, expected a directory: $ExtensionPath" -ForegroundColor Red
    exit 1
}
Assert-CfeBinNoReparsePoint $ExtensionPath

$dbOpsDir   = Join-Path $PSScriptRoot '..\..\1c-db-ops\scripts'
$dbCreate   = Resolve-CfeBinAbsPath (Join-Path $dbOpsDir 'db-create.ps1') $PSScriptRoot
$dbLoadCf   = Resolve-CfeBinAbsPath (Join-Path $dbOpsDir 'db-load-cf.ps1') $PSScriptRoot
$dbDumpXml  = Resolve-CfeBinAbsPath (Join-Path $dbOpsDir 'db-dump-xml.ps1') $PSScriptRoot
$cfeValPath = Join-Path $PSScriptRoot 'cfe-validate.ps1'

foreach ($req in @($dbCreate, $dbLoadCf, $dbDumpXml)) {
    if (-not (Test-Path -LiteralPath $req -PathType Leaf)) {
        Write-Host "Error: required sibling script not found: $req" -ForegroundColor Red
        exit 1
    }
}

$winFsPath = Join-Path $PSScriptRoot '..\..\_common\WindowsFs.ps1'
$hasWinFs = Test-Path -LiteralPath $winFsPath -PathType Leaf
if ($hasWinFs) { . $winFsPath }

# --- Inspect existing target directory BEFORE running the platform ---

$existing = Read-CfeBinDescriptor $ExtensionPath
$isUpdate = $existing.Exists
if ($isUpdate) {
    if (-not $existing.ValidXml) {
        Write-Host "Error: existing Configuration.xml in $ExtensionPath is not valid XML; fix or remove it before updating" -ForegroundColor Red
        exit 1
    }
    if (-not $existing.IsExtension) {
        Write-Host "Error: $ExtensionPath contains a main configuration (not a CFE extension: ObjectBelonging!=Adopted or no ConfigurationExtensionPurpose). Refusing to overwrite main configuration sources with a .cfe binary." -ForegroundColor Red
        exit 1
    }
}

# Temp slot name used inside the throwaway infobase (1cv8 writes the real internal <Name> from .cfe into XML).
$slotName = if ($Extension) { $Extension } elseif ($existing.Name) { $existing.Name } else { 'TempCfeImport' }

# Auto-resolve ConfigPath for post-validation from .dev.env EXPORT_PATH when omitted.
if (-not $ConfigPath) {
    $devEnvHelper = Join-Path $PSScriptRoot '..\..\_common\DevEnv.ps1'
    if (Test-Path -LiteralPath $devEnvHelper -PathType Leaf) {
        . $devEnvHelper
        $devFile = Find-1CDevEnvFile $cwd
        if ($devFile) {
            $expVal = Get-1CDevEnvValue 'EXPORT_PATH'
            $devRoot = Split-Path -Path $devFile -Parent
            $cand = if ($expVal) { Resolve-CfeBinAbsPath $expVal $devRoot } else { $devRoot }
            if ($cand -and -not $cand.Equals($ExtensionPath, [System.StringComparison]::OrdinalIgnoreCase)) {
                $candDesc = Read-CfeBinDescriptor $cand
                if ($candDesc.Exists -and $candDesc.ValidXml -and -not $candDesc.IsExtension) {
                    $ConfigPath = $cand
                }
            }
        }
    }
}

# --- Stage .cfe -> XML via an isolated temporary file infobase in %TEMP% ---

$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("cfe_from_bin_" + [guid]::NewGuid().ToString('N').Substring(0, 8))
$tempIb   = Join-Path $tempRoot 'ib'
$stageDir = Join-Path $tempRoot 'xml'
$backupDir = Join-Path $tempRoot 'backup'
[void][System.IO.Directory]::CreateDirectory($tempRoot)
[void][System.IO.Directory]::CreateDirectory($stageDir)

$commonPlatformArgs = @()
if ($V8Path) { $commonPlatformArgs += @('-V8Path', $V8Path) }
if ($AdditionalV8Arguments.Count -gt 0)    { $commonPlatformArgs += @('-AdditionalV8Arguments', ($AdditionalV8Arguments -join ',')) }
if ($AdditionalIbcmdArguments.Count -gt 0) { $commonPlatformArgs += @('-AdditionalIbcmdArguments', ($AdditionalIbcmdArguments -join ',')) }

try {
    if (-not $Json) {
        Write-Host "Extracting .cfe binary via isolated temporary infobase..." -ForegroundColor Cyan
    }

    # Step 1: Create empty temp file infobase
    $rCreate = Invoke-CfeBinChildScript -ScriptPath $dbCreate -ScriptArgs (@('-InfoBasePath', $tempIb) + $commonPlatformArgs) -WorkingDirectory $cwd
    if ($rCreate.ExitCode -ne 0) {
        Write-Host "Error: failed to create temporary infobase (db-create exit $($rCreate.ExitCode))" -ForegroundColor Red
        if ($rCreate.StdOut) { Write-Host $rCreate.StdOut.TrimEnd() }
        if ($rCreate.StdErr) { Write-Host $rCreate.StdErr.TrimEnd() -ForegroundColor Yellow }
        exit 1
    }

    # Step 2: Load .cfe into temp infobase extension slot (no apply check - temp IB has no base configuration)
    $loadArgs = @('-InfoBasePath', $tempIb, '-InputFile', $InputFile, '-Extension', $slotName, '-NoApplyCheck') + $commonPlatformArgs
    $rLoad = Invoke-CfeBinChildScript -ScriptPath $dbLoadCf -ScriptArgs $loadArgs -WorkingDirectory $cwd
    if ($rLoad.ExitCode -ne 0) {
        Write-Host "Error: failed to load .cfe binary into temporary infobase (db-load-cf exit $($rLoad.ExitCode))" -ForegroundColor Red
        if ($rLoad.StdOut) { Write-Host $rLoad.StdOut.TrimEnd() }
        if ($rLoad.StdErr) { Write-Host $rLoad.StdErr.TrimEnd() -ForegroundColor Yellow }
        exit 1
    }

    # Step 3: Dump extension from temp infobase into staging XML directory
    $dumpArgs = @('-InfoBasePath', $tempIb, '-ConfigDir', $stageDir, '-Mode', 'Full', '-Extension', $slotName, '-Format', $Format) + $commonPlatformArgs
    $rDump = Invoke-CfeBinChildScript -ScriptPath $dbDumpXml -ScriptArgs $dumpArgs -WorkingDirectory $cwd
    if ($rDump.ExitCode -ne 0) {
        Write-Host "Error: failed to dump extension XML from temporary infobase (db-dump-xml exit $($rDump.ExitCode))" -ForegroundColor Red
        if ($rDump.StdOut) { Write-Host $rDump.StdOut.TrimEnd() }
        if ($rDump.StdErr) { Write-Host $rDump.StdErr.TrimEnd() -ForegroundColor Yellow }
        exit 1
    }

    # --- Step 4: Verify staged XML descriptor and extension identity ---

    $staged = Read-CfeBinDescriptor $stageDir
    if (-not $staged.Exists -or -not $staged.ValidXml) {
        Write-Host "Error: staged dump from .cfe did not produce a valid Configuration.xml" -ForegroundColor Red
        exit 1
    }
    if (-not $staged.IsExtension) {
        Write-Host "Error: binary file '$InputFile' unpacked as a main configuration (not a CFE extension). Refusing to apply." -ForegroundColor Red
        exit 1
    }

    $identityWarnings = @()

    if ($Extension -and $staged.Name -and -not $staged.Name.Equals($Extension, [System.StringComparison]::OrdinalIgnoreCase)) {
        $msg = "Binary .cfe declares extension name '$($staged.Name)', which does not match requested -Extension '$Extension'."
        if (-not $Force) {
            Write-Host "Error: $msg Pass -Force to override." -ForegroundColor Red
            exit 1
        }
        $identityWarnings += $msg
    }

    if ($isUpdate) {
        if ($existing.Name -and $staged.Name -and -not $existing.Name.Equals($staged.Name, [System.StringComparison]::OrdinalIgnoreCase)) {
            $msg = "Target directory holds extension '$($existing.Name)', while .cfe contains '$($staged.Name)'."
            if (-not $Force) {
                Write-Host "Error: $msg Refusing to replace a different extension without -Force." -ForegroundColor Red
                exit 1
            }
            $identityWarnings += $msg
        }
        if ($existing.Uuid -and $staged.Uuid -and -not $existing.Uuid.Equals($staged.Uuid, [System.StringComparison]::OrdinalIgnoreCase)) {
            $msg = "Extension root UUID changed: $($existing.Uuid) -> $($staged.Uuid) (possible different/recreated extension)."
            if (-not $Force) {
                Write-Host "Error: $msg Investigate before replacing extension identity, or pass -Force if replacement is intentional." -ForegroundColor Red
                exit 1
            }
            $identityWarnings += $msg
        }
    }

    # --- Step 5: Compute exact file-level diff ---

    $stagedFiles = Get-CfeBinRelativeFiles $stageDir
    $targetFiles = Get-CfeBinRelativeFiles $ExtensionPath

    $stagedTopDirs = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($rel in $stagedFiles.Keys) {
        $idx = $rel.IndexOf('/')
        if ($idx -gt 0) { [void]$stagedTopDirs.Add($rel.Substring(0, $idx)) }
    }

    $added     = New-Object 'System.Collections.Generic.List[string]'
    $modified  = New-Object 'System.Collections.Generic.List[string]'
    $unchanged = New-Object 'System.Collections.Generic.List[string]'
    $removed   = New-Object 'System.Collections.Generic.List[string]'
    $preserved = New-Object 'System.Collections.Generic.List[string]'

    foreach ($rel in $stagedFiles.Keys) {
        if (-not $targetFiles.Contains($rel)) {
            [void]$added.Add($rel)
        } else {
            $hNew = Get-CfeBinFileSha256 $stagedFiles[$rel]
            $hOld = Get-CfeBinFileSha256 $targetFiles[$rel]
            if ($hNew -eq $hOld) {
                [void]$unchanged.Add($rel)
            } else {
                [void]$modified.Add($rel)
            }
        }
    }

    foreach ($rel in $targetFiles.Keys) {
        if ($stagedFiles.Contains($rel)) { continue }
        if (Test-CfeBinManagedRelPath -RelPath $rel -DumpFormat $Format -StagedTopDirs $stagedTopDirs) {
            [void]$removed.Add($rel)
        } else {
            [void]$preserved.Add($rel)
        }
    }

    $modeLabel = if ($isUpdate) { 'update' } else { 'import' }

    if ($DryRun) {
        $dryReport = [ordered]@{
            status            = 'dry-run'
            mode              = $modeLabel
            inputFile         = $InputFile
            extensionPath     = $ExtensionPath
            extensionName     = $staged.Name
            extensionUuid     = $staged.Uuid
            purpose           = $staged.Purpose
            namePrefix        = $staged.Prefix
            version           = $staged.Version
            formatVersion     = $staged.FormatVersion
            previousName      = if ($isUpdate) { $existing.Name } else { $null }
            previousUuid      = if ($isUpdate) { $existing.Uuid } else { $null }
            warnings          = @($identityWarnings)
            added             = @($added)
            modified          = @($modified)
            removed           = @($removed)
            unchangedCount    = $unchanged.Count
            preservedCount    = $preserved.Count
            validationStatus  = 'skipped (dry-run)'
        }
        if ($Json) {
            Write-Output ($dryReport | ConvertTo-Json -Depth 6)
        } else {
            foreach ($w in $identityWarnings) { Write-Host "[WARN] $w" -ForegroundColor Yellow }
            Write-Host "[DRY-RUN] CFE $modeLabel plan for '$($staged.Name)' (uuid=$($staged.Uuid), format=$($staged.FormatVersion))" -ForegroundColor Cyan
            Write-Host "  Source .cfe: $InputFile"
            Write-Host "  Target dir:  $ExtensionPath"
            Write-Host "  Summary:     +$($added.Count) added, ~$($modified.Count) modified, -$($removed.Count) removed, =$($unchanged.Count) unchanged ($($preserved.Count) non-1C files preserved)"
            foreach ($f in ($added | Select-Object -First 30))    { Write-Host "    + $f" -ForegroundColor Green }
            foreach ($f in ($modified | Select-Object -First 30)) { Write-Host "    ~ $f" -ForegroundColor Yellow }
            foreach ($f in ($removed | Select-Object -First 30))  { Write-Host "    - $f" -ForegroundColor Red }
        }
        exit 0
    }

    # --- Step 6: Transactional sync with rollback on failure ---

    $targetExisted = Test-Path -LiteralPath $ExtensionPath -PathType Container
    [void][System.IO.Directory]::CreateDirectory($ExtensionPath)
    [void][System.IO.Directory]::CreateDirectory($backupDir)

    $backedUp = New-Object 'System.Collections.Generic.List[string]'
    $createdNow = New-Object 'System.Collections.Generic.List[string]'

    try {
        # Back up files that will be modified or removed
        foreach ($rel in (@($modified) + @($removed))) {
            $src = Join-Path $ExtensionPath ($rel -replace '/', '\')
            $bak = Join-Path $backupDir ($rel -replace '/', '\')
            [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($bak))
            if ($hasWinFs) {
                Copy-1CFileWithLockDiag -Source $src -Destination $bak -Overwrite $true
            } else {
                [System.IO.File]::Copy($src, $bak, $true)
            }
            [void]$backedUp.Add($rel)
        }

        # Write added and modified files
        foreach ($rel in $added) {
            $src = $stagedFiles[$rel]
            $dst = Join-Path $ExtensionPath ($rel -replace '/', '\')
            [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($dst))
            if ($hasWinFs) {
                Copy-1CFileWithLockDiag -Source $src -Destination $dst -Overwrite $true
            } else {
                [System.IO.File]::Copy($src, $dst, $true)
            }
            [void]$createdNow.Add($rel)
        }
        foreach ($rel in $modified) {
            $src = $stagedFiles[$rel]
            $dst = Join-Path $ExtensionPath ($rel -replace '/', '\')
            [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($dst))
            if ($hasWinFs) {
                Copy-1CFileWithLockDiag -Source $src -Destination $dst -Overwrite $true
            } else {
                [System.IO.File]::Copy($src, $dst, $true)
            }
        }

        # Remove stale 1C dump files and prune empty managed directories
        foreach ($rel in $removed) {
            $dst = Join-Path $ExtensionPath ($rel -replace '/', '\')
            if (Test-Path -LiteralPath $dst -PathType Leaf) {
                if ($hasWinFs) {
                    Remove-1CPathWithLockDiag -Path $dst -Operation 'удаление устаревшего файла исходников расширения'
                } else {
                    Remove-Item -LiteralPath $dst -Force
                }
            }
        }
        Remove-CfeBinEmptyManagedDirs -RootDir $ExtensionPath -DumpFormat $Format -StagedTopDirs $stagedTopDirs
    } catch {
        $applyErr = $_.Exception.Message
        # Best-effort rollback of partial target writes
        foreach ($rel in $createdNow) {
            $dst = Join-Path $ExtensionPath ($rel -replace '/', '\')
            try { if (Test-Path -LiteralPath $dst -PathType Leaf) { Remove-Item -LiteralPath $dst -Force -ErrorAction SilentlyContinue } } catch {}
        }
        foreach ($rel in $backedUp) {
            $bak = Join-Path $backupDir ($rel -replace '/', '\')
            $dst = Join-Path $ExtensionPath ($rel -replace '/', '\')
            try {
                if (Test-Path -LiteralPath $bak -PathType Leaf) {
                    [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($dst))
                    [System.IO.File]::Copy($bak, $dst, $true)
                }
            } catch {}
        }
        Remove-CfeBinEmptyManagedDirs -RootDir $ExtensionPath -DumpFormat $Format -StagedTopDirs $stagedTopDirs
        Write-Host "Error: failed while syncing extension sources (rolled back): $applyErr" -ForegroundColor Red
        exit 1
    }

    # --- Step 7: Optional post-update validation via sibling cfe-validate.ps1 ---

    $validationStatus = 'skipped'
    $validationOutput = ''
    if (-not $NoValidate -and $Format -eq 'Hierarchical' -and (Test-Path -LiteralPath $cfeValPath -PathType Leaf)) {
        $valArgs = @('-ExtensionPath', $ExtensionPath)
        if ($ConfigPath) { $valArgs += @('-ConfigPath', $ConfigPath) }
        $rVal = Invoke-CfeBinChildScript -ScriptPath $cfeValPath -ScriptArgs $valArgs -WorkingDirectory $cwd
        $validationOutput = ($rVal.StdOut + "`n" + $rVal.StdErr).Trim()
        if ($rVal.ExitCode -eq 0) {
            $validationStatus = 'passed'
        } else {
            $validationStatus = "warnings/errors (exit $($rVal.ExitCode))"
        }
    }

    $report = [ordered]@{
        status           = 'ok'
        mode             = $modeLabel
        inputFile        = $InputFile
        extensionPath    = $ExtensionPath
        extensionName    = $staged.Name
        extensionUuid    = $staged.Uuid
        purpose          = $staged.Purpose
        namePrefix       = $staged.Prefix
        version          = $staged.Version
        formatVersion    = $staged.FormatVersion
        previousName     = if ($isUpdate) { $existing.Name } else { $null }
        previousUuid     = if ($isUpdate) { $existing.Uuid } else { $null }
        warnings         = @($identityWarnings)
        added            = @($added)
        modified         = @($modified)
        removed          = @($removed)
        unchangedCount   = $unchanged.Count
        preservedCount   = $preserved.Count
        validationStatus = $validationStatus
    }

    if ($Json) {
        Write-Output ($report | ConvertTo-Json -Depth 6)
    } else {
        foreach ($w in $identityWarnings) { Write-Host "[WARN] $w" -ForegroundColor Yellow }
        Write-Host "[OK] Extension sources synchronized ($modeLabel): '$($staged.Name)' -> $ExtensionPath" -ForegroundColor Green
        Write-Host "     UUID: $($staged.Uuid) | Purpose: $($staged.Purpose) | Prefix: $($staged.Prefix) | Format: $($staged.FormatVersion)"
        Write-Host "     Changes: +$($added.Count) added, ~$($modified.Count) modified, -$($removed.Count) removed, =$($unchanged.Count) unchanged ($($preserved.Count) non-1C files preserved)"
        if ($validationStatus -eq 'passed') {
            Write-Host "     Validation (cfe-validate): OK" -ForegroundColor Green
        } elseif ($validationStatus -ne 'skipped') {
            Write-Host "     [WARN] Validation (cfe-validate): $validationStatus (sources were updated from .cfe)" -ForegroundColor Yellow
            if ($validationOutput) {
                $valLines = @($validationOutput -split "`r?`n" | Where-Object { $_ -match '\[ERROR\]|\[WARN\]|Summary|Итого' } | Select-Object -First 15)
                foreach ($vl in $valLines) { Write-Host "       $vl" -ForegroundColor Yellow }
            }
        }
    }
    exit 0
} finally {
    if ($tempRoot -and (Test-Path -LiteralPath $tempRoot)) {
        try {
            if ($hasWinFs) {
                Remove-1CPathWithLockDiag -Path $tempRoot -Recurse -Operation 'очистка временного каталога распаковки .cfe'
            } else {
                Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
            }
        } catch {
            Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}
