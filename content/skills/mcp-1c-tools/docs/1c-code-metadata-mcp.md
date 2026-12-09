# 1c-code-metadata-mcp — tool catalog

Metadata and BSL code search, module navigation, forms, XSD schemas, XML validation. Fallback for `1c-graph-metadata-mcp` when it is unavailable or its current index cannot supply the required data. Arguments and result fields are in the connected tool schema; this file holds only what it does not say.

> Load this file only if the `1c-code-metadata-mcp` server is actually available in the current session.

## Source layout

- Current deployments (images since 27.09.2026) index metadata and code directly from `CODE_PATH`. The default is `METADATA_SOURCE=xml`; `SOURCE_FORMAT=auto` detects a Designer XML export (`Configuration.xml`) or a 1C:EDT project. A separate `METADATA_PATH` report is legacy and required only with `METADATA_SOURCE=report`. Stable tags still use the older report-dependent contract.
- On a current deployment, do not tell the operator to create a text configuration report for a normal installation. Prefer one Designer XML export or EDT project. For EDT, force `SOURCE_FORMAT=edt` only when auto-detection evidence is missing. Always trust the connected tool schema and image channel over this default.
- With `INCREMENTAL_INDEXING=true`, ordinary source updates are SHA-256 incremental and publish a checked generation atomically. Do not recommend `reindex(force=true)` or `RESET_DATABASE=true` for every update; reserve a full reset for an explicit repair or format/fingerprint migration.

## Search fallback

Search tools take no `grep` argument; `search_layer: "grep"` is the server's own file-scan fallback, not a request to resend. A miss continues under `content/skills/1c-code-search/SKILL.md` and `content/rules/mcp-first-search.md`.

## Metadata search

Identify with `metadatasearch(names_only=true)`, then pass the **plural `full_path` this server returned** (`Документы.НачислениеЗарплаты`) as `get_metadata_details(object_name=…)`; a Graph-style singular `Документ.` can fall into a slower live-XML fallback.

### Reading large metadata objects

1. Skip the `metadatasearch(query=..., names_only=true, limit=5)` lookup when the canonical path is already known.
2. Project first, page second. Ask only for the section the task needs — `sections="tabular_parts"` for tabular-part columns, `tabular_part="Начисления"` for one part, `sections="attributes"` for the header — with explicit bounds (`max_items=200` fits one document's tabular parts; `max_chars=12000, max_items=40` under a small client limit). `detail_level="outline"` for names/types, `"full"` when synonyms/properties are requested; `include_provenance=true` only when a source range is the question.
3. For an exhaustive list follow `next_cursor` with the same object and projection to the end; an empty section on one page does not prove the section absent.
4. `data.tabular_parts` maps a part name to a **list of column records** (`name`, `type`, `synonym` in the full projection), not to an object with `attributes`. An empty `type` is a compound / defined type the index could not flatten — say so, do not guess. If the client still dumps the answer to a file, narrow the projection or bounds instead of writing a parser; otherwise read the JSON once in one bounded pass with UTF-8 handling for Cyrillic.
5. Preserve every requested field and its tabular-part association. Do not replace an exhaustive list with “same as X, except…” unless additions **and** removals were computed from complete lists.
6. Older builds lack `sections` / `tabular_part` and must be paged whole; on a schema rejection drop the parameter rather than paraphrasing it.
7. A Graph generation built without tabular-part columns warns `tabular_part_columns_not_indexed`; that routes here directly — one `get_metadata_details(..., sections="tabular_parts")` call, no further graph attempts.

## Code search & navigation

`get_method_call_hierarchy` reports a routine passed by name as an edge marked `via`: `ОписаниеОповещения`, `ПодключитьОбработчикОжидания`, and `ФоновыеЗадания.Выполнить` / `ДлительныеОперации.*` with a literal routine name. A name built at run time gives no edge, so empty `callers` never proves a routine unused.

## Help search

`helpsearch` reads the configuration's own HTML help (object purpose, functional descriptions), not platform API documentation.

## Compact API

A `compact_metadata` card with `members_total > 0` and `members` in `elided_fields` is incomplete even when `truncated=false` and `next_cursor=null`; page the members with `get_metadata_details`.

## Forms

`search_forms` finds an existing managed form to follow before generating one; `inspect_form_layout` gives its element tree. Neither sees an ordinary form.

## Ordinary forms — `Form.bin`

An ordinary form (обычная форма) of a Designer export is `Forms/<Имя>/Ext/Form.bin`, a 1C **binary container**, not XML: never edit it directly or read it as XML. The primary route is the `form-ordinary` skill (`content/skills/form-ordinary/SKILL.md`, no MCP needed); `unpack_ordinary_form` / `build_ordinary_form` (same contract on `1c-graph-metadata-mcp`) are its fallback for a lossless round trip. Read **`content/skills/v8unpack-cf/docs/ordinary-forms.md`** before the first call.

## XSD schemas & validation

`object_type` follows the file: a descriptor → its Designer type (any, Russian or English, or `Конфигурация`); `Ext/Form.xml` → `Форма`; a template → `СКД` / `Макет`; `Ext/Rights.xml` → `ПраваРоли`; `Ext/Predefined.xml` → `ПредопределенныеДанные`. The full list is in the `get_xsd_schema` description.

`verify_xml` answers `{status: "success", data: {status, errors, reason?, schema?, indexing_status?}}`; judge by `data.status`:

- `valid` — passed; `invalid` — XML defects in `errors`; `not_found` — unknown `object_type`.
- `error` **with `reason`** — the XML was **not checked**, neither a pass nor an XML defect: `xsd_pending` → retry once after `stats()` shows indexing done; `xsd_disabled`, `schema_not_generated` → no schema on this server; `external_object_not_supported` → an external data processor / report: check its forms with `object_type="Форма"`, the descriptor with `epf-validate`.
- `error` without `reason` — read `errors` (an XML parse error is a defect).

**Input.** `xml_content` with `object_type` checks any file. `xml_path` / `xsd_path` read only files under the server's `CODE_PATH` (the main configuration export); any other path — an extension XML from `EXTENSION_PATHS` (`/app/extensions`), a temporary file, another project — is rejected (`Expected a .xml file under CODE_PATH`, `Requested .xml file not found under CODE_PATH`). Send such a file as `xml_content` with `object_type`; for an extension the final check is loading it into the infobase or `cfe-validate`. Never copy a file into `CODE_PATH` to check it by path: it enters the scheduled reindex and can land in a commit of the export.

**Schema coverage** is a separate fact, independent of the input path: images since 26.11.2026 infer one schema per type from `CODE_PATH` and every extension the server indexes (`EXTENSION_PATHS`); older images — from `CODE_PATH` only. An `invalid` naming only extension elements (`ObjectBelonging`, `BaseForm`, `ExtendedConfigurationObject`) for an extension outside those schemas is a schema gap, not an XML defect: do not edit the XML; validate it with `cfe-validate`.

## Configuration artifacts

`register_external_result_link` takes only an immutable, hashed result; never invent mutable or unhashed links.

## Administration

`reindex(force=true)` builds a fresh generation while the published one keeps serving; progress is in `stats()`; `stats(explain=true)` adds `field_guide`, the meaning of every field — fetch it only when a field is unclear. `plugin_reload` covers call-scoped plugins only — a derived-state change needs a new generation.
