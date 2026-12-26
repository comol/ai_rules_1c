# 1c-syntax-checker-mcp — tool catalog

BSL syntax and style validation via BSL Language Server.

> Load this file only if the `1c-syntax-checker-mcp` server is actually available in the current session.

| Tool | Purpose | When to use |
|---|---|---|
| **syntaxcheck_file** *(conditional)* | Check a BSL file on disk by path, optionally restricted to specific lines | **The default check for anything that exists on disk** — including a module you have just edited and saved; the only mode the full-configuration index can answer. Exposed only when a sources directory is mounted |
| **syntaxcheck** | Check a BSL code snippet passed as text | **Fallback** — `syntaxcheck_file` is not exposed, or the code has no file yet. **One clean pass on the latest state is required; after fixing an error, use the confirmation budget below** |
| **plugin_state** | Inspect loaded plugins, hooks, tables and errors | Diagnose plugin behavior without mutation |
| **plugin_reload** | Atomically reload plugins | Live mutation; only on an explicit operator request — never as a validation retry or recovery step |

## Choosing the tool

**The default is `syntaxcheck_file`.** If the module exists on disk, check it by path. Passing its text to `syntaxcheck` instead means reading the whole module into the prompt first and paying for the body twice — once to read it, once to send it — while the file call spends a path and, at most, a line range. It also validates exactly what is saved, with no copy-paste drift between the prompt and the file.

Use `syntaxcheck` (code as text) **only** when one of these holds:

- `syntaxcheck_file` is **not exposed** in the current session's tool schema. The server registers it only when a sources directory is mounted (`FILES_DIR`); treat it as available only when it is actually visible in the schema.
- The code **has no file yet** — a fragment just generated in the conversation and not yet written to a module. Once the fragment is written and saved, the confirming run is a `syntaxcheck_file` call: the gate is evidence about the on-disk state, which is what will be loaded into the infobase.
- The file lies **outside the mounted sources directory**, or a path call already failed once with "file not found" — fall back then, and do not keep trying path variations.

`syntaxcheck` and `syntaxcheck_file` are the **same validator** for budgeting purposes: the per-cycle limit below applies to their combined calls, not to each tool separately.

## Validation boundary

A check without the index sees one module. The bundled `bsl-analyzer.toml` switches off `UnresolvedMethodCall`, `UnresolvedField` and `QueryToMissingMetadata` (so `filters.suppression_applied` stays false). A clean report then proves syntax and enabled local rules — **not** that calls, fields or query metadata resolve across the configuration; use CodeMetadata/GraphMetadata navigation and a configuration-level test for that claim.

**Index-only checks — 13 codes**, added by `syntaxcheck_file` from a ready index (or, where one module decides part of a code, its cross-module part): unresolved calls, fields and query metadata (`UnresolvedMethodCall`, `UnresolvedField`, `QueryToMissingMetadata`); query fields against metadata (`UnknownFieldInQuery`, `QueryNestedFieldsByDot`, `ImplicitDatabaseReadInCycle`, `QueryConditionWithoutIndex`); cross-module `MismatchedArgCount`, `MissedRequiredParameter`, `ModuleAccessibility`; `UnavailableInEnvironment`; extension interceptors (`WeavingAnnotationNotApplicable`, `WeavingSignatureMismatch`).

**Read `provenance` in the answer you got** — never infer the mode from a container name, a compose file or an earlier call:

| Field = value | Meaning |
|---|---|
| `index` = `absent` | Mode off — the ordinary setup, not a defect |
| `index` = `building` | Indexing (a large configuration such as ZUP takes ~8–11 min); the server answers meanwhile without the index |
| `index` = `failed` | No index; same boundary as `absent` |
| `index` = `ready` | Index built; whether it answered **this file** is `cross_module_checks` |
| `cross_module_checks` = `ran` | The index-only checks ran for the file and are part of the evidence (an extension: checked against its base configuration) |
| `cross_module_checks` = `not_in_index` | The index does not hold the file (another dump, an isolated extension dump): none ran |
| `cross_module_checks` = `not_run` | No index, code sent as text, or the index did not answer within the call's 20 s cap; under `ready` that is warm-up — do not re-run just for it |

Only `ran` gives cross-module evidence; `syntaxcheck` (text) is always `not_run`, whatever `index` says. Never hold a check, loop on retries or restart / reconfigure the container to reach `ready` — the mode is optional and an operator decision. An index-answered call takes seconds and the first after `ready` longer: not a hang, do not re-issue it.

In index mode unchanged typical modules can carry pre-existing findings (ZUP: 10 `MissedRequiredParameter`): outside the new code they are reported as follow-ups, not fixed, and do not block (`content/rules/verification-policy.md → Validator budget`).

`provenance.platform_names` = `ready`: both tools checked platform names (methods/properties of a local created by `Новый`, system enumeration values, `Новый <Тип>`); `loading` / `unavailable`: not checked. The check is narrow — a clean report does not prove bare calls or members of other typed values. `provenance.compatibility_mode` set (e.g. `8.3.21`): names hidden by that mode or newer than it are flagged; `unknown` (code as text, an extension, arm64 analyzer 0.2.81): not checked.

## Output channel

Read the structured result (`diagnostics`, `diagnostic_asides`, `summary`, `filters`, `provenance`, `request_rewrite`), not the text half (TOON; a JSONL parser breaks on it). Non-primitive fields such as `tags` are in `diagnostic_asides`, keyed by the diagnostic's 0-based index, not in its row.

Answers are capped (`RESPONSE_MAX_CHARS`, 32768 bytes by default). `summary.truncated=true` with `returned < total` means the most severe findings were kept and the rest did not fit — not that the module is clean beyond them: re-check the lines you changed with `syntaxcheck_file` and `lines` before calling the module clean. `min_severity="Error"` on a confirming run keeps only the blocking findings in the list; `summary.by_severity` still counts the rest.

## Input format

### `syntaxcheck_file` (default)

- `file_path` — relative to the mounted sources directory (on a container shared by several projects it starts with the project's directory), not an absolute workspace path. After one "file not found" / `path_outside_files_dir`, make at most one retry — with the unchanged `detail.candidates` entry naming your module, if given — then fall back to `syntaxcheck`.
- `lines` — optional 1-based selection (`"5, 10-20, 35"`; empty = whole file); pass the whole edited routine. It narrows the report only: the file is still parsed in full.
- Save the file before calling — the tool checks the on-disk state, not the editor buffer.

### `syntaxcheck` (fallback)

- Text only: a path passed as code is parsed as code and yields false syntax errors. Send the changed routine whole; pass a bare `file_name` (`ObjectModule.bsl`, `ManagerModule.bsl`, `Module.bsl`) when the module kind is known — a path or unknown extension in it is refused (`invalid_file_name`).

## Notes on the limit

Budget, blocking severities and the confirmation rule are owned by `content/rules/verification-policy.md → Validator budget`. Tool-specific: a warning fixed by editing BSL changes the saved state and needs fresh clean syntax evidence; a re-run without an actual code edit is forbidden.

## Comparing two BSL LS reports

When separating pre-existing findings from regressions across two ready BSL LS reports (`before` vs `after`), follow `content/skills/1c-validate/SKILL.md → Comparing two BSL LS reports (before vs after)`. The caller records the call arguments `lines` and `min_severity` and the full source SHA-256 alongside each report, because the answer does not show them: `filters` holds only yes/no flags, so reports over different `lines` or `min_severity` can look identical there; `syntaxcheck_file` returns no hash, and `syntaxcheck` returns only the first 16 characters of the sent code's SHA-256 in `request_rewrite`. The tool is in `provenance.tool`. `syntaxcheck` puts a new temporary path in `file` on every call — replace it with the module's relative path. Compare multisets keyed by `(relative_file, code, severity, message)` (ignoring line/column coordinates) only after confirming both reports are complete (parsed without tool/parse error, `summary.truncated=false`), ran without `lines` and with the same `min_severity`, share normalized relative file sets, `filters` and `provenance`, and match their respective source versions (`before` SHA-256 against the baseline file, `after` SHA-256 against the current saved file; hashes normally differ on edited files).

| Scenario | Before → After | Classification | Note |
|---|---|---|---|
| Line shift | `A.bsl:10` `EmptyCodeBlock` → `A.bsl:25` same key | `1 remaining` | Line shift is not a resolved + new pair |
| Added duplicate in one file | `A.bsl` `UnusedLocalVariable` (same msg): count `1 → 2` | `1 remaining`, `1 new` | Multiset count detects adding a single repeat; set diff would miss it |
| Removed duplicate in one file | `A.bsl` `UnusedLocalVariable` (same msg): count `2 → 1` | `1 remaining`, `1 resolved` | Which specific instance disappeared is not identified mechanically |
| Identical finding across files | `A.bsl` count `1 → 0`, `B.bsl` count `0 → 1` | `1 resolved (A.bsl)`, `1 new (B.bsl)` | Relative file path stays in the key; files never cancel each other |
| Incompatible / partial report | `summary.truncated=true`, tool/parse error, missing/mismatched `before` or `after` SHA-256, a call with `lines`, different or unrecorded `min_severity`, different `filters`/`provenance` or file list | `сомнительный результат (Не проверено: <reason>)` | Never report «новых замечаний нет» on doubtful comparison |

Source attribution and license: `content/skills/1c-platform-help/NOTICE.md`.
