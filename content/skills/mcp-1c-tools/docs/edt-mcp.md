# edt-mcp — tool catalog

Live access to a running **1C:EDT** instance and its workspace: the in-memory model, validation markers, native navigation and refactoring, metadata and forms, application launch / DB update, debugging and profiling. Upstream: [DitriXNew/EDT-MCP](https://github.com/DitriXNew/EDT-MCP), installed into EDT itself by `content/commands/install-edt-mcp.md` and exposed over local stdio or Streamable HTTP on loopback (default `http://127.0.0.1:8765/mcp`; `/mcp/plaintext` for clients that need full text in `content[0].text`).

> Load this file only when the project uses EDT (`.dev.env` `USE_EDT=true`) **and** EDT-MCP tools are actually exposed in the current session. A client-config entry or a responding `/health` endpoint proves the plugin, not the session. Process rules for EDT projects — `content/rules/edt-workflow.md`; this file is the server-side catalog.

This server is **conditional**, unlike the 1C MCP bundle: it exists only on a workstation where EDT is installed, running, and holding the project workspace. A closed EDT means the tools disappear, not that the project changed.

## Parameters, addressing and help — ask the server, not this file

EDT-MCP ships its own live reference and workflow skills:

- **`get_tool_guide`** — the authoritative per-tool guide (what it does, every parameter, how it behaves), generated from the running server. Use `mode=summary`, `section=<heading|#anchor>`, or `query=<text>` to fetch only the relevant section before the first non-obvious call; upstream's `docs/tools/` pages are generated from the same source.
- **Built-in `skill://` resources (`EDT-MCP 2.33.0+`)** — six short workflow skills (`edt-work-through-tools`, `edt-metadata-changes`, `edt-bsl-code`, `edt-module-address`, `edt-long-operations`, `edt-run-and-debug`) exposed via `resources/list` + `resources/read` (and `skills/list` / `skills/get` on MCP `2026-07-28`; legacy stdio on older protocol versions does not advertise resources). Tool guides and error messages point directly to the matching `skill://` resource.
- **`list_toolsets`** / **`enable_toolset`** — progressive disclosure (off by default). When it is on, only `core` appears in `tools/list`; call `list_toolsets`, then `enable_toolset`, then **re-request `tools/list`**. Important distinction: `enable_toolset` only controls progressive-disclosure visibility and **does not enable tools disabled in EDT Preferences** (`git`, `ask_workmate`, `get_form_screenshot`, and the optional `workmate` group are disabled by default).
- **`get_server_status`** / **`get_edt_version`** — confirm the connected EDT version, transport status (`ipc`/HTTP), and configured **Allowed roots** names before reporting an EDT-side result.
- **Module and external-path contract (`EDT-MCP 2.33.0+`):** module tools take **`fqn` + `moduleType`** (e.g. `fqn: "Catalog.Goods", moduleType: "ManagerModule"`; `moduleType` is optional for single-module objects) instead of file paths (`modulePath`, `filePath`, `formPath`, `templatePath`, `fileMask`), with no legacy alias fallback. `read_module_source` reads BSL modules only — use `get_metadata_details` or `template_content` for templates. In windowed EDT, locations outside a project use `<root>/<relative path>` from `Allowed roots` (no raw absolute host paths; tool responses hide host folders). On older installed plugin versions, verify parameter names via `get_tool_guide`.

This ruleset deliberately does not restate EDT-MCP parameter lists: the server version on the user's machine is the truth, and a stale copy here would be worse than no copy.

## Toolsets

| Toolset | Tools | Use for |
|---|---|---|
| **Core** | `get_edt_version`, `get_server_status`, `get_tool_guide`, `list_toolsets`, `enable_toolset`, `list_projects`, `list_modules`, `read_module_source`, `search_in_code`, `get_module_structure`, `get_metadata_objects`, `get_metadata_details` | Orientation inside the workspace: which projects / modules exist, what an object looks like, read a BSL module. |
| **Code** | `read_method_source`, `write_module_source`, `find_references`, `go_to_definition`, `get_symbol_info`, `get_content_assist`, `get_method_call_hierarchy`, `get_outgoing_structures`, `validate_query`, `semantic_index`, `semantic_search` | Reading and block-editing BSL with EDT's own resolver; exact references and definitions as EDT sees them right now. |
| **Metadata** | `create_metadata`, `modify_metadata`, `delete_metadata`, `apply_metadata_changes`, `rename_metadata_object`, `adopt_metadata_object` (`adopt`/`status`/`update`), `clone_metadata_set`, `template_content`, `get_configuration_properties`, `list_configurations`, `list_subsystems`, `get_subsystem_content`, `list_common_pictures`, `export_common_picture`, `create_launch_config`, `delete_launch_config` | Metadata mutations in an EDT-format tree — the EDT equivalent of the `1c-metadata-manage` gate (`content/rules/edt-workflow.md`). |
| **Project** | `get_project_errors`, `get_problem_summary`, `get_markers`, `get_check_description`, `revalidate_objects`, `apply_quick_fix`, `project_checks`, `resync_to_disk`, `update_database`, `create_infobase`, `delete_infobase`, `set_infobase_credentials`, `export_configuration_to_xml`, `import_configuration_from_xml`, `import_existing_project`, `import_project_from_file`, `build_external_objects`, `clean_project`, `create_project`, `delete_project`, `set_extension_base_project`, `list_git_branches`, `create_git_branch`, `switch_git_branch`, `set_branch_infobase`, `get_event_log`, `get_platform_documentation`, `get_mcp_history`, `get_bm_activity`, `validate_xdto_package` | EDT validation, model↔disk synchronization, opening an existing EDT folder in place (`import_existing_project`) or importing XML/`.cf`/`.cfe`, branch↔infobase bindings, infobase and build operations. |
| **Comparison** | `compare_configurations`, `get_comparison_node` | Three-way comparison against git revisions and inspecting diff nodes. |
| **Git** | `git` *(disabled by default in Preferences)* | Whitelisted raw git CLI subcommands inside a project repository. |
| **Forms** | `get_form_layout_snapshot`, `get_form_screenshot` *(disabled by default)*, `get_template_screenshot` | Inspecting what a form / template actually looks like after a change. |
| **Testing** | `get_job_status`, `cancel_job`, `ask_workmate` *(disabled by default)* | Polling/cancelling background jobs returned by any long-running tool, and delegating a question to 1C:Workmate. |
| **Debug** | `launch` (`debug_launch` on older versions), `debug_status`, `get_applications`, `set_breakpoint`, `list_breakpoints`, `remove_breakpoint`, `resume`, `step`, `wait_for_break`, `get_variables`, `set_variable`, `evaluate_expression`, `terminate_launch` | Driving a real debug session against a running application. |
| **Profiling** | `start_profiling`, `stop_profiling`, `get_profiling_results`, `manage_profiling_results` | Measuring instead of guessing on a performance task. |
| **Tags / Translation** | `get_tags`, `get_objects_by_tags`, `get_translation_project_info`, `generate_translation_strings`, `translate_configuration` | EDT tagging and the translation subsystem. |
| **Workmate** | `workmate_*` *(optional on EDT 2027.1 with Workmate installed; disabled by default)* | Runtime Workmate registry exposed only when explicitly opted in by the user; EDT-MCP's own path/safety guarantees do not cover `workmate_*`. |

Toolset composition and tool names follow the installed plugin version — `list_toolsets` is authoritative when this table and the session disagree.

## Which server first

EDT-MCP does **not** replace the 1C MCP bundle. The bundle owns indexed and external knowledge; EDT-MCP owns the live IDE.

| Question | Server |
|---|---|
| Semantic code search, impact analysis, call chains across the configuration, business search | `1c-graph-metadata-mcp` / `1c-code-metadata-mcp` |
| Platform documentation, БСП / SSL, ITS standards, code templates, project memory | `1C-docs-mcp`, `1c-ssl-mcp`, `1c-code-check-mcp`, `1c-templates-mcp` |
| BSL syntax / style / quality verdicts | `1c-syntax-checker-mcp`, `1c-code-check-mcp` (Gates 1–3 are unchanged in EDT projects) |
| What is broken **in the workspace right now**, per EDT's own validators | `edt-mcp` (`revalidate_objects` → `get_project_errors` / `get_problem_summary`) |
| Exact references / definitions as EDT resolves them; content assist at a caret | `edt-mcp` |
| Metadata mutation in an **EDT-format** (MDO) tree | `edt-mcp` |
| Metadata mutation in a **Designer XML dump** | `1c-metadata-manage` skill — unchanged hard gate |
| Applying configuration changes to an infobase from the IDE, launching, debugging, profiling | `edt-mcp` |
| Running BSL / a query against a live infobase without EDT | `1c-data-mcp` |

`search_in_code` is a literal / regex textual sweep and is **not** ru/en dialect aware — it misses the other BSL language variant. It ranks with `rg` (`content/rules/mcp-first-search.md → Route by question`): fit for text questions on the live workspace, never a substitute for indexed analysis.

## Safety and discipline

- **Destructive operations require consent by default** — `delete_metadata`, `rename_metadata_object`, `delete_project`, `delete_infobase`, `update_database`, and `modify_metadata` when it changes a data type. The prompt is the user's decision point. Never disable it on the user's behalf: the "Allow all" consent level and the `EDT_MCP_DESTRUCTIVE_CONSENT=allow` override are for unattended automation the user explicitly asked for, and you must say what they remove.
- **Full trust surface.** The server exposes filesystem, code-writing, DB-update and debug operations to every connected client. Loopback binding is the default and should stay; a non-loopback bind requires an auth token and a trusted network. Never print or commit that token.
- **The model is the authority, the disk lags.** `resync_to_disk` flushes model → disk and reports desync. Reconcile before mixing EDT-MCP with file-level tools, and never alternate owners on one artifact — canon: `content/rules/edt-workflow.md → Model vs disk — the synchronization rule`.
- **Background jobs are not blocking calls.** `ask_workmate` and long-running project/infobase/XML/git tools (`create_project`, `delete_project`, `create_infobase`, `delete_infobase`, `rename_metadata_object`, `export_configuration_to_xml`, `set_extension_base_project`, `git` network/merge ops) can return a `jobId`; poll with `get_job_status`, stop with `cancel_job`. Do not re-launch a job because the first call returned before the run finished.
- **Debug / profiling / `update_database` act on a real application.** Confirm the target is a dev / test base first, exactly as the deployment slash commands require.
- **`import_existing_project` vs `import_configuration_from_xml`:** `import_existing_project` attaches an existing EDT project folder (`.project`, `DT-INF/`, `src/`) to the workspace in place; `import_configuration_from_xml` and `import_project_from_file` create a **new** project and do not update the current one. Confirm with the user before any export/import round trip.
- **Budget rules are unchanged** (`mcp-policy.md → B.1`, `C.1`): no repeated calls against unchanged state, and EDT markers do not open a retry loop of their own. `get_mcp_history` shows what this session already asked — use it instead of re-running a call to remember its result.
