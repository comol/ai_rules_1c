---
description: Managed-form creation and structure (`Form.xml`) — typical-form edits, element placement, fill checks, commands, main attribute. Load from `forms.md` for form structure.
alwaysApply: false
category: forms
---

# Adding or Modifying a Managed Form

This file owns the **rules**, not the MCP sequence: the ordered pre- and post-edit calls live in `tooling-playbooks.md → Form Analysis and Generation`, where the `1c-metadata-manage` tools write `Form.xml`.

## Rules specific to creating / modifying a form

- **The `1c-metadata-manage` skill (form-manage section) is the mandatory execution path** for creating or structurally modifying `Form.xml` — hard gate per `AGENTS.md → Skills and Subagents`; the skill drives the toolchain (BOM, encoding, UID generation, ordering of `ChildObjects`). Hand-editing is allowed only within the narrow exceptions of `content/skills/1c-metadata-manage/SKILL.md → Hard rule` (unambiguous one-line fix; skill not available — stated once).
- **XSD validation is mandatory** after any XML edit — `verify_xml` against the schema returned by `get_xsd_schema(object_type="Форма")`. A form that parses in your editor is not a form that loads in Designer.
- **Form-element naming.** Elements added to a typical form must carry the `{PREFIX}` prefix from `.dev.env`. Elements inside a newly created form (object already prefixed) do **not** repeat the prefix on every element — see `dev-standards-change-markers.md → "Metadata Naming"`.
- **Common pitfalls** are catalogued in `metadata-xml-workarounds.md` — read it before hand-editing the XML.
- **Region structure of the form module** — `module-structure.md → Form Module` (mandatory regions).

## Form-Presentation Rules

### Interface mode and mockups

Identify the target client and interface from the project's settings and a comparable managed form. An 8.5 runtime can host «Такси». For a transition supporting both «Такси» and «Версия 8.5», name both in the specification and check the same user action in each. Resolve version-specific properties through `content/rules/platform-versions.md`.

- **Такси.** Follow the standard command order of the same form type. Keep frequent form actions visible at the target width and place row actions on the table's command bar.
- **Версия 8.5.** Group commands by purpose. On a document form, put completion actions such as «Записать и закрыть» in the lower command bar. Keep a form-wide action such as «Перечитать» in the upper bar. Reuse the standard commands. [1C interface design guidance](https://its.1c.ru/db/content/metod8dev/src/developers/platform/metod/i8106028.htm)
- **Mockup for a specification.** Sketch the field groups, table and command bars using their visible captions. For an existing form, start from its current layout and mark the changes. Alongside the sketch, list each affected element, its location, the user action and the expected result. Use the agreed sketch to compare the implemented form in each supported mode. Record runtime observations separately.

Source attribution and license: `content/skills/1c-platform-help/NOTICE.md`.

### Programmatic Modification of Typical Forms

All typical form modifications are performed **programmatically**, not visually. Elements are created in the `OnCreateAtServer` handler (or via subscription / extension).

### Placement of Added Elements

- If the form has tabs — add elements to a separate tab (e.g. "Additional" or with `{PREFIX}`).
- If no tabs — create a group without title for added elements.
- Typical form element names — with `{PREFIX}` prefix.

### New Forms (Non-Typical Objects)

- Separate header attributes and tabular sections into distinct tabs: "Main" (header), then one tab per tabular section.
- Fill "Header Data Path" property for pages with tabular sections.
- Reference fields — maximum width 27 characters.
- Multiline comment fields — width 79, height 3.

### Fill Checking

- Use "Fill check" property on form attributes.
- Before writing / posting, call `ПроверитьЗаполнение()`:

```bsl
Если Не ПроверитьЗаполнение() Тогда
	Возврат;
КонецЕсли;
```

### Form Commands

- When creating commands that modify data — enable "Modifies stored data" flag.
- Do not add custom «Записать» / «Провести» / «Провести и закрыть» commands to an object form. The form's `AutoCommandBar` supplies the standard write and post commands when the main attribute is `Объект` (object form) or `Запись` (register record form); a custom copy only duplicates them. Posting logic belongs to the object module: `ОбработкаПроведения` and `ПередПроведением` are object-module events, not form events — the form has `ПередЗаписью` / `ПередЗаписьюНаСервере` / `ПриЗаписиНаСервере` / `ПослеЗаписи`.

### Main attribute and standard commands

- Object fields are bound as `Объект.<Имя>` (`Запись.<Имя>` in an information-register record form). Never create a form attribute with the same name as an object field to «show» it: the value lives only in the form, never reaches the object, and is lost on write.
- A register record form keeps its standard «Записать» / «Записать и закрыть» only while its main attribute is `Запись` of type `InformationRegisterRecordManager.<Имя>` with `SavedData=true`; flat form attributes in its place remove the object semantics together with those commands. `form-add` creates exactly that main attribute; `form-validate` check 28 rejects a default object / record form whose main attribute belongs to another object.

## Companion rules

| If the change also includes… | Also load |
|---|---|
| Event handlers (`ПриОткрытии`, `ПередЗаписью`, …), form-module logic, reserved names | `form-module.md` |
| Client-side async code (`Асинх` / `Ждать`) | `standards(name="async-methods")` |

This list is curated by the router file `forms.md`; load only the items you actually touch.
