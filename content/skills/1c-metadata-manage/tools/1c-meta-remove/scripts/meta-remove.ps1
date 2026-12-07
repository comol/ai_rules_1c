# meta-remove v1.16 — Remove metadata object from 1C configuration dump
# Source: https://github.com/Nikolay-Shirokov/cc-1c-skills
# Local: the support guard reads .dev.env SUPPORT_GUARD first (.v8-project.json
# editingAllowedCheck is the fallback) and fails closed on an unreadable
# Ext/ParentConfigurations.bin; other guard errors are reported on stderr.
# Local: reference check matches BSL/XML case-insensitively with identifier
# boundaries, covers all derived XML types (*Manager, *List, *Selection,
# *RecordSet, etc.), and inspects root Configuration.xml <Properties>
# assignments (DefaultRoles, DefaultLanguage, settings storages, etc.).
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

# --- Type → plural directory mapping ---

$typePluralMap = @{
	"Catalog"                    = "Catalogs"
	"Document"                   = "Documents"
	"Enum"                       = "Enums"
	"Constant"                   = "Constants"
	"InformationRegister"        = "InformationRegisters"
	"AccumulationRegister"       = "AccumulationRegisters"
	"AccountingRegister"         = "AccountingRegisters"
	"CalculationRegister"        = "CalculationRegisters"
	"ChartOfAccounts"            = "ChartsOfAccounts"
	"ChartOfCharacteristicTypes" = "ChartsOfCharacteristicTypes"
	"ChartOfCalculationTypes"    = "ChartsOfCalculationTypes"
	"BusinessProcess"            = "BusinessProcesses"
	"Task"                       = "Tasks"
	"ExchangePlan"               = "ExchangePlans"
	"DocumentJournal"            = "DocumentJournals"
	"Report"                     = "Reports"
	"DataProcessor"              = "DataProcessors"
	"CommonModule"               = "CommonModules"
	"ScheduledJob"               = "ScheduledJobs"
	"EventSubscription"          = "EventSubscriptions"
	"HTTPService"                = "HTTPServices"
	"WebService"                 = "WebServices"
	"DefinedType"                = "DefinedTypes"
	"Role"                       = "Roles"
	"Subsystem"                  = "Subsystems"
	"CommonForm"                 = "CommonForms"
	"CommonTemplate"             = "CommonTemplates"
	"CommonPicture"              = "CommonPictures"
	"CommonAttribute"            = "CommonAttributes"
	"SessionParameter"           = "SessionParameters"
	"FunctionalOption"           = "FunctionalOptions"
	"FunctionalOptionsParameter" = "FunctionalOptionsParameters"
	"Sequence"                   = "Sequences"
	"FilterCriterion"            = "FilterCriteria"
	"SettingsStorage"            = "SettingsStorages"
	"XDTOPackage"                = "XDTOPackages"
	"WSReference"                = "WSReferences"
	"StyleItem"                  = "StyleItems"
	"Language"                   = "Languages"
	"ExternalDataSource"         = "ExternalDataSources"
}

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
$ConfigDir = (Get-Item -LiteralPath $ConfigDir -Force).FullName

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
		Write-Host "[ERROR] Внешний источник '$edsSource' не найден: $registryLabel"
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

# --- 2. Reference check ---

Write-Host ""
Write-Host "--- Reference check ---"

$targetRef = if ($edsSource) { "ExternalDataSource.$edsSource.Table.$objName" } else { "${objType}.${objName}" }

function New-RefPatternRegex {
	param(
		[string]$Pattern,
		[switch]$DisallowLeadingDot,
		[switch]$RequireIdentAfterDot
	)
	$escaped = [regex]::Escape($Pattern)
	$prefix = if ($DisallowLeadingDot) {
		'(?<![\p{L}\p{Nd}_.])'
	} elseif ($Pattern.Length -gt 0 -and $Pattern[0] -match '[\p{L}\p{Nd}_]') {
		'(?<![\p{L}\p{Nd}_])'
	} else {
		''
	}
	$suffix = if ($RequireIdentAfterDot) {
		'(?=[\p{L}_])'
	} elseif ($Pattern.Length -gt 0 -and $Pattern[$Pattern.Length - 1] -match '[\p{L}\p{Nd}_]') {
		'(?![\p{L}\p{Nd}_])'
	} else {
		''
	}
	return New-Object System.Text.RegularExpressions.Regex(
		"$prefix$escaped$suffix",
		[System.Text.RegularExpressions.RegexOptions]::IgnoreCase
	)
}

function Test-FormSlotValue {
	param([string]$Val)
	if (-not $Val) { return $false }
	if ($objType -eq "CommonForm") {
		return $Val.Equals("CommonForm.$objName", [System.StringComparison]::OrdinalIgnoreCase)
	}
	if ($Val.StartsWith("${targetRef}.Form.", [System.StringComparison]::OrdinalIgnoreCase)) {
		return $true
	}
	if ($objType -eq "ExternalDataSource" -and $Val -imatch ("^" + [regex]::Escape("ExternalDataSource.${objName}") + "\.Table\.[^.]+\.Form\.")) {
		return $true
	}
	return $false
}

function Get-ConfigurationPropertyReferences {
	param(
		[string]$XmlPath,
		[string]$RefTarget,
		[object[]]$XmlPatterns,
		$SkipSlotPatterns
	)
	$found = New-Object System.Collections.Generic.List[string]
	$doc = New-Object System.Xml.XmlDocument
	$doc.XmlResolver = $null
	$settings = New-Object System.Xml.XmlReaderSettings
	$settings.DtdProcessing = [System.Xml.DtdProcessing]::Prohibit
	$settings.XmlResolver = $null
	$reader = [System.Xml.XmlReader]::Create($XmlPath, $settings)
	try { $doc.Load($reader) } finally { $reader.Dispose() }

	$nsMgr = New-Object System.Xml.XmlNamespaceManager($doc.NameTable)
	$nsMgr.AddNamespace("md", "http://v8.1c.ru/8.3/MDClasses")
	$propsNode = $doc.DocumentElement.SelectSingleNode("md:Configuration/md:Properties", $nsMgr)
	if (-not $propsNode) { return ,$found.ToArray() }

	# Purely descriptive / scalar configuration properties that never hold metadata references.
	$nonRefProps = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
	foreach ($p in @(
		"Name","Synonym","Comment","Caption","ShortCaption","NamePrefix","Vendor","Version",
		"BriefInformation","DetailedInformation","Copyright",
		"UpdateCatalogAddress","VendorInformationAddress","ConfigurationInformationAddress",
		"ScriptVariant","DefaultRunMode","UsePurposes","IncludeHelpInContents",
		"UseManagedFormInOrdinaryApplication","UseOrdinaryFormInManagedApplication",
		"ConfigurationExtensionCompatibilityMode","ConfigurationExtensionPurpose",
		"KeepMappingToExtendedConfigurationObjectsByIDs","ObjectBelonging",
		"RequiredMobileApplicationPermissions","UsedMobileApplicationFunctionalities",
		"MobileApplicationURLs","AllowedIncomingShareRequestTypes",
		"MainClientApplicationWindowMode","MainClientApplicationWindowInterfaceVariant",
		"ClientApplicationTheme","ClientApplicationWindowsOpenVariant",
		"DataLockControlMode","ObjectAutonumerationMode",
		"ModalityUseMode","SynchronousPlatformExtensionAndAddInCallUseMode",
		"InterfaceCompatibilityMode","Version85InterfaceMigrationMode",
		"DatabaseTablespacesUseMode","CompatibilityMode",
		"MobileApplicationFunctionalities","TextToSpeech"
	)) { [void]$nonRefProps.Add($p) }

	$seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
	foreach ($prop in $propsNode.ChildNodes) {
		if ($prop.NodeType -ne [System.Xml.XmlNodeType]::Element) { continue }
		if ($nonRefProps.Contains($prop.LocalName)) { continue }

		$leaves = @($prop.SelectNodes(".//*[not(*)]"))
		if ($leaves.Count -eq 0) { $leaves = @($prop) }

		foreach ($leaf in $leaves) {
			$val = $leaf.InnerText.Trim()
			if (-not $val) { continue }

			$matchedVal = $false
			if ($val.Equals($RefTarget, [System.StringComparison]::OrdinalIgnoreCase) -or
				$val.StartsWith("$RefTarget.", [System.StringComparison]::OrdinalIgnoreCase)) {
				$matchedVal = $true
			} else {
				foreach ($spec in $XmlPatterns) {
					if ($spec.Regex.IsMatch($val)) { $matchedVal = $true; break }
				}
			}
			if (-not $matchedVal) { continue }

			$patLabel = "<$($prop.LocalName)>$val"
			if ($null -ne $SkipSlotPatterns -and $SkipSlotPatterns.Contains($patLabel)) { continue }
			if ($seen.Add($patLabel)) {
				$found.Add($patLabel)
			}
		}
	}
	return ,$found.ToArray()
}

# Build search patterns based on object type

# Type → derived XML type prefixes (GeneratedType categories + tabular sections)
$typeDerivedPrefixes = @{
	"Catalog"                    = @("CatalogRef","CatalogObject","CatalogManager","CatalogSelection","CatalogList","CatalogTabularSection","CatalogTabularSectionRow")
	"Document"                   = @("DocumentRef","DocumentObject","DocumentManager","DocumentSelection","DocumentList","DocumentTabularSection","DocumentTabularSectionRow")
	"Enum"                       = @("EnumRef","EnumManager","EnumList")
	"Constant"                   = @("ConstantManager","ConstantValueManager","ConstantValueKey")
	"InformationRegister"        = @("InformationRegisterRecord","InformationRegisterManager","InformationRegisterSelection","InformationRegisterList","InformationRegisterRecordSet","InformationRegisterRecordKey","InformationRegisterRecordManager")
	"AccumulationRegister"       = @("AccumulationRegisterRecord","AccumulationRegisterManager","AccumulationRegisterSelection","AccumulationRegisterList","AccumulationRegisterRecordSet","AccumulationRegisterRecordKey")
	"AccountingRegister"         = @("AccountingRegisterRecord","AccountingRegisterManager","AccountingRegisterSelection","AccountingRegisterList","AccountingRegisterRecordSet","AccountingRegisterRecordKey","AccountingRegisterExtDimensions")
	"CalculationRegister"        = @("CalculationRegisterRecord","CalculationRegisterManager","CalculationRegisterSelection","CalculationRegisterList","CalculationRegisterRecordSet","CalculationRegisterRecordKey","RecalculationsManager","RecalculationRecord","RecalculationRecordSet","RecalculationManager")
	"ChartOfAccounts"            = @("ChartOfAccountsRef","ChartOfAccountsObject","ChartOfAccountsManager","ChartOfAccountsSelection","ChartOfAccountsList","ChartOfAccountsExtDimensionTypes","ChartOfAccountsExtDimensionTypesRow","ChartOfAccountsTabularSection","ChartOfAccountsTabularSectionRow")
	"ChartOfCharacteristicTypes" = @("ChartOfCharacteristicTypesRef","ChartOfCharacteristicTypesObject","ChartOfCharacteristicTypesManager","ChartOfCharacteristicTypesSelection","ChartOfCharacteristicTypesList","Characteristic","ChartOfCharacteristicTypesTabularSection","ChartOfCharacteristicTypesTabularSectionRow")
	"ChartOfCalculationTypes"    = @("ChartOfCalculationTypesRef","ChartOfCalculationTypesObject","ChartOfCalculationTypesManager","ChartOfCalculationTypesSelection","ChartOfCalculationTypesList","DisplacingCalculationTypes","DisplacingCalculationTypesRow","BaseCalculationTypes","BaseCalculationTypesRow","LeadingCalculationTypes","LeadingCalculationTypesRow","ChartOfCalculationTypesTabularSection","ChartOfCalculationTypesTabularSectionRow")
	"BusinessProcess"            = @("BusinessProcessRef","BusinessProcessObject","BusinessProcessManager","BusinessProcessSelection","BusinessProcessList","BusinessProcessRoutePointRef","BusinessProcessTabularSection","BusinessProcessTabularSectionRow")
	"Task"                       = @("TaskRef","TaskObject","TaskManager","TaskSelection","TaskList","TaskTabularSection","TaskTabularSectionRow")
	"ExchangePlan"               = @("ExchangePlanRef","ExchangePlanObject","ExchangePlanManager","ExchangePlanSelection","ExchangePlanList","ExchangePlanTabularSection","ExchangePlanTabularSectionRow")
	"DocumentJournal"            = @("DocumentJournalManager","DocumentJournalSelection","DocumentJournalList")
	"Report"                     = @("ReportObject","ReportManager","ReportTabularSection","ReportTabularSectionRow")
	"DataProcessor"              = @("DataProcessorObject","DataProcessorManager","DataProcessorTabularSection","DataProcessorTabularSectionRow")
	"DefinedType"                = @("DefinedType")
	"Sequence"                   = @("SequenceRecord","SequenceManager","SequenceRecordSet")
	"FilterCriterion"            = @("FilterCriterionManager","FilterCriterionList")
	"SettingsStorage"            = @("SettingsStorageManager")
	"WSReference"                = @("WSReferenceManager")
	"ExternalDataSource"         = @(
		"ExternalDataSourceManager","ExternalDataSourceTablesManager","ExternalDataSourceCubesManager",
		"ExternalDataSourceTableManager","ExternalDataSourceTableObject","ExternalDataSourceTableRef",
		"ExternalDataSourceTableList","ExternalDataSourceTableRecord","ExternalDataSourceTableRecordSet",
		"ExternalDataSourceTableRecordKey","ExternalDataSourceTableRecordManager",
		"ExternalDataSourceCubeManager","ExternalDataSourceCubeRecordSet",
		"ExternalDataSourceCubeDimensionTableManager","ExternalDataSourceCubeDimensionTableObject",
		"ExternalDataSourceCubeDimensionTableRef","ExternalDataSourceCubeDimensionTableList",
		"ExternalDataSourceCubeDimensionTableRecord","ExternalDataSourceCubeDimensionTableRecordSet",
		"ExternalDataSourceCubeDimensionTableRecordKey","ExternalDataSourceCubeDimensionTableRecordManager"
	)
}

# Type → Russian derived type prefixes (for Тип("...") in BSL)
$typeRuDerivedPrefixes = @{
	"Catalog"                    = @("СправочникСсылка","СправочникОбъект","СправочникМенеджер","СправочникВыборка","СправочникСписок","СправочникТабличнаяЧасть","СправочникСтрокаТабличнойЧасти")
	"Document"                   = @("ДокументСсылка","ДокументОбъект","ДокументМенеджер","ДокументВыборка","ДокументСписок","ДокументТабличнаяЧасть","ДокументСтрокаТабличнойЧасти")
	"Enum"                       = @("ПеречислениеСсылка","ПеречислениеМенеджер","ПеречислениеСписок")
	"Constant"                   = @("КонстантаМенеджер","КонстантаМенеджерЗначения","КонстантаКлючЗначения")
	"InformationRegister"        = @("РегистрСведенийЗапись","РегистрСведенийМенеджер","РегистрСведенийВыборка","РегистрСведенийСписок","РегистрСведенийНаборЗаписей","РегистрСведенийКлючЗаписи","РегистрСведенийМенеджерЗаписи")
	"AccumulationRegister"       = @("РегистрНакопленияЗапись","РегистрНакопленияМенеджер","РегистрНакопленияВыборка","РегистрНакопленияСписок","РегистрНакопленияНаборЗаписей","РегистрНакопленияКлючЗаписи")
	"AccountingRegister"         = @("РегистрБухгалтерииЗапись","РегистрБухгалтерииМенеджер","РегистрБухгалтерииВыборка","РегистрБухгалтерииСписок","РегистрБухгалтерииНаборЗаписей","РегистрБухгалтерииКлючЗаписи","РегистрБухгалтерииСубконто")
	"CalculationRegister"        = @("РегистрРасчетаЗапись","РегистрРасчетаМенеджер","РегистрРасчетаВыборка","РегистрРасчетаСписок","РегистрРасчетаНаборЗаписей","РегистрРасчетаКлючЗаписи","ПерерасчетыМенеджер","ПерерасчетЗапись","ПерерасчетНаборЗаписей","ПерерасчетМенеджер")
	"ChartOfAccounts"            = @("ПланСчетовСсылка","ПланСчетовОбъект","ПланСчетовМенеджер","ПланСчетовВыборка","ПланСчетовСписок","ВидыСубконтоПланаСчетов","СтрокаВидовСубконтоПланаСчетов","ПланСчетовТабличнаяЧасть","ПланСчетовСтрокаТабличнойЧасти")
	"ChartOfCharacteristicTypes" = @("ПланВидовХарактеристикСсылка","ПланВидовХарактеристикОбъект","ПланВидовХарактеристикМенеджер","ПланВидовХарактеристикВыборка","ПланВидовХарактеристикСписок","Характеристика","ПланВидовХарактеристикТабличнаяЧасть","ПланВидовХарактеристикСтрокаТабличнойЧасти")
	"ChartOfCalculationTypes"    = @("ПланВидовРасчетаСсылка","ПланВидовРасчетаОбъект","ПланВидовРасчетаМенеджер","ПланВидовРасчетаВыборка","ПланВидовРасчетаСписок","ПланВидовРасчетаТабличнаяЧасть","ПланВидовРасчетаСтрокаТабличнойЧасти")
	"BusinessProcess"            = @("БизнесПроцессСсылка","БизнесПроцессОбъект","БизнесПроцессМенеджер","БизнесПроцессВыборка","БизнесПроцессСписок","ТочкаМаршрутаБизнесПроцессаСсылка","БизнесПроцессТабличнаяЧасть","БизнесПроцессСтрокаТабличнойЧасти")
	"Task"                       = @("ЗадачаСсылка","ЗадачаОбъект","ЗадачаМенеджер","ЗадачаВыборка","ЗадачаСписок","ЗадачаТабличнаяЧасть","ЗадачаСтрокаТабличнойЧасти")
	"ExchangePlan"               = @("ПланОбменаСсылка","ПланОбменаОбъект","ПланОбменаМенеджер","ПланОбменаВыборка","ПланОбменаСписок","ПланОбменаТабличнаяЧасть","ПланОбменаСтрокаТабличнойЧасти")
	"DocumentJournal"            = @("ЖурналДокументовМенеджер","ЖурналДокументовВыборка","ЖурналДокументовСписок")
	"Report"                     = @("ОтчетОбъект","ОтчетМенеджер","ОтчетТабличнаяЧасть","ОтчетСтрокаТабличнойЧасти")
	"DataProcessor"              = @("ОбработкаОбъект","ОбработкаМенеджер","ОбработкаТабличнаяЧасть","ОбработкаСтрокаТабличнойЧасти")
	"Sequence"                   = @("ПоследовательностьЗапись","ПоследовательностьМенеджер","ПоследовательностьНаборЗаписей")
	"FilterCriterion"            = @("КритерийОтбораМенеджер","КритерийОтбораСписок")
	"SettingsStorage"            = @("ХранилищеНастроекМенеджер")
	"ExternalDataSource"         = @(
		"ВнешнийИсточникДанныхМенеджер","ВнешнийИсточникДанныхМенеджерТаблиц","ВнешнийИсточникДанныхМенеджерКубов",
		"ВнешнийИсточникДанныхТаблицаМенеджер","ВнешнийИсточникДанныхТаблицаОбъект","ВнешнийИсточникДанныхТаблицаСсылка",
		"ВнешнийИсточникДанныхТаблицаСписок","ВнешнийИсточникДанныхТаблицаЗапись","ВнешнийИсточникДанныхТаблицаНаборЗаписей",
		"ВнешнийИсточникДанныхТаблицаКлючЗаписи","ВнешнийИсточникДанныхТаблицаМенеджерЗаписи"
	)
}

# Type → Russian manager/collection name (used in BSL code: Справочники.Товары)
$typeRuManager = @{
	"Catalog"                    = "Справочники"
	"Document"                   = "Документы"
	"Enum"                       = "Перечисления"
	"Constant"                   = "Константы"
	"InformationRegister"        = "РегистрыСведений"
	"AccumulationRegister"       = "РегистрыНакопления"
	"AccountingRegister"         = "РегистрыБухгалтерии"
	"CalculationRegister"        = "РегистрыРасчета"
	"ChartOfAccounts"            = "ПланыСчетов"
	"ChartOfCharacteristicTypes" = "ПланыВидовХарактеристик"
	"ChartOfCalculationTypes"    = "ПланыВидовРасчета"
	"BusinessProcess"            = "БизнесПроцессы"
	"Task"                       = "Задачи"
	"ExchangePlan"               = "ПланыОбмена"
	"Report"                     = "Отчеты"
	"DataProcessor"              = "Обработки"
	"DocumentJournal"            = "ЖурналыДокументов"
	"CommonModule"               = "ОбщиеМодули"
	"ScheduledJob"               = "РегламентныеЗадания"
	"EventSubscription"          = "ПодпискиНаСобытия"
	"HTTPService"                = "HTTPСервисы"
	"WebService"                 = "WebСервисы"
	"DefinedType"                = "ОпределяемыеТипы"
	"Role"                       = "Роли"
	"Subsystem"                  = "Подсистемы"
	"CommonForm"                 = "ОбщиеФормы"
	"CommonTemplate"             = "ОбщиеМакеты"
	"CommonPicture"              = "ОбщиеКартинки"
	"CommonAttribute"            = "ОбщиеРеквизиты"
	"SessionParameter"           = "ПараметрыСеанса"
	"FunctionalOption"           = "ФункциональныеОпции"
	"FunctionalOptionsParameter" = "ПараметрыФункциональныхОпций"
	"Sequence"                   = "Последовательности"
	"FilterCriterion"            = "КритерииОтбора"
	"SettingsStorage"            = "ХранилищаНастроек"
	"XDTOPackage"                = "ПакетыXDTO"
	"WSReference"                = "WSСсылки"
	"StyleItem"                  = "ЭлементыСтиля"
	"Language"                   = "Языки"
	"ExternalDataSource"         = "ВнешниеИсточникиДанных"
}

# Type → Russian singular metadata name (used in queries, ОткрытьФорму, ПредопределенноеЗначение)
$typeRuSingular = @{
	"Catalog"                    = "Справочник"
	"Document"                   = "Документ"
	"Enum"                       = "Перечисление"
	"Constant"                   = "Константа"
	"InformationRegister"        = "РегистрСведений"
	"AccumulationRegister"       = "РегистрНакопления"
	"AccountingRegister"         = "РегистрБухгалтерии"
	"CalculationRegister"        = "РегистрРасчета"
	"ChartOfAccounts"            = "ПланСчетов"
	"ChartOfCharacteristicTypes" = "ПланВидовХарактеристик"
	"ChartOfCalculationTypes"    = "ПланВидовРасчета"
	"BusinessProcess"            = "БизнесПроцесс"
	"Task"                       = "Задача"
	"ExchangePlan"               = "ПланОбмена"
	"Report"                     = "Отчет"
	"DataProcessor"              = "Обработка"
	"DocumentJournal"            = "ЖурналДокументов"
	"CommonModule"               = "ОбщийМодуль"
	"ScheduledJob"               = "РегламентноеЗадание"
	"EventSubscription"          = "ПодпискаНаСобытие"
	"HTTPService"                = "HTTPСервис"
	"WebService"                 = "WebСервис"
	"DefinedType"                = "ОпределяемыйТип"
	"Role"                       = "Роль"
	"Subsystem"                  = "Подсистема"
	"CommonForm"                 = "ОбщаяФорма"
	"CommonTemplate"             = "ОбщийМакет"
	"CommonPicture"              = "ОбщаяКартинка"
	"CommonAttribute"            = "ОбщийРеквизит"
	"SessionParameter"           = "ПараметрСеанса"
	"FunctionalOption"           = "ФункциональнаяОпция"
	"FunctionalOptionsParameter" = "ПараметрФункциональныхОпций"
	"Sequence"                   = "Последовательность"
	"FilterCriterion"            = "КритерийОтбора"
	"SettingsStorage"            = "ХранилищеНастроек"
	"XDTOPackage"                = "ПакетXDTO"
	"WSReference"                = "WSСсылка"
	"StyleItem"                  = "ЭлементСтиля"
	"Language"                   = "Язык"
	"ExternalDataSource"         = "ВнешнийИсточникДанных"
}

$xmlPatternSpecs = New-Object System.Collections.Generic.List[object]
$bslPatternSpecs = New-Object System.Collections.Generic.List[object]
$xmlSeen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$bslSeen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

function Add-PatternSpec {
	param(
		[string]$Label,
		[System.Text.RegularExpressions.Regex]$Regex,
		[switch]$Xml,
		[switch]$Bsl
	)
	$spec = [pscustomobject]@{ Label = $Label; Regex = $Regex }
	if ($Xml -and $xmlSeen.Add($Label)) { $xmlPatternSpecs.Add($spec) }
	if ($Bsl -and $bslSeen.Add($Label)) { $bslPatternSpecs.Add($spec) }
}

# 1) Derived XML type references: CatalogRef.Name, CatalogManager.Name, InformationRegisterRecordSet.Name, ...
if ($edsSource) {
	foreach ($prefix in @(
		"ExternalDataSourceTableManager","ExternalDataSourceTableObject","ExternalDataSourceTableRef",
		"ExternalDataSourceTableList","ExternalDataSourceTableRecord","ExternalDataSourceTableRecordSet",
		"ExternalDataSourceTableRecordKey","ExternalDataSourceTableRecordManager"
	)) {
		$pat = "$prefix.$edsSource.$objName"
		Add-PatternSpec -Label $pat -Regex (New-RefPatternRegex $pat) -Xml -Bsl
	}
	foreach ($prefix in @(
		"ВнешнийИсточникДанныхТаблицаМенеджер","ВнешнийИсточникДанныхТаблицаОбъект","ВнешнийИсточникДанныхТаблицаСсылка",
		"ВнешнийИсточникДанныхТаблицаСписок","ВнешнийИсточникДанныхТаблицаЗапись","ВнешнийИсточникДанныхТаблицаНаборЗаписей",
		"ВнешнийИсточникДанныхТаблицаКлючЗаписи","ВнешнийИсточникДанныхТаблицаМенеджерЗаписи"
	)) {
		$pat = "$prefix.$edsSource.$objName"
		Add-PatternSpec -Label $pat -Regex (New-RefPatternRegex $pat) -Bsl
	}
} elseif ($typeDerivedPrefixes.ContainsKey($objType)) {
	foreach ($prefix in $typeDerivedPrefixes[$objType]) {
		$pat = "$prefix.$objName"
		Add-PatternSpec -Label $pat -Regex (New-RefPatternRegex $pat) -Xml -Bsl
	}
}

if (-not $edsSource -and $typeRuDerivedPrefixes.ContainsKey($objType)) {
	foreach ($prefix in $typeRuDerivedPrefixes[$objType]) {
		$pat = "$prefix.$objName"
		Add-PatternSpec -Label $pat -Regex (New-RefPatternRegex $pat) -Bsl
	}
}

# 2) BSL & query references: Справочники.Name, Catalogs.Name, Справочник.Name, Catalog.Name
if ($edsSource) {
	foreach ($pat in @(
		"ExternalDataSource.$edsSource.Table.$objName",
		"ExternalDataSources.$edsSource.Tables.$objName",
		"ВнешнийИсточникДанных.$edsSource.Таблица.$objName",
		"ВнешниеИсточникиДанных.$edsSource.Таблицы.$objName"
	)) {
		Add-PatternSpec -Label $pat -Regex (New-RefPatternRegex $pat) -Xml -Bsl
	}
} else {
	$ruMgr = $typeRuManager[$objType]
	if ($ruMgr) {
		$pat = "$ruMgr.$objName"
		Add-PatternSpec -Label $pat -Regex (New-RefPatternRegex $pat) -Xml -Bsl
	}
	$enMgrPat = "$typePlural.$objName"
	Add-PatternSpec -Label $enMgrPat -Regex (New-RefPatternRegex $enMgrPat) -Xml -Bsl

	$ruSing = $typeRuSingular[$objType]
	if ($ruSing) {
		$pat = "$ruSing.$objName"
		Add-PatternSpec -Label $pat -Regex (New-RefPatternRegex $pat) -Xml -Bsl
	}
	Add-PatternSpec -Label $targetRef -Regex (New-RefPatternRegex $targetRef) -Xml -Bsl
}

if ($objType -eq "CommonPicture") {
	foreach ($pat in @("БиблиотекаКартинок.$objName", "PictureLib.$objName")) {
		Add-PatternSpec -Label $pat -Regex (New-RefPatternRegex $pat) -Xml -Bsl
	}
}

if ($objType -eq "StyleItem") {
	$pat = "style:$objName"
	Add-PatternSpec -Label $pat -Regex (New-RefPatternRegex $pat) -Xml
}

# 3) CommonModule: handler tags in XML + method calls in BSL and SKD expressions (ModuleName.Method)
if ($objType -eq "CommonModule") {
	foreach ($tagPat in @("<Handler>$objName.", "<MethodName>$objName.")) {
		Add-PatternSpec -Label $tagPat -Regex (New-RefPatternRegex $tagPat -RequireIdentAfterDot) -Xml
	}
	$modCallPat = "$objName."
	Add-PatternSpec -Label $modCallPat -Regex (New-RefPatternRegex $modCallPat -DisallowLeadingDot -RequireIdentAfterDot) -Xml -Bsl
}

# 4) Global BSL functions taking metadata object name as string literal
$escapedObjName = [regex]::Escape($objName)
if ($objType -eq "CommonTemplate") {
	$re = New-Object System.Text.RegularExpressions.Regex(
		"(?<![\p{L}\p{Nd}_])(?:ПолучитьОбщийМакет|GetCommonTemplate)\s*\(\s*`"$escapedObjName`"\s*\)",
		[System.Text.RegularExpressions.RegexOptions]::IgnoreCase
	)
	Add-PatternSpec -Label "ПолучитьОбщийМакет(`"$objName`")" -Regex $re -Bsl
} elseif ($objType -eq "Role") {
	$re = New-Object System.Text.RegularExpressions.Regex(
		"(?<![\p{L}\p{Nd}_])(?:РольДоступна|IsInRole)\s*\(\s*`"$escapedObjName`"\s*\)",
		[System.Text.RegularExpressions.RegexOptions]::IgnoreCase
	)
	Add-PatternSpec -Label "РольДоступна(`"$objName`")" -Regex $re -Bsl
} elseif ($objType -eq "FunctionalOption") {
	$re = New-Object System.Text.RegularExpressions.Regex(
		"(?<![\p{L}\p{Nd}_])(?:ПолучитьФункциональнуюОпцию|GetFunctionalOption)\s*\(\s*`"$escapedObjName`"\s*\)",
		[System.Text.RegularExpressions.RegexOptions]::IgnoreCase
	)
	Add-PatternSpec -Label "ПолучитьФункциональнуюОпцию(`"$objName`")" -Regex $re -Bsl
}

# Exclude object's own files from search
$excludeDirPrefixes = @()
if ($hasDir) {
	$excludeDirPrefixes += ($objDir.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar)
}
$excludeFile = ""
if ($hasXml) { $excludeFile = $objXml }

# Ссылки на формы удаляемого объекта: слоты вида <DefaultListForm>, <ChoiceForm>,
# элемент начальной страницы. Их, в отличие от типов и вызовов в .bsl,
# можно починить однозначно — пустой слот легален, — поэтому -Force их чистит.
$formSlotInner = if ($objType -eq "CommonForm") {
	[regex]::Escape("CommonForm.${objName}")
} elseif ($objType -eq "ExternalDataSource") {
	[regex]::Escape("ExternalDataSource.${objName}") + "(?:\.Table\.[^<]+)?\.Form\.[^<]+"
} else {
	[regex]::Escape($targetRef) + "\.Form\.[^<]+"
}
$formSlotRe = New-Object System.Text.RegularExpressions.Regex(
	"<([A-Za-z0-9_.]+)>($formSlotInner)</\1>",
	[System.Text.RegularExpressions.RegexOptions]::IgnoreCase
)
$formSlotFiles = @{}

# Search all XML and BSL files
$references = @()
$searchExtensions = @(".xml", ".bsl")

# EnumerateFiles одним проходом, а не Get-ChildItem -Recurse дважды: на ERP (73 904 XML)
# обход обёртками занимает 180 с против 47 с, а проходов было два.
foreach ($filePath in [System.IO.Directory]::EnumerateFiles($ConfigDir, "*.*", [System.IO.SearchOption]::AllDirectories)) {
	$ext = [System.IO.Path]::GetExtension($filePath).ToLowerInvariant()
	if ($searchExtensions -notcontains $ext) { continue }

	# Skip own files (trailing separator prevents Catalogs\Foo from skipping Catalogs\FooBar)
	if ($excludeFile -and $filePath.Equals($excludeFile, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
	if ($excludeDirPrefixes.Count -gt 0) {
		$skip = $false
		foreach ($edPrefix in $excludeDirPrefixes) {
			if ($filePath.StartsWith($edPrefix, [System.StringComparison]::OrdinalIgnoreCase)) { $skip = $true; break }
		}
		if ($skip) { continue }
	}

	$relPath = $filePath.Substring($ConfigDir.Length + 1)
	# Auto-cleaned: ChildObjects в Configuration.xml, ConfigDumpInfo.xml и состав подсистем.
	# Сам Configuration.xml при этом НЕ слепая зона — проверяются и form-слоты (чистятся
	# с -Force), и прочие назначения в <Properties> (DefaultRoles, DefaultLanguage,
	# хранилища настроек, макеты и т.п.).
	$isConfigXml = ($relPath -eq "Configuration.xml")
	$isSubsystemFile = $relPath.StartsWith("Subsystems\", [System.StringComparison]::OrdinalIgnoreCase) -or $relPath.StartsWith("Subsystems/", [System.StringComparison]::OrdinalIgnoreCase)
	if ($relPath -eq "ConfigDumpInfo.xml") { continue }

	$content = [System.IO.File]::ReadAllText($filePath, [System.Text.Encoding]::UTF8)

	# Fast case-insensitive prefilter: every reference pattern contains $objName.
	if ($content.IndexOf($objName, [System.StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }

	$configSlotPatterns = $null
	if ($ext -eq ".xml") {
		$slotMatches = $formSlotRe.Matches($content)
		if ($slotMatches.Count -gt 0) {
			$formSlotFiles[$filePath] = $relPath
			if ($isConfigXml) {
				$configSlotPatterns = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
			}
			foreach ($m in $slotMatches) {
				$slotPat = "<$($m.Groups[1].Value)>$($m.Groups[2].Value)"
				$references += @{ File = $relPath; Pattern = $slotPat; FormSlot = $true }
				if ($null -ne $configSlotPatterns) { [void]$configSlotPatterns.Add($slotPat) }
			}
		}
	}

	if ($isConfigXml) {
		$cfgPropsRefs = Get-ConfigurationPropertyReferences -XmlPath $filePath -RefTarget $targetRef -XmlPatterns $xmlPatternSpecs.ToArray() -SkipSlotPatterns $configSlotPatterns
		foreach ($cRef in @($cfgPropsRefs)) {
			if ($cRef) {
				$references += @{ File = $relPath; Pattern = $cRef }
			}
		}
		continue
	}

	if ($isSubsystemFile) { continue }

	# Общие паттерны ищем в тексте БЕЗ form-слотов: «Catalog.Товары» есть внутри
	# «Catalog.Товары.Form.X», и файл со слотом попадал бы в список дважды. Вырезаем слоты,
	# а не пропускаем файл целиком — иначе настоящая ссылка рядом со слотом осталась бы
	# незамеченной, а её, в отличие от слота, автоматически не починить.
	$contentNoSlots = if ($formSlotFiles.ContainsKey($filePath)) { $formSlotRe.Replace($content, "") } else { $content }

	$activeSpecs = if ($ext -eq ".bsl") { $bslPatternSpecs } else { $xmlPatternSpecs }
	foreach ($spec in $activeSpecs) {
		if ($spec.Regex.IsMatch($contentNoSlots)) {
			$references += @{ File = $relPath; Pattern = $spec.Label }
			break  # one match per file is enough
		}
	}
}

if ($references.Count -gt 0) {
	Write-Host "[WARN]  Found $($references.Count) reference(s) to ${objType}.${objName}:"
	Write-Host ""
	$shown = 0
	foreach ($ref in $references) {
		Write-Host "        $($ref.File)"
		Write-Host "          pattern: $($ref.Pattern)"
		$shown++
		if ($shown -ge 20) {
			$remaining = $references.Count - $shown
			if ($remaining -gt 0) {
				Write-Host "        ... and $remaining more"
			}
			break
		}
	}
	Write-Host ""

	if (-not $Force) {
		Write-Host "[ERROR] Cannot remove: object has $($references.Count) reference(s)."
		Write-Host "        The user decides: fix the references, keep the object, or"
		Write-Host "        re-run with -Force — form references are cleared."
		exit 1
	} else {
		Write-Host "[WARN]  -Force specified, proceeding despite references"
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
				Write-Host "[OK]    Removed <$objType>$objName</$objType> from ChildObjects"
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

$subsystemsDir = Join-Path $ConfigDir "Subsystems"
$subsystemsFound = 0
$subsystemsCleaned = 0

function Remove-FromSubsystems {
	param([string]$dir)

	$xmlFiles = @(Get-ChildItem $dir -Filter "*.xml" -File -ErrorAction SilentlyContinue)
	foreach ($xmlFile in $xmlFiles) {
		$ssDoc = New-Object System.Xml.XmlDocument
		$ssDoc.PreserveWhitespace = $true
		try { $ssDoc.Load($xmlFile.FullName) } catch { continue }

		$ssNs = New-Object System.Xml.XmlNamespaceManager($ssDoc.NameTable)
		$ssNs.AddNamespace("md", "http://v8.1c.ru/8.3/MDClasses")
		$ssNs.AddNamespace("v8", "http://v8.1c.ru/8.1/data/core")

		$ssNode = $ssDoc.DocumentElement.SelectSingleNode("md:Subsystem", $ssNs)
		if (-not $ssNode) { continue }

		$propsNode = $ssNode.SelectSingleNode("md:Properties", $ssNs)
		if (-not $propsNode) { continue }

		$contentNode = $propsNode.SelectSingleNode("md:Content", $ssNs)
		if (-not $contentNode) { continue }

		$ssNameNode = $propsNode.SelectSingleNode("md:Name", $ssNs)
		$ssName = if ($ssNameNode) { $ssNameNode.InnerText } else { $xmlFile.BaseName }

		# Content items are <v8:Value>Type.Name</v8:Value>
		$subTargetRef = $script:targetRef
		$modified = $false

		foreach ($item in @($contentNode.ChildNodes)) {
			if ($item.NodeType -ne 'Element') { continue }
			$val = $item.InnerText.Trim()
			# Content format: "Subsystem.X" or "Catalog.X" etc.
			if ($val -eq $subTargetRef) {
				$script:subsystemsFound++
				if (-not $DryRun) {
					$prev = $item.PreviousSibling
					if ($prev -and $prev.NodeType -eq 'Whitespace') {
						$contentNode.RemoveChild($prev) | Out-Null
					}
					$contentNode.RemoveChild($item) | Out-Null
					$modified = $true
				}
				Write-Host "[OK]    Removed from subsystem '$ssName'"
				$script:subsystemsCleaned++
			}
		}

		if ($modified -and -not $DryRun) {
			$enc = New-Object System.Text.UTF8Encoding $true
			# Через MemoryStream, а не прямо в файл: нужен шаг пост-обработки строки.
			$settings = New-Object System.Xml.XmlWriterSettings
			$settings.Encoding = $enc
			$settings.Indent = $false
			$settings.NewLineHandling = [System.Xml.NewLineHandling]::None
			$memStream = New-Object System.IO.MemoryStream
			$writer = [System.Xml.XmlWriter]::Create($memStream, $settings)
			$ssDoc.Save($writer)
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
			$targetEol = if ((Test-Path -LiteralPath $xmlFile.FullName) -and ([System.IO.File]::ReadAllText($xmlFile.FullName) -notmatch "`r`n")) { "`n" } else { "`r`n" }
			$xmlText = ($xmlText -replace "`r`n", "`n") -replace "`n", $targetEol
			[System.IO.File]::WriteAllText($xmlFile.FullName, $xmlText, $enc)
		}

		# Recurse into child subsystems
		$childDir = Join-Path $dir ($xmlFile.BaseName)
		$childSubsystems = Join-Path $childDir "Subsystems"
		if (Test-Path $childSubsystems -PathType Container) {
			Remove-FromSubsystems -dir $childSubsystems
		}
	}
}

if (Test-Path $subsystemsDir -PathType Container) {
	Remove-FromSubsystems -dir $subsystemsDir
	if ($subsystemsCleaned -eq 0) {
		Write-Host "[OK]    Not referenced in any subsystem"
	}
} else {
	Write-Host "[OK]    No Subsystems directory"
}

# --- 4b. Clear form slots pointing at this object's forms ---

# Только слоты форм: пустой слот легален (164 508 пустых на корпус), поэтому замена
# однозначна. Ссылки на типы и вызовы в .bsl не трогаем — чем их заменить, неизвестно.
if ($formSlotFiles.Count -gt 0) {
	Write-Host ""
	Write-Host "--- Form slots ---"
	foreach ($slotPath in ($formSlotFiles.Keys | Sort-Object)) {
		if ($DryRun) {
			Write-Host "[DRY-RUN] Would clear form slot(s) in $($formSlotFiles[$slotPath])"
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
			if (-not (Test-FormSlotValue $val)) { continue }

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
		if ($touched.Count -eq 0) { continue }
		Save-XmlPreservingStyle $slotDoc $slotPath
		Write-Host "[OK]    Cleared in $($formSlotFiles[$slotPath]): $(($touched | Sort-Object -Unique) -join ', ')"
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
