---
description: "Unica MCP stack."
alwaysApply: false
category: tooling
---

# Unica-first user MCP stack

Personal user-level stack: **Unica MCP is the first source for 1C configuration work**; the bundled Docker MCP servers are optional and never required when the user-level servers below are exposed. Load this rule before routing 1C operations on such a stand; operation details are in `content/skills/unica-dev/SKILL.md`. Apply `content/rules/tool-policy.md` and `content/rules/mcp-policy.md` except where this profile explicitly remaps a provider. On conflicts, Unica wins; never invent API, metadata or ITS facts.

## Workspace and Unica contract

- Every Unica call carries the absolute `workspace` (project root containing `v8project.yaml`); never pass `cwd`. The MCP proxy adds `workspace` to the live schema and forwards it; check `workspaceRoot` in the first `unica.view {}` answer, then take source-set names from the response.
- Tools: `unica.view`, `unica.search`, `unica.resolve`, `unica.check`, `unica.diff`, `unica.apply`, `unica.run`, `unica.docs`, `unica.task.get`, `unica.task.result`, `unica.task.cancel`. Load the live schema only for an operation not covered by `unica-dev`.
- Read by logical address (`at`); follow returned `branches`/`items`; check `limits` and completeness. For a change prepare `unica.apply` with `at` + operations, review inputs/effects, then execute the same plan with its `executionToken`. After writing, validate with `unica.check` and read the changed node back.
- While Unica is ready, do not read or edit 1C sources with `Read`/`Grep`/ad-hoc `.py`/`.ps1` and do not hand-edit `Module.bsl`, `Form.xml` or metadata XML. File fallback is allowed only when Unica is unavailable or has no operation for the job; mark the loss of coverage and the reason in the report.
- If a Task is returned, keep its id and wait with MCP Tasks or `unica.task.get`/`unica.task.result` according to the answer; never re-run the original tool for waiting. In replies call XML sources **конфигурация**, not «дамп».

## Provider remap (user-level servers)

If these servers are exposed, use them instead of the bundled Docker servers named in `content/rules/mcp-policy.md` / `content/skills/mcp-1c-tools/SKILL.md`:

| Need | User-level server (aliases) | Skill / entry |
|---|---|---|
| Configuration XML, search, forms, DCS, MXL, roles, apply/run | `unica` (`user-unica`), in BB also `bb-unica` | `content/skills/unica-dev/SKILL.md` |
| ITS, typical configs, `check_1c_code`, `review_1c_code` | `1c-ai-mcp` / `user-1c-ai-mcp` | `content/skills/1c-platform-help/SKILL.md` |
| БСП 3.1.11 API (`ssl_search`, `…Переопределяемый`) | `1c-bsp` / `user-1c-bsp` | `content/skills/1c-platform-help/SKILL.md` |
| Code templates (`templatesearch`, `list_templates`, `get_template`) | `1c-templates` / `user-1c-templates` | `content/skills/1c-templates-memory/SKILL.md` |
| BSL cursor APIs (hover, types, references) | `user-bsl-language-server` | optional fallback, not XML metadata source |
| Live infobase rows in a project publishing INFATON MCP35 | `project-<n>-<project>-MCP35` | `content/skills/1c-live-ib/SKILL.md` |
| Thin-client UI and Gherkin scenarios | `VanessaAutomation` / `user-VanessaAutomation` | `content/skills/vanessa-automation/SKILL.md`; logic tests often YaXUnit |
| Jira / Confluence | `jira` / `user-jira`, `confluence` / `user-confluence` | `content/rules/atlassian-mcp.md` |
| Shared memory | `cognee` / `user-cognee` | `content/rules/project-memory.md`, `content/skills/cognee-memory/SKILL.md` |

When a provider is absent, use its documented fallback; absent user-level servers are not failures of `TOOL_*` keys and a missing Docker server is not a blocker for this profile. Do not probe raw HTTP endpoints or substitute unavailable tools.

## Validation chain

Changed BSL: `unica.check` on the module/object address (or `unica_check` naming in tools) -> `check_1c_code` (`logic`, `performance`) -> `review_1c_code` (style/ITS) within the budget of `content/rules/verification-policy.md`. If Unica is down, use BSL Language Server `analyze_file` when exposed, otherwise report the validator unrun under Risks. Changed metadata XML/forms/roles/DCS/MXL: run the shipped validators of `content/skills/1c-metadata-manage/SKILL.md`. Never feed syntax-broken code to AI validators; `syntaxcheck_file`, `verify_xml`, `docsearch` are not mandatory gates in this profile.

## Jira / Confluence

For any Jira, ticket, issue key, JQL, sprint, board or Confluence/wiki/page/CQL request load `content/rules/atlassian-mcp.md` before the first call. Jira writes only on explicit request; Confluence is read-only; keep tokens out of chat, git, `.env` and `mcp.json`.
