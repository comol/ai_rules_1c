---
description: "Full-cycle delivery — repro, plan adherence, code review handling, UI check, Definition of Done, final report. Load after full-cycle hard gates."
alwaysApply: false
category: quality
---

# Verification Delivery — Soft Gates and Reporting

**When to load this file:** after the hard gates of a full-cycle change — for reproduction, plan adherence, testing, review or delivery. A quick-fix delivery is defined by `verification-policy.md → Quick-fix gate`.

Hard validator, impact, and XML gates live in `verification-gates.md`; task depth and triage live in `verification-policy.md`.

## Soft gates — run when applicable

These gates are not always required, but their absence in the listed scenarios is a defect.

### Soft gate A — Reproduction case (debug tasks only)

For any change that originated as a bug fix:

- The exact reproduction case from `standards(name="systematic-debugging") → Phase 1` was rerun **after** the fix and no longer triggers the symptom. For fast-path fixes (`standards(name="systematic-debugging") → Fast path`) the original failing scenario (from the error message, the user's report, or the log entry) serves as the reproduction case — re-check it after the fix.
- The reproduction case is documented in the delivery summary so the user can verify it.
- All temporary `ЗаписьЖурналаРегистрации("Debug.*"`, `ПоказатьЗначение`, breakpoints, hard-coded test values introduced during debugging were removed.

### Soft gate B — Plan adherence (any change with a written plan)

Triggers: `subagent-pipeline.md` (Stage 4a), an active OpenSpec apply (`openspec/changes/<id>/tasks.md`), or a user-approved numbered plan in chat.

Checklist:

- Every step in the plan was executed; no step was silently skipped.
- Summarize the file-by-file diff against the plan (confirm via `git diff --name-only`); justify any out-of-plan file explicitly.
- OpenSpec: reconcile DoD with current verification/review evidence (`sdd-apply.md`) — checkboxes and `all_done` alone never suffice; record explicit waivers and unfinished criteria. Route undescribed behaviour changes through `/opsx:update`, never a silent delta edit.
- Subagent pipeline: Stage 4a passed before Stage 5; **reuse fresh evidence** after the latest edit instead of repeating the diff check (`verification-gates.md → Gate execution and evidence reuse`).

### Soft gate C — Code review

Full-cycle: review is required unless the user explicitly prohibits it; otherwise only when requested. The parent reviews requirements, correctness, regressions and security; invoke `1c-code-reviewer` only on explicit request with the reviewer model gate satisfied (`subagents.md`). Inspect metadata XML and other generated files by diff and validator; in touched BSL modules read edited methods and their related callers/callees in full (full file for small modules) and check caller seams and boundary inequalities (`>` vs `>=`, `Неопределено` vs `0`) outside the diff — never approve on truncated method reads. Fix critical/major findings; report minor ones. Every blocking finding cites a concrete file, symbol and failing input or contract mismatch; if a test/check flaw exposes a production bug, trace and cite the production code. Never demote a confirmed defect into risks/limitations to pass review — reserve risks/limitations for genuine scope or environment boundaries. Reuse fresh evidence; disabling the subagent never waives review or MCP gates.

For BSL and СКД dataset queries use `review-bsl-dcs.md` even when the parent conducts the review.

**Acting on findings.** Verify every finding (reviewer, validator or user) against current source and MCP evidence before editing. Fix confirmed findings. Reject refuted ones with evidence. Keep uncertainties open and clarify linked behaviour changes together before fixing. In the same review thread retain the finding, objection and decision. Cite the revision or check that supports accepting the objection and revising the finding, or rejecting it and verifying the required fix. Carry open items and evidence into any fix-pass. No extra round or change to `verification-policy.md`.

### Soft gate D — UI confirmation policy

Behaviour needs expected-vs-actual evidence (Gate 3a or UI), not static checks/review alone. `/uitests` sets `UI_TESTING`: `essential` / empty = important new/changed user-visible behaviour, automatically once the change is on the dev/test base; `auto` = every applicable scenario automatically; `manual` = explicit request; `off` = disabled. Routes: QA MCP first, web client (`INFOBASE_PUBLISH_URL`) as fallback (`dev-standards-env.md`, `ui-testing-tools.md`). Unconfirmed DoD-linked scenarios stay unverified.

## Full-cycle Definition of Done

A full-cycle change is done when all three hold on the final artifact state:

1. every acceptance criterion has expected-vs-actual evidence (requirement ID, initial data/period when applicable, verifiable confirmation bound to `commit + dirty` + fingerprints — `content/skills/1c-business-tests/SKILL.md → Acceptance record and revision binding`): hard-gate result, Gate 3a check, UI confirmation where user-visible (Soft gate D), or rerun reproduction case. Derive every expected result and boundary condition (e.g. `>` vs `>=`) from the specification/requirements, never from the implementation code;
2. the applicable hard gates of `verification-gates.md` passed;
3. the final review ran (Soft gate C).

Self-description alone ("проверено", "исправлено") is never a pass. Report each criterion as `passed`, `failed`, `blocked / unverified` (`Не проверено`) or `waived by user`. Only the user waives UI confirmation or review, and waiving one waives nothing else; depth, `UI_TESTING=off`, a disabled reviewer or a missing tool is not a waiver. Anything short of this is partial work with open criteria named. OpenSpec carries the same contract (`sdd-integrations.md → Full-cycle Definition of Done`).

## Delivery summary — what the user sees

After all gates pass, the delivery report MUST contain:

1. **What was done** — 1–3 lines, no preamble.
2. **Files changed** — every path in backticks, one line per file describing the change.
3. **Verification & boundaries** — per DoD above: **observed effect** (expected vs actual / before vs after — never bare «готово»/«исправлено» or static-only proof of runtime), **basis** (checks/outputs bound to the **final artifact state**), and **what was not checked** (scope/environment limits; tool/coverage gaps go under **Risks / nuances**).
4. **Context sources** — required for non-trivial BSL/metadata changes (`mcp-policy.md → A.3`). List sources actually used (templates, project code, metadata, platform/БСП/ITS docs, standards) and why any normally relevant source was skipped; silent skips are a defect. Omit for docs-fix; quick-fix uses `verification-policy.md → Quick-fix gate`.
   - **Metadata tooling** — when metadata/forms/layouts changed: `Metadata tooling: <1c-metadata-manage tool / 1c-metadata-manager>` or `hand-edit — <documented exception>` (`AGENTS.md → Skills and Subagents`, `content/skills/1c-metadata-manage/SKILL.md → Hard rule`). Add `(preview shown, then applied)` only when preview ran (`content/skills/1c-metadata-manage/docs/edit-preview.md`).
   - **Docs** — when a platform, API or standard claim came from docs: name tool, document and applicable platform version (noting any version mismatch) so the reader can reopen it, e.g. `Docs: docsearch "ЗначениеЗаполнено" → ОбщегоНазначения (8.3.27)`, `Docs: standards(name="dev-standards-code-style")`, `Docs: its_help + fetch_its <doc>`. Omit only if no docs were consulted (for version-sensitive claims, note that gap under **Risks**).
5. **Risks / nuances** — real ones only. For tool-dependent gaps name `TOOL_*` policy, actual state (disabled/absent/failed/unsuitable scope), fallback evidence and remaining unverified requirement (`required` stays incomplete; `off` is never a pass; use `verification-gates.md` degraded wording). Omit if none.
6. **Follow-ups** — observed defects **not** fixed (out-of-scope dead code, pre-existing findings, Gate 4 callers for future review). Omit if empty.

**Evidence lines are conditional, never placeholders.** Canonical list: `Memory:` (every non-trivial task, `project-memory.md → Gates (hard)`), `Template:` (when `templatesearch` ran or was owed, `mcp-policy.md → A.9`, including «no fitting template»), `Typical reuse:` (each new helper per `coding-standards.md → Check reuse before a new helper`: `<method> — <source/query> → reused <public API> | not found | rejected: <reason> | limited: <unavailable source and remaining gap>`, with "not found" backed by an actual search), `Docs:` (when docs answered a claim), plus `Metadata tooling:`, `IB tooling:`, `Repository tooling:`, `EDT tooling:` (`edt-workflow.md → Reporting`) only when that operation ran. Never write `n/a` filler — an absent line means «not applicable». Quick-fix delivery: what changed, files, validators, `Memory:`, and Risks if real.

Omit from the delivery summary: restating the user's request, tool-call lists outside **Context sources**, pleasantries/filler, and empty sections.

**Package instead of an edit.** When a person must apply the change (vendor lock kept, an ordinary form `form-ordinary` cannot change, repository lock held by someone else, MCP-only sources) or the user asks for a diff / review, the deliverable is the package of `content/skills/1c-change-package/SKILL.md`.
