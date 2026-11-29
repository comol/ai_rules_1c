# 1C-docs-mcp — tool catalog

Four kinds of content behind **four** tools. They are not interchangeable, and two of them are not reachable from the other two.

> Load this file only if the `1C-docs-mcp` server is actually available in the current session.

| Tool | Content | When to use |
|---|---|---|
| **docsearch** | Platform **syntax reference** + platform **prose** (guides, glossary, query-language book), hybrid vector + BM25 | Find built-in functions by description, look up platform features when the exact name is unknown |
| **docinfo** | The same two, by exact name | Documentation for a known name (`"ТаблицаЗначений"`, `"Массив.Найти"`, `"Запрос"`) |
| **standards** | The project's **development standards** (`1c-standards` collection) — the routed rules of `content/rules/` — and analyzer-diagnostic cards | Retrieve a routed standard before writing or reviewing code — canon: `content/rules/help-corpus-retrieval.md`. `query=` searches standards and diagnostic cards; `name=<BSL LS key \| bslls:… \| EDT check id>` explains that diagnostic code (wrong vs right code, the ITS standard). ACC/АПК codes are not covered |
| **formatspec** | 1C **file-format specifications** — on-disk XML of forms, roles, DCS schemas, spreadsheet documents, extensions | Authoring or debugging metadata XML by hand; next to `metadata-xml-workarounds.md` and the `1c-metadata-manage` skill |

## Parameters

Arguments are in each tool's schema. The collection call forms (catalogue, `name=`, `query=`), naming and paging of `standards` are in `content/rules/help-corpus-retrieval.md`; `formatspec` works the same way over the format specifications.

- **There is no `corpus` argument on any tool of this server, and `scope` does not reach the collections.** A `corpus` argument is an unknown-argument error and the guessed-parameter defect of `mcp-policy.md → C.4`; `docsearch(scope="all")` still searches only the syntax reference and the prose.
- **Returned identifiers are opaque.** Copy `doc_id` and cursors exactly; never build them from names, paths or call expressions.

## Response contract 4.1

Envelope `schema_version: "4.1"`. Read `outcome` first; `not_found` is a finished answer, not a failure — do not retry it. Follow `next_cursor` with the same arguments when you need the rest.

## Notes

- **Verify every platform method / type you write or review against the documentation** — signatures and availability change between platform versions. A reference-page citation carries `since` (the platform version) and `availability` (the environments) at both detail levels: check them against the target version / `РежимСовместимости` and the execution context.
- **An ambiguous name** makes `docinfo` answer `resolution.status: "ambiguous"` with candidates instead of a page, each stating since when and where it is usable; pick by them and re-ask with the object or signature qualified.

## Platform capability discovery

Canonical procedure for `mcp-policy.md → A.7`: before implementing a specialized capability by hand, check whether the platform already ships it. The platform has many niche built-in mechanisms that model training data routinely misses — this server indexes the real documentation and is the authority.

**Trigger domains** (non-exhaustive — apply to any capability that feels like "a platform could have this built in"):

| Domain | Example query terms for `docsearch` |
|---|---|
| Cryptography, digital signatures, hashing | «криптография», «электронная подпись», «хеширование» |
| Math / numerical methods (СЛАУ, statistics) | «решение системы линейных уравнений», «математические функции» |
| Data analysis, forecasting, ML | «анализ данных», «прогнозирование», «кластеризация» |
| Collaboration system, bots, notifications | «система взаимодействия», «обсуждения», «бот» |
| Integration bus, message queues, brokers | «шина», «очередь сообщений», «брокер» |
| Full-text search | «полнотекстовый поиск» |
| Regular expressions, string processing | «регулярные выражения» |
| Files, archives, pictures, printing | «работа с архивами», «графическая схема», «печать» |
| Geo / maps, planners, calendars | «геосхема», «планировщик», «календарь» |
| Background / long-running work | «фоновые задания», «длительные операции» |

**Procedure:**

1. `docsearch` with a Russian description of the *capability* (not the assumed class name) — 1–2 reformulations if the first query misses.
2. `docinfo` for every exact type / method name the search returned, to confirm availability and signatures in the target platform version.
3. Where a library-level (not platform-level) solution is plausible — also `ssl_search` on `1c-ssl-mcp`.
4. **Found and usable → build on the platform / БСП mechanism** — use the documented types, methods, virtual tables, and subsystems; custom code only for glue and project-specific wiring. **Found but unusable** (platform version / `РежимСовместимости` / functional mismatch) → implement custom **and state the reason** in the final answer. **Not found** after honest reformulated queries → custom implementation is legitimate; note what was searched.

Skipping this check and hand-rolling a capability from a trigger domain is a defect, even if the resulting code is correct. **Hand-rolling when a usable mechanism was found is also a defect** — see *Using a found platform mechanism* below.

## Using a found platform mechanism

> Canon for `mcp-policy.md → A.7` (reuse half). Applies to **`docsearch` / `docinfo`** (and БСП via `ssl_search`) — **not** to **`templatesearch`** (code templates — `1c-templates-mcp.md → Using a found template`).

When platform documentation (or БСП) confirms a built-in mechanism fits the task:

1. **Use it as the foundation** — call the platform API, virtual table, subsystem, or standard pattern the docs describe. Do not substitute a home-grown class, loop, or data structure that reimplements the same capability.
2. **Custom code = integration layer** — parameters, mapping to project metadata, error messages, placement in modules. Not a parallel reimplementation «because you remember another way».
3. **State the reason** only when you **decline** a found mechanism (version, compatibility, functional gap). Silence when hand-rolling despite a doc hit is a defect.

### Near-fit mechanisms — escalate, do not silently hand-roll

A found mechanism that is *slightly* inconvenient is still a match. «Slightly inconvenient» = awkward API shape, an extra data-conversion step, needs thin glue code, covers 90% of the requirement. None of these authorize a custom reimplementation.

- **Full fit** → use the mechanism, no question needed.
- **Partial fit** (covers the core but a real gap remains) → raise `CONFUSION`: option A — platform mechanism + glue for the gap (state what the glue does), option B — custom implementation (state the cost: more code, no platform support, re-verification burden). Let the operator choose.
- **Cannot ask** (autonomous / batch / benchmark run, no operator reply possible) → **default to the platform mechanism**, close the gap with glue code, and record the residual limitation in the final answer.
- **Hard mismatch only** (doc-confirmed absence in the target platform version, `РежимСовместимости` conflict, functional contradiction with the core requirement) → custom implementation is allowed; cite the evidence in the final answer.

Aesthetic preference, unfamiliarity with the mechanism's API, or «it would take a different data structure» are **not** valid grounds for rejection.

**Good:** docs describe `РегExp` / `МенеджерОбработкиОшибок` / a virtual table — solution uses them directly.

**Good:** platform ships `РешениеСистемЛинейныхУравнений`-class math but the task needs a small preprocessing step → mechanism used, preprocessing written as glue, noted in the answer.

**Defect:** `docinfo` confirms the platform ships the mechanism → agent writes a custom equivalent from training-data habit.

**Defect:** mechanism found, «не совсем удобно» → agent silently hand-rolls instead of raising `CONFUSION` (or defaulting to the mechanism when asking is impossible).
