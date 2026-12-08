---
name: 1c-analyst-process
description: "Describes 1C business processes as-is and to-be with a roles-and-metadata matrix, Mermaid diagrams and editorial HTML/SVG via diagram-design. Use before writing a 1C specification."
license: MIT
---

# 1c-analyst-process — as-is / to-be process modelling and 1C diagrams

Describe the company's business process and how it is reflected in the 1C configuration, record roles, documents, registers and bottlenecks, and build readable diagrams in the format the task needs. Write the document and your replies in Russian; keep 1C object names untranslated.

## When to use

- The current process (`as-is`) and the target process (`to-be`) must be recorded before writing the specification.
- The customer needs to see role lanes (Swimlane), a document life cycle, a data flow or an integration with external systems.
- You need to reconcile which real 1C objects take part in each process step.

## Procedure

1. **Collect the source context.** Read `elicitation.md` (if `/interview` has already run) or the user's process description.
2. **Reconcile 1C objects (read-only).**
   - With the graph metadata server `1c-graph-metadata-mcp` (GraphMetadataSearch), routed through skill `mcp-1c-tools`, check the catalogs, documents, registers, roles and reports mentioned via `get_object_dossier`, `get_register_writers`, `get_access_rights`, `get_event_subscriptions`.
   - Without Docker: in DSH, use the built-in read-only metadata tree (`onec_metadata_tree`, `onec_metadata_open`, `onec_meta_preview`); in other tools, read the XML/EDT export in the project folder directly.
   - For every object in the process table give a status: `Проверено` (with the exact system name) or `Предположение` (the export is not connected or the object is new).
3. **Describe `as-is` and `to-be`.**
   - Record the trigger, input, output, participant roles, manual operations, control points and bottlenecks of the current process.
   - In the difference table, show exactly what changes in `to-be` and which pain it removes.
4. **Choose the diagram format for the task:**
   - **Mermaid (`mermaid-diagrams`)** — the default inside a Markdown document (`specs/<case>/process.md`) for fast joint editing in Git and Confluence. Always add a text ASCII/Unicode sidecar below the `mermaid` block and use `graph LR` / `graph TB` with quotes around Russian labels.
   - **Editorial HTML+SVG (`diagram-design`)** — when the diagram is shown to the customer, embedded in a presentation or included in the delivery package (`deliverables/<case>/<case>-process.html`). Suitable types for 1C: `Swimlane` (roles and hand-offs), `Process` (stages with inputs/outputs), `Flowchart` (branches and checks), `Sequence` (integrations and exchanges), `ER` / `Data flow` (links between catalogs, documents and registers), `Architecture delta` (as-is vs to-be comparison).
   - Make sure the HTML file is self-contained: inline `<svg>`, no external CDN links, all labels readable and not overlapping.
5. **Separate the reliability layers.** End the document with the blocks «Факты», «Предположения» and «Открытые вопросы».
6. **Update the project memory.** If the project keeps a `wiki/` folder, add a link to the diagram in `wiki/index.md` and a row in `wiki/log.md`.

## Structure of `specs/<case>/process.md`

```markdown
# Описание процесса: <название>

- **Кейс:** `<case>`
- **Статус конфигурации 1С:** проверено по `<имя конфигурации / выгрузки>` или без подключения выгрузки

## 1. Паспорт процесса

| Параметр | Значение |
|---|---|
| Владелец процесса | ... |
| Триггер запуска | ... |
| Входные данные | ... |
| Конечный результат (артефакт / статус в 1С) | ... |
| Периодичность и объём | ... |

## 2. Текущий процесс (as-is) и узкие места

## 3. Целевой процесс (to-be) и ключевые изменения

| Этап | Как сейчас (as-is) | Как должно быть (to-be) | Эффект / снимаемая боль |
|---|---|---|---|

## 4. Матрица шагов, ролей и объектов 1С

| Шаг | Роль / подразделение | Действие | Объект 1С (документ / регистр / обработка / отчёт) | Права / роль 1С | Статус проверки |
|---|---|---|---|---|---|

## 5. Схема процесса (Mermaid + текстовый сайдкар)

## 6. Презентационная схема (HTML + SVG)

Ссылка на самодостаточный файл `deliverables/<case>/<case>-process.html` (если запрошен или собирается пакет заказчику).

## 7. Факты, предположения и открытые вопросы
```

## Boundaries

- Do not generate BSL code and do not modify 1C configuration files.
- Do not draw diagrams for the sake of it: if a list of roles or attributes is clearer as a table, use a table.
