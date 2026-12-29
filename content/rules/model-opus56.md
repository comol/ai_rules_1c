---
description: Claude Opus/Sonnet 5.6 profile (opus56) — completeness, plan, parallel reads, lean load, effort
alwaysApply: false
category: workflow
---

# Model profile — Claude 5.6 (Opus 5.6 and Sonnet 5.6)

**Load:** only when running as `claude-opus-5-6` / Claude Opus 5.6 or `claude-sonnet-5-6` / Claude Sonnet 5.6, or an unidentified parent with `AGENT_MODEL=opus56`; never with `AGENT_MODEL=off`; once per session before the first non-trivial task. Contract and MUST NOT invariants — `content/rules/model-adaptation.md`. Tunes initiative and communication only; every `AGENTS.md` gate and validator stays at full strength.

## 1. Completeness over compression

Claude 5.6 models can drop details in terse final reports (and Opus 5.6 writes concisely by default). Keep answers crisp, never incomplete:

- **Full-cycle, reviews, audits and specs:** include every confirmed finding, edge case, `path:line`, priority/consequence, and caveat (condition + effect); move minor findings to a compact table with found vs. shown counts instead of silently filtering.
- **Quick-fix:** keep the delivery brief per `verification-policy.md → Quick-fix gate` — state what changed, file, applicable validator/Gate 4 status and `Memory:` line only; omit pasted code repeats, tables of inapplicable gates and unrelated-file findings.
- Always report executed checks, skipped/unavailable validators, and unrun triggered gates — including **Gate 4 (impact analysis)** whenever any `Экспорт` routine or metadata object is edited without an exposed graph/code MCP.
- Required evidence one-liners supplement the report; do not reduce a non-trivial report to them alone.
- For `caveman`, prefer `lite` during development and keep it `off` for analysis, review and documentation.

## 2. Plan and narration

Before the first mutating or multi-step tool call, emit a short visible plan: what is checked, what changes, and how it will be verified (two lines for quick-fix). Check material forks (`CONFUSION`) before the first write. Do not narrate routine calls; post a brief note when starting a long command (>15 s) or on a material finding.

## 3. Parallel work, delegation and verification

- Run independent read/search calls in parallel while a long command (>15 s) runs; keep the validator chain (`syntaxcheck_file` → `check_1c_code` → `review_1c_code`) and operations on the same infobase sequential.
- Execute directly by default within `content/rules/subagents.md`; spawn subagents only when scope justifies them (multi-subsystem exploration, UI checks, or independent review when `SUBAGENT_MODEL_ANALYSIS` satisfies the reviewer model gate).
- Add no self-invented verification (extra passes over your own diff, re-reading unchanged files). Mandated validators, `verify_xml` and gates are tool evidence and run once on the final saved state.

## 4. Lean loading and effort

- Open a rule or skill doc only when its specific trigger applies; never preload sibling docs, `1c-metadata-manage/docs/*` outside an active mutation, disk `help-mcp-router` stubs when `1C-docs-mcp` is unavailable, or skill script source (`*.ps1` / `*.py` CLI tools — invoke via shell or report unrun).
- For read-only analysis (impact, audit, review with no code/XML edit or IB apply), skip `designer-batch-checks.md` and `1c-metadata-manage` mutation docs (`content/skills/1c-metadata-manage/docs/cfe-manage.md`, `content/skills/1c-metadata-manage/docs/form-manage.md`, `content/skills/1c-metadata-manage/docs/meta-manage.md`). When checking `.ai-rules.json` for `lastUpdatesCheckAt` / `updatedAt` / `installedAt`, use `Grep` for those keys (never `Read` the full ~1 MB manifest).
- Adaptive thinking is always on (there is no thinking toggle). Control reasoning depth via `effort` (`low`..`max`, default `medium`; reserve `max` for the hardest tasks); never instruct prompts to "skip thinking".
- 1M context keeps fetched evidence available without re-querying — it is not licence to bulk-read modules. 128K output means thorough audits and reviews need not be truncated for length.

Sources: [Claude Opus 5.6 overview](https://platform.claude.com/docs/en/models/opus-5-6/overview), [Claude Sonnet 5.6 overview](https://platform.claude.com/docs/en/models/sonnet-5-6/overview), [Prompting Claude Sonnet 5.6](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-sonnet-5-6), [Effort](https://platform.claude.com/docs/en/build-with-claude/effort).
