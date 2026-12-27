# template-remove v1.10 — Remove template from 1C object
# Source: https://github.com/Nikolay-Shirokov/cc-1c-skills
# Local: preflight parse, atomic root-XML write and -DryRun / -Force safety gate (refusal
#   without -Force exits 2) on top of upstream v1.10. Upstream's -Force also means "proceed
#   although other files reference the template"; here -Force stays the deletion gate and
#   that consent is the separate -AllowBrokenReferences switch. PositionalBinding=$false as in every other writing tool
#   (upstream left this one out).
[CmdletBinding(PositionalBinding=$false)]
param(
	[Parameter(Mandatory)]
	[Alias("ProcessorName")]
	[string]$ObjectName,

	[Parameter(Mandatory)]
	[string]$TemplateName,

	[string]$SrcDir = "src",

	[switch]$DryRun,

	[switch]$Force,

	# Remove the template although other XML files of the configuration reference it. The
	# references are not modified and stay broken. Without it they stop the removal.
	[switch]$AllowBrokenReferences
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
[Console]::InputEncoding = [System.Text.Encoding]::UTF8

# --- Проверки ---

$rootXmlPath = Join-Path $SrcDir "$ObjectName.xml"
if (-not (Test-Path $rootXmlPath)) {
	Write-Error "Root object XML not found: $rootXmlPath"
	exit 1
}

$processorDir = Join-Path $SrcDir $ObjectName
$templatesDir = Join-Path $processorDir "Templates"
$templateMetaPath = Join-Path $templatesDir "$TemplateName.xml"
$templateDir = Join-Path $templatesDir $TemplateName

if (-not (Test-Path $templateMetaPath)) {
	Write-Error "Template metadata not found: $templateMetaPath"
	exit 1
}

# Каноническое имя макета из метаданных: на Windows аргумент может отличаться регистром и всё
# равно найти файл, а ссылки ниже сравниваются с учётом регистра.
$templateNameActual = $TemplateName
try {
	$templateMetaDoc = New-Object System.Xml.XmlDocument
	$templateMetaDoc.Load((Resolve-Path -LiteralPath $templateMetaPath).ProviderPath)
	$templateMetaName = $templateMetaDoc.SelectSingleNode("/*[local-name()='MetaDataObject']/*[local-name()='Template']/*[local-name()='Properties']/*[local-name()='Name']")
	if ($templateMetaName -and $templateMetaName.InnerText.Trim() -eq $TemplateName) { $templateNameActual = $templateMetaName.InnerText.Trim() }
} catch { }

# --- Preflight: parse and modify XML in memory before deleting anything ---

$rootXmlFull = Resolve-Path $rootXmlPath
$xmlDoc = New-Object System.Xml.XmlDocument
$xmlDoc.PreserveWhitespace = $true
$xmlDoc.Load($rootXmlFull.ProviderPath)

$nsMgr = New-Object System.Xml.XmlNamespaceManager($xmlDoc.NameTable)
$nsMgr.AddNamespace("md", "http://v8.1c.ru/8.3/MDClasses")

# Вид и имя объекта: из них строится полная ссылка на макет.
$typeNode = $null
foreach ($c in $xmlDoc.DocumentElement.ChildNodes) {
	if ($c.NodeType -eq [System.Xml.XmlNodeType]::Element) { $typeNode = $c; break }
}
if (-not $typeNode) {
	Write-Error "Cannot determine object kind in $rootXmlPath"
	exit 1
}
$nameNode = $typeNode.SelectSingleNode("md:Properties/md:Name", $nsMgr)
$objMetaName = if ($nameNode -and $nameNode.InnerText.Trim()) { $nameNode.InnerText.Trim() } else { [System.IO.Path]::GetFileNameWithoutExtension($rootXmlPath) }
$templateRef = "$($typeNode.LocalName).$objMetaName.Template.$templateNameActual"

# Удалить <Template>TemplateName</Template> из ChildObjects
$templateNodes = $xmlDoc.SelectNodes("//md:ChildObjects/md:Template", $nsMgr)
$templateNodeFound = $false
foreach ($node in $templateNodes) {
	if ($node.InnerText -eq $templateNameActual) {
		$templateNodeFound = $true
		$parent = $node.ParentNode
		# Удалить предшествующий whitespace
		$prev = $node.PreviousSibling
		if ($prev -and $prev.NodeType -eq [System.Xml.XmlNodeType]::Whitespace) {
			$parent.RemoveChild($prev) | Out-Null
		}
		$parent.RemoveChild($node) | Out-Null
		# Опустевший контейнер: остаётся отступ-whitespace, и XmlWriter пишет пару
		# <ChildObjects>\n\t\t</ChildObjects>. Платформа пишет только <ChildObjects/>
		# (1394 самозакрывающихся на acc+erp, пустых пар ни в одной форме — 0).
		if ($parent.SelectNodes("*").Count -eq 0) { $parent.IsEmpty = $true }
		break
	}
}
if (-not $templateNodeFound) {
	Write-Error "Template is not registered in ChildObjects: $templateNameActual"
	exit 1
}

# Очистить MainDataCompositionSchema если указывала на этот макет
$mainDcsCleared = $false
$mainDCS = $xmlDoc.SelectSingleNode("//md:MainDataCompositionSchema", $nsMgr)
if ($mainDCS -and $mainDCS.InnerText -match "Template\.$([regex]::Escape($templateNameActual))$") {
	$mainDCS.IsEmpty = $true   # <Tag/>, как пишет Конфигуратор; InnerText = "" дал бы пару тегов
	$mainDcsCleared = $true
}

# Serialize in memory now, so a serialization failure stops before anything is touched.
$encBom = New-Object System.Text.UTF8Encoding($true)
$settings = New-Object System.Xml.XmlWriterSettings
$settings.Encoding = $encBom
$settings.Indent = $false
$settings.NewLineHandling = [System.Xml.NewLineHandling]::None

# Через MemoryStream, а не прямо в файл: нужен шаг пост-обработки строки.
$memStream = New-Object System.IO.MemoryStream
$writer = [System.Xml.XmlWriter]::Create($memStream, $settings)
try {
	$xmlDoc.Save($writer)
	$writer.Flush()
}
finally {
	$writer.Close()
}

$xmlText = [System.Text.Encoding]::UTF8.GetString($memStream.ToArray())
$memStream.Close()
if ($xmlText.Length -gt 0 -and $xmlText[0] -eq [char]0xFEFF) { $xmlText = $xmlText.Substring(1) }
$xmlText = $xmlText.Replace('encoding="utf-8"', 'encoding="UTF-8"')
# Пустой элемент: XmlWriter отдаёт `<a />`, Конфигуратор пишет `<a/>`. Внутри
# CDATA/комментария/инструкции обработки ` />` может быть содержимым (там `>` не
# экранируется), поэтому они идут первыми ветками альтернации и возвращаются как есть.
$xmlText = [regex]::Replace($xmlText, '(?s)<!\[CDATA\[.*?\]\]>|<!--.*?-->|<\?.*?\?>|(?<=\S) />', { param($m) if ($m.Value -eq ' />') { '/>' } else { $m.Value } })
# Целевой перевод строки: стиль файла-назначения — правка наследует его (#44/#46/#47).
$targetEol = if ([System.IO.File]::ReadAllText($rootXmlFull.ProviderPath) -notmatch "`r`n") { "`n" } else { "`r`n" }
$xmlText = ($xmlText -replace "`r`n", "`n") -replace "`n", $targetEol

# --- Ссылки на макет из других файлов ---
#
# Корень конфигурации — -SrcDir или один из трёх его родителей с Configuration.xml. Без него
# (внешняя обработка, часть выгрузки) просматривается только каталог самого объекта.

function Get-LongPath([string]$path) {
	if (-not (Test-Path -LiteralPath $path)) { return "" }
	return (Get-Item -LiteralPath $path -Force).FullName.TrimEnd('\', '/')
}

$scanRoot = $null
$probe = Get-LongPath $SrcDir
for ($depth = 0; $depth -lt 4 -and $probe; $depth++) {
	if (Test-Path -LiteralPath (Join-Path $probe "Configuration.xml")) { $scanRoot = $probe; break }
	$probe = Split-Path $probe
}
$configFound = [bool]$scanRoot
if (-not $scanRoot) { $scanRoot = Get-LongPath $processorDir }

$skipFiles = @((Get-LongPath $rootXmlFull.ProviderPath), (Get-LongPath $templateMetaPath))
$templateDirPrefix = Get-LongPath $templateDir
if ($templateDirPrefix) { $templateDirPrefix += [System.IO.Path]::DirectorySeparatorChar }
$refPattern = '<([A-Za-z0-9_.]+)>' + [regex]::Escape($templateRef) + '</'
$references = @()
foreach ($fp in [System.IO.Directory]::EnumerateFiles($scanRoot, "*.xml", [System.IO.SearchOption]::AllDirectories)) {
	if ($skipFiles -contains $fp) { continue }
	if ($templateDirPrefix -and $fp.StartsWith($templateDirPrefix, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
	$rel = $fp.Substring($scanRoot.Length + 1)
	if ($rel -eq "ConfigDumpInfo.xml") { continue }
	$content = [System.IO.File]::ReadAllText($fp, [System.Text.Encoding]::UTF8)
	if (-not $content.Contains($templateRef)) { continue }
	foreach ($m in [regex]::Matches($content, $refPattern)) {
		$references += [pscustomobject]@{ Rel = $rel; Tag = $m.Groups[1].Value }
	}
}

# --- Safety gate ---

Write-Host "Planned changes:"
Write-Host "  modify: $rootXmlPath (remove ChildObjects/Template '$templateNameActual')"
if ($mainDcsCleared) { Write-Host "  modify: $rootXmlPath (clear MainDataCompositionSchema)" }
Write-Host "  delete: $templateMetaPath"
if (Test-Path -LiteralPath $templateDir) {
	$templateFiles = @(Get-ChildItem -LiteralPath $templateDir -Recurse -File -Force | Sort-Object FullName)
	Write-Host "  delete: $templateDir (recursive, $($templateFiles.Count) file(s))"
	foreach ($file in $templateFiles) { Write-Host "    $($file.FullName.Substring($templateDirPrefix.Length))" }
}
if ($references.Count -gt 0) {
	Write-Host "[WARN] Found $($references.Count) reference(s) to $templateRef from other files:"
	foreach ($grp in ($references | Group-Object { "$($_.Rel)|$($_.Tag)" } | Sort-Object Name)) {
		$suffix = if ($grp.Count -gt 1) { " x$($grp.Count)" } else { "" }
		Write-Host "  [unresolved] $($grp.Group[0].Rel) <$($grp.Group[0].Tag)>$suffix"
	}
	if (-not $AllowBrokenReferences) {
		Write-Host "  These references block the removal: fix them by hand, or add -AllowBrokenReferences to leave them broken."
		Write-Host "  Add -AllowBrokenReferences only after the user confirms this plan, or if the user already approved it in this task."
	} else {
		Write-Host "  -AllowBrokenReferences: they are NOT modified and remain broken."
	}
} elseif ($configFound) {
	Write-Host "[OK] No references from other files."
}
if (-not $configFound) {
	Write-Host "[WARN] Configuration.xml not found within three levels above -SrcDir: only $scanRoot was checked for references."
}
Write-Host "[INFO] XML references only; BSL calls (e.g. ПолучитьМакет) are not scanned."

if ($DryRun) {
	Write-Host "[DRY-RUN] No files changed."
	exit 0
}
if (-not $Force) {
	# stderr + exit 2 (the toolkit's refusal code): Write-Error under Stop would end the run with 1.
	[Console]::Error.WriteLine("[ERROR] Removal requires explicit -Force. Run with -DryRun first to review the plan.")
	exit 2
}
if ($references.Count -gt 0 -and -not $AllowBrokenReferences) {
	[Console]::Error.WriteLine("[BLOCKED] $templateRef is referenced from other files ($($references.Count)) - removal stopped, no changes made. Fix the references or rerun with -Force -AllowBrokenReferences.")
	exit 2
}

# Write a temporary file first and move it over the root XML: the registration
# change is committed atomically before any template file is deleted.
$__winFs = Join-Path $PSScriptRoot '../../_common/WindowsFs.ps1'
$__hasWinFs = Test-Path -LiteralPath $__winFs
if ($__hasWinFs) { . $__winFs }

$tempRootXml = $rootXmlFull.ProviderPath + ".remove-template.tmp"
[System.IO.File]::WriteAllText($tempRootXml, $xmlText, $encBom)
if ($__hasWinFs) {
	Move-1CPathWithLockDiag -Source $tempRootXml -Destination $rootXmlFull.ProviderPath -Force -Operation 'обновление корневого XML-файла объекта'
} else {
	Move-Item -LiteralPath $tempRootXml -Destination $rootXmlFull.ProviderPath -Force
}

if (Test-Path -LiteralPath $templateDir) {
	if ($__hasWinFs) {
		Remove-1CPathWithLockDiag -Path $templateDir -Recurse -Operation 'удаление каталога макета'
	} else {
		Remove-Item -LiteralPath $templateDir -Recurse -Force
	}
	Write-Host "[OK] Removed directory: $templateDir"
}
if ($__hasWinFs) {
	Remove-1CPathWithLockDiag -Path $templateMetaPath -Operation 'удаление XML-файла макета'
} else {
	Remove-Item -LiteralPath $templateMetaPath -Force
}
Write-Host "[OK] Removed file: $templateMetaPath"
Write-Host "[OK] Template $templateNameActual removed from $rootXmlPath"
