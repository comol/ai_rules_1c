# 1c-graph-metadata-mcp — tool catalog

Graph metadata server: scoped Neo4j graph, BSL call graph, forms, evidence, impact and project lifecycle. Structural/template tools are deterministic; `answer_metadata_question` and natural-language `search_metadata` require an LLM unless the deployment is in graph-only mode.

> Load this file only if `1c-graph-metadata-mcp` is actually exposed in the current session. The published surface varies with `MCP_TOOL_PROFILE` (default `standard`) and feature gates; `list_graph_capabilities` / `get_graph_tool_schema` are authoritative.

## Contract and scope — read before calling

1. Current images (since 27.09.2026) use the slim `contract_version: "2.0"` envelope (older: 1.x): `contract_version`, `context`, `total`, `returned` are always present, empty/false/null optional fields are omitted, the payload is in `items`, `text`, `nodes`/`edges` or `data`.
2. Every tool accepts paging controls `cursor` and `max_items`; project-data tools also `project_id` and optional `generation`. Take the project from `list_graph_projects`, match it to the current source roots and pass it explicitly on every supported scoped call, retries and pages included. Never pick the first/default project or derive an ID from an extension name. The exposed schema wins for older/different surfaces: without a selector, require verified fixed/session/entity scope or use another scoped route; never add a rejected parameter.
3. `project_id` is the security/data scope; the legacy `project_name` argument of some tools is only an in-graph filter, never a substitute for scope.
4. If `truncated` is true, read `truncation_reason` / `limits` and continue with the opaque cursor using exactly the same project, generation and query. A cursor is bound to the tool, query, generation and plugin epoch.
5. Errors are typed (`project_not_registered`, `stale_generation`, `invalid_argument`, `invalid_cursor`, `timeout`, etc.). Do not retry with guessed argument names.
6. `warnings` describe **that answer** (a failed lane, a missing index such as `tabular_part_columns_not_indexed`); installation-wide notices live in `list_graph_capabilities`. `degraded: true` — a lane this answer needed was unavailable: record it, do not re-run hoping for another lane.
7. `execute_metadata_cypher` has been removed. Never ask for or attempt arbitrary client Cypher; use an allow-listed `run_graph_cypher_template` (below) or a typed graph tool.
8. Resolve an ambiguous entity once with `resolve_graph_entity` and reuse its returned identity in the format each tool accepts (path tools take entity references, domain tools may require names); never reconstruct `node_id`, keys or edge refs by hand. `data.status: "ambiguous"` with `items: []` is **not a negative answer**: re-run with the intended `data.candidates[].node_id` (`trace_call_chain(node_id=...)`, `resolve_graph_entity`).

### Base configuration and extension layers

1. When the server's extension catalog has ingested the relevant sources, the base and discovered extensions are ordered **layers of the same `project_id`**; extension names are not project IDs. Bind the base project returned by `list_graph_projects` to the current source roots and keep that scope on all project-data calls; several projects without a verified root mapping are an ambiguity to resolve, not a list-order pick. A project search catalog does not establish ingestion: a base-only graph answers only within that coverage; uncovered contours follow `content/rules/multi-contour-search.md`.
2. Never call `register_graph_project` once per extension or invent a `project_id` from `EXTENSION_NAME`: isolated project scopes cannot build the base↔extension `EXTENDS` / `OVERRIDES` relationships that effective-runtime answers need. An empty `list_graph_projects` right after a container start — *Registry after a restart* below.
3. For the indexed effective implementation, call `resolve_effective_entity(project_id, object_name, entity_kind, entity_name)` (`MetadataObject` without `entity_name` for an object, otherwise the kind and its own `entity_name`) and read `data.layers`, `effective`, `superseded`, `wrapping`, `extending`, warnings and `ambiguous_order` instead of picking the last search hit. A `Routine` answer carries `execution_flow.steps` in run order, each with `phase` (`before` / `instead` / `body` / `modified_body` / `after`) and `requires_proceed_from` (the step runs only if that `&Вместо` calls `ПродолжитьВызов`); an `order_status` other than `declared` → report the uncertainty, make no order claim. A claim about a running infobase additionally needs evidence tying those sources, active extensions and order to that named target; source analysis alone remains a source conclusion.
4. For “what did one named extension change?”, call `compare_base_and_extension(project_id, object_name, extension_name)` — a layer comparison inside the selected base-project scope, not a cross-project one. A general search hit counts for the extension only with returned layer provenance. A result from another project or the base alone is not evidence of absence in the extension.
5. The catalog order is purpose-first (`Исправление` → `Адаптация` → `Дополнение`) and manifest/name order within one purpose. If the response says the order was assumed or ambiguous, report that uncertainty; do not turn it into a proven runtime order.
6. An exhaustive claim about extensions needs a ready/current generation with the expected layers present; a registered project or a fast `completed` refresh does not prove that extension sources were ingested.

### Tools not automatically project-scoped

Discovery/health/contract tools (`get_metadata_prompt`, `get_indexing_status`, `health_graph`, `get_graph_capabilities`, `list_graph_capabilities`, `get_graph_tool_schema`), lifecycle and plugin tools, and ordinary-form file tools get only the universal paging controls from the wrapper; a `project_id` in their own schema is a normal domain argument.

## Recommended workflow

Conditional steps, not a preamble for every lookup: reuse the selected project, resolved identity and known schemas within the session and discover only what is missing.

**Schema lookups are not free.** `get_graph_tool_schema` / the client's tool-schema lookup is for a tool absent from this file and from the operation skills (`1c-meta-info`, `1c-impact`, `1c-code-search`, `1c-form-inspect`), or after an `invalid_argument` / schema rejection — never before every call. A description ending with “More: get_graph_tool_schema(tool).” holds back `Returns:`, examples and internals: for response-field details call `get_graph_tool_schema(tool=<name>)` (one-tool form) and read `details` instead of guessing. Reuse `list_graph_projects` and the verified `project_id` while the workspace/server mapping stays valid; repeat discovery on a project switch or invalidated mapping.

**Time budget.** The server answers with a typed `error.code = "timeout"` after `GRAPH_TOOL_TIMEOUT_SECONDS` (default 25 s). Do not resend the same call: narrow the query, lower `max_items`, or switch to a structural tool. A client-side `fetch failed` on the first call of a session is a transport reconnect, not a server answer — repeat that one call once.

1. `health_graph(project_id=...)` when availability is uncertain (per-lane readiness).
2. `list_graph_projects` → choose `project_id`; `get_graph_project_status` if ingestion/generation readiness matters.
3. `resolve_graph_entity(reference=...)` for a named/path/code reference.
4. The narrow typed tool (`get_object_dossier`, domain relation, path, impact, comparison) rather than broad search.
5. `explain_graph_evidence` / `explain_path` when a decision depends on provenance; a structural answer without evidence is not automatically a release proof.
6. Page until complete when the answer claims exhaustiveness. `truncated`, `exhaustive=false`, `degraded=true`, or unknown readiness forbids a “nothing else exists” conclusion.

### Tabular-part attributes

A generation built from a text report or by an older loader holds only tabular-part **names**, not their columns; `object_tabular_parts`, `list_tabular_parts` and `get_object_dossier` then warn `tabular_part_columns_not_indexed`. Treat that as a closed lane: take the columns from `1c-code-metadata-mcp` `get_metadata_details(object_name=..., sections="tabular_parts")` (or `tabular_part="<name>"`) and say so. Part names stay valid graph evidence; the warning alone does not authorize a rebuild.

## Search and object navigation

| Tool | Primary domain arguments | Use |
|---|---|---|
| `search_metadata` | `query`, optional legacy `project_name` | JSON operation as the **value** of `query` (deterministic, preferred — catalogue below) or natural language (LLM/hybrid lanes, slower, needs embeddings) |
| `search_metadata_by_description` | `query`, optional `top_k`, `filter_type`, `use_fuzzy`, `alpha` | Name/synonym/comment/help fulltext + vector search |
| `business_search` | `query`, optional `top_k`, `filter_type`, `include_structure` | Business-semantic search, only with the business-info lane (`CALCULATE_BUSINESS_INFO=true`). Disabled → absent from `tools/list` (older builds: `lane_disabled`) and closed for the configuration: change lanes, do not rephrase or call it by habit |
| `search_code` | `query`, `search_type="hybrid"`, `top_k=3`, `filter_type`, `detail_level="L1"` | BSL routine search: fulltext for identifiers, semantic for intent; full code only when needed |
| `answer_metadata_question` | `question`, `max_tokens`, `include_code` | LLM/RAG synthesis; non-deterministic hint, verify sources |
| `get_object_dossier` | `object_name`, optional `sections` (list), `event` (`write` / `posting`), `module`, legacy `project_name` | First call for a known object; sections: `structure`, `forms`, `subscriptions`, `roles`, `dependencies`, `code`, `business_info`, `virtual_tables`, `reading_order`. With `event` or `module` and no `sections`, only that part is returned |
| `check_metadata_paths` | `paths` (≤ 100: objects, attributes, tabular parts, columns), optional `project_name` | `present` / `absent` / `unknown` per path, each with a reason; `unknown` is not absent. With extension layers pass `project_name`, otherwise nothing is reported absent |
| `resolve_qualified_name` / `find_by_guid` | `qualified_name` / `guid` | Identity lookup |
| `resolve_graph_entity` | `reference`, optional `reference_kind`, `entity_kind`, `source_path`, `line`, `form_kind` | Resolve a name/path/code location; a source location may replace `reference` |
| `explain_graph_entity` | as `resolve_graph_entity`, plus `relation_kind`, `direction`, `group_limit` | Compact entity card and grouped relations |
| `fetch_graph_nodes` | `node_ids` | Expand compact node IDs returned by graph/path tools |

**Argument naming:** search inputs are `query`; Q&A uses `question`; dossier/object-relationship tools use `object_name`; call traversal uses `routine_name`; movement lookup uses `register_name`. Do not invent `q`, `text`, `prompt`, `full_name`, `object_full_name`, or `query_template`.

**Value formats that fail silently when guessed:**

- `filter_type` (`search_metadata_by_description`, `business_search`) and `category` in JSON operations is the category **as the graph stores it — Russian plural**: `Документы`, `Справочники`, `РегистрыСведений`, `РегистрыНакопления`, `ПланыВидовРасчета`, `Перечисления`, `ОбщиеМодули`, `Обработки`, `Отчеты`, `Константы`. Singular (`Документ`) and English (`Document`) names are normalised by current builds and rejected with `invalid_argument` by older ones; never pass them expecting a different scope.
- `entity_kind` for `resolve_graph_entity` / `explain_graph_entity`: `MetadataObject`, `Symbol`, `Form`, `SourceUnit`, `Chunk`. **`resolve_effective_entity` uses a different set:** `MetadataObject`, `Routine`, `Form`, `Module` (`entity_name` required for the last three). `find_test_artifacts` has no `entity_kind`. Never substitute a 1C category such as `Document`.
- `reference` accepts a dotted qualified name including a tabular part: `Документ.НачислениеЗарплаты.ТабличнаяЧасть.Начисления`.
- `object_name` in `run_graph_cypher_template` arguments is the bare name **without** the category prefix (`НачислениеЗарплаты`); add `category_name="Документы"` when the name exists in several categories (`Начисления` is both a tabular part and a `ПланВидовРасчета`).
- `object_name` in JSON operations (`list_attributes`, `list_tabular_parts`, `object_structure`, …) matches **exactly** when such an object exists, a typed prefix (`Документ.Премия`) acting as a category filter; only otherwise does partial `CONTAINS` apply. `list_objects_by_name` stays partial.

### `search_metadata` JSON operations

`{"operation": "<name>", ...params}` as the value of `query`. The full catalogue with parameter aliases is in `get_metadata_prompt` (~40 KB; once per session at most, only when an operation below does not fit).

| Operation | Params | Answers |
|---|---|---|
| `object_structure` | `object_name` | Header attributes + tabular-part names of one object (paged; the text is `kind: Реквизит / ТабличнаяЧасть` lines) |
| `list_attributes` | `object_name` | Header attributes only |
| `list_tabular_parts` | `object_name` | Tabular parts; columns only when indexed (see *Tabular-part attributes*) |
| `get_attribute_type` | `object_name`, `attribute_name` | Type of one attribute |
| `list_attributes_with_type` | `type_name` (`Документ.Премия` or `ДокументСсылка.Премия`) | Attributes of that **type** across the configuration, not of an object (`object`/`object_name` are rejected); a JSON operation, not a `template_id` |
| `list_objects_by_category` | `category_name` | Objects of a category |
| `list_objects_by_name` | `object_name` (CONTAINS), optional `category` | Name search |
| `list_forms` / `list_enum_values` / `list_resources` / `list_dimensions` / `list_commands` / `list_layouts` / `list_predefined_of_object` | `object_name` | Per-object collections |
| `find_objects_using_object` / `find_usages_of_object` / `find_register_movement_docs` | `object_name` | Usages and movements |
| `resolve_qn` / `find_by_guid` | `qualified_name` / `guid` | Identity |
| `list_modules_of_owner`, `list_module_routines` (`object_name`, `module_type?`), `list_common_module_routines` (`module_name`), `find_routines_by_name` (`routine_name`), `get_routine_body`, `list_callers_of_routine`, `list_callees_of_routine`, `call_graph_subtree` (`routine_name`, `depth?`, `direction?`) | — | BSL code graph |
| `list_form_controls` / `list_form_events` / `list_form_commands` / `list_form_bindings` / `list_form_attributes` | `object_name`, `form_name` | Forms |
| `list_roles_with_access_to_target` (`object_name`), `list_access_targets_of_role` (`role_name`), `get_access_of_role_to_target` | — | Rights |
| `list_extension_objects` (`extension_name`), `find_base_object`, `list_overrides_of_object`, `compare_base_and_extension` | `object_name`, `extension_name` | Extensions |

### `run_graph_cypher_template` templates

`run_graph_cypher_template(template_id=..., arguments={...})`; the current list is also in `get_metadata_prompt` and in the `invalid_argument` error of a wrong id. Values travel in `arguments`; `project_id` stays a top-level contract parameter and is refused inside `arguments`.

| `template_id` | `arguments` | Returns |
|---|---|---|
| `object_attributes` | `object_name` (bare name), optional `category_name` | Header attributes: `name`, `type`, `synonym`, `comment` |
| `object_attribute_properties` | `object_name`, optional `category_name` | Every stored property of each header attribute (~1 KB each — only when a property other than type/synonym matters) |
| `object_tabular_parts` | `object_name`, optional `category_name` | Tabular parts with columns as `{name, type}` (or the `tabular_part_columns_not_indexed` warning) |
| `object_forms` / `object_modules` | `object_name` | Forms / modules of the object |
| `object_neighbours` | `object_name` | Adjacent nodes grouped by relationship |
| `objects_by_name` | `name_pattern` | Objects whose name contains the pattern |
| `objects_in_category` | `category_name` | Objects of one category |
| `object_counts_by_category` | — | Counts per category |
| `extension_interceptor_counts` / `extension_interceptors` | optional `layer_name`; `extension_mode` (second only) | Extension routines per annotation (`&Перед`, `&После`, `&Вместо`, `&ИзменениеИКонтроль`) by layer / each with target method, owner, file and line |

## Relationships and classic impact

| Tool | Primary domain arguments | Use |
|---|---|---|
| `find_objects_using_object` | `object_name` | Objects that use a type reference |
| `find_usages_of_object` | `object_name`, optional `project_name` (`limit` / `offset` are ignored: page with `max_items` / `cursor`) | Exact attributes/dimensions/resources that reference it |
| `find_register_movement_docs` | `register_name` | Documents making movements into a register |
| `trace_impact` | `object_name`, `depth=3`, `direction="downstream"`, optional `relationship_types` | Legacy recursive impact by graph relations |
| `trace_call_chain` | `routine_name` or `node_id`, optional `object_name`, `direction="callees"`, `depth=3`, `response_format`, `continue_from` | BSL callers/callees (edges and limits below) |
| `find_test_artifacts` | optional `object_name` | Locate indexed test artifacts for an object; does not execute tests |

`trace_call_chain`: a handler passed by name (`ОписаниеОповещения`, `ПодключитьОбработчикОжидания`) is a `CALLS` edge with `via`; a background job started by a literal name (`ФоновыеЗадания.Выполнить`, `ДлительныеОперации.ВыполнитьВФоне` / `ВыполнитьФункцию` / …) is a caller with `via: background_job`. A name from a parameter or expression gives no edge, so `no_calls` on an exported routine does not prove dead code. Text mode stops at 200 rows (`limit_reached`). In `response_format="compact_graph"` the walk is whole only when `data.stop_reason == "complete"` (otherwise `depth` / `node_limit`): continue with `continue_from=data.frontier` — the cursor pages the answer, not the walk.

## Evidence-first path, release impact and comparison

Path endpoints and `affected_subgraph.roots` take entity references (returned `node_id` strings); evidence tools use `subject.ref`; `explain_path.path` and `explain_graph_evidence.key` are JSON serialized into a **string** — never pass an object/list there or reconstruct opaque references.

| Tool | Primary domain arguments | Use |
|---|---|---|
| `find_graph_path` | `from_ref`, `to_ref`, optional `direction`, `edge_types`, `max_depth`, `max_paths` | K shortest grounded paths; inspect `exhaustive` and per-edge evidence |
| `explain_path` | `path` (JSON array as a string) | Serialize the returned path `steps` unchanged; inspect ungrounded steps |
| `affected_subgraph` | `roots` (list), `direction="downstream"`, optional depth/kind/edge filters and limits, `include_inferred=false` | Transitive impact with evidence and a bounded frontier |
| `explain_graph_evidence` | `ref`, or `label` + `key` (JSON object as a string) | Provenance for a node or edge; reuse the returned `subject.ref` |
| `compare_graph_scope` | one of `base_generation`, `compare_project_id`, `extension_ref`; optional `target_generation`, `node_kinds`, `edge_types` | Compare one pair of scopes; incomparable/truncated kinds are not deletions |
| `compare_base_and_extension` | `object_name`, `extension_name` | Named layer vs. base object diff inside the selected project |
| `resolve_effective_entity` | `object_name`, `entity_kind="MetadataObject"`, `entity_name` by kind | Effective/superseded/wrapping/extending variants across ordered layers; routine run order — *Base configuration and extension layers*, item 3 |

## 1C domain relations

| Tool | Primary domain arguments | Use |
|---|---|---|
| `get_access_rights` | optional `role`, `object_name`, `rights` (list), `field_name`, `direction="both"`, `restrictions`, `audit` | Declared role rights on object/field, not a user's effective access. `restrictions`: `none` / `conditions` / `templates` (RLS). `audit`: `rls_bypass` (one role grants without RLS what others grant under RLS), `obsolete` (grants on `Удалить*` objects), `interactive_delete` |
| `get_event_subscriptions` | optional `subscription`, `source_object`, `event`, `handler`, `depth` | Source → subscription → handler chain |
| `find_predefined_values` | optional `object_name`, `name`, `code`, `is_folder`, `depth` | Predefined hierarchy; `code` is an exact chart-of-accounts code, subaccounts included |
| `get_register_writers` | `register` for `direction="incoming"` (default), `document` for `"outgoing"`; `"both"` takes the applicable filters | Declared recorder movements (`DO_MOVEMENTS_IN`), not arbitrary BSL writes |
| `find_object_referrers` | optional `object_name`, `access`, `member`, `min_referrers=1` | Direct BSL references to an object (below); evidence is file/line |
| `get_data_links` | optional `object_name`, `direction="both"`, `usage_type` (list), `attribute_name`, `depth` | Data-reference paths |
| `get_report_dcs_lineage` | optional `report`, `layout`, `data_set`, `depth`, `stages` (list), `reads` | Report → DCS → datasets/queries/fields; `reads="РегистрНакопления.Продажи"` lists the DCS schemas reading a table — `find_object_referrers` cannot see these |

`find_object_referrers` complements recorder movements. `access`: `read` / `write` (`ACCESSES_REGISTER` for a register, `READS_TABLE` for another table a query reads), `create` — manager factory calls such as `Документы.X.СоздатьДокумент()`, `Справочники.X.СоздатьЭлемент()` / `СоздатьГруппу()` (`CREATES_OBJECT`), `reference` — literal `Тип` / `ОписаниеТипов` / `ПредопределенноеЗначение` (`REFERENCES_BSL_METADATA`); omitted → all four. `member` is an exact predefined name. `min_referrers` counts distinct referring objects; no `object_name` with `min_referrers=2` finds shared targets (`data.targets`). A writable record-set factory is static evidence of write intent, not proof that `.Записать()` ran. An empty recorder-movement result cannot exclude these accesses, especially for an independent information register.

## Forms

| Tool | Primary domain arguments | Use |
|---|---|---|
| `search_forms` | optional `name`, `object_name`, `form_kind="any"` | Search managed/ordinary forms; kinds are `managed`, `ordinary`, `any` |
| `get_form_structure` | `form_name`, optional `object_name`, `form_kind="any"`, `element` | Elements, attributes, commands, events; `element` explains why an item is hidden/disabled/read-only (`property` / `functional_option` / `conditional_appearance` / `code`) |
| `find_form_links` | `form_name`, optional `object_name`, `form_kind="any"` | Handlers and bindings; handlers are resolved in that form's module |
| `unpack_ordinary_form` / `build_ordinary_form` | `form_path`, `workspace_path` / `workspace_path`, `output_path`; optional `overwrite`, `verify=true` | Admin-profile file operations: unpack / rebuild and logically verify `Form.bin` |

An ordinary `Form.bin` is binary, not XML — never edit it directly; the primary route is `content/skills/form-ordinary/SKILL.md`, this pair its fallback, and `verification.status == "match"` (not byte equality) is the round-trip criterion.

## Observability, contract and safe templates

`get_graph_schema`, `get_graph_stats` and `list_graph_indexes` are `admin`-profile operator diagnostics. `get_graph_tool_schema` and `get_metadata_prompt` are not a preamble (*Schema lookups are not free*).

In graph-only mode structural/template/fulltext lanes keep working while LLM/vector lanes report degradation — not a total outage; check `health_graph` and capabilities.

Tool names, JSON operations and template IDs are three separate catalogues; `compact_metadata` belongs to the Code server.

## Project lifecycle and profiles

`MCP_TOOL_PROFILE` defaults to `standard`: everything except the operator tools `get_graph_schema`, `get_graph_stats`, `list_graph_indexes` and `reload_plugins` (`list_plugins` stays); `register_graph_project`, `refresh_graph_project` and `delete_graph_project` appear only with `GRAPH_SCOPE_ENFORCED=true` (`refresh_graph_project` also needs `SOURCE_UNIT_MANIFEST_ENABLED=true`). `admin` publishes every tool; `read-only` omits lifecycle, `refresh_extension_layers` and the ordinary-form write tools. Never call hidden tools; `list_graph_capabilities` names what is withheld and why. Call-scoped plugin hooks affect the next call; derived-state hooks require a new generation and invalidate old cursors.

Lifecycle tools register independent base projects; they never turn separate projects into extension layers.

**Registry after a restart** (`GRAPH_SCOPE_ENFORCED=true`). Images from 06.10.2026 on restore it at start; the Neo4j data is never lost. If `list_graph_projects` still reports `total: 0` and reads fail with `project_not_accessible` after the start has finished, the image is older: call `register_graph_project` (`mode=full`; nothing is rebuilt over existing data) once per start for the base project already in use and tell the user to update the image — never one project per extension.

### Refresh boundaries and source freshness

`refresh_graph_project` / `refresh_extension_layers` are operator-authorized maintenance only: stale results or a warning never authorize one, and a refusal such as `refresh_capability_unavailable` (it protects derived data) never justifies a reset, delete or full rebuild on your own. `ingestion_busy` / `refresh_in_progress` → stop, do not loop. Refreshes are asynchronous: `accepted` is not done — repeat with the same `operation_id` or poll `get_graph_project_status(project_id, operation_id=...)` until `completed`, then read `failed` / `warnings` (partial failure is not success). A transport timeout leaves the outcome unconfirmed; it does not permit a new `operation_id`.

Pending `get_indexing_status().source_refresh` `drift` (or `apply_disabled`, detection only) means stale sources even when tasks say `completed`: use current source for conclusions that need it; do not wait, retry or restart to turn the status green. The periodic pass does not clear project data: removed metadata objects and forms can remain until a full rebuild, so confirm existence from current source before treating such a hit as current. Catalog presence of an extension does not prove that its export was reread.

Catalog ingestion covers layer role rights and form handlers, but event subscriptions, predefined values and help stay base-only: a base result is not extension-wide coverage. `compare_graph_scope(extension_ref=...)` compares a catalog layer with the base layer of the same project.

Legacy extension whose base is missing from `list_graph_projects`: check the Neo4j connection, `MCP_NAMESPACE` and the exact `EXTENSION_BASE_PROJECT_ID` before concluding the graph is empty; a missing base is no reason to re-embed the configuration.

## Source preparation

Export format and `METADATA_SOURCE` (no report synthesis for 1C:EDT), extension-catalog discovery, `extensions_order.json` and HTTP probes are deployment settings: report a gap to the operator instead of changing them from the session.
