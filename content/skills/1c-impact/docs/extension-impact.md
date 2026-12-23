# Extension Interceptors and `&ИзменениеИКонтроль` — Impact Procedure (Current Graph/Code)

Companion reference for `content/skills/1c-impact/SKILL.md`. All steps below rely strictly on currently exposed `1c-graph-metadata-mcp` and `1c-code-metadata-mcp` tools, `cfe-patch-method -Check`, and scoped source reads. Never assume or promise unreleased server capabilities (such as automatic end-to-end data-mutation tracing or automated `#Вставка`/`#Удаление` semantic diffs).

## 1. What an extension interceptor changes (О2)

Trace the full chain: `event → base method → interceptor (layer, mode, file:line) → condition → target object and read vs mutated fields (layer, file:line)`.

1. **Entry points & subscriptions:** call `get_event_subscriptions(project_id, source_object, event)` for the target object/event and check object-module / form event handlers. Extension event subscriptions may be absent from the graph index depending on server build and catalog coverage — inspect subscription XML files in each extension layer directly before claiming completeness.
2. **Interceptors & execution order:** list extension interceptors with `run_graph_cypher_template(project_id, template_id="extension_interceptors", arguments={layer_name?, extension_mode?})` (returns layer, mode `&Перед`/`&После`/`&Вместо`/`&ИзменениеИКонтроль`, target method, owner, file and line). Then call `resolve_effective_entity(project_id, object_name, entity_kind="Routine", entity_name=...)` to inspect `execution_flow.steps` (`before`/`instead`/`body`/`modified_body`/`after`, `requires_proceed_from`) and `order_status` / `ambiguous_order`.
3. **Condition, reads and write sites from source:** use `find_object_referrers(project_id, object_name, access="write")` and `trace_call_chain` for static write-intent/call targets, then read the interceptor body (`search_function(include_body=true)`, `compact_symbol`, or scoped file read) to identify the exact guard condition, read-only fields, and assigned/written fields with `(layer, file, line)`. Do not attribute base-layer writes to the extension.
4. **Separate static code inference from runtime fact:** source reading establishes a *possible* assignment under a stated condition; whether that branch executes and persists in a named infobase requires runtime/IB evidence (otherwise mark execution and persistence unchecked).

### Own example (О2)

In `Документ.ЗаказКлиента`, the base object module (`Documents/ЗаказКлиента/Ext/ObjectModule.bsl`) defines the event handler `ПередЗаписью(Отказ, РежимЗаписи, РежимПроведения)`. Extension `ДопЛогистика` adds an interceptor `&После("ПередЗаписью")` at `ДопЛогистика: Documents/ЗаказКлиента/Ext/ObjectModule.bsl:24`:

- **Before/entry:** platform event `ПередЗаписью` on `Документ.ЗаказКлиента` runs base `ПередЗаписью(Отказ, РежимЗаписи, РежимПроведения)`, followed by `ДопЛогистика`'s `&После("ПередЗаписью")` (still before the object is written to the database).
- **Condition & read vs write:** under `Если Не ЗначениеЗаполнено(Склад) Тогда` (`line 25`), the interceptor **reads** `Подразделение` (read-only) and **assigns** `Склад = СкладПоУмолчаниюПодразделения(Подразделение)` (`ДопЛогистика: Documents/ЗаказКлиента/Ext/ObjectModule.bsl:27`). When `Склад` is already filled, the branch is skipped and no assignment happens.
- **Static vs runtime boundary:** code inspection proves the conditional assignment in `ДопЛогистика`; actual execution of that branch and persistence of `Склад` in the infobase are not proven without runtime/IB evidence.

### Explicit incompleteness block (О2 — required separately)

Always report separately:
- unindexed or unchecked extension layers;
- whether extension subscription XML files were checked (not relying on Graph alone);
- any `order_status != "declared"` or `ambiguous_order` in `resolve_effective_entity`;
- any `&Вместо` step with unconfirmed `ПродолжитьВызов` (`requires_proceed_from`);
- `truncated`, `limit_reached`, `degraded: true`, or `source_refresh.drift`;
- unresolved receivers or dynamic calls (`Выполнить`, computed names);
- unchecked runtime execution and database persistence.

---

## 2. Before/after links under `&ИзменениеИКонтроль` (О4а.2)

Before and after modifying a borrowed routine under `&ИзменениеИКонтроль` (`#Вставка` / `#Удаление`), check and compare five dimensions explicitly using current Graph/Code tools and source lines:

1. **Namesake disambiguation:** resolve exact owner, module and routine via Graph `node_id` or Code `compact_symbol(name, module_path)` → `compact_call(item_id=..., direction="callers"|"callees")`. Explicitly exclude same-named routines in other modules.
2. **Subscriptions (before and after):** call `get_event_subscriptions` (plus check extension subscription XML files directly) to confirm the full `source → event → subscription → handler` chain, which namesake is the bound handler, and that the binding remains intact before and after the edit.
3. **Calls (before vs after):** compare base callers/callees (`trace_call_chain`, `compact_call`, `get_method_call_hierarchy`) against `#Удаление` (removed call + file:line) and `#Вставка` (added call + file:line) in the extension copy (`compare_base_and_extension` + source read).
4. **Condition & write site:** state the guard condition around `#Вставка`/`#Удаление` and the exact `(layer, file, line)` of any field or register assignment introduced by the patch, keeping extension writes separate from untouched base writes. Verify the event timing supports persistence (e.g. modifying `Источник.<Реквизит>` persists before DB write in `ПередЗаписью`, whereas in `ПриЗаписи` the object is already written and requires a separate write).
5. **Vendor drift check:** run or account for `cfe-patch-method -Check` (`content/skills/1c-metadata-manage/docs/cfe-manage.md`) against the current vendor original to detect desynchronized unmarked context before accepting the edit.

### Own example (О4а.2)

Two common modules define identically named routines `ПроверитьЛимитОтгрузки`:
- `ОбщийМодуль.КонтрольОтгрузкиСервер.ПроверитьЛимитОтгрузки(Источник, Отказ, РежимЗаписи, РежимПроведения)` — bound handler of event subscription `ЗаказКлиентаПередЗаписью` (`Документ.ЗаказКлиента → ПередЗаписью → ЗаказКлиентаПередЗаписью → КонтрольОтгрузкиСервер.ПроверитьЛимитОтгрузки`);
- `ОбщийМодуль.КонтрольОтгрузкиКлиент.ПроверитьЛимитОтгрузки` — unrelated client namesake, explicitly excluded via `module_path` / Graph `node_id`.

In extension `РасширениеКонтроля` (`&ИзменениеИКонтроль("ПроверитьЛимитОтгрузки")` in `РасширениеКонтроля: CommonModules/КонтрольОтгрузкиСервер/Ext/Module.bsl`):
- **Preserved binding:** `Документ.ЗаказКлиента → ПередЗаписью → ЗаказКлиентаПередЗаписью → КонтрольОтгрузкиСервер.ПроверитьЛимитОтгрузки` (unchanged before and after).
- **Removed call (before → `#Удаление`):** `РассчитатьБазовыйЛимит(Источник)` at `line 41`.
- **Added call, condition & write site (after → `#Вставка`):** under `Если Источник.ВидОперации = Перечисления.ВидыОперацийЗаказа.ОтгрузкаСоСклада Тогда` (`line 42`), calls `НовыйЛимит = РассчитатьРасширенныйЛимит(Источник)` (`line 43`) and assigns `Источник.КомментарийЛимита = СтрШаблон("Лимит: %1", НовыйЛимит)` (`line 44`, during `ПередЗаписью` — before DB write; extension write reported separately from base writes).

### Explicit incompleteness block (О4а.2 — required separately)

Always report separately:
- vendor drift reported by `cfe-patch-method -Check` (or explicitly state that `-Check` was not run);
- `unresolved_candidates`, `limit_reached`, `truncated`, `degraded: true`, or `source_refresh.drift`;
- unindexed extension layers or unchecked extension subscription XML files;
- dynamic calls (`Выполнить`, `Вычислить`, computed handler names);
- unverified runtime execution in the target infobase — naming what remains to verify before accepting the edit.
