---
description: "Jira/Confluence MCP."
alwaysApply: false
category: tooling
---

# Atlassian MCP — Jira and Confluence

Not a 1C tool. Use the MCP servers exposed in the session: `jira` / `user-jira` and `confluence` / `user-confluence` (the wrapper may be `mcp-atlassian`, including the 1bitai DPAPI wrapper `%LOCALAPPDATA%\jira-mcp\jira-mcp.ps1` / `confluence-mcp.ps1`). Load `content/skills/jira-mcp/SKILL.md` or `content/skills/confluence-mcp/SKILL.md` once per session before the first call. For missing MCP arguments or direct REST use `content/skills/atlassian-rest-fallback/SKILL.md`.

## Token safety (hard)

Never paste a Jira/Confluence token into chat, git, `.env` tracked by the project, or `mcp.json` `env`. Store it only in the wrapper's DPAPI `creds.dat` (same Windows user and machine, `%LOCALAPPDATA%\jira-mcp\creds.dat` / `confluence-mcp\creds.dat`) or in a private env file outside the repository when the client uses `mcp-atlassian` directly. `mcp.json` points at the wrapper `.ps1` / `mcp-atlassian` command only. Do not use `-ExecutionPolicy Bypass` for setup (KES); after a token change restart MCP. Never print token values, lengths or `creds.dat`.

## Read / write mode

- Confluence wrapper is **read-only**. Do not create, update or comment pages without a separate explicitly requested non-read-only setup.
- Jira may mutate; create/update/comment/transition **only when the user explicitly asked**. Do not invent issues or comments. Installation/verification must perform only bounded read calls (`jira_search` narrow JQL, `confluence_search` narrow CQL).

## Bounded calls

Discover one dynamic tool schema at a time (`GetDynamicTools` with one `toolName`) when the client uses dynamic namespaces; never dump the whole namespace. Keep `limit` small (<= 20 unless the user asked for more); do not paste issue/page bodies into the answer unless the user needs the text. A 403 HTML page «ограничен по IP-адресу» means a proxy route block, not a bad token: check the route through `atlassian-rest-fallback` before rotating a token.
