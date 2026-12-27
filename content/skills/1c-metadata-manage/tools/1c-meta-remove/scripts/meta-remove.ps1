# meta-remove v1.19 — Remove metadata object from 1C configuration dump
# Source: https://github.com/Nikolay-Shirokov/cc-1c-skills
# Local: the support guard reads .dev.env SUPPORT_GUARD first (.v8-project.json
# editingAllowedCheck is the fallback) and fails closed on an unreadable
# Ext/ParentConfigurations.bin; other guard errors are reported on stderr.
# Local: reference check uses shared tools/_common/MetadataReferences.ps1
# (case-insensitive BSL/XML matching with identifier boundaries, full derived
# XML type matrix, and root Configuration.xml <Properties> assignments).
# Local: protected kinds ($requireUnreferenced) are never removed while referenced,
# -Force included; an external-source table is matched by its four-part reference.
[CmdletBinding(PositionalBinding=$false)]
param(
	[Parameter(Mandatory)]
	[string]$ConfigDir,

	[Parameter(Mandatory)]
	[string]$Object,

	[switch]$DryRun,

	[switch]$KeepFiles,

	[switch]$Force
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

# --- Shared metadata type maps & reference check engine ---

$__metaRefsHelper = Join-Path $PSScriptRoot '../../_common/MetadataReferences.ps1'
if (-not (Test-Path -LiteralPath $__metaRefsHelper -PathType Leaf)) {
	Write-Host "[ERROR] Shared helper not found: $__metaRefsHelper"
	exit 1
}
. $__metaRefsHelper

$typePluralMap = (Get-1CMetaTypeMaps).TypePluralMap

# --- Resolve paths ---

if (-not [System.IO.Path]::IsPathRooted($ConfigDir)) {
	$ConfigDir = Join-Path (Get-Location).ProviderPath $ConfigDir
}

if (-not (Test-Path $ConfigDir -PathType Container)) {
	Write-Host "[ERROR] Config directory not found: $ConfigDir"
	exit 1
}

# Длинная форма пути: Resolve-Path/параметр могут нести короткое имя 8.3 (NSHIRO~1), а
# перечисление файлов отдаёт длинное (nshirokov) — сравнение путей молча не совпадало.
# Завершающий разделитель сохраняется в FullName и сдвинул бы относительные пути на символ.
$ConfigDir = (Get-Item -LiteralPath $ConfigDir -Force).FullName.TrimEnd('\', '/')

$configXml = Join-Path $ConfigDir "Configuration.xml"
if (-not (Test-Path $configXml)) {
	Write-Host "[ERROR] Configuration.xml not found in: $ConfigDir"
	exit 1
}

# --- Support guard (Ext/ParentConfigurations.bin) ---
# Canon: docs/support-manage.md. Blocks edits of vendor objects "на замке" /
# read-only configs unless allowed. Trigger = bin present; reaction from
# .dev.env SUPPORT_GUARD (deny|warn|off, default deny; .v8-project.json
# editingAllowedCheck stays as the upstream fallback). Fail-closed on an
# unreadable support state (bin exists but cannot be parsed — same reaction);
# other guard errors degrade to allow with a stderr notice.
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

# --- Parse object spec ---

# Таблица внешнего источника — единственный объект с четырёхчастным именем: она лежит не в
# каталоге вида, а внутри источника, и числится в ChildObjects файла источника, не конфигурации.
$edsSource = ""
if ($Object -match '^ExternalDataSource\.([^.]+)\.Table\.(.+)$') {
	$edsSource = $Matches[1]
	$objType = "Table"
	$objName = $Matches[2]
} else {
	$parts = $Object -split "\.", 2
	if ($parts.Count -ne 2 -or -not $parts[0] -or -not $parts[1]) {
		Write-Host "[ERROR] Invalid object format '$Object'. Expected: Type.Name (e.g. Catalog.Товары) or ExternalDataSource.Источник.Table.Таблица"
		exit 1
	}
	$objType = $parts[0]
	$objName = $parts[1]
}

if ($edsSource) {
	$typePlural = Join-Path (Join-Path "ExternalDataSources" $edsSource) "Tables"
} else {
	if (-not $typePluralMap.ContainsKey($objType)) {
		Write-Host "[ERROR] Unknown type '$objType'. Supported: $($typePluralMap.Keys -join ', ')"
		exit 1
	}
	$typePlural = $typePluralMap[$objType]
}

# Реестр, где объект числится: обычно ChildObjects конфигурации, а для таблицы — файл источника.
if ($edsSource) {
	$registryXml = Join-Path (Join-Path $ConfigDir "ExternalDataSources") "$edsSource.xml"
	$registryRoot = "ExternalDataSource"
	$registryLabel = "ExternalDataSources/$edsSource.xml"
	if (-not (Test-Path $registryXml)) {
		Write-Host "[ERROR] External data source '$edsSource' not found: $registryLabel"
		exit 1
	}
} else {
	$registryXml = $configXml
	$registryRoot = "Configuration"
	$registryLabel = "Configuration.xml"
}

Write-Host "=== meta-remove: ${objType}.${objName} ==="
Write-Host ""

if ($DryRun) {
	Write-Host "[DRY-RUN] No changes will be made"
	Write-Host ""
}

$actions = 0
$errors = 0

# Копия из form-remove: одна задача — одна реализация, расходиться им нельзя.
function Remove-NodeWithIndent {
	param([System.Xml.XmlNode]$node)
	$parent = $node.ParentNode
	if (-not $parent) { return }
	$prev = $node.PreviousSibling
	if ($prev -and $prev.NodeType -eq [System.Xml.XmlNodeType]::Whitespace) {
		$parent.RemoveChild($prev) | Out-Null
	}
	$parent.RemoveChild($node) | Out-Null
	# Опустевший контейнер: остаётся отступ-whitespace, и XmlWriter пишет пару
	# <ChildObjects>\n\t\t</ChildObjects>. Платформа пишет только <ChildObjects/>.
	if ($parent.SelectNodes("*").Count -eq 0) { $parent.IsEmpty = $true }
}

function Save-XmlPreservingStyle {
	param([System.Xml.XmlDocument]$doc, [string]$path)

	$encBom = New-Object System.Text.UTF8Encoding($true)
	$settings = New-Object System.Xml.XmlWriterSettings
	$settings.Encoding = $encBom
	$settings.Indent = $false
	$settings.NewLineHandling = [System.Xml.NewLineHandling]::None

	# Через MemoryStream, а не прямо в файл: нужен шаг пост-обработки строки.
	$memStream = New-Object System.IO.MemoryStream
	$writer = [System.Xml.XmlWriter]::Create($memStream, $settings)
	$doc.Save($writer)
	$writer.Flush(); $writer.Close()

	$xmlText = [System.Text.Encoding]::UTF8.GetString($memStream.ToArray())
	$memStream.Close()
	if ($xmlText.Length -gt 0 -and $xmlText[0] -eq [char]0xFEFF) { $xmlText = $xmlText.Substring(1) }
	$xmlText = $xmlText.Replace('encoding="utf-8"', 'encoding="UTF-8"')
	# Пустой элемент: XmlWriter отдаёт `<a />`, Конфигуратор пишет `<a/>`. Внутри
	# CDATA/комментария ` />` может быть содержимым (там `>` не экранируется),
	# поэтому они идут первыми ветками альтернации и возвращаются как есть.
	$xmlText = [regex]::Replace($xmlText, '(?s)<!\[CDATA\[.*?\]\]>|<!--.*?-->|(?<=\S) />', { param($m) if ($m.Value -eq ' />') { '/>' } else { $m.Value } })
	# Целевой перевод строки: стиль файла-назначения — правка наследует его (#44/#46/#47),
	# новый файл получает канон выгрузки CRLF. Зеркало _detect_xml_style в py-порту.
	$targetEol = if ((Test-Path -LiteralPath $path) -and ([System.IO.File]::ReadAllText($path) -notmatch "`r`n")) { "`n" } else { "`r`n" }
	$xmlText = ($xmlText -replace "`r`n", "`n") -replace "`n", $targetEol
	[System.IO.File]::WriteAllText($path, $xmlText, $encBom)
}

# --- План: сбор без изменений ---

# Подсистемы, в составе которых есть объект. $Ref — полная ссылка (у таблицы внешнего
# источника четыре части), сравнение регистронезависимое, как у платформы.
function Find-SubsystemHits {
	param([string]$dir, [string]$Ref)

	$hits = @()
	$xmlFiles = @(Get-ChildItem -LiteralPath $dir -Filter "*.xml" -File -ErrorAction SilentlyContinue)
	foreach ($xmlFile in $xmlFiles) {
		$ssDoc = New-Object System.Xml.XmlDocument
		$ssDoc.PreserveWhitespace = $true
		try { $ssDoc.Load($xmlFile.FullName) } catch { continue }

		$ssNs = New-Object System.Xml.XmlNamespaceManager($ssDoc.NameTable)
		$ssNs.AddNamespace("md", "http://v8.1c.ru/8.3/MDClasses")

		$propsNode = $ssDoc.DocumentElement.SelectSingleNode("md:Subsystem/md:Properties", $ssNs)
		if (-not $propsNode) { continue }
		$contentNode = $propsNode.SelectSingleNode("md:Content", $ssNs)
		if (-not $contentNode) { continue }
		$ssNameNode = $propsNode.SelectSingleNode("md:Name", $ssNs)
		$ssName = if ($ssNameNode) { $ssNameNode.InnerText } else { $xmlFile.BaseName }

		foreach ($item in @($contentNode.ChildNodes)) {
			if ($item.NodeType -ne 'Element') { continue }
			if ($item.InnerText.Trim() -eq $Ref) {
				$hits += @{ Path = $xmlFile.FullName; Rel = $xmlFile.FullName.Substring($ConfigDir.Length + 1); Name = $ssName }
				break
			}
		}

		$childSubsystems = Join-Path (Join-Path $dir $xmlFile.BaseName) "Subsystems"
		if (Test-Path -LiteralPath $childSubsystems -PathType Container) {
			$hits += @(Find-SubsystemHits -dir $childSubsystems -Ref $Ref)
		}
	}
	return $hits
}

function Get-ObjectFileRelPaths {
	param([string]$dir)
	if (-not (Test-Path -LiteralPath $dir)) { return @() }
	return @(Get-ChildItem -LiteralPath $dir -Recurse -File -Force | Sort-Object FullName | ForEach-Object {
		$_.FullName.Substring($ConfigDir.Length + 1)
	})
}

# --- 1. Find object files ---

$typeDir = Join-Path $ConfigDir $typePlural
$objXml = Join-Path $typeDir "$objName.xml"
$objDir = Join-Path $typeDir $objName

# Support guard — removal requires the object be снят-с-поддержки (f1=2).
Assert-EditAllowed $objXml 'removed'

$hasXml = Test-Path $objXml
$hasDir = Test-Path $objDir -PathType Container

if (-not $hasXml -and -not $hasDir) {
	# Check if registered in Configuration.xml before proceeding
	$cfgCheckDoc = New-Object System.Xml.XmlDocument
	$cfgCheckDoc.PreserveWhitespace = $true
	$cfgCheckDoc.Load($registryXml)
	$cfgCheckNs = New-Object System.Xml.XmlNamespaceManager($cfgCheckDoc.NameTable)
	$cfgCheckNs.AddNamespace("md", "http://v8.1c.ru/8.3/MDClasses")
	$cfgCheckNode = $cfgCheckDoc.DocumentElement.SelectSingleNode("md:$registryRoot/md:ChildObjects", $cfgCheckNs)
	$registeredInCfg = $false
	if ($cfgCheckNode) {
		foreach ($child in @($cfgCheckNode.ChildNodes)) {
			if ($child.NodeType -ne 'Element') { continue }
			if ($child.LocalName -eq $objType -and $child.InnerText.Trim() -eq $objName) {
				$registeredInCfg = $true; break
			}
		}
	}
	if (-not $registeredInCfg) {
		Write-Host "[ERROR] Object not found: $typePlural/$objName.xml and not registered in $registryLabel"
		exit 1
	}
	Write-Host "[WARN]  Object files not found: $typePlural/$objName.xml"
	Write-Host "        Proceeding with deregistration only..."
} else {
	if ($hasXml) { Write-Host "[FOUND] $typePlural/$objName.xml" }
	if ($hasDir) {
		$fileCount = @(Get-ChildItem $objDir -Recurse -File).Count
		Write-Host "[FOUND] $typePlural/$objName/ ($fileCount files)"
	}
}

# --- 2. Reference check (shared engine: tools/_common/MetadataReferences.ps1) ---

$targetRef = if ($edsSource) { "ExternalDataSource.$edsSource.Table.$objName" } else { "${objType}.${objName}" }

# Exclude object's own files from search
$excludeDirPrefixes = @()
if ($hasDir) {
	$excludeDirPrefixes += ($objDir.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar)
}
$excludeFile = ""
if ($hasXml) { $excludeFile = $objXml }

$requireUnreferenced = $objType -in @(
	"CommonAttribute", "CommonCommand", "CommonPicture", "FunctionalOption", "FunctionalOptionsParameter",
	"Style", "StyleItem", "PaletteColor", "XDTOPackage", "Subsystem"
)
$objectUuid = if ($requireUnreferenced -and $hasXml) { Get-RootUuid $objXml }
$scanResult = Find-1CMetadataReferences `
	-ConfigDir $ConfigDir `
	-ObjType $objType `
	-ObjName $objName `
	-EdsSource $edsSource `
	-ExcludeFile $excludeFile `
	-ExcludeDirPrefixes $excludeDirPrefixes `
	-IncludeSubsystems:$requireUnreferenced `
	-ObjectUuid $objectUuid

$references = @($scanResult.References)
$formSlotFiles = $scanResult.FormSlotFiles

# Tags of the form slots by file: the shared engine reports a slot as "<Tag>value".
$formSlotTags = @{}
foreach ($ref in $references) {
	if (-not $ref.FormSlot) { continue }
	if (-not $formSlotTags.ContainsKey($ref.FullPath)) { $formSlotTags[$ref.FullPath] = @() }
	$formSlotTags[$ref.FullPath] += [regex]::Match($ref.Pattern, '^<([^>]+)>').Groups[1].Value
}

# --- План удаления (печатается до любых изменений) ---

$objectFiles = if ($hasDir) { @(Get-ObjectFileRelPaths $objDir) } else { @() }
$hasObjRegistration = $false
$planRegDoc = New-Object System.Xml.XmlDocument
$planRegDoc.PreserveWhitespace = $true
$planRegDoc.Load($registryXml)
$planRegNs = New-Object System.Xml.XmlNamespaceManager($planRegDoc.NameTable)
$planRegNs.AddNamespace("md", "http://v8.1c.ru/8.3/MDClasses")
$planChildren = $planRegDoc.DocumentElement.SelectSingleNode("md:$registryRoot/md:ChildObjects", $planRegNs)
if ($planChildren) {
	foreach ($child in @($planChildren.ChildNodes)) {
		if ($child.NodeType -eq 'Element' -and $child.LocalName -eq $objType -and $child.InnerText.Trim() -eq $objName) {
			$hasObjRegistration = $true; break
		}
	}
}

$subsystemsDir = Join-Path $ConfigDir "Subsystems"
$subsystemHits = @()
if (Test-Path -LiteralPath $subsystemsDir -PathType Container) {
	$subsystemHits = @(Find-SubsystemHits -dir $subsystemsDir -Ref $targetRef)
}

Write-Host ""
Write-Host "--- Plan ---"
if (-not $KeepFiles) {
	if ($hasDir) {
		Write-Host "Delete directory: $typePlural/$objName/ ($($objectFiles.Count) file(s))"
		foreach ($relFile in $objectFiles) { Write-Host "  $relFile" }
	}
	if ($hasXml) { Write-Host "Delete file: $typePlural/$objName.xml" }
	if (-not $hasDir -and -not $hasXml) { Write-Host "Delete files: none" }
} else {
	$kept = @()
	if ($hasDir) { $kept += "$typePlural/$objName/ ($($objectFiles.Count) file(s))" }
	if ($hasXml) { $kept += "$typePlural/$objName.xml" }
	Write-Host "Keep files (-KeepFiles): $($kept -join ', ')"
	foreach ($relFile in $objectFiles) { Write-Host "  $relFile" }
}
Write-Host "Modify ${registryLabel}:"
if ($hasObjRegistration) {
	Write-Host "  - remove <$objType>$objName</$objType> from ChildObjects"
} else {
	Write-Host "  - registration not found in ChildObjects"
}
if ($subsystemHits.Count -gt 0) {
	Write-Host "Modify Subsystems:"
	foreach ($hit in ($subsystemHits | Sort-Object { $_.Rel })) {
		Write-Host "  - $($hit.Rel): remove from subsystem '$($hit.Name)'"
	}
}
if ($formSlotFiles.Count -gt 0) {
	Write-Host "Modify form slots (only with -Force):"
	foreach ($slotPath in ($formSlotFiles.Keys | Sort-Object)) {
		Write-Host "  - $($formSlotFiles[$slotPath]): $(@($formSlotTags[$slotPath] | Sort-Object -Unique) -join ', ')"
	}
}

# --- Ссылки и гейт ---

Write-Host ""
Write-Host "--- References ---"
$clearableRefs = @($references | Where-Object { $_.FormSlot })
$unresolvedRefs = @($references | Where-Object { -not $_.FormSlot })
$clearableFiles = @($clearableRefs | ForEach-Object { $_.File } | Sort-Object -Unique)
$unresolvedFiles = @($unresolvedRefs | ForEach-Object { $_.File } | Sort-Object -Unique)
if ($references.Count -gt 0) {
	Write-Host "[WARN]  Found $($references.Count) reference(s) to ${objType}.${objName}:"
	# The whole list: the user decides on it, so nothing is cut off.
	foreach ($grp in ($references | Group-Object { "$($_.File)|$($_.Pattern)|$($_.FormSlot)" } | Sort-Object Name)) {
		$first = $grp.Group[0]
		$suffix = if ($grp.Count -gt 1) { " x$($grp.Count)" } else { "" }
		$class = if ($first.FormSlot -and -not $requireUnreferenced) { "[clearable] $($first.File) — " } else { "[unresolved] $($first.File) — pattern: " }
		Write-Host "  $class$($first.Pattern)$suffix"
	}
	Write-Host ""

	if ($requireUnreferenced) {
		$lead = if ($DryRun) { "[DRY-RUN] Removal would be blocked" } else { "[BLOCKED] Cannot remove, no changes made" }
		Write-Host "${lead}: references to $objType must be resolved first. -Force cannot override this check."
		if ($DryRun) { exit 0 }
		exit 1
	}
	if (-not $Force -and -not $DryRun) {
		Write-Host "[BLOCKED] Removal stopped: $($references.Count) reference(s) found. No changes made."
		if ($clearableRefs.Count -gt 0) {
			Write-Host "-Force would clear $($clearableRefs.Count) form slot reference(s) in: $($clearableFiles -join ', ')"
		}
		if ($unresolvedRefs.Count -gt 0) {
			Write-Host "-Force would NOT fix $($unresolvedRefs.Count) reference(s) (types/BSL/other); they would remain broken in: $($unresolvedFiles -join ', ')"
		}
		Write-Host "Rerun with -Force only after the user confirms this plan,"
		Write-Host "or if the user already approved it in this task."
		exit 1
	}
	if ($Force) {
		$mode = if ($DryRun) { "would" } else { "will" }
		if ($DryRun) {
			Write-Host "[DRY-RUN] With -Force: would proceed despite $($references.Count) reference(s)"
		} else {
			Write-Host "[WARN]  -Force: proceeding despite $($references.Count) reference(s)"
		}
		if ($clearableRefs.Count -gt 0) {
			Write-Host "        $mode clear $($clearableRefs.Count) form slot reference(s) in: $($clearableFiles -join ', ')"
		}
		if ($unresolvedRefs.Count -gt 0) {
			Write-Host "        $mode NOT fix $($unresolvedRefs.Count) reference(s); they $mode remain broken in: $($unresolvedFiles -join ', ')"
		}
	} else {
		Write-Host "[DRY-RUN] Without -Force, removal would be blocked by $($references.Count) reference(s)."
		Write-Host "[DRY-RUN] With -Force: clearable form slots would be cleared; unresolved references would remain broken."
	}
} else {
	Write-Host "[OK]    No references found"
}

# --- 3. Remove from registry ChildObjects (Configuration.xml или файл внешнего источника) ---

Write-Host ""
Write-Host "--- $registryLabel ---"

$xmlDoc = New-Object System.Xml.XmlDocument
$xmlDoc.PreserveWhitespace = $true
$xmlDoc.Load($registryXml)

$ns = New-Object System.Xml.XmlNamespaceManager($xmlDoc.NameTable)
$ns.AddNamespace("md", "http://v8.1c.ru/8.3/MDClasses")
$ns.AddNamespace("v8", "http://v8.1c.ru/8.1/data/core")

$cfgNode = $xmlDoc.DocumentElement.SelectSingleNode("md:$registryRoot", $ns)
if (-not $cfgNode) {
	Write-Host "[ERROR] $registryRoot element not found in $registryLabel"
	$errors++
} else {
	$childObjects = $cfgNode.SelectSingleNode("md:ChildObjects", $ns)
	if ($childObjects) {
		$found = $false
		foreach ($child in @($childObjects.ChildNodes)) {
			if ($child.NodeType -ne 'Element') { continue }
			if ($child.LocalName -eq $objType -and $child.InnerText.Trim() -eq $objName) {
				$found = $true
				if (-not $DryRun) {
					# Remove preceding whitespace if present
					$prev = $child.PreviousSibling
					if ($prev -and $prev.NodeType -eq 'Whitespace') {
						$childObjects.RemoveChild($prev) | Out-Null
					}
					$childObjects.RemoveChild($child) | Out-Null
				}
				if ($DryRun) {
					Write-Host "[DRY]   Would remove <$objType>$objName</$objType> from ChildObjects"
				} else {
					Write-Host "[OK]    Removed <$objType>$objName</$objType> from ChildObjects"
				}
				$actions++
				break
			}
		}
		if (-not $found) {
			Write-Host "[WARN]  <$objType>$objName</$objType> not found in ChildObjects"
		}
	}

	# Save Configuration.xml
	if ($actions -gt 0 -and -not $DryRun) {
		$enc = New-Object System.Text.UTF8Encoding $true
		# Через MemoryStream, а не прямо в файл: нужен шаг пост-обработки строки.
		$settings = New-Object System.Xml.XmlWriterSettings
		$settings.Encoding = $enc
		$settings.Indent = $false
		$settings.NewLineHandling = [System.Xml.NewLineHandling]::None
		$memStream = New-Object System.IO.MemoryStream
		$writer = [System.Xml.XmlWriter]::Create($memStream, $settings)
		$xmlDoc.Save($writer)
		$writer.Flush(); $writer.Close()

		$xmlText = [System.Text.Encoding]::UTF8.GetString($memStream.ToArray())
		$memStream.Close()
		if ($xmlText.Length -gt 0 -and $xmlText[0] -eq [char]0xFEFF) { $xmlText = $xmlText.Substring(1) }
		$xmlText = $xmlText.Replace('encoding="utf-8"', 'encoding="UTF-8"')
		# Пустой элемент: XmlWriter отдаёт `<a />`, Конфигуратор пишет `<a/>`. Внутри
		# CDATA/комментария ` />` может быть содержимым (там `>` не экранируется),
		# поэтому они идут первыми ветками альтернации и возвращаются как есть.
		$xmlText = [regex]::Replace($xmlText, '(?s)<!\[CDATA\[.*?\]\]>|<!--.*?-->|(?<=\S) />', { param($m) if ($m.Value -eq ' />') { '/>' } else { $m.Value } })
		# Целевой перевод строки: стиль файла-назначения — правка наследует его (#44/#46/#47),
		# новый файл получает канон выгрузки CRLF. Зеркало _detect_xml_style в py-порту.
		$targetEol = if ((Test-Path -LiteralPath $registryXml) -and ([System.IO.File]::ReadAllText($registryXml) -notmatch "`r`n")) { "`n" } else { "`r`n" }
		$xmlText = ($xmlText -replace "`r`n", "`n") -replace "`n", $targetEol
		[System.IO.File]::WriteAllText($registryXml, $xmlText, $enc)
		Write-Host "[OK]    $registryLabel saved"
	}
}

# --- 4. Remove from subsystem Content ---

Write-Host ""
Write-Host "--- Subsystems ---"

$subsystemsCleaned = 0
if (-not (Test-Path -LiteralPath $subsystemsDir -PathType Container)) {
	Write-Host "[OK]    No Subsystems directory"
} elseif ($subsystemHits.Count -eq 0) {
	Write-Host "[OK]    Not referenced in any subsystem"
} else {
	foreach ($hit in ($subsystemHits | Sort-Object { $_.Rel })) {
		if ($DryRun) {
			Write-Host "[DRY]   Would remove from subsystem '$($hit.Name)' in $($hit.Rel)"
			$subsystemsCleaned++
			continue
		}
		$ssDoc = New-Object System.Xml.XmlDocument
		$ssDoc.PreserveWhitespace = $true
		$ssDoc.Load($hit.Path)
		$ssNs = New-Object System.Xml.XmlNamespaceManager($ssDoc.NameTable)
		$ssNs.AddNamespace("md", "http://v8.1c.ru/8.3/MDClasses")
		$contentNode = $ssDoc.DocumentElement.SelectSingleNode("md:Subsystem/md:Properties/md:Content", $ssNs)
		$modified = $false
		foreach ($item in @($contentNode.ChildNodes)) {
			if ($item.NodeType -ne 'Element') { continue }
			if ($item.InnerText.Trim() -ne $targetRef) { continue }
			$prev = $item.PreviousSibling
			if ($prev -and $prev.NodeType -eq 'Whitespace') {
				$contentNode.RemoveChild($prev) | Out-Null
			}
			$contentNode.RemoveChild($item) | Out-Null
			$modified = $true
			Write-Host "[OK]    Removed from subsystem '$($hit.Name)' in $($hit.Rel)"
			$subsystemsCleaned++
		}
		if ($modified) { Save-XmlPreservingStyle $ssDoc $hit.Path }
	}
}

# --- 4b. Clear form slots pointing at this object's forms ---

# Только слоты форм: пустой слот легален (164 508 пустых на корпус), поэтому замена
# однозначна. Ссылки на типы и вызовы в .bsl не трогаем — чем их заменить, неизвестно.
if ($formSlotFiles.Count -gt 0) {
	Write-Host ""
	Write-Host "--- Form slots ---"
	foreach ($slotPath in ($formSlotFiles.Keys | Sort-Object)) {
		if ($DryRun) {
			$dryPrefix = if ($Force) { "[DRY]   Would clear form slot(s)" } else { "[DRY]   With -Force would clear form slot(s)" }
			Write-Host "$dryPrefix in $($formSlotFiles[$slotPath]): $(@($formSlotTags[$slotPath] | Sort-Object -Unique) -join ', ')"
			continue
		}
		$slotDoc = New-Object System.Xml.XmlDocument
		$slotDoc.PreserveWhitespace = $true
		$slotDoc.Load($slotPath)
		$isFormFile = $slotDoc.DocumentElement -and $slotDoc.DocumentElement.LocalName -eq "Form"
		$touched = @()
		foreach ($node in @($slotDoc.SelectNodes("//*"))) {
			if ($node.NodeType -ne [System.Xml.XmlNodeType]::Element) { continue }
			if ($node.SelectNodes("*").Count -gt 0) { continue }
			$val = $node.InnerText.Trim()
			if (-not $val) { continue }
			# Сравнение регистронезависимое — как у платформы (в py-порту .lower()).
			if (-not (Test-1CFormSlotValue -Val $val -ObjType $objType -ObjName $objName -TargetRef $targetRef)) { continue }

			$parent = $node.ParentNode
			if ($node.LocalName -eq "Form" -and $parent -and $parent.LocalName -eq "Item") {
				$touched += "$($parent.LocalName)/$($node.LocalName)"
				Remove-NodeWithIndent $parent
			} elseif ($isFormFile) {
				# Внутри Ext/Form.xml пустых <ChoiceForm/> и <SettingsStorage/> нет ни одного —
				# каноничное «не задано» там это отсутствие тега.
				$touched += $node.LocalName
				Remove-NodeWithIndent $node
			} else {
				# IsEmpty, а не InnerText="": Конфигуратор пустых пар не пишет.
				$touched += $node.LocalName
				$node.IsEmpty = $true
			}
		}
		if ($touched.Count -eq 0) {
			Write-Host "[WARN]  Unresolved form slot in $($formSlotFiles[$slotPath]) — not modified"
			continue
		}
		Save-XmlPreservingStyle $slotDoc $slotPath
		Write-Host "[OK]    Cleared in $($formSlotFiles[$slotPath]): $(($touched | Sort-Object -Unique) -join ', ')"
	}
}

if ($unresolvedRefs.Count -gt 0 -and $Force -and -not $DryRun) {
	Write-Host ""
	Write-Host "[WARN]  Unresolved reference(s) were NOT modified and remain broken:"
	foreach ($grp in ($unresolvedRefs | Group-Object { "$($_.File)|$($_.Pattern)" } | Sort-Object Name)) {
		Write-Host "        $($grp.Group[0].File) — pattern: $($grp.Group[0].Pattern)"
	}
}

# --- 5. Delete object files ---

Write-Host ""
Write-Host "--- Files ---"

if (-not $KeepFiles) {
	$__winFs = Join-Path $PSScriptRoot '../../_common/WindowsFs.ps1'
	$__hasWinFs = Test-Path -LiteralPath $__winFs
	if ($__hasWinFs -and -not $DryRun) { . $__winFs }

	if ($hasDir -and -not $DryRun) {
		if ($__hasWinFs) {
			Remove-1CPathWithLockDiag -Path $objDir -Recurse -Operation 'удаление каталога объекта метаданных'
		} else {
			Remove-Item -LiteralPath $objDir -Recurse -Force
		}
		Write-Host "[OK]    Deleted directory: $typePlural/$objName/"
		$actions++
	} elseif ($hasDir) {
		Write-Host "[DRY]   Would delete directory: $typePlural/$objName/"
		$actions++
	}

	if ($hasXml -and -not $DryRun) {
		if ($__hasWinFs) {
			Remove-1CPathWithLockDiag -Path $objXml -Operation 'удаление XML-файла объекта метаданных'
		} else {
			Remove-Item -LiteralPath $objXml -Force
		}
		Write-Host "[OK]    Deleted file: $typePlural/$objName.xml"
		$actions++
	} elseif ($hasXml) {
		Write-Host "[DRY]   Would delete file: $typePlural/$objName.xml"
		$actions++
	}

	if (-not $hasXml -and -not $hasDir) {
		Write-Host "[OK]    No files to delete"
	}
} else {
	Write-Host "[SKIP]  File deletion skipped (-KeepFiles)"
}

# --- Summary ---

Write-Host ""
$totalActions = $actions + $subsystemsCleaned
if ($DryRun) {
	Write-Host "=== Dry run complete: $totalActions actions would be performed ==="
} else {
	Write-Host "=== Done: $totalActions actions performed ($subsystemsCleaned subsystem references removed) ==="
}

if ($errors -gt 0) {
	exit 1
}
exit 0
