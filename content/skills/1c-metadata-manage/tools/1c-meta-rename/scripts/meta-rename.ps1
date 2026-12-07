# meta-rename v1.0 — Rename 1C metadata object preserving all UUIDs and updating XML/BSL references
# Local tool of ai_rules_1c (1c-metadata-manage); clean-room implementation.
# Reuses shared reference discovery/rewriting in tools/_common/MetadataReferences.ps1
# (same engine as 1c-meta-remove) and lock-aware file moves in tools/_common/WindowsFs.ps1.
[CmdletBinding(PositionalBinding=$false)]
param(
	[string]$ConfigDir,

	[string]$Object,

	[Alias('Path')]
	[string]$ObjectPath,

	[Parameter(Mandatory)]
	[string]$NewName,

	[string]$Synonym,

	[switch]$SkipReferences,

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

# --- Local helpers (declared before top-level use) ---

$script:GuidRegex = New-Object System.Text.RegularExpressions.Regex(
	'\A[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\z'
)

function Get-1CObjectUuidSnapshot {
	param(
		[string]$MainXmlPath,
		[string]$ObjectDirPath
	)
	$set = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
	$files = New-Object System.Collections.Generic.List[string]
	if (Test-Path -LiteralPath $MainXmlPath -PathType Leaf) { [void]$files.Add($MainXmlPath) }
	if ($ObjectDirPath -and (Test-Path -LiteralPath $ObjectDirPath -PathType Container)) {
		foreach ($xf in [System.IO.Directory]::EnumerateFiles($ObjectDirPath, "*.xml", [System.IO.SearchOption]::AllDirectories)) {
			[void]$files.Add($xf)
		}
	}
	foreach ($xf in $files) {
		$isPredef = $xf -imatch '[\\/]Ext[\\/]Predefined\.xml$'
		$doc = New-Object System.Xml.XmlDocument
		$doc.PreserveWhitespace = $true
		try { $doc.Load($xf) } catch { continue }
		foreach ($attr in $doc.SelectNodes('//@uuid')) {
			$v = $attr.Value.Trim()
			if ($script:GuidRegex.IsMatch($v)) { [void]$set.Add($v) }
		}
		foreach ($el in $doc.SelectNodes("//*[local-name()='TypeId' or local-name()='ValueId' or local-name()='ObjectId']")) {
			$v = $el.InnerText.Trim()
			if ($script:GuidRegex.IsMatch($v)) { [void]$set.Add($v) }
		}
		if ($isPredef) {
			foreach ($attr in $doc.SelectNodes("//*[local-name()='Item']/@id")) {
				$v = $attr.Value.Trim()
				if ($script:GuidRegex.IsMatch($v)) { [void]$set.Add($v) }
			}
		}
	}
	return ,$set
}

function Move-1CPathCaseSafe {
	param(
		[Parameter(Mandatory)][string]$Source,
		[Parameter(Mandatory)][string]$Destination,
		[switch]$IsDirectory,
		[bool]$CaseOnly,
		[string]$Operation
	)
	if ($CaseOnly) {
		$tmpPath = "${Source}.__rename_tmp_" + [guid]::NewGuid().ToString('N').Substring(0, 8)
		if ($__hasWinFs) {
			Move-1CPathWithLockDiag -Source $Source -Destination $tmpPath -IsDirectory:$IsDirectory -Operation $Operation
			Move-1CPathWithLockDiag -Source $tmpPath -Destination $Destination -IsDirectory:$IsDirectory -Operation $Operation
		} else {
			if ($IsDirectory) {
				[System.IO.Directory]::Move($Source, $tmpPath)
				[System.IO.Directory]::Move($tmpPath, $Destination)
			} else {
				[System.IO.File]::Move($Source, $tmpPath)
				[System.IO.File]::Move($tmpPath, $Destination)
			}
		}
	} else {
		if ($__hasWinFs) {
			Move-1CPathWithLockDiag -Source $Source -Destination $Destination -IsDirectory:$IsDirectory -Operation $Operation
		} else {
			if ($IsDirectory) { [System.IO.Directory]::Move($Source, $Destination) }
			else { [System.IO.File]::Move($Source, $Destination) }
		}
	}
}

# --- 1. Validate inputs and resolve source object ---

if (-not (Test-1CIdentifier $NewName)) {
	[Console]::Error.WriteLine("[ERROR] Недопустимое новое имя объекта (-NewName): '$NewName'. Ожидается идентификатор 1С (латиница или кириллица, цифры, подчёркивание, не начинается с цифры, до 128 символов, не зарезервированное имя устройства Windows). Ничего не изменено.")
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
$oldName    = $target.ObjName
$typePlural = $target.TypePlural
$srcXml     = $target.ObjXml
$srcDir     = $target.ObjDir
$oldRef     = "${objType}.${oldName}"
$newRef     = "${objType}.${NewName}"

if ($oldName -ceq $NewName) {
	[Console]::Error.WriteLine("[ERROR] Новое имя '$NewName' совпадает с текущим '$oldName'. Ничего не изменено.")
	exit 1
}

if (-not (Test-Path -LiteralPath $srcXml -PathType Leaf)) {
	[Console]::Error.WriteLine("[ERROR] Исходный объект не найден: $typePlural/$oldName.xml")
	exit 1
}

$isCaseOnlyRename = $oldName.Equals($NewName, [System.StringComparison]::OrdinalIgnoreCase)
$typeDir = Split-Path $srcXml -Parent
$dstXml  = Join-Path $typeDir "$NewName.xml"
$dstDir  = Join-Path $typeDir $NewName
$hasSrcDir = Test-Path -LiteralPath $srcDir -PathType Container

if (-not $isCaseOnlyRename) {
	if (Test-Path -LiteralPath $dstXml) {
		[Console]::Error.WriteLine("[ERROR] Целевой файл уже существует: $typePlural/$NewName.xml. Ничего не изменено.")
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
}

# Parse source XML and validate structure + non-adopted state before any writes
$checkDoc = New-Object System.Xml.XmlDocument
$checkDoc.PreserveWhitespace = $true
try {
	$checkDoc.Load($srcXml)
} catch {
	[Console]::Error.WriteLine("[ERROR] Не удалось разобрать XML объекта '$srcXml': $($_.Exception.Message)")
	exit 1
}

$checkRoot = $null
if ($checkDoc.DocumentElement -and $checkDoc.DocumentElement.LocalName -eq 'MetaDataObject') {
	foreach ($ch in $checkDoc.DocumentElement.ChildNodes) {
		if ($ch.NodeType -eq [System.Xml.XmlNodeType]::Element) { $checkRoot = $ch; break }
	}
}
if (-not $checkRoot -or $checkRoot.LocalName -cne $objType) {
	[Console]::Error.WriteLine("[ERROR] Некорректный корневой элемент в '$srcXml' (ожидался '$objType').")
	exit 1
}
$origRootUuid = $checkRoot.GetAttribute("uuid")
if (-not $origRootUuid) {
	[Console]::Error.WriteLine("[ERROR] В '$srcXml' отсутствует атрибут uuid у корневого элемента <$objType>.")
	exit 1
}

$checkProps = $null
foreach ($ch in $checkRoot.ChildNodes) {
	if ($ch.NodeType -eq [System.Xml.XmlNodeType]::Element -and $ch.LocalName -eq 'Properties') { $checkProps = $ch; break }
}
if (-not $checkProps) {
	[Console]::Error.WriteLine("[ERROR] В '$srcXml' отсутствует блок <Properties>.")
	exit 1
}
foreach ($ch in $checkProps.ChildNodes) {
	if ($ch.NodeType -eq [System.Xml.XmlNodeType]::Element -and $ch.LocalName -eq 'ObjectBelonging' -and $ch.InnerText.Trim() -ieq 'Adopted') {
		[Console]::Error.WriteLine("[ERROR] Нельзя переименовать заимствованный объект расширения (ObjectBelonging=Adopted): $oldRef. Ничего не изменено.")
		exit 1
	}
}

# Support guard: locked vendor objects and read-only configs cannot be renamed
Assert-EditAllowed $srcXml 'editable'

# Pre-check validator existence before mutating anything
if (-not $NoValidate -and -not $DryRun) {
	try {
		[void](Invoke-1CObjectAutoValidate -ToolsRootDir $__toolsRoot -ObjectXmlPath $dstXml -CheckExistsOnly)
	} catch {
		[Console]::Error.WriteLine("[ERROR] $($_.Exception.Message)")
		exit 1
	}
}

# --- 2. Reference discovery via shared engine (same scanner as 1c-meta-remove) ---

$excludeDirPrefixes = @()
if ($hasSrcDir) {
	$excludeDirPrefixes += ($srcDir.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar)
}

$scan = Find-1CMetadataReferences `
	-ConfigDir $cfgDir `
	-ObjType $objType `
	-ObjName $oldName `
	-ExcludeFile $srcXml `
	-ExcludeDirPrefixes $excludeDirPrefixes `
	-IncludeSubsystems

$configDumpInfoPath = Join-Path $cfgDir "ConfigDumpInfo.xml"
$hasConfigDumpInfo = Test-Path -LiteralPath $configDumpInfoPath -PathType Leaf

Write-Host "=== meta-rename: $oldRef -> $newRef ==="
Write-Host "  Preserved UUID: $origRootUuid"
Write-Host ""

if ($DryRun) {
	Write-Host "[DRY-RUN] No changes will be made"
	Write-Host "  Rename file:    $typePlural/$oldName.xml -> $typePlural/$NewName.xml"
	if ($hasSrcDir) {
		Write-Host "  Rename dir:     $typePlural/$oldName/ -> $typePlural/$NewName/"
	}
	Write-Host "  Configuration:  <$objType>$oldName</$objType> -> <$objType>$NewName</$objType>$(if ($scan.ConfigXmlHasPropRefs) { ' (+ <Properties> slots)' } else { '' })"
	Write-Host "  External XML:   $($scan.MatchedXmlFiles.Count) file(s)"
	Write-Host "  External BSL:   $($scan.MatchedBslFiles.Count) file(s)"
	if ($scan.References.Count -gt 0) {
		Write-Host ""
		Write-Host "--- References found ($($scan.References.Count)) ---"
		$shown = 0
		foreach ($ref in $scan.References) {
			Write-Host "  $($ref.File)  [$($ref.Pattern)]"
			$shown++
			if ($shown -ge 30) {
				$rem = $scan.References.Count - $shown
				if ($rem -gt 0) { Write-Host "  ... and $rem more" }
				break
			}
		}
	}
	exit 0
}

# Capture complete UUID snapshot before rename so we can prove 100% preservation after
$uuidsBefore = Get-1CObjectUuidSnapshot -MainXmlPath $srcXml -ObjectDirPath $srcDir

# --- 3. Move object XML and directory (with lock diagnostics & rollback if dir move fails) ---

$xmlMoved = $false
try {
	Move-1CPathCaseSafe -Source $srcXml -Destination $dstXml -CaseOnly $isCaseOnlyRename -Operation 'переименование XML-файла объекта метаданных'
	$xmlMoved = $true
	if ($hasSrcDir) {
		Move-1CPathCaseSafe -Source $srcDir -Destination $dstDir -IsDirectory -CaseOnly $isCaseOnlyRename -Operation 'переименование каталога объекта метаданных'
	}
} catch {
	$moveErr = $_.Exception.Message
	if ($xmlMoved -and (Test-Path -LiteralPath $dstXml)) {
		try {
			Move-1CPathCaseSafe -Source $dstXml -Destination $srcXml -CaseOnly $isCaseOnlyRename -Operation 'откат переименования XML-файла'
		} catch {}
	}
	[Console]::Error.WriteLine("[ERROR] Не удалось переименовать файлы объекта: $moveErr")
	exit 1
}

# --- 4..8. Update own XML, subfiles, Configuration.xml, external XML/BSL, ConfigDumpInfo.xml ---
# Files on disk have already been moved in step 3; wrap steps 4..8 in try/catch so any
# failure (locked file, unreadable XML, I/O error) explicitly reports the partial state
# and which stages already completed.

$ownXmlFilesUpdated = 0
$ownBslFilesUpdated = 0
$cfgChildUpdated = $false
$cfgPropUpdates = 0
$extXmlFilesUpdated = New-Object System.Collections.Generic.List[string]
$extBslFilesUpdated = New-Object System.Collections.Generic.List[string]
$subsystemFilesUpdated = New-Object System.Collections.Generic.List[string]
$dumpInfoUpdated = 0
$completedStages = New-Object System.Collections.Generic.List[string]
[void]$completedStages.Add("файлы объекта переименованы ($oldRef -> $newRef)")
$currentPhase = "обновление собственного XML ($dstXml)"

try {
	# --- 4. Update own object XML (preserving every UUID) ---

	$objDoc = New-Object System.Xml.XmlDocument
	$objDoc.PreserveWhitespace = $true
	$objDoc.Load($dstXml)

	$objRootEl = $null
	foreach ($ch in $objDoc.DocumentElement.ChildNodes) {
		if ($ch.NodeType -eq [System.Xml.XmlNodeType]::Element) { $objRootEl = $ch; break }
	}
	$objPropsEl = $null
	foreach ($ch in $objRootEl.ChildNodes) {
		if ($ch.NodeType -eq [System.Xml.XmlNodeType]::Element -and $ch.LocalName -eq 'Properties') { $objPropsEl = $ch; break }
	}
	foreach ($ch in $objPropsEl.ChildNodes) {
		if ($ch.NodeType -eq [System.Xml.XmlNodeType]::Element -and $ch.LocalName -eq 'Name') {
			$ch.InnerText = $NewName
			break
		}
	}
	if ($PSBoundParameters.ContainsKey('Synonym') -and $Synonym -ne '') {
		Set-1CMetaSynonym -Doc $objDoc -PropsNode $objPropsEl -SynonymText $Synonym
	}

	# Update GeneratedType names + own self-references (Default*Form, InputByString, DataLockFields, CommandParameterType, etc.)
	$ownXmlReplacements = Update-1CXmlTextReferences `
		-Doc $objDoc `
		-XmlSpecs $scan.XmlSpecs `
		-OldName $oldName `
		-NewName $NewName `
		-ObjType $objType `
		-SkipDescriptive $true `
		-UpdateGeneratedTypes $true

	Save-1CXmlPreservingStyle -Doc $objDoc -Path $dstXml
	[void]$completedStages.Add("обновлён собственный XML")

	# --- 5. Update own directory files (Forms, Templates, Ext/*.bsl, Commands, Ext/CommandInterface.xml) ---

	if ($hasSrcDir -and (Test-Path -LiteralPath $dstDir -PathType Container)) {
		foreach ($ownFile in [System.IO.Directory]::EnumerateFiles($dstDir, "*.*", [System.IO.SearchOption]::AllDirectories)) {
			$ext = [System.IO.Path]::GetExtension($ownFile).ToLowerInvariant()
			$ownRel = $ownFile.Substring($cfgDir.Length + 1)
			if ($ext -eq '.xml') {
				$currentPhase = "обновление собственного XML-файла ($ownRel)"
				$raw = [System.IO.File]::ReadAllText($ownFile, [System.Text.Encoding]::UTF8)
				if ($raw.IndexOf($oldName, [System.StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
				$subDoc = New-Object System.Xml.XmlDocument
				$subDoc.PreserveWhitespace = $true
				try { $subDoc.Load($ownFile) } catch [System.Xml.XmlException] {
					Write-Host "[WARN]  Не удалось разобрать XML '$ownRel': $($_.Exception.Message) — файл пропущен" -ForegroundColor Yellow
					continue
				}
				$isTableDesc = ($ownFile -imatch '[\\/]Tables[\\/][^\\/]+\.xml$')
				$cnt = Update-1CXmlTextReferences `
					-Doc $subDoc `
					-XmlSpecs $scan.XmlSpecs `
					-OldName $oldName `
					-NewName $NewName `
					-ObjType $objType `
					-SkipDescriptive $true `
					-UpdateGeneratedTypes $isTableDesc
				if ($cnt -gt 0) {
					Save-1CXmlPreservingStyle -Doc $subDoc -Path $ownFile
					$ownXmlFilesUpdated++
				}
			} elseif ($ext -eq '.bsl' -and -not $SkipReferences) {
				$currentPhase = "обновление собственного BSL-файла ($ownRel)"
				$bslMeta = Read-1CTextPreservingMeta -Path $ownFile
				if ($bslMeta.Text.IndexOf($oldName, [System.StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
				$rep = Update-1CBslReferences -Text $bslMeta.Text -BslSpecs $scan.BslSpecs -NewName $NewName
				if ($rep.ReplacementCount -gt 0) {
					Write-1CTextPreservingMeta -Path $ownFile -Text $rep.Text -HasBom $bslMeta.HasBom
					$ownBslFilesUpdated++
				}
			}
		}
		if ($ownXmlFilesUpdated -gt 0 -or $ownBslFilesUpdated -gt 0) {
			[void]$completedStages.Add("обновлены собственные подфайлы (XML=$ownXmlFilesUpdated, BSL=$ownBslFilesUpdated)")
		}
	}

	# --- 6. Update Configuration.xml (<ChildObjects> in-place + <Properties> assignments) ---

	$currentPhase = "обновление Configuration.xml"
	$cfgDoc = New-Object System.Xml.XmlDocument
	$cfgDoc.PreserveWhitespace = $true
	$cfgDoc.Load($cfgXml)
	$cfgNs = New-Object System.Xml.XmlNamespaceManager($cfgDoc.NameTable)
	$cfgNs.AddNamespace("md", "http://v8.1c.ru/8.3/MDClasses")

	$childObjectsNode = $cfgDoc.DocumentElement.SelectSingleNode("md:Configuration/md:ChildObjects", $cfgNs)
	if ($childObjectsNode) {
		foreach ($ch in $childObjectsNode.ChildNodes) {
			if ($ch.NodeType -ne [System.Xml.XmlNodeType]::Element) { continue }
			if ($ch.LocalName -ceq $objType -and $ch.InnerText.Trim().Equals($oldName, [System.StringComparison]::OrdinalIgnoreCase)) {
				$ch.InnerText = $NewName
				$cfgChildUpdated = $true
				break
			}
		}
	}

	if (-not $SkipReferences) {
		$cfgPropUpdates = Update-1CConfigurationPropertiesReferences `
			-Doc $cfgDoc `
			-XmlSpecs $scan.XmlSpecs `
			-OldRef $oldRef `
			-NewRef $newRef `
			-OldName $oldName `
			-NewName $NewName
	}

	if ($cfgChildUpdated -or $cfgPropUpdates -gt 0) {
		Save-1CXmlPreservingStyle -Doc $cfgDoc -Path $cfgXml
		[void]$completedStages.Add("обновлён Configuration.xml (ChildObjects=$cfgChildUpdated, Properties=$cfgPropUpdates)")
	}

	# --- 7. Update external XML and BSL references (discovered by shared scanner) ---

	foreach ($xmlPath in $scan.MatchedXmlFiles) {
		if (-not (Test-Path -LiteralPath $xmlPath -PathType Leaf)) { continue }
		$relPath = $xmlPath.Substring($cfgDir.Length + 1)
		$isSub = $relPath.StartsWith("Subsystems\", [System.StringComparison]::OrdinalIgnoreCase) -or $relPath.StartsWith("Subsystems/", [System.StringComparison]::OrdinalIgnoreCase)
		if ($SkipReferences -and -not $isSub) { continue }

		$currentPhase = "обновление внешнего XML ($relPath)"
		$extDoc = New-Object System.Xml.XmlDocument
		$extDoc.PreserveWhitespace = $true
		try { $extDoc.Load($xmlPath) } catch [System.Xml.XmlException] {
			Write-Host "[WARN]  Не удалось разобрать XML '$relPath': $($_.Exception.Message) — файл пропущен" -ForegroundColor Yellow
			continue
		}

		$cnt = Update-1CXmlTextReferences `
			-Doc $extDoc `
			-XmlSpecs $scan.XmlSpecs `
			-OldName $oldName `
			-NewName $NewName `
			-ObjType $objType `
			-SkipDescriptive $true `
			-UpdateGeneratedTypes $false
		if ($cnt -gt 0) {
			Save-1CXmlPreservingStyle -Doc $extDoc -Path $xmlPath
			if ($isSub) { [void]$subsystemFilesUpdated.Add($relPath) }
			else { [void]$extXmlFilesUpdated.Add($relPath) }
		}
	}

	if (-not $SkipReferences) {
		foreach ($bslPath in $scan.MatchedBslFiles) {
			if (-not (Test-Path -LiteralPath $bslPath -PathType Leaf)) { continue }
			$relPath = $bslPath.Substring($cfgDir.Length + 1)
			$currentPhase = "обновление внешнего BSL ($relPath)"
			$bslMeta = Read-1CTextPreservingMeta -Path $bslPath
			$rep = Update-1CBslReferences -Text $bslMeta.Text -BslSpecs $scan.BslSpecs -NewName $NewName
			if ($rep.ReplacementCount -gt 0) {
				Write-1CTextPreservingMeta -Path $bslPath -Text $rep.Text -HasBom $bslMeta.HasBom
				[void]$extBslFilesUpdated.Add($relPath)
			}
		}
	}
	if ($subsystemFilesUpdated.Count -gt 0 -or $extXmlFilesUpdated.Count -gt 0 -or $extBslFilesUpdated.Count -gt 0) {
		[void]$completedStages.Add("обновлены внешние ссылки (подсистемы=$($subsystemFilesUpdated.Count), XML=$($extXmlFilesUpdated.Count), BSL=$($extBslFilesUpdated.Count))")
	}

	# --- 8. Update ConfigDumpInfo.xml (preserve ids, update object name prefix) ---

	if ($hasConfigDumpInfo) {
		$currentPhase = "обновление ConfigDumpInfo.xml"
		$diRaw = [System.IO.File]::ReadAllText($configDumpInfoPath, [System.Text.Encoding]::UTF8)
		if ($diRaw.IndexOf($oldName, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
			$diDoc = New-Object System.Xml.XmlDocument
			$diDoc.PreserveWhitespace = $true
			try {
				$diDoc.Load($configDumpInfoPath)
				$diRe = New-Object System.Text.RegularExpressions.Regex(
					"^$([regex]::Escape($oldRef))(?<rest>(?:\..+)?)$",
					[System.Text.RegularExpressions.RegexOptions]::IgnoreCase
				)
				foreach ($mdEl in $diDoc.SelectNodes("//*[local-name()='Metadata']")) {
					$n = $mdEl.GetAttribute("name")
					if (-not $n) { continue }
					$m = $diRe.Match($n)
					if ($m.Success) {
						$mdEl.SetAttribute("name", $newRef + $m.Groups['rest'].Value)
						$dumpInfoUpdated++
					}
				}
				if ($dumpInfoUpdated -gt 0) {
					Save-1CXmlPreservingStyle -Doc $diDoc -Path $configDumpInfoPath
					[void]$completedStages.Add("обновлён ConfigDumpInfo.xml ($dumpInfoUpdated записей)")
				}
			} catch {
				Write-Host "[WARN]  Не удалось обновить ConfigDumpInfo.xml: $($_.Exception.Message)" -ForegroundColor Yellow
			}
		}
	}
} catch {
	$stageSummary = $completedStages -join '; '
	[Console]::Error.WriteLine("[ERROR] Переименование $oldRef -> $newRef прервано на этапе '$currentPhase': $($_.Exception.Message)")
	[Console]::Error.WriteLine("[WARN]  Выгрузка находится в ЧАСТИЧНО ОБНОВЛЁННОМ состоянии. Уже выполнено: $stageSummary.")
	[Console]::Error.WriteLine("        Проверьте git status / git diff, устраните причину сбоя (например, блокировку файла) и завершите обновление ссылок или откатите изменения.")
	exit 1
}

# --- 9. Assert 100% UUID preservation ---

$uuidsAfter = Get-1CObjectUuidSnapshot -MainXmlPath $dstXml -ObjectDirPath $dstDir
$finalRootUuid = Get-RootUuid $dstXml
if ($finalRootUuid -ine $origRootUuid -or -not $uuidsBefore.SetEquals($uuidsAfter)) {
	[Console]::Error.WriteLine("[ERROR] Нарушена инвариантность UUID при переименовании (было $($uuidsBefore.Count), стало $($uuidsAfter.Count), корень: $origRootUuid -> $finalRootUuid).")
	exit 1
}

# --- 10. Auto-validate ---

$validateExit = 0
if (-not $NoValidate) {
	$validateExit = Invoke-1CObjectAutoValidate -ToolsRootDir $__toolsRoot -ObjectXmlPath $dstXml
	if ($validateExit -ne 0) {
		[Console]::Error.WriteLine("[ERROR] meta-validate завершился с кодом ${validateExit}: объект переименован, но не прошёл проверку. Разберите вывод выше перед загрузкой в ИБ.")
	}
}

# --- 11. Summary ---

Write-Host ""
Write-Host "=== meta-rename summary ===" -ForegroundColor Green
Write-Host "  Renamed:         $oldRef -> $newRef"
Write-Host "  File:            $dstXml"
Write-Host "  Preserved UUID:  $origRootUuid (all $($uuidsAfter.Count) object/child/form/template UUIDs intact)"
Write-Host "  Configuration:   ChildObjects=$(if ($cfgChildUpdated) { 'updated' } else { 'unchanged' }), Properties slots=$cfgPropUpdates"
Write-Host "  Own subfiles:    XML=$ownXmlFilesUpdated, BSL=$ownBslFilesUpdated"
Write-Host "  Subsystems:      $($subsystemFilesUpdated.Count) file(s)"
Write-Host "  External XML:    $($extXmlFilesUpdated.Count) file(s)"
Write-Host "  External BSL:    $($extBslFilesUpdated.Count) file(s)"
if ($dumpInfoUpdated -gt 0) {
	Write-Host "  ConfigDumpInfo:  $dumpInfoUpdated entry(ies) updated"
}
if ($SkipReferences -and ($scan.MatchedXmlFiles.Count -gt $subsystemFilesUpdated.Count -or $scan.MatchedBslFiles.Count -gt 0)) {
	Write-Host "  [WARN]           -SkipReferences specified: external XML/BSL references were NOT rewritten" -ForegroundColor Yellow
}

if ($validateExit -ne 0) { exit $validateExit }
exit 0
