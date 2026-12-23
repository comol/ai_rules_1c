---
name: 1c-dev
description: "Dispatcher for the user 1C MCP stack: Unica first, then Напарник/1c-ai-mcp, BSL LS, БСП, templates, VanessaAutomation, project MCP35. Load on any 1C workspace with those user servers."
---

# 1c-dev — user MCP dispatcher

Canon: `content/rules/unica-stack.md`. Load this skill first, then the operation skill for the job. In replies call XML sources **конфигурация**, not «дамп». Do not require the bundled Docker servers when the user-level stack below is exposed; fall back to `content/skills/mcp-1c-tools/SKILL.md` only when it is the active stack.

| Need | User-level server / alias | Entry |
|---|---|---|
| Configuration XML: read, search, forms, DCS, MXL, roles, apply/run | `unica` / `user-unica` (BB: `bb-unica`) | `content/skills/unica-dev/SKILL.md` |
| ITS, typical configs, `check_1c_code`, `review_1c_code` | `1c-ai-mcp` / `user-1c-ai-mcp` | `content/skills/1c-platform-help/SKILL.md` |
| БСП 3.1.11 API (`ssl_search`) | `1c-bsp` / `user-1c-bsp` | `content/skills/1c-platform-help/SKILL.md` |
| Code templates (`templatesearch`) | `1c-templates` / `user-1c-templates` | `content/skills/1c-templates-memory/SKILL.md` |
| Cursor BSL APIs (hover, types, references) | `user-bsl-language-server` | syntax fallback, never an XML source |
| Live rows of the running infobase | project `project-<n>-<project>-MCP35` | `content/skills/1c-live-ib/SKILL.md` |
| Thin-client UI and Gherkin scenarios | `VanessaAutomation` / `user-VanessaAutomation` | `content/skills/vanessa-automation/SKILL.md` |
| Jira / Confluence | `jira`/`user-jira`, `confluence`/`user-confluence` | `content/rules/atlassian-mcp.md` |
| Shared memory | `cognee` / `user-cognee` | `content/rules/project-memory.md`, `content/skills/cognee-memory/SKILL.md` |

## Operation map

- Locate implementation, callers, impact: `content/skills/1c-code-search/SKILL.md`, `content/skills/1c-impact/SKILL.md`.
- Metadata facts and structure: `content/skills/1c-meta-info/SKILL.md`.
- Forms before change: `content/skills/1c-form-inspect/SKILL.md`.
- Edit metadata/forms/roles/DCS/MXL: `content/skills/1c-metadata-manage/SKILL.md`; logical BSL edits go through `unica.apply` plan + `executionToken`.
- Validate and review: `content/skills/1c-validate/SKILL.md`; gates: `content/rules/verification-gates.md`, `content/rules/verification-delivery.md`, budget: `content/rules/verification-policy.md`.
- Unica workspace contract: pass absolute `workspace` containing `v8project.yaml`; never `cwd`; see `content/rules/unica-stack.md`.

## Conflicts and fallbacks

- Unica wins overlapping user skills; user-level servers are not controlled by bundled `TOOL_*` keys. An absent user-level server uses its documented fallback; do not probe raw HTTP endpoints.
- If a user-level server is unavailable or has no operation for the job, say so and mark the coverage gap; never invent API, metadata or ITS facts. Tests and fixtures stay in the authorized dev/test base; reads stay read-only unless explicitly authorized.
