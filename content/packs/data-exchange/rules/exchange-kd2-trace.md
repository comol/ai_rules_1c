---
description: "КД2 XML only — missing object or field, ПВД selection, ПКО / ПКС handlers, duplicate on import, ФайлОбмена vs ПравилаОбмена."
alwaysApply: false
category: development
---

# Trace one КД2 value

Use the tool and safety checks in `exchange-kd-patterns`. Compare one failing object or row with a working one from the same run.

1. **Input.** Keep `ФайлОбмена` as message evidence. Never pass it to `import_rules_xml`. If it embeds `ПравилаОбмена`, inspect that subtree separately and use only a standalone copy rooted there for import. Otherwise request the actual rules loaded for that run. Check `Источник`, `Приемник`, `Ид` and version, including correspondent rules. For a template with placeholders get the assembled XML. Application BSL conversion modules (e.g. RDV-MI managers that also name rules ПКО) are not КД2 XML — inspect them as ordinary BSL and use `exchange-delivery-reconcile` for delivery or queue tracing.
2. **Object missing.** Check each ПВД and parent group for disabled selection. Compare the query result in `ПередОбработкойПравила` with per-object skips in `ПередВыгрузкойОбъекта` where used. Follow `КодПравилаКонвертации` to the exact ПКО `Код`. Inspect `ИмяПКО` overrides, additional `ВыгрузитьПоПравилу` calls and entries through references. A missing direct ПВД link can be legitimate. Stop cycles at an already visited rule on this path.
3. **Field absent or wrong on export.** Follow ПКС by full group and column path. Compare source and target types, ПКЗ pairs and computed inputs. For `ПолучитьИзВходящихДанных` match the caller's outgoing key to `ВходящиеДанные`. Check the active processor's call order. Check ПКО `ПередВыгрузкой` for object rejection. In ПКС compare overrides or `Отказ` in `ПередВыгрузкой`, the value and node in `ПриВыгрузке` and whether the node survives `ПослеВыгрузки`. For missing rows distinguish a skipped group from a skipped row.
4. **Value received.** Compare identifier and actual search combinations in `ПоследовательностьПолейПоиска` with the matched reference. Check missing and ambiguous keys before diagnosing duplicates. For existing objects check `НеЗамещать` on ПКО and ПКС. Compare the object at `ПриЗагрузке`, after filling in `ПослеЗагрузки` (verify the pre-write call) and after persistence. Request that handler's trace for the same key if the XML cannot explain the change.

With KD20, use `trace_object` for the path, `search_ruleset_code` for dynamic calls and `read_handler` for the specific owner, code, event and ПКС `property_code`. Confirm phase and parameters with `kd20_format_reference(section="фазы")` and `handler_interface`. Check unknown nodes reported on import against the original XML. Use `validate_ruleset` with both configurations bound for metadata checks. Verify execution in the actual processor.
