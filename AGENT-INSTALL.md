# 1C Rules — Installation, Migration and File Layout

This document describes the installation, update and migration mechanics of the `1c-rules` toolkit and the layout of files it manages.

## Installation channels

`1c-rules` ships with three equivalent channels. They produce the **same** on-disk layout and the **same** `.ai-rules.json` manifest:

1. **Agent-driven channel (default).** The AI agent reads this document and `adapters/*.yaml`, then places files into the project. No external CLI required. This is the default when the user asks the agent to install rules.
2. **PowerShell channel (fallback).** `install.ps1` implements the same protocol deterministically through a CLI. Use it when the agent is unavailable, the environment is restricted, or you want a reproducible CI/CD-friendly run.
3. **Git marketplace wrapper.** Hosts that can add a git catalog (Cursor team marketplace, Claude Code, Codex, OpenCode / Kilo CLI) install the thin plugin in `plugins/1c-rules/`. Cursor / Claude Code hooks and the OpenCode plugin can call `install.ps1` through `plugins/1c-rules/scripts/invoke-install.ps1` when PowerShell is available. Codex does not run the Claude Code startup hook; its install/update skills are invoked on request. On hosts without PowerShell, those skills follow the agent-driven protocol above using the same source and adapter; the shell wrapper then exits `127` on `init` / `update` (the session-start `ensure` is skipped with a message) rather than reporting a false success. Neither route copies `content/` into the host plugin cache or dumps on-demand rules into `.claude/rules/` / `.kilo/rules/`. `ensure` may `init` or `add` on a 1C project; it never auto-updates.

A project installed by one channel can later be updated by the other.

## Agent protocol (read this if you are the agent)

If the user asks you to install or update `1c-rules`, follow this protocol from the **project root** (the directory where `AGENTS.md` should live).

### Project root is mandatory — no global installs

`1c-rules` is a **project-scoped** toolkit. Every supported tool (DeepSeek Harness, Cursor — now Grok Build, Claude Code, Codex, OpenCode, Kilo Code, Kimi Code CLI, Qwen Code, Command Code, Cline, ZCode, MiMo Code, Pi, `other`) reads its always-on context from the project root, and every on-demand rule / agent / command / skill lands under a project-local tool directory (`.dsh/`, `.cursor/`, `.claude/`, `.kilo/`, `.codex/` with Codex skills in `.agents/skills/`, `.opencode/`, `.kimi-code/`, `.qwen/`, `.commandcode/`, `.cline/`, `.zcode/`, `.mimocode/`, `.pi/`, `.ai-agent/`). Installing into a tool's **global CLI configuration directory** (`~/.dsh/`, `~/.config/kilo/`, `~/.codex/`, `~/.claude/`, `~/.opencode/`, `~/.kimi-code/`, `~/.qwen/`, `~/.commandcode/`, `~/.cline/`, `~/.zcode/`, `~/.config/mimocode/`, `~/.pi/`, `%APPDATA%\…\<tool>\`, etc.) is **not supported and is forbidden**: such directories are owned by the CLI itself, the adapter targets (`.kilo/commands/`, `.kilo/agents/`, …) do not match what the CLI looks up globally, `AGENTS.md` path rewriting yields broken links, and `.dev.env` / OpenSpec / `.ai-rules.json` have no project to bind to. A "global" install is always wrong, even when the user has not opened a project — there is nothing meaningful for the rules to attach to.

Before doing **any** filesystem operation, resolve the project root:

1. Use the working directory the agent was launched in if it is plausibly a project root (contains `Configuration.xml`, `ConfigurationExtension.xml`, a `src/` / `cf/` source dump, a `.dsh/` / `.cursor/` / `.claude/` / `.kilo/` / `.codex/` / `.opencode/` / `.qwen/` / `.commandcode/` / `.cline/` / `.pi/` / `.ai-agent/` directory, a `.zcode/` / `.mimocode/` directory, a `.git/`, or an existing `AGENTS.md` / `.ai-rules.json`).
2. If the working directory **is** a tool CLI config directory (path matches `~/.config/<tool>`, `~/.dsh`, `~/.codex`, `~/.claude`, `~/.opencode`, `~/.qwen`, `~/.commandcode`, `~/.cline`, `~/.zcode`, `~/.config/mimocode`, `~/.pi`, `%APPDATA%\…\<tool>`, or contains the CLI's own marker files such as `kilo.jsonc`, `config.toml` next to `prompts/`, `package.json` with `@kilocode/plugin` / `@openai/codex` / etc., or `bun.lock` / `package-lock.json` shipped by the CLI installer) — **STOP**. Do not install there.
3. If the working directory is anonymous (user's home, `Documents`, `Desktop`, `Downloads`, `/tmp`, `$env:TEMP`) — **STOP**.
4. When stopping, ask the user once: *"Установить правила в текущий каталог `<path>` — это похоже на конфиг-каталог Kilo CLI / Codex CLI / домашнюю папку, а правила ставятся per-project. Укажите путь к корню 1C-проекта, в который ставить правила."* Do not proceed with a guessed path, do not "install globally as a workaround", do not create a synthetic project folder.

The same rule applies to the PowerShell fallback: `install.ps1` requires being run from the project root. If a user pipes the installer into a global config directory, refuse with the same message.

### Defaults — no questions when the answer is obvious

- **Channel** — agent-driven by default. Do not ask the user to choose between the agent and PowerShell channels. If you cannot perform filesystem operations, fall back to PowerShell silently.
- **Source** — local clone of `1c-rules` if the user pointed at one; otherwise `https://github.com/comol/ai_rules_1c` (default).
- **Active tools** — auto-detect from the project. A tool is "active" if its `detection:` block in `adapters/<tool>.yaml` matches (e.g. `.dsh/` for DeepSeek Harness, `.cursor/` for Cursor, `CLAUDE.md` or `.claude/` for Claude Code, `.kimi-code/` for Kimi Code CLI, etc.).
  - **Exactly one tool detected** — proceed silently with that tool. Do not ask.
  - **Zero tools detected** — ask once: "No AI tool directory detected. Which tools should I install for? (`dsh`, `cursor`, `claude-code`, `codex`, `opencode`, `kilocode`, `kimi`, `qwen`, `command-code`, `cline`, `zcode`, `mimocode`, `pi`, `copilot`, `windsurf`, `roocode`, `gemini`, `kiro`, `yandex`, `other`)". The `other` option is a universal fallback for any AI client that is not in the explicit list — it places `AGENTS.md` at the project root and writes on-demand rules / agents / commands / skills / MCP config under `.ai-agent/` in a portable, tool-agnostic layout.
  - **Two or more tools detected** — ask once: "Detected: `<list>`. Press Enter to install for all, or specify a subset.".
- **DeepSeek Harness (`dsh`)** — use the layout in `adapters/dsh.yaml`. `/rules1c deploy` in the 1C bundle passes `-Tools dsh`; on a project that already has rules for other tools this adds `dsh` to them (see *Re-init* below). It expects `.dsh/rules-1c/`, `.dsh/agents-1c/` and `.dsh/commands-1c/` for Markdown instructions read by path, and `.dsh/skills/` for discoverable skills.
- **Optional domain packs** — `content/packs/packs.json` defines opt-in packs (`zup-hr`, `data-exchange`, `1c-compatible`, `meeting-to-tasks`, `1c-analyst`); a pack lists `rules`, `commands` and `skills`, each placed through the active adapters like core content. None are installed by default; offer them once during interactive init or install/remove them later via `/install-packs` (`install.ps1 packs list|add|remove`).
- **`other` is never auto-detected.** It is selected only when the user explicitly types it in the prompt above or passes `-Tools other` to the PowerShell installer. When `other` is combined with a "real" tool, `AGENTS.md` still references the real tool's rules directory (priority order `cursor → claude-code → kilocode → kimi → qwen → command-code → cline → zcode → mimocode → opencode → codex → pi → copilot → windsurf → roocode → gemini → kiro → yandex → dsh → other`); `.ai-agent/rules/` becomes the canonical referenced directory only when `other` is the sole active tool.
- **Confirmation** — only required when migrating an existing user-modified `AGENTS.md`/`CLAUDE.md`, or when the operation would overwrite user-modified managed files. See *Confirm before destructive actions* below.

### Lean placement — do not read every file

The agent SHOULD NOT read the body of every rule/agent/command/skill file before placing it. Token budget on agent-driven installs is dominated by such reads, and the placement protocol does not require knowing the body — only the YAML frontmatter (and only for files that have one).

Use this lean sequence:

1. **Resolve the source.** If only a URL was given, clone it locally (`git clone https://github.com/comol/ai_rules_1c.git <cache-dir>/1c-rules`) or reuse an existing clone.

2. **Read adapters only.** For each active tool open `adapters/<tool>.yaml` from the clone. These files are small and define, in a closed schema:
   - `detection` — how to confirm the tool is active.
   - `rules`, `agents`, `commands`, `skills` — `copyTo` target paths (with `{name}` placeholder), `frontmatter.keep`/`drop`/`rename`/`addIf`/`toolsToPermission`/`toolsToDenylist`/`toolsToFlag` operations, and copy `mode` (default per-file with frontmatter ops; `verbatim` for skills; `rebuild-toml` for Codex agents; `skill` for Codex commands). The three `tools…` operations all translate the abstract source `tools` array into what one host actually understands, and all run before `keep`/`drop`: `toolsToPermission` (OpenCode / MiMo Code) builds a `permission` object, `toolsToDenylist` (Claude Code, Kimi, Qwen, ZCode, Command Code) builds that host's `disallowedTools` field, `toolsToFlag` selects a flag, tool list or permission map by source capabilities. See the three subsections below.
   - `mcp` — how `content/mcp-servers.json` is rendered into the tool's MCP config. `mergeServers: true` opts into per-server ownership: `mergeKey` is a dictionary path (`mcp` or `mcp.servers`), unrelated settings and user-owned server ids survive init/update/remove. Record the inserted ids in the file entry's `managedServers`, retain that entry during update pruning, refresh only owned ids, and remove obsolete owned ids. A pre-existing id without ownership is preserved even on a forced update. Invalid JSON or a non-object path is an error, never permission to overwrite the file. On removal delete only `managedServers` and prune empty parent dictionaries.
   - `entry` — optional entry-point template (e.g. minimal `CLAUDE.md` pointing at `AGENTS.md`).

3. **Bulk-copy directories.** For each active tool, copy whole directories from `content/` to the adapter's target paths in one shell call each. Do **not** open file bodies during the copy:
   - `content/rules/` → `<rules.copyTo dir>/`
   - `content/agents/` → `<agents.copyTo dir>/`
   - `content/commands/` → `<commands.copyTo dir>/` (stage commands with `maxChars` separately until step 4, with `mode: skill` use one skill folder per command)
   - `content/skills/` → `<skills.copyTo dir>/` (mode `verbatim`). Copy every skill, including non-1C skills, preserving frontmatter, scripts, dependency manifests and assets. Skip local `node_modules/`, `__pycache__/` and `*.pyc`. Rewrite Markdown references in step 4.
   - `content/openspec-bundle/<tool>/` → at the locations encoded in that snapshot, **skip-if-exists**.

4. **Apply frontmatter operations only where needed.** For sections that have `frontmatter.keep` / `drop` / `rename` / `addIf` / `toolsToPermission` / `toolsToDenylist` / `toolsToFlag`:
   - For each placed file, read **only** the YAML frontmatter block (between the leading `---` markers — typically the first 5–20 lines). Do not read the body.
   - Rewrite the frontmatter according to the adapter ops and write it back; preserve body prose, applying only the path substitution below.
   - **Agents: resolve `modelTier` first.** Source agent files declare an abstract `modelTier` (`coding` | `analysis` | `light`) instead of a concrete model name. Before applying the adapter ops, replace it with `modelHint: <concrete model>` taken from the project `.dev.env`: tier `coding` → `SUBAGENT_MODEL_CODING`, tier `analysis` → `SUBAGENT_MODEL_ANALYSIS`, tier `light` → `SUBAGENT_MODEL_LIGHT`. When the corresponding value is empty or `.dev.env` does not exist yet, simply **remove** `modelTier` and emit no model field — the AI client then uses its default model (all three parameters are DEFAULTED; never block or re-ask because of them). Reviewer files are still installed, but inherited / fallback models do not authorize their dispatch: `content/rules/subagents.md → Reviewer model gate` disables review subagents without an explicitly selected model. On first init the values may be asked once as part of the `.dev.env` bootstrap prompts — a benchmark-based profile picker offering `Balanced` / `Economy` / `Quality` (see *`.dev.env` bootstrap* below). After the resolution, the adapter ops apply as written (`keep`/`rename` reference `modelHint`).
   - For OpenCode agents (`agents.frontmatter.toolsToPermission`) — convert the source `tools` array into a `permission` object before applying `keep`/`drop`. See *OpenCode agents: `tools` array → `permission` object* below. **Never** copy the source `tools` array into an OpenCode agent file verbatim — an array fails OpenCode config validation and prevents OpenCode from (re)starting.
   - For Claude Code / Kimi / Qwen agents (`agents.frontmatter.toolsToDenylist`) — convert the source `tools` array into that host's `disallowedTools` field before applying `keep`/`drop`, and omit `tools` unless `toolsToFlag` supplies the host list. See *Claude Code / Kimi / Qwen agents: `tools` array → `disallowedTools`* below. **Never** copy the source `tools` array into those agent files verbatim — the abstract names `Shell` and `MCP` match nothing in those hosts, and the subagent silently launches with no shell and no MCP server.
   - Run `toolsToFlag` last among tool conversions, before filtering. If no source capability in `whenNoneOf` is granted, set `target` to the entire `value` (including arrays or ordered maps). Quote the YAML key `"*"`. Otherwise use `otherwise` when supplied, or discard the raw source field at `target` while preserving computed permissions. For `1c-code-reviewer` install exactly the adapter's read-only tools or permissions. Never inherit a wider pool to obtain MCP access.
   - For Cursor agents (`agents.frontmatter.toolsToFlag`) — convert the source `tools` array into the boolean `readonly` before applying `keep`/`drop`, and do not emit `tools` at all. See *Cursor agents: `tools` array → `readonly`* below.
   - For sections with `mode: verbatim` (skills) — skip the frontmatter step entirely.
   - For core and pack commands with `commands.maxChars` (Windsurf), count characters after all transformations. If over the limit, write the complete result to `commands.fullTextTo` first. At `commands.copyTo` keep a workflow within the limit that tells the agent to read that file in full and follow it with the original arguments. Shorten the description if needed. Check ownership and installed hashes of both paths before writing either. On a conflict keep the working pair and report the path. Track both files. When the command fits again, replace the workflow before retiring the managed full text.
   - For Codex commands (`mode: skill`) — write each command as `.agents/skills/<name>/SKILL.md`: frontmatter `name: <name>` and the source `description` only; then a short quoted note saying how to invoke it (`$<name>`), the `argumentHint` as `Arguments: …`, what `$ARGUMENTS` means when the body uses it, and, for `userOnly: true`, that it runs only on the user's explicit request; then the body. A `userOnly` command also gets `.agents/skills/<name>/agents/openai.yaml` with `policy:` / `allow_implicit_invocation: false`. A command whose name is also a folder in `content/skills/` (`caveman`) is installed as `<name>-command`, and references to it resolve there. Never overwrite a `.agents/skills/<name>/` folder you did not install — another tool or the user owns it.
   - **One skills folder beside Codex.** Kimi Code, Pi and Command Code also read `.agents/skills/`. When Codex is active together with any of them, those tools use the Codex adapter's `skills` and `commands` sections instead of their own: every skill and command skill is placed once in `.agents/skills/`, with all of these tools as `owners`, and nothing goes to `.kimi-code/skills/`, `.pi/skills/`, `.pi/prompts/`, `.commandcode/skills/` or `.commandcode/commands/`. Unchanged copies left there by an earlier layout are deleted; edited ones are kept and reported. When Codex is removed, the next `update` moves those tools back to their own folders and deletes the unchanged `.agents/skills/` copies.
   - For Codex agents (`mode: rebuild-toml`) — render the body via the adapter's `template`, applying the same path substitution before embedding it.

   **Installed references:** mechanically rewrite `content/rules/`, `content/agents/`, `content/commands/` and `content/skills/` references in every placed Markdown file, including skill documentation and agent bodies embedded in TOML. Use the same canonical active-tool layouts as `AGENTS.md`, including the adapter's exact directory and extension. Do not change the source tree, scripts or binary assets. Apply this before recording installed hashes; preserve user-modified files on update under the usual ownership contract.

5. **Render the MCP config** from `content/mcp-servers.json` according to the adapter's `mcp.schema`. **Skip tools whose adapter omits `mcp`** (currently `cline` — MCP is global-only; `pi` — no built-in MCP; `dsh` — the harness manages its own MCP connections). **External MCP check first:** before rendering anything, detect an external MCP installation (user env `BASESAI_MCP_GLOBAL_ROOT`, fallback `MCP_GLOBAL_ROOT` in the project `.dev.env`, pointing at a folder that contains `install.manifest.json`) — see *External MCP installation (INSTALL.md, режим 3)* below. When detected, **skip this step entirely for every tool** (do not write `.cursor/mcp.json` or any other `mcp.target`), sync the `mcp:install_forme` section of `USER-RULES.md` from the install artifacts, and record `integrations.mcp.mode = "external"` in `.ai-rules.json`. Otherwise render from `content/mcp-servers.json` according to the adapter's `mcp.schema` (mcpServers JSON dictionary, OpenCode `mcp[id]` schema, Codex TOML `[mcp_servers.<id>]`, or Qwen `mcpServers` with `httpUrl` merged into `.qwen/settings.json`). **OpenCode only:** normalize each server key to start with a letter before writing it under `mcp` — leading `1c`/`1C` → `onec` (so `1c-syntax-checker-mcp` → `onec-syntax-checker-mcp`, `1C-docs-mcp` → `onec-docs-mcp`), any other non-letter-leading id gets an `mcp-` prefix. OpenCode names MCP tools `<server-key>_<tool>` and providers like Moonshot/Kimi reject function names that do not start with a letter (`^[a-zA-Z_]…`), which otherwise breaks the whole request with *"function name is invalid, must start with a letter"*. Canonical ids in `content/mcp-servers.json` and the docs stay `1c-…`; only the OpenCode-rendered key changes. The other adapters keep the verbatim id (Cursor/Claude prefix tool names with `mcp_`/`mcp__`, so a digit-leading key is already safe there). **OpenCode config preservation:** before rendering, check `opencode.json`, `opencode.jsonc`, `.opencode/opencode.json` and `.opencode/opencode.jsonc`. If any exists, skip OpenCode MCP rendering and preserve every existing file byte-for-byte in its original location. This also applies to invalid JSON, old manifest entries and `-Force` / `-ForcePaths`: never delete, migrate, parse-and-rewrite or replace the `mcp` section. Untrack these paths from `manifest.files` before update or removal. Only when all four paths are absent, create the starter config at root `opencode.json`; it belongs to the user and must not enter `manifest.files`. Explicit connection changes belong to `/setupmcp`. **Existing user config (other clients):** when `mcp.target` exists and was never recorded in `manifest.files`, keep it: in JSON add only the missing server ids under the MCP key, leaving every existing server, URL, header and other setting as is, and record only the added ids as `managedServers` (later updates refresh and `remove` deletes those alone). Never overwrite a file that does not parse as a JSON object, and never edit an existing `.codex/config.toml` that the installer did not create — leave it untracked and point the user to `/setupmcp`. **Other targets & merge:** use each adapter's `mcp.target`; Kilo Code uses `.kilo/kilo.json` with `mcp.merge: true`, preserving other top-level settings. **OpenCode validates each MCP entry with a strict schema** — emit only `{ type: "remote", url, enabled }` (or `{ type: "local", command: [...], enabled }`); any extra key such as `description` or `connection_id` makes OpenCode reject the whole config and the servers silently never load. After writing it, **recommend that the user restart the AI client** — see *Recommend a restart after MCP changes* below.

   **Roo Code only:** in `.roo/mcp.json`, set `"type": "streamable-http"` on each installer-managed HTTP entry with a `url`. Leave stdio entries and user-owned servers unchanged.

6. **Place the always-on layer** (`AGENTS.md`, `USER-RULES.md`, `memory.md`, `LLM-RULES.md`) — see the next section.

7. **Place `.dev.env`** at the project root if missing — see *.dev.env bootstrap* below. This is mandatory: `.dev.env` is the single source of truth for project parameters used by all rules / commands / subagents (code-generation params and infobase connection params, including the web-publish URL for UI tests).

8. **Scaffold OpenSpec.** Copy `openspec/` into the project in skip-if-exists mode (no overwrites). For generated `openspec/project.md` context, inspect the existing `.dev.env` `EXPORT_PATH` (absolute or relative to the project root; empty means the project root). This supports source dumps such as `src/cf/` without moving the project root or scanning unrelated configurations. Keep user-modified context under the normal update contract.

8a. **Offer the agent hooks for Claude Code, Codex, Cursor, Gemini CLI, Qwen Code and GitHub Copilot CLI.** Install them only after explicit consent: the PowerShell flag `-InstallHooks` or `-DangerousCommandsHook`, or an affirmative answer to the installer's question. A non-interactive run without either flag installs no hooks. Reuse one runtime in `.ai-rules/hooks/`: `agent-guard.mjs`, `verification-gate.mjs`, `support-guard.mjs`, `dangerous-commands.json`, `NOTICE.md` and `.gitignore`; Node 18+ is required. Add our command to `.claude/settings.json` (`PreToolUse`, `PostToolUse`, `Stop`), `.codex/hooks.json` (the same events), `.cursor/hooks.json` (native pre/post/stop events plus the shell/MCP adapters), `.gemini/settings.json` (`BeforeTool` and `AfterTool` with matcher `.*`, `AfterAgent`; timeout in milliseconds, `30000`), `.qwen/settings.json` (`PreToolUse`, `PostToolUse`, `Stop`; no `timeout`, the host default applies) and `.github/hooks/ai-rules-1c.json` (`"version": 1`; `preToolUse`, `postToolUse`, `agentStop`, each entry with identical `bash` and `powershell` commands and `"timeoutSec": 30`), preserving every existing setting and foreign hook. For each Cursor and GitHub Copilot CLI entry append `--event <registered event name>` to the handler command. `.github/hooks/ai-rules-1c.json` is our own file: `remove` deletes it once no handler is left in it. For Codex give our `PreToolUse` handler `"onFailure": "block"` (Codex 0.173+; older versions ignore the key), so a guard that fails to run blocks the tool call instead of letting it through; `PostToolUse` and `Stop` keep the default. Record the selected tools, config paths and exact owned command strings under `manifest.hooks`; never track a shared host config as a wholly owned file. `update` refreshes only those command strings (restoring missing recorded handlers while keeping manually edited entries alongside). `install.ps1 doctor` inspects `manifest.hooks` against the host settings files in its **Agent hooks** section (`OK — N recorded handler(s) registered.`, `SKIP — no hooks recorded in the manifest.`, or read-only warnings for missing/changed/duplicate handlers, missing file, or invalid JSON; `timeout`, `matcher`, and foreign hooks are ignored). Scoped or full `remove` deletes only those strings and our runtime ownership, then leaves foreign hooks and settings intact. Codex additionally requires the user to trust the new definitions through `/hooks`; never bypass that review. Grok Build (formerly Cursor) runs `.cursor/hooks.json` in its desktop app; its `grok` CLI runs these Cursor-format entries only when `cursor_hook_entries` is on in the `[features]` section of its `config.toml` — say so in the report when Cursor hooks are installed.

For explicit opt-in to changed-line advice (`-DiffCheckHook`), install the same hooks and set `DIFF_CHECK_HOOK=on` in `.dev.env`. Preserve existing settings on ordinary updates. These warnings cannot block an edit or require another verification attempt.

The completion gate records the content hash of each edited `.bsl`/`.xml` and accepts only a subsequent successful `syntaxcheck_file`/`onec_bsl_check` or `verify_xml` for the same current content. It requests continuation at most `FIX_MAX_RETRIES` times (default 3, range 1–10), then stops requesting continuation and reports the files as unverified rather than looping forever or claiming success. The dangerous-command guard is off by default. Only with `.dev.env` `DANGEROUS_COMMANDS_HOOK=on` — written by the PowerShell flag `-DangerousCommandsHook` (which also installs the hooks) or by the agent channel on the user's explicit request — does the preflight guard deny the destructive patterns in the single shared `dangerous-commands.json`; then a non-test infobase operation needs host/user confirmation and a production infobase mutation is denied. With any other value or without the key the hooks keep only the completion gate and the vendor-support warning; `update` never sets the key. Only Claude Code and Cursor can ask from a pre-tool hook; every other host denies such a command with the reason, and the user may run the reviewed command personally. Vendor-support protection uses the existing `ParentConfigurations.bin` decoder and defaults to a warning; an explicit `.dev.env` `SUPPORT_GUARD=deny|off` changes that reaction. Kimi Code CLI (hooks only in the user-level `~/.kimi-code/config.toml`), Kiro, Cline and Windsurf (Devin Desktop) are not installed by this phase: their hook format or Windows behaviour is not confirmed yet.

9. **Write the manifest** `.ai-rules.json` at the project root: list all placed files with their content sources and `owners` (one or more active tools for shared paths), the active tools, the source version (`git describe --tags --always` from the clone), the protocol version (`1.1`), the canonical rules directory used for diagnostics / updates, and any detected foreign user-authored files under `foreignFiles`. On `init` also set `lastUpdatesCheckAt` to the same UTC timestamp as `installedAt` / `updatedAt` so the monthly `/checkupdates` cadence starts 30 days later, not on the next chat. On `update` leave an existing `lastUpdatesCheckAt` untouched.

10. **OpenCode agent frontmatter gate (mandatory when `.opencode/agent/` or `.opencode/agents/` exists).** After placement, verify that **no** installed agent markdown still has a `tools` **array** in its YAML frontmatter. A single leftover array fails OpenCode config validation and prevents OpenCode from (re)starting. The PowerShell channel runs this gate automatically (`Assert-OpenCodeAgentFrontmatter` in `install.ps1`) and **aborts with a non-zero exit** on failure. The agent channel MUST run the same check before declaring init / update / add complete — scan every `*.md` under `.opencode/agent/` (and `.opencode/agents/` if present); any frontmatter matching `tools:\s*\[` is a defect. Repair by re-applying `toolsToPermission` (or re-running `install.ps1` with `-ForcePaths .opencode/agent/*`), not by hand-editing one field and leaving the array in place. `/doctor` and `/updaterules` also own this gate.

11. **Agent tool vocabulary gate (mandatory when `.claude/agents/`, `.kimi-code/agents/`, `.qwen/agents/`, `.cursor/agents/`, `.commandcode/agents/`, `.zcode/agents/` or `.mimocode/agents/` exists).** After placement, verify that **no** installed agent markdown under those directories still names an abstract tool (`Shell`, `MCP`) in its `tools` or `disallowedTools` frontmatter. No host understands those names, and the hosts that match tool names literally turn the leftover into the difference between a working subagent and one that launches without shell and without a single MCP server. The PowerShell channel runs this gate automatically (`Assert-AgentToolVocabulary` in `install.ps1`) and **aborts with a non-zero exit** on failure. The agent channel MUST run the same check before declaring init / update / add complete. Repair by re-applying the adapter's `tools…` operation (or re-running `install.ps1 update` with `-ForcePaths .claude/agents/*` for the affected directory), never by deleting the `tools` line — that also drops the read-only guarantee for `1c-explorer`, `1c-code-reviewer` and `1c-arch-reviewer`. `/doctor` and `/updaterules` also own this gate.

12. **Offer the first source dump** after a successful first install and `.dev.env` migration. Follow *Optional first source dump* below, including when an agent ran the PowerShell installer with unattended flags.

### Cursor agents: `tools` array → `readonly`

Cursor documents exactly five frontmatter fields for a custom agent file — `name`, `description`, `model`, `readonly`, `is_background` — and states that subagents inherit every tool of the parent session, MCP tools included. There is **no** per-tool field and no per-server MCP syntax, so an emitted `tools` array is an undocumented key: today it is ignored, and the day Cursor starts matching it literally the ruleset would lose shell and MCP there exactly as it did in Claude Code.

The `agents` adapter therefore declares `frontmatter.toolsToFlag`, which both installation channels MUST apply: drop `tools`, and set `readonly: true` when the source list grants **none** of `Write`, `Edit`, `Shell`. Cursor defines `readonly` as "no file edits, no state-changing shell commands", which is precisely what those three source tools cover. The flag is emitted only for the read-only agents; an agent that may write carries no `readonly` key at all rather than `readonly: false`, so the file states a restriction and never a grant. Example for `1c-explorer`:

```yaml
---
name: 1c-explorer
description: "Read-only 1C codebase exploration specialist …"
allowParallel: true
isSubagent: true
readonly: true
---
```

This is the one place where the mapping makes the installed agents **more** restricted than before: previously the read-only agents carried an array Cursor ignores, so nothing stopped them from writing.

### Claude Code / Kimi / Qwen agents: `tools` array → `disallowedTools`

ZCode uses the same denylist transform with its own `Write` / `Edit` / `Bash` names. **Command Code differs:** it requires explicit `tools: "*"` to inherit the parent pool; omitting `tools` grants no tools. Its adapter adds the wildcard after filtering and denies `write_file`, `edit_file`, `shell_command`, `run_command`, and `kill_shell` when the source withholds those capabilities. MiMo Code uses the OpenCode-style `toolsToPermission` transform and `mode: subagent`. The new Kimi Code runtime ignores per-agent `model`, so its adapter drops `modelHint` instead of implying that tier selection takes effect. Host formats: [Command Code](https://commandcode.ai/docs/agents), [Kimi Code](https://moonshotai.github.io/kimi-code/en/customization/agents), [MiMo Code](https://mimo.xiaomi.com/mimocode/agents), [ZCode](https://zcode.z.ai/en/docs/subagents). ZCode's current [workspace agent implementation](https://github.com/zai-org/ZCode/blob/main/packages/services/src/subagents/subagentMarkdown.ts) supports `.zcode/agents/`; the guide still describes the older user-only Settings UI.

The source agent files declare capabilities in an abstract vocabulary (`tools: ["Read", "Write", "Edit", "Grep", "Glob", "Shell", "MCP"]`), the same way they declare an abstract `modelTier` instead of a model name. `Shell` and `MCP` are **not** tool names in any host; they are placeholders the installer resolves.

Claude Code, Kimi Code CLI and Qwen Code all treat `tools` as a **strict allowlist matched literally against their own tool registry**. Copying the source array into their agent directories therefore silently narrows the subagent instead of describing it:

- `Shell` matches nothing, so the agent loses `Bash` / `PowerShell` (`run_shell_command` in Qwen). `1c-metadata-manager` then cannot run the external-processing toolchain and answers `BLOCKED - toolchain cannot be executed in this session`, even though the skill scripts are installed and work for the parent.
- `MCP` matches nothing, and an allowlist without explicit `mcp__<server>` entries removes **every** MCP tool. `1c-explorer` loses the entire MCP-first chain (graph metadata → code metadata → templates → SSL → docs → ITS) and is left with `Grep` / `Glob`, which makes the "delegate exploration only to `1c-explorer`" rule unachievable.
- Qwen is worse still: its own tool names are snake_case (`read_file`, `write_file`, `run_shell_command`), so **no** entry of the source list resolves and the allowlist grants nothing at all.

For agents that need MCP, enumerating tool names is fragile: an allowlist would have to spell out one `mcp__<server>` entry per configured server, which breaks the moment a project uses the external MCP installation (режим 3, different server ids) or the user adds a server. So the adapters take the other documented route — **omit `tools`, and deny what the source list withholds**. All three hosts inherit the parent session's full tool pool (MCP included) when `tools` is absent, and all three apply `disallowedTools` to that inherited pool.

`agents.frontmatter.toolsToDenylist` declares the mapping, and both installation channels MUST apply it **before** the `keep`/`drop` step:

| Source tool | Claude Code | Kimi Code | Qwen Code |
| --- | --- | --- | --- |
| `Write` | `Write`, `NotebookEdit` | `Write` | `write_file` |
| `Edit` | `Edit`, `NotebookEdit` | `Edit` | `edit` |
| `Shell` | `Bash`, `PowerShell`, `Monitor` | `Bash` | `run_shell_command` |
| `Read`, `Grep`, `Glob`, `MCP` | *(never denied — inherited)* | *(same)* | *(same)* |

A host tool is denied only when **no** source tool that maps to it is granted (`Write` and `Edit` both map to `NotebookEdit`, so granting either keeps it available). The result is written as the comma-separated string all three hosts document, and the field is omitted entirely when nothing is denied.

**Read-only agents and MCP (Claude Code).** Inheriting `MCP` hands a read-only agent the writing MCP tools together with the reading ones: Claude Code has no read/write filter for MCP tools, and its `disallowedTools` takes exact tool names plus the server-level forms `mcp__<server>`, `mcp__<server>__*` and `mcp__*` — no glob on the tool part. The optional `toolsToDenylist.readOnly` block closes that gap for an agent whose source list grants none of `readOnly.whenNoneOf` (`Write`, `Edit`, `Shell`): every entry of `readOnly.deny` is appended to its `disallowedTools`. The Claude Code adapter lists there the state-changing tools of the MCP servers this ruleset installs (by full name), the action-only servers as a whole (`mcp__agent-browser`, `mcp__agent-desktop`) and the built-ins that act outside the session (`EnterWorktree`, `CronCreate`, `RemoteTrigger`). `register_graph_project` is deliberately left out: an older graph image loses its project registry at every restart, and reads fail until it is called. A server the user adds, or a server installed under another id, is not covered — extend the list for it. Server-level entries need Claude Code 2.1.178 or later; older versions ignore them silently.

Example for `1c-explorer` (source `tools: ["Read", "Grep", "Glob", "MCP"]`) under Claude Code:

```yaml
---
name: 1c-explorer
description: "Read-only 1C codebase exploration specialist …"
isSubagent: true
allowParallel: true
disallowedTools: "Write, NotebookEdit, Edit, Bash, PowerShell, Monitor, EnterWorktree, CronCreate, RemoteTrigger, mcp__1c-data-mcp__vcexecutecode, mcp__1c-templates-mcp__remember, …, mcp__agent-browser, mcp__agent-desktop"
---
```

The three read-only agents (`1c-explorer`, `1c-code-reviewer`, `1c-arch-reviewer`) keep an enforced read-only boundary for the built-in tools and for the MCP servers listed in `readOnly.deny`; agents that grant `Write`, `Edit` or `Shell` deny only what their source list withholds.

### OpenCode agents: `tools` array → `permission` object

The source agent files in `content/agents/*.md` declare capabilities as a `tools` **array** (e.g. `tools: ["Read", "Write", "Edit", "Grep", "Glob", "Shell", "MCP"]`). That shape is correct for Cursor and Claude Code, but **OpenCode rejects a `tools` array** — its `tools` field must be an object (`{write: true, ...}`) and is itself deprecated in favour of `permission` (OpenCode v1.1.1+). Copying the raw array into `.opencode/agent/<name>.md` fails OpenCode config validation and **prevents OpenCode from (re)starting**.

When OpenCode is an active tool, the `agents` adapter therefore declares `frontmatter.toolsToPermission`, which both installation channels MUST apply: convert the `tools` array into a `permission` object **before** the `keep`/`drop` step, then drop `tools` (it is absent from `keep`). The mapping is:

| Source tool | OpenCode permission key |
| --- | --- |
| `Read` | `read` |
| `Write`, `Edit` | `edit` |
| `Grep` | `grep` |
| `Glob` | `glob` |
| `Shell` | `bash` |
| `MCP` | *(no key — MCP tools are gated by their own names; leave them enabled by default)* |

Each mapped key granted by the source list is set to `allow`; every mapped key **not** granted is set to `deny`, so read-only agents (`1c-explorer`, `1c-code-reviewer`, `1c-arch-reviewer` — whose source `tools` omit `Write`/`Edit`/`Shell`) end up with `edit: deny` / `bash: deny` instead of silently inheriting OpenCode's permissive default tool set. Example for `1c-developer` (with `SUBAGENT_MODEL_CODING=anthropic/claude-sonnet-5-5` in `.dev.env`; when the parameter is empty the `model` line is omitted entirely and the subagent inherits the parent session's model):

```yaml
---
name: 1c-developer
description: "Expert 1C code developer agent. …"
model: anthropic/claude-sonnet-5-5
permission:
  read: allow
  edit: allow
  grep: allow
  glob: allow
  bash: allow
mode: subagent
---
```

**OpenCode model format.** OpenCode requires the `model` value in `provider/model` form (optional `#variant`, e.g. `anthropic/claude-sonnet-5-5#high`), using the ids shown by `/models` — a bare slug (`opus`, `glm-5.2-max`) does not resolve and an invalid id can make OpenCode reject the config and fail to start. The installer writes `SUBAGENT_MODEL_*` verbatim, so on OpenCode these keys **must** hold `provider/model` ids; the `/economymode` command enforces this when it asks for models. Cursor / Claude Code / Codex use their own bare-slug formats, so `.dev.env` model values are client-specific — set them for the client actually installed.

### Recommend a restart after MCP changes

After the MCP config is written (init / update / add), **recommend that the user restart their AI client** (CLI or IDE). Most clients — OpenCode in particular — read the MCP configuration and agent definitions only at startup, so newly added MCP servers and subagents will not appear in an already-running session until the client is restarted. This recommendation applies to all tools; the PowerShell installer prints it automatically at the end of `init` / `update` / `add` whenever at least one MCP server was configured.

### Offer optional tool installation

When updating an existing project, carry the configured value of `TOOL_WINDOWS_MCP` into `TOOL_AGENT_DESKTOP` if the new key is missing. Preserve an existing new key and all other settings.

After a first rules installation, invoke the `/installtools` procedure as the single tool-setup entry point. On the interactive agent channel, load `content/commands/installtools.md` and present its menu in the same installation task; do not wait for the user to discover the new slash command. On the PowerShell channel, which cannot start an AI slash-command turn, print an explicit instruction to restart the client and run `/installtools`. The procedure must always put the purchased 1C MCP server bundle first and DSH second, then offer Cognee memory, OpenViking memory, EDT-MCP, `agent-browser`, agent-desktop, rtk, Atlassian MCP, and OfficeCLI with descriptions, recommendations, current status, and an explicit install/skip choice. Do not invoke `/installmcp` as a separate post-install branch: the general command owns that question and dispatches to the standalone installer when selected.

On update, compare the pre-update manifest's installed `install*.md` command names with the updated source. Invoke `/installtools` only when at least one installer command is new. The PowerShell channel performs this comparison and prints the new filenames plus the post-restart command; the interactive agent channel performs the comparison and runs the procedure in the same update task. Routine updates with no new tool installer must not open the menu again.

### Remind about MCP servers when the bundle is absent

After a successful `init` **and** after a successful `update`, if the purchased MCP bundle is not detected — no external `install.manifest.json` / `integrations.mcp.mode = "external"`, and `.dev.env` `SUPPORT_KEY` is empty (the rules installer never supplies that key) — print a short reminder in Russian:

> Правила работают наиболее эффективно с MCP-серверами для 1С: https://vibecoding1c.ru/mcp_server
> Комплект уже куплен — `/installtools` или `/installmcp`. Нет комплекта — страница покупки по ссылке. Установщик правил ключ MCP не выдаёт.

Skip the reminder when either signal is present (external install **or** a non-empty `SUPPORT_KEY`). Do not ask for Tilda credentials here — that belongs to `/installmcp` after the user confirms a purchase. The PowerShell installer prints the same text via `Write-McpEffectivenessReminder`. The same reminder is required from `/updaterules` and from `/checkupdates` when 1C MCP tools are not in the current session.

### Recommend DSH after the first install

Recommend DSH once, after a successful first `init`. Skip it on `update`, `add` and a re-init of an installed project, and skip it when `dsh` is selected or DSH is detected (`content/commands/installdsh.md` → *1. Detect*). Text, in Russian:

> Правила лучше всего работают в DSH (DeepSeek Harness) — специализированной сборке для 1С: https://vibecoding1c.ru/harnesses
> Сборка уже куплена — скажите об этом: `/installdsh` войдёт в личный кабинет, скачает DSH и распакует (сборка portable, установка не нужна).

The cabinet login is stored when `memory.md` has the entry `MCP Distribution — vibecoding1c.ru credentials`, which `/installmcp` writes. In that case replace the second line with «Вход в личный кабинет уже задан — DSH можно установить сразу.» and offer the choice **«Установить DSH сразу» / «Позже»**.

- On the interactive agent channel this recommendation is the DSH row of the `/installtools` menu that follows the install. Do not send it as a separate message as well.
- An agent that ran the PowerShell installer presents the same choice in chat.
- When the user says the build is purchased, run `content/commands/installdsh.md`. When they say it is already unpacked, record its folder there (step 7) without downloading.
- Do not ask a separate purchase question, do not repeat the recommendation after a refusal, and never write a download address into the project.

The PowerShell installer prints the same text via `Write-DshRecommendation`.

### Announce the /economymode command

In the final report of a successful `init` — and of an `update` that placed `content/commands/economymode.md` into the project for the first time — include a short note (in Russian): режим экономии оркестратора включается командой `/economymode` — она записывает `ORCHESTRATION=economy` в `.dev.env`, после чего головной агент делегирует исполнение дешёвым субагентам (модели — по ярусам из `SUBAGENT_MODEL_*`), оставляя себе решения, спеки и верификацию; если модели ярусов не заданы, команда предложит выбрать их (профили по бенчу или свои слаги); действует на весь проект, включая новые чаты; выключение — `/economymode off` (правило `orchestrator-economy.md`). The PowerShell installer prints the equivalent announcement automatically.

### Announce the /rulesmodel command

After `init` and the first `update` that places `content/commands/rulesmodel.md`, briefly explain the fallback, current value and `/rulesmodel <модель>`, `auto`, `status` and `off` in Russian. List the installed profiles from `content/rules/model-adaptation.md`, distinguishing `gpt63` (GPT-6.3 Astra) from `gpt6` (6, 6.1, 6.2). Profiles preserve checks and leave the client model, context window and plan unchanged. Лучше всего использовать с DSH.

### External MCP installation (INSTALL.md, режим 3)

When the MCP servers were installed by the MCP vendor distribution's **`INSTALL.md`** in multi-project mode (**режим 3** — `GLOBAL_ROOT` folder, `projects.registry.json`, dynamic per-project ports, two-level mcp.json: global in `%USERPROFILE%\.cursor\mcp.json` + per-project in `<path_code>\.cursor\mcp.json`), the installer must **not** overwrite any tool MCP config with `content/mcp-servers.json` — the static catalog (fixed ids, ports 8000–8008) would break the working per-project layout. The catalog stays authoritative only for **managed** installs.

**Detection (same order as `Detect-ExternalMcp` in `install.ps1`):**

1. User environment variable **`BASESAI_MCP_GLOBAL_ROOT`** (User scope, then process scope).
2. Fallback: **`MCP_GLOBAL_ROOT`** key in the project `.dev.env`.
3. External mode **only if** `<GLOBAL_ROOT>/install.manifest.json` exists. Env signal without the manifest → warn and fall back to managed.

**Artifact resolution — contract first, never hardcode.** Read `install.manifest.json` (`schema_version`, `artifacts`, `consumers`, `resolution`) and resolve all paths from it (placeholders `%USERPROFILE%`, `{global_root}`, `{path_code}`, `{mcp_root}`). A legacy manifest without `schema_version` resolves against the schema-v1 default contract (see `Get-DefaultMcpManifestContract` in `install.ps1`): registry at `<GLOBAL_ROOT>/projects.registry.json`, global servers in `%USERPROFILE%/.cursor/mcp.json`, project servers in `{path_code}/.cursor/mcp.json` (fallback `{mcp_root}/.cursor/mcp.json`). The current project is matched against `registry.projects[]` by `resolution.project_match` (default: normalized `path_code` == workspace root).

**In external mode the agent / installer must:**

- During rules installation/update, **not create, not modify** `.cursor/mcp.json` or any other adapter `mcp.target` — for any tool. Explicit project connection setup uses `/setupmcp` (`content/commands/setupmcp.md`): it may merge selected entries only in the current repository, preserving external global configs, registry/manifest ownership and the registered project's resolved endpoints. This is not permission for the rules installer to render the static catalog in external mode.
- Read the **actual** server ids, urls, and descriptions from the resolved global + project mcp.json files; parse ports **from the `url`** (`localhost:<PORT>`), never from constants. Servers absent from the actual mcp.json are not listed (do not "fill in" from the 1c-rules catalog). Docker container names come **only** from `registry.projects[].containers.*`.
- Generate / refresh the block between `<!-- mcp:install_forme … -->` and `<!-- /mcp:install_forme -->` markers in `USER-RULES.md` with the resolved consumer paths and the actual server tables. Replace only the block; never touch content outside the markers. If the file contains `userModified: mcp:install_forme`, skip the regeneration and warn.
- Record in `.ai-rules.json`: `integrations.mcp` = `{ mode: "external", schemaVersion, contractSource, manifestPath, registryPath, registryProjectId, globalMcpConfig, projectMcpConfig, globalServerIds, projectServerIds, userRulesSection: "mcp:install_forme", detectedAt }`, and set `mcpServers` to `[]` (the external installation owns the server list; the restart recommendation does not apply since no config was rewritten).

**Install order to document for users:** 1) MCP via the distribution's `INSTALL.md` (режим 3; save `BASESAI_MCP_GLOBAL_ROOT` when offered), 2) `1c-rules` init in the project root (`path_code`), 3) restart the AI client. In this order the rules install never breaks the MCP links.

**CLI override:** `install.ps1 init|update -McpMode managed` forces the catalog render even when the external installation is detected; `-McpMode external` requires the external installation and fails fast when the signal or manifest is missing; default `-McpMode auto` detects.

### Always-on layer placement

`AGENTS.md`, `USER-RULES.md`, `memory.md`, and `LLM-RULES.md` always live at the **project root**. This is required: every supported tool (DeepSeek Harness, Cursor, Claude Code, Codex, OpenCode, Kilo Code, Kimi, Qwen, Command Code, Cline, ZCode, MiMo Code, Pi) reads `AGENTS.md` from the project root as its always-on context. Placing them under `.cursor/`, `.claude/` etc. would prevent the tools from picking them up. Qwen additionally gets a minimal `QWEN.md` entry stub that points at `AGENTS.md`.

`AGENTS.md` placement is a readable-copy step with deterministic path rewriting:

1. Read the source `AGENTS.md` from the clone. It is maintained as a human-readable source document with explicit source-repository paths (`content/rules/<name>.md`, `content/agents/<name>.md`, `content/commands/<name>.md`, `content/skills/<rest>`), not as an opaque placeholder-heavy template.
2. Resolve the **canonical artefact layout** per section. For each of `rules`, `agents`, `commands`, `skills`, walk the priority order `cursor → claude-code → kilocode → kimi → qwen → command-code → cline → zcode → mimocode → opencode → codex → pi → copilot → windsurf → roocode → gemini → kiro → yandex → dsh → other` and pick the first active tool whose adapter declares `<section>.copyTo`. The result is, per section, a `(directory, extension)` pair derived by stripping `{name}...` from the `copyTo` template. Record the canonical rules directory in `.ai-rules.json` for diagnostics and update logic; the other sections are recomputed on every refresh from the active tool set.
3. Rewrite the source text by substituting `content/<section>/...` paths with the per-section canonical installed paths so every path in the file resolves to an existing project-local file:
   - `content/rules/<name>.md` → `<rulesDir>/<name>.<rulesExt>` (e.g. `.cursor/rules/<name>.mdc`, `.claude/rules-1c/<name>.md`).
   - `content/agents/<name>.md` → `<agentsDir>/<name>.<agentsExt>` (e.g. `.codex/agents/<name>.toml` when Codex is canonical).
   - `content/commands/<name>.md` → `<commandsDir>/<name>.<commandsExt>` (Codex commands resolve to `.agents/skills/<name>/SKILL.md` when Codex is the only active tool).
   - `content/skills/<rest>` → `<skillsDir>/<rest>` — skills are copied verbatim, so any subpath after `content/skills/` (`SKILL.md`, `docs/<file>.md`, `tools/...`) is preserved untouched.
   - The name regex matches both real names and prose placeholders like `<name>`, so illustrative paths in the body are also rewritten consistently.
4. Write the rewritten text to the project root as `AGENTS.md`. Refresh on update only if the local file is unmodified since the previous installer write (manifest hash matches) — preserve user edits otherwise.
5. If no active tool defines a rules directory (degenerate install set), skip the rewriting step and warn — the source paths are kept as-is so the file at least documents the intended layout.

`USER-RULES.md`, `memory.md`, and `LLM-RULES.md` are created from the templates on first install (or on the first `update` for pre-existing installs) and **never** overwritten thereafter.

### `.dev.env` bootstrap

`.dev.env` is mandatory and must be created at the project root on first install. It is the single source of truth for project parameters across all rules, on-demand instructions, slash commands and subagents — both code-generation parameters (`PREFIX`, `COMPANY`, `DEVELOPER`, `PLATFORM_VERSION`, comment templates, `NEW_OBJECTS_IN`) and infobase connection parameters used by `/loadfrom1cbase`, `/update1cbase`, `/getconfigfiles`, `/deploy-and-test` and the `1c-tester` subagent (`PLATFORM_PATH`, `INFOBASE_KIND`, `INFOBASE_PATH`, `IB_USER`, `IB_PASSWORD`, `EXTENSION_NAME`, `EXPORT_PATH`, `LOG_PATH`, `INFOBASE_PUBLISH_URL`).

Bootstrap procedure:

1. If `.dev.env` already exists at the project root — leave it untouched, just record the entry in `.ai-rules.json` (`template: true`). User values are sacred; only missing keys are appended (`USE_EDT` in step 3, `CODE_OWNER` in step 5, support and `TOOL_*` keys).
2. If missing — copy the defaults from `.dev.env.example`, including `FIX_MAX_RETRIES=3`, then auto-fill what can be detected without asking the user:
   - `PLATFORM_VERSION` ← `CompatibilityMode` from `Configuration.xml` (or `ConfigurationExtension.xml`).
   - `PLATFORM_PATH` ← scan `C:\Program Files\1cv8\<version>\bin\1cv8.exe` (and `(x86)`) for the highest installed version that matches or exceeds `PLATFORM_VERSION`.
   - `PREFIX` ← `NamePrefix` from `ConfigurationExtension.xml` when the project is an extension.
3. In interactive mode (agent channel, or PowerShell installer without `-NonInteractive`) — ask the required one-time project-choice question `Используется ли в этом проекте 1C:EDT?` and persist `USE_EDT=true|false`. This is an install-time selection, not a task-time prompt. Also offer a one-time setup prompt for the **highly-desirable** fields that the user is most likely to need: `INFOBASE_PATH` (критично для `/update1cbase`, `/getconfigfiles`, `/loadfrom1cbase`, `/deploy-and-test`), `INFOBASE_PUBLISH_URL` (критично для UI-тестирования через `1c-tester`), and the defaulted `INFOBASE_KIND`, `IB_USER` / `IB_PASSWORD` (empty = no authentication, the `/N` / `/P` flags are simply omitted — fully valid for dev / test infobases), `LOG_PATH` (empty = `$env:TEMP\1cv8.log` / `$TMPDIR/1cv8.log` — fully valid), `SUBAGENT_MODEL_CODING` / `SUBAGENT_MODEL_ANALYSIS` / `SUBAGENT_MODEL_LIGHT` (empty = the AI client's default model; a benchmark-based profile picker fills all three at once; used to resolve the agents' `modelTier` — see *Lean placement*, step 4). Each ordinary parameter prompt must have an obvious "skip" option — **leaving any of them empty is always valid**, it just means the corresponding command will use the documented default (`IB_USER` / `IB_PASSWORD` / `LOG_PATH` / `SUBAGENT_MODEL_*`), ask later when it is actually invoked (`INFOBASE_PATH`), or silently skip UI tests (`INFOBASE_PUBLISH_URL`). Advisory fields (`PREFIX`, `COMPANY`, `DEVELOPER`) may also be offered with the same skip choice, but they MUST NOT be re-asked on every task per `content/rules/dev-standards-env.md → "Advisory parameters"`. The suggested answer follows the working tree: an EDT project (a directory with `.project` and `DT-INF/` or `src/Configuration/Configuration.mdo`, at the root or in a subdirectory) and no Designer dump → `true`, otherwise `false`; with both formats present suggest `false` and name the EDT path. In `-NonInteractive`, write that suggested value and say it can be changed later; no field may block installation. **The EDT question belongs to the creation of `.dev.env` only.** When the file already exists but predates the key (update / add), append the value suggested by the tree **without asking** — on such a run it would be the single interactive question of an otherwise unattended pass — and report it in one line: the EDT path for `true`, both formats when they coexist, otherwise that no EDT project was found and that `/installtools` or `/install-edt-mcp` will ask and persist `true`.
4. **Set `AGENT_MODEL` only when creating `.dev.env`.** In the agent channel use your known parent model’s slug per `content/rules/model-adaptation.md` without asking (GPT-6.3 Astra → `gpt63`, GPT-6/6.1/6.2 → `gpt6`). Unknown or unsupported → empty. Honour explicit `off`. PowerShell `init` offers a picker or accepts `-AgentModel`. With `-NonInteractive` alone it leaves the value empty. Never replace an existing setting on init, add or update, including `off`. Subagent tiers are independent.
5. **Ask who owns the code (`CODE_OWNER`) — an install-time selection with one exception.** Ask it while creating `.dev.env` **and** on update / add / init when the existing `.dev.env` has no `CODE_OWNER` key: this is the one question an update asks, because the owner changes how agents edit code (semantics — `content/rules/dev-standards-env-process.md → CODE_OWNER`). Explain both answers explicitly, with `user` as the default:
   > Кто владелец кода проекта? От ответа зависит, чьим правилам агент следует при правках.
   > 1. **Пользователь (по умолчанию).** Правила задаёте вы: агент следует архитектуре и соглашениям, которые уже есть в коде, меняет только то, что нужно задаче, а о посторонних проблемах сообщает.
   > 2. **Модель.** Правила устройства кода задаёт агент: он ведёт собственный код проекта как владелец, по ходу задачи объединяет дублирующийся код и исправляет связанную структуру. Правок и расхода токенов заметно больше, итоговый diff нужно просматривать внимательнее.
   >
   > В обоих случаях типовой код поставщика, обязательные проверки и подтверждение опасных действий не меняются.

   Persist `CODE_OWNER=user|agent`; Enter or an unclear answer means `user`. When nobody can answer (`-NonInteractive`, an unattended agent run), write `user` and say in one line that `CODE_OWNER=agent` in `.dev.env` hands the design to the agent. A present key — empty or invalid included — is never re-asked or rewritten.
6. In non-interactive mode (`-NonInteractive` / agent without ability to ask) — leave non-detected critical fields empty and emit a clear WARNING listing them. Do not block installation.
7. Write the file to the project root and record it in `.ai-rules.json` with `template: true` so the file is never overwritten by subsequent updates.

The legacy `infobasesettings.md` file (used by earlier versions of `/loadfrom1cbase`, `/update1cbase`, `/deploy-and-test`, `1c-tester`) is no longer supported. If you find it during install or update, migrate its values into `.dev.env` (key names match; convert markdown/list entries to `KEY=value`), preserve any existing `.dev.env` values unless the legacy value fills an empty key, and delete `infobasesettings.md` only after a successful migration.

### Optional first source dump

After the first successful installation, read the resulting `.dev.env`. When `INFOBASE_PATH` is filled and the project has no 1C sources, offer once:

> В проекте пока нет исходников 1С, но в `.dev.env` указана информационная база. Выгрузить из неё исходники сейчас? Можно пропустить и продолжить работу с установленными правилами.

Choices: **«Выгрузить» / «Пропустить»**; an empty response or no interactive input means skip. The install request and `-AssumeYes` are not consent to connect to the infobase. Reuse an explicit answer already given in this installation; do not ask again after a refusal. Do not repeat on `update`, `add`, re-init, or an ordinary task. Missing connection settings do not trigger this offer or block installation.

"No sources" is about project sources, not a literally empty directory: `.git`, rules, `.dev.env`, README and OpenSpec scaffolding do not count. Check the project and configured `EXPORT_PATH` / `EXTENSIONS_PATH` for `Configuration.xml`, `ConfigurationExtension.xml`, `ConfigDumpInfo.xml`, `.bsl` and EDT `.mdo` files. Ignore installed AI-tool directories and dependencies; a partial dump also counts as existing sources. An unreadable or linked source tree is not proof of emptiness.

On acceptance, follow `content/commands/loadfrom1cbase.md` in `full` mode, resolving main vs the configured extension through `content/rules/extension-workspace.md`. Show the source target and destination without credentials. Reuse configured source paths. For a new layout with empty paths, choose and persist `EXPORT_PATH=src/cf` for main, or `EXTENSIONS_PATH=src/cfe` for a named extension. Keep user files intact; a populated destination requires the command's safe-destination handling. EDT uses its separate XML-export workflow. This offer requests configuration **source files**, not a `.dt` data backup or a database update.

On refusal, finish installation and mention `/loadfrom1cbase full` as the later entry point. A failed or unavailable export does not roll back or invalidate the installed rules: report installation and export separately. The exported sources are user-owned and must not enter `manifest.files`.

The interactive Windows PowerShell installer calls the bundled `db-dump-xml.ps1 -Mode Full` for a simple empty destination. EDT and other cases needing target selection are handed to the agent command. `-NonInteractive` and `-AssumeYes` skip the export and print the later command. **An agent using those flags or the marketplace wrapper must still present the choice in chat after successful first installation**, unless already answered; an unattended shell cannot collect the user's answer. On acceptance, use the installed command rather than reinstalling rules.

### Update / add / remove

- **Update** — re-read the source clone, re-place all managed files, refresh `AGENTS.md` (template substitution against the current active tool set, idempotent on repeated updates). The `userModified` contract is **uniform across every placement branch** — artefact files (rules / agents / commands), managed MCP configs (`.mcp.json` / `.kilo/kilo.json` / …; OpenCode configs are always user-owned), the `entry` file (`CLAUDE.md`), and individual skill files: any file whose on-disk hash diverges from the recorded `installedHash` is flagged `userModified` and **preserved untouched**, never silently overwritten. In particular, a user who trimmed or reformatted the MCP server list keeps that trim across updates (the full catalogue is not silently restored), and a customised `CLAUDE.md` or edited skill file survives. The update report explicitly lists which files were **left at their previous version** so "Update complete" never hides a stranded file.
  - **Escape hatch** — OpenCode configs are excluded from managed files and remain untouched. For managed files, `-Force` overwrites every drifted file with the shipped version ("take theirs"); `-ForcePaths <path>[,<path>…]` (comma-separated, implies `-Force`) restricts the overwrite to specific files (exact path or `*`/`?` wildcard, e.g. `.claude/skills/*`), leaving all other user edits intact. The list also works as one string through `powershell -File … -ForcePaths "a,b"`; a leading `./` and an absolute path inside the project are accepted, and a pattern that matches no managed path is reported. This is the supported way to pull updates into a file that drifted (including files mis-flagged by an older installer build) without hand-editing `.ai-rules.json`.
  - **Skill files** are synced per-file rather than wiped-and-recopied: shipped files are refreshed, files dropped from the source are pruned, user-modified skill files are preserved, and files the user added into the skill directory themselves (never tracked by us) are always kept.
  - As part of update / add, append the missing `.dev.env` keys per *`.dev.env` bootstrap*; a missing `CODE_OWNER` is asked (step 5) whenever the user can answer, never silently defaulted.
  - As part of update, **migrate** managed files out of the retired rules directories and drop their manifest entries, never losing an edit and never asking. An unchanged copy (hash = `installedHash`) is deleted. A modified copy from `.claude/rules/` moves to `.claude/rules-1c/` with its manifest entry flagged `userModified`; when a different edited or untracked file already sits there, the legacy copy is saved beside it as `<name>.md.legacy`. A modified copy in the old `.ai-rules/rules/` mirror stays in place, untracked, and the user is told to carry the edits over. Only `-Force` / `-ForcePaths` on the old or the new path discards an edit. Untracked personal files are never touched.
  - As part of update (and re-init), **migrate** earlier Codex placements: commands tracked as `~/.codex/prompts/<name>.md` (deprecated custom prompts, not shown by Codex Desktop) and skills tracked under `.codex/skills/` (a folder Codex does not scan). Delete each unchanged copy and drop its manifest entry; keep an edited copy on disk, drop its entry and tell the user. Never delete the prompts directory itself or anything untracked.
- **Re-init** — `init` over an existing `.ai-rules.json` keeps every tool in its `tools`: requested or detected tools are merged into the list, the same as `add`, and the installer names the kept ones. Never replace the list, or the next update re-places only the new tool and the other tools' copies drop out of the manifest stale. A tool is dropped only by `remove <tool>`.
- **Release version** — `version` and `toolVersions.<tool>` hold the release commit sha of the source: `git rev-parse HEAD` of a clone, else the sha in `.ai-rules-release` at the source root (filled by `git archive` / GitHub ZIP through `export-subst`; a bundler such as the DSH build writes it), else `local`. Never `git describe` output: `/checkupdates` compares the sha with the GitHub `HEAD`. Each managed copy also records `sourceHash`, the short hash of the source file it was placed from. `doctor` warns about a tool outside `tools` that still owns files or a `toolVersions` key, untracked copies in the folder of such a tool, a `toolVersions` value other than `version`, copies of one source whose `sourceHash` differs between tools, and a non-sha `version`.
- **Add `<tool>`** — same as init but for one additional tool only; merge into the existing manifest. After adding, refresh `AGENTS.md` against the **full** active tool set — the canonical rules dir may shift if the new tool has higher priority.
- **Remove `[<tool>]`** — delete files this tool owns according to the manifest. Manifest entries carry an `owners` list because two tools may intentionally share one path (currently Claude Code and OpenCode share `.claude/skills/`; Codex shares `.agents/skills/` with Kimi Code, Pi and Command Code); removing one owner keeps the file until the last owner is removed. With no tool argument — delete every managed file and the manifest itself (the user keeps the placed-once templates — `USER-RULES.md`, `memory.md`, `LLM-RULES.md`, `.dev.env` — plus OpenSpec content, all OpenCode JSON/JSONC configs and any `*.bak.md`).

### Anti-patterns observed in the wild — do not repeat

Failures from past agent-driven installs that the protocol explicitly forbids:

- **Installing into the CLI's global config directory.** Symptom: files copied to `~/.config/<tool>/`, `~/.codex/`, `~/.claude/`, `~/.opencode/` or `%APPDATA%\…\<tool>\`. See *Project root is mandatory — no global installs* above.
- **Inventing directory names instead of reading the adapter.** The on-disk layout per tool is **only** what `adapters/<tool>.yaml` declares under `rules.copyTo`, `agents.copyTo`, `commands.copyTo`, `skills.copyTo`, `mcp.target`. Do not paraphrase: Kilo uses `.kilo/commands/` and `.kilo/agents/` (plural) — never `.kilo/command/` / `.kilo/agent/` (singular). The strings `commands`, `agents` are part of the targeted CLI's lookup contract.
- **Overwriting an externally-managed MCP config with the static catalog.** Symptom: after installing the rules, `.cursor/mcp.json` of a project set up via the MCP distribution's `INSTALL.md` (режим 3) suddenly points at ports 8000/8006 instead of the project's registry-assigned ports (8200/8206, …), and the MCP tools stop responding. The MCP phase MUST run the external-installation detection first (see *External MCP installation (INSTALL.md, режим 3)* above) and skip rendering when `BASESAI_MCP_GLOBAL_ROOT` + `install.manifest.json` are present. `content/mcp-servers.json` is a default catalog for managed installs, not a source of truth that may overwrite a working configuration.
- **Deleting or replacing an existing OpenCode config.** A previous installer deleted `.opencode/opencode.json` and regenerated root `opencode.json` from the catalog, losing user MCP servers, URLs, headers and other settings. Preserve existing JSON/JSONC configs at both locations byte-for-byte, including on forced updates and removal. The root target in the adapter is only the default for a fresh config, not permission to relocate an existing one.
- **Injecting unknown keys into an OpenCode MCP entry (`description`, `connection_id`, …).** OpenCode validates each entry with a strict schema; an extra key makes it reject the whole config and load no servers. Emit only the documented keys: `{ type: "remote", url, enabled }` / `{ type: "local", command, enabled, environment? }`.
- **Cherry-picking which skills to copy.** Symptom: some skills (often the non-1C-domain ones — `caveman`, `prompt-enhancer`, `handoff`) missing from the tool's skills directory because the agent decided they were "not 1C". The protocol copies **every** folder under `content/skills/` verbatim in one directory copy; there is no per-skill relevance judgement at install time.
- **Emitting a Claude Code HTTP MCP entry without `"type": "http"`.** Claude Code's `.mcp.json` requires an explicit `"type": "http"` on every remote (URL-based) server; without it the current Claude Code (VS Code extension and CLI) silently does not load the server and it never appears in the tool list. Emit `{ "type": "http", "url": … }` (optionally `headers`), and do **not** copy the Cursor-only `connection_id` / `description` keys into the Claude Code config — they are not part of its schema. Local servers use `{ "command", "args", "env" }`.
- **Writing Kilo MCP into the legacy `.kilocode/mcp.json` with the `mcpServers` dictionary.** Current Kilo CLI / Kilo Code (v7.x+) does not read that file — MCP must go into `.kilo/kilo.json` (per `adapters/kilocode.yaml > mcp.target`) under the top-level `mcp` key with per-server entries `{ "type": "remote"|"local", "url"|"command": …, "enabled": true }` (see https://kilo.ai/docs/automate/mcp/using-in-cli). Writing the legacy shape silently disables MCP discovery; `/mcps` shows an empty list and agent tool calls fail because no MCP tools are exposed. The installer deep-merges only the `mcp` key into `.kilo/kilo.json`, so user-added `instructions` / `skills.paths` / `permission` keys in that file are preserved across `update`.
- **Writing Qwen HTTP MCP with `url` instead of `httpUrl`.** In `.qwen/settings.json`, `url` is SSE-only; streamable HTTP servers require `httpUrl`. The installer deep-merges only the `mcpServers` key (`mcp.mergeKey: mcpServers`) so other settings survive.
- **Dumping on-demand rules into Cline `.clinerules/`.** Cline eagerly loads every `.md` / `.txt` there into every chat. On-demand rules go under `.cline/rules-1c/` and are referenced from `AGENTS.md`. Do not invent a project MCP file for Cline — MCP is global-only (`~/.cline/mcp.json` / `cline_mcp_settings.json`).
- **Dumping on-demand rules into Claude Code `.claude/rules/`.** Claude Code (v2.0.64+) recursively discovers every `.md` there and loads each rule without `paths` frontmatter into context at session start — the whole on-demand set becomes always-on (~130k tokens per request), defeating the ruleset's lazy-load design. On-demand rules go under `.claude/rules-1c/` (per `adapters/claude-code.yaml`) and are referenced from `AGENTS.md`; the `update` flow removes managed leftovers from `.claude/rules/` while keeping any user-authored files there.
- **Inventing MCP or a subagent folder for Pi.** Pi has no built-in MCP and no project agents directory; place skills under `.pi/skills/` and map commands to `.pi/prompts/`.
- **Dumping the whole `1c-rules` repo into the project as a vendor subfolder.** Symptom: `./1c-rules/AGENTS.md`, `./1c-rules/content/...` appearing under the project / config directory and being referenced from the tool's entry config. The protocol places files **per section** at the adapter's `copyTo` targets; the source clone is only a staging area outside the project. Vendoring the source tree leaves `AGENTS.md` with unrewritten `content/...` paths and the tool with no skill discovery.
- **Hand-rolling frontmatter transforms with `node -e` / inline scripts.** Symptom: ad-hoc one-liners that only convert `modelHint → model` and forget `frontmatter.drop` / `addIf` rules. Use the adapter operations as a whole (read the YAML once, apply `keep` / `drop` / `rename` / `addIf` / `toolsToPermission` in one pass, write back) or run `install.ps1`, which already implements them.
- **Copying the abstract `tools` array into `.claude/agents/`, `.kimi-code/agents/`, `.qwen/agents/`, `.cursor/agents/`, `.commandcode/agents/`, `.zcode/agents/` or `.mimocode/agents/`.** Symptom: the subagent cannot run the toolchain or access MCP, the host rejects its configuration, or the read-only boundary is missing. Cause: `Shell` and `MCP` are the ruleset's abstract vocabulary; each host needs its own tool names and permission format. Fix: apply the adapter's `toolsToDenylist`, `toolsToFlag` or `toolsToPermission` together with its other frontmatter operations (or run `install.ps1 update -ForcePaths .claude/agents/*` for the affected directory). **Deleting the `tools` line alone is not the fix:** Command Code then exposes no tools; hosts that inherit tools can lose the read-only boundary of `1c-explorer`, `1c-code-reviewer` and `1c-arch-reviewer`. Command Code requires `tools: "*"` plus its native denylist; MiMo Code requires a `permission` object. Cursor ignores the array, so its read-only agents require `readonly: true`. The gate in step 11 / `Assert-AgentToolVocabulary` catches leftover abstract arrays.
- **Copying OpenCode agents without `toolsToPermission`.** Symptom: after `/updaterules` or an agent-channel install, OpenCode fails to start with `Configuration is invalid at .opencode/agent/<name>.md` → `Expected object | undefined, got ["Read",…] tools`. Cause: `content/agents/*.md` was copied into `.opencode/agent/` verbatim (Cursor-style `tools` array). Fix: apply `adapters/opencode.yaml → agents.frontmatter.toolsToPermission` (or `install.ps1 update -ForcePaths .opencode/agent/*`) so the installed file has a `permission` object and no `tools` array. The post-place gate in step 10 / `Assert-OpenCodeAgentFrontmatter` exists specifically to catch this.
- **Hooking up the tool entry config (`kilo.jsonc`, `.codex/config.toml`, `claude_desktop_config.json`, …) by hand.** The tool entry is whatever the adapter declares (e.g. `AGENTS.md` at the project root for tools that read it, the rendered MCP file at `mcp.target`). Do not add custom `instructions` / `skills.paths` arrays pointing at the staging clone — they bypass adapter-rewritten paths.
- **Skipping `AGENTS.md` rewriting, `.dev.env` bootstrap, OpenSpec scaffold, or `.ai-rules.json` manifest.** All four are mandatory steps of the lean sequence. An install that completes without them is incomplete and will fail later updates / diagnostics.
- **Using `Invoke-Expression` on the raw `install.ps1` URL** — see *Do NOT pipe `install.ps1` into `Invoke-Expression`* below.

### Confirm before destructive actions

If a target file already exists with user modifications (different from any prior managed copy), ask the user before overwriting. Default for ambiguous cases — keep the user's version. The legacy rules migration (*Update* above) never deletes a modified file.

### Important constraints

- **Do not edit `AGENTS.md` directly** in the project — it is refreshed on every update from the source `AGENTS.md` when safe.
- **Do not modify `USER-RULES.md`, `memory.md`, or `LLM-RULES.md`** outside the migration markers — they belong to the user/project (`LLM-RULES.md` is maintained solely by the `/evolve` command).
- **Manifest is authoritative** — if `.ai-rules.json` exists, trust it for "what is currently managed". A file not in the manifest is a foreign file: record it under `foreignFiles`, do not touch it.
- **Skip-if-exists for OpenSpec** — never overwrite specs or change proposals.

## PowerShell fallback (`install.ps1`)

If the agent cannot do the placement (no FS access, restricted environment, CI run), use the PowerShell channel:

```powershell
git clone https://github.com/comol/ai_rules_1c.git $env:TEMP\1c-rules
& $env:TEMP\1c-rules\install.ps1 init -Source $env:TEMP\1c-rules
```

The script implements the protocol above. Notes:

- `-Source` accepts a local path or a Git source URL (`https://...`, `git@...`, or a value ending with `.git`). URL sources are cloned into the installer's cache before placement.
- Run from the **project root**; the script writes there.
- Commands: `init` / `update` / `add <tool>` / `remove [<tool>]` / `doctor` (read-only diagnostic, including the `Agent hooks` section verifying manifest-recorded hooks against tool settings) / `eject` (delete the manifest, leave files in place). `init`, `add`, and `update` no longer print the internal `Checked / Ok / Skipped / Violations` summary table.
- Flags: `-Tools cursor,claude-code,kimi` (explicit list), `-NonInteractive` (auto-resolve prompts), `-AgentModel gpt63` (optional initial fallback on `init`, accepts a supported name or `off`), `-AssumeYes` (answer yes to confirmations but still pause on destructive conflicts unless `-NonInteractive` is also set), `-Force` (on `update`: overwrite user-modified files with the shipped version), `-ForcePaths <path>[,<path>…]` (on `update`: restrict the overwrite to the listed project-relative paths, comma-separated; exact match or `*`/`?` wildcard; implies `-Force`), `-McpMode auto|managed|external` (MCP phase behaviour — see *External MCP installation* above; default `auto` detects an external installation and leaves MCP configs untouched when found).

### Agent recovery after an incomplete PowerShell install

This is an **explicit recovery path**, not a routine post-install test. Use it only when the user reports that `install.ps1` exited with an error, says that files are missing, or provides a failing `doctor` result. Do not run it automatically after a successful install.

1. Resolve the project root and rules source by the normal agent protocol; never guess either path. If the script is available, run `install.ps1 doctor -ProjectRoot <root>` once as a read-only inventory. Otherwise inspect `.ai-rules.json` and the managed paths it names.
2. If no valid `.ai-rules.json` exists, ownership and the intended adapter set are unknown: use the normal agent-driven `init` protocol instead of reconstructing a partial installation from directory names.
3. With a valid manifest, repair **only missing managed files and incomplete generated entry points**. Use the manifest's active tools / owners plus their `adapters/*.yaml`; apply the same frontmatter and path transforms as a normal install. A present file whose hash differs from `installedHash` is user-modified, not missing — preserve it unless the user explicitly authorizes replacement. Preserve every foreign file and never use broad `-Force` as a recovery shortcut.
4. Update a repaired manifest entry only after the target file has been placed and its installed hash has been computed. Do not mark a failed copy as installed. Keep `.dev.env`, `USER-RULES.md`, `memory.md`, `LLM-RULES.md`, existing OpenSpec content, and externally managed MCP configs under their normal preservation rules.
5. Run `doctor` once after the repair when the script is available. Report restored paths, preserved user-modified paths, and unresolved failures. Do not claim recovery from file presence alone when the adapter gate still fails.

### Do NOT pipe `install.ps1` into `Invoke-Expression`

`install.ps1` declares `[CmdletBinding()]` and `param(...)` at the top. These are valid only at the top of a `.ps1` file executed as a script — they are **not** valid inside `Invoke-Expression` (`iex`) of raw text. The following one-liners will fail with `Unexpected attribute 'CmdletBinding'` / `Unexpected token 'param'` and **must not be used**:

```powershell
# WRONG — will throw "Unexpected attribute 'CmdletBinding'"
iex (irm https://raw.githubusercontent.com/comol/ai_rules_1c/main/install.ps1)
iex "$(irm https://raw.githubusercontent.com/comol/ai_rules_1c/main/install.ps1) init"
```

Always run the script as a local file. If a no-`git` environment forces a one-liner, use a script block — it preserves `param(...)` semantics — but the script still needs a resolvable `-Source` value:

```powershell
$tmp = Join-Path $env:TEMP '1c-rules'
git clone https://github.com/comol/ai_rules_1c.git $tmp
& ([scriptblock]::Create((Get-Content "$tmp\install.ps1" -Raw))) init -Source $tmp
```

Do not execute raw script text from GitHub with `Invoke-Expression`; download or clone the repository first so `install.ps1` can read `content/` and `adapters/`.

## File ownership

- `AGENTS.md` — copied from the readable source `AGENTS.md` with per-section path rewriting (see *Always-on layer placement* above) and refreshed on every update when safe. The shipped file points at `content/<section>/...` paths in the source repo; the installed file in the project root points at the active tool's installed paths (e.g. `.cursor/rules/...mdc`, `.claude/skills/...`, `.kilo/agents/...`) so every link resolves to an existing project-local file. **Do not edit it directly** — your edits may be overwritten on the next update if the file is still installer-managed and unmodified.
- `USER-RULES.md` — created empty by the installer on first install and **never** overwritten thereafter. Project- or team-specific conventions go here.
- `memory.md` — project memory file at the project root. Created on first install and not overwritten by the installer.
- `LLM-RULES.md` — agent-maintained self-improvement rule layer at the project root, written only by the `/evolve` command with per-entry user approval (precedence and capture discipline — `AGENTS.md → Rules self-improvement`). Created on first install (template) and **never** overwritten by the installer.
- `.dev.env` — single source of truth for project parameters (code generation + infobase connection + web-publish URL for tests). Created on first install with auto-detected values where possible (PLATFORM_VERSION, PLATFORM_PATH, PREFIX) and prompts for the rest in interactive mode. **Never** overwritten by the installer; gitignored by default.
- On-demand rule files — placed under each active tool's `rules.copyTo` directory (`.dsh/rules-1c/*.md`, `.cursor/rules/*.mdc`, `.claude/rules-1c/*.md`, `.kilo/rules-1c/*.md`, `.kimi-code/rules-1c/*.md`, `.qwen/rules-1c/*.md`, `.commandcode/rules-1c/*.md`, `.cline/rules-1c/*.md`, `.zcode/rules-1c/*.md`, `.mimocode/rules-1c/*.md`, `.pi/rules-1c/*.md`, `.codex/rules/*.md`, `.opencode/rules/*.md`, `.ai-agent/rules/*.md` for `other`). Claude Code / Kilo / Kimi / Qwen / Command Code / Cline / ZCode / MiMo Code / Pi intentionally use `rules-1c` (or an equivalent non-eager path) rather than directories that auto-load every file into every chat; Claude Code (v2.0.64+) auto-loads every `.md` under `.claude/rules/` at session start, and Cline in particular must **not** receive the full on-demand set under `.clinerules/`. All copies contain the same authoritative text; per-tool frontmatter differs (e.g. Cursor keeps `globs`/`alwaysApply`; `other` keeps only the minimum portable subset `description` + `alwaysApply`). `AGENTS.md` references one canonical directory — the highest-priority active tool's. Other active tools' rules dirs are still populated for their own discovery or explicit path loading.
- `content/agents/*.md` — full role descriptions and prompts for the 13 specialized subagents. Source file names use short names such as `developer.md` / `explorer.md`; the installed agent id is defined by each file's frontmatter. Each AI tool discovers them from its own agents directory after install.

## USER-RULES.md

AI agents read `USER-RULES.md` together with `AGENTS.md`, so anything added there becomes part of the always-on context.

Typical contents:

- Project- or team-specific conventions and review rules.
- `@-imports` of supplementary files maintained in tool-native locations, for example:

  ```markdown
  @.cursor/rules/<your-rule>.mdc
  @.claude/agents/<your-agent>.md
  ```

The installer detects foreign (user-authored) files and records them in `.ai-rules.json` under `foreignFiles`, but it does **not** modify `AGENTS.md` or `USER-RULES.md` to reference them — such imports must be added manually to `USER-RULES.md`.

## Migration on first install

If at first install the project already had an `AGENTS.md` or `CLAUDE.md` with custom content, the installer renames those files to `AGENTS.md.bak.md` / `CLAUDE.md.bak.md` and inlines their original content into `USER-RULES.md` between migration markers. If the default backup name already exists, a numeric suffix is added instead of overwriting it. The migrated block should be reviewed: keep what is needed and remove the rest.

## Migration from earlier `1c-rules` versions

Earlier versions of `1c-rules` created a shared `.ai-rules/rules/` mirror at the project root. The current version no longer creates it — on-demand rules live under the active tool's directory and `AGENTS.md` is rendered to point there. On `update`, the installer removes the unchanged files of the legacy mirror. Files with manual edits stay in `.ai-rules/rules/`, no longer managed: the installer lists them so the edits can be carried over.

## OpenSpec workspace

The project ships an [OpenSpec](https://github.com/Fission-AI/OpenSpec) workspace at the repository root. The `1c-rules` installer scaffolds it unconditionally on first install (skip-if-exists; existing files are never overwritten) and records the result in `.ai-rules.json` under `integrations.openspec`.

OpenSpec slash commands (`/opsx:propose`, `/opsx:apply`, `/opsx:archive`, `/opsx:explore`, `/opsx:sync`, `/opsx:update`) and the matching SKILLs are placed automatically by the `1c-rules` installer for every active tool from a bundled snapshot of `openspec init` output (see `content/openspec-bundle/`); no `npm` and no OpenSpec CLI are required at install time. The snapshot's CLI version is recorded in `.ai-rules.json` under `integrations.openspec.artifactsBundleVersion` and is refreshed whenever `1c-rules` is updated.

Bundles are shipped for `cursor`, `claude-code`, `codex`, `opencode`, `kilocode`. The adapters `kimi`, `qwen`, `command-code`, `cline`, `zcode`, `mimocode`, `pi`, `dsh`, and `other` currently have no OpenSpec command bundle — users continue to read `openspec/specs/` and `openspec/changes/` directly (and invoke OpenSpec workflows through installed OpenSpec skills where the tool exposes them). Skipped bundles are recorded in `.ai-rules.json` under `integrations.openspec.bundleSkipped` for transparency.
