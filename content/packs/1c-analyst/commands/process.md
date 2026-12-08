---
description: Describe a 1C process as-is/to-be, link steps to roles and metadata objects, draw a Mermaid diagram and, if needed, HTML+SVG via diagram-design.
argumentHint: "<process name or case-id> [mermaid|html|both]"
---

# /process

Load skill `1c-analyst-process` and write the business process description linked to the 1C configuration. Write the document and the reply in Russian.

## Steps

1. Read the case's `elicitation.md` (if any) and clarify the process boundaries.
2. Check the affected objects, registers, roles and forms of 1C read-only via MCP (the graph metadata server `1c-graph-metadata-mcp`, GraphMetadataSearch) or the local XML/EDT export tree.
3. Save `specs/<case>/process.md` with the process passport, the as-is / to-be comparison, the matrix of roles and 1C objects, a Mermaid diagram (with a text sidecar) and the «Факты / Предположения / Открытые вопросы» block.
4. If the user asked for a presentation diagram (`html` or `both`), also load skill `diagram-design` and build a self-contained `deliverables/<case>/<case>-process.html` with inline SVG and no external CDN.
5. In the reply, briefly describe the key to-be changes, list the verified and unconfirmed 1C objects and give the paths of the created files.
