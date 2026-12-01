---
description: Entry point for 1C form work — routes managed-form companions (Form.xml, Form.Module.bsl, events, async) and ordinary forms (form-ordinary). Load first for any form task.
alwaysApply: false
category: forms
---

# Managed Forms — Entry Point

This file is the **router** for managed-form work. Load it first, then load only the companion rules selected by the table below — companion files are not auto-attached by file pattern.

> **Execution gate.** Companion rules define *what* a correct form looks like; the *mutation* of `Form.xml` / layouts itself goes through the **`1c-metadata-manage`** skill (`content/skills/1c-metadata-manage/docs/form-manage.md`, form-compile DSL) or the `1c-metadata-manager` subagent — hard gate per `AGENTS.md → Skills and Subagents`, exceptions only per the skill's `SKILL.md → Hard rule`. Editing `Form.Module.bsl` logic is regular BSL work and is not covered by this gate. The form tools also append empty handler stubs to `Form.Module.bsl` for every handler they bind (no switch) — expect the module to change and see `form-module.md → Adding Form Event Handlers`.

## Routing

| Task | Load |
|---|---|
| Design a managed form layout or prepare its requirements mockup | `content/rules/forms-add.md → Interface mode and mockups` and `standards(name="form-patterns")` |
| Arrange or review visible groups, field order, captions and table widths | `content/skills/1c-form-design/SKILL.md` |
| Create or structurally modify `Form.xml` | `forms-add.md` (`metadata-xml-workarounds.md` only for a hand edit under a skill exception) |
| Programmatic modification of typical forms (element placement, fill checking, form commands) | `forms-add.md → Form-Presentation Rules` |
| Add or rename form event handlers | `form-module.md → Adding Form Event Handlers` |
| Edit `Form.Module.bsl` logic | `form-module.md` |
| Server-side form-module code (reserved names `ПараметрыВыбора`, `СвязиПараметровВыбора`, `СписокВыбора`, `ПараметрыОтбора`, `ОтборСтрок`) | `form-module.md → Reserved Names` |
| Set up module regions in a new form module | `module-structure.md → Form Module` (mandatory regions) |
| Client-server architecture (directives, round trips) | `standards(name="dev-standards-architecture") §3 → "Client-Server Interaction"`, `standards(name="anti-patterns") → "Excessive Client-Server Calls"`, `standards(name="anti-patterns") → "Using &НаСервере Instead of &НаСервереБезКонтекста"` |
| Client-side async code (`Асинх` / `Ждать`) | `standards(name="async-methods")` |
| Working on an adopted form of an extension | `standards(name="extension-patterns")`, `standards(name="dev-standards-architecture") §2` |
| **Ordinary form (обычная форма)** — `Ext/Form.bin` (or `form.frm` beside it) and no `Form.xml` | `content/skills/form-ordinary/SKILL.md` — managed-form XML rules on this page do not apply (`form-module.md` still applies to its BSL module) |

> **Ordinary forms are a different document, not a variant of this one.** A 1C form is either managed (`Forms/<Имя>/Ext/Form.xml`, declarative, `DataPath` bindings) or ordinary (`Forms/<Имя>/Ext/Form.bin`, a binary container holding the layout and the form module). The sidecar `Forms/<Имя>.xml` says which, via `<FormType>`. Everything on this page — `forms-add.md`, `standards(name="form-patterns")`, the `1c-metadata-manage` gate — is about the managed document. For an ordinary form the layout is a brace file inside a binary container: read, edit, generate and render it with the `form-ordinary` skill, and never hand-edit `Form.bin`. Its form module is regular BSL and `form-module.md` still applies to the code you put in it.

Each companion file is self-contained — load only the ones that match the task. Do not preload the whole set "to be safe".
