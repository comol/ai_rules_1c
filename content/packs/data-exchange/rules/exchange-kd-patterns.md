---
description: "1C exchange diagnostics — КД2, КД3/EnterpriseData, ПравилаРегистрации, node/processing queues, delivery, post-exchange reconciliation and ОбменДанными.Загрузка. Skip unrelated XML/XDTO/API."
globs: "**/{ExchangeRules.xml,CorrespondentExchangeRules.xml,ПравилаОбмена.xml,ПравилаОбменаКорреспондента.xml,RegistrationRules.xml,ПравилаРегистрации.xml,{ПравилаОбмена,ПравилаОбменаКорреспондента,ПравилаРегистрации}/{Ext/,}Template.txt,МенеджерОбменаЧерезУниверсальныйФормат*/{Ext/,}Module.bsl,МенеджерОбменаЧерезУниверсальныйФормат*.bsl}"
alwaysApply: false
category: development
---

# 1C Data Exchange — КД 2.0 / КД 3.1 / EnterpriseData (Optional Pack)

## Locate the failure first

For `ExchangeRules.xml`, correspondent rules, `RegistrationRules.xml` and `МенеджерОбмена*`, use filenames only to locate candidates. Read the XML root inside the actual file or `Template.txt`, or verify the manager's role in the running exchange. A bare `МенеджерОбмена*`, ПКО, ПКС or ПОД is ambiguous. Skip generic XML, unrelated XDTO services, event logs and isolated platform API questions.

Pin one direction, plan/node or one-off run, message number and object key. Check recipients against the change queue when used. Compare the object and field across source, outgoing message, received copy, processing queue (when used) and saved object. Distinguish a reference from a full object and an omitted field from an explicit empty value or zero. If sent and received copies differ, check delivery and message identity before blaming conversion.

Read **only the rule for the first unexplained difference** from this pack. In a mixed case, move to the next rule only when evidence crosses that boundary.

- Missing or extra node for a change, including `ПравилаРегистрации` → `exchange-registration-trace`. A one-off full export can use selection alone. If the right object reached the intended node, start with the missing field or failed import instead.
- КД2 (2.0/2.1) selection, mapping or load (`ПравилаОбмена` or `ФайлОбмена`) → `exchange-kd2-trace`. ПОД means *правило очистки данных*. Check its scope and action. Never run cleanup without separate authorization.
- EnterpriseData payload, XDTO version or universal-format manager (including КД3) → `exchange-ed-trace`. ПОД means *правило обработки данных*. For migration compare selection, field mappings, keys and repeat-import results on the same inputs. Event names alone cannot establish equivalence.
- Message received or queued without a saved object, mid-load abort, or post-exchange mismatch («counts equal, data differs») → `exchange-delivery-reconcile`. Do not equate an application processing queue with a `ПланОбмена` or BSL integration rules (e.g. RDV-MI) with КД2 XML.

Report the last correct observation and the first discrepancy with the rule path, event, expected and actual values. Separate static findings from confirmed runtime causes. If the boundary is unknown, request the smallest missing redacted artifact for that key and direction.

## Core Exchange Invariants

1. **`ОбменДанными.Загрузка = Истина` discipline:**
   - Never use `ОбменДанными.Загрузка = Истина` as a shortcut to bypass validation, fill-checks, or locks in ordinary business logic — reserve it strictly for genuine data-exchange / migration loads.
   - Inside `ПередЗаписью` / `ПриЗаписи` / `ОбработкаПроведения`, check `Если ОбменДанными.Загрузка Тогда Возврат; КонецЕсли;` deliberately: know which side effects *must* be skipped (e.g., auto-numbering, interactive checks) and which *must* still run (e.g., critical register consistency when required by the configuration's exchange contract).
   - Guard against infinite ping-pong loops: register changes on exchange nodes only when the change did not originate from that same node (`ОбменДанными.Отправитель`).
2. **КД 2.0/2.1 (XML rules, `ПКО`/`ПКС`/`ПВД`):**
   - Keep `ПКО` search fields (`ПоляПоиска`) deterministic and aligned with indexed fields (prefer GUID when syncing same-family configs, or canonical business keys like `ИНН`+`КПП` for counterparties).
   - Verify handler variable contracts (`Источник`, `Приемник`, `ВходящиеДанные`, `Отказ`, `Значение`) against the project's actual `ОбработкаОбменаДанными` / BSP exchange manager via MCP.
3. **КД 3.1 and `EnterpriseData` (Universal Format / XDTO):**
   - For plan-based exchange, check how the plan's `ПриПолученииНастроек` → `ВерсииФорматаОбмена` maps each format version to its module (the name is configuration-specific, e.g. `МенеджерОбменаЧерезУниверсальныйФормат`). The BSP engine `ОбменДаннымиXDTOСервер` runs the rules; it is not a hook to override. Change typical modules and base XDTO packages only through a configuration extension, never in place (`content/skills/1c-metadata-manage/docs/xdto-manage.md`).
   - Map `ДополнительныеСвойства` / `КонтактнаяИнформация` / tabular sections explicitly and guard against missing or `Неопределено` XDTO properties.
4. **Extending the format (new properties or new objects such as own catalogs).** Every step is needed in **both** bases; a skipped one usually fails silently, without an error:
   1. Configuration extension: the own catalogs, plus the borrowed exchange plan with them added to its composition (ITS «Использование планов обмена в расширении конфигурации»). The platform does not sync extensions between nodes: install the same extension on both sides.
   2. Format extension: an XDTO package of that extension with its own `targetNamespace`, importing the extended `EnterpriseData` package. Borrow that base package and `ExchangeMessage` into the extension first: an unresolved import silently becomes `xs:anyType` (`xdto-manage.md`; borrowing — `content/skills/1c-metadata-manage/docs/cfe-manage.md`). A new object type is named exactly as the rule's `ОбъектФормата` (`Справочник.<Имя>`) and, like base objects, has `КлючевыеСвойства` with `Ссылка`. URI and property order must match in both bases, or the message fails to read (ITS «Расширение формата обмена EnterpriseData»).
   3. Register the URI → extended format version through `&После` interceptors: `ОбменДаннымиПереопределяемый.ПриПолученииДоступныхРасширенийФормата` activates the namespace in the exchange engine; `РасширенияФорматаОбмена` in the plan's `ПриПолученииНастроек` adds the new types to the supported objects sent to the correspondent. Objects and properties of an unregistered namespace are skipped on read; its properties are not written on send.
   4. Rules: intercept the manager module of every format version in use — `&После("ЗаполнитьПравилаОбработкиДанных")` / `&После("ЗаполнитьПравилаКонвертацииОбъектов")` add ПОД and ПКО for sending and receiving. A ПКО whose type or properties come from the extension calls `ОбменДаннымиXDTOСервер.ИнициализироватьРасширениеПравилаКонвертацииОбъекта(ПравилоКонвертации, URI)` (a new type may instead set the rule's `ПространствоИмен` to the URI); otherwise a new type is not found and the rule is dropped, and extension properties are not written. A ПКС of an extension property passes the URI as `ПространствоИмен`. Every handler name in a rule needs a branch in `ВыполнитьПроцедуруМодуляМенеджера` (add it with `&После`), or the handler never runs.
   5. An object is sent only when the receiver declares receiving rules for it: a missing ПОД/ПКО «Получение» on the target stops sending without an error.
5. **Tools and proof:**
   - Check `TOOL_CONVERSION` and live schemas before using `1c-kd20`. Consult only the relevant section of `content/skills/mcp-1c-tools/docs/mcp-conversion-data20.md` when exposed. Imports persist data. Reuse a verified snapshot or import under a fresh name only when authorized. When tools are unavailable inspect supplied artifacts within policy. Mark required checks that could not run as blocked.
   - Limit rule authoring to КД2. Read-only EnterpriseData checks do not imply full КД3 support in MCP or a plugin. Verify extensions in a two-base run.
   - Test each configured direction separately on copies. Inspect the payload, repeat the import unchanged, then change one field and import again. Check object identity, counts, child rows and preserved local fields.
   - For separated databases, ensure exchange payloads carry and validate tenant scope (`content/rules/data-separation.md`).
