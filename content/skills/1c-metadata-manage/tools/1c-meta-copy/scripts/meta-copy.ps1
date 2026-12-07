# meta-copy v1.0 — Copy 1C metadata object (with forms, templates, modules) and regenerate all UUIDs
# Local tool of ai_rules_1c (1c-metadata-manage); clean-room implementation.
# Uses shared tools/_common/MetadataReferences.ps1 and tools/_common/WindowsFs.ps1.
[CmdletBinding(PositionalBinding=$false)]
param(
	[string]$ConfigDir,

	[string]$Object,

	[Alias('Path')]
	[string]$ObjectPath,

	[Parameter(Mandatory)]
	[string]$NewName,

	[string]$Synonym,

	[switch]$KeepSelfReferences,

	[switch]$DryRun,

	[switch]$NoValidate
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

# --- Support guard (Ext/ParentConfigurations.bin) ---
# Canon: docs/support-manage.md. Identical copy of authority 1c-cf-manage/scripts/cf-edit.ps1.
function Get-RootUuid([string]$xmlPath) {
	if (-not (Test-Path $xmlPath)) { return $null }
	try {
		[xml]$mx = Get-Content -Path $xmlPath -Encoding UTF8
		$el = $mx.DocumentElement.FirstChild
		while ($el -and $el.NodeType -ne 'Element') { $el = $el.NextSibling }
		if ($el) { $u = $el.GetAttribute("uuid"); if ($u) { return $u } }
	} catch {}
	return $null
}
function Test-ExternalObjectRoot([string]$xmlPath) {
	if (-not (Test-Path $xmlPath)) { return $false }
	try {
		[xml]$mx = Get-Content -Path $xmlPath -Encoding UTF8
		$el = $mx.DocumentElement.FirstChild
		while ($el -and $el.NodeType -ne 'Element') { $el = $el.NextSibling }
		if ($el) { return @('ExternalDataProcessor','ExternalReport') -contains $el.LocalName }
	} catch {}
	return $false
}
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
function Get-EditMode([string]$cfgDir) {
	try {
		# 1c-rules: .dev.env SUPPORT_GUARD wins over .v8-project.json editingAllowedCheck.
		$__devEnvHelper = Join-Path $PSScriptRoot '../../_common/DevEnv.ps1'
		if (Test-Path $__devEnvHelper) {
		    . $__devEnvHelper
		    $__devEnvMode = (Get-1CDevEnvValue 'SUPPORT_GUARD').ToLower()
		    if (@('deny', 'warn', 'off') -contains $__devEnvMode) { return $__devEnvMode }
		}
		$pj = Find-V8Project (Get-Location).ProviderPath
		if (-not $pj) { $pj = Find-V8Project ([System.IO.Path]::GetFullPath($cfgDir)) }
		if (-not $pj) { return 'deny' }
		# UTF-8 явно: PS 5.1 читает файл без BOM как ANSI, и configSrc с кириллицей не совпал бы
		$proj = Get-Content -Raw -Encoding UTF8 $pj | ConvertFrom-Json
		# configSrc — от каталога .v8-project.json, а не от рабочего каталога: иначе из подкаталога
		# проекта база не сопоставляется и берётся правило проекта.
		$projDir = [System.IO.Path]::GetDirectoryName($pj)
		$cfgFull = [System.IO.Path]::GetFullPath($cfgDir).TrimEnd('\', '/')
		if ($proj.databases) {
			foreach ($db in $proj.databases) {
				if ($db.configSrc) {
					$src = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($projDir, $db.configSrc)).TrimEnd('\', '/')
					if ($cfgFull -eq $src -or $cfgFull.StartsWith($src + [System.IO.Path]::DirectorySeparatorChar, [System.StringComparison]::OrdinalIgnoreCase)) {
						if ($db.editingAllowedCheck) { return $db.editingAllowedCheck }
					}
				}
			}
		}
		if ($proj.editingAllowedCheck) { return $proj.editingAllowedCheck }
		return 'deny'
	} catch { return 'deny' }
}
function Assert-EditAllowed([string]$targetPath, [string]$require) {
	try {
		$rp = $targetPath
		try { $rp = (Resolve-Path $targetPath -ErrorAction Stop).ProviderPath } catch {}
		# Autonomous external object (EPF/ERF): never part of a config on support (issue #39).
		if (Test-ExternalObjectRoot $rp) { return }
		$elemUuid = Get-RootUuid $rp
		$cfgDir = $null; $binPath = $null
		$d = if (Test-Path $rp -PathType Container) { $rp } else { [System.IO.Path]::GetDirectoryName($rp) }
		for ($i = 0; $i -lt 12 -and $d; $i++) {
			if (Test-ExternalObjectRoot "$d.xml") { return }
			if (-not $elemUuid) { $elemUuid = Get-RootUuid "$d.xml" }
			if (-not $cfgDir) {
				$cand = Join-Path (Join-Path $d "Ext") "ParentConfigurations.bin"
				if ((Test-Path $cand) -or (Test-Path (Join-Path $d "Configuration.xml"))) { $cfgDir = $d; $binPath = $cand }
			}
			if ($elemUuid -and $cfgDir) { break }
			$parent = [System.IO.Path]::GetDirectoryName($d)
			if ($parent -eq $d) { break }
			$d = $parent
		}
		# New object (no element file): fall back to config root uuid.
		if (-not $elemUuid -and $cfgDir) { $elemUuid = Get-RootUuid (Join-Path $cfgDir "Configuration.xml") }
		if (-not $binPath -or -not (Test-Path $binPath)) { return }
		# Bin present: an unreadable / unparseable support state must not silently
		# degrade to allow — fail closed via the SUPPORT_GUARD reaction instead.
		$G = 0; $K = 0; $text = $null; $parseOk = $false
		try {
			$bytes = [System.IO.File]::ReadAllBytes($binPath)
			# A state of 32 bytes or less is the empty container a configuration keeps when vendor support was removed completely (docs/1c-support-state-spec.md upstream: ~16 bytes) - nothing is on support, so it is not 'unreadable'.
			if ($bytes.Length -le 32) { $parseOk = $true }
			if ($bytes.Length -gt 32) {
				$start = 0
				if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { $start = 3 }
				$text = [System.Text.Encoding]::UTF8.GetString($bytes, $start, $bytes.Length - $start)
				$hm = [regex]::Match($text, '^\{6,(\d+),(\d+),')
				if ($hm.Success) {
					$G = [int]$hm.Groups[1].Value
					$K = [int]$hm.Groups[2].Value
					$parseOk = $true
				}
			}
		} catch {}
		if (-not $parseOk) {
			$mode = Get-EditMode $cfgDir
			if ($mode -eq 'off') { return }
			$msg = "[support-guard] Файл состояния поддержки «$binPath» существует, но не читается или не разбирается — состояние объекта неизвестно, он может быть на замке."
			if ($mode -eq 'warn') { [Console]::Error.WriteLine("$msg Продолжаю по SUPPORT_GUARD=warn."); return }
			[Console]::Error.WriteLine("$msg`nРедактирование остановлено (fail-closed). Проверьте целостность выгрузки, либо задайте SUPPORT_GUARD = warn|off в .dev.env (канон — docs/support-manage.md).")
			exit 1
		}
		if ($K -eq 0) { return }
		$best = $null
		if ($elemUuid) {
			$u = [regex]::Escape($elemUuid.ToLower())
			foreach ($m in [regex]::Matches($text, "([0-2]),0,$u")) {
				$f1 = [int]$m.Groups[1].Value
				if ($null -eq $best -or $f1 -lt $best) { $best = $f1 }
			}
		}
		$blocked = $false; $code = ""; $reason = ""
		if ($G -eq 1) { $blocked = $true; $code = "capability-off"; $reason = "возможность изменения конфигурации выключена (вся конфигурация read-only)" }
		elseif ($require -eq 'removed') {
			if ($null -ne $best -and $best -ne 2) { $blocked = $true; $code = "not-removed"; $reason = "объект не снят с поддержки — удаление сломает обновления" }
		}
		else {
			if ($null -ne $best -and $best -eq 0) { $blocked = $true; $code = "locked"; $reason = "объект на замке — редактирование сломает обновления" }
		}
		if (-not $blocked) { return }
		$mode = Get-EditMode $cfgDir
		if ($mode -eq 'off') { return }
		# Use Console.Error (not Write-Error) — under ErrorActionPreference=Stop the
		# latter throws and would be swallowed by this function's own catch.
		if ($mode -eq 'warn') { [Console]::Error.WriteLine("[support-guard] ПРЕДУПРЕЖДЕНИЕ: $reason. Цель: $rp"); return }
		$head = "[support-guard] Редактирование отклонено: это объект типовой конфигурации на поддержке поставщика, прямое редактирование молча сломает будущие обновления."
		$cfe = "Рекомендуемый путь: внести доработку в расширение (навыки cfe-borrow / cfe-patch-method) — состояние поддержки менять не нужно, обновления вендора сохраняются."
		$offNote = "Снять проверку: SUPPORT_GUARD = warn|off в .dev.env (канон — docs/support-manage.md)."
		if ($code -eq "capability-off") {
			$state = "Состояние: у всей конфигурации выключена возможность изменения (режим read-only «из коробки») — поэтому объект «$rp» редактировать нельзя."
			$fix = "Либо снять защиту явно (навык support-edit, два шага):`n  1. support-edit -Path ""$cfgDir"" -Capability on — включить возможность изменения (объекты пока остаются на замке);`n  2. support-edit -Path ""$rp"" -Set editable — открыть этот объект для редактирования.`n  Изменение применяется в базу полной загрузкой выгрузки и обходит механизм обновлений вендора."
		} elseif ($code -eq "not-removed") {
			$state = "Состояние: объект «$rp» на поддержке (не снят с поддержки) — его удаление разорвёт обновления вендора."
			$fix = "Либо сначала снять объект с поддержки, затем удалять:`n  support-edit -Path ""$rp"" -Set off-support — объект уходит из-под обновлений, после этого удаление безопасно."
		} else {
			$state = "Состояние: объект «$rp» на замке (возможность изменения конфигурации включена, но сам объект не редактируется)."
			$fix = "Либо разрешить редактирование этого объекта (навык support-edit, выбрать одно):`n  support-edit -Path ""$rp"" -Set editable — редактировать и дальше получать обновления вендора (возможны конфликты слияния);`n  support-edit -Path ""$rp"" -Set off-support — снять с поддержки: обновления по объекту больше не приходят."
		}
		[Console]::Error.WriteLine("$head`n$state`n$cfe`n$fix`n$offNote")
		exit 1
	} catch {
		[Console]::Error.WriteLine("[support-guard] Проверка состояния поддержки не выполнена ($($_.Exception.Message)) — продолжаю без блокировки.")
		return
	}
}

# --- Shared helpers ---
$__toolsRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$__metaRefsHelper = Join-Path $__toolsRoot '_common\MetadataReferences.ps1'
$__winFsHelper = Join-Path $__toolsRoot '_common\WindowsFs.ps1'
if (-not (Test-Path -LiteralPath $__metaRefsHelper -PathType Leaf)) {
	[Console]::Error.WriteLine("[ERROR] Shared helper not found: $__metaRefsHelper")
	exit 1
}
. $__metaRefsHelper
$__hasWinFs = Test-Path -LiteralPath $__winFsHelper -PathType Leaf
if ($__hasWinFs) { . $__winFsHelper }

# --- Local UUID helpers (declared before top-level use) ---

$script:GuidRegex = New-Object System.Text.RegularExpressions.Regex(
	'\A[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\z'
)

function New-1CCopyUniqueGuid {
	param([System.Collections.Generic.HashSet[string]]$UsedSet)
	while ($true) {
		$g = [System.Guid]::NewGuid().ToString()
		if ($UsedSet.Add($g)) { return $g }
	}
}

function Add-1CXmlUuidsToSet {
	param(
		[System.Xml.XmlDocument]$Doc,
		[System.Collections.Generic.HashSet[string]]$TargetSet,
		[bool]$IncludePredefinedIds = $false
	)
	foreach ($attr in $Doc.SelectNodes('//@uuid')) {
		$v = $attr.Value.Trim()
		if ($script:GuidRegex.IsMatch($v)) { [void]$TargetSet.Add($v) }
	}
	foreach ($el in $Doc.SelectNodes("//*[local-name()='TypeId' or local-name()='ValueId' or local-name()='ObjectId']")) {
		$v = $el.InnerText.Trim()
		if ($script:GuidRegex.IsMatch($v)) { [void]$TargetSet.Add($v) }
	}
	if ($IncludePredefinedIds) {
		foreach ($attr in $Doc.SelectNodes("//*[local-name()='Item']/@id")) {
			$v = $attr.Value.Trim()
			if ($script:GuidRegex.IsMatch($v)) { [void]$TargetSet.Add($v) }
		}
	}
}

function Update-1CXmlRegenerateUuids {
	param(
		[System.Xml.XmlDocument]$Doc,
		[System.Collections.Generic.HashSet[string]]$UsedSet,
		[bool]$IncludePredefinedIds = $false
	)
	$count = 0
	foreach ($attr in $Doc.SelectNodes('//@uuid')) {
		$v = $attr.Value.Trim()
		if ($script:GuidRegex.IsMatch($v)) {
			$attr.Value = New-1CCopyUniqueGuid -UsedSet $UsedSet
			$count++
		}
	}
	# Regenerate TypeId / ValueId / ObjectId (never touch ClassId — fixed platform class GUID)
	foreach ($el in $Doc.SelectNodes("//*[local-name()='TypeId' or local-name()='ValueId' or local-name()='ObjectId']")) {
		$v = $el.InnerText.Trim()
		if ($script:GuidRegex.IsMatch($v)) {
			$el.InnerText = New-1CCopyUniqueGuid -UsedSet $UsedSet
			$count++
		}
	}
	if ($IncludePredefinedIds) {
		foreach ($attr in $Doc.SelectNodes("//*[local-name()='Item']/@id")) {
			$v = $attr.Value.Trim()
			if ($script:GuidRegex.IsMatch($v)) {
				$attr.Value = New-1CCopyUniqueGuid -UsedSet $UsedSet
				$count++
			}
		}
	}
	return $count
}

function Copy-1CFileSafe {
	param([string]$Source, [string]$Destination)
	$destDir = Split-Path $Destination -Parent
	if ($destDir -and -not (Test-Path -LiteralPath $destDir -PathType Container)) {
		[void][System.IO.Directory]::CreateDirectory($destDir)
	}
	if ($__hasWinFs) {
		Copy-1CFileWithLockDiag -Source $Source -Destination $Destination -Overwrite $true
	} else {
		[System.IO.File]::Copy($Source, $Destination, $true)
	}
}

# --- 1. Validate inputs and resolve source object ---

if (-not (Test-1CIdentifier $NewName)) {
	[Console]::Error.WriteLine("[ERROR] Недопустимое имя целевого объекта (-NewName): '$NewName'. Ожидается идентификатор 1С (латиница или кириллица, цифры, подчёркивание, не начинается с цифры, до 128 символов, не зарезервированное имя устройства Windows). Ничего не изменено.")
	exit 1
}

try {
	$target = Resolve-1CMetaTarget -ConfigDir $ConfigDir -Object $Object -ObjectPath $ObjectPath
} catch {
	[Console]::Error.WriteLine("[ERROR] $($_.Exception.Message)")
	exit 1
}

$cfgDir     = $target.ConfigDir
$cfgXml     = $target.ConfigXml
$objType    = $target.ObjType
$srcName    = $target.ObjName
$typePlural = $target.TypePlural
$srcXml     = $target.ObjXml
$srcDir     = $target.ObjDir

if ($srcName.Equals($NewName, [System.StringComparison]::OrdinalIgnoreCase)) {
	[Console]::Error.WriteLine("[ERROR] Целевое имя '$NewName' совпадает с исходным '$srcName'. Ничего не изменено.")
	exit 1
}

if (-not (Test-Path -LiteralPath $srcXml -PathType Leaf)) {
	[Console]::Error.WriteLine("[ERROR] Исходный объект не найден: $typePlural/$srcName.xml")
	exit 1
}

$typeDir = Split-Path $srcXml -Parent
$dstXml  = Join-Path $typeDir "$NewName.xml"
$dstDir  = Join-Path $typeDir $NewName

# Refuse overwriting an existing target (XML, directory, or Configuration.xml registration)
if (Test-Path -LiteralPath $dstXml) {
	[Console]::Error.WriteLine("[ERROR] Целевой файл уже существует: $typePlural/$NewName.xml. Копирование поверх существующего объекта запрещено. Ничего не изменено.")
	exit 1
}
if (Test-Path -LiteralPath $dstDir) {
	[Console]::Error.WriteLine("[ERROR] Целевой каталог уже существует: $typePlural/$NewName/. Ничего не изменено.")
	exit 1
}
if (Test-1CChildObjectExistsInConfigXml -ConfigXmlPath $cfgXml -ChildTag $objType -ChildName $NewName) {
	[Console]::Error.WriteLine("[ERROR] Объект <$objType>$NewName</$objType> уже зарегистрирован в Configuration.xml. Ничего не изменено.")
	exit 1
}

# Parse source XML and verify structure + non-adopted status before any writes
$srcDoc = New-Object System.Xml.XmlDocument
$srcDoc.PreserveWhitespace = $true
try {
	$srcDoc.Load($srcXml)
} catch {
	[Console]::Error.WriteLine("[ERROR] Не удалось разобрать XML исходного объекта '$srcXml': $($_.Exception.Message)")
	exit 1
}

$srcRootObj = $null
if ($srcDoc.DocumentElement -and $srcDoc.DocumentElement.LocalName -eq 'MetaDataObject') {
	foreach ($ch in $srcDoc.DocumentElement.ChildNodes) {
		if ($ch.NodeType -eq [System.Xml.XmlNodeType]::Element) { $srcRootObj = $ch; break }
	}
}
if (-not $srcRootObj) {
	[Console]::Error.WriteLine("[ERROR] Исходный файл не является выгрузкой объекта метаданных (нет MetaDataObject): $srcXml")
	exit 1
}
if ($srcRootObj.LocalName -cne $objType) {
	[Console]::Error.WriteLine("[ERROR] Тип в XML ('$($srcRootObj.LocalName)') не совпадает с ожидаемым '$objType': $srcXml")
	exit 1
}

$srcProps = $null
foreach ($ch in $srcRootObj.ChildNodes) {
	if ($ch.NodeType -eq [System.Xml.XmlNodeType]::Element -and $ch.LocalName -eq 'Properties') { $srcProps = $ch; break }
}
if (-not $srcProps) {
	[Console]::Error.WriteLine("[ERROR] В исходном объекте отсутствует блок <Properties>: $srcXml")
	exit 1
}
foreach ($ch in $srcProps.ChildNodes) {
	if ($ch.NodeType -eq [System.Xml.XmlNodeType]::Element -and $ch.LocalName -eq 'ObjectBelonging' -and $ch.InnerText.Trim() -ieq 'Adopted') {
		[Console]::Error.WriteLine("[ERROR] Нельзя копировать заимствованный объект расширения (ObjectBelonging=Adopted): ${objType}.${srcName}. Ничего не изменено.")
		exit 1
	}
}

# Support guard on new target path (falls back to Configuration.xml root UUID -> blocks G=1 read-only config)
Assert-EditAllowed $dstXml 'editable'

# Pre-check validator existence before mutating anything
if (-not $NoValidate -and -not $DryRun) {
	try {
		[void](Invoke-1CObjectAutoValidate -ToolsRootDir $__toolsRoot -ObjectXmlPath $dstXml -CheckExistsOnly)
	} catch {
		[Console]::Error.WriteLine("[ERROR] $($_.Exception.Message)")
		exit 1
	}
}

# Enumerate source directory files (forms, templates, modules, binary Form.bin/Template.bin, predefined, help, commands)
$hasSrcDir = Test-Path -LiteralPath $srcDir -PathType Container
$srcSubFiles = @()
$formNames = New-Object System.Collections.Generic.List[string]
$ordinaryForms = New-Object System.Collections.Generic.List[string]
$templateNames = New-Object System.Collections.Generic.List[string]
if ($hasSrcDir) {
	$srcSubFiles = @([System.IO.Directory]::EnumerateFiles($srcDir, "*.*", [System.IO.SearchOption]::AllDirectories) | Sort-Object)
	$formsDir = Join-Path $srcDir "Forms"
	if (Test-Path -LiteralPath $formsDir -PathType Container) {
		foreach ($fXml in @(Get-ChildItem -LiteralPath $formsDir -Filter "*.xml" -File | Sort-Object Name)) {
			$fName = [System.IO.Path]::GetFileNameWithoutExtension($fXml.Name)
			[void]$formNames.Add($fName)
			$fBin = Join-Path (Join-Path (Join-Path $formsDir $fName) "Ext") "Form.bin"
			if (Test-Path -LiteralPath $fBin -PathType Leaf) { [void]$ordinaryForms.Add($fName) }
		}
	}
	$templatesDir = Join-Path $srcDir "Templates"
	if (Test-Path -LiteralPath $templatesDir -PathType Container) {
		foreach ($tXml in @(Get-ChildItem -LiteralPath $templatesDir -Filter "*.xml" -File | Sort-Object Name)) {
			[void]$templateNames.Add([System.IO.Path]::GetFileNameWithoutExtension($tXml.Name))
		}
	}
}

Write-Host "=== meta-copy: ${objType}.${srcName} -> ${objType}.${NewName} ==="
Write-Host ""

if ($DryRun) {
	Write-Host "[DRY-RUN] No changes will be made"
	Write-Host "  Source:    $typePlural/$srcName.xml"
	Write-Host "  Target:    $typePlural/$NewName.xml"
	Write-Host "  Subfiles:  $($srcSubFiles.Count)"
	if ($formNames.Count -gt 0) {
		$ordNote = if ($ordinaryForms.Count -gt 0) { " (ordinary/Form.bin: $($ordinaryForms -join ', '))" } else { "" }
		Write-Host "  Forms:     $($formNames.Count) ($($formNames -join ', '))$ordNote"
	}
	if ($templateNames.Count -gt 0) {
		Write-Host "  Templates: $($templateNames.Count) ($($templateNames -join ', '))"
	}
	Write-Host "  Registry:  Configuration.xml (<$objType>$NewName</$objType>)"
	exit 0
}

# --- 2. Collect all source UUIDs so new UUIDs are guaranteed disjoint ---

$sourceUuids = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$usedUuids   = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
Add-1CXmlUuidsToSet -Doc $srcDoc -TargetSet $sourceUuids

foreach ($sf in $srcSubFiles) {
	$rel = $sf.Substring($srcDir.Length + 1)
	$ext = [System.IO.Path]::GetExtension($sf).ToLowerInvariant()
	if ($ext -ne '.xml') { continue }
	$isPredef = $rel -imatch '^Ext[\\/]Predefined\.xml$'
	try {
		$rawHead = [System.IO.File]::ReadAllText($sf, [System.Text.Encoding]::UTF8)
		if (-not $isPredef -and $rawHead -inotmatch '\buuid\s*=|TypeId>|ValueId>|ObjectId>') { continue }
		$tmpDoc = New-Object System.Xml.XmlDocument
		$tmpDoc.PreserveWhitespace = $true
		$tmpDoc.Load($sf)
		Add-1CXmlUuidsToSet -Doc $tmpDoc -TargetSet $sourceUuids -IncludePredefinedIds $isPredef
	} catch {}
}
foreach ($u in $sourceUuids) { [void]$usedUuids.Add($u) }

$specBundle = Get-1CReferencePatternSpecs -ObjType $objType -ObjName $srcName
$srcEol = if (([System.IO.File]::ReadAllText($srcXml)) -notmatch "`r`n") { "`n" } else { "`r`n" }

# --- 3. Perform copy with rollback on error ---

$origCfgBytes = [System.IO.File]::ReadAllBytes($cfgXml)
$dstXmlCreated = $false
$dstDirCreated = $false
$cfgModified = $false

$totalRegenUuids = 0
$selfRefFilesUpdated = 0
$copiedBinaryFiles = 0

try {
	# 3a. Transform and write target main XML
	$dstDoc = New-Object System.Xml.XmlDocument
	$dstDoc.PreserveWhitespace = $true
	$dstDoc.Load($srcXml)

	$dstRootObj = $null
	foreach ($ch in $dstDoc.DocumentElement.ChildNodes) {
		if ($ch.NodeType -eq [System.Xml.XmlNodeType]::Element) { $dstRootObj = $ch; break }
	}
	$dstProps = $null
	foreach ($ch in $dstRootObj.ChildNodes) {
		if ($ch.NodeType -eq [System.Xml.XmlNodeType]::Element -and $ch.LocalName -eq 'Properties') { $dstProps = $ch; break }
	}
	$nameNode = $null
	foreach ($ch in $dstProps.ChildNodes) {
		if ($ch.NodeType -eq [System.Xml.XmlNodeType]::Element -and $ch.LocalName -eq 'Name') { $nameNode = $ch; break }
	}
	if ($nameNode) {
		$nameNode.InnerText = $NewName
	}

	# Synonym: explicit -Synonym or auto-derived from $NewName
	$effectiveSynonym = if ($PSBoundParameters.ContainsKey('Synonym') -and $Synonym -ne '') {
		$Synonym
	} else {
		Split-1CCamelCaseToSynonym $NewName
	}
	if ($effectiveSynonym) {
		Set-1CMetaSynonym -Doc $dstDoc -PropsNode $dstProps -SynonymText $effectiveSynonym
	}

	# Regenerate all UUIDs in object XML (root, GeneratedType TypeId/ValueId, attributes, tabular sections, commands, etc.)
	$totalRegenUuids += Update-1CXmlRegenerateUuids -Doc $dstDoc -UsedSet $usedUuids

	# Update GeneratedType names + structural self-references (Default*Form, InputByString, DataLockFields, MainDataCompositionSchema, CommandParameterType, etc.)
	$mainRefUpdates = Update-1CXmlTextReferences `
		-Doc $dstDoc `
		-XmlSpecs $specBundle.XmlSpecs `
		-OldName $srcName `
		-NewName $NewName `
		-ObjType $objType `
		-SkipDescriptive $true `
		-UpdateGeneratedTypes $true
	if ($mainRefUpdates -gt 0) { $selfRefFilesUpdated++ }

	Save-1CXmlPreservingStyle -Doc $dstDoc -Path $dstXml -DefaultEol $srcEol
	$dstXmlCreated = $true
	$newRootUuid = $dstRootObj.GetAttribute("uuid")

	# 3b. Copy and transform subdirectories (Forms, Templates, Ext, Commands, Tables, Help, ...)
	if ($hasSrcDir) {
		[void][System.IO.Directory]::CreateDirectory($dstDir)
		$dstDirCreated = $true

		foreach ($sf in $srcSubFiles) {
			$rel = $sf.Substring($srcDir.Length + 1)
			$df = Join-Path $dstDir $rel
			$dfParent = Split-Path $df -Parent
			if ($dfParent -and -not (Test-Path -LiteralPath $dfParent -PathType Container)) {
				[void][System.IO.Directory]::CreateDirectory($dfParent)
			}

			$ext = [System.IO.Path]::GetExtension($sf).ToLowerInvariant()
			$isFormDesc     = $rel -imatch '^Forms[\\/][^\\/]+\.xml$'
			$isTemplateDesc = $rel -imatch '^Templates[\\/][^\\/]+\.xml$'
			$isTableDesc    = $rel -imatch '^Tables[\\/][^\\/]+\.xml$'
			$isPredefined   = $rel -imatch '^Ext[\\/]Predefined\.xml$'
			$isManagedForm  = $rel -imatch '^Forms[\\/][^\\/]+[\\/]Ext[\\/]Form\.xml$'
			$isCmdInterface = $rel -imatch '^Ext[\\/]CommandInterface\.xml$'

			if ($ext -eq '.xml') {
				if ($isFormDesc -or $isTemplateDesc -or $isTableDesc -or $isPredefined) {
					$subDoc = New-Object System.Xml.XmlDocument
					$subDoc.PreserveWhitespace = $true
					$subDoc.Load($sf)
					$subEol = if (([System.IO.File]::ReadAllText($sf)) -notmatch "`r`n") { "`n" } else { "`r`n" }
					$totalRegenUuids += Update-1CXmlRegenerateUuids -Doc $subDoc -UsedSet $usedUuids -IncludePredefinedIds $isPredefined
					$uCnt = Update-1CXmlTextReferences -Doc $subDoc -XmlSpecs $specBundle.XmlSpecs -OldName $srcName -NewName $NewName -ObjType $objType -SkipDescriptive $true -UpdateGeneratedTypes $isTableDesc
					if ($uCnt -gt 0) { $selfRefFilesUpdated++ }
					Save-1CXmlPreservingStyle -Doc $subDoc -Path $df -DefaultEol $subEol
				} elseif ($isManagedForm -or $isCmdInterface) {
					# Managed Form.xml and CommandInterface.xml MUST have self-references updated for platform load
					$subDoc = New-Object System.Xml.XmlDocument
					$subDoc.PreserveWhitespace = $true
					$subDoc.Load($sf)
					$subEol = if (([System.IO.File]::ReadAllText($sf)) -notmatch "`r`n") { "`n" } else { "`r`n" }
					$totalRegenUuids += Update-1CXmlRegenerateUuids -Doc $subDoc -UsedSet $usedUuids
					$uCnt = Update-1CXmlTextReferences -Doc $subDoc -XmlSpecs $specBundle.XmlSpecs -OldName $srcName -NewName $NewName -ObjType $objType -SkipDescriptive $true -UpdateGeneratedTypes $false
					if ($uCnt -gt 0) { $selfRefFilesUpdated++ }
					Save-1CXmlPreservingStyle -Doc $subDoc -Path $df -DefaultEol $subEol
				} else {
					# Template.xml (SKD / MXL / HTML / etc.), Ext/Help.xml, Ext/Content.xml, Ext/Flowchart.xml, Ext/Schedule.xml, etc.
					$rawXml = [System.IO.File]::ReadAllText($sf, [System.Text.Encoding]::UTF8)
					$hasXmlUuids = ($rawXml -imatch '\buuid\s*=|TypeId>|ValueId>|ObjectId>')
					$hasSelfRef = (-not $KeepSelfReferences -and $rawXml.IndexOf($srcName, [System.StringComparison]::OrdinalIgnoreCase) -ge 0)
					if ($hasXmlUuids -or $hasSelfRef) {
						$subDoc = New-Object System.Xml.XmlDocument
						$subDoc.PreserveWhitespace = $true
						$subDoc.Load($sf)
						$subEol = if ($rawXml -notmatch "`r`n") { "`n" } else { "`r`n" }
						$regen = if ($hasXmlUuids) { Update-1CXmlRegenerateUuids -Doc $subDoc -UsedSet $usedUuids } else { 0 }
						$totalRegenUuids += $regen
						$uCnt = if ($hasSelfRef) {
							Update-1CXmlTextReferences -Doc $subDoc -XmlSpecs $specBundle.XmlSpecs -OldName $srcName -NewName $NewName -ObjType $objType -SkipDescriptive $true -UpdateGeneratedTypes $false
						} else { 0 }
						if ($uCnt -gt 0 -or $regen -gt 0) {
							if ($uCnt -gt 0) { $selfRefFilesUpdated++ }
							Save-1CXmlPreservingStyle -Doc $subDoc -Path $df -DefaultEol $subEol
						} else {
							Copy-1CFileSafe -Source $sf -Destination $df
						}
					} else {
						Copy-1CFileSafe -Source $sf -Destination $df
					}
				}
			} elseif ($ext -eq '.bsl') {
				$bslMeta = Read-1CTextPreservingMeta -Path $sf
				if (-not $KeepSelfReferences -and $bslMeta.Text.IndexOf($srcName, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
					$rep = Update-1CBslReferences -Text $bslMeta.Text -BslSpecs $specBundle.BslSpecs -NewName $NewName
					if ($rep.ReplacementCount -gt 0) {
						Write-1CTextPreservingMeta -Path $df -Text $rep.Text -HasBom $bslMeta.HasBom
						$selfRefFilesUpdated++
					} else {
						Copy-1CFileSafe -Source $sf -Destination $df
					}
				} else {
					Copy-1CFileSafe -Source $sf -Destination $df
				}
			} else {
				# Binary and asset files (Form.bin, Template.bin, Template.txt, HTML pages, images, etc.)
				Copy-1CFileSafe -Source $sf -Destination $df
				$copiedBinaryFiles++
			}
		}
	}

	# 3c. Register copied object in Configuration.xml
	$regResult = Register-1CChildObjectInConfigXml -ConfigXmlPath $cfgXml -ChildTag $objType -ChildName $NewName
	if ($regResult -eq "added") { $cfgModified = $true }
	if ($regResult -ne "added" -and $regResult -ne "already") {
		throw "Не удалось зарегистрировать <$objType>$NewName</$objType> в Configuration.xml (результат: $regResult)."
	}

	# 3d. Internal UUID collision check: copied object vs source object and intra-copy
	$dstUuidList = New-Object System.Collections.Generic.List[string]
	$checkXmlFiles = New-Object System.Collections.Generic.List[string]
	[void]$checkXmlFiles.Add($dstXml)
	if ($dstDirCreated) {
		foreach ($df in [System.IO.Directory]::EnumerateFiles($dstDir, "*.xml", [System.IO.SearchOption]::AllDirectories)) {
			[void]$checkXmlFiles.Add($df)
		}
	}
	$dstSeen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
	foreach ($xf in $checkXmlFiles) {
		$isPredef = $xf -imatch '[\\/]Ext[\\/]Predefined\.xml$'
		$chkDoc = New-Object System.Xml.XmlDocument
		$chkDoc.PreserveWhitespace = $true
		try { $chkDoc.Load($xf) } catch { continue }
		$localSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
		Add-1CXmlUuidsToSet -Doc $chkDoc -TargetSet $localSet -IncludePredefinedIds $isPredef
		foreach ($u in $localSet) {
			if ($sourceUuids.Contains($u)) {
				throw "Обнаружен неперегенерированный UUID '$u' в '$xf' — совпадает с исходным объектом."
			}
			if (-not $dstSeen.Add($u)) {
				throw "Обнаружен дубликат UUID '$u' внутри скопированного объекта ('$xf')."
			}
		}
	}
} catch {
	$errMsg = $_.Exception.Message
	# Roll back partial copy cleanly
	if ($cfgModified) {
		try { [System.IO.File]::WriteAllBytes($cfgXml, $origCfgBytes) } catch {}
	}
	if ($dstDirCreated -and (Test-Path -LiteralPath $dstDir)) {
		try {
			if ($__hasWinFs) { Remove-1CPathWithLockDiag -Path $dstDir -Recurse -Operation 'откат каталога копии объекта' }
			else { Remove-Item -LiteralPath $dstDir -Recurse -Force }
		} catch {}
	}
	if ($dstXmlCreated -and (Test-Path -LiteralPath $dstXml)) {
		try {
			if ($__hasWinFs) { Remove-1CPathWithLockDiag -Path $dstXml -Operation 'откат XML-файла копии объекта' }
			else { Remove-Item -LiteralPath $dstXml -Force }
		} catch {}
	}
	[Console]::Error.WriteLine("[ERROR] Копирование прервано и откачено: $errMsg")
	exit 1
}

# --- 4. Auto-validate ---

$validateExit = 0
if (-not $NoValidate) {
	$validateExit = Invoke-1CObjectAutoValidate -ToolsRootDir $__toolsRoot -ObjectXmlPath $dstXml
	if ($validateExit -ne 0) {
		[Console]::Error.WriteLine("[ERROR] meta-validate завершился с кодом ${validateExit}: копия создана, но не прошла проверку. Разберите вывод выше перед загрузкой в ИБ.")
	}
}

# --- 5. Summary ---

Write-Host ""
Write-Host "=== meta-copy summary ===" -ForegroundColor Green
Write-Host "  Source:          ${objType}.${srcName}"
Write-Host "  Target:          ${objType}.${NewName}"
Write-Host "  File:            $dstXml"
Write-Host "  New root UUID:   $newRootUuid"
Write-Host "  Regen UUIDs:     $totalRegenUuids (0 collisions with source)"
Write-Host "  Forms copied:    $($formNames.Count)$(if ($ordinaryForms.Count -gt 0) { " (ordinary Form.bin: $($ordinaryForms.Count))" } else { '' })"
Write-Host "  Templates copied:$($templateNames.Count)"
Write-Host "  Self-ref files:  $selfRefFilesUpdated"
Write-Host "  Configuration:   <$objType>$NewName</$objType> ($regResult)"

if ($validateExit -ne 0) { exit $validateExit }
exit 0
