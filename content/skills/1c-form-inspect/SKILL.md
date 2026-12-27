---
name: 1c-form-inspect
description: "Read 1C forms (trees, bindings, commands, handlers, XSD/format specs) via code/graph/docs MCP before form changes; mutations use 1c-metadata-manage."
argument-hint: "<Kind.Name> [form name]"
allowed-tools: mcp__1c-code-metadata-mcp__search_forms, mcp__1c-code-metadata-mcp__inspect_form_layout, mcp__1c-code-metadata-mcp__get_form_artifact, mcp__1c-code-metadata-mcp__get_xsd_schema, mcp__1c-graph-metadata-mcp__get_form_structure, mcp__1c-graph-metadata-mcp__find_form_links, mcp__1C-docs-mcp__formatspec
---

# 1c-form-inspect — read forms before touching them

Read-only. Creating or editing `Form.xml` is the `1c-metadata-manage` skill (`docs/form-manage.md`, form-compile DSL); design rules — `content/rules/forms.md`. Hand-writing a form while the skill is available is a defect.

## Tools and exact arguments

| Need | Call | Arguments |
|---|---|---|
| Similar existing forms as examples | `search_forms` (code) | `query`, `limit=10` |
| Element tree, bindings, commands, handlers | `inspect_form_layout` (code) | `object_name`, `form_name=""` (empty = default form) |
| Form artifact with provenance | `get_form_artifact` (code) | `object_name`, `form_name` or `artifact_id`, `include_ranges=true` |
| Graph view of a form | `get_form_structure` / `find_form_links` (graph) | Required `form_name`, optional `object_name`, `form_kind="any"` (`managed` / `ordinary` / `any`); explicit resolved `project_id` |
| Why an item is hidden, disabled or read-only | `get_form_structure` (graph) | `form_name`, `object_name`, `element="<item>"` — one item per reason: `property`, `functional_option`, `conditional_appearance`, `code` |
| XML rules of the target | `get_xsd_schema` (code) | `object_type` = the file's kind: `Форма` for `Form.xml`, the object's type for its descriptor, `СКД` / `Макет` for a template (English aliases accepted) |
| On-disk format specification | `formatspec` (docs) | `name="1c-form-spec"` or `query="реквизиты формы"` |

Graph form tools use names, not `form_ref`. Keep the returned base `project_id` bound to the current roots and verify the relevant layer (`content/rules/multi-contour-search.md`). `find_form_links` resolves event/command handlers in that form's own module; an identically named routine elsewhere is not the handler.

## Calls

```json
{"tool": "search_forms", "args": {"query": "ФормаДокумента Реализация", "limit": 10}}
{"tool": "inspect_form_layout", "args": {"object_name": "Документ.РеализацияТоваровУслуг", "form_name": "ФормаДокумента"}}
{"tool": "get_form_structure", "args": {"project_id": "<resolved-project-id>", "object_name": "Документ.РеализацияТоваровУслуг", "form_name": "ФормаДокумента", "form_kind": "managed"}}
{"tool": "get_xsd_schema", "args": {"object_type": "Форма"}}
{"tool": "formatspec", "args": {"name": "1c-form-spec"}}
```

## Managed form module checks

- Compare each element reference with the form tree and the code path that reaches it. A literal name in `Элементы.Добавить` or `Элементы.Вставить` accounts only for that element after creation. Adding `Сумма` leaves `Сума` unexplained. Trace computed names separately.
- A successful `Элементы.Найти` check covers the tested name only on paths where success is known. Check the other branch and any later access independently.
- For `ОписаниеОповещения` with a literal handler name and the current form as receiver, verify that the form module declares that handler with `Экспорт`. For another receiver inspect its module. Report unresolved names or receivers separately from missing handlers.

## Ordinary forms

`Forms/<Имя>/Ext/Form.bin` is a binary container: none of the XML routes see it. Read it with the `form-ordinary` skill — `decode` (layout by its format map), `brief` (what the user sees and what the module changes), `render` — and change it there too, not through `1c-metadata-manage` (`content/skills/form-ordinary/SKILL.md`). Never edit `Form.bin` directly.

## After the change

`verify_xml(xml_content, object_type="Форма")` plus the skill's `form-validate`; `syntaxcheck_file` on the regenerated form module — `1c-validate`. Typed answers map to actions by code — `content/rules/mcp-policy.md → C. Server answers → actions`.

Details: `content/skills/mcp-1c-tools/docs/1c-code-metadata-mcp.md → Forms`, `content/skills/mcp-1c-tools/docs/1c-graph-metadata-mcp.md → Forms`.
