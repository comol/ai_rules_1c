---
name: 1c-analyst-manual
description: "Writes 1C user manuals and work procedures using the real form captions, buttons and access roles of the configuration. Use when end users need step-by-step instructions."
license: MIT
---

# 1c-analyst-manual — 1C user manual and work procedure

Prepares a clear step-by-step manual for a 1C end user (accountant, HR officer, manager, economist) or a process procedure («регламент»), checking the names of sections, forms, fields and rights against the real configuration. Write the manual and the replies in plain Russian.

## Principles

1. **Interface language, not code.** The user sees «Провести и закрыть», «Подразделение», the «Зарплата» section — not `Объект.ПодразделениеОрганизации` and not a form handler name. Use the exact captions and synonyms from the form in the text; system names are allowed only in a separate technical note for the administrator.
2. **Reconcile with real forms and roles.** Before writing the steps, check:
   - via `GraphMetadataSearch`: `get_form_structure`, `get_object_dossier` (sections `forms`, `roles`, `structure`), `get_access_rights`, `search_forms`;
   - or via the local XML/EDT export tree: in DSH (preset «1С Аналитик») `onec_metadata_tree`, `onec_metadata_open`, `onec_meta_preview`; in any tool by reading `Form.xml` and `Rights.xml` (read only).
   If a form or synonym is not checked against the configuration, mark it in the section «Предположения и места для сверки со скриншотом».
3. **One action — one step.** Numbered steps, short sentences, a concrete example of filling the fields.
4. **Access rights check.** At the very start of the manual state which 1C role (and which program settings) the user needs to see the named section and buttons.

## Workflow

1. Read `specs/<case>/tz.md` and `specs/<case>/process.md` (if present) and determine the target audience (end user / manager / administrator).
2. Reconcile the visible captions of forms, attributes, commands, subsystems and roles with the 1C configuration.
3. Fill the reference structure `templates/manual-1c.md` in this skill's directory. Section and column names follow the template; where this skill names them differently, the template wins. It covers:
   - purpose of the operation and when it is performed;
   - preconditions: required 1C role, settings, source data;
   - step-by-step actions with exact navigation paths and button names;
   - table of fields to fill (`Поле на форме`, `Обязательность`, `Что указать`, `Пример`);
   - frequent errors and how to fix them (table «Симптом / Причина / Что сделать»);
   - a short block of frequently asked questions (FAQ);
   - verification checklist (which form and role names are confirmed by the export and which must be checked in the live infobase).
4. Save the file to `specs/<case>/manual.md` (or the path the user names).
5. Recommend removing bureaucratic style with `/humanize --genre doc` and, if needed, exporting to `.docx` / Confluence via `/export-doc`.

## Boundaries

- Do not include BSL code fragments and do not describe the internal implementation of modules in a user manual.
- Do not invent names of menu sections and buttons when the form is not checked.
