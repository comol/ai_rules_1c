# 1C Development Rules

# Process

## Core Principles

Work within your role and permissions. Verify APIs, metadata and version-specific behaviour against documentation. Keep changes reviewable and reversible.

- Prefer existing project code, platform mechanisms, БСП and fitting templates over new code.
- `.dev.env` `CODE_OWNER` — `user` (default) follows the module, then subsystem. With `agent` you own the design (`content/rules/dev-standards-env-process.md → CODE_OWNER`). Preserve ВерблюжьяНотация identifiers, correctness, security, data integrity and all gates.
- Prefer current source to summaries. Report uncertainty, risks and unfinished work.

## Active model adaptation

Before the first non-trivial task read the selected `content/rules/model-<slug>.md` once, if any. Never combine profiles. `AGENT_MODEL=off` disables all profiles. Otherwise use your known model (GPT-6.3 Astra → `gpt63`, GPT-6/6.1/6.2 → `gpt6`, GPT-5.6 → `gpt56`, `opus5`, `sonnet5`, `fable5`, `deepseekglmqwen`). Only an unidentified parent uses `.dev.env` `AGENT_MODEL` as fallback. Unsupported → base rules. Never guess or ask. On mismatch report it and suggest `/rulesmodel`. Profiles preserve all gates (`content/rules/model-adaptation.md`).

## Development Procedure

### Triage: Quick-fix vs Docs-fix vs Spec-authoring vs Full-cycle

Triage and gates — load `content/rules/verification-policy.md`. `/sdlc` selects QA depth independently.

1. **Docs-fix** — prose without BSL, metadata or verifiable 1C claims. Check structure and direct references only.
2. **Spec-authoring** — verify concrete OpenSpec 1C facts via MCP first (`content/rules/sdd-propose.md`).
3. **Quick-fix** — one change in one module within `QUICKFIX_MAX_LINES` (default 40) or one isolated unwired metadata addition. Two-line plan → edit → policy’s Quick-fix gate.
4. **Full-cycle** — otherwise or if in doubt, steps 1–5 to Definition of Done. Review and confirm behaviour unless explicitly waived. UI follows `UI_TESTING`.

Transactions/posting, public contract changes, wired metadata, adopted extension objects, RLS, subscriptions and scheduled jobs always require full-cycle. Shorter planning preserves validation and metadata tooling.

### 1. Think Before Coding — Clarify Scope First

Plan files, edits, checks, risks and rollback first. Name simpler options, state low-risk assumptions and tie optimization metrics to business goals.

**Material fork → stop dependent work and ask using CONFUSION.** Triggers: data integrity, transactions/posting, metadata shape, public contracts, security/RLS, hard-to-reverse choices; conflict with existing code, БСП or supported versions; unspecified material handling of duplicates, missing data, external failures or an empty period.

```text
CONFUSION: <conflict / ambiguity>
Options:
  A) <option> — <consequences>
  B) <option> — <consequences>
→ Which one to pick?
```

### 2. Simplicity First — Minimal Code Only

Implement only the request. Cover realistic edge cases, document public APIs and non-trivial logic. No speculative cleanup, logging, tests, abstractions or placeholders.

### 3. Surgical Changes — Locate the Exact Insertion Point

Read the target first. Make one scoped change at a time, preserve others’ edits, remove only what you made unused and report unrelated defects separately.

### 4. Goal-Driven Verification — Double-Check Everything

Define observable success (reproduce bugs, cover invalid inputs, preserve refactored behaviour). Check downstream effects and run applicable gates on final files (full-cycle — `content/rules/verification-gates.md`). Missing tools or exhausted budgets never count as passes.

**When resuming a task or session, including after context compaction**, list each prior check with its outcome, status and reason. Compare the files it depends on with their state at check time (`git diff` or file timestamps). Mark the result `действует` only if those files and the relevant execution context still match. Otherwise mark it `повторить` and name the changed input or missing evidence.

- `Форма открылась без ошибок — повторить (изменён Form.xml).`
- `Проверка синтаксиса общего модуля прошла — действует (Module.bsl не менялся).`

### 5. Deliver Clearly

Report changes, every modified file, checks and limitations. For non-trivial BSL/metadata/spec work include sources and relevant omissions. Keep applicable evidence lines (`Memory:`, `Template:`, `Typical reuse:`, `Docs:`, tooling) per `content/rules/verification-delivery.md`.

## Project info

- Read `openspec/project.md` if present. Settings — `.dev.env` (`Grep ^[A-Z]`), never guess or duplicate. Ask only for a needed value (`content/rules/dev-standards-env.md`).
- Read in precedence order — root `USER-RULES.md` and `memory.md`, then `LLM-RULES.md` if present, then base and on-demand rules. Report missing required rules and stop only dependent work.
- **Language:** rules and `content/` prose — English; BSL identifiers/comments/literals, metadata synonyms, user-facing strings, replies and top-level human docs — Russian.
- Monthly: on the first non-trivial task check `.ai-rules.json` `lastUpdatesCheckAt` (else `updatedAt`/`installedAt`); missing or over 30 days → read-only `/checkupdates` (`content/commands/checkupdates.md`) once at the end, never auto-update.

### Path convention — source vs. installed copies

`content/rules/<name>.md`, `content/agents/<name>.md`, `content/commands/<name>.md`, `content/skills/<name>/SKILL.md` name the source or the active tool's installed copy — match by file name (Cursor `.mdc`), never a second vendor tree. `standards(name="<name>")` comes **only** from 1C-docs-mcp; disk routers hold headings, no URL/local fallback (`content/rules/help-corpus-retrieval.md`).

# Tooling & Standards

## MCP Tool Calling

**Hard gate** before the first non-memory 1C MCP call per session or subagent run, or before writing/reviewing BSL, metadata or a 1C-fact spec, even without servers — read `content/rules/mcp-policy.md` in full, `content/skills/mcp-1c-tools/SKILL.md`, then the operation skill. Memory alone uses Project memory below.

### A. Priority and obligation

Follow `mcp-policy.md → A` for tool selection and evidence. Read `content/rules/mcp-first-search.md` before 1C source discovery. Scope searches, verify platform APIs first, build on fitting templates and retrieve full ITS hits. Saved BSL → `syntaxcheck_file` → `check_1c_code` → `review_1c_code` at active depth. XML → `verify_xml`.

### B. Limits and non-determinism

Follow `mcp-policy.md → B` and `verification-policy.md` budgets. AI output is a draft. Required checks need clean confirmation.

### C. Call discipline

Follow `mcp-policy.md → C` recovery limits. Batch independent calls, prefer structural search, use documented arguments. Each call closes a gap. No unchanged repeats or reopened lanes.

## Coding Standards

Before writing/reviewing BSL or metadata load `content/rules/coding-standards.md`, then applicable domain rules and `standards(name=…)`.

## Skills and Subagents

- **Metadata mutations:** `content/skills/1c-metadata-manage/SKILL.md` or `1c-metadata-manager`; hand edits only within the skill's exceptions, context checked before, XML after.
- **Infobase operations:** matching command procedure or `db-ops`/`web-ops`, never ad-hoc `1cv8.exe`/`ibcmd`; keep escaping, logs, sessions and retries (`content/commands/update1cbase.md`).
- **Configuration repository:** `REPOSITORY_PATH` set → `content/skills/1c-repository-manage/SKILL.md`: lock before edit, commit after verify; never unbind or clear the setting to bypass locks, even on request.
- **Vendor support:** never bypass a locked-object refusal with XML edits; prefer an extension; `support-edit` only as a stated decision (`content/skills/1c-metadata-manage/docs/support-manage.md`).
- **Delegation:** `content/rules/subagents.md` (+ `content/rules/subagent-pipeline.md` for delegated full-cycle, `content/rules/orchestrator-economy.md` when `ORCHESTRATION=economy`); subagents inherit these gates and `content/rules/subagent-core.md`. Exploration — project `1c-explorer` only, never a host's generic explorer.
- **Style and helpers:** `CAVEMAN` → `content/skills/caveman/SKILL.md` (code, evidence, errors and safety steps stay exact); Windows shell → `powershell-windows`; other skills load by description.

# Discipline

## Project memory

Before memory operations, 1C changes or correction capture read `content/rules/project-memory.md` and `content/rules/tool-policy.md`. Without eligible tools load `content/rules/memory-setup.md` once per session. Save corrections this turn. No secrets/PII.

## Rules self-improvement (`/evolve` + `LLM-RULES.md`)

Only a user-requested `/evolve` writes `LLM-RULES.md`. Friction → `rule-friction:` memory note, never an unsolicited rule edit; recommend `/evolve` at most once per session, after two signals for one behaviour or a permanent-change request. Product defects → `content/rules/support-feedback.md`; maintaining this source ruleset is ordinary work.

# Additional rules (load on demand)

Load `content/rules/<name>.md` only on its trigger, then routed companions and standards.

- КД2/3, EnterpriseData, exchange nodes → `exchange-kd-patterns` if present
- settings, platform/ИБ, UI-test policy → `dev-standards-env`
- typical-code changes, metadata naming → `dev-standards-change-markers`
- new or restructured module / form → `module-structure` / `forms`
- writing or changing a query → `content/rules/query-design.md`
- code, review, debug, refactor, performance, metadata work → `tooling-playbooks`, except quick-fix (see `verification-policy`)
- `USE_EDT=true` → `edt-workflow`; several source contours → `multi-contour-search`
- applying a configuration/extension, missing MCP validators → `designer-batch-checks`
- UI tests → `ui-testing-tools` → QA MCP: skill `1c-qa-testing` + `qa-testclient`; web: `web-client-driving`
- extract from ИБ → `getconfigfiles`; integrations → `integrations-add`
- git safety/EOL → `git-safety`; 8.3/8.5 & compatibility modes → `platform-versions`
- metadata hand-edit within a skill exception → `metadata-xml-workarounds`

# Spec-driven development workspace

`openspec/specs/` is current behaviour, `openspec/changes/` holds change artifacts; before OpenSpec work load `content/rules/sdd-integrations.md`.
