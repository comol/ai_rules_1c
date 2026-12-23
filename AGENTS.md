# 1C Development Rules

# Process

## Core Principles

Work within role/permissions; verify APIs, metadata and version behaviour against docs; keep changes reviewable and reversible.

- Prefer existing code, platform mechanisms, БСП and templates over new code.
- `.dev.env` `CODE_OWNER`: `user` (default) follows module/subsystem style; `agent` owns design (`content/rules/dev-standards-env-process.md → CODE_OWNER`). ВерблюжьяНотация, correctness, security, data integrity and all gates never yield.
- Prefer current source to summaries. Report uncertainty, risks and unfinished work.

## Active model adaptation

Read `content/rules/model-<slug>.md` once before the first non-trivial task, if any; never combine profiles. `AGENT_MODEL=off` disables all. Known model wins (Opus 5.6→`opus56`, Opus 5.0→`opus5`, Sonnet 5.0→`sonnet5`, Fable 5–5.2→`fable5`, GPT-6.3 Astra→`gpt63`, GPT-6–6.2→`gpt6`, GPT-5.6→`gpt56`, `deepseekglmqwen`). Minor versions are exact for every vendor; Opus 5.5 and unlisted→base rules. Unidentified parent falls back to `.dev.env` `AGENT_MODEL`. Never guess/ask; report mismatch + `/rulesmodel`. Gates unchanged (`content/rules/model-adaptation.md`).

## Development Procedure

### Triage: Quick-fix vs Docs-fix vs Spec-authoring vs Full-cycle

1. **Docs-fix** — prose without BSL/metadata/1C claims; check structure/links only (skip `verification-policy.md` and 1C MCP rules).
2. **Spec-authoring** — verify OpenSpec 1C facts via MCP first (`content/rules/sdd-propose.md`).
3. **Quick-fix** — one change in one module ≤`QUICKFIX_MAX_LINES` (default 40) or one isolated unwired metadata addition. 2-line plan → edit → `verification-policy.md → Quick-fix gate` (skip `verification-gates.md`/`verification-delivery.md`/`tooling-playbooks.md` unless a validator is missing or Gate 3a/4/5/6 fires).
4. **Full-cycle** — otherwise or in doubt: steps 1–5 to DoD; review/confirm unless waived; UI follows `UI_TESTING`.

Load `content/rules/verification-policy.md` once/session for Quick-fix/Full-cycle (`VERIFICATION_DEPTH`, `FIX_MAX_RETRIES` default 3, promotion triggers; `/sdlc` sets QA depth independently). Transactions/posting, public contracts, wired metadata, adopted CFE, RLS, subscriptions and scheduled jobs are always full-cycle.

### 1. Think Before Coding — Clarify Scope First

Plan files, edits, checks, risks and rollback first; name simpler options, low-risk assumptions and business goals.

**Material fork → stop dependent work, ask with CONFUSION.** Triggers: data integrity, transactions/posting, metadata shape, public contracts, security/RLS, hard-to-reverse choices; conflict with code/БСП/versions; unspecified duplicates, missing data, external failures or empty period.

```text
CONFUSION: <conflict / ambiguity>
Options:
  A) <option> — <consequences>
  B) <option> — <consequences>
→ Which one to pick?
```

### 2. Simplicity First — Minimal Code Only

Implement only the request; cover realistic edge cases; document public APIs and non-trivial logic. No speculative cleanup, logging, tests, abstractions or placeholders.

### 3. Surgical Changes — Locate the Exact Insertion Point

Read the edit target directly first (unknown routine in large module: fragment first). One scoped change at a time; keep others’ edits; remove only what you made unused; report unrelated defects separately.

### 4. Goal-Driven Verification — Double-Check Everything

Define observable success (reproduce bugs, cover invalid inputs, preserve refactored behaviour). Run gates on final saved files (full-cycle: `content/rules/verification-gates.md`). **Gate 4 (impact)** runs on every edited `Экспорт` routine (even internal fixes) and metadata object; without graph/code MCP, report Gate 4 as not run under Risks. Missing tools or spent budgets never pass.

**On resume / compaction**, compare each prior check against current files (`git diff`/timestamps): `действует` only if dependent files and context match, else `повторить` + reason (e.g. `Форма — повторить (изменён Form.xml)`; `Синтаксис — действует`).

### 5. Deliver Clearly

Report changes, modified files, checks, limitations; non-trivial BSL/metadata/spec work adds sources, omissions and applicable evidence lines (`Memory:`, `Template:`, `Typical reuse:`, `Docs:`, tooling) per `content/rules/verification-delivery.md`.

## Project info

- Read `openspec/project.md` if present; settings from `.dev.env` (`Grep ^[A-Z]`), never guess/duplicate (`content/rules/dev-standards-env.md`).
- Precedence: `USER-RULES.md` & `memory.md` → `LLM-RULES.md` → base/on-demand rules. Report missing required rules; stop only dependent work.
- **Language:** rules/`content/` prose — English; BSL, metadata synonyms, UI strings, replies, top-level docs — Russian.
- Monthly (first non-trivial task): check `.ai-rules.json` `lastUpdatesCheckAt` (else `updatedAt`/`installedAt`); >30 d or missing → read-only `/checkupdates` (`content/commands/checkupdates.md`) once at end, never auto-update.

### Path convention — source vs. installed copies

`content/{rules,agents,commands,skills}/...` names source or active tool's installed copy (match filename, Cursor `.mdc`), never a second vendor tree. `standards(name="<name>")` comes **only** from `1C-docs-mcp`; disk routers hold headings only, no URL/local fallback (`content/rules/help-corpus-retrieval.md`).

# Tooling & Standards

## MCP Tool Calling

**Hard gate (once/session or subagent run):** when non-memory 1C MCP servers are exposed, read `content/rules/mcp-policy.md`, `content/skills/mcp-1c-tools/SKILL.md` and only the needed operation skill before the first 1C MCP call or BSL/metadata/1C-spec work. User Unica stack → `content/rules/unica-stack.md`; Docker servers optional. **When none are exposed:** skip both, honour `.dev.env` `TOOL_*` (`required` stays blocked), use local files + `rg` + shipped scripts, never treat disk `help-mcp-router` stubs as bodies, and report unavailable validators (`syntaxcheck_file`, `check_1c_code`, `review_1c_code`, `verify_xml`), Gate 4, Gate 3a and unretrieved `standards(name=…)` under Risks. Memory alone uses Project memory below.

### A. Priority and obligation

Follow `mcp-policy.md → A` when 1C MCP is exposed (Quick-fix: target code/syntax only; full-cycle: templates + docs as needed). Exact literals and named declarations go straight to `rg` without `mcp-first-search.md`; load `content/rules/mcp-first-search.md` for analysis when an index is exposed. Final saved BSL → `syntaxcheck_file` → `check_1c_code` → `review_1c_code` per `verification-policy.md`; XML → `verify_xml`.

### B. Limits and non-determinism

Follow `verification-policy.md → Validator budget` (`FIX_MAX_RETRIES` default 3) and `mcp-policy.md → B`. AI output is a draft; required checks need clean confirmation.

### C. Call discipline

Follow `mcp-policy.md → C`: batch independent calls, documented args, no unchanged repeats or reopened lanes.

## Coding Standards

Once/session before writing/reviewing BSL or metadata, load `content/rules/coding-standards.md`, then only the matching domain rule and `standards(name=…)` (when `1C-docs-mcp` is exposed).

## Skills and Subagents

- **Metadata mutations:** `content/skills/1c-metadata-manage/SKILL.md` or `1c-metadata-manager`; open only the single operation doc needed; hand edits only within `SKILL.md` exceptions, context before, XML after.
- **Infobase ops:** matching command or `db-ops`/`web-ops`, never ad-hoc `1cv8.exe`/`ibcmd` (`content/commands/update1cbase.md`). **`INFOBASE_ROLE`:** writes/loads/test-client/live-IB mutations require `dev`/`test`; on `prod` refuse mutations (read-only only, never lower/clear or substitute `prod` for `test`); when empty, ask once before the first mutating step.
- **Config repository:** `REPOSITORY_PATH` set → `content/skills/1c-repository-manage/SKILL.md` (lock before edit, commit after verify; never unbind/clear).
- **Vendor support:** never bypass locked objects with XML edits; prefer extension; `support-edit` only as stated decision (`content/skills/1c-metadata-manage/docs/support-manage.md`).
- **Delegation:** `content/rules/subagents.md` (+ `content/rules/subagent-pipeline.md` full-cycle, `content/rules/orchestrator-economy.md` when `ORCHESTRATION=economy`); subagents inherit gates and `content/rules/subagent-core.md`. Exploration: `1c-explorer` only.
- **Style/helpers:** `CAVEMAN` → `content/skills/caveman/SKILL.md` (code/evidence/errors/safety exact); Windows shell → `powershell-windows`; other skills load by description.

# Discipline

## Project memory

Once/session before memory ops, 1C changes or corrections: with eligible external memory tools exposed or a memory `TOOL_*=required`, read `content/rules/project-memory.md` and `content/rules/tool-policy.md` (`required` gaps stay incomplete). Otherwise honour `.dev.env` memory `TOOL_*` (never bypass `off`; invalid values block that provider), check root `memory.md`, report `Memory: local-only`, save durable corrections locally when warranted, and load `content/rules/memory-setup.md` once per session. No secrets/PII.

## Rules self-improvement (`/evolve` + `LLM-RULES.md`)

Only user-requested `/evolve` writes `LLM-RULES.md`. Friction → `rule-friction:` note; recommend `/evolve` ≤1×/session after two signals or permanent-change request. Product defects → `content/rules/support-feedback.md`; maintaining this ruleset is ordinary work.

# Additional rules (load on demand)

Load `content/rules/<name>.md` only on its trigger, then routed companions and standards.

- КД2/3, EnterpriseData, exchange nodes → `exchange-kd-patterns` if installed (else `/install-packs add data-exchange`)
- settings, platform/ИБ, UI-test policy → `dev-standards-env`; typical markers/naming → `dev-standards-change-markers`
- new/restructured module → `module-structure`; forms → `forms` (pure `Form.Module.bsl` → `form-module`); query → `content/rules/query-design.md`
- code, review, debug, refactor, perf, metadata (when 1C MCP exposed) → `tooling-playbooks`, except quick-fix (`verification-policy`)
- `USE_EDT=true` → `edt-workflow`; several contours → `multi-contour-search`; applying config/CFE or missing MCP validators (with dev/test IB configured) → `designer-batch-checks`
- UI tests → `ui-testing-tools` → QA MCP: `1c-qa-testing` + `qa-testclient`; web: `web-client-driving`; user stack: `vanessa-automation` + YaXUnit
- Jira/Confluence → `atlassian-mcp`; user Unica stack → `unica-stack`
- extract from ИБ → `getconfigfiles`; integrations → `integrations-add`; git safety/EOL → `git-safety`; 8.3/8.5 → `platform-versions`; metadata hand-edit → `metadata-xml-workarounds`

# Spec-driven development workspace

`openspec/specs/` = current behaviour, `openspec/changes/` = change artifacts; before OpenSpec work load `content/rules/sdd-integrations.md`.
