---
name: 1c-validate
description: "Validate final saved 1C artifacts — BSL syntax (syntaxcheck_file), logic (check_1c_code), style/ITS (review_1c_code), metadata XML (verify_xml) — within verification-policy budget."
argument-hint: "<module path | xml> [lines]"
allowed-tools: mcp__1c-syntax-checker-mcp__syntaxcheck_file, mcp__1c-syntax-checker-mcp__syntaxcheck, mcp__1c-code-check-mcp__check_1c_code, mcp__1c-code-check-mcp__review_1c_code, mcp__1c-code-metadata-mcp__verify_xml
---

# 1c-validate — the validator chain

Select BSL validators from the depth table in `content/rules/verification-policy.md` using the task path and explicit review request. Run the selected chain in order on saved modules within that policy's retry budget. Changed metadata XML also requires `verify_xml`. Full-cycle gate procedures and unavailable validators — `content/rules/verification-gates.md`.

## Tools and exact arguments

| Gate | Call | Arguments |
|---|---|---|
| 1 Syntax — saved file (default) | `syntaxcheck_file` | `file_path` relative to the mounted sources root, optional `lines="5, 10-20"` — save first; retry once only with a corrected path (never repeat an identical failing path) |
| 1 Syntax — text (fallback) | `syntaxcheck` | `code` — only when `syntaxcheck_file` is unexposed, the fragment has no file yet, or the file sits outside the mounted root (note that index checks do not run; confirm by path once written inside root) |
| 2 Logic & performance | `check_1c_code` | exactly one of `code` or `files` (saved paths under declared workspace roots) |
| 3 Style & ITS | `review_1c_code` | same shape as `check_1c_code` |
| 5 Metadata XML | `verify_xml` | `xml_content`, `object_type` = the file's kind (descriptor — its type; `Форма`, `СКД`, `Макет`, `ПраваРоли` for `Rights.xml`); `xml_path`: `CODE_PATH` only, never copy files there |

`syntaxcheck` and `syntaxcheck_file` are one validator for budgeting. Never feed syntax-broken code to the AI validators.

## Calls

```json
{"tool": "syntaxcheck_file", "args": {"file_path": "Documents/РеализацияТоваровУслуг/Ext/ObjectModule.bsl", "lines": "120-185"}}
{"tool": "check_1c_code", "args": {"files": ["Documents/РеализацияТоваровУслуг/Ext/ObjectModule.bsl"]}}
{"tool": "review_1c_code", "args": {"files": ["Documents/РеализацияТоваровУслуг/Ext/ObjectModule.bsl"]}}
{"tool": "verify_xml", "args": {"object_type": "Справочник", "xml_content": "<MetaDataObject …>"}}
```

## Reading the answers

- Blocking, in the new code only (`verification-policy.md → Validator budget`): `Blocker` / `Critical` / `Error` from syntax; `critical` / `error` from check; `error` from review; a logic, data-integrity, security, transaction or performance defect named by the validator. Style noise never starts another AI pass.
- `provenance` on a syntax answer says what a clean report proves: cross-module resolution only with `index: ready` and `cross_module_checks: ran`, otherwise syntax and local rules only. Read it, never wait for it.
- Guard against silent-clean failures (unparsed file fragments, suspiciously empty response after a transport blip → one sentinel check per session) and isolated CFE dumps (unresolved calls to base-configuration modules are *base-context unresolved*, verified via Gate 6 rather than "fixed").
- A check of a large module may run for minutes; the server retries transport failures itself — do not resend.
- A module over the server input limit (`ONEC_AI_INPUT_MAX_LENGTH`) is cut: `check_1c_code` / `review_1c_code` see only its beginning (`checks` → `partial`) and take no line range. Run `syntaxcheck_file` on the whole file; give the AI validators the changed methods copied into a throw-away `.bsl` inside a declared workspace root (outside the committed sources, deleted afterwards) via `files`. Its "undefined method" findings are artifacts of the cut, and it has no cross-module context — name that in the `Risk:` line.
- Rewrites from `rewrite_1c_code` / `modify_1c_code` are drafts and re-enter this chain.
- A missing validator is graceful degradation with a `Risk:` line, never a silent skip. Typed answers map to actions by code — `content/rules/mcp-policy.md → C. Server answers → actions`.

## Comparing two BSL LS reports (before vs after)

Compare existing reports only. Require complete parsed `diagnostics` and `summary`, no errors from the tool or parser, `summary.truncated=false`, no `lines`, identical `min_severity`, normalized relative file sets, `filters` and `provenance` (including tool). Record `lines`, `min_severity` and each source's full SHA-256 separately because the response lacks those details. Verify each hash against its own revision (baseline or final saved file).

For `bsl-analyzer` also require matching versions, effective profiles (enabled rules, severity overrides, exclusions, index scope) and diagnostic code selections (all or the same subset). Record them with each report and limit conclusions to those codes.

- Match multisets by `(relative_file, code, severity, message)`. Ignore line and column shifts. Count duplicates per file. One becoming two gives one `remaining` and one `new`. Two becoming one gives one `resolved` without identifying which instance disappeared.
- Missing evidence, incompatible reports, changed messages or moved files → `сомнительный результат (Не проверено: <reason>)`. Never claim «новых замечаний нет» in these cases.

Details & examples: `content/skills/mcp-1c-tools/docs/1c-syntax-checker-mcp.md → Comparing two BSL LS reports`, `content/skills/mcp-1c-tools/docs/1c-code-check-mcp.md`, `content/skills/mcp-1c-tools/docs/1c-code-metadata-mcp.md → XSD schemas & validation`. License: `content/skills/1c-platform-help/NOTICE.md`.
