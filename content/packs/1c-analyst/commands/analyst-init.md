---
description: Create the 1C analyst project layout (CASES.md, raw/, wiki/, adr/, specs/, deliverables/) without overwriting existing files.
argumentHint: "[target folder]"
---

# /analyst-init

First step of the analyst pipeline: create the project folder layout (`CASES.md`, `raw/`, `wiki/`, `adr/`, `specs/`, `deliverables/`) without overwriting existing files. In DSH (preset «1С Аналитик»), the same layout is available from the project wizard; in other tools, use this command. Reply in Russian.

## Steps

1. Determine the target folder: the command argument, otherwise the project root. Create the target folder if it does not exist.
2. Find the source: the `assets/project-template/` folder of the installed skill `1c-analyst-interview` in the active tool's skills folder. If the skill is not installed, stop and suggest installing the pack (`/install-packs` or `install.ps1 packs add -Packs 1c-analyst`).
3. Copy the template tree into the target folder, file by file, preserving relative paths: `CASES.md`, `raw/README.md`, `wiki/index.md`, `wiki/log.md`, `adr/000-template.md`, `specs/README.md`, `deliverables/README.md`.
   - Create only missing folders and files; copy file contents unchanged (UTF-8 without BOM).
   - Never overwrite, merge into, rename or delete an existing file or folder. If the path exists, skip it; if it is occupied by an item of the wrong kind (a file where a folder is expected or the reverse), skip it and report a conflict.
   - In a newly created `wiki/log.md`, set the date of the `Init` row to today's date. Leave all other content as copied.
4. Repeated runs are safe: a complete layout produces only skipped items.
5. In the reply, list the created and the skipped paths (with conflicts, if any) and suggest the next step: put source material into `raw/<case>/` and run `/interview`.
