---
name: mcp-1c-tools
description: "Router for non-memory 1C MCP operations: server selection, operation skill and fallback. Load when 1C MCP is exposed; memory-only uses project-memory.md."
---

# MCP tools for 1C — router

Apply `content/rules/tool-policy.md` before routing (`.dev.env` `TOOL_*` policy plus callable tools and verified scope). Obligations and typed-error recovery: `content/rules/mcp-policy.md`; validator budgets: `content/rules/verification-policy.md`; search: `content/rules/mcp-first-search.md`; full-cycle playbooks (not quick-fix): `content/rules/tooling-playbooks.md`.

**Project scope.** For extensions or a multi-project graph, resolve the base `project_id` / server selector per `content/rules/multi-contour-search.md` and pass it on every scoped call; reuse a valid mapping until the workspace or server context changes.

**User-level Unica stack** (`unica`/`user-unica` exposed): load `content/rules/unica-stack.md`, route through `content/skills/unica-dev/SKILL.md`; the Docker table below is the bundled-stack default.

## Need → operation skill

Load the skill for the operation, not this whole catalogue. Each skill lists the exact argument names of its tools and example calls; no schema fetch is needed for a tool it names.

| Need | Skill | Servers |
|---|---|---|
| Analysis search for BSL code (by behaviour, module layout, context members; literal text & exact declarations → `rg`) | `content/skills/1c-code-search/SKILL.md` | graph, code |
| Facts about a metadata object: passport, attributes, tabular-part columns, objects by category or description | `content/skills/1c-meta-info/SKILL.md` | graph, code |
| Callers, usages, event subscriptions, impact, register writers, extension layers | `content/skills/1c-impact/SKILL.md` | graph, code |
| Read forms, form artifacts, XSD / format specs before a form change | `content/skills/1c-form-inspect/SKILL.md` | code, graph, docs |
| Validate changed BSL and metadata XML (Gates 1–3, 5) | `content/skills/1c-validate/SKILL.md` | syntax, checker, code |
| Platform reference, capability check, БСП API, routed standards, ITS, configuration docs | `content/skills/1c-platform-help/SKILL.md` | docs, ssl, checker, code |
| Templates as the base | `content/skills/1c-templates-memory/SKILL.md` | templates |
| Memory recall / save (independent entry point) | `content/rules/project-memory.md` | cognee, openviking, templates |
| Run a query or fragment in the live infobase, last event-log error | `content/skills/1c-live-ib/SKILL.md` | data |
| Check behaviour in the 1C interface (thin client): forms, fields, tables, commands, messages | `content/skills/1c-qa-testing/SKILL.md` + `content/rules/qa-testclient.md` | qa |
| Create / edit / remove metadata, forms, roles, DCS, MXL, infobases | `content/skills/1c-metadata-manage/SKILL.md` | scripts, not MCP |
| Live 1C:EDT workspace (`USE_EDT=true` only) | `docs/edt-mcp.md`, `content/rules/edt-workflow.md` | edt |

## Server catalog

The operation table above is sufficient for ordinary routing. Read [server-catalog.md](docs/server-catalog.md) only to identify an unfamiliar server/alias, find a server-specific reference, or select an optional pre-alpha integration. Do not load the whole catalog before a known operation.

## Fallback chain

**Project source** — `content/rules/mcp-first-search.md`. Text and counts go to `rg`. For analysis use graph → mapped code → scoped files, skipping unavailable or uncovered routes. Without an eligible index use files immediately. Note the gap once. Multiple roots and selectors — `content/rules/multi-contour-search.md`.

**External knowledge** has no interchangeable fallback chain. Select only the relevant eligible provider. Missing templates: disclose no template check; memory: `project-memory.md`; routed standards: `help-corpus-retrieval.md`; validators/live IB: `verification-gates.md`. An unavailable source never proves API absence or a passed check; block dependent design when authoritative facts are missing.

Open `docs/<server>.md` once per server per session and only for a mode or response shape the operation skill does not cover; the environment descriptor wins over any document here.
