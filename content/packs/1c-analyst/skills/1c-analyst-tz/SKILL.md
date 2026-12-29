---
name: 1c-analyst-tz
description: "Drafts a 1C TZ, partial TZ or PRD after checking real metadata, rights and DCS, with 2-3 solution options and no BSL code. Use when a case needs a requirements specification."
license: MIT
---

# 1c-analyst-tz — ЧТЗ, ТЗ and PRD for 1C

Helps a systems analyst prepare a technical specification («ТЗ»), a partial technical specification («ЧТЗ») or a product requirements document («PRD») for 1C:Enterprise 8, grounded in the actual configuration metadata. Write the document and the replies in Russian.

## Mandatory metadata reconciliation before writing the TZ

No configuration object, attribute, tabular part, register, role, form or DCS schema enters the «Факты» and «Затронутые объекты» sections without a check:

1. **Choose the source of truth:**
   - **Team mode (MCP `GraphMetadataSearch`, server `1c-graph-metadata-mcp`):** call `list_graph_projects`, record the `project_id` and pass it explicitly on every call. Exact argument names: skill `mcp-1c-tools`.
   - **Mode without Docker (no MCP servers):** in DSH (preset «1С Аналитик») use the built-in read-only tools `onec_metadata_tree`, `onec_metadata_open`, `onec_meta_preview` together with the XML/EDT export files; in other tools read the XML/EDT export files in the project folder directly. Read only — never edit them.
2. **Check every affected object against this list:**
   - [ ] Existence of the object, its type, synonym, attributes and tabular parts (`get_object_dossier`, `search_metadata` or the XML/EDT tree).
   - [ ] Access rights, roles and RLS restrictions (`get_access_rights` or the `Rights.xml` files).
   - [ ] Recorders and movements of the affected registers (`get_register_writers`).
   - [ ] Dependent reports and data composition (DCS) schemas (`get_report_dcs_lineage`).
   - [ ] Items, attributes and commands of managed forms (`search_forms`, `get_form_structure`).
   - [ ] Event subscriptions, predefined items, impact graph and extension layer (`get_event_subscriptions`, `find_predefined_values`, `affected_subgraph`, `compare_base_and_extension`).
3. **If the export is not connected or an object is not found:** write explicitly «Конфигурация не подключена» or «Объект отсутствует в выгрузке» and move the assumption to «Предположения» and «Открытые вопросы». Never invent names of objects, attributes or roles.
4. **Metadata block consistency check (designed objects and relations):** before finalizing Section 4, verify the designed metadata block as a whole:
   - [ ] **Unique names:** no duplicate object names and no duplicate attributes, tabular sections, dimensions or resources inside any object.
   - [ ] **Status vs real export:** objects marked `Новый` do not already exist in the verified export; `Изменяется`, `Переименован из <Имя>` and `Удаляется` resolve to real objects in the export (otherwise move to «Предположения» / «Открытые вопросы»).
   - [ ] **Graph integrity:** every referenced type (`СправочникСсылка.*`, `ОпределяемыйТип.*`), document `RegisterRecords` target register and report data source exists either in the verified export or as a `Новый` object in the block.
   - [ ] **Register movements & resources:** every accumulation register resource has a numeric type (`Число` or a numeric `ОпределяемыйТип` with length/precision); every planned document movement names a non-empty source field or business rule (no BSL) for `Период` and every written dimension, resource and attribute matching the target register's members.

## Workflow

1. Read the case inputs: `elicitation.md`, `process.md`, existing `adr/` records and the tracker ticket (if any).
2. Choose the document format by the scale of the task:
   - **ЧТЗ** — a local change, a DCS report, a print form, a filling rule, an extension.
   - **ТЗ** — a new document, a subsystem, an exchange, a change of the business process and rights.
   - **PRD** — a product initiative with business metrics and MoSCoW priorities.
3. Run the mandatory 1C metadata reconciliation checklist (above) and record the check status of every object.
4. Propose **2–3 solution options** (for example: configure standard functionality / change in a configuration extension / modify typical objects or add a new subsystem) with an honest table of pros, cons, impact on typical-configuration updates and a recommendation.
5. Describe functional requirements with MoSCoW priorities (`Must` / `Should` / `Could` / `Won't`), business rules on concrete data examples, form requirements (captions the user sees and the layout, no BSL), rights/RLS, DCS reports and constraints.
6. Fill the reference structure from `templates/tz-1c.md` in this skill's directory and save the document to `specs/<case>/tz.md` (or the path the user names). Order the Section 4 object table from shared types and master data to documents, registers and reports/processors, and mark each object's lifecycle status (`Существует`, `Новый`, `Изменяется`, `Переименован из …`, `Удаляется`). Section and column names follow the template; where this skill names them differently, the template wins.
7. Keep «Факты», «Предположения» and «Открытые вопросы» as separate sections.
8. Recommend running the draft through `/humanize --genre spec` and, if needed, recording the chosen option in `adr/NNN-<slug>.md`.

## Hard bans

- Never generate BSL code or 1C query texts, and never change configuration sources (`.bsl`, `.mdo`, export XML).
- Do not add invented implementation estimates in days/hours or formal headers with fictitious approver names.
- Do not propose changing typical configuration objects without justifying why an extension or a standard setting does not fit.
- Tie functional verification to the manual acceptance checklist (`/acceptance`), never to automated test scenarios or test frameworks.
