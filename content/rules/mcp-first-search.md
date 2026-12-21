---
description: "Searching 1C project source — code, metadata, usages, files; analysis via project-index MCP, text via rg. Load before any code, metadata, usage or file search in a 1C project."
alwaysApply: false
category: tooling
---

# MCP-first search discipline

Classify the question first. Analysis includes locating unknown source paths and initial orientation by listing, globbing or scanning modules. Reading a known file is a direct lookup subject to *Full-file `Read` — fragment first*.

**Policy and scope before tools.** Apply `TOOL_GRAPH` / `TOOL_CODE` (`content/rules/mcp-policy.md → Tool availability`) and `content/rules/multi-contour-search.md` for multiple contours. Skip `off` / uncovered lanes without probes. No eligible index → scoped native search; a missing/wrong-scope `required` index remains unmet despite local reads. A catalog is optional for one contour.

**Explicit project on scoped calls.** For extensions or a multi-project graph, map current roots to `list_graph_projects`' returned base `project_id`, state it once and pass it on every supported project-data call (retries, comparisons, cursors included). Never omit scope or substitute list order, display name, `EXTENSION_NAME` or legacy `project_name`. Extensions are layers of one base `project_id`, never separate projects; follow each server's live schema (`content/rules/multi-contour-search.md`, `content/rules/extension-workspace.md`). Resolve ambiguity from descriptors before asking; local work with known scope continues.

---

## Route by question: analysis → MCP, text → `rg`

**Analysis** needs 1C semantics the text lacks: a call told apart from its declaration, a comment or a namesake; an extension interceptor (`&Вместо` …) bound to its base target; object structure merged with an adopted copy; typed usages, movements, impact; a routine's exact bounds; search by description — the hard rule below. **Text** — the text rows of the *Quick first-pick table* — goes to `rg` (or a ripgrep-based host `Grep`) first, with no MCP attempt or note. Declarations: `rg -n -i "^\s*(Асинх\s+|Async\s+)?(Процедура|Функция|Procedure|Function)\s+<Имя>\b" <roots>`; without `<Имя>\b`, on one file, it lists the routines. A count that must mean calls or usages, or hits that must be told apart, merged or bound, are analysis.

**Scope.** Pass only the named file or, project-wide, explicitly pass the base and all extension roots (catalog or `.dev.env`). Keep hits distinct by root and path. Claim zero only after a complete, error-free search. Check missing roots, ignored/hidden files, encoding and output caps. Confirm full-text index hits in source.

Quote the pattern as one argument. Preserve Cyrillic, punctuation and case. Use `-i` only to ignore case, `--crlf` for regex line anchors on CRLF. Regex `A[1].B` finds `A1xB`. `-F` finds the literal.

For broad searches needing detail in only some files, try `-l` or `-c`, then read those hits. Otherwise go straight to `-n`. Keep the same match mode.

---

## Hard rule

1. **Before any native discovery call for an analysis question** (`Grep` / `rg`, `Glob` / file search, directory listing, semantic codebase search, `Read`-scanning, full-module `Read` for one routine — *Full-file `Read` — fragment first*), first exhaust the eligible project-index path for that contour: `1c-graph-metadata-mcp`, then `1c-code-metadata-mcp`, entry tool per need in the *Quick first-pick table*. Only a content query counts: `list_graph_projects`, schema or status lookups and memory `recall` are not the index attempt.
   1. Current Code search tools (`codesearch`, `metadatasearch`, `search_function`, `helpsearch`, `search_forms`) have **no `grep` input** — file scanning is an internal fallback (`search_layer: "grep"`). Never pass a guessed switch or repeat unchanged calls; use an explicit mode only if an older server's live schema exposes it.
2. **Only then `Grep` / `Glob` or another native discovery tool** — with a 1–2 sentence note in the response naming what MCP attempts missed. Silent fallback is a defect. **"Exhaust" is bounded:** one tuned call per angle + at most one useful reformulation; after a miss, native fallback is the right move, not blind chaining (`mcp-policy.md → A.4`).
3. **Tune once before switching lanes.** Reformulate only if wording/filters can help, using documented arguments from the operation skill (`1c-code-search`, `1c-meta-info`, `1c-impact`, `1c-form-inspect`). **A lane closed by the server stays closed** (disabled capability, missing index): follow `content/rules/mcp-policy.md → C. Server answers → actions` in one step without probing sibling tools.
4. **No-change repeats are forbidden** (`mcp-policy.md → C.1`): re-run only when parameters or project state changed.
5. **Negative results require freshness evidence.** An empty hit proves absence only with matching generation/readiness evidence (`source_refresh.drift` means stale even if tasks show `completed` — `mcp-policy.md → C. Server answers → actions`; incremental refresh may retain removed objects, so verify old hits against source). Otherwise call it inconclusive and move to the next lane; do not add routine health calls when not relying on absence.

External-knowledge servers (`1c-templates-mcp`, `1c-ssl-mcp`, `1C-docs-mcp`, `1c-code-check-mcp`, `1c-syntax-checker-mcp`, `1c-data-mcp`) have **no `Grep` / `rg` equivalent** — they are called only when their knowledge is needed, not as part of the fallback above.

**Unfamiliar 1C technology.** If you do not know the platform, subsystem, or tool (for example, 1C 7.7 or Data Accelerator) and MCP/docsearch is empty, search the web and GitHub for open skills and examples before solving it (`SKILL.md 1c <topic>`, `language:bsl <topic>`).
Before installing a suitable skill into the agent/project skills directory, read `SKILL.md` and scripts and check the license; never run unreviewed installers.
Install it without asking; report the skill and source in one line.
If nothing suitable exists, state the knowledge gap instead of inventing APIs.

**Read-only metadata questions:** honor an explicitly requested server; otherwise use the priority above. Retrieve only what answers the question: names/synonyms for object identification, bounded structure pages for a field list. Do not expand an identification hit into a full dossier unless its structure or evidence is needed. Code paging, payload shape and completeness checks are documented in `content/skills/mcp-1c-tools/docs/1c-code-metadata-mcp.md → Reading large metadata objects`.

Routed project standards are outside this chain (table row below); reading rule files on disk is ordinary work, not search.

---

## Full-file `Read` — fragment first

An order, not a ban. For a routine in a large BSL module or a metadata object's `.xml`, locate it through an eligible project index first, then `Read` only the range still needed: `search_function` / `search_code` (`detail_level="L0"`) return a routine body, `get_module_structure(module_path)` the layout, `metadatasearch` / `get_object_dossier` / `get_metadata_details` attributes and paths, `bsl_scope_members` context members. No eligible index or an empty answer → ordinary reading.

Full-file `Read` is **normal work** — no MCP attempt, no justification note — when:

- the file is your **direct edit target** (reading before editing is mandatory);
- the file is small (a few screens) — slicing costs more than reading;
- you (or the user) **just edited** the file — the index may lag; the disk is the authority;
- whole-module context is the task (module-wide review, refactor, region restructuring);
- the MCP fragment is truncated or insufficient.

---

## Quick first-pick table

Select the contour and verify route coverage first. The table names tool roles; use the mapped server/scope, skipping an uncovered graph for the contour's code index or scoped native fallback. A shared server's scope selectors come from its live contract (`content/rules/multi-contour-search.md`).

| Need | First call | If empty — next |
|---|---|---|
| Find BSL code by behaviour / description | `search_code` (`semantic`, `detail_level=L1`) | `search_code` (`hybrid`) → `codesearch` |
| Literal text or identifier | `rg -n -F -- '<text>' <paths>` | No local roots → `search_code` (`fulltext`) for candidates only |
| Intentional regex | `rg -n -- '<regex>' <paths>` | Check scope above |
| Text counts, file lists | `rg -c` matching lines / `rg --count-matches` occurrences / `rg -l` paths | — |
| Declaration (first hit is enough); routine list of a known module | declaration pattern (*Route by question*) | — |
| Changed files | `git diff --name-status <ref>` | — |
| Find a routine body by name | `search_function(name, exact=true)` | Refine name / `module_path` once when useful, then scoped `Grep` |
| Understand a metadata object | `get_object_dossier(object_name=...)` | `get_metadata_details(object_name=...)` |
| Columns of tabular parts (реквизиты табличных частей) | `get_object_dossier(object_name=..., sections=["structure"])`; use indexed columns when present | On `tabular_part_columns_not_indexed`, go directly to `get_metadata_details(object_name=..., sections="tabular_parts")` (or `tabular_part="<name>"`); no further Graph attempts for missing columns |
| Metadata search by name / structure | `search_metadata` (JSON template) | `metadatasearch` (`names_only=true`) |
| Metadata search by Russian description / synonym | `search_metadata_by_description(query, filter_type="Документы")` — category in Russian plural; `business_search` only when `list_graph_capabilities` shows the lane enabled | `metadatasearch` |
| Usages of an object | `find_usages_of_object(object_name=...)` / `find_objects_using_object(object_name=...)` | `graph_dependencies(object_name=..., direction="reverse")` |
| Impact of an object change | `trace_impact(object_name=..., direction="downstream", depth=3)` | `graph_dependencies(object_name=...)` (single-level) |
| Event subscriptions | `content/skills/1c-impact/SKILL.md` | Same skill for source checks |
| Call graph (who calls / who is called) | `trace_call_chain(routine_name=..., object_name=..., direction="callers" \| "callees", depth=3)` | `get_method_call_hierarchy(method_name=...)` |
| Locate the source files / modules of an object | `get_object_dossier(object_name=...)` (paths in the passport) → `get_module_structure(module_path)` | `search_metadata` / `metadatasearch(names_only=true)` |
| "Get oriented" in an unfamiliar configuration | `search_metadata` (list by category) / `business_search` | `metadatasearch(names_only=true)` — **not** `Glob **/*.bsl` |
| Module structure overview | `get_module_structure(module_path)` | `inspect_form_layout` for forms |
| Form layout | `inspect_form_layout(object_name)` | `search_forms` |
| Canonical pattern / template | **`templatesearch` only** — task description verbatim; pre-flight `1c-templates-mcp.md → Query formulation (templatesearch only)` (`mcp-policy.md → A.8`) (+ `ssl_search` for БСП) | — |
| Platform API verification | `docinfo(name)` or `docsearch(query)` | `helpsearch` |
| A routed project standard (`anti-patterns`, `dev-standards-architecture`, …) | `standards(name="<rule stem>")` — **not** `docsearch`; `content/rules/help-corpus-retrieval.md` | `standards(query=…)` → `standards()` catalogue |
| On-disk XML shape of a form / role / DCS / MXL | `formatspec(name=…)` or `formatspec(query=…)` | `get_xsd_schema` |
| Does the platform ship a mechanism for X (СЛАУ, crypto, data analysis, bus, bots, …)? | `docsearch(capability description)` → `docinfo` per found name (`mcp-policy.md → A.7`) | `ssl_search` for a БСП-level solution |
| ITS standards | `its_help(query)` → `fetch_its(id)` for **every** relevant doc | — |

---

## Configurations with extensions

Keep the explicit base `project_id` above; a plain search hit proves existence, not runtime execution — use `resolve_effective_entity` / `compare_base_and_extension` (`content/skills/1c-impact/SKILL.md`). Absence in an extension requires a ready generation with the expected layer and matching provenance; uncovered contours take their own routes, and live-IB claims require named-target evidence. Canon — `content/skills/mcp-1c-tools/docs/1c-graph-metadata-mcp.md → Base configuration and extension layers`, routing — `content/rules/multi-contour-search.md`.

---

## EDT workspaces

With `USE_EDT=true` the chain above is unchanged; `edt-mcp` is an **additional** live-workspace source, and its literal, non-dialect-aware `search_in_code` ranks with `Grep`, not with `search_code`. Reconcile EDT model and disk before trusting either — `content/rules/edt-workflow.md → Model vs disk — the synchronization rule`; tool choice — `edt-workflow.md → Search and navigation`.

---

## When `Grep` / `Glob` / `Read` are legitimately the right tool

This rule is a **bounded priority, not a prohibition** — the agent must always stay operational without MCP and must be free to search on its own after an MCP miss. Native tools are appropriate, with no need for an MCP attempt first, when:

- no project-index MCP server exposed in the current session has **verified coverage of the selected contour** — the chain for that contour collapses; search its own files and state the missing route once, in one line;
- an MCP result **looks wrong or stale** (contradicts known facts, predates fresh local edits) — verifying or overriding it against the disk state via `Grep` / `Read` is legitimate; after local edits the disk is the authority, not the index;
- the target is **outside the MCP index**: non-BSL / non-metadata files (`.md` documentation, `.json` / `.yaml` configs, slash-command sources, rule files, `openspec/` artifacts, deployment logs), text fixtures, sample payloads, generated reports under `handoffs/` / `dist/` / build output;
- a **text question** (*Route by question*) — `rg` is the first pick, not a fallback.

In all remaining 1C project-source cases — follow the hard rule above.

---

## Response gate

When a native tool stood in for the index on an analysis question, say in one or two sentences what was tried, e.g. *`trace_call_chain` empty, `get_method_call_hierarchy` no match; fell back to `rg`, declarations dropped by hand.* A text question answered by `rg` needs no note.
