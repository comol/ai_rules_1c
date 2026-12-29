#Requires -Version 5.1
<# Offline regression for movement/register-discrepancy diagnostics (COM-19051) and README comparison block. #>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent

function Assert-True($Cond, [string]$Msg) {
    if (-not $Cond) { throw "ASSERT FAILED: $Msg" }
}

function Read-Utf8([string]$Rel) {
    $p = Join-Path $repoRoot $Rel
    Assert-True (Test-Path -LiteralPath $p) "Missing file: $Rel"
    return [System.IO.File]::ReadAllText($p, [System.Text.Encoding]::UTF8)
}

# 1. Companion doc lives inside existing 1c-impact skill (no hardcoded global skill/rule totals)
Assert-True (Test-Path -LiteralPath (Join-Path $repoRoot 'content/skills/1c-impact/SKILL.md')) 'Missing content/skills/1c-impact/SKILL.md'
$doc = Read-Utf8 'content/skills/1c-impact/docs/movement-diagnostics.md'

# 2. Five links, evidence tags, verdict, alternative check, and valid Designer XML + EDT fallback paths
foreach ($token in @(
    'Документ', 'Движение', 'Регистр', 'Потребитель', 'Симптом',
    'Подтверждено', 'Гипотеза', 'Опровергнуто', 'Недостаточно данных',
    'Причина подтверждена', 'Mandatory Alternative-Cause Check',
    'Mandatory Incompleteness and Evidence Boundaries Block',
    'Documents/<Имя>.xml', 'EventSubscriptions/<Имя>.xml',
    'src/Documents/<Имя>/<Имя>.mdo', 'src/EventSubscriptions/<Имя>/<Имя>.mdo',
    'Template.dcs'
)) {
    Assert-True ($doc.Contains($token)) "movement-diagnostics.md missing required token: $token"
}

# 3. Acceptance cases: ERP, ЗУП, УТ + Insufficient data, each with 5 links, alternative check, verified objects and verdict
$exampleHeaders = @(
    '### Example 1 — 1С:ERP:',
    '### Example 2 — 1С:ЗУП 3.1:',
    '### Example 3 — 1С:УТ 11 / ERP warehouse subsystem:',
    '### Example 4 — Insufficient data'
)
for ($i = 0; $i -lt $exampleHeaders.Count; $i++) {
    $start = $doc.IndexOf($exampleHeaders[$i])
    Assert-True ($start -ge 0) ("Missing section: " + $exampleHeaders[$i])
    $end = if ($i + 1 -lt $exampleHeaders.Count) {
        $doc.IndexOf($exampleHeaders[$i + 1], $start + 1)
    } else {
        $doc.IndexOf('## Mandatory Incompleteness', $start + 1)
    }
    Assert-True ($end -gt $start) ("Broken section bounds for: " + $exampleHeaders[$i])
    $slice = $doc.Substring($start, $end - $start)
    foreach ($req in @('1. **Документ:**', '2. **Движение:**', '3. **Регистр:**', '4. **Потребитель:**', '5. **Симптом:**', '**Проверка альтернатив:**', '**Итог:**')) {
        Assert-True ($slice.Contains($req)) ($exampleHeaders[$i] + " missing: $req")
    }
    if ($i -lt 3) {
        Assert-True ($slice.Contains('Подтверждено')) ($exampleHeaders[$i] + ' missing Подтверждено')
        Assert-True ($slice.Contains('Гипотеза')) ($exampleHeaders[$i] + ' missing Гипотеза')
        Assert-True ($slice.Contains('Опровергнуто')) ($exampleHeaders[$i] + ' missing Опровергнуто in alternative check')
    } else {
        Assert-True ($slice.Contains('Недостаточно данных')) 'Example 4 missing Недостаточно данных'
        Assert-True ($slice.Contains('Не проверено')) 'Example 4 missing Не проверено alternatives'
    }
}

# Verified 1C metadata tokens from real configuration exports (COM-19078)
foreach ($verifiedObj in @(
    'Документ.РасчетСебестоимостиТоваров',
    'Документ.РегистраторРасчетаСебестоимости',
    'Отчет.ВедомостьПоПартиямТоваров',
    'СтоимостьПоступленияРасход',
    'ОтгрузкаПоЗаказу',
    '3600–3626',
    'Документ.НачислениеЗарплаты',
    'Отчет.АнализНачисленийИУдержаний',
    'ПолныйСводНачисленийУдержанийИВыплат',
    'ИдентификаторСтроки',
    'Отчет.ВедомостьПоТоварамНаСкладах',
    'Отчет.ВедомостьПоТоварамОрганизаций',
    'Документ.КорректировкаРегистров',
    'Документ.ПереносДанных',
    'Отчет.ВыручкаИСебестоимостьПродаж'
)) {
    Assert-True ($doc.Contains($verifiedObj)) "movement-diagnostics.md missing verified 1C object/field: $verifiedObj"
}

# Anti-regression: invalid/nonexistent 1C objects and invalid Designer XML paths caught in COM-19078
foreach ($badToken in @(
    'Документ.НачислениеЗарплатыИВзносов',
    'Отчет.ПолныйСводНачисленийУдержанийИВыплат',
    'КорректировкаЗаписейРегистров',
    'Documents/<Имя>/<Имя>.xml',
    'EventSubscriptions/*/Ext/EventSubscription.xml'
)) {
    Assert-True (-not $doc.Contains($badToken)) "movement-diagnostics.md contains invalid/nonexistent 1C name or path: $badToken"
}

# 4. Dynamically extract every ASCII call-like MCP tool reference (`foo_bar(` / `vc*(` / `codesearch(`)
#    from movement-diagnostics.md and verify each against the repo MCP catalogs + operation skills.
$catalogs = (Read-Utf8 'content/skills/mcp-1c-tools/docs/1c-graph-metadata-mcp.md') + "`n" +
            (Read-Utf8 'content/skills/mcp-1c-tools/docs/1c-code-metadata-mcp.md') + "`n" +
            (Read-Utf8 'content/skills/mcp-1c-tools/docs/1c-data-mcp.md') + "`n" +
            (Read-Utf8 'content/skills/1c-impact/SKILL.md') + "`n" +
            (Read-Utf8 'content/skills/1c-code-search/SKILL.md') + "`n" +
            (Read-Utf8 'content/skills/1c-meta-info/SKILL.md') + "`n" +
            (Read-Utf8 'content/skills/1c-live-ib/SKILL.md')

$callMatches = [regex]::Matches($doc, '`([a-z][a-z0-9_]*)\(')
$extractedTools = New-Object 'System.Collections.Generic.HashSet[string]'
foreach ($m in $callMatches) { [void]$extractedTools.Add($m.Groups[1].Value) }
Assert-True ($extractedTools.Count -ge 10) ("Too few MCP calls extracted from movement-diagnostics.md: " + $extractedTools.Count)
foreach ($t in $extractedTools) {
    Assert-True ($catalogs.Contains($t)) "MCP tool call extracted from movement-diagnostics.md not found in repo catalogs: $t"
}

# Also verify key unparenthesized tool and template names appear in both the doc and catalogs
foreach ($tool in @(
    'list_graph_projects', 'get_object_dossier', 'get_metadata_details',
    'get_register_writers', 'find_register_movement_docs', 'find_object_referrers',
    'get_report_dcs_lineage', 'get_event_subscriptions', 'run_graph_cypher_template',
    'resolve_effective_entity', 'compare_base_and_extension', 'trace_call_chain',
    'resolve_graph_entity', 'find_graph_path', 'explain_graph_evidence',
    'search_code', 'search_function', 'get_method_call_hierarchy',
    'compact_symbol', 'codesearch', 'vcvalidatequery', 'vcexecutequery',
    'vcexecutecode', 'vcloggetlasterror', 'extension_interceptors'
)) {
    Assert-True ($doc.Contains($tool)) "movement-diagnostics.md missing expected verified MCP tool/template: $tool"
    Assert-True ($catalogs.Contains($tool)) "Expected MCP tool/template missing from repo catalogs: $tool"
}

# 5. No borrowed package terms or Yandex Disk links
foreach ($forbidden in @('EVAL_RESULT_JSON', 'Velis', 'Skydive', 'Gate 0', 'STATE.json', 'codex-test-bridge-local', 'one-c-erp-diagnostics', 'disk.yandex', 'yadi.sk')) {
    Assert-True (-not $doc.Contains($forbidden)) "Forbidden/borrowed token found in movement-diagnostics.md: $forbidden"
}

# 6. Wiring from existing diagnostic instructions
foreach ($rel in @(
    'content/rules/tooling-playbooks.md',
    'content/skills/1c-impact/SKILL.md',
    'content/skills/1c-live-ib/SKILL.md',
    'content/rules/log-analysis.md',
    'content/agents/error-fixer.md',
    'README.md'
)) {
    $t = Read-Utf8 $rel
    Assert-True ($t.Contains('movement-diagnostics.md')) "$rel does not link to movement-diagnostics.md"
}

# 7. README comparison block checks (COM-19077 + COM-19078)
$readme = Read-Utf8 'README.md'
$cmpStart = $readme.IndexOf('### Что дают только правила и что добавляют MCP 1С и DSH')
Assert-True ($cmpStart -ge 0) 'README.md missing comparison section'
$cmpEnd = $readme.IndexOf('## Концепт работы:', $cmpStart)
Assert-True ($cmpEnd -gt $cmpStart) 'README.md comparison section end not found'
$cmpBlock = $readme.Substring($cmpStart, $cmpEnd - $cmpStart)
foreach ($req in @(
    'movement-diagnostics.md',
    'Ведомости по товарам организаций',
    'Ведомости по товарам на складах',
    'ТоварыОрганизаций',
    'ТоварыНаСкладах',
    'РасходныйОрдерНаТовары',
    'Только правила',
    'https://vibecoding1c.ru/mcp_server',
    'https://vibecoding1c.ru/harnesses',
    'https://vibecoding1c.ru/vibecourse',
    'https://vibecoding1c.ru/aiteams',
    'https://vibecoding1c.ru/bench',
    '/rules1c deploy'
)) {
    Assert-True ($cmpBlock.Contains($req)) "README comparison block missing: $req"
}
foreach ($bad in @('disk.yandex', 'yadi.sk', '₽', 'руб', 'скидк', 'акци', 'гарантир', 'проверенный пример', 'остатки и доступность товаров')) {
    Assert-True (-not ($cmpBlock.ToLowerInvariant().Contains($bad))) "README comparison block contains disallowed word/link: $bad"
}
Assert-True ($readme.Contains('Для ERP, ЗУП и УТ дополнительно описана пошаговая диагностика ошибок в движениях регистров')) 'README.md fragment 2 missing split sentence starting with Для ERP, ЗУП и УТ'

# 8. Installer deploys docs/movement-diagnostics.md for dsh and claude-code
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('movement-diag-reg-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp | Out-Null
try {
    & (Join-Path $repoRoot 'install.ps1') init -Source $repoRoot -ProjectRoot $tmp -Tools 'dsh,claude-code' -NonInteractive | Out-Null
    Assert-True (Test-Path -LiteralPath (Join-Path $tmp '.dsh/skills/1c-impact/docs/movement-diagnostics.md')) 'install.ps1 did not deploy movement-diagnostics.md to .dsh/skills/1c-impact/docs/'
    Assert-True (Test-Path -LiteralPath (Join-Path $tmp '.claude/skills/1c-impact/docs/movement-diagnostics.md')) 'install.ps1 did not deploy movement-diagnostics.md to .claude/skills/1c-impact/docs/'
}
finally {
    $resolved = [IO.Path]::GetFullPath($tmp)
    $tempPrefix = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
    if ($resolved.StartsWith($tempPrefix, [StringComparison]::OrdinalIgnoreCase) -and
        (Split-Path $resolved -Leaf) -match '^movement-diag-reg-[a-f0-9]{32}$') {
        if (Test-Path -LiteralPath $resolved) { Remove-Item -LiteralPath $resolved -Recurse -Force }
    }
}

Write-Host ("OK: movement-diagnostics regression (5 links, 4 cases, " + $extractedTools.Count + " extracted MCP calls + 25 catalogued names verified, anti-regression for COM-19078/19077, install.ps1 deployment).")
