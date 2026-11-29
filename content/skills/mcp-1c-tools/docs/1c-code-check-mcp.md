# 1c-code-check-mcp — tool catalog

1С:Напарник: code review and technical code checking, AI rewrite / modify, platform documentation by version, ITS standards, configuration documentation.

> Load this file only if the `1c-code-check-mcp` server is actually available in the current session.

## Code analysis & modification

| Tool | Purpose | When to use |
|---|---|---|
| **check_1c_code** | `code` **or** `files`; technical check: syntax, logic, performance | After writing code — find bugs and performance issues |
| **review_1c_code** | `code` **or** `files`; code review: style, ITS standards, naming, structure | After writing code — verify standards compliance |
| **rewrite_1c_code** | `code` **or** `files`, optional `goal`; AI rewrite proposal | When code needs significant improvement |
| **modify_1c_code** | required `instruction`, optional `code` **or** `files`; modify/generate proposal | Targeted fixes, specific bug fixes, feature additions |
| **ask_1c_ai** | required `question`, `create_new_session=false`, optional `files` | Architectural questions, concept explanations, advice |

A `check_1c_code` entry in `checks[]` with status `partial` (`code_truncated`) or `skipped` is not a clean check of what it missed.

## Passing code with `files`

- Prefer `files` for a saved module; pass exactly one of `code` / `files` (`modify_1c_code` may omit both to generate from `instruction`). A Windows/UNC client path works only through an operator-declared `ONEC_AI_WORKSPACE_PATH_MAP` — never guess a mapping or retry path variants; one invalid file refuses the whole call.
- A one-file call returns `sources[].text_sha256`, matching a proposal's `original_hash`; several files are concatenated and are not one patch target.

## Timeouts and transport retries

- One budget (`ONEC_AI_OPERATION_TIMEOUT`, default 300 s) bounds the call, and network errors and HTTP 5xx are retried inside it: a large module may run for minutes — do not re-issue a slow call.
- `error` is a string code (`operation_timeout`, `transport_failure`, `token_rejected`, `budget_exceeded`, `no_active_tariff`, `rate_limited`, …); report it with the attempts the diagnostic names, never resend. Key refusals get no retry or fallback prompt: 429 / `rate_limit_exceeded` → `rate_limited`, and the answer says when to ask again («через N с»).

## Documentation & knowledge base

| Tool | Purpose | When to use |
|---|---|---|
| **search_1c_documentation** | Search platform documentation for a specific version (`v8.3.25`) | Verify method signatures in a specific version, version-specific platform features |
| **its_help** | Search the ITS knowledge base (standards, methodology) | Find ITS standards, best practices. **Returns document IDs → use `fetch_its`** |
| **fetch_its** | Read the full content of an ITS document by ID | **Always after `its_help`** — read every found article. Special IDs: `root`, `v8std` |
| **diff_1c_documentation_versions** | Compare documentation between platform versions | Changes between versions (`v8.3.25` → `v8.5.1`) |
| **config_help** | Search documentation for specific configurations (ERP, БП, ЗУП, УТ) | Configuration-specific business logic, object descriptions |

## Key ITS workflow

`its_help` → get document IDs → `fetch_its` for each ID → read the full content. **Never ignore ITS article references without `fetch_its`.** `fetch_its` is paged: continue with `offset = page.next_offset` while `page.has_more`. `content_origin: model_answer` is the model's text, not ITS. `its_help` with `structured_records_available: false` returned no IDs.

## Notes on AI tools

`ask_1c_ai`, `rewrite_1c_code`, `modify_1c_code` are non-deterministic. Their output is a draft hint, not authority. Generated / rewritten code is **always** re-validated: `syntaxcheck` + `check_1c_code` + `review_1c_code`.

`rewrite_1c_code` and `modify_1c_code` return a **proposal**, never write the workspace. Apply it only when `safe_to_apply` is true, validation is acceptable, and the current source hash still equals `original_hash`; then run the validators against the actual saved result.

## Call limit

Budget, blocking severities (`critical` / `error` for `check_1c_code`, `error` for `review_1c_code`) and the confirmation rule are owned by `content/rules/verification-policy.md → Validator budget`. Tool-specific: never re-call against unchanged code; for pure metadata-XML changes with no BSL touched use `verify_xml` instead.
