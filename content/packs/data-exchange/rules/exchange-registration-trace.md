---
description: "Exchange nodes only — missing or extra recipients, change queue, ПравилаРегистрации, group flags and node filters."
alwaysApply: false
category: development
---

# Trace a change to one exchange node

Use `exchange-kd-patterns` for direction and tool safety. Distinguish initial export, an incremental change and a resend. This rule covers `ПланОбмена` registration only; for an application processing queue or delivery-to-write checks, use `exchange-delivery-reconcile`.

1. On a copy compare recipients for the same key before and after the write, before sending and after acknowledgement. Match node, message number and time. An empty queue after acknowledgement cannot establish that a change was missed. If timing is unknown, request the pre-send queue entry or snapshot and matching message log. Never clear registrations, reset counters or re-register the plan for diagnosis.
2. **Wrong queue.** Verify the active plan's composition, auto-registration, subscriptions, load mode and sender exclusion. For `ПравилаРегистрации` confirm the loaded revision, configuration and plan. Inspect **all** rules for `ОбъектМетаданныхИмя`, their `Валидное` and `Отключить` flags and each parent group. Verify the effective rules in this loader. Some loaders ignore a group's disable flag.
3. **Unexpected recipients.** Evaluate `ОтборПоСвойствамОбъекта` and `ОтборПоСвойствамПланаОбмена` separately with actual values. Preserve nested AND/OR, types, empty values and constants vs node attributes. Check query parameters in `ПриОбработке` and compare `Получатели` before and after `ПослеОбработки` with the queue. Test entering and leaving the filter, including the previous recipient. Do not infer deletion.
4. **Correct queue.** If absent from the outgoing message, check send filters and selection (КД2 ПВД or sending ПОД in EnterpriseData). If received, trace mapping, matching and write on the receiver. Registration alone proves neither delivery nor import.

With KD20 use `import_registration_rules` for standalone registration XML. `describe_registration_rules` with `object_name` can return just the first match. Cross-check the XML. Use `validate_registration_rules` with the sender's `configuration_alias`, adding `ruleset_name` only to compare КД2 ПВД. Static validation cannot show the live queue.
