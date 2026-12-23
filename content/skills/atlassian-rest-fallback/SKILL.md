---
name: atlassian-rest-fallback
description: "REST fallback for Confluence and Jira when MCP lacks a tool or argument: same PAT, attachment bytes, pagination, 403 route vs token diagnosis. Only Jira and Confluence."
---

# atlassian-rest-fallback

Политика: `content/rules/atlassian-mcp.md`. Хабы: `content/rules/atlassian-mcp.md`, `content/skills/confluence-mcp/SKILL.md`, `content/skills/jira-mcp/SKILL.md`.

## 1. Сначала MCP

```
GetDynamicTools { "namespace": "user-confluence" | "user-jira", "toolName": "<one>" }
CallDynamicTool { namespace, toolName, arguments, mcpDetails }
```

- `needsAuth` → `mcp_auth` этого namespace, затем повторить.
- `error` / `loading` → идти в REST.
- Схему одного инструмента смотреть до вызова; целый namespace не выгружать.

## 2. Когда REST — правильный ответ

| Положение | Что делать |
|---|---|
| Инструмента в namespace нет | прямой REST |
| Нужны байты вложения (`.drawio`, PNG, документ) | REST: MCP отдаёт только текст |
| Нужного аргумента нет (страница, пагинация, `expand`) | REST; аргумент не подделывать |
| MCP отвечает ошибкой на валидный запрос | REST и сверить ответ |
| Нужна запись в Confluence | нельзя: MCP read-only, REST тоже не писать без явной просьбы |

Jira пишет только по явной просьбе пользователя — и через MCP, и через REST.

## 3. Учётные данные

`%LOCALAPPDATA%\confluence-mcp\creds.dat` и `jira-mcp\creds.dat`: `CONFLUENCE_URL` / `JIRA_URL` и PAT в DPAPI. Расшифровка — существующим кодом, а не новой копией скрипта:

```python
from kb_mcp.confluence import decrypt_pat, load_base_url
base, token = load_base_url(), decrypt_pat()   # тот же DPAPI-механизм, что у сборки
```

Секрет не печатать, в чат, git и лог не класть. `load_base_url()` без аргумента читает
`confluence-mcp\creds.dat`; для Jira путь передаётся явно.

## 4. Без прокси

Хосты `*.1solution.ru` — напрямую. Python подхватывает прокси из окружения, поэтому:

```python
import httpx
client = httpx.Client(transport=httpx.HTTPTransport())   # без proxy и без env
# либо httpx.Client(trust_env=False)
```

```python
import requests
session = requests.Session()
session.trust_env = False
```

PowerShell 5.1: `-NoProxy` нет — это PowerShell 6+. `Invoke-RestMethod` переменные
`HTTP_PROXY`/`HTTPS_PROXY` не читает, поэтому в 5.1 идёт напрямую; системный прокси снимают
`[System.Net.WebRequest]::DefaultWebProxy = $null`. Где смотреть:

```powershell
netsh winhttp show proxy
Get-ChildItem env: | Where-Object Name -match 'proxy'
```

## 5. 403: маршрут или токен

Один запрос дважды — напрямую и через прокси:

```python
def probe(base: str, token: str, path: str) -> None:
    for label, transport in (("direct", httpx.HTTPTransport()), ("proxy", None)):
        with httpx.Client(transport=transport, headers={"Authorization": f"Bearer {token}"}) as c:
            r = c.get(f"{base}{path}")
            print(label, r.status_code, r.headers.get("content-type"), r.text[:200])
```

- `text/html` + «Доступ запрещен» / «ограничен по IP-адресу» → блокировка адреса, **токен не менять**.
- `200` напрямую, `403` через прокси → виноват прокси; дальше работать напрямую.
- JSON с `message` → PAT, права, область токена.
- `401` → токен.

Подтверждено 28.10.2026: `confluence.1solution.ru` через прокси — `403` страницей «Доступ к
системе JIRA/Confluence ограничен по IP-адресу», напрямую тем же PAT — `200`. Вывод «токен не
тот» по одному `403` через прокси был ошибкой.

## 6. Что сказать пользователю

Назвать маршрут (MCP или REST), сервер и что именно проверено. Не писать «403 — нужен новый
токен», пока два маршрута не сравнены. Найденную причину записать в Cognee по навыку
`cognee-memory`.
