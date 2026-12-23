---
name: jira-mcp
description: "Uses jira / user-jira MCP (mcp-atlassian wrapper): Jira Server/DC issues, JQL, projects, boards, sprints and explicit writes. Load before a Jira call; not Confluence or 1C."
---

# jira-mcp

Namespace: `jira` / `user-jira` (BB/ACP may expose `jira`). Stdio wrapper `%LOCALAPPDATA%\jira-mcp\jira-mcp.ps1` → `mcp-atlassian`. Hub: `content/rules/atlassian-mcp.md`. Запасной путь — навык `atlassian-rest-fallback`.

Load this skill once per session before the first Jira call. Schema: `GetDynamicTools` `{ "namespace": "user-jira", "toolName": "<one tool>" }` then `CallDynamicTool`. Never dump the whole namespace.

**PAT:** never in chat / git / `mcp.json`. DPAPI `creds.dat` only. Install/rotate: [reference.md](reference.md).

This instance is **Jira Server/DC** (pagination = `start_at`, not Cloud `page_token`). URL lives in `creds.dat` (`JIRA_URL`); do not hardcode a host.

## Task → tool

| Need | Tool | Notes |
|---|---|---|
| All visible projects | `jira_get_all_projects` | Smoke-test after PAT change |
| One issue | `jira_get_issue` | `issue_key` like `PROJ-123` |
| List / filter | `jira_search` | JQL required. Default `limit` 10. Prefer named `fields`, not `*all` |
| Field names | `jira_search_fields` | Before writing custom fields |
| Project issues | `jira_get_project_issues` | When the project key is known |
| Transitions | `jira_get_transitions` | Before `jira_transition_issue` |
| Boards / sprints | `jira_get_agile_boards` → `jira_get_sprints_from_board` → `jira_get_sprint_issues` / `jira_get_board_issues` | |

## Mutations (explicit user request only)

Wrapper `READ_ONLY_MODE=false`. Still **do not** create/update/comment/transition/worklog/link unless the user asked.

| Need | Tool |
|---|---|
| New issue | `jira_create_issue` — confirm `project_key`, type, summary first |
| Edit fields / status | `jira_update_issue` / `jira_transition_issue` |
| Comment | `jira_add_comment` — Markdown body |
| Worklog | `jira_add_worklog` |
| Epic / issue link | `jira_link_to_epic` / `jira_create_issue_link` |

## Failures

- Namespace missing / not `ready` → user `mcp.json` `jira` stdio wrapper; **MCP: Restart**.
- 401/403 → **сначала маршрут**, потом токен: `403` HTML-страницей «ограничен по IP-адресу» — блокировка прокси, PAT менять не нужно. Сверять два маршрута по навыку `atlassian-rest-fallback`; JSON-ошибка Jira — уже про PAT или права. Ротация — в терминале пользователя ([reference.md](reference.md)). Не просить токен в чате.
- Нужного инструмента или аргумента нет (пагинация `start_at`, вложения, произвольное поле) → прямой REST по навыку `atlassian-rest-fallback`, тот же PAT, без прокси.
- `needsAuth` → `mcp_auth` on this namespace only.
- Empty search → fix JQL / project key; do not retry the same JQL.

Reply in **Russian**. Cite issue keys and URLs; do not paste PAT or `creds.dat`.
