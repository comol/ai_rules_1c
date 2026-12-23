---
description: "1C MCP obligations: evidence, platform-first discovery, template reuse, validation and bounded recovery. Load before non-memory 1C MCP calls or BSL/metadata work; memory-only calls use project-memory.md."
alwaysApply: false
category: tooling
---

# MCP Policy — Obligations and Evidence

This file owns the 1C obligations routed from `AGENTS.md → MCP Tool Calling`. Routing and schemas: `content/skills/mcp-1c-tools/SKILL.md`; validator budgets and triage: `verification-policy.md`.

## Tool availability

Load `content/rules/tool-policy.md` before selecting a provider; it owns `TOOL_*` values, runtime evidence and inherited policy. Reuse it within the same unchanged session. This file adds the 1C obligations and recovery below. Memory-only calls use `content/rules/project-memory.md` directly and do not load this policy or the 1C tool router.

User-level Unica stack (`unica`, `1c-ai-mcp`, `1c-bsp`, `1c-templates`, `VanessaAutomation`, `MCP35`): load `content/rules/unica-stack.md` first; absent Docker servers are not a blocker there.

### A. Priority and obligation

1. **Mandatory scope.** When a relevant non-memory 1C MCP server is exposed, MCP calls are mandatory for risk-bearing 1C work (BSL, metadata XML, forms, integrations, refactoring, performance, runtime errors, platform API checks, impact, validation, 1C-fact OpenSpec specs via `content/rules/sdd-propose.md`). Without exposed 1C MCP servers, follow `AGENTS.md → MCP Tool Calling` without preloading this file. Memory uses `project-memory.md`. Prose-only Markdown/rules work needs no 1C MCP calls.
2. **Conditional external knowledge.** Use platform docs, БСП / SSL and ITS tools when versioned behaviour, БСП APIs or standards compliance matter — not for prose cleanup. A standard prescribes code, not runtime behaviour; back runtime claims (event order, locks, transactions) with project code, platform help or runtime evidence, or state them as hypotheses.
3. **Verify before writing BSL / metadata / specs.** Minimum evidence: quick-fix — directly relevant code/syntax only, nothing more; full-cycle — templates, existing code, metadata, and platform/БСП/ITS docs when correctness depends on them (`content/rules/tooling-playbooks.md → Minimum Evidence Matrix`); metadata XML/forms — schema, examples, validation; spec authoring — `recall` + MCP checks for every 1C fact. Non-trivial deliveries list sources used; silent skips are defects.
4. **No blind chaining; MCP-first search.** Every call closes a concrete gap (section C). Load `content/rules/mcp-first-search.md` for code/metadata/usage discovery; direct edit-target reads and literal `rg` need no preload. Analysis starts with eligible contour indexes; after a bounded miss use scoped files and note the gap. Never invent a `grep` arg or borrow another contour's index (`content/rules/multi-contour-search.md`).
5. **Validate changed 1C code.** Run the chain selected by task path and `VERIFICATION_DEPTH` (`content/rules/verification-policy.md → Verification depth levels`) in order `syntaxcheck_file` → `check_1c_code` → `review_1c_code` within section B's budget (`syntaxcheck_file` is never skipped; text `syntaxcheck` is fallback only — `content/skills/1c-validate/SKILL.md`); XML → `verify_xml`; metadata mutations → `1c-metadata-manage`.
6. **ITS documents.** Follow `its_help` with `fetch_its` for every returned document ID you rely on.
7. **Platform-capability check (hard gate).** Before designing custom cryptography/signatures, СЛАУ/numerical methods, data analysis/ML, collaboration/bots, integration buses/queues, full-text search, regex or similar platform-level features, query `1C-docs-mcp` (`docsearch` by capability → `docinfo` per exact name) and `ssl_search` for БСП. Model memory is not evidence of absence. Build on a usable platform mechanism (custom glue only); partial fit → `CONFUSION` (default to platform + note gap if asking is impossible). Rejecting a found mechanism requires doc-confirmed incompatibility stated in delivery. Details: `content/skills/mcp-1c-tools/docs/1C-docs-mcp.md → Platform capability discovery`.
8. **`templatesearch` query (this tool only).** Pass the task text verbatim or a same-goal paraphrase, never keywords; on miss reformulate as another task description (`content/skills/mcp-1c-tools/docs/1c-templates-mcp.md → Query formulation`).
9. **`templatesearch` reuse.** Adapt a matching template as the base instead of reinventing; rejection requires a concrete reason (version incompatibility, user requirement, core-algorithm rule violation). Report one line: `Template: <name> — used as base` / `— used as base, fixed: <anti-pattern>` / `— rejected: <reason>` / `no fitting template` (`content/skills/mcp-1c-tools/docs/1c-templates-mcp.md → Using a found template`).

### B. Limits and non-determinism

1. **Verification budget.** A blocking defect needs a fix and a clean confirming run on the changed state. Each selected validator allows up to `FIX_MAX_RETRIES` (default `3`) such repeats. Unchanged content and style noise never trigger a retry. Exhaustion without a clean pass leaves the gate failed and the artifact unverified. See `content/rules/verification-policy.md → Validator budget` for blocking severities and pure XML.
2. **AI-based MCP tools are non-deterministic.** `ask_1c_ai`, `rewrite_1c_code`, `modify_1c_code`, `answer_metadata_question` produce drafts, not authority; re-validate their output with the chain above before delivery.

### C. Call discipline and server answers

1. **Every call adds information** that is not already in the collected context; «just to be safe» is not a reason. **No-change repeats:** the same search, validator input or file against the same unchanged state is forbidden; repeat only when parameters change substantially, the state changed (edit, generation, resumed session, user edit), or freshness matters before a destructive action / final verification. Independent opening calls (memory recall, `templatesearch`, first index search) go out as one parallel batch.
2. **Tune each query to the tool's schema** before calling a parameter-rich tool (`search_type`, `detail_level`, `object_type`, `direction`, `depth`, `names_only`, `exact`, `top_k`, `project_id`); on a miss reformulate once before switching tools. Call quality never relaxes the obligation to call.
3. **For analysis, structural tools beat grep** — `search_function`, `get_module_structure`, `get_method_call_hierarchy` before substring search (`content/rules/mcp-first-search.md → Full-file Read — fragment first`).
4. **Argument names come from the operation skill**, never from intuition: `content/skills/1c-code-search`, `1c-meta-info`, `1c-impact`, `1c-form-inspect`, `1c-validate`, `1c-platform-help`, `1c-templates-memory`, `1c-live-ib` (`SKILL.md` each). A tool named there needs no schema fetch; fetch a schema (`get_graph_tool_schema` and the like) at most once per tool per session, only for a tool no skill names, after a schema rejection, or for graph `details`. `list_graph_projects` once per session.
5. **A server answer maps to an action by its code, not by prose.** The table is the whole recovery strategy; confirming the same gap through sibling tools is blind chaining (`content/rules/mcp-first-search.md → Hard rule 3`).

#### C. Server answers → actions

Rely on a ready, current index. To verify completeness, compare records by identity and value across all pages. Counts of JSON keys or rows can hide omissions and duplicates.

| Answer (code, field or text) | Servers | Action |
|---|---|---|
| `Missing required argument` / `Unexpected keyword argument` / `invalid_argument` naming a parameter | all | Re-read the argument table of the operation skill, retry **once** with the corrected name; never a second alias guess |
| `invalid_argument` naming a missing template / index / operation | graph | The lane is closed for this session: take the documented fallback in one step (`1c-meta-info`, `1c-impact`) |
| `lane_disabled`, a tool absent from `tools/list`, `degraded: true`; `token_rejected`, `budget_exceeded`, `no_active_tariff` | graph, checker | Closed lane: change lanes or degrade, do not rephrase; its check is «not done»; `list_graph_capabilities` once if the graph state is unclear |
| `tabular_part_columns_not_indexed`, `form_not_indexed` warnings | graph, code | One call to the named fallback (`get_metadata_details(..., sections="tabular_parts")`, `search_forms`); no further graph attempts |
| `timeout`, `insufficient_budget`; checker `error` codes | graph, checker | Do not resend: narrow the call or switch to a structural tool; a first-call `fetch failed` or HTTP 404 `Session not found` is a reconnect — repeat that call once |
| `not_found`, `outcome: "not_found"`, empty result for the requested relation on a ready generation | docs, ssl, graph, code | Check scope and freshness. Reformulate once if useful, then take the next route. For relationships apply the zero check in `content/skills/1c-impact/SKILL.md` |
| `ambiguous_name`, `resolution.status` / `data.status` = `ambiguous` with candidates | ssl, docs, graph | Not negative: refine by signature, fetch the intended `doc_id` or re-run with its `node_id`; never pick silently |
| `stale_cursor`, `invalid_cursor`, `stale_plugin_epoch`, `stale_generation` | ssl, docs, graph | Restart without the cursor and an obsolete `generation`, keeping the verified `project_id` and query; never mix pages of two generations |
| `source_refresh.drift` is set, including with tasks `completed` | graph | The graph lags behind its export: use current source or another verified index; never claim freshness or force a refresh as search recovery |
| `ingestion_busy`, `refresh_in_progress` | graph administration | No refresh was started: report it; no loop, no competing writer |
| `truncated: true`, `exhaustive: false`, `next_cursor` | all paged tools | Follow the cursor with unchanged scope and query. If cut off without a cursor, partition or verify independently before claiming completeness |
| `project_not_registered`, `refresh_capability_unavailable` | graph | Operator matter: report; never register or refresh from the agent |
| `mutation_auth_required` | templates | For gated `add_template` / `plugin_reload`, repair the operator connection; never print tokens or retry blindly. `remember` is ungated; an older deployment's refusal → memory fallback |
| `provenance.index` ≠ `ready` or `provenance.cross_module_checks` ≠ `ran` | syntax | Syntax and local rules only, no cross-module evidence; never wait, restart or reconfigure |
| `data.status`: `invalid` / `error` with `reason` | code `verify_xml` | `invalid`: fix, one confirming run; `reason`: not checked, unavailable for Gate 5 (cases — code server doc) |
| A blocking finding in the new code | syntax, checker | Fix within the confirmation budget of `verification-policy.md`; budget spent = gate failed, artifact unverified |
| HTTP 401 / 403, tools not exposed | data, any | Unavailable this session: say so once, degrade as documented, never synthesise its output |
| Untyped prose error, `tool_error` | any | Treat as `timeout`-class: one reformulation, then the next lane, and name the text in the delivery |
