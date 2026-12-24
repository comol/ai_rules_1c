---
description: Detect and optionally install the supported 1C development tools through one guided menu
userOnly: true
---

# /installtools — guided tool installation

Use this command after installing the rules, and again after an update announces new tool installers. It detects the supported tools, explains what each one is for, asks one compact selection question, and then runs the corresponding standalone installer procedures.

This command is an orchestrator. Do not duplicate installation steps here and do not silently install anything.

## Tool catalog and order

Always show tools in this order. The 1C MCP bundle is always first.

| # | Tool | Purpose | Recommend when | Standalone command |
|---|---|---|---|---|
| 1 | 1C MCP server bundle | Documentation, metadata and code search, syntax checks, templates/project memory, BSP search, graph analysis and code review | Recommended for every 1C project; this is the primary ruleset tool bundle and requires a purchased distribution | `/installmcp` |
| 2 | DSH (DeepSeek Harness) | The vendor's portable 1C build of the agent client; the ruleset works best in it. Bought separately, downloaded from the personal cabinet and unpacked | When the user has bought it; purchase page https://vibecoding1c.ru/harnesses | `/installdsh` |
| 3 | Cognee memory MCP | Persistent agent memory; primary write destination whenever connected | Recommended when the user wants general cross-session memory; optional to install | `/install-cognee` |
| 4 | OpenViking memory MCP | Persistent agent memory and context retrieval; searched alongside Cognee and other connected memory providers | Recommended when the user wants OpenViking context retrieval or a primary memory store without Cognee | `/install-openviking` |
| 5 | EDT-MCP | Live access to the EDT workspace, errors, native refactoring, metadata/forms, launches and debugging | Recommended only when the user develops in a locally installed 1C:EDT | `/install-edt-mcp` |
| 6 | agent-browser | Token-efficient browser automation based on accessibility snapshots | Recommended for automated tests of a published 1C web client | `/install-agent-browser` |
| 7 | agent-desktop | Vercel Labs desktop accessibility, window actions and screenshots | OS dialogs and native applications outside the 1C testing model | `/install-agent-desktop` |
| 8 | rtk | Third-party, user-global shell-output compression proxy — fewer tokens on every shell call (git, docker, platform commands) | Optional; only on explicit selection — also offered by `/economymode` | `/install-rtk` |
| 9 | Atlassian MCP | Access to Jira issues and Confluence pages in Cloud or Server/Data Center | Optional for projects using Jira or Confluence | `/install-atlassian-mcp` |
| 10 | OfficeCLI | Create, read and edit Word, Excel and PowerPoint files without Microsoft Office | Optional; recommended when the workflow includes `.docx`, `.xlsx` or `.pptx` documents | `/install-officecli` |
| 11 | Optional 1C domain packs | Domain rules & skills on demand: ZUP 3.1 (`zup-hr`), Data Exchange KD 2.0/3.1 & EnterpriseData (`data-exchange`), 1C:Compatible audit (`1c-compatible`), meeting-to-tasks (`meeting-to-tasks`) | Optional; choose only the packs matching the project's domain | `/install-packs` |

Do not list an optional tool as required merely because its installer exists.

Memory routing follows `content/rules/project-memory.md`, after `TOOL_*` policy (`content/rules/mcp-policy.md → Tool availability`). Installation, policy and runtime capability are separate: installing a provider neither enables it nor proves its tools callable.

## Steps

### 1. Read-only detection

Inspect the active client and host without changing state. Classify each tool as `installed`, `not installed`, or `uncertain`; show its `auto / off / required` policy and session capability separately. Explicit status/install requests allow read-only detection even for `off`; never recommend/preselect those tools or rewrite policy as a side effect. The MCP bundle has separate provider keys, so preserve mixed settings.

Read `USE_EDT` from the project `.dev.env` before evaluating EDT tools. It is a project preference, not an installation probe:

- `true` — the project uses EDT; mark EDT-MCP as recommended.
- `false` — the project does not use EDT; keep EDT-MCP visible but do not recommend or preselect it.
- missing, empty or invalid — in the normal interactive command, ask once whether the project uses EDT and persist `USE_EDT=true|false` without changing any other `.dev.env` key. In `/installtools status`, report `USE_EDT: unknown` and do not ask or write.

- **1C MCP bundle:** check the current tool schema for known 1C MCP tools; then check client MCP configuration, `BASESAI_MCP_GLOBAL_ROOT` / `MCP_GLOBAL_ROOT` plus `install.manifest.json`, and relevant Docker containers. A ruleset-generated MCP config alone does not prove the purchased servers are installed or running.
- **DSH:** follow `content/commands/installdsh.md` → *1. Detect*. Also note whether the cabinet login is stored, that is, whether `memory.md` has the entry `MCP Distribution — vibecoding1c.ru credentials`. Check only the entry title; do not read or show the password.
- **Cognee:** check for exposed Cognee memory tools, a `cognee` / `cognee-memory` MCP entry, a `cognee-mcp` container, and the configured health endpoint (the standalone command defaults to `http://127.0.0.1:8010/health`).
- **OpenViking:** check for exposed OpenViking memory tools and an `openviking` MCP entry; inspect the configured installation manifest, `openviking-server --version` when already installed, and the configured health endpoint (default `http://127.0.0.1:1933/health`). For Docker inspect the existing container; for a remote endpoint do not require a local package/container. A healthy HTTP process alone does not verify model access or MCP memory operations. Do not install packages or start the service during detection.
- **EDT-MCP:** check for an `edt-mcp` / `EDT MCP Server` client entry and `http://127.0.0.1:8765/health`. A stopped EDT makes health inconclusive; do not report the plugin missing solely because EDT is closed.
- **agent-browser:** check `agent-browser --version` and the client MCP entry.
- **agent-desktop:** check the installed CLI with `agent-desktop --version` and inspect the configured stdio entry and available MCP tool names. On Linux the target needs a graphical session with AT-SPI. Do not take a screenshot or enumerate windows during installation detection.
- **rtk:** check `rtk --version` and `rtk init --show` (user-global; nothing in the project or in `.dev.env`).
- **Atlassian MCP:** inspect the active client's configuration for `mcp-atlassian` or another entry running the same server, and exposed Jira / Confluence tools. Check the configured local executable or Docker image without starting it; remote connections do not require a local package. Configuration alone does not prove service access. Do not run `uvx mcp-atlassian --help`, pull images, or request credentials during detection.
- **OfficeCLI:** follow the read-only detection in `content/commands/install-officecli.md` (the `status` path): resolve the executable, then probe `officecli --version` with temporary `OFFICECLI_SKIP_UPDATE=1`. Check its native install location if it is missing from `PATH`; never run bare `officecli` or `officecli install` during detection. CLI availability and installed agent skills are separate states; no MCP entry is required.

Never expose secrets found in MCP configuration or environment files.

For `/installtools status`, report these states and stop here: no questions, policy writes or installation steps.

### 2. Show the compact menu

Show all tools from the catalog with status, the one-line purpose, recommendation, and standalone command. Keep the MCP bundle first even when it is already installed. Distinguish memory tools that are connected now from installed providers awaiting startup or client restart. For tools without a `TOOL_*` setting (including Atlassian MCP and OfficeCLI), show policy as `not configured` rather than inventing a key.

If the 1C MCP bundle is not clearly installed and at least one of its providers is permitted, ask first:

> Have you purchased the 1C MCP server bundle, and should I install it now with `/installmcp`?

If the user has not purchased it, provide the product page `https://vibecoding1c.ru/mcp_server` (download after login is in the personal cabinet `https://vibecoding1c.ru/members/` — `/mcpserver` for standalone MCP or the purchased bundle/tariff group) and continue with the optional tools. Do not ask for Tilda credentials unless the user selected the MCP bundle.

DSH gets no purchase question of its own. Its menu row carries the purchase page, and a user who has already bought it says so by selecting the row. If DSH is not detected and the cabinet login is stored, mark the row «вход в личный кабинет задан — установлю сразу».

Then ask one consolidated question for remaining permitted `not installed` or `uncertain` tools (`off` only on explicit selection):

> Which additional tools should I install? Reply with numbers, `recommended`, `all`, or `none`. Each selected installer may ask only for settings it actually needs.

Treat `recommended` contextually:

- DSH: select when the user has said it is purchased. A stored cabinet login marks the row but does not select it.
- Cognee: select only if the user wants general memory beyond `1c-templates-mcp` project memory.
- OpenViking: select when the user requests OpenViking or its context retrieval. Do not infer a request to install both memory servers from a request for general memory alone.
- EDT-MCP: select when `USE_EDT=true`. If the flag is `false`, select only on an explicit numbered choice; a detected local EDT installation alone does not change the project preference.
- agent-browser: select when a published web-client URL or web UI testing is expected.
- agent-desktop: never include automatically; it requires an explicit selection.
- rtk: never include automatically; it requires an explicit selection.
- Atlassian MCP: select when the user wants the agent to work with Jira or Confluence. Do not infer this from Git hosting or the presence of an installer alone.
- OfficeCLI: select when the user needs to create, read or edit Office documents; do not preselect it for a purely BSL/metadata workflow.

### 3. Run selected standalone procedures

Execute selected installers sequentially in catalog order by loading and following their command files:

1. `installmcp.md`
2. `installdsh.md`
3. `install-cognee.md`
4. `install-openviking.md`
5. `install-edt-mcp.md`
6. `install-agent-browser.md`
7. `install-agent-desktop.md`
8. `install-rtk.md`
9. `install-atlassian-mcp.md`
10. `install-officecli.md`
11. `install-packs.md`

If a slash-command dispatcher cannot invoke another slash command directly, execute that command file as the procedure. Do not tell the user to repeat the same selection manually.

Skip tools already proven installed unless the user explicitly requests repair or reinstall. When installed MCP servers or memory need connecting to this repository, route that selected setup to `content/commands/setupmcp.md`; collect actual endpoints without reinstalling services. For Atlassian MCP, use `content/commands/install-atlassian-mcp.md` to reuse the existing runtime and configure the selected account/services. For an installed 1C MCP bundle, offer `/updatemcp` only when an update is requested; do not replace it with `/installmcp`.

**MCP image variant.** Since 27.09.2026 the images have one channel — stable, with the variants `latest` / `light` / `arm64`; `*-beta` tags are no longer published. The contract is `/installmcp` → `## Image variant`.

Stop only the failing installer, report its blocker, and continue with other independently selected tools when safe.

### 4. Report and restart

Return one line per tool: `installed`, `already present`, `configured; awaiting restart/credentials`, `skipped`, or `failed: <reason>`. Mention the standalone command for later use. Do not report a prepared package as a verified service connection.

When MCP configuration, EDT plugins, or client-side tools changed, ask for one restart at the end rather than after every item. EDT-MCP additionally requires a full EDT restart.

When `USE_EDT` ends the run as `true`, state in one line that the EDT branch of the ruleset is active (`content/rules/edt-workflow.md`) — source-format check before metadata work, EDT-MCP routing, one deployment owner. When it ends as `false`, say nothing about EDT.

## Parameters

- `/installtools` — detect, show the menu, and ask what to install.
- `/installtools recommended` — ask about the MCP bundle when its policy permits, then preselect permitted, contextually recommended optional tools.
- `/installtools status` — detection and descriptions only; do not install.
