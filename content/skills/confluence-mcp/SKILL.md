---
name: confluence-mcp
description: "Uses confluence / user-confluence MCP (read-only mcp-atlassian wrapper): Confluence Server/DC pages, CQL, children, comments, labels. Load before a Confluence call; not Jira writes or 1C."
---

# confluence-mcp

Namespace: `confluence` / `user-confluence` (BB/ACP may expose `confluence`). Stdio wrapper `%LOCALAPPDATA%\confluence-mcp\confluence-mcp.ps1` → `mcp-atlassian`. Hub: `content/rules/atlassian-mcp.md`. Запасной путь — навык `atlassian-rest-fallback`.

Load this skill once per session before the first Confluence call. Schema: `GetDynamicTools` `{ "namespace": "user-confluence", "toolName": "<one tool>" }` then `CallDynamicTool`. Never dump the whole namespace.

**PAT:** never in chat / git / `mcp.json`. DPAPI `creds.dat` only. Install/rotate: [reference.md](reference.md).

Wrapper **`READ_ONLY_MODE=true`**. There are no create/update/delete page tools. URL lives in `creds.dat` (`CONFLUENCE_URL`); do not hardcode a host.

## Task → tool

| Need | Tool | Notes |
|---|---|---|
| Find pages | `confluence_search` | Plain text or CQL. `limit` 1–50, default 10 |
| One page | `confluence_get_page` | `page_id` (id, full URL, or tiny link) **or** `title` + `space_key` |
| Child pages | `confluence_get_page_children` | `parent_id` |
| Comments | `confluence_get_comments` | `page_id` |
| Labels | `confluence_get_labels` | `page_id` |

`confluence_get_page`: keep `convert_to_markdown=true` (default). Raw HTML only if macros matter — it is expensive. Summarize; do not paste whole pages into the user reply unless asked.

CQL examples live in the tool schema — inspect `confluence_search` before a complex query. Personal space keys starting with `~` must be quoted.

## Failures

- Namespace missing / not `ready` → user `mcp.json` `confluence` stdio wrapper; **MCP: Restart**.
- 401/403 → **сначала маршрут**, потом токен. `403` с `text/html` и «ограничен по IP-адресу» — блокировка адреса прокси, PAT менять не нужно (проверено 28.10.2026: через `HTTPS_PROXY` 403, напрямую 200 тем же PAT). Сверять два маршрута по навыку `atlassian-rest-fallback`; JSON-ошибка Confluence — уже про PAT или права. Ротация — в терминале пользователя ([reference.md](reference.md)). Не просить токен в чате.
- Нужны байты вложения или аргумента в инструменте нет → прямой REST по навыку `atlassian-rest-fallback`, тот же PAT, без прокси.
- `needsAuth` → `mcp_auth` on this namespace only.
- Empty search → fix CQL / space key; do not retry the same query.

Reply in **Russian**. Cite page titles, ids, and URLs; do not paste PAT or `creds.dat`.
