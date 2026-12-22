---
description: Entry point for 1C queries — routes writing, optimization, anti-patterns, virtual-table rules and pre-flight checks. Load before writing or changing a query.
alwaysApply: false
category: development
---

# Query Design — Entry Point

Router for query work: load it first, then only the companions the table selects. Hard rules live in `standards(name="dev-standards-architecture") §3 → "Queries"`; how-to composition and optimization in the `1c-metadata-manage` skill docs; severity and fix templates in `standards(name="anti-patterns")`.

## Routing

| Task | Load |
|---|---|
| Project hard rules (formatting, `КАК`, parameters, no queries in loops, intermediate result variable, virtual-table filters) | `standards(name="dev-standards-architecture") §3 → "Queries"` |
| Write a new query from scratch (skeleton, virtual tables, temp tables, joins, totals) | `content/skills/1c-metadata-manage/docs/query-writing.md` |
| Modify an existing query | *Changing a query* below (self-contained for bug fixes, joins, filters and field changes — do **not** preload `content/skills/1c-metadata-manage/docs/query-writing.md` or `content/skills/1c-metadata-manage/docs/query-optimization.md` unless composing from scratch or explicitly optimizing) |
| Tune an existing query (joins vs subqueries, temp-table indexing, index alignment, composite-type deref, DCS specifics) | `content/skills/1c-metadata-manage/docs/query-optimization.md` — **mandatory for any «оптимизируй запрос» task**; walk its *Mandatory Optimization Checklist* item by item |
| Anti-patterns and severity (query in loop, correlated subquery, VT filter in WHERE, missing `ПЕРВЫЕ N`, unindexed temp table, redundant `РАЗЛИЧНЫЕ`, batch + temp table) | `standards(name="anti-patterns")` (§1, §3a, §4, §5, §5a, §7b, Optimized Patterns → Batch Query with Temp Table) |
| Query inside a DCS / SKD report | `standards(name="dcs-design")` + `content/skills/1c-metadata-manage/docs/query-optimization.md` (DCS section) |
| Query against a register being designed / restructured | `standards(name="registers-design")` first, then this router |

## Changing a query

Before editing, define what one row represents, its key (including line or dimensions where needed), and exactly which rows and fields may change. Record expected results independently of the proposed rewrite. Preserve unrelated query text. If the query is a single string literal, keep it that way unless asked to split it. Verify both in the diff.

| Change | What to establish |
|---|---|
| Add a field reached through two references | Resolve business synonyms to metadata names. From the actual source confirm both reference types and the final field, resolving ambiguous names and checking each possible type of a composite reference. For example, follow a row's employee to the person and verify the tax ID there. Check missing links as well as a known value. |
| Filter by a related field | Confirm the same path and parameter type. Predict the retained keys and their multiplicities for matching, nonmatching and missing values. Compare with this subset of the original. |
| Left join a register | Match the register dimensions to the row key. For `СрезПоследних` verify periodicity, the as-of parameter and the selected value before, on and after the boundary. Test missing history and competing dimensions such as price types. Resolve multiple matches according to the task before joining. Never hide them with `РАЗЛИЧНЫЕ`. |
| Add a condition on the right | To retain unmatched rows restrict matches in `ПО` or the right input. A right-side equality in `ГДЕ` drops unmatched rows. Check both no match and only disallowed matches. Distinguish the latest eligible record from testing eligibility **after** the slice. Test an older eligible record followed by an ineligible one. |

Under `content/rules/verification-gates.md → Gate 3a`, compare before and after on the same data, parameters, date and rights. For each key compare the multiset of old field values including duplicates, subtotals and overall sums, then check new values on the corresponding rows. Distinguish `NULL`, empty references and defaults. Cover 0, 1 and 2 matches. Losing one line and duplicating another of equal amount preserves both count and total. Report missing, extra and changed rows or the untested cases. Parsing alone cannot verify results.

## Pre-flight (every non-trivial query)

1. **Verify metadata** before the first `ВЫБРАТЬ` — `metadatasearch` / `get_metadata_details` / `get_object_dossier`; never invent attribute or tabular-section names.
2. **Find a proven shape** — `templatesearch` (task text verbatim; a hit is the base — `mcp-policy.md → A. Priority and obligation`, items 8–9), `codesearch` / `search_code` for local patterns.
3. **Pick the right source** — catalog / document / information-register slice / accumulation virtual table (`Остатки`, `Обороты`, `ОстаткиИОбороты`); a wrong source is a design defect, not a tuning problem.
4. **Apply the hard rules** of `standards(name="dev-standards-architecture") §3`; preserve slice semantics when moving virtual-table filters (`standards(name="anti-patterns") §4`).
5. **Temp-table / union checklist** for every multi-batch query: each temp table later used in a `СОЕДИНЕНИЕ` / `ОБЪЕДИНИТЬ` / `В (ВЫБРАТЬ …)` has `ИНДЕКСИРОВАТЬ ПО` on its join keys (the 2–3 most selective fields); no `РАЗЛИЧНЫЕ` inside `ОБЪЕДИНИТЬ` operands or on top of `СГРУППИРОВАТЬ ПО`; correlated subqueries replaced by an indexed temp table + join; virtual-table periodicity matches the join keys; a virtual table joined directly only when its parameters already narrow it (`content/skills/1c-metadata-manage/docs/query-optimization.md → Joins with Virtual Tables`).
6. **Smoke-check the finished text** — `vcvalidatequery` (`1c-data-mcp`) on every query before it lands in a module or a DCS scheme, when the server is exposed and the connected IB is a dev / test base (`verification-gates.md → Gate 3a`); mandatory right after a non-deterministic `rewrite_1c_code` / `modify_1c_code` output.

## Virtual-table parameters

- **The condition is one argument.** `СрезПоследних(&Период, Организация = &Организация И Валюта = &Валюта)` — predicates are joined with `И`; a comma after the period starts the *next* parameter, it is not a shorthand for `И` (`Остатки(&Момент, Склад = &Склад, Номенклатура = &Номенклатура)` is wrong).
- **`СрезПервых` / `СрезПоследних` exist only for periodic information registers** (`InformationRegisterPeriodicity` other than `Nonperiodical`); a non-periodic register is read as a plain table. Check the periodicity in the metadata card before writing the slice.
- **Resource fields of a virtual table are derived names** — `КоличествоОстаток`, `СуммаОборот`, `КоличествоНачальныйОстаток`, `КоличествоПриход` / `КоличествоРасход` — not the resource name itself. Take them from the register's metadata card (`get_metadata_details` / `get_object_dossier`, the virtual tables and their fields when the card lists them); never guess the suffix.

## Load order

`query-design.md` alone covers modifying an existing query (*Changing a query* + *Pre-flight*). Load additional docs only for their trigger: `standards(name="dev-standards-architecture") §3 → "Queries"` (when `1C-docs-mcp` is exposed), `content/skills/1c-metadata-manage/docs/query-writing.md` (new query from scratch) **or** `content/skills/1c-metadata-manage/docs/query-optimization.md` (explicit «оптимизируй запрос» / DCS tuning), `standards(name="anti-patterns")` (only when reviewing / fixing with `1C-docs-mcp`).

## Out of scope

Metadata XML for registers / documents — `standards(name="registers-design")` / the `1c-metadata-manage` skill; form-module data loading — `forms.md` → `form-module.md`; lock / transaction boundaries around query + write — `standards(name="locks-and-transactions")`.
