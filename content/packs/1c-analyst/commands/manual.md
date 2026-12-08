---
description: Write a 1C user manual or work procedure in terms of visible form captions, buttons and access roles.
argumentHint: "<case-id or operation name> [user|admin]"
---

# /manual

Load skill `1c-analyst-manual` and prepare a user manual from the template `templates/manual-1c.md` in that skill's directory.

## Steps

1. Read `specs/<case>/tz.md` and `process.md` (if present) and confirm the reader's role (user or administrator).
2. Check the real captions of forms, fields, buttons, subsystems and access roles through `GraphMetadataSearch` (`get_form_structure`, `get_access_rights`, `get_object_dossier`) or the local XML/EDT tree.
3. Save the manual to `specs/<case>/manual.md` in plain Russian, in the terms of the 1C screen, without BSL code.
4. In the reply (in Russian) give the file path, which forms and roles are confirmed by the configuration and which places should be completed with screenshots, and offer to run the text through `/humanize --genre doc`.
