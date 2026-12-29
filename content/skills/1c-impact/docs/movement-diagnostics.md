# Movement and Register-Discrepancy Diagnostics (ERP, ЗУП, УТ)

Companion reference for `content/skills/1c-impact/SKILL.md`, `content/rules/tooling-playbooks.md → Error Fixing`, `content/skills/1c-live-ib/SKILL.md`, `content/rules/log-analysis.md`, and `content/agents/error-fixer.md`.

Use this procedure when a 1C incident appears as a wrong balance, cost, payroll amount, settlement figure, duplicate row, missing posting effect, or report discrepancy rather than an isolated syntax error. All MCP steps below rely strictly on currently exposed tools documented in `content/skills/mcp-1c-tools/docs/` and the `1c-*` operation skills — never invent tool names or parameters, and never mutate an infobase during diagnosis.

## Core Discipline: Five Links, Fact vs Hypothesis, Alternative Check

Do not diagnose from the final symptom or from a single code snippet alone. Trace five explicit links in order, keeping every step tagged with its evidence status:

`1. Документ → 2. Движение → 3. Регистр → 4. Потребитель → 5. Симптом`

### Evidence status tags (required at every link)

- **`Подтверждено` (Confirmed):** direct evidence with provenance — `(layer, file:line)` and verified `project_id`/generation for static code/metadata, or bounded read-only `vcexecutequery` / `vcloggetlasterror` / user-supplied anonymized export (with period, filters, and infobase context) for runtime state. **Static code reading confirms only a possible code path**, never that the branch executed or committed records in a specific infobase.
- **`Гипотеза` (Hypothesis):** plausible explanation inferred from the symptom or from static code, not yet backed by actual register records, runtime state, or full layer coverage.
- **`Опровергнуто` (Disproved):** ruled out by direct evidence.
- **`Недостаточно данных` (Insufficient data):** a required link cannot be verified with available sources or tools.

### Verdict rule

- Declare **`Причина подтверждена`** only when all five links carry direct evidence (both static mechanism and runtime/export facts matching the symptom's sign, amount/quantity, period, and analytics) **and** every plausible alternative below has been checked and ruled out.
- If any link remains static-only or an alternative cannot be ruled out, stop at **`Гипотеза (требует проверки)`** or **`Недостаточно данных`**. Never present an unverified hypothesis as a proven root cause and never propose a blind code patch before the missing evidence is obtained.

## Five-Link Investigation Route (Verified MCP Commands and Local Fallback)

Discover the base `project_id` once with `list_graph_projects` (`content/rules/multi-contour-search.md`); substitute `<resolved-project-id>` in every scoped graph call. Use read-only `1c-data-mcp` calls only on an eligible dev/test infobase or approved copy — never run mutations, and do not probe `INFOBASE_ROLE=prod` against live operational policies (`content/skills/1c-live-ib/SKILL.md`).

| Link | Question to answer | Graph / Code MCP (verified tools) | Live IB (`1c-data-mcp`, read-only) | Fallback without MCP (Designer XML / 1C:EDT) |
|---|---|---|---|---|
| **1. Документ** | Which header attributes, tabular-part rows, operation kind, date/boundary, and settings govern this document? | `get_object_dossier(project_id, object_name, sections=["structure", "subscriptions", "code"])`; `get_metadata_details(object_name="Документы.<Имя>", sections="attributes,tabular_parts", detail_level="outline", max_items=200)` (plural prefix for Code MCP) | `vcexecutequery(querytext=...)` for header fields, tabular-part rows, `Проведен`, `Дата`, status, warehouse/policy flags | Designer XML: `Documents/<Имя>.xml`. 1C:EDT: `src/Documents/<Имя>/<Имя>.mdo`. Combine with user-supplied anonymized document fields |
| **2. Движение** | Which posting code, common modules, event subscriptions, extensions, or scheduled jobs build the records? | `get_register_writers(project_id, document="Документ.<Имя>", direction="outgoing")`; `get_event_subscriptions(project_id, source_object="Документ.<Имя>", event="Posting" \| "ОбработкаПроведения" \| "BeforeWrite" \| "ПередЗаписью" \| "OnWrite" \| "ПриЗаписи")`; `run_graph_cypher_template(project_id, template_id="extension_interceptors")`; `resolve_effective_entity(project_id, object_name, entity_kind="Routine", entity_name="ОбработкаПроведения")`; `compare_base_and_extension`; `trace_call_chain(project_id, routine_name="ОбработкаПроведения", object_name=..., direction="callees", depth=3)`. Code fallback: `search_function`, `get_method_call_hierarchy`, `compact_symbol(include_body=true)`, `codesearch(query="Движения.<Регистр>")` | `vcloggetlasterror()` for posting runtime errors; read-only `vcexecutecode(bslcode="Результат = ПолучитьФункциональнуюОпцию(...);")` for active functional options / constants | Designer XML: `rg` across base and extension `Documents/<Имя>/Ext/ObjectModule.bsl`, `Documents/<Имя>/Ext/ManagerModule.bsl`, `CommonModules/*/Ext/Module.bsl`, and `EventSubscriptions/<Имя>.xml` (extension subscriptions may be absent from the graph index — see `extension-impact.md`). 1C:EDT: `src/Documents/<Имя>/{ObjectModule,ManagerModule}.bsl`, `src/CommonModules/*/Module.bsl`, `src/EventSubscriptions/<Имя>/<Имя>.mdo` |
| **3. Регистр** | What dimensions, resources, and actual committed records exist for this recorder and period? | `get_object_dossier(project_id, object_name="РегистрНакопления.<Имя>", sections=["structure", "virtual_tables"])`; `find_register_movement_docs(project_id, register_name=...)` or `get_register_writers(project_id, register=..., direction="incoming")`; `find_object_referrers(project_id, object_name=..., access="write")` (catches independent record-set writers and processing jobs) | `vcvalidatequery(querytext=...)` → `vcexecutequery(querytext=...)` selecting `Период`, `Регистратор`, `Активность`, `ВидДвижения`, dimensions, and resources for the recorder and period | Designer XML: `AccumulationRegisters/<Имя>.xml` (or `InformationRegisters/` / `AccountingRegisters/` / `CalculationRegisters/`). 1C:EDT: `src/AccumulationRegisters/<Имя>/<Имя>.mdo`. Ask the user for an anonymized movement/register slice (`Регистратор`, `Активность`, dimensions, resources) |
| **4. Потребитель** | Where is the register value read (СКД report, programmatic report dataset, calculation query, downstream posting), with what virtual-table parameters, filters, and joins? | `get_report_dcs_lineage(project_id, reads="РегистрНакопления.<Имя>")` or `get_report_dcs_lineage(project_id, report="Отчет.<Имя>")` (`find_object_referrers` does **not** see static DCS queries; conversely, if a report populates its query programmatically in BSL, follow with `find_object_referrers(project_id, object_name=..., access="read")` and `trace_call_chain`); `search_code` / `codesearch` for calculation modules; `resolve_graph_entity` → `find_graph_path` → `explain_graph_evidence` when path provenance is needed | Read-only `vcexecutequery(querytext=...)` replicating the consumer's virtual table (`.Остатки`, `.Обороты`, `.ОстаткиИОбороты`, `.СрезПоследних`) with the same period and analytics | Designer XML: `Reports/<Имя>/Templates/<Макет>/Ext/Template.xml` and `Reports/<Имя>/Ext/{ObjectModule,ManagerModule}.bsl` / `CommonModules/`. 1C:EDT: `src/Reports/<Имя>/Templates/<Макет>/Template.dcs` and `src/Reports/<Имя>/{ObjectModule,ManagerModule}.bsl`. Apply `content/rules/review-bsl-dcs.md` and request saved report variant settings |
| **5. Симптом** | Does the exact mechanism from links 1–4 reproduce the observed direction, magnitude, period, and analytics? | Compare findings from links 1–4 against the reported mismatch; check `get_object_dossier` / `get_metadata_details` for any remaining referenced types | Compare the read-only register/virtual-table numbers directly against the reported symptom values | Compare the anonymized movement and report slices line by line against the symptom |

## Mandatory Alternative-Cause Check

Before calling any cause confirmed, test at least the relevant alternatives below and record each outcome (`Опровергнуто`, `Подтверждено`, or `Не проверено`):

1. **Another recorder or direct writer:** check `find_register_movement_docs` and `find_object_referrers(access="write")` plus a period query by analytics (not only by the suspected document) to rule out manual register adjustments (`Документ.КорректировкаРегистров` in ERP / УТ, `Документ.ПереносДанных` in ЗУП 3.1), another document, or a background job.
2. **Activity, boundary, or sequence state:** check `Активность = Истина`, exact document timestamp vs report boundary, sequence/month-close completion, or deferred posting.
3. **Extensions, subscriptions, and infobase settings:** check `extension_interceptors`, `resolve_effective_entity`, extension subscription XML/MDO files directly, functional options, accounting policy, and warehouse order-scheme flags.
4. **Consumer-side defect instead of a posting defect:** check whether the register itself already holds the unexpected value (pointing upstream to links 1–3) or holds the expected value while the consumer query, virtual-table parameter, join grain, or saved СКД variant distorts it (`content/rules/review-bsl-dcs.md`).

---

## Acceptance Examples (Anonymized: ERP, ЗУП, УТ + Insufficient Data)

All metadata names, recorder links, posting conditions, and report readers below were verified against configuration exports: Examples 1, 3, and 4 against `УправлениеХолдингомERP 3.3.2.106` (which shares the warehouse/trade subsystem with УТ 11; no separate standalone УТ 11 export was used), and Example 2 against `ЗарплатаИУправлениеПерсоналомКОРП 3.1.26.13`. Document numbers, item/employee labels, and amounts are anonymized illustrative case values showing how to record each step; in a real incident, always verify exact object/field names for the target release on links 1 and 3 via `get_object_dossier` / `get_metadata_details` and confirm runtime numbers against the target copy IB or user export.

### Example 1 — 1С:ERP: Zero cost of goods sold after month close

**Verified metadata basis (`УправлениеХолдингомERP 3.3.2.106`):** `Документ.ПриобретениеТоваровУслуг`, `Документ.РеализацияТоваровУслуг`, `Документ.РасчетСебестоимостиТоваров`, `Документ.РегистраторРасчетаСебестоимости`, `Документ.КорректировкаРегистров`, `Справочник.КлючиАналитикиУчетаНоменклатуры`, `РегистрНакопления.СебестоимостьТоваров`, `Отчет.ВедомостьПоПартиямТоваров`.

**Symptom:** After month close for March, `Отчет.ВедомостьПоПартиямТоваров` («Ведомость по партиям товаров») shows zero write-off cost (`СтоимостьПоступленияРасход = 0` under the report's selected valuation variant) for `Номенклатура А` (10 pcs) sold by `Документ.РеализацияТоваровУслуг` №104 (15.03), even though receipt `Документ.ПриобретениеТоваровУслуг` №42 (10.03, 10 pcs, 50 000) is posted.

1. **Документ:**
   - *Tools:* `get_object_dossier(project_id, object_name="Документ.РеализацияТоваровУслуг", sections=["structure", "code"])`, `get_metadata_details(object_name="Документы.РеализацияТоваровУслуг", sections="attributes,tabular_parts", detail_level="outline", max_items=200)`, read-only `vcexecutequery` on header (`Склад`, `Проведен`) and tabular part `Товары` (`Номенклатура`, `Количество`, `Назначение`, `АналитикаУчетаНоменклатуры`) of №42 and №104.
   - *Подтверждено:* №42 has `Склад = Склад 1` and row `Товары.Назначение = Заказ 12` (earmarked stock); №104 has `Склад = Склад 1`, row `Товары.Назначение = ПустаяСсылка` (free stock), `Проведен = Истина`.
   - *Гипотеза:* Earmarked receipt and un-earmarked shipment formed different `Справочник.КлючиАналитикиУчетаНоменклатуры` keys, so cost calculation did not match the batch.
2. **Движение:**
   - *Tools:* `get_register_writers(project_id, document="Документ.РеализацияТоваровУслуг", direction="outgoing")`, `find_register_movement_docs(project_id, register_name="РегистрНакопления.СебестоимостьТоваров")`, `trace_call_chain(project_id, routine_name="ОбработкаПроведения", object_name="Документ.РеализацияТоваровУслуг", direction="callees", depth=3)`, `run_graph_cypher_template(project_id, template_id="extension_interceptors")`, `get_event_subscriptions(project_id, source_object="Документ.РеализацияТоваровУслуг", event="Posting")`.
   - *Подтверждено (static):* `ПриобретениеТоваровУслуг` and `РеализацияТоваровУслуг` declare movements in `РегистрНакопления.СебестоимостьТоваров` keyed by `АналитикаУчетаНоменклатуры` (`Справочник.КлючиАналитикиУчетаНоменклатуры`, which includes `Назначение` when `&УчитыватьСебестоимостьТоваровПоНазначениям` is enabled, e.g. `Documents/ПриобретениеТоваровУслуг/Ext/ManagerModule.bsl:3006`). Cost calculation movements in `СебестоимостьТоваров` are registered by `Документ.РасчетСебестоимостиТоваров` (and `Документ.РегистраторРасчетаСебестоимости`; `Документ.РегламентнаяОперация` is not a recorder of this register). No extension interceptor overrides posting for these documents (base + extension XML checked).
   - *Гипотеза:* `Документ.РасчетСебестоимостиТоваров` did not allocate cost from key `K1 (Назначение = Заказ 12)` to key `K2 (Назначение = ПустаяСсылка)`.
3. **Регистр:**
   - *Tools:* `get_object_dossier(project_id, object_name="РегистрНакопления.СебестоимостьТоваров", sections=["structure", "virtual_tables"])`, `vcvalidatequery` → `vcexecutequery` on `РегистрНакопления.СебестоимостьТоваров` for `Номенклатура А` in March (selecting `Период`, `Регистратор`, `Активность`, `ВидДвижения`, `АналитикаУчетаНоменклатуры`, `АналитикаУчетаНоменклатуры.Назначение`, `Количество`, and the exact valuation resource selected by the report variant — `Стоимость`, `СтоимостьБезНДС`, `СтоимостьУпр`, or `СтоимостьРегл` plus the matching off-balance resource such as `СтоимостьЗабалансовая` / `СтоимостьЗабалансоваяРегл`).
   - *Подтверждено (runtime in target copy IB):* Receipt №42 posted `Приход 10 шт., Стоимость 50 000` (in the variant's selected valuation resource) under key `K1` (`Назначение = Заказ 12`, `Активность = Истина`). Shipment №104 posted `Расход 10 шт., Стоимость 0` under key `K2` (`Назначение = ПустаяСсылка`, `Активность = Истина`). `Документ.РасчетСебестоимостиТоваров` (or `РегистраторРасчетаСебестоимости`) posted active valuation adjustments for sibling items in March without matching `K1` to `K2`.
   - *Гипотеза:* Verify that `Отчет.ВедомостьПоПартиямТоваров` simply displays `СтоимостьПоступленияРасход = 0` from that same register resource.
4. **Потребитель:**
   - *Tools:* `get_report_dcs_lineage(project_id, report="Отчет.ВедомостьПоПартиямТоваров")`, `get_report_dcs_lineage(project_id, reads="РегистрНакопления.СебестоимостьТоваров")`, `find_object_referrers(project_id, object_name="РегистрНакопления.СебестоимостьТоваров", access="read")`.
   - *Подтверждено:* `Reports/ВедомостьПоПартиямТоваров/Templates/ОсновнаяСхемаКомпоновкиДанных/Ext/Template.xml` reads `РегистрНакопления.СебестоимостьТоваров` and `РегистрНакопления.СебестоимостьТоваров.ОстаткиИОбороты` in the context of `АналитикаУчетаНоменклатуры` and outputs `СтоимостьПоступления` (`СтоимостьПоступленияНачальныйОстаток`, `СтоимостьПоступленияПриход`, `СтоимостьПоступленияРасход`, `СтоимостьПоступленияКонечныйОстаток`), computed from the report variant's selected resource (`Стоимость`, `СтоимостьБезНДС`, `СтоимостьУпр`, or `СтоимостьРегл` plus the corresponding off-balance cost).
5. **Симптом:**
   - *Подтверждено:* Zero `СтоимостьПоступленияРасход` on №104 in `Отчет.ВедомостьПоПартиямТоваров` matches zero value in the matching valuation resource already stored in `РегистрНакопления.СебестоимостьТоваров` under split `АналитикаУчетаНоменклатуры` keys (`K1` vs `K2`).
- **Проверка альтернатив:**
  - *Alternative A — cost calculation (`Документ.РасчетСебестоимостиТоваров` / `РегистраторРасчетаСебестоимости`) did not run or movements have `Активность = Ложь`:* **Опровергнуто** by `vcexecutequery` on `СебестоимостьТоваров` showing active cost records from `РасчетСебестоимостиТоваров` for March on sibling items and `Активность = Истина` on №42 and №104.
  - *Alternative B — manual adjustment (`Документ.КорректировкаРегистров`) zeroed out cost or СКД report filter hides it:* **Опровергнуто** by period query across all recorders of `СебестоимостьТоваров` (no `КорректировкаРегистров` rows for `Номенклатура А`) and because `Стоимость = 0` is already in the register before `Отчет.ВедомостьПоПартиямТоваров` reads it.
- **Итог:** `Причина подтверждена` (аналитика обособления `Назначение` в приходе и расходе дала разные элементы `Справочник.КлючиАналитикиУчетаНоменклатуры`; требуется уточнение бизнес-сценария — снятие обособления или указание назначения в реализации, без правки типового кода проведения).

---

### Example 2 — 1С:ЗУП 3.1: Doubled allowance in payroll summary caused by an extension interceptor

**Verified metadata basis (`ЗарплатаИУправлениеПерсоналомКОРП 3.1.26.13`):** `Документ.НачислениеЗарплаты` (synonym «Начисление зарплаты и взносов», tabular part `Начисления`), `Документ.РазовоеНачисление`, `Документ.Премия`, `Документ.ПереносДанных`, `РегистрНакопления.НачисленияУдержанияПоСотрудникам`, `Отчет.АнализНачисленийИУдержаний` (variant `ПолныйСводНачисленийУдержанийИВыплат` — «Полный свод начислений, удержаний и выплат»), `ОбщийМодуль.ЗарплатаКадрыОбщиеНаборыДанныхБазовый`.

**Symptom:** In `Отчет.АнализНачисленийИУдержаний` (variant «Полный свод начислений, удержаний и выплат») for March, `Сотрудник 1` shows `10 000` for «Доплата за совмещение», although the user entered one row of `5 000` in `Документ.НачислениеЗарплаты` №18.

1. **Документ:**
   - *Tools:* `get_object_dossier(project_id, object_name="Документ.НачислениеЗарплаты", sections=["structure", "subscriptions", "code"])`, `get_metadata_details(object_name="Документы.НачислениеЗарплаты", sections="tabular_parts", detail_level="outline", max_items=200)`, read-only `vcexecutequery` on tabular part `Начисления` (`Сотрудник`, `Начисление`, `Результат`, `ИдентификаторСтрокиВидаРасчета`) of №18 for `Сотрудник 1`.
   - *Подтверждено:* Tabular part `Начисления` contains exactly one row (`Доплата за совмещение`, `Результат = 5 000`, `Проведен = Истина`, unique `ИдентификаторСтрокиВидаРасчета`).
   - *Гипотеза:* Either another recorder (`РазовоеНачисление`, `Премия`, `ПереносДанных`) posted a second `5 000`, an extension/subscription wrote a duplicate movement, or the report query doubled one register row.
2. **Движение:**
   - *Tools:* `get_register_writers(project_id, document="Документ.НачислениеЗарплаты", direction="outgoing")`, `get_event_subscriptions(project_id, source_object="Документ.НачислениеЗарплаты", event="Posting")`, `run_graph_cypher_template(project_id, template_id="extension_interceptors")`, `resolve_effective_entity(project_id, object_name="Документ.НачислениеЗарплаты", entity_kind="Routine", entity_name="ОбработкаПроведения")`, `compare_base_and_extension(project_id, object_name="Документ.НачислениеЗарплаты", extension_name="ДопРасчеты")`, plus direct read of extension module and extension `EventSubscriptions/<Имя>.xml` files.
   - *Подтверждено (static):* Base `Документ.НачислениеЗарплаты` declares movements in `РегистрНакопления.НачисленияУдержанияПоСотрудникам`; extension `ДопРасчеты` adds `&После("ОбработкаПроведения")` at `ДопРасчеты: Documents/НачислениеЗарплаты/Ext/ObjectModule.bsl:48` that appends a record into `НачисленияУдержанияПоСотрудникам` without checking whether base posting already recorded the matching register attribute `ИдентификаторСтроки` (populated from `Начисления.ИдентификаторСтрокиВидаРасчета`).
   - *Гипотеза:* The extension interceptor is active in this infobase and actually committed the second register row on №18.
3. **Регистр:**
   - *Tools:* `get_object_dossier(project_id, object_name="РегистрНакопления.НачисленияУдержанияПоСотрудникам", sections=["structure", "virtual_tables"])`, `vcvalidatequery` → `vcexecutequery` on `РегистрНакопления.НачисленияУдержанияПоСотрудникам` for `Сотрудник 1` and March (all recorders: `Период`, `Регистратор`, `НомерСтроки`, `Активность`, `НачислениеУдержание`, `ИдентификаторСтроки`, `Сумма`).
   - *Подтверждено (runtime in target copy IB):* Exactly two active records of `Сумма = 5 000` exist for March, both with `Регистратор = Документ.НачислениеЗарплаты №18` (lines 12 and 47); no other recorder exists.
   - *Гипотеза:* Verify that `Отчет.АнализНачисленийИУдержаний` simply sums both register records.
4. **Потребитель:**
   - *Tools:* `get_report_dcs_lineage(project_id, report="Отчет.АнализНачисленийИУдержаний")`, `find_object_referrers(project_id, object_name="РегистрНакопления.НачисленияУдержанияПоСотрудникам", access="read")`, `trace_call_chain(project_id, routine_name="ЗаполнитьОбщиеЗапросы", object_name="ОбщийМодуль.ЗарплатаКадрыОбщиеНаборыДанных", direction="callees", depth=3)`.
   - *Подтверждено:* `Reports/АнализНачисленийИУдержаний/Templates/ОсновнаяСхемаКомпоновкиДанных/Ext/Template.xml` defines variant `ПолныйСводНачисленийУдержанийИВыплат` (`L8336–8340`) over a `DataSetUnion`, whose query is populated programmatically via `Reports/АнализНачисленийИУдержаний/Ext/ObjectModule.bsl:68` → `CommonModules/ЗарплатаКадрыОбщиеНаборыДанныхБазовый/Ext/Module.bsl:103` reading `РегистрНакопления.НачисленияУдержанияПоСотрудникам` and summing `Сумма` without row multiplication in joins.
5. **Симптом:**
   - *Подтверждено:* Report total `10 000` in variant `ПолныйСводНачисленийУдержанийИВыплат` equals the sum of the two active `5 000` records written by №18 (base posting + `ДопРасчеты` `&После` interceptor).
- **Проверка альтернатив:**
  - *Alternative A — a second document (`Документ.РазовоеНачисление`, `Документ.Премия`, or manual `Документ.ПереносДанных`) posted another `5 000`:* **Опровергнуто** by querying `НачисленияУдержанияПоСотрудникам` across all recorders for `Сотрудник 1` in March (`find_register_movement_docs` + `vcexecutequery` returned only №18).
  - *Alternative B — join grain in `ЗарплатаКадрыОбщиеНаборыДанныхБазовый` or report settings doubled a single register row:* **Опровергнуто** by direct register query showing two `5 000` rows already committed in `НачисленияУдержанияПоСотрудникам`.
- **Итог:** `Причина подтверждена` (повторная запись в `РегистрНакопления.НачисленияУдержанияПоСотрудникам` из перехвата `&После("ОбработкаПроведения")` расширения `ДопРасчеты` без проверки реквизита `ИдентификаторСтроки`).

---

### Example 3 — 1С:УТ 11 / ERP warehouse subsystem: Warehouse stock vs organization stock mismatch (initial posting-bug hypothesis disproved)

**Verified metadata basis (`УправлениеХолдингомERP 3.3.2.106`, shared warehouse/trade subsystem with УТ 11):** `Документ.РеализацияТоваровУслуг`, `Документ.РасходныйОрдерНаТовары`, `Справочник.Склады` (`ИспользоватьОрдернуюСхемуПриОтгрузке`, `ДатаНачалаОрдернойСхемыПриОтгрузке`), `Перечисление.СтатусыРасходныхОрдеров` (`КОтгрузке`, `Отгружен`), `ОбщийМодуль.СкладыСервер`, `РегистрНакопления.ТоварыОрганизаций`, `РегистрНакопления.ТоварыКОтгрузке`, `РегистрНакопления.ТоварыНаСкладах`, `Отчет.ВедомостьПоТоварамОрганизаций`, `Отчет.ВедомостьПоТоварамНаСкладах`.

**Symptom:** After posting `Документ.РеализацияТоваровУслуг` №215 (18.03, `Склад 1`, `Номенклатура Б`, 5 pcs, created without a customer order), `Отчет.ВедомостьПоТоварамОрганизаций` («Ведомость по товарам организаций») decreased by 5 pcs, while `Отчет.ВедомостьПоТоварамНаСкладах` («Ведомость по товарам на складах») still shows those 5 pcs in stock. Initial user suspicion: broken posting of `РеализацияТоваровУслуг` or an extension suppressing warehouse movements.

1. **Документ:**
   - *Tools:* `get_object_dossier(project_id, object_name="Документ.РеализацияТоваровУслуг", sections=["structure", "code"])`, `get_object_dossier(project_id, object_name="Справочник.Склады", sections=["structure"])`, read-only `vcexecutequery` on document №215 and `Справочник.Склады` for `Склад 1`.
   - *Подтверждено:* №215 is posted (`Проведен = Истина`, `Склад = Склад 1`, `Количество = 5`, without a linked customer order — `ОтгрузкаПоЗаказу = Ложь`), and `Склад 1` has `ИспользоватьОрдернуюСхемуПриОтгрузке = Истина` (with `ДатаНачалаОрдернойСхемыПриОтгрузке <= 18.03`).
   - *Гипотеза (initial, to test):* Either posting failed to write `ТоварыНаСкладах` due to a bug/extension, **or** the order-based warehouse scheme intentionally delegates physical stock write-off to `Документ.РасходныйОрдерНаТовары`.
2. **Движение:**
   - *Tools:* `get_register_writers(project_id, document="Документ.РеализацияТоваровУслуг", direction="outgoing")`, `find_register_movement_docs(project_id, register_name="РегистрНакопления.ТоварыНаСкладах")`, `trace_call_chain(project_id, routine_name="ОбработкаПроведения", object_name="Документ.РеализацияТоваровУслуг", direction="callees", depth=3)`, `run_graph_cypher_template(project_id, template_id="extension_interceptors")`, plus direct check of extension `EventSubscriptions/<Имя>.xml`.
   - *Подтверждено (static):* `РеализацияТоваровУслуг` writes expense to `РегистрНакопления.ТоварыОрганизаций` (`Documents/РеализацияТоваровУслуг/Ext/ManagerModule.bsl:86, 3579`), and on an order-based warehouse for a shipment without a customer order (`И НЕ ДанныеДокумента.ОтгрузкаПоЗаказу И &ИспользоватьОрдернуюСхему`, `ManagerModule.bsl:7536` → `CommonModules/СкладыСервер/Ext/Module.bsl:3600–3626`) plans `Приход` by `КОтгрузке` in `РегистрНакопления.ТоварыКОтгрузке` without writing `ТоварыНаСкладах` (for order-linked shipments, `КОтгрузке` is planned by the customer order rather than the invoice). Expense of `ВНаличии` in `РегистрНакопления.ТоварыНаСкладах` is written by `Документ.РасходныйОрдерНаТовары` (`Documents/РасходныйОрдерНаТовары/Ext/ManagerModule.bsl:1261, 1295, 1306` → `СкладыСервер.ОтгрузитьТоварСоСклада:4386–4415`) **only** when `Статус = Перечисления.СтатусыРасходныхОрдеров.Отгружен`. No extension intercepts posting of either document.
   - *Гипотеза:* The linked `Документ.РасходныйОрдерНаТовары` is missing or not yet in status `Отгружен`.
3. **Регистр:**
   - *Tools:* `vcvalidatequery` → `vcexecutequery` on `РегистрНакопления.ТоварыОрганизаций`, `РегистрНакопления.ТоварыКОтгрузке`, `РегистрНакопления.ТоварыНаСкладах`, and `Документ.РасходныйОрдерНаТовары` for `Номенклатура Б` / `Склад 1` on 18.03.
   - *Подтверждено (runtime in target copy IB):* №215 posted active `Расход 5` in `ТоварыОрганизаций` and active `Приход 5` (`КОтгрузке`) in `ТоварыКОтгрузке`, with zero rows in `ТоварыНаСкладах`. Linked `РасходныйОрдерНаТовары` №301 exists in status `Перечисления.СтатусыРасходныхОрдеров.КОтгрузке` and has zero expense rows (`ВНаличии`) in `ТоварыНаСкладах`.
4. **Потребитель:**
   - *Tools:* `get_report_dcs_lineage(project_id, report="Отчет.ВедомостьПоТоварамНаСкладах")`, `get_report_dcs_lineage(project_id, report="Отчет.ВедомостьПоТоварамОрганизаций")`, `find_object_referrers(project_id, object_name="РегистрНакопления.ТоварыКОтгрузке", access="read")`.
   - *Подтверждено:* `Reports/ВедомостьПоТоварамНаСкладах/Templates/ОсновнаяСхемаКомпоновкиДанных/Ext/Template.xml` reads `РегистрНакопления.ТоварыНаСкладах.ОстаткиИОбороты`, whereas `Reports/ВедомостьПоТоварамОрганизаций/Templates/ОсновнаяСхемаКомпоновкиДанных/Ext/Template.xml` reads `РегистрНакопления.ТоварыОрганизаций.ОстаткиИОбороты` (and `.Остатки`). Note: `Отчет.ОстаткиИДоступностьТоваров` reads `ЗапасыИПотребности.Остатки` and `ТоварыКОтгрузке.Остатки` — verify the exact report's DCS schema on link 4 instead of assuming register bindings by report title.
5. **Симптом:**
   - *Подтверждено:* The 5-pcs gap between `ВедомостьПоТоварамОрганизаций` and `ВедомостьПоТоварамНаСкладах` exactly matches pending order-based shipment (`РасходныйОрдерНаТовары` №301 in status `КОтгрузке`, not yet `Отгружен`).
- **Проверка альтернатив:**
  - *Alternative A (initial suspicion) — posting defect or extension suppression on `РеализацияТоваровУслуг`:* **Опровергнуто** by `РеализацияТоваровУслуг/Ext/ManagerModule.bsl` + `СкладыСервер` code path, `extension_interceptors`, and `ИспользоватьОрдернуюСхемуПриОтгрузке = Истина` on `Склад 1`.
  - *Alternative B — inactive records (`Активность = Ложь`) in `ТоварыНаСкладах`:* **Опровергнуто** by querying `ТоварыНаСкладах` without an `Активность` filter (zero rows for №215 and zero `ВНаличии` expense for №301).
- **Итог:** `Причина подтверждена` (штатная ордерная схема склада; списание `ВНаличии` из `РегистрНакопления.ТоварыНаСкладах` и уменьшение остатка в «Ведомости по товарам на складах» произойдёт после перевода `РасходныйОрдерНаТовары` №301 в статус «Отгружен», правка кода не требуется).

---

### Example 4 — Insufficient data (`Недостаточно данных` stop case)

**Verified metadata basis (`УправлениеХолдингомERP 3.3.2.106`):** `Отчет.ВыручкаИСебестоимостьПродаж` (synonym «Продажи», variant «Валовая прибыль предприятия»), `РегистрНакопления.ВыручкаИСебестоимостьПродаж`, `РегистрНакопления.СебестоимостьТоваров`, `Документ.КорректировкаРегистров`.

**Input:** The user provides only a screenshot of a single row in `Отчет.ВыручкаИСебестоимостьПродаж` (variant «Валовая прибыль предприятия») showing negative margin for `Номенклатура В` in March, plus a pasted fragment of `ОбработкаПроведения` from a base configuration dump. `1c-data-mcp` is unavailable (or the only connected base is `INFOBASE_ROLE=prod` without an approved read-only copy), extension exports are not indexed, and neither register movement slices nor saved СКД variant settings were supplied.

1. **Документ:** *Недостаточно данных* — header attributes, operation kind, `Назначение`, and document timestamps in the target infobase are unknown.
2. **Движение:** *Подтверждено (static base only)* via `get_register_writers` / `search_code` what base posting *can* write; *Недостаточно данных* for unindexed extensions, extension subscriptions, functional options, and whether `Документ.РасчетСебестоимостиТоваров` ran.
3. **Регистр:** *Недостаточно данных* — no actual records from `РегистрНакопления.ВыручкаИСебестоимостьПродаж` / `РегистрНакопления.СебестоимостьТоваров` (neither `vcexecutequery` nor an anonymized user export).
4. **Потребитель:** *Подтверждено (static base only)* via `get_report_dcs_lineage(project_id, report="Отчет.ВыручкаИСебестоимостьПродаж")` that the standard DCS schema reads `РегистрНакопления.ВыручкаИСебестоимостьПродаж`; *Недостаточно данных* for custom report-variant filters, calculated fields, or manual groupings used for the screenshot.
5. **Симптом:** Screenshot confirms only the visible negative margin, not which link produced it.
- **Проверка альтернатив:**
  - *Alternative A — unclosed month (`РасчетСебестоимостиТоваров` not posted), return document, or manual `Документ.КорректировкаРегистров`:* **Не проверено** (no register slice by period/item).
  - *Alternative B — extension interceptor modifying posting or cost allocation:* **Не проверено** (extension layers absent from index and workspace).
  - *Alternative C — custom СКД variant filter excluding revenue or duplicating cost rows:* **Не проверено** (saved variant settings not provided).
- **Итог:** **`Недостаточно данных` (первопричина не установлена).** Do **not** declare a root cause and do **not** propose a code fix. Request the minimum anonymized evidence set needed to close the open links:
  1. Anonymized movements of the target document and period slice of `ВыручкаИСебестоимостьПродаж` / `СебестоимостьТоваров` (`Период`, `Регистратор`, `Активность`, analytics dimensions, `Количество`, `СуммаВыручки`, `Стоимость`);
  2. List of active extensions (and exports if any touch posting or reports);
  3. Saved СКД report-variant filters/groupings or a read-only `vcexecutequery` check on a dev/test copy.

---

## Mandatory Incompleteness and Evidence Boundaries Block

Include a separate boundary block in every diagnostic report whenever any of the following applies:

- unindexed or unchecked extension layers, or unchecked extension subscription XML/MDO files (graph subscriptions can be base-only);
- `truncated`, `limit_reached`, `exhaustive: false`, `degraded: true`, or `source_refresh.drift` in MCP responses;
- dynamic calls (`Выполнить`, `Вычислить`, computed handler names) or unresolved receivers;
- static-only conclusions without runtime/IB evidence (e.g., `1c-data-mcp` unavailable or `INFOBASE_ROLE=prod` without an approved copy);
- unchecked alternatives that prevent promoting a hypothesis to `Причина подтверждена`.
