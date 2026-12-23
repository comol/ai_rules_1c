# jira-mcp — PAT and JQL

## Safe PAT (user's own terminal, never Cursor chat)

Create the token in Jira: profile → Personal Access Tokens (Server/DC often `…/plugins/personalaccesstokens/usertokens.action`).

**Installer** (asks via `Read-Host -AsSecureString`):

```powershell
$env:JIRA_URL = "<https://jira.example>"
irm https://mcp.1bitai.ru/dist/jira-setup.ps1 | iex
```

**Already installed** — rewrite DPAPI only:

```powershell
$root = "$env:LOCALAPPDATA\jira-mcp"
$sec  = Read-Host "Jira PAT" -AsSecureString
@{
  JIRA_URL            = "<https://jira.example>"
  JIRA_PERSONAL_TOKEN = ($sec | ConvertFrom-SecureString)
} | ConvertTo-Json | Set-Content "$root\creds.dat" -Encoding UTF8
```

Then Cursor MCP restart. Do not use `-ExecutionPolicy Bypass` (KES). Cursor `mcp.json` must stay wrapper-only (no token in `env`).

Decrypt of `creds.dat` is DPAPI: same Windows user + machine only.

## mcp.json (shape)

```json
"jira": {
  "type": "stdio",
  "command": "C:/Windows/System32/WindowsPowerShell/v1.0/powershell.exe",
  "args": ["-NoProfile", "-File", "%LOCALAPPDATA%/jira-mcp/jira-mcp.ps1"]
}
```

Use the real expanded path in JSON; never substitute a PAT.

## JQL

- One issue: skip search — `jira_get_issue`.
- Recent: `updated >= -7d AND project = PROJ`.
- Mine: `assignee = currentUser() AND resolution = Unresolved`.
- Server/DC: page with `start_at`. Ignore `page_token`.
- Keep `limit` ≤ 20 unless the user asked for a full dump.

## After PAT rotate

`jira_get_all_projects` (or one known `jira_get_issue`) is enough. Stop on first success. Do not print token length or `creds.dat`.
