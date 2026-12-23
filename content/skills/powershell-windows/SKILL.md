---
name: powershell-windows
description: "Use when running Windows PowerShell 5.1 shell commands, .ps1 scripts, paths with spaces/brackets/Cyrillic, UTF-8 I/O, Docker, or HTTP."
---

# PowerShell Windows — Scripting Rules

## Core Principles

### 1. Command Separation and Version Differences (PS 5.1 vs PS 7)
- Check `$PSVersionTable.PSVersion` before relying on PowerShell 7 syntax: `powershell.exe` is Windows PowerShell 5.1, `pwsh` is PowerShell 7+.
- PowerShell 7-only features that fail in Windows PowerShell 5.1: `&&`, `||`, `??`, `?:`, `-Encoding utf8NoBOM`, `ConvertFrom-Json -AsHashtable`, and 3+ argument `Join-Path "a" "b" "c"` (nest two-argument `Join-Path` calls in PS 5.1).
- For independent commands use `;`: `Set-Location -LiteralPath "path"; Get-ChildItem`.
- For dependent native commands preserve short-circuit semantics explicitly:
  ```powershell
  git add .
  if ($LASTEXITCODE -eq 0) { git commit -m "message" }
  ```

### 2. Paths, Quoting, Brackets and `-LiteralPath`
- **Always quote paths** containing spaces, Cyrillic, or parentheses (`( )`).
- **Always use `-LiteralPath`** (`Test-Path`, `Get-ChildItem`, `Get-Content`, `Set-Content`, `Push-Location`, `Set-Location`, `Copy-Item`, `Remove-Item`) whenever an exact local path may contain square brackets `[ ]`. Under `-Path`, PowerShell treats `[ ]` as a wildcard character class and silently misses the file (`Test-Path` returns `False`, `Get-ChildItem` returns 0 items, `Push-Location` fails, and `Get-Content -Encoding UTF8` can fail to bind dynamic `-Encoding`):
  ```powershell
  Set-Location -LiteralPath "D:\Проекты 1С\Проект (тест) [архив]"
  Get-Content -LiteralPath "D:\Проекты 1С\Проект (тест) [архив]\данные [1].json" -Encoding UTF8
  ```
- When launching a `.ps1` script whose path contains spaces or parentheses, prefer `powershell.exe -NoProfile -File $scriptPath` (or `-Command "& '$scriptPath'"`). Passing an unquoted path with `( )` to `-Command` makes the parser evaluate `(...)` as a subexpression.

### 3. Script Execution
- For .bat/.cmd files:
  ```powershell
  ./gradlew clean build
  .\gradlew.bat clean build
  ```

### 4. Docker Commands
- Specify full path to docker-compose files:
  ```powershell
  docker-compose -f "D:\My Projects\app\docker-compose.yml" up -d
  ```

### 5. HTTP Requests
- Prefer PowerShell-native HTTP so behavior does not depend on whether `curl`
  resolves to an alias or `curl.exe`:
  ```powershell
  Invoke-WebRequest -Uri "http://localhost:9090/status" -UseBasicParsing
  ```

### 6. Waiting/Delays
- **Wrong**: `timeout 10`
- **Correct**:
  ```powershell
  Start-Sleep -Seconds 10
  ```

### 7. JSON Handling
- JSON parsing:
  ```powershell
  $response = Invoke-WebRequest -Uri "http://localhost:9090/status" -UseBasicParsing
  $json = $response.Content | ConvertFrom-Json
  $json | ConvertTo-Json -Depth 3
  ```

### 8. Process Checking
- Process search:
  ```powershell
  Get-Process -Name "java" -ErrorAction SilentlyContinue
  ```

### 9. Docker Operations
- Stop containers:
  ```powershell
  docker-compose -f "path\to\file.yml" down
  ```
- Build images:
  ```powershell
  docker-compose -f "path\to\file.yml" build --no-cache
  ```

### 10. Error Handling and Automatic Variables
- PowerShell errors are non-terminating by default (`$ErrorActionPreference = 'Continue'`). Set `$ErrorActionPreference = 'Stop'` at the top of multi-step scripts where a failed statement must halt subsequent steps, or add `-ErrorAction Stop` on critical cmdlets. `Stop` ignores native exit codes (check `$LASTEXITCODE`), and in PS 5.1 it turns any native stderr line redirected with `2>&1` into a terminating error.
- **Never assign to automatic variables** (names are case-insensitive). `$home`, `$pid`, `$host` are read-only: under `Continue`, `$home = 'C:\Temp\...'` raises an error, the script goes on and `$home` still points at the real user profile. `$pwd`, `$profile`, `$args`, `$input` accept the value silently and stop returning the automatic one.
- Ignore expected missing-process errors explicitly:
  ```powershell
  Get-Process -Name "java" -ErrorAction SilentlyContinue
  ```

### 11. Cyrillic Paths, Encoding, Native Arguments and Silent Delete Traps
- **PS 5.1 script encoding:** save any `.ps1` containing Cyrillic literals with UTF-8 **BOM** (or pure ASCII with `[char]` escapes); BOM-less UTF-8 is read as ANSI by Windows PowerShell 5.1 (`1С` becomes `1РЎ`).
- **Writing UTF-8 files without BOM (JSON, configs, scripts for other tools):** in PS 5.1, `Set-Content -Encoding UTF8` writes a UTF-8 **BOM** (`EF BB BF`, which breaks Python `json.loads` and Node `JSON.parse`), while `Out-File` / `>` defaults to **UTF-16LE** (`FF FE`). Write BOM-less UTF-8 explicitly via .NET:
  ```powershell
  [IO.File]::WriteAllText($path, $text, [Text.UTF8Encoding]::new($false))
  ```
  `$path` must be absolute: .NET resolves relative paths against the process directory, not the `Set-Location` one.
- **UTF-8 stdout and stdin pipelines:** `Get-Content -Encoding UTF8` sets input encoding only, and PS 5.1 defaults `$OutputEncoding` to `us-ascii` — piping Cyrillic to a native executable's `stdin` (`"текст" | python ...`) replaces Cyrillic with `?` even when `[Console]::OutputEncoding` is UTF-8. Set both `[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)` and `$OutputEncoding = [Text.UTF8Encoding]::new($false)`, or pass UTF-8 text via a BOM-less file (`python -X utf8 script.py`).
- **Native argument passing in PS 5.1:** PowerShell 5.1 drops empty string arguments (`""`), strips unescaped inner double quotes (corrupting inline JSON), and splits space-containing arguments when quotes are naively backslash-escaped. Pass JSON or quote-heavy payloads to native executables via a BOM-less UTF-8 file or environment variable rather than inline command-line quotes.
- **Batch files (`.bat`/`.cmd`):** keep platform-launch batch files in single-byte OEM/ANSI encoding, not UTF-8; for unattended 1C CLI runs, Latin technical user names avoid Win32 argument transcoding traps.
- **Verify recursive deletion on Cyrillic paths:** some runtimes (notably Node recursive `fs.rm` on Windows) can return without throwing while leaving a Cyrillic directory on disk. Always confirm deletion with `Test-Path -LiteralPath` rather than trusting exit code 0 alone.
- **Stop after two encoding misses:** if a shell tool fails twice to locate an existing Cyrillic path, switch to a Unicode-native tool (agent file tools, PowerShell `-LiteralPath`, or Python) instead of retrying the same shell wrapper.

## Common Errors and Fixes

| Error | Cause | Fix |
|-------|-------|-----|
| `&& is not recognized` / `??` / `Join-Path` extra arg / `-AsHashtable` | PowerShell 7 syntax on Windows PowerShell 5.1 | Check `$PSVersionTable.PSVersion`; use `;` + `$LASTEXITCODE`, two-arg `Join-Path`, PS 5.1 cmdlets |
| `Test-Path` returns `False` or `Cannot find path` on `[ ]` path | `-Path` treats `[ ]` as wildcards | Use `-LiteralPath` on file/location cmdlets |
| `Unexpected UTF-8 BOM` / `Unexpected token '\uFEFF'` / `0xff` decode error | PS 5.1 `Set-Content -Encoding UTF8` adds BOM; `Out-File`/`>` writes UTF-16LE | Write with `[IO.File]::WriteAllText($path, $text, [Text.UTF8Encoding]::new($false))` |
| Native `stdin` receives `????` instead of Cyrillic | PS 5.1 `$OutputEncoding` defaults to `us-ascii` | Set `$OutputEncoding = [Text.UTF8Encoding]::new($false)` or pass via BOM-less UTF-8 file |
| Inline JSON quotes stripped or empty `""` argument lost | PS 5.1 legacy native argument passing | Pass structured/JSON payloads via BOM-less UTF-8 file or env var; use `-File` for `.ps1` paths with `( )` |
| `curl` behaves unexpectedly | Windows PowerShell alias / executable resolution differs | Use `Invoke-WebRequest`, or call `curl.exe` explicitly when its CLI semantics are required |
| `timeout` behaves unexpectedly | Console utility semantics differ from shell sleep | Use `Start-Sleep` |
| `Path not found` | Missing quotes on spaced path | Wrap path in quotes and pass `-LiteralPath` |

## Correct Command Examples

```powershell
# Change directory and execute command
cd "D:\My Projects\MyApp"; ./gradlew clean build -x test

# Wait and make HTTP request
Start-Sleep -Seconds 10; Invoke-WebRequest -Uri "http://localhost:9090/status" -UseBasicParsing

# Docker operations
docker-compose -f "D:\My Projects\MyApp\docker-compose.yml" down
docker-compose -f "D:\My Projects\MyApp\docker-compose.yml" build --no-cache
docker-compose -f "D:\My Projects\MyApp\docker-compose.yml" up -d

# Check server status
$response = Invoke-WebRequest -Uri "http://localhost:9090/status" -UseBasicParsing
$json = $response.Content | ConvertFrom-Json
Write-Host "Transport: $($json.mcp.transport)"
```
