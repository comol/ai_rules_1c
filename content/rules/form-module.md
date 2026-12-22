---
description: Form-module BSL (`Form.Module.bsl`) — client-server directives, wired event handlers, reserved names, async, form data. Load from `forms.md` for form-module logic.
alwaysApply: false
category: forms
---

# Form Module Guidelines

This file owns form-module-specific topics: event-handler wiring, reserved names, form data. Everything else delegates to its single source of truth.

## Client-Server Interaction and Compilation Directives

Single source of truth — `standards(name="dev-standards-architecture") §3 → "Client-Server Interaction"`; examples and severity — `standards(name="anti-patterns") §6–§7`. Not duplicated here.

## Async Programming

Patterns, pitfalls, and platform-version mapping (8.3.18+ `Асинх` / `Ждать` vs older `ОписаниеОповещения`) live in `standards(name="async-methods")` (via `1C-docs-mcp`; skip the disk router stub when `1C-docs-mcp` is unavailable and note the gap).

## Adding Form Event Handlers

> **IMPORTANT.** A handler procedure in `Form.Module.bsl` does nothing until the event hook is added to the form XML file (usually `Form.xml` in the parent directory of the module code).

The reverse holds too: every handler and command `Action` named in `Form.xml` must exist in the module exactly once, with the directive of its event — `&НаКлиенте` for client events and commands, `&НаСервере` for `*AtServer` events — and no more mandatory parameters than the platform passes. `form-validate` checks this (check 22: a missing or twice-declared handler is an error, the directive and the parameter count are warnings).

`form-compile` and `form-edit` **write `Module.bsl` themselves** (`form-add` only creates it with the five empty regions): for every handler or command `Action` they bind that the module does not declare yet, they append an empty procedure with the catalog directive and parameters (`// Вставить содержимое обработчика.`) into the standard region (`ОбработчикиСобытийФормы`, `ОбработчикиСобытийЭлементовШапкиФормы`, `ОбработчикиСобытийЭлементовТаблицыФормы<Таблица>`, `ОбработчикиКомандФормы`). A procedure that already exists (name compared case-insensitively) is left as it is; an event without a catalog signature gets no stub. There is no switch to turn this off. Expect the module to change after such a call: re-read it before editing, fill the stub bodies instead of adding a second declaration, and review the module diff together with `Form.xml` (the `Invoke-1CEdit.ps1` preview wrapper covers both files — `docs/edit-preview.md`).

Event hooks in XML look like:

```xml
<Events>
	<Event name="OnOpen">ПриОткрытии</Event>
	<Event name="BeforeWrite">ПередЗаписью</Event>
	<Event name="OnCreateAtServer">ПриСозданииНаСервере</Event>
</Events>
```

The value inside the `<Event>` tag is the name of the handler procedure in the form module.

Common form events with their conventional handler names (a **non-exhaustive subset** — the platform exposes dozens of form, item, and table events):

| XML Event Name | Russian Handler Name | Description |
|----------------|----------------------|-------------|
| `OnOpen` | `ПриОткрытии` | Client, when form opens |
| `OnClose` | `ПриЗакрытии` | Client, when form closes |
| `BeforeWrite` | `ПередЗаписью` | Client, before write |
| `AfterWrite` | `ПослеЗаписи` | Client, after write |
| `OnCreateAtServer` | `ПриСозданииНаСервере` | Server, form creation |
| `BeforeWriteAtServer` | `ПередЗаписьюНаСервере` | Server, before writing the object |
| `OnWriteAtServer` | `ПриЗаписиНаСервере` | Server, inside the write transaction |
| `AfterWriteAtServer` | `ПослеЗаписиНаСервере` | Server, after write |
| `OnReadAtServer` | `ПриЧтенииНаСервере` | Server, when reading object |

Do not confuse the client form event `AfterWrite` / `ПослеЗаписи` with the object-module event `ПриЗаписи` (`OnWrite`) — they are different events in different modules.

### Getting the full event list

Check XML event and property names against an exported `Form.xml` for the same element type and target version. If only platform help is available, report the XML spelling as unverified.

To find events beyond the table above, use:

- `bsl_scope_members` with `member_type="events"` and the relevant context (e.g. `"УправляемаяФорма"`, `"ПолеФормы"`, `"ТаблицаФормы"`, `"КнопкаФормы"`).
- `inspect_form_layout` on a similar existing form — every wired-up event is listed under each element with its handler name.
- `docinfo` / `docsearch` against the platform documentation for the specific form-item type.
- `search_forms` to locate canonical examples that already use the event you need.

## Reserved Names

In 1C form modules, local variables **must not** be named after standard form-element properties:

- `ПараметрыВыбора` (ChoiceParameters)
- `СвязиПараметровВыбора` (ChoiceParameterLinks)
- `СписокВыбора` (ChoiceList)
- `ПараметрыОтбора` (Filter)
- `ОтборСтрок` (RowFilter)

> The list is based on practical experience and may be incomplete. When a name conflict is suspected — verify in Designer.

**Why.** In `&НаСервере` context of a form module the platform may interpret `ПараметрыВыбора = ...` as an attempt to set a form-element property, not to assign a local variable. If the value type does not match the expected one (`ФиксированныйМассив(ПараметрВыбора)`) — runtime error "Несоответствие типов" ("type mismatch").

**How to name.** Use concrete, contextual names:

```bsl
// Bad:
ПараметрыВыбора = Новый Массив;

// Good:
ПараметрыВыбораСтатьи = Новый Массив;
ПараметрыВыбораНоменклатуры = Новый Массив;
```

## Form Data

- Use `ДанныеФормыВЗначение()` / `ЗначениеВДанныеФормы()` to convert between form data and actual objects.
- The form methods `РеквизитФормыВЗначение()` / `ЗначениеВРеквизитФормы()` need the form context on the server: call them only from `&НаСервере` procedures — never from `&НаКлиенте`, `&НаСервереБезКонтекста` or `&НаКлиентеНаСервереБезКонтекста`. `form-validate` rejects such a call (check 29). Reading `Объект.<Имя>` / `Запись.<Имя>` as form data is fine in client and server procedures alike.
- **Never pass an object to `ЗначениеЗаполнено()`** — the result of `РеквизитФормыВЗначение("Объект")`, a `СправочникОбъект` / `ДокументОбъект`, a record set. The platform raises «Проверка мутабельных значений на заполненность не поддерживается» at run time (the call compiles). Check what you actually mean: the reference (`ЗначениеЗаполнено(Объект.Ссылка)`), a specific attribute, or `ЭтоНовый()`.
- Bind object fields through the main attribute — `Объект.<Имя>` (`Запись.<Имя>` in a register record form) — and never add a form attribute with the same name as an object field: the value stays in the form and never reaches the object, and in a record form a flat copy costs the standard write commands (details — `forms-add.md → Main attribute and standard commands`).
- Remember that form attributes are not the same as object attributes — they are form-specific representations.
- Always check methods, functions, procedures, attributes, and elements for availability in the context of the directive when using directives from the directives table (`&НаКлиенте`, `&НаСервере`, `&НаСервереБезКонтекста`, `&НаКлиентеНаСервереБезКонтекста`)

## Module Structure

The region template for form modules — `module-structure.md → Form Module`; its regions are mandatory even when empty.
