---
name: 1c-analyst-export
description: "Assembles the final 1C analyst package in deliverables/: DOCX via md-to-docx or OfficeCLI, self-contained HTML+SVG and a Confluence draft published only after confirmation."
license: MIT
---

# 1c-analyst-export — final 1C analyst delivery package

Collect the verified and edited case artifacts into ready packages in `deliverables/<case>/`: for the customer (`.docx`, a self-contained `.html` with inline SVG) and for the team (Markdown specification, acceptance checklist, Confluence draft). Documents stay in Russian; write your replies in Russian.

## Preconditions before export

Check three points before assembling the package:

1. The 1C objects, attributes, forms and roles mentioned are verified against the export/MCP, and unverified assumptions are moved to the «Предположения» section.
2. The document text has passed `/humanize` (`--genre spec` for ТЗ/ЧТЗ, `--genre doc` for user instructions) with no `error`-level findings.
3. The files contain no accidental secrets, passwords, tokens or unnecessary customer personal data (in DSH (preset «1С Аналитик»), `/pii` is enabled when needed; in other tools, anonymize the source before export).

## Output formats

### 1. Word (`.docx`)

- **Main method:** skill `md-to-docx`, where `<skill-dir>` is that skill's directory:
  ```powershell
  node "<skill-dir>/scripts/md_to_docx.js" "specs/<case>/tz.md" "deliverables/<case>/<case>-tz.docx" --title "<Заголовок>"
  ```
  Before the first run, if the `md-to-docx` folder has no `node_modules`, install the dependencies with `npm ci --prefix "<skill-dir>"`.
- **Alternative (editing an existing corporate `.docx` or `.xlsx` template):** `OfficeCLI` (installed by `/install-officecli`; in DSH, also via «Настройки → Документы Office»).
  **Mandatory:** on every `officecli` run, set the environment variable `OFFICECLI_SKIP_UPDATE=1` for the duration of the call to disable background auto-updates.
- **Result check:** make sure the resulting `.docx` exists, is not empty (> 5 KB) and opens correctly as a ZIP archive containing `word/document.xml`.

### 2. Self-contained HTML with inline SVG (`diagram-design`)

- If the case has a presentation diagram from `diagram-design` (`deliverables/<case>/<case>-process.html`), check that:
  - the file contains an inline `<svg>` with valid XML and a correct `viewBox`;
  - there are no external CDN links (`https://cdn...`, `fonts.googleapis.com`, external `<script src="http...">` or `<link href="http...">`);
  - the file opens locally in a browser without an internet connection.
- When needed, assemble a single HTML case overview with a table of contents, the specification text and the inline SVG diagram in `deliverables/<case>/<case>-package.html`.

### 3. Publishing a Confluence draft

- Use a connected Atlassian MCP: in DSH, the `dsh-plugin-atlassian` plugin (based on `sooperset/mcp-atlassian`); in other tools, an mcp-atlassian connection installed with `/install-atlassian-mcp`. Proceed only if it is connected and the user asked for a Confluence upload:
  1. First save a local draft to `deliverables/<case>/confluence-draft.md`.
  2. Show the user a **preview**: target space (`space`), parent page, exact title and a short diff (new page or update of an existing one).
  3. **Hard confirmation rule:** do not call Confluence write tools until the user gives an explicit «да» / confirmation in the chat. Without confirmation, stop at the saved file `deliverables/<case>/confluence-draft.md`.

## Separating the delivery packages

Split by audience:

- **Customer package (`deliverables/<case>/`):** `<case>-tz.docx`, `<case>-process.html` (inline SVG), `<case>-manual.docx` — plain language without technical jargon.
- **Development team package:** links to `specs/<case>/tz.md`, `specs/<case>/acceptance.md` and the `adr/` cards; if the user explicitly enabled OpenSpec for the project (in DSH, in the project settings), prepare a structured task statement without generating BSL code.

Pattern adapted from Romandredan/1c-analyst-workplace (MIT); see the pack `NOTICE.md`.

## Final report

In the reply, list:

- paths and sizes of all files created in `deliverables/<case>/`;
- the check results (`.docx` validity, HTML/SVG self-containment, the `humanizer-ru` run);
- the Confluence status (draft only, or confirmed publication with a link).
