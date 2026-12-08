---
name: 1c-analyst-sppr
description: "Guides a 1C analyst through the optional read-only MCP_SPPR server: SPPR projects, functions, processes, gaps, traceability, drift and invariants. Use when a task relies on 1C:SPPR 2.0 data."
license: MIT
---

# 1c-analyst-sppr — 1C analyst work with the optional `MCP_SPPR` (read-only)

This skill describes how a 1C systems analyst or project manager works with the local stdio server `MCP_SPPR` (version `0.4.0+`) over configuration snapshots and the **1С:СППР 2.0** project model. It works under the rule `analyst-contract`. Write replies and produced documents in Russian; keep tool names, field names and 1C object names as they are.

## Boundaries and key limits

- **Read-only only (`readOnlyHint: true`).** The server reads local SQLite indexes and SPPR card snapshots; it never writes, changes cards or syncs anything back to the 1С:СППР infobase.
- **Acceptance of SPPR scenarios is manual.** Use the tools that read SPPR scenarios and test cards (`sppr_scenarios`, `sppr_tests`, `sppr_errors`) only to prepare a **manual functional acceptance checklist** (`/acceptance`) and to analyse defects. No automated test scenarios or test frameworks.
- **Data completeness.** Always check `total`, `truncated`, `snapshot_time` and `ungrounded_reason` in answers. If `truncated: true`, read further pages with `offset`/`limit` or narrow the query by `project`/`root_uuid`. If `ungrounded_reason` is not empty, put it into the «Предположения» section and never conclude that objects are absent.

## Full `MCP_SPPR` tool map (26 read-only tools)

### Index status and full-text search over the SPPR configuration
| Tool | Purpose |
|---|---|
| `sppr_index_status` | Readiness of the configuration and model indexes, export date (`snapshot_time`), technical-project status summary |
| `sppr_search` | Full-text BM25 search over the SPPR configuration export and overview (filter `source_prefix`) |
| `sppr_explain` | Supporting corpus passages for explaining an SPPR term or mechanism |
| `sppr_traceability` | Candidate links of a requirement across the configuration (`by_category`) and matching project cards (candidates, not a guaranteed graph) |
| `sppr_sources` | Paged list of indexed corpus sources with chunk counts |
| `sppr_read_source` | Paged reading of the ordered chunks of one source by its `source` path |

### Projects, technical projects, model and entity navigation
| Tool | Purpose |
|---|---|
| `sppr_projects` | SPPR projects from the infobase snapshot (code, name, number of technical projects) |
| `sppr_technical_projects` | Technical projects filtered by owner (`project_uuid`), Russian status, section, version and text, plus `status_counts` |
| `sppr_object` | Full card of a project, technical project or any model object by `uuid` or by `code`/`type` (with Markdown text and `связанная_реализация`) |
| `sppr_model_search` | Full-text search over the project model (`type="process_step"` — requirements on steps; `type="scenario_step"` without `project` — reusable steps) |
| `sppr_functions` | System functions: full code, name, subsystem, parent |
| `sppr_subsystems` | Subsystem hierarchy, `in_storage` flag and number of metadata objects in each |
| `sppr_metadata` | Model metadata objects by kind (`kind`), repository flag (`in_storage`) and subsystem composition (`include_children`) |
| `sppr_processes` | Business processes of a project or those linked to a given UUID (`related_to`) |
| `sppr_process_steps` | Steps of a chosen process in full-code order, with links to requirement cards |
| `sppr_scenarios` | User scenarios of a project or linked to an object (`related_to`), used to prepare the manual `/acceptance` checklist |
| `sppr_tests` | SPPR test cards (read the list and phases only, to map them to manual acceptance; no automated test runs) |
| `sppr_errors` | Registered defects by project, linked object and exact Russian status |
| `sppr_target_tasks` | Project target tasks by status («Запланирована», «Активна», «Выполнена», «Отменена») |
| `sppr_mechanisms` | Mechanism functions and their embedding status per metadata object |

### Coverage, links and architecture control
| Tool | Purpose |
|---|---|
| `sppr_gap` | Independent "done / not done" counters: technical-project statuses, target tasks, embedding, objects outside the repository (`detail=true` returns the list) |
| `sppr_links` | Incoming and outgoing links of an object recorded in the model, by `uuid` (`direction`, `kind`) |
| `sppr_diagram` | Diagram of confirmed links (`view`: `subsystems`, `process`, `traceability`, `metadata_er`; formats `mermaid`, `likec4`, `plantuml`) |
| `sppr_export_openspec` | Draft `proposal.md`, `design.md`, `tasks.md` returned in the MCP answer for a technical-project or function `uuid` (writes nothing to disk; use only when the user has enabled OpenSpec) |
| `sppr_drift` | Compares the SPPR model metadata with an actual object list or a JSON snapshot (`in_sppr_not_in_code`, `in_code_not_in_sppr`, `storage_mismatch`) |
| `sppr_invariants` | Reads architecture rules and constraints (`rule_id`, `scope`, `constraint`, `source_uuid`, `gap`) from technical-project cards and local `arch-rules/*.yaml` |

## Four typical analyst scenarios

### Scenario 1. Requirements coverage and project status audit
1. Call `sppr_index_status`; make sure the model is current and record `snapshot_time`.
2. Find the project with `sppr_projects`, then get the overall picture with `sppr_technical_projects` and `sppr_target_tasks`.
3. Call `sppr_gap(project=<uuid>, detail=true)` and list open technical projects, open tasks and metadata objects outside the repository (`in_storage=false`).
4. Check open defects with `sppr_errors(project=<uuid>)` and write the summary to `specs/<case>/sppr-audit.md`.

### Scenario 2. Collecting SPPR context before a new specification (`/tz`)
1. Find the affected subsystem (`sppr_subsystems`) and functions (`sppr_functions`), or search by meaning (`sppr_model_search`).
2. Open the relevant technical-project and function cards with `sppr_object(uuid=...)` and check the applicable architecture constraints with `sppr_invariants(project=<uuid>, subsystem=...)`.
3. Move the confirmed facts, with the UUIDs of the SPPR cards, into the «Подтверждённые факты» section of `specs/<case>/tz.md`.
4. Always reconcile the actual object set with the real configuration (through `1c-graph-metadata-mcp` (GraphMetadataSearch) or `sppr_drift`).

### Scenario 3. Finding gaps between the SPPR model and the implementation (`sppr_gap` + `sppr_drift`)
1. Call `sppr_gap(project=<uuid>, detail=true)` to find objects outside the repository and unfinished mechanism embedding (`sppr_mechanisms`).
2. Take the actual object list of the affected subsystem from `1c-graph-metadata-mcp` or from the XML/EDT export tree and pass it to `sppr_drift(project=<uuid>, actual_objects_list=...)`.
3. Record the discrepancies (`in_sppr_not_in_code`, `in_code_not_in_sppr`, `storage_mismatch`) in the risks and open-questions table for the project manager and the architect.

### Scenario 4. Tracing a business process to 1C metadata and manual acceptance
1. Find the process with `sppr_processes(project=<uuid>, query=...)` and get its ordered steps with `sppr_process_steps(process=<uuid>)`.
2. For each step follow the links with `sppr_links(uuid=<step_uuid>)`: to requirements (`sppr_object`), metadata objects (`sppr_metadata`) and user scenarios (`sppr_scenarios`).
3. Build an overview diagram with `sppr_diagram(project=<uuid>, view="traceability", root_uuid=<process_uuid>, format="mermaid")` (or hand it to `/process` for rendering with `diagram-design`).
4. From the user scenarios found (`sppr_scenarios` + `sppr_object`), assemble the **manual acceptance checklist** with `/acceptance`.

## Connection

A ready stdio configuration template is `examples/sppr-mcp.json` in this skill's directory. The step-by-step connection guide (DSH first, then Cursor, Claude Code and Codex) is `docs/sppr-analyst-guide.md` in this skill's directory.
