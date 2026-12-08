---
description: Prepare a 1C TZ, partial TZ or PRD with mandatory checks of real metadata, rights and DCS, solution options and no BSL code.
argumentHint: "<case-id or topic> [chtz|tz|prd]"
---

# /tz

Load skill `1c-analyst-tz` and prepare the 1C specification from the reference template `templates/tz-1c.md` in that skill's directory. Write the document and the reply in Russian.

## Steps

1. Read the case's `elicitation.md` and `process.md` (if present) and confirm the document type («ЧТЗ», «ТЗ» or «PRD»).
2. Run the mandatory 1C metadata reconciliation checklist through `GraphMetadataSearch` (`get_object_dossier`, `get_access_rights`, `get_register_writers`, `get_report_dcs_lineage`, `get_form_structure`) or the local XML/EDT tree.
3. Prepare 2–3 solution options with pros, cons and impact on typical-configuration updates.
4. Save the document to `specs/<case>/tz.md` without BSL code fragments, with a clear split «Факты / Предположения / Открытые вопросы».
5. In the reply show the list of checked 1C objects, the recommended solution option and the blocking open questions, and offer to run the file through `/humanize --genre spec`.
