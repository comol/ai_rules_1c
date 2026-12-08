---
description: Assemble the final 1C analyst package in deliverables/ as DOCX, self-contained HTML with inline SVG or a Confluence draft.
argumentHint: "<case-id or path to .md> [docx|html|confluence|all]"
---

# /export-doc

Load skill `1c-analyst-export` and assemble the delivery package in `deliverables/<case>/`. Documents stay in Russian; reply in Russian.

## Steps

1. Check that the source files (`tz.md`, `manual.md`, `acceptance.md`, diagrams) have been edited with `/humanize` and contain no unconfirmed metadata names in the «Факты» section.
2. For `docx` (or `all`), convert Markdown to `.docx` with `md-to-docx` (or `OfficeCLI` with `OFFICECLI_SKIP_UPDATE=1`) and check the `.docx` integrity.
3. For `html` (or `all`), make sure the `diagram-design` diagrams are embedded in a self-contained HTML with valid inline SVG and no external CDN links.
4. For `confluence`, save `deliverables/<case>/confluence-draft.md`, show a preview of the title, space and diff and **wait for the user's explicit confirmation** before any write through the Atlassian MCP (in DSH, `dsh-plugin-atlassian`; in other tools, the connection from `/install-atlassian-mcp`).
5. List the finished files in `deliverables/<case>/`, their sizes and the check status.
