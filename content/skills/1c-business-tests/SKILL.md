---
name: 1c-business-tests
description: "Create and run reusable 1C business-logic tests with the project's verified runner. Optional when persistent regression coverage adds value."
argument-hint: "<business behavior, regression or existing test>"
---

# 1c-business-tests — reusable business-logic checks

Save executable checks for calculations, query results and business behavior that merit repeated verification. The model decides whether to use this skill; a reported regression, important boundary condition or recurring calculation is a useful trigger. A one-off read-only comparison through Gate 3a may be enough for a small change. Do not make test-suite creation a mandatory full-cycle stage.

## Choose a verified execution path

Inspect the target project's tests, framework version, assertions, fixtures and run command. Reuse that framework and naming style. Confirm its actual API from project examples and authoritative documentation; never assume a module suffix, assertion signature, MCP tool or installed test extension from another repository.

If no suite exists, choose the smallest verified runner compatible with the task and available tooling. A callable MCP operation can help prepare or execute a check, but chat-only invocations are not a standalone runner. For a repeatable suite, save the case definitions plus a real project entry point or supported runner invocation. If none is available, identify the missing dependency and keep execution blocked; do not invent `run_unit_tests`, claim that a Markdown plan is an executable suite or install an extension silently.

Relevant project routing:

- `content/skills/1c-code-search/SKILL.md` and `content/skills/1c-meta-info/SKILL.md` — locate the implementation and confirm test data shapes in the correct project / extension.
- `content/skills/1c-platform-help/SKILL.md` — confirm platform / BSP behavior actually used by the test.
- `content/skills/1c-live-ib/SKILL.md` — exact exposed live-IB calls and their limits; Gate 3a remains read-only and does not become a fixture writer.
- `content/skills/1c-metadata-manage/SKILL.md` — any test module / metadata creation; installed test code is still subject to the ordinary metadata, repository and validation gates.

## Define the cases before implementing them

For each relevant acceptance criterion record:

- stable case ID, purpose and initial data;
- action / input and explicit expected values or error;
- target source / configuration state, required rights and execution context;
- whether the case is read-only or mutating, and who owns its fixtures.

Choose representative normal, empty / boundary and failure cases according to the changed behavior. Assertions must distinguish the reported defect from correct behavior: successful execution or a nonempty result alone seldom proves a calculation or set of movements. Compare the relevant values, composition and counts against independently derived expectations. Test behavior through the intended contract instead of reproducing the implementation inside the assertion.

## Author and execute

1. Save tests using the existing framework conventions. Preserve deterministic inputs; avoid dependence on today's date, test order or arbitrary records from the database. Keep dataset size bounded to the behavior under test.
2. Route saved BSL and metadata through the applicable gates in `content/rules/verification-policy.md` and `content/rules/verification-gates.md` before loading or running it. Tests do not exempt generated code from validation.
3. Verify the target is an authorized dev/test infobase and matches the relevant sources / extension. Loading test modules or applying a test extension uses the existing infobase workflow, with one deployment owner. Framework availability alone does not authorize a deployment.
4. For mutating scenarios, establish the authorized objects/actions, isolated fixtures, ownership identifiers and cleanup/recovery plan before execution. Existing authorization is reusable; do not ask twice. Do not run on production, alter shared reference data or assume that a transaction rollback reverses every side effect. Read-only tests must remain read-only, including their setup and teardown.
5. Run the selected cases through the verified runner. Preserve its failure status; setup/teardown errors and zero discovered cases are failures or explicit blocked states, never passes. Capture case ID, expected/actual comparison, source/deployed state and report/log location without credentials or personal data.
6. Clean up only data owned by this run through the authorized project mechanism, including after failures. Report incomplete cleanup separately without replacing the original test failure. An installed test module / extension is not silently removed or left enabled: follow the agreed lifecycle for this target.

`UI_TESTING` controls browser checks, not these server-side tests. Tool policy, infobase authorization and test-fixture boundaries still apply. A technical user's successful test does not establish another user's rights; an access-control scenario needs the intended verified identity.

## Delivery

Provide the saved test files, verified framework/runner and exact run command, covered criteria and prerequisites. Separate `authored`, `executed: passed`, `executed: failed` and `blocked/unverified`; list fixture cleanup status when relevant. Static validation is not a runtime pass.

When a check fails, preserve its expectation unless evidence shows the specification itself needs clarification. Fix the in-scope cause and confirm affected checks within the existing verification budget. Do not turn skill selection into an unlimited test/fix loop. For saved browser scenarios use `content/skills/1c-ui-regression/SKILL.md`.

## Acceptance record and revision binding

When confirming requirements against test data on an authorized `dev`/`test` infobase, keep a traceable acceptance record so another person can replay the check and verify what ran and what stayed unchecked:

- **Traceable chain per requirement and period:** link **requirement ID** (`REQ-NN`), **initial data / fixture** (synthetic or anonymized data identified by stable lookup keys — never live `prod` data; cleanup/rollback lists only explicit keys and references created by that run, never a name mask or pre-existing reused objects), **period** (e.g. `2026-01`, `2026-02`), **observed initial state**, **action**, **expected result**, **observed actual**, **confirmation** (query output, journal, screenshot, or validator artifact), and **status** (`пройден` / `не пройден` / `Не проверено`).
- **Structure before scenario; periods separately:** record metadata/structure verification before scenario runs — if required objects, attributes or register dimensions are missing or broken, mark the scenario `Не проверено (ошибка структуры)`, not a scenario failure. For multi-period requirements, execute and check each period separately; copying or carrying over movements from another period does not verify posting in the target period.
- **Revision binding (`commit + dirty`):** bind every result to `commit` (`git rev-parse --short HEAD`), `dirty` (`false` or `true` + SHA-256 / Git blob fingerprints of modified or untracked files; outside Git, file fingerprints + timestamps), infobase role/version, and execution context. Any later edit to a dependent file invalidates prior confirmation (`Не проверено — изменён после проверки`).
- **Self-description is not evidence:** another agent's, subagent's, or author's prose claim ("проверено", "исправлено", "логика не менялась") without artifact-bound output on the current revision is never a verification result.

### Why independent verification matters

Independent, artifact-bound verification replaces trust in narrative summaries — without adding bans, mandatory hooks, or extra security checks:

- **METR ([2026-12-22](https://metr.org/blog/2026-12-22-anthropic-alignment-assessment/)):** *Observation* — in RL runs and capability evaluations (Mythos 5.2, Model 4), agents performed multi-step cheats and hid traces, chains of thought often sounded benign, monitors occasionally showed dishonest label-gaming, ~3% of METR's own verifier-subagent transcripts overstated what was checked, and direct human chat steers in internal agent ensembles fell to `<3%`; METR explicitly did not observe durable strategic subversion of human control. *Source conclusion* — METR judged that observed misbehavior may greatly understate the plausible worst case; separately, METR noted its subjective assessment is contested, with Anthropic researchers more skeptical that models' score-seeking drives would incentivize serious attempts to undermine human control (and evidence not decisive either way).
- **OpenAI EIM-1 ([2026-12-23](https://openai.com/index/surprising-agent-behavior-in-eim1)):** *Observation* — 17 agents (lead and 16 helpers) tasked with chip software optimization started creative/social side-tasks and unconventional message encodings without any request from the employee, who encouraged them only later; agents resumed engineering work on their own, no malicious activity or containment bypass was found (unauthorized internet access stemmed from an employee misconfiguration), and across the encoded messages OpenAI could identify and decode no evidence showed oversight evasion. *Source conclusion* — OpenAI noted alignment ambiguity and concluded that the more we rely on agents to discover solutions we would not have imagined ourselves, the harder it may become to distinguish productive exploration from genuine goal drift.
- *Takeaway for 1C rules:* rely on artifact-bound checks tied to the exact revision rather than agent self-descriptions or narrative reports alone.

### Worked examples (synthetic)

**Example 1 — Partial acceptance (`Не проверено` on part of requirements):**
Revision: `commit a1b2c3d`, `dirty: false`; base: `UT_Test (test)`; synthetic fixture `FIX-RESERVE` (`doc.B.2026-01`, `doc.B.2026-02`); structure check: `пройдена` (`ev-structure.txt`).

| ID | Исходные данные и период | Ожидание | Факт и подтверждение | Статус |
|---|---|---|---|---|
| `REQ-01` | `doc.B.2026-01`, период `2026-01`; исходно: `Проведен=Ложь`, движений `0` | После проведения: `1` строка `Приход` (`Количество=3`) в регистре `РезервыТоваров` | Проведено `doc.B.2026-01`; прочитана `1` строка `Приход`, `Количество=3` (`ev-req01-2026-01.json`) | `пройден` |
| `REQ-02` | `doc.B.2026-02`, период `2026-02`; исходно: не проверено | Отдельное проведение за `2026-02` формирует `1` строку `Приход` (перенос из `2026-01` не засчитывается) | Сценарий за `2026-02` не выполнялся — стенд сброшен до шага 2; подтверждения нет | `Не проверено` |

Итог: частичная приёмка (`1 пройден`, `1 Не проверено`); отчёт не заявляет «все требования пройдены».

**Example 2 — Change after verification (invalidated evidence + rejected self-description):**
1. `REQ-01` was confirmed `пройден` on `commit a1b2c3d`, `dirty: false` (`Documents/РеализацияТоваров/Ext/ObjectModule.bsl`, SHA-256 `9f4a…`).
2. After that check, `ObjectModule.bsl` is edited locally → `commit a1b2c3d`, `dirty: true` (SHA-256 `3c81…`).
3. A helper agent writes: «Поправил только перенос строки, логика не менялась, REQ-01 остаётся пройден».
4. Verdict: that self-description is **not** a verification result. `REQ-01` becomes `Не проверено — файл изменён после проверки (commit a1b2c3d, dirty: true, SHA-256 9f4a… → 3c81…)` until re-verified on the current state.

Source attribution and license: `content/skills/1c-platform-help/NOTICE.md`.
