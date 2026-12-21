---
description: "EnterpriseData only — missing property, wrong schema, КД3 manager selection, send vs receive and handler dispatch."
alwaysApply: false
category: development
---

# Trace one EnterpriseData property

Apply `exchange-kd-patterns` to one direction. Ask for the message header and affected element with namespaces if the format is uncertain.

1. **Version and owner.** Match the node's agreed version and actual `Header.Format` to the XDTO package on each side. Check namespace, property path, type, cardinality and requiredness. Keep the EnterpriseData version, manager interface version and КД release separate. Follow the plan's version mapping to the module actually called on each side, including extensions. A module can serve several versions. If ambiguous, request the node's mapping and the selected module for that run.
2. **Sending.** Trace the source field through the sending ПОД, active ПКО and ПКС to the serialized format property. Compare `ИспользуемыеПКО` with `ИспользованиеПКО` after `ПриОбработке` for this object. Check selection, direct mapping, value conversion (ПКПД) and `ПриОтправкеДанных` where applicable. Check which receiving rules the other side advertises.
3. **Receiving.** Start from the received format type and receiving ПОД. Recheck the enabled ПКО, key mapping for this node and target ПКС. Compare `ПриКонвертацииДанныхXDTO`, `ПередЗаписьюПолученныхДанных`, subsequent field copying and the saved value. For new objects `ДанныеИБ` may be undefined. For lost rows compare stable row keys and order before and after filtering.
4. **Handler missing.** Match the assigned name to its signature and dispatcher branch in the active version. Check the direction, reference-only path and extension hooks. Use an extension for vendor managers, even for generated code. For a custom generated manager change its КД3 source and compare regenerated output with the deployed module. For a hand-written manager follow its existing integration points. Preserve manual code and hooks.

For read-only KD20 inspection open each selected module with `ed_open`. Use `ed_schema_open` and `ed_schema_type` for the matching package, `ed_validate` with its `schema_id` for coverage (inspect `section="skipped"`), and `ed_trace` with `property_name` and explicit `direction` (`Отправка` for the source object, `Получение` for the format type). Use `ed_pair_validate` with sender first only when both snapshots are available. These checks cannot resolve node routing, apply extensions or execute handlers. Close snapshots with `ed_close` and `ed_schema_close`.
