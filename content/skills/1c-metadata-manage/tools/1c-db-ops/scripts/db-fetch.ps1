# db-fetch v1.0 — Dump an isolated 1C infobase snapshot into .build/ without touching working sources
# Local tool of ai_rules_1c (1c-metadata-manage / 1c-db-ops); clean-room implementation.
# Delegates platform export to sibling db-dump-xml.ps1 and uses tools/_common/DevEnv.ps1 + WindowsFs.ps1.
<#
.SYNOPSIS
    Выгрузка изолированного снимка конфигурации ИБ в .build/ без изменения рабочей копии исходников

.DESCRIPTION
    Выгружает конфигурацию или расширение из ИБ 1С в изолированный каталог `.build/snapshots/...`,
    не затрагивая рабочий каталог исходников (EXPORT_PATH / EXTENSIONS_PATH) и Git-статус.
    Используется для безопасного сравнения состояния ИБ с исходниками и для AI-Merge (/merge1c).

    По умолчанию выполняется полная выгрузка во временный staging-каталог внутри `.build/` с
    атомарной заменой целевого каталога снимка (устаревшие файлы удалённых объектов не остаются).
    При `-Incremental` и наличии `ConfigDumpInfo.xml` в существующем снимке обновляет снимок
    инкрементально (`-Mode Changes`). Автоматически создаёт `.build/.gitignore` (`*`) и записывает
    метаданные снимка рядом с каталогом выгрузки (в `.build/snapshot-meta.json` и `<target>.meta.json`),
    не засоряя само дерево XML-выгрузки.

.PARAMETER V8Path
    Путь к каталогу установки платформы, bin, 1cv8.exe или ibcmd.exe (по умолчанию из .dev.env / автодетект)

.PARAMETER InfoBasePath
    Путь к файловой ИБ (если не заданы InfoBasePath и InfoBaseServer/InfoBaseRef — берётся из .dev.env)

.PARAMETER InfoBaseServer
    Сервер 1С (для клиент-серверной ИБ)

.PARAMETER InfoBaseRef
    Имя базы на сервере 1С

.PARAMETER UserName
    Имя пользователя ИБ

.PARAMETER Password
    Пароль пользователя ИБ

.PARAMETER UnlockCode
    Код разрешения начала сеансов (/UC) при установленной блокировке; по умолчанию читается из .dev.env (IB_UNLOCK_CODE) для выбранной ИБ

.PARAMETER ProjectRoot
    Корень проекта (по умолчанию — ближайший каталог с .dev.env, .v8-project.json или .git)

.PARAMETER BuildDir
    Корневой каталог для изолированных снимков (по умолчанию `<ProjectRoot>\.build`)

.PARAMETER SnapshotName
    Необязательное имя/метка снимка внутри `.build/snapshots/<SnapshotName>/...`

.PARAMETER Extension
    Имя расширения для выгрузки снимка (не подставляется автоматически из .dev.env EXTENSION_NAME)

.PARAMETER AllExtensions
    Выгрузить снимок всех расширений ИБ

.PARAMETER Objects
    Список объектов метаданных через запятую для частичного снимка

.PARAMETER ObjectsFile
    UTF-8 файл со списком объектов метаданных для частичного снимка

.PARAMETER Incremental
    Обновить существующий снимок инкрементально (через db-dump-xml -Mode Changes), если в нём уже есть ConfigDumpInfo.xml

.PARAMETER Format
    Формат выгрузки: Hierarchical (по умолчанию) или Plain

.PARAMETER RepositoryPath
    Путь к хранилищу конфигурации (передаётся в db-dump-xml.ps1)

.PARAMETER RepositoryUser
    Пользователь хранилища конфигурации

.PARAMETER RepositoryPassword
    Пароль хранилища конфигурации

.PARAMETER AdditionalV8Arguments
    Дополнительные аргументы 1cv8.exe (передаются в db-dump-xml.ps1)

.PARAMETER AdditionalIbcmdArguments
    Дополнительные аргументы ibcmd (передаются в db-dump-xml.ps1)

.PARAMETER Json
    Вывести итоговые метаданные снимка в формате JSON в stdout

.EXAMPLE
    .\db-fetch.ps1 -InfoBasePath "C:\Bases\MyDB" -UserName "Admin"

.EXAMPLE
    .\db-fetch.ps1 -Extension "Доработки" -SnapshotName "before-merge" -Json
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

    [Parameter(Mandatory=$false)]
    [string]$UnlockCode,

    [Parameter(Mandatory=$false)]
    [string]$ProjectRoot,

    [Parameter(Mandatory=$false)]
    [string]$BuildDir,

    [Parameter(Mandatory=$false)]
    [string]$SnapshotName,

    [Parameter(Mandatory=$false)]
    [string]$Extension,

    [Parameter(Mandatory=$false)]
    [switch]$AllExtensions,

    [Parameter(Mandatory=$false)]
    [string]$Objects,

    [Parameter(Mandatory=$false)]
    [string]$ObjectsFile,

    [Parameter(Mandatory=$false)]
    [switch]$Incremental,

    [Parameter(Mandatory=$false)]
    [ValidateSet("Hierarchical", "Plain")]
    [string]$Format = "Hierarchical",

    [Parameter(Mandatory=$false)]
    [string]$RepositoryPath,

    [Parameter(Mandatory=$false)]
    [string]$RepositoryUser,

    [Parameter(Mandatory=$false)]
    [string]$RepositoryPassword,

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

# --- Helpers (local names so vendored-drift.ps1 families stay clean) ---

function ConvertTo-FetchCleanValue {
    param([string]$Value, [string]$ParamName)
    if ($null -eq $Value) { return '' }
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

function Resolve-FetchAbsPath {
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

function Find-FetchProjectRoot {
    param([string]$StartDir)
    $d = if ($StartDir) { $StartDir } else { (Get-Location).ProviderPath }
    $gitCandidate = $null
    for ($i = 0; $i -lt 20 -and $d; $i++) {
        if ((Test-Path -LiteralPath (Join-Path $d '.dev.env') -PathType Leaf) -or
            (Test-Path -LiteralPath (Join-Path $d '.v8-project.json') -PathType Leaf)) {
            return $d
        }
        if (-not $gitCandidate -and (Test-Path -LiteralPath (Join-Path $d '.git'))) {
            $gitCandidate = $d
        }
        $parent = [System.IO.Path]::GetDirectoryName($d)
        if (-not $parent -or $parent -eq $d) { break }
        $d = $parent
    }
    if ($gitCandidate) { return $gitCandidate }
    return (Get-Location).ProviderPath
}

function Test-FetchPathOverlap {
    param([string]$PathA, [string]$PathB)
    if (-not $PathA -or -not $PathB) { return $false }
    $a = [System.IO.Path]::GetFullPath($PathA).TrimEnd('\', '/')
    $b = [System.IO.Path]::GetFullPath($PathB).TrimEnd('\', '/')
    if ($a.Equals($b, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
    $sep = [System.IO.Path]::DirectorySeparatorChar
    return $a.StartsWith($b + $sep, [System.StringComparison]::OrdinalIgnoreCase) -or
           $b.StartsWith($a + $sep, [System.StringComparison]::OrdinalIgnoreCase)
}

function Assert-FetchSafeSegment {
    param([string]$Value, [string]$ParamName)
    if ([string]::IsNullOrWhiteSpace($Value)) {
        Write-Host "Error: $ParamName must not be empty or whitespace" -ForegroundColor Red
        exit 1
    }
    $trimmed = $Value.Trim()
    if ($trimmed -eq '.' -or $trimmed -eq '..' -or $trimmed -match '[\\/:*?"<>|]' -or $trimmed.Contains('..') -or $trimmed.EndsWith('.')) {
        Write-Host "Error: $ParamName contains invalid path characters: $Value" -ForegroundColor Red
        exit 1
    }
    return $trimmed
}

function Assert-FetchNoReparsePoint {
    param([string]$Path, [string]$StopAt)
    $cursor = $Path
    $stopNorm = if ($StopAt) { [System.IO.Path]::GetFullPath($StopAt).TrimEnd('\', '/') } else { '' }
    while ($cursor) {
        if (Test-Path -LiteralPath $cursor) {
            $item = Get-Item -LiteralPath $cursor -Force -ErrorAction SilentlyContinue
            if ($item -and ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) {
                Write-Host "Error: snapshot path crosses a symlink or junction: $cursor" -ForegroundColor Red
                exit 1
            }
        }
        if ($stopNorm -and $cursor.TrimEnd('\', '/').Equals($stopNorm, [System.StringComparison]::OrdinalIgnoreCase)) { break }
        $parent = [System.IO.Path]::GetDirectoryName($cursor)
        if (-not $parent -or $parent -eq $cursor) { break }
        $cursor = $parent
    }
}

function Format-FetchCrtArg {
    param([string]$Arg)
    if ($Arg -eq '') { return '""' }
    if ($Arg -notmatch '[\s"]') { return $Arg }
    $esc = [regex]::Replace($Arg, '(\\*)"', '$1$1\"')
    $esc = [regex]::Replace($esc, '(\\+)$', '$1$1')
    return '"' + $esc + '"'
}

function Get-FetchPowerShellHost {
    if ($PSVersionTable.PSEdition -eq 'Core') {
        $pwsh = (Get-Process -Id $PID).Path
        if ($pwsh -and (Test-Path -LiteralPath $pwsh -PathType Leaf)) { return $pwsh }
        return 'pwsh'
    }
    $ps51 = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    if (Test-Path -LiteralPath $ps51 -PathType Leaf) { return $ps51 }
    return 'powershell.exe'
}

function Invoke-FetchChildScript {
    param(
        [string]$ScriptPath,
        [string[]]$ScriptArgs,
        [string]$WorkingDirectory
    )
    $hostExe = Get-FetchPowerShellHost
    $fullArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $ScriptPath) + @($ScriptArgs)
    $argLine = ($fullArgs | ForEach-Object { Format-FetchCrtArg $_ }) -join ' '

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

function Inspect-FetchDescriptor {
    param([string]$DumpDir)
    $cfgFile = Join-Path $DumpDir 'Configuration.xml'
    if (-not (Test-Path -LiteralPath $cfgFile -PathType Leaf)) {
        return [pscustomobject]@{ Exists = $false; IsExtension = $false; Name = ''; Uuid = ''; FormatVersion = '' }
    }
    $xml = New-Object System.Xml.XmlDocument
    $xml.XmlResolver = $null
    $xml.Load($cfgFile)
    $ns = New-Object System.Xml.XmlNamespaceManager($xml.NameTable)
    $ns.AddNamespace('md', 'http://v8.1c.ru/8.3/MDClasses')
    $cfgNode = $xml.SelectSingleNode('/md:MetaDataObject/md:Configuration', $ns)
    if (-not $cfgNode) {
        return [pscustomobject]@{ Exists = $true; IsExtension = $false; Name = ''; Uuid = ''; FormatVersion = '' }
    }
    $belonging = $cfgNode.SelectSingleNode('md:Properties/md:ObjectBelonging', $ns)
    $purpose   = $cfgNode.SelectSingleNode('md:Properties/md:ConfigurationExtensionPurpose', $ns)
    $nameNode  = $cfgNode.SelectSingleNode('md:Properties/md:Name', $ns)
    $isExt = ($belonging -and $belonging.InnerText.Trim() -eq 'Adopted') -or ($null -ne $purpose)
    return [pscustomobject]@{
        Exists        = $true
        IsExtension   = [bool]$isExt
        Name          = if ($nameNode) { $nameNode.InnerText.Trim() } else { '' }
        Uuid          = [string]$cfgNode.GetAttribute('uuid')
        FormatVersion = [string]$xml.DocumentElement.GetAttribute('version')
    }
}

# --- Validate mutually exclusive / malformed target parameters ---

if ($PSBoundParameters.ContainsKey('Extension') -and [string]::IsNullOrWhiteSpace($Extension)) {
    Write-Host "Error: -Extension must not be empty" -ForegroundColor Red
    exit 1
}
if ($Extension -and $AllExtensions) {
    Write-Host "Error: -Extension and -AllExtensions cannot be used together" -ForegroundColor Red
    exit 1
}

$dumpScript = Join-Path $PSScriptRoot 'db-dump-xml.ps1'
if (-not (Test-Path -LiteralPath $dumpScript -PathType Leaf)) {
    Write-Host "Error: sibling script not found: $dumpScript" -ForegroundColor Red
    exit 1
}

$winFsPath = Join-Path $PSScriptRoot '../../_common/WindowsFs.ps1'
$hasWinFs = Test-Path -LiteralPath $winFsPath -PathType Leaf
if ($hasWinFs) { . $winFsPath }

$devEnvHelper = Join-Path $PSScriptRoot '../../_common/DevEnv.ps1'
$hasDevEnv = Test-Path -LiteralPath $devEnvHelper -PathType Leaf
if ($hasDevEnv) { . $devEnvHelper }

# --- Resolve ProjectRoot and read .dev.env ---

$cwd = (Get-Location).ProviderPath
if ($ProjectRoot) {
    $ProjectRoot = ConvertTo-FetchCleanValue $ProjectRoot '-ProjectRoot'
    $ProjectRoot = Resolve-FetchAbsPath $ProjectRoot $cwd
} else {
    $ProjectRoot = Find-FetchProjectRoot $cwd
}
if (-not (Test-Path -LiteralPath $ProjectRoot -PathType Container)) {
    Write-Host "Error: -ProjectRoot directory not found: $ProjectRoot" -ForegroundColor Red
    exit 1
}

$devEnvValues = @{}
if ($hasDevEnv) {
    Push-Location -LiteralPath $ProjectRoot
    try {
        foreach ($k in @('INFOBASE_KIND', 'INFOBASE_PATH', 'IB_USER', 'IB_PASSWORD', 'EXPORT_PATH', 'EXTENSIONS_PATH')) {
            $devEnvValues[$k] = Get-1CDevEnvValue $k
        }
    } finally {
        Pop-Location
    }
}

# --- Resolve connection parameters (explicit flags win; fallback to .dev.env only when connection omitted) ---

$V8Path         = ConvertTo-FetchCleanValue $V8Path '-V8Path'
if ($V8Path) { $V8Path = Resolve-FetchAbsPath $V8Path $cwd }
$InfoBasePath   = ConvertTo-FetchCleanValue $InfoBasePath '-InfoBasePath'
if ($InfoBaseServer) { $InfoBaseServer = $InfoBaseServer.Trim().Trim('"', "'").Trim() }
if ($InfoBaseRef)    { $InfoBaseRef    = $InfoBaseRef.Trim().Trim('"', "'").Trim() }
if (($InfoBaseServer -and $InfoBaseServer.Contains('"')) -or ($InfoBaseRef -and $InfoBaseRef.Contains('"'))) {
    Write-Host "Error: -InfoBaseServer / -InfoBaseRef contains a quote character" -ForegroundColor Red
    exit 1
}

$usedDevEnvConn = $false
if (-not $InfoBasePath -and -not $InfoBaseServer -and -not $InfoBaseRef) {
    $envIbPath = ConvertTo-FetchCleanValue $devEnvValues['INFOBASE_PATH'] 'INFOBASE_PATH'
    if ($envIbPath) {
        $envKind = if ($devEnvValues['INFOBASE_KIND']) { $devEnvValues['INFOBASE_KIND'].Trim().ToLowerInvariant() } else { 'file' }
        if ($envKind -eq 'server') {
            $parts = $envIbPath -split '[/\\]', 2
            if ($parts.Count -ne 2 -or -not $parts[0] -or -not $parts[1]) {
                Write-Host "Error: .dev.env INFOBASE_KIND=server requires INFOBASE_PATH in 'server/ref' format" -ForegroundColor Red
                exit 1
            }
            $InfoBaseServer = $parts[0].Trim()
            $InfoBaseRef    = $parts[1].Trim()
        } elseif ($envKind -eq 'file') {
            $InfoBasePath = $envIbPath
        } else {
            Write-Host "Error: unsupported INFOBASE_KIND in .dev.env: $envKind (expected file or server)" -ForegroundColor Red
            exit 1
        }
        $usedDevEnvConn = $true
        if (-not $PSBoundParameters.ContainsKey('UserName') -and $devEnvValues['IB_USER']) {
            $UserName = $devEnvValues['IB_USER']
        }
        if (-not $PSBoundParameters.ContainsKey('Password') -and $devEnvValues['IB_PASSWORD']) {
            $Password = $devEnvValues['IB_PASSWORD']
        }
    }
}

if (-not $InfoBasePath -and (-not $InfoBaseServer -or -not $InfoBaseRef)) {
    Write-Host "Error: specify -InfoBasePath or -InfoBaseServer + -InfoBaseRef (or configure INFOBASE_PATH in .dev.env)" -ForegroundColor Red
    exit 1
}

if ($InfoBasePath) {
    $InfoBasePath = Resolve-FetchAbsPath $InfoBasePath $ProjectRoot
}
if ($ObjectsFile) {
    $ObjectsFile = ConvertTo-FetchCleanValue $ObjectsFile '-ObjectsFile'
    $ObjectsFile = Resolve-FetchAbsPath $ObjectsFile $cwd
}

# --- Resolve isolated BuildDir & snapshot target directory ---

if ($BuildDir) {
    $BuildDir = ConvertTo-FetchCleanValue $BuildDir '-BuildDir'
    $BuildDir = Resolve-FetchAbsPath $BuildDir $ProjectRoot
} else {
    $BuildDir = Join-Path $ProjectRoot '.build'
}

$fsRoot = [System.IO.Path]::GetPathRoot($BuildDir).TrimEnd('\', '/')
if ($BuildDir.TrimEnd('\', '/').Equals($fsRoot, [System.StringComparison]::OrdinalIgnoreCase) -or
    $BuildDir.TrimEnd('\', '/').Equals($ProjectRoot.TrimEnd('\', '/'), [System.StringComparison]::OrdinalIgnoreCase)) {
    Write-Host "Error: -BuildDir cannot be a drive root or the project root itself: $BuildDir" -ForegroundColor Red
    exit 1
}

$snapshotsRoot = Join-Path $BuildDir 'snapshots'
$slotBase = $snapshotsRoot
$safeSnapshotName = ''
if ($SnapshotName) {
    $safeSnapshotName = Assert-FetchSafeSegment $SnapshotName '-SnapshotName'
    $slotBase = Join-Path $snapshotsRoot $safeSnapshotName
}

$targetKind = 'main'
$safeExtName = ''
if ($Extension) {
    $targetKind = 'extension'
    $safeExtName = Assert-FetchSafeSegment $Extension '-Extension'
    $targetDir = Join-Path (Join-Path $slotBase 'cfe') $safeExtName
} elseif ($AllExtensions) {
    $targetKind = 'all-extensions'
    $targetDir = Join-Path $slotBase 'cfe-all'
} else {
    $targetDir = Join-Path $slotBase 'cf'
}

# --- Safety guards: snapshot must NEVER overlap working copy sources, .git, or file IB ---

$protectedPaths = @()
if ($devEnvValues['EXPORT_PATH']) {
    $expAbs = Resolve-FetchAbsPath (ConvertTo-FetchCleanValue $devEnvValues['EXPORT_PATH'] 'EXPORT_PATH') $ProjectRoot
    if (-not $expAbs.Equals($ProjectRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
        $protectedPaths += [pscustomobject]@{ Label = 'EXPORT_PATH'; Path = $expAbs }
    }
}
if ($devEnvValues['EXTENSIONS_PATH']) {
    $extRootAbs = Resolve-FetchAbsPath (ConvertTo-FetchCleanValue $devEnvValues['EXTENSIONS_PATH'] 'EXTENSIONS_PATH') $ProjectRoot
    if (-not $extRootAbs.Equals($ProjectRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
        $protectedPaths += [pscustomobject]@{ Label = 'EXTENSIONS_PATH'; Path = $extRootAbs }
    }
}
$v8ProjFile = Join-Path $ProjectRoot '.v8-project.json'
if (Test-Path -LiteralPath $v8ProjFile -PathType Leaf) {
    try {
        $v8Proj = Get-Content -LiteralPath $v8ProjFile -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($db in @($v8Proj.databases)) {
            if ($db -and $db.configSrc) {
                $cs = Resolve-FetchAbsPath ([string]$db.configSrc) $ProjectRoot
                if (-not $cs.Equals($ProjectRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
                    $protectedPaths += [pscustomobject]@{ Label = '.v8-project.json configSrc'; Path = $cs }
                }
            }
        }
    } catch {}
}
if ($InfoBasePath) {
    $protectedPaths += [pscustomobject]@{ Label = 'InfoBasePath'; Path = $InfoBasePath }
}

foreach ($prot in $protectedPaths) {
    if ((Test-FetchPathOverlap $BuildDir $prot.Path) -or (Test-FetchPathOverlap $targetDir $prot.Path)) {
        Write-Host "Error: isolated snapshot directory ($targetDir) overlaps $($prot.Label) ($($prot.Path)). Refusing to touch working sources or infobase." -ForegroundColor Red
        exit 1
    }
}

foreach ($marker in @('.git', '.dev.env', 'AGENTS.md')) {
    if ((Test-Path -LiteralPath (Join-Path $BuildDir $marker)) -or (Test-Path -LiteralPath (Join-Path $targetDir $marker))) {
        Write-Host "Error: snapshot directory contains project marker '$marker' ($BuildDir). Choose an isolated .build/ path." -ForegroundColor Red
        exit 1
    }
}

Assert-FetchNoReparsePoint -Path $BuildDir -StopAt $ProjectRoot
Assert-FetchNoReparsePoint -Path $targetDir -StopAt $ProjectRoot

# --- Ensure .build/ and its self-protecting .gitignore exist ---

[void][System.IO.Directory]::CreateDirectory($BuildDir)
$buildGitignore = Join-Path $BuildDir '.gitignore'
if (-not (Test-Path -LiteralPath $buildGitignore -PathType Leaf)) {
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($buildGitignore, "# Isolated 1C infobase snapshots and build staging artifacts - never commit to Git`n*`n", $utf8NoBom)
}
[void][System.IO.Directory]::CreateDirectory((Split-Path -Path $targetDir -Parent))

# --- Decide dump mode: Full staged (default), Partial staged, or Incremental in-place inside .build/ ---

$isPartial = [bool]($Objects -or $ObjectsFile)
$useIncremental = $false
if ($Incremental) {
    if ($isPartial) {
        if (-not $Json) { Write-Host "[note] -Objects / -ObjectsFile specified: running partial snapshot into isolated staging instead of -Incremental" -ForegroundColor Yellow }
    } elseif ($AllExtensions) {
        if (-not $Json) { Write-Host "[note] -AllExtensions snapshot uses clean full staging instead of -Incremental" -ForegroundColor Yellow }
    } elseif (Test-Path -LiteralPath (Join-Path $targetDir 'ConfigDumpInfo.xml') -PathType Leaf) {
        $useIncremental = $true
    } else {
        if (-not $Json) { Write-Host "[note] no existing snapshot ConfigDumpInfo.xml in $targetDir - performing initial full snapshot" -ForegroundColor Yellow }
    }
}

$dumpMode = if ($isPartial) { 'Partial' } elseif ($useIncremental) { 'Changes' } else { 'Full' }
$scopeLabel = if ($isPartial) { 'partial' } elseif ($useIncremental) { 'incremental' } else { 'full' }

$stagingDir = $null
$backupDir = $null
$dumpTarget = $targetDir

if (-not $useIncremental) {
    $randId = [guid]::NewGuid().ToString('N').Substring(0, 8)
    $stagingDir = Join-Path $BuildDir (".staging-$randId")
    [void][System.IO.Directory]::CreateDirectory($stagingDir)
    $dumpTarget = $stagingDir
}

# --- Build argument list for sibling db-dump-xml.ps1 ---

$childArgs = @('-ConfigDir', $dumpTarget, '-Mode', $dumpMode, '-Format', $Format)
if ($V8Path)         { $childArgs += @('-V8Path', $V8Path) }
if ($InfoBasePath)   { $childArgs += @('-InfoBasePath', $InfoBasePath) }
if ($InfoBaseServer) { $childArgs += @('-InfoBaseServer', $InfoBaseServer) }
if ($InfoBaseRef)    { $childArgs += @('-InfoBaseRef', $InfoBaseRef) }
if ($UserName)       { $childArgs += @('-UserName', $UserName) }
if ($Password)       { $childArgs += @('-Password', $Password) }
if ($UnlockCode)     { $childArgs += @('-UnlockCode', $UnlockCode) }
if ($Extension)      { $childArgs += @('-Extension', $Extension) }
if ($AllExtensions)  { $childArgs += '-AllExtensions' }
if ($Objects)        { $childArgs += @('-Objects', $Objects) }
if ($ObjectsFile)    { $childArgs += @('-ObjectsFile', $ObjectsFile) }
if ($RepositoryPath)     { $childArgs += @('-RepositoryPath', $RepositoryPath) }
if ($RepositoryUser)     { $childArgs += @('-RepositoryUser', $RepositoryUser) }
if ($RepositoryPassword) { $childArgs += @('-RepositoryPassword', $RepositoryPassword) }
if ($AdditionalV8Arguments.Count -gt 0)    { $childArgs += @('-AdditionalV8Arguments', ($AdditionalV8Arguments -join ',')) }
if ($AdditionalIbcmdArguments.Count -gt 0) { $childArgs += @('-AdditionalIbcmdArguments', ($AdditionalIbcmdArguments -join ',')) }

$fetchSecrets = @($Password, $UnlockCode)
if ($hasDevEnv -and (Get-Command Find-1CDevEnvForInfoBase -ErrorAction SilentlyContinue)) {
    $__fetchBinding = Find-1CDevEnvForInfoBase -InfoBasePath $InfoBasePath -InfoBaseServer $InfoBaseServer -InfoBaseRef $InfoBaseRef -StartDir $ProjectRoot
    if ($__fetchBinding.State -eq 'match' -and $__fetchBinding.File) {
        $__envUc = Get-1CDevEnvValueFromFile -File $__fetchBinding.File -Name 'IB_UNLOCK_CODE' -PreserveInnerSpace
        if (-not [string]::IsNullOrWhiteSpace($__envUc)) { $fetchSecrets += $__envUc }
    }
}

try {
    if (-not $Json) {
        Write-Host "Fetching isolated $targetKind snapshot ($scopeLabel) -> $targetDir" -ForegroundColor Cyan
    }

    $res = Invoke-FetchChildScript -ScriptPath $dumpScript -ScriptArgs $childArgs -WorkingDirectory $ProjectRoot
    $safeStdOut = if ($hasDevEnv -and (Get-Command Protect-1CSecretText -ErrorAction SilentlyContinue)) { Protect-1CSecretText $res.StdOut $fetchSecrets } else { $res.StdOut }
    $safeStdErr = if ($hasDevEnv -and (Get-Command Protect-1CSecretText -ErrorAction SilentlyContinue)) { Protect-1CSecretText $res.StdErr $fetchSecrets } else { $res.StdErr }

    if (-not $Json -and $safeStdOut) { Write-Host $safeStdOut.TrimEnd() }
    if ($safeStdErr) {
        if (-not $Json) { Write-Host $safeStdErr.TrimEnd() -ForegroundColor Yellow }
    }
    if ($res.ExitCode -ne 0) {
        if ($Json -and $safeStdOut) { Write-Host $safeStdOut.TrimEnd() -ForegroundColor Red }
        Write-Host "Error: isolated snapshot dump failed (db-dump-xml exit $($res.ExitCode))" -ForegroundColor Red
        exit $res.ExitCode
    }

    # --- Verify descriptor matches requested target (for full main/extension dumps) ---
    $desc = [pscustomobject]@{ Exists = $false; IsExtension = $false; Name = ''; Uuid = ''; FormatVersion = '' }
    if (-not $AllExtensions) {
        $desc = Inspect-FetchDescriptor $dumpTarget
        if (-not $isPartial -and $desc.Exists) {
            if ($targetKind -eq 'main' -and $desc.IsExtension) {
                Write-Host "Error: expected main configuration snapshot, but dump descriptor is an extension ($($desc.Name))" -ForegroundColor Red
                exit 1
            }
            if ($targetKind -eq 'extension' -and -not $desc.IsExtension) {
                Write-Host "Error: expected extension '$Extension' snapshot, but dump descriptor is a main configuration ($($desc.Name))" -ForegroundColor Red
                exit 1
            }
        }
    }

    # --- Atomic swap from stagingDir into targetDir ---
    $cleanupWarnings = @()
    if ($stagingDir) {
        $swapped = $false
        $movedOld = $false
        if (Test-Path -LiteralPath $targetDir) {
            $backupDir = Join-Path $BuildDir (".old-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
            if ($hasWinFs) {
                Move-1CPathWithLockDiag -Source $targetDir -Destination $backupDir -IsDirectory -Operation 'перемещение прежнего снимка в резерв'
            } else {
                [System.IO.Directory]::Move($targetDir, $backupDir)
            }
            $movedOld = $true
        }
        try {
            if ($hasWinFs) {
                Move-1CPathWithLockDiag -Source $stagingDir -Destination $targetDir -IsDirectory -Operation 'публикация изолированного снимка'
            } else {
                [System.IO.Directory]::Move($stagingDir, $targetDir)
            }
            $swapped = $true
            $stagingDir = $null
        } catch {
            if ($movedOld -and $backupDir -and (Test-Path -LiteralPath $backupDir) -and -not (Test-Path -LiteralPath $targetDir)) {
                try { [System.IO.Directory]::Move($backupDir, $targetDir) } catch {}
            }
            throw
        }
        if ($swapped -and $backupDir -and (Test-Path -LiteralPath $backupDir)) {
            try {
                if ($hasWinFs) {
                    Remove-1CPathWithLockDiag -Path $backupDir -Recurse -Operation 'очистка прежнего снимка'
                } else {
                    Remove-Item -LiteralPath $backupDir -Recurse -Force
                }
                $backupDir = $null
            } catch {
                $cleanupWarnings += "Не удалось удалить временный каталог прежнего снимка '$backupDir': $($_.Exception.Message)"
                $backupDir = $null
            }
        }
    }

    # --- Collect metadata and write sidecars OUTSIDE the XML dump tree ---
    $fileCount = @(Get-ChildItem -LiteralPath $targetDir -Recurse -File -ErrorAction SilentlyContinue).Count
    $hasCfgXml = Test-Path -LiteralPath (Join-Path $targetDir 'Configuration.xml') -PathType Leaf
    $hasDumpInfo = Test-Path -LiteralPath (Join-Path $targetDir 'ConfigDumpInfo.xml') -PathType Leaf

    $meta = [ordered]@{
        snapshotDir          = $targetDir
        buildDir             = $BuildDir
        projectRoot          = $ProjectRoot
        target               = $targetKind
        extension            = if ($Extension) { $Extension } else { $null }
        allExtensions        = [bool]$AllExtensions
        snapshotName         = if ($safeSnapshotName) { $safeSnapshotName } else { $null }
        scope                = $scopeLabel
        format               = $Format
        createdAt            = (Get-Date).ToString('o')
        fileCount            = $fileCount
        hasConfigurationXml  = $hasCfgXml
        hasConfigDumpInfoXml = $hasDumpInfo
        descriptorName       = if ($desc.Name) { $desc.Name } else { $null }
        descriptorUuid       = if ($desc.Uuid) { $desc.Uuid } else { $null }
        formatVersion        = if ($desc.FormatVersion) { $desc.FormatVersion } else { $null }
        infobaseKind         = if ($InfoBaseServer -and $InfoBaseRef) { 'server' } else { 'file' }
        infobaseTarget       = if ($InfoBaseServer -and $InfoBaseRef) { "$InfoBaseServer/$InfoBaseRef" } else { $InfoBasePath }
        connectionSource     = if ($usedDevEnvConn) { '.dev.env' } else { 'args' }
        warnings             = @($cleanupWarnings)
    }

    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $metaJson = ($meta | ConvertTo-Json -Depth 6) + "`n"
    $latestMetaPath = Join-Path $BuildDir 'snapshot-meta.json'
    $slotMetaPath = $targetDir + '.meta.json'
    [System.IO.File]::WriteAllText($latestMetaPath, $metaJson, $utf8NoBom)
    [System.IO.File]::WriteAllText($slotMetaPath, $metaJson, $utf8NoBom)

    if ($Json) {
        Write-Output ($meta | ConvertTo-Json -Depth 6)
    } else {
        foreach ($w in $cleanupWarnings) { Write-Host "[WARN] $w" -ForegroundColor Yellow }
        Write-Host "[OK] Isolated snapshot ready: $targetDir ($fileCount files)" -ForegroundColor Green
        Write-Host "     Metadata: $slotMetaPath"
        Write-Host "     Working copy untouched; .build/ is ignored via $buildGitignore"
    }
    exit 0
} finally {
    foreach ($cleanup in @($stagingDir, $backupDir)) {
        if ($cleanup -and (Test-Path -LiteralPath $cleanup)) {
            try { Remove-Item -LiteralPath $cleanup -Recurse -Force -ErrorAction SilentlyContinue } catch {}
        }
    }
}
