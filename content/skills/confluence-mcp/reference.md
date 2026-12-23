# confluence-mcp — PAT and CQL

## Safe PAT (user's own terminal, never Cursor chat)

Create the token in Confluence: profile → Personal Access Tokens (often `…/plugins/personalaccesstokens/usertokens.action`). A Jira PAT is **not** automatically valid here unless the user confirmed the same token works on this Confluence.

**Installer** (asks via `Read-Host -AsSecureString`):

```powershell
$env:CONFLUENCE_URL = "<https://confluence.example>"
irm https://mcp.1bitai.ru/dist/confluence-setup.ps1 | iex
```

**Already installed** — rewrite DPAPI only:

```powershell
$root = "$env:LOCALAPPDATA\confluence-mcp"
$sec  = Read-Host "Confluence PAT" -AsSecureString
@{
  CONFLUENCE_URL             = "<https://confluence.example>"
  CONFLUENCE_PERSONAL_TOKEN  = ($sec | ConvertFrom-SecureString)
} | ConvertTo-Json | Set-Content "$root\creds.dat" -Encoding UTF8
```

Then Cursor MCP restart. Do not use `-ExecutionPolicy Bypass` (KES). Cursor `mcp.json` must stay wrapper-only (no token in `env`).

Decrypt of `creds.dat` is DPAPI: same Windows user + machine only.

## mcp.json (shape)

```json
"confluence": {
  "type": "stdio",
  "command": "C:/Windows/System32/WindowsPowerShell/v1.0/powershell.exe",
  "args": ["-NoProfile", "-File", "%LOCALAPPDATA%/confluence-mcp/confluence-mcp.ps1"]
}
```

Use the real expanded path in JSON; never substitute a PAT.

## CQL / search

- Smoke-test: `type=page` with `limit` 5.
- Space: `type=page AND space=KEY`.
- Title: `title~"Meeting Notes"`.
- `spaces_filter` on `confluence_search` overrides `CONFLUENCE_SPACES_FILTER`. Empty string disables the filter.
- Page by browser URL → pass the URL as `page_id` to `confluence_get_page`.

## After PAT rotate

`confluence_search` with `type=page` and `limit` 5 is enough. Stop on first success. Do not print token length or `creds.dat`.
