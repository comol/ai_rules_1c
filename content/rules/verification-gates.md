---
description: "Closing gates for BSL and metadata — evidence reuse, syntax, logic, style, impact, XML, test-infobase load and platform checks. Load before declaring a full-cycle change done, or for a gate a quick-fix does not carry."
alwaysApply: false
category: quality
---

# Verification Gates — BSL, Impact, and Metadata

**When to load this file:** before validating or declaring a full-cycle BSL / metadata change done. Determine depth and promotion triggers first via `verification-policy.md`; a quick-fix closes on that file's *Quick-fix gate* and comes here only for a missing validator or the procedure of Gate 3a / 4 / 5 / 6.

Delivery-only soft gates and the final report contract live in `verification-delivery.md`.

All gates resolve `TOOL_*` directly through `content/rules/tool-policy.md`. Evaluate task/depth triggers before tool presence: a needed `required` capability remains a blocker when absent. `off`/failed tools use only the gate's documented fallback; missing XML, impact, live-IB or EDT evidence is never a pass.

**Quick-index (read only triggered gates; skip Gate 5/6/EDT when inapplicable):** Gates 1–3 BSL (`syntaxcheck_file`→`check_1c_code`→`review_1c_code` per depth); Gate 3a Live-IB (query/pure fn on `dev`/`test`); Gate 4 Impact (**every edited `Экспорт`** or metadata object — report if graph/code MCP absent); Gate 5 XML (only when XML changed); Gate 6 Test-IB (`/CheckModules` when `dev`/`test` IB configured).

## Gate execution and evidence reuse

A gate is a requirement for the current artifact state, not a request to call the same tool
again. The final editor owns its applicable validator run and records Git `commit` + `dirty`
state, artifact path, content fingerprint (SHA-256 or Git blob ID; outside Git, fingerprints +
timestamps), validator result, run count and relevant execution context (configuration/extension,
platform version) in the handoff / implementation report. A commit ID alone does not identify
uncommitted edits.

**Self-description is not evidence.** Another agent's or author's prose claim ("исправлено",
"проверено") without attached verifiable output is never a result. When attached verifiable
output matches the current content fingerprint and relevant context, the parent closing gate MUST
reuse that evidence (a new commit that keeps the same file fingerprint does not invalidate it;
checking fingerprints or reading targets is not a repeated run). It runs only missing or stale
gates and MUST NOT repeat a validator against unchanged content (`mcp-policy.md → C.1`). Any
later edit invalidates affected evidence (`Не проверено / повторить`); the final editor becomes
the new owner. Same for `verify_xml`, impact analysis, and acceptance records
(`content/skills/1c-business-tests/SKILL.md → Acceptance record and revision binding`).


## Hard gates — run on every full-cycle change

You MUST run every applicable gate, in order. Gates 1–3 are selected by the task path and depth (next paragraph); Gates 3a, 4, 5 and 6 each run when their own trigger fires. Each gate has an explicit pass / fail criterion and an explicit retry budget. When a required validator is not exposed in the current session, follow the graceful-degradation subsections (after Gate 3 and inside Gate 4) instead of silently skipping. **Gates 3a and 6 also need a prerequisite** (an exposed server, or a reachable platform + infobase); neither ever replaces Gates 1–3.

The gate descriptions below state the `full` behaviour — the strictest level. When `VERIFICATION_DEPTH` is `standard` or `lite`, Gates 1–3 are modulated per `verification-policy.md → "Verification depth levels"`, promotion-trigger paths included: they use the full-cycle gates for the active depth. Every depth uses `FIX_MAX_RETRIES` for blocking fixes.

### Gate 1 — Syntax (`syntaxcheck`)

- Run `syntaxcheck` on every touched `.bsl` module. No exceptions.
- **Check the saved file, not pasted text.** Default is `syntaxcheck_file` by path (optionally narrowed with `lines`). Code text is a fallback only when the file tool is unexposed or the fragment has no file yet — once written, confirm by path.
- Pass criterion: no `Blocker` / `Critical` / `Error` finding in the new code (`verification-policy.md → Validator budget`). Pre-existing findings on unchanged lines — an index-mode check of a typical module can carry them — are follow-ups: never fixed, never failing the gate. For two ready BSL LS reports (`before` vs `after`), use line-shift-safe multiset diff (`content/skills/1c-validate/SKILL.md → Comparing two BSL LS reports (before vs after)`). `warning` items are reviewed in Gate 3.
- **`provenance.index` boundary:** without `index: ready` and `cross_module_checks: ran` (including any text-mode call), the index-only checks — unresolved calls, fields and query metadata, cross-module arguments and accessibility, extension interceptors — stay off, so Gate 1 proves syntax/local rules only and cross-module resolution stays for Gate 4 / IB checks. An index-less server still passes Gate 1 with no Risk line; never wait for `building`, infer mode from container names, or restart/reconfigure containers. Detail — `content/skills/mcp-1c-tools/docs/1c-syntax-checker-mcp.md → Validation boundary`.
- **Silent-clean sentinel & unparsed-file guard:** zero findings proves cleanliness only when the validator actually parsed the module against a live engine. If a file fails to parse cleanly, classify it as unparsed instead of treating cascading syntax noise as logic bugs. After a transport error, restart, or suspiciously empty response on a known-broken/non-trivial file, run one sentinel probe (a known standard via `standards(...)` or a known module via `syntaxcheck_file`) once per session — never report `clean` when the engine silently failed.
- **Extension (CFE) base-config context:** validating an extension dump in isolation without its base configuration produces false `UnresolvedMethodCall` / `UnresolvedObject` diagnostics on base common modules and metadata. Confirm whether the active index/project pairs the extension with the base configuration; on an isolated CFE dump, classify unresolved base-config symbols as *base-context unresolved* (never "fix" valid calls to base modules) and verify applicability via Gate 6 (`/CheckCanApplyConfigurationExtensions`).
- Retry budget — `verification-policy.md → Validator budget`: a blocking finding in the new code needs a fix, then obtain a clean confirming run on the changed module within that budget, otherwise Gate 1 fails. Gates 2 and 3 use the same policy with their own blocking severities.

### Gate 2 — Logic & performance (`check_1c_code`)

- Run on every touched module. Always after Gate 1 passes — never before, otherwise the AI checker drowns in syntax noise.
- Pass criterion: no `critical` or `error` severity items in the new code.
- `warning` items: triage. Inside-scope warnings (introduced by your change) — fix. Pre-existing warnings outside your scope — leave alone (Surgical Changes).
- AI non-determinism rule: if `check_1c_code` returns inconsistent results across runs on the **same** code, do not loop on it. Take the strictest result, fix what is fixable, document the rest.

### Gate 3 — Style & ITS compliance (`review_1c_code`)

- Run on every touched module after Gate 2 passes.
- Pass criterion: no `error` severity items in the new code.
- `warning` items: same triage rule as Gate 2.
- For specific warnings that are intentional and justified: add a `//BSLLS:<rule>` suppression with a 1-line explanation, per `standards(name="dev-standards-code-style") → "Formatting"`. Blanket suppressions without justification are forbidden.

### Graceful degradation for Gates 1–3 — when a validator is not exposed

Apply `TOOL_SYNTAX` / `TOOL_CHECKER` (`content/rules/mcp-policy.md → Tool availability`) at the active depth. An unavailable `required` validator blocks its gate. For `auto` absence/failure or `off`, use the compensation below and report the actual reason; policy never produces a passing verdict:

1. Record: *"Gate N unverified — `<tool>` (`<server>`): `<disabled by policy / not exposed / failed / unsuitable scope>`."*
2. Compensate with what is available. **The platform itself is the first fallback** when `PLATFORM_PATH` and `INFOBASE_PATH` are configured **and the checked configuration contains the current artifact in an explicitly identified dev/test infobase**: bind the artifact and run `/CheckModules` for syntax/context per Gate 6. Add `/CheckConfig` for structural evidence only when Gate 6's large-change triggers fire — not as an automatic full check for every routine edit. `/CheckConfig` is not business-logic or ITS review, and a pass against an older configuration never verifies local edits. Record fingerprint, target, platform/modes, exit code, log path and `/DumpResult`. Without a verified dev/test match, record that limitation and run manual syntax review (paired keywords, directives, parameter lists) for Gate 1 and the internal review checklist (`standards(name="dev-standards-code-style") §8`: quick-fix — changed fragment + nearby locks/transactions; full-cycle — full list + outer-transaction check) for Gates 2–3. Manual checks never prove compliance with unretrieved routed standards (`content/rules/help-corpus-retrieval.md`) and follow `verification-policy.md → Validator budget`.
3. `auto`/`off` allow delivery with these limitations; `required` leaves the dependent verification incomplete. A transactional / metadata / public-API change without Gate 2 needs a follow-up validation run.

Skipping a gate without recording it under Risks is a defect — the same rule as Gate 4's graceful degradation below.

### Gate 3a — Live-IB smoke check (conditional, `1c-data-mcp`)

Gate 3a supplies narrowly scoped evidence from a dev/test infobase. When eligible `1c-data-mcp` tools are available, the agent selects focused behavioural checks needed to resolve a concrete correctness question; UI policy, verification depth and orchestration do not disable them. Distinguish **query parsing**, **metadata resolution**, and **result correctness**: these are separate checks. A clean `vcvalidatequery` result proves parsing only; it does not close the metadata or result questions left by static validation.

**Triggers — run when all of the following hold:**

1. The change authored or modified 1C **query text** (module code, DCS scheme, dynamic list), a self-contained side-effect-free BSL function whose result the static validators cannot confirm, **or** the agent identifies a concrete behavioural result / boundary case requiring a read-only check. State the expected outcome before execution; do not add unrelated test runs.
2. The required `1c-data-mcp` capability is exposed in this session and allowed by tool policy (`vcvalidatequery`, `vcexecutequery` or `vcexecutecode`, as applicable).
3. The connected infobase is a development / test base (`INFOBASE_ROLE`). **On a production infobase this gate is not run** — record the skip and move on.

**Execution:**

- **Query parsing → `vcvalidatequery`.** Pass criterion: `"нет ошибок"`. This parses the query and discovers parameter names; it does **not** execute it, verify that tables / fields exist, check parameter values or evaluate RLS (`content/skills/mcp-1c-tools/docs/1c-data-mcp.md`).
- **Metadata references / runtime resolution.** Reuse current metadata lookups to confirm referenced tables, fields and types; those lookups alone do not prove the whole query resolves at runtime. If runtime resolution is the open question, use a bounded read-only `vcexecutequery` against a dev/test IB with the relevant current metadata / extensions and representative safe parameter values; record that state and the technical user's rights. A successful run proves resolution only for that tested query and context.
- **Result correctness → expected-value comparison.** For a query, compare returned rows / values against the stated scenario; for a pure function use a **read-only** `vcexecutecode` fragment returning the value via `Результат`. `"ошибок нет"` without an expected-value comparison proves absence of a runtime exception only. A run under the technical user does not prove RLS behaviour for other users.
- **Mutations are out of scope for this gate.** No `Записать()` / `Удалить()` / `НачатьТранзакцию` / register movements — the read-only discipline and the consent rules of `content/skills/mcp-1c-tools/docs/1c-data-mcp.md → Safety and discipline` apply unchanged. If confirming the change requires a mutation, that is a task for `1c-tester` against a test base, not for this gate.
- **Budget:** one call per applicable tool / artifact state; run only the checks needed to close an open question. Re-run after a relevant artifact or test-state change only — the no-change-repeat rule (`mcp-policy.md → C.1`) applies.

**Failure is blocking for the artifact,** the same as a Gate 1 `error`: fix the query / fragment and re-run the affected check on the changed state, up to `FIX_MAX_RETRIES` times after the initial failure.

**When a trigger fired but the gate could not run** (server not exposed, production IB, or stale / unknown test state), record one line under **Risks**: *"Gate 3a not run — `<reason>`; `<remaining checks>` unverified."* When only parsing ran, report *"Gate 3a: parsing passed; metadata resolution / result correctness unverified"* unless separate evidence closes those questions. Delivery is not blocked by unavailable tooling, but never report an unperformed check as passed. This gate never substitutes for Gates 1–3 and never justifies lowering them.

### Gate 4 — Impact analysis (only when public surface changed)

This gate also checks callers of an internally edited export and verifies that a new metadata
addition is unwired. Such a bounded check does **not** itself promote quick-fix to full-cycle;
promotion depends on the risks it discovers (`verification-policy.md → Quick-fix gate`).

Skip this gate **only** when the change is fully internal:

- a private procedure of a non-export common module;
- a procedure of a form module that has no `Экспорт`;
- a comment / docstring / `//BSLLS:` suppression edit.

In every other case run impact analysis:

- For every changed export procedure / function, use **`trace_call_chain(routine_name=..., object_name=..., direction="callers")`** to find callers; use `direction="callees"` only when the routine's dependencies may have changed. Fallback to **`get_method_call_hierarchy(method_name=...)`**.
- For a changed metadata or module object, use **`trace_impact(object_name=..., direction="downstream")`** to find dependents; use `direction="upstream"` when its dependency tree also needs review. Fallback to **`graph_dependencies(object_name=...)`**.
- For metadata changes (new attribute, renamed object, removed attribute): **`find_objects_using_object`** + **`find_usages_of_object`** to list every metadata reference that needs to be reviewed.

Pass criterion: every caller / dependent listed by impact analysis was either not affected by the change, or explicitly handled in the plan, or explicitly noted as a follow-up risk in the delivery summary. Silent breakage of downstream code is a defect.

**Graceful degradation — when no applicable impact-analysis tool is exposed.** For routine changes, the applicable pair is `trace_call_chain` / `get_method_call_hierarchy`; for object changes it is `trace_impact` / `graph_dependencies`, plus `find_objects_using_object` / `find_usages_of_object` for metadata references. If neither tool in the applicable branch is available, do **not** silently skip the gate. Instead:

1. State the fact explicitly in the Delivery summary under **Risks** as a fixed line: *"Impact analysis not run — no graph / code-metadata MCP exposed in this session; downstream callers and metadata references were not enumerated."*
2. For metadata changes, perform a best-effort manual review based on what the agent already knows about the change (which forms / modules / queries touch the affected object) — list those callers as candidates that still need review, marked as such.
3. Do not promote a quick-fix to "verified" if a metadata or public-API change went through without impact analysis. If the change is risky and the user cannot accept the residual risk, hand off to a session that has the MCP exposed.

Skipping the gate without recording it under Risks is a defect.

### Gate 5 — Metadata XML validation (only when XML was edited)

Skip this gate **only** when no metadata XML was touched.

When XML was edited:

- **Changed-file set.** Check every file the tool changed, including registrations in `Configuration.xml`, owner XML and subsystem content. Use the dump's `git status` against its pre-write state (exclude pre-existing changes) or the wrapper's diff.
  - Without either, use tool output only if it lists all files written or explicitly confirms no writes. Otherwise compare dump contents with a snapshot taken before the first write. If still uncertain, leave Gate 5 unverified.
  - `form-add.ps1 -RegisterExisting` reports the owner XML it wrote. Exclude the three unchanged form files. On repeat, `no file written` means an empty set. Exit code 0 alone is inconclusive.
  - A changed file that belongs to no object of the plan (`content/skills/1c-metadata-manage/SKILL.md → Plan unit`) is explained in the delivery report; revert only your own write, never a change that predates it. For full-cycle edits touching forms, templates, or multiple modules, also run `hygiene-check.ps1` (`docs/cf-manage.md → Dump hygiene and nested orphans`) to catch nested orphans, stray temp files, broken BOM/EOL, and unbalanced directives.
- **`verify_xml`** on every XML file of that set. Pass criterion: zero schema violations. An answer with `data.status: "error"` and a `reason` means that file was not checked — it counts as unavailable. If unavailable in `auto`/`off`, run the skill's applicable local validator and report its actual coverage; parsing alone is not schema validation. Uncovered checks stay unverified. In `required`, substitutes do not close the gate.
- **Execution-path check.** Metadata mutations (new objects, attributes, tabular sections, forms, layouts) must have gone through the `1c-metadata-manage` skill / `1c-metadata-manager` subagent — hard gate per `AGENTS.md → Skills and Subagents`. If hand edits were used, this gate passes only when the exception is one of those documented in `SKILL.md → Hard rule` **and** is stated in the delivery summary (`Metadata tooling: hand-edit — <exception>`); additionally cross-check `metadata-xml-workarounds.md` for the recurring traps (UID uniqueness, `Configuration.xml` registration, post-edit validation). Hand-edited metadata without a stated documented exception is a gate failure — the same class as a skipped validator.
- For `Form.xml` edits: schema validity is necessary but not sufficient — whether the form loads cleanly is platform evidence. When the change reaches an infobase, Gate 6 (`/CheckConfig` on the loaded configuration) supplies it; otherwise record under **Risks**: *"Form load not verified on the platform — open `<form>` in Configurator / run `/CheckConfig` before release."* Never claim the form opens without that evidence.

**EDT-format sources (`USE_EDT=true`, MDO tree).** `verify_xml` does not apply to `*.mdo` / `*.form`; use EDT validation (`revalidate_objects` → `get_project_errors` / `get_problem_summary`) and EDT-side mutation/deployment per `content/rules/edt-workflow.md → Validation` (hand-edited `*.mdo` is a gate failure with no exception; Gates 1–3 on `.bsl` are unchanged; never run the Designer batch ladder as a second deployment owner).

### Gate 6 — Test-infobase load and platform check (mandatory when a test infobase is configured)

For every BSL / metadata change, when the project identifies a dev/test infobase in `.dev.env`, **done requires the changed sources to be loaded into that test infobase and a clean `/CheckModules` result after the final edit**. This applies with or without an explicit deployment request and independently of any DSH runtime gate. Gates 1–5 and other static BSL/XML checks never substitute for loading the current sources and checking their modules on the platform. Never substitute a production / working infobase for the test infobase. When no test infobase is configured, record that fact instead of redirecting the check to production.

Before loading, follow `/deploy-and-test` and `content/rules/config-sync-contract.md` to detect whether the infobase is ahead of the source export — it contains changes absent from the sources. If so, show the differing objects to the user and ask whether to export those changes first or overwrite them. Do not load until the user chooses; never hide the divergence by regenerating the dump baseline.

Use `/deploy-and-test` and `/update1cbase` for the load and checks. Run `/CheckModules` after every main-configuration or extension load. For an extension, also run `/CheckCanApplyConfigurationExtensions` and `/CheckConfig` before any database apply. For the main configuration, add `/CheckConfig` only for the existing large-change triggers (full-snapshot deploy, large refactor, release build); a full Configurator check is not required for every routine edit. A verification-only pass ends after the clean load and required checks: database apply and UI tests run for their own task triggers, not as extra conditions of this gate.

Procedure, artifact binding, three-signal verdict (exit code + `/DumpResult` + `/Out`; warnings fail) and evidence reuse — `content/rules/designer-batch-checks.md`. Record changed-file fingerprints, source-to-IB match, target, platform/modes, load result, `/CheckModules` result, exit code, log path and `/DumpResult`. Any later source edit invalidates the affected evidence and requires another load and module check.

Apply the `/update1cbase` retry loop within `FIX_MAX_RETRIES`. If the changed sources cannot be loaded and checked cleanly on the configured test infobase, the change is **not done**: deliver it as partial work and name every affected file as `Не проверено: <file> (не загружен в тестовую базу)`, with the actual load/check error. Do not relabel static validation as a pass. Without a test infobase, other Gate 6 triggers remain explicit risks, never passes.
