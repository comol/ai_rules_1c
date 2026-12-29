---
name: 1c-impact
description: "Find 1C callers, usages, event subscriptions and impact across base and extensions (Gate 4). Mandatory for renames, removals, refactors and export changes."
argument-hint: "<Kind.Name | routine> [callers | callees | subscriptions | downstream] [depth]"
allowed-tools: mcp__1c-graph-metadata-mcp__get_event_subscriptions, mcp__1c-code-metadata-mcp__compact_symbol, mcp__1c-code-metadata-mcp__compact_call, mcp__1c-graph-metadata-mcp__trace_impact, mcp__1c-graph-metadata-mcp__trace_call_chain, mcp__1c-graph-metadata-mcp__find_usages_of_object, mcp__1c-graph-metadata-mcp__find_objects_using_object, mcp__1c-graph-metadata-mcp__find_register_movement_docs, mcp__1c-graph-metadata-mcp__get_register_writers, mcp__1c-graph-metadata-mcp__find_object_referrers, mcp__1c-graph-metadata-mcp__affected_subgraph, mcp__1c-graph-metadata-mcp__list_graph_projects, mcp__1c-graph-metadata-mcp__resolve_effective_entity, mcp__1c-graph-metadata-mcp__compare_base_and_extension, mcp__1c-code-metadata-mcp__graph_dependencies, mcp__1c-code-metadata-mcp__get_method_call_hierarchy
---

# 1c-impact — usages, call graph, change impact

Evidence for `content/rules/verification-gates.md → Gate 4` and for the pre-refactor analysis of `content/rules/tooling-playbooks.md → Refactoring`. Refactoring blind when these servers are exposed is a defect; when they are not, follow Gate 4 graceful degradation.

All graph project-data calls require the explicit returned `project_id` bound to the current roots; substitute `<resolved-project-id>` in the examples. Reuse it for searches, impact, evidence and pagination, with verified layer provenance for an extension. Follow the live schema for tools without this selector and for code-server scope; use verified fixed/session/entity scope or another scoped route, never invent arguments (`content/rules/multi-contour-search.md`).

## Tools and exact arguments

| Need | Call (graph first) | Fallback (code) |
|---|---|---|
| What breaks if the object changes | `trace_impact(object_name, direction="downstream", depth=3, relationship_types?)` | `graph_dependencies(object_name, direction="both" \| "forward" \| "reverse", limit=50)` |
| Who calls / what is called | `trace_call_chain(routine_name, object_name?, direction="callers" \| "callees", depth=3)` | `get_method_call_hierarchy(method_name, direction="both", depth=3)` |
| Event subscriptions | `get_event_subscriptions(source_object, event)` | Check subscription sources, types and handlers in metadata |
| Attributes that reference an object | `find_usages_of_object(object_name)` | `graph_dependencies(..., direction="reverse")` |
| Objects that use a type | `find_objects_using_object(object_name)` | same |
| Documents declaring movements into a register | `find_register_movement_docs(register_name)` or `get_register_writers(register, direction="incoming")` | `codesearch(query="Движения.<Регистр>")` (source evidence only) |
| Direct BSL access / targets shared by several objects | `find_object_referrers(object_name?, access?, member?, min_referrers=1)`; `access` = `read` (query text) / `write` (record set, `Движения`) / `create` (manager factory) / `reference` (literal type or predefined value, `member` = its name), omit for all | Bounded `codesearch` then scoped native source search |
| Which DCS schemas read a table | `get_report_dcs_lineage(reads="РегистрНакопления.Продажи")` — `find_object_referrers` does not see DCS queries | — |
| Release-level transitive impact | `affected_subgraph(roots, max_depth?, direction?, edge_types?)` with entity references from `resolve_graph_entity` | — |

Object/call tools use `object_name`, `routine_name`, `register_name`, `method_name`; `get_register_writers` instead uses `register` / `document`. Do not invent aliases. Recorder movements and direct BSL access are separate relations: an independent register can have no recorders but still have BSL writers. `find_object_referrers` proves static access with file/line evidence; a record-set factory is write intent, not proof of a committed write.

## Calls

```json
{"tool": "trace_impact", "args": {"project_id": "<resolved-project-id>", "object_name": "РегистрНакопления.ТоварыНаСкладах", "direction": "downstream", "depth": 3}}
{"tool": "trace_call_chain", "args": {"project_id": "<resolved-project-id>", "routine_name": "ПровестиДокумент", "object_name": "ОбщийМодуль.ПроведениеСервер", "direction": "callers", "depth": 3}}
{"tool": "find_usages_of_object", "args": {"project_id": "<resolved-project-id>", "object_name": "Справочник.Контрагенты"}}
{"tool": "find_register_movement_docs", "args": {"project_id": "<resolved-project-id>", "register_name": "РегистрНакопления.ТоварыНаСкладах"}}
{"tool": "get_method_call_hierarchy", "args": {"method_name": "ПровестиДокумент", "direction": "callers", "depth": 3}}
{"tool": "find_object_referrers", "args": {"project_id": "<resolved-project-id>", "object_name": "РегистрСведений.ПлановыеЕжегодныеОтпуска", "access": "write", "min_referrers": 1}}
{"tool": "affected_subgraph", "args": {"project_id": "<resolved-project-id>", "roots": ["РегистрНакопления.ТоварыНаСкладах"], "max_depth": 2, "direction": "downstream"}}
```

## Configurations with extensions

When the graph covers the relevant base/extension layers: `list_graph_projects`, match the current roots, keep the base `project_id`, and never register extensions as projects. Repeat discovery only when workspace/server context changes or the mapping becomes invalid. Effective implementation in that index — `resolve_effective_entity(project_id, object_name, entity_kind="MetadataObject", entity_name?)`; what one indexed extension changed — `compare_base_and_extension(project_id, object_name, extension_name)`. Keep the base and extension comparison inside that same project. Neither a plain hit nor an indexed effective view alone proves what runs in a named infobase.

For separate indexes or missing graph layers, use each contour's mapped code tools or own files. Account for base, primary, secondary and relevant infrastructure contours before project-wide impact/absence claims; disclose missing coverage. Routing and runtime-evidence boundaries — `content/rules/multi-contour-search.md`.

### Interceptors and `&ИзменениеИКонтроль` (current Graph/Code)

Use only currently exposed Graph/Code tools (`get_event_subscriptions`, `run_graph_cypher_template` with `extension_interceptors`, `resolve_effective_entity`, `compare_base_and_extension`, `trace_call_chain`, `find_object_referrers`, `compact_symbol`, `compact_call`, `search_function`, `get_method_call_hierarchy`), `cfe-patch-method -Check`, and scoped source reads — never assume or promise unreleased server capabilities. Full tool steps, 1C examples and incompleteness checklists: [extension-impact.md](docs/extension-impact.md).

- **Extension interceptor (what changes):** trace `event → base method → interceptor (layer, mode, file:line) → condition → target object and read vs mutated fields (layer, file:line)`; verify extension subscription XML directly (extension subscriptions may be absent from the graph index depending on server build/catalog coverage); separate static code inference from observed runtime execution and DB commit; emit a separate incompleteness block.
- **Before/after under `&ИзменениеИКонтроль`:** disambiguate namesakes (`node_id` / `compact_symbol(name, module_path)` → `compact_call`), verify the subscription chain before and after, compare base calls against `#Удаление`/`#Вставка`, locate the guard condition and write site (distinct from base writes and aligned with event write timing), run `cfe-patch-method -Check` for vendor drift, and emit a separate incompleteness block.

### Movement and register-discrepancy diagnostics (ERP / ЗУП / УТ)

Trace `Документ → Движение → Регистр → Потребитель → Симптом` using `get_register_writers`, `find_register_movement_docs`, `find_object_referrers(access="write"|"read")`, `get_report_dcs_lineage`, `get_event_subscriptions`, `extension_interceptors`, `resolve_effective_entity`, `trace_call_chain`, plus read-only `1c-live-ib` (`vcexecutequery`, `vcloggetlasterror`) for runtime facts. Tag every link (`Подтверждено` / `Гипотеза` / `Опровергнуто` / `Недостаточно данных`), test alternative causes before confirming a root cause, and stop at `Недостаточно данных` when evidence is incomplete. Full route and 4 examples: [movement-diagnostics.md](docs/movement-diagnostics.md).

## All results and zero results

Use `content/rules/mcp-first-search.md` for available routes. Verify the exact target, current generation and layer coverage. Confirm old hits against source after incremental updates that may retain deleted objects. Check `truncated`, `truncation_reason`, `exhaustive` (including `data.exhaustive`), `degraded` and warnings. Follow each `cursor` or `next_cursor` with the same query, project and generation. Stop on a repeated cursor or page loop and treat the result as incomplete. A final page can still end at `limit_reached`. Split by source and event where possible, then merge by identity.

For zero, stale data (`source_refresh.drift` even if `completed`), timeout, error, unavailable method or incomplete coverage, cross-check current files or an independent verified index. If that cannot close the gap, name the unchecked layers, relations or limits. Follow `content/rules/mcp-policy.md → C. Server answers → actions` for recovery. Never count a partial result as exhaustive.

### Callers

1. Resolve the owning object, module and routine. For namesakes use the returned Graph `node_id` or Code `compact_symbol(name, module_path)` → `compact_call(item_id=…, direction="callers")` when exposed. In `get_method_call_hierarchy`, `module_path` filters the caller. For example, distinguish `УправлениеПечатью.НастройкиСохранения` from the same name in `УправлениеПечатьюКлиент`.
2. Check each call site and receiver, including local scope, qualified calls, aliases and chains through `ОбщийМодуль`. Inspect `via` and literal targets of notifications, wait handlers and background jobs. Verify calls to platform methods in source. Use case-insensitive identifier matching and check relevant language variants. Exclude declarations, comments and unrelated strings. Report unresolved receivers and computed names separately. Even with `no_calls`, check platform entry points such as `ПередЗаписью` in the object module, form event bindings and extension interceptors. List handlers separately from BSL callers.
3. For direct callers use one hop. For transitive callers track the requested depth separately from page size. When supported, request `response_format="compact_graph"` and read nodes and edges even with empty `items`. For a full walk follow `continue_from=data.frontier` beyond depth or node limits until `data.stop_reason` is `complete`. If no continuation is available or progress stops, apply the incomplete coverage rule above.
4. For “who” count unique (layer, file, routine) callers. For “where” keep all file and line locations. Separate direct and transitive results. Include callers in delivery for public `Экспорт` contract changes (`content/rules/verification-policy.md`).

### Moving exports between common modules

A move changes the qualified public name. Use the full-cycle refactoring workflow even when the signature stays the same.

1. **Select the route.** In an active EDT project follow `content/rules/edt-workflow.md`. If policy permits and the connected server exposes `move_methods` for these modules, check its live guide. Use a read-only preview if supported. A planning request never authorizes applying the move. For a Designer dump, or without a suitable planner, build the same plan from the caller analysis above and current sources. For an authorized change, use the established editor for that workspace. Respect a refusal and report its reason. Neither EDT-MCP nor Workmate is a prerequisite.
2. **Map the change.** List each old → new qualified name, signature, layer and file. Compare destination names case-insensitively, execution contexts, server-call and privilege settings. Identify local helpers and module state that would no longer resolve or would bind differently. For each caller record file, line, receiver and intended replacement, including calls inside both modules. Mark each site for rewrite, retention or investigation. Check dynamic targets, metadata bindings and external consumers separately. Resolve material conflicts and compatibility decisions with the user before the affected edits.
3. **Check completeness.** For a background `find_references` result, use the connected server's documented status and result operations to retrieve the final result for the returned job ID. A prioritized subset, pending job, refusal, failure or cancellation leaves coverage open, even with zero rows. Apply *All results and zero results* above. A tool plan alone cannot rule out indirect references.
4. **Verify the move.** Compare the actual edits with the plan, including any sites the tool skipped. After synchronization, check the declaration, signature and export flag at the destination and resolve callers of both names again. Account for every old reference, check that the new calls reach the intended export and confirm the original behaviour from a representative caller. Run the selected validators on both modules and every edited caller, plus Gate 4. Report unresolved sites and unchecked layers.

For `РасчетыСервер.Пересчитать` → `ЗаказыСервер.Пересчитать`, use an available EDT preview and match its proposed replacements to confirmed callers. A search for usages alone needs no move. Leave `СкидкиСервер.Пересчитать` unchanged and investigate a computed receiver separately. If the destination already defines `Пересчитать`, report the collision instead of overwriting it.

### Write subscriptions

1. Verify subscriptions were loaded for the layer. Qualify `source_object` by kind. For example, `Документ.БухучетЗарплатыСотрудников` and the same-named information register are different sources. For a write, unless narrowed, query each event separately and union `BeforeWrite` (`ПередЗаписью`) and `OnWrite` (`ПриЗаписи`). Keep object-module handlers separate.
2. Match the exact source type directly, through defined types and through shared type sets. For file checks start from all subscription declarations in scope and expand source types, including broad sets that never spell out the object name. Check the relevant Designer or EDT export and each uncovered extension. A base dossier alone cannot close this check.
3. Count each effective subscription once across matching paths. Keep its name, layer, event, source path and handler. Different subscriptions may share a handler. Distinguish declared bindings from observed execution.

Evidence-first tools (`find_graph_path`, `explain_graph_evidence`, `compare_graph_scope`), domain relations (rights, subscriptions, DCS lineage): `content/skills/mcp-1c-tools/docs/1c-graph-metadata-mcp.md`.
