---
description: Coding standards index — routes forbidden constructs, naming, comments, module regions, queries, performance, forms and helper reuse; load before writing or reviewing BSL or metadata
alwaysApply: false
category: development
---

# Coding Standards — index

Load only the matching owner. Fetch routed `standards(name="…")` from `1C-docs-mcp` (`AGENTS.md → Path convention`). Under `CODE_OWNER=user` (default), edited code wins on pure formatting/naming style (`AGENTS.md → Core Principles`; `CODE_OWNER=agent` → `dev-standards-env-process.md → CODE_OWNER`); ВерблюжьяНотация, forbidden constructs and non-style rules never yield.

| Topic | Owner |
|---|---|
| Formatting, quality limits, **forbidden constructs** (ternary `?(...)`, `Выполнить()`/`Вычислить()`, hardcoded credentials, `Сообщить()`, `ЗаписьЖурналаРегистрации()` without a task, `Попытка` around DB reads/writes, `Истина`/`Ложь` comparison, Yoda syntax), **naming** (ВерблюжьяНотация; no Hungarian, global-context names, magic numbers, negative booleans) | `standards(name="dev-standards-code-style") §2` |
| Public method docs | `standards(name="dev-standards-code-style") §5` |
| Typography (no «ё» in identifiers, quotes, dashes) | `standards(name="dev-standards-code-style") §6` |
| Comments — motivation, non-trivial logic, constraints, `TODO No.<task>`, platform hacks; no paraphrasing or author/history banners (except `dev-standards-change-markers.md §3` new-module header when `COMPANY` and `DEVELOPER` are set) | `standards(name="dev-standards-code-style") §7` |
| Internal review after each edit (quick-fix: diff + nearby locks/transactions; full-cycle: full list); outer-transaction check | `standards(name="dev-standards-code-style") §8`; budget — `verification-policy.md → Validator budget` |
| Change markers in typical code, metadata naming, object-type selection | `dev-standards-change-markers.md` |
| Module regions (Russian, БСП-style; no regions inside procedures) | `module-structure.md` |
| Architecture patterns, extensions, `COMОбъект` ban (XLSX → below), client-server interaction, **query hard rules** (no queries in loops, parameters, `КАК` aliases, equivalent virtual-table filters, `РезультатЗапроса = Запрос.Выполнить()`) | `standards(name="dev-standards-architecture") §2–§3` |
| Reference attributes — no dot notation (`Контрагент.ИНН`); `ОбщегоНазначения.ЗначениеРеквизитаОбъекта` and batch variants **[Project rule — stricter than ITS standard]** | `standards(name="dev-standards-architecture") §4` |
| Performance, anti-patterns, review defects, platform pitfalls | `standards(name="dev-standards-architecture") §5`, `standards(name="anti-patterns")`, `standards(name="review-defect-catalog")`, `standards(name="platform-solutions")` |
| Queries — pre-flight and change contract | `query-design.md` (load before writing or changing any query) |
| Forms (managed/ordinary) | `forms.md` (or `form-module.md` directly for pure `Form.Module.bsl` logic; ordinary → `form-ordinary`) |
| Locks/transactions · logging · extensions · registers · СКД · БСП rights | `standards(name="locks-and-transactions")` · `standards(name="logging-strategy")` · `standards(name="extension-patterns")` · `standards(name="registers-design")` · `standards(name="dcs-design")` (two-pass — `standards(name="dcs-advanced-composition")`) · `standards(name="bsp-access-rights")` |
| Data separation (SaaS) · performant BSP RLS · ЖР/ТЖ log analysis · localization (`НСтр`) · 8.3/8.5 compatibility | `data-separation.md` · `rls-performant-bsp.md` · `log-analysis.md` · `localization.md` · `platform-versions.md` |

## Wrong BSL API

- `Выборка.Записей` → `.Количество`
- `Результат.ВыгрузитьКолонку` → `.Выгрузить().ВыгрузитьКолонку`
- `СтрМассив` → `СтрРазделить`
- `ДлинаСтроки` → `СтрДлина`
- `Массив.Длина` → `.Количество`
- `Строка.Длина` → `СтрДлина`
- `Округлить` → `Окр`
- `ФорматДаты` → `Формат`
- `СтрокаВЧисло` → `Число`
- `Результат.ЕстьЗаписи` → `НЕ Результат.Пустой()`

## XLSX without `COMОбъект`

Never use `COMОбъект("Excel.Application")` (`content/skills/1c-layout-from-excel/SKILL.md`):
- **Read (server, file):** `ТабличныйДокумент.Прочитать(Файл, СпособЧтенияЗначенийТабличногоДокумента.Значение)`; `.Значение` if `СодержитЗначение`, else `.Текст`.
- **Fill:** `Область(1, 1, 1, 3).ЦветФона = Новый Цвет(217, 225, 242)`.
- **Write:** 1 sheet — `.Записать(Файл, ТипФайлаТабличногоДокумента.XLSX)`; multi-sheet (≥ 8.3.12, server) — `ПоместитьВоВременноеХранилище` → `ПакетОтображаемыхДокументов.Состав.Добавить(Адрес)` + `.Наименование` (tab, ≤ 31 chars) → `.Записать(Файл, ТипФайлаПакетаОтображаемыхДокументов.XLSX)` + `УдалитьИзВременногоХранилища`.

## Code reuse

Before new code: `search_function`, `ssl_search`, `templatesearch`, `codesearch` — existing exports, БСП or templates beat new code. Matching `templatesearch` is the base (`mcp-policy.md → A.9`); specialized features (crypto, СЛАУ, analytics, collaboration, bus, full-text, regex) need platform discovery first (`mcp-policy.md → A.7`).

### Check reuse before a new helper

Before a **new non-customer-specific helper**, run a short targeted search for a public platform, БСП or project API via MCP first (`docsearch`, `ssl_search`, `search_code`/index by purpose). Confirm its interface and stop on first fit — no querying all sources or duplicating MCP with file search. Without MCP, check local code/docs and note the gap; absence neither blocks work nor proves no analogue exists. Log `Typical reuse:` (`verification-delivery.md`); skip for customer-specific logic.

## Project rules stricter than the ITS standard

Rules tagged **`[Project rule — stricter than ITS standard]`** are project choices, not ITS: cite as such, explain the ITS delta when asked, never weaken silently — ask the user. Matching edited-file conventions is not weakening.
