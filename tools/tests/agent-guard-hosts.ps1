#Requires -Version 5.1
<#
.SYNOPSIS
    1C safety hooks in every covered agent (COM-5064).
.DESCRIPTION
    For each host the exact registered hook command (installer config or plugin
    manifest) receives that host's native stdin payload:
      - a dangerous 1C command is denied in the host's own decision format;
      - an ordinary command passes;
      - the completion gate still blocks "done" after an unverified BSL write
        (hosts with a stop event).
    Plugin hooks act only in a project with installed ai_rules_1c and stay silent
    when the installer already registered project hooks for the same host.
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$RepoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$Installer = Join-Path $RepoRoot 'install.ps1'
$PluginDir = Join-Path $RepoRoot 'plugins\1c-rules'
if (-not (Get-Command node -ErrorAction SilentlyContinue)) { throw 'Node 18+ is required for agent hook regressions.' }
$Work = Join-Path ([IO.Path]::GetTempPath()) ('agent-guard-hosts-' + [guid]::NewGuid().ToString('N'))
$Source = Join-Path $Work 'source'
$Project = Join-Path $Work 'project'
$Plain = Join-Path $Work 'plain'
$Utf8 = New-Object Text.UTF8Encoding $false
$script:Passed = 0

$Dangerous = @(
    'git clean -fdx src/cf',
    'taskkill /F /IM 1cv8.exe',
    "& 'C:\Program Files\1cv8\8.3.25\bin\ibcmd.exe' infobase restore --db-path=C:\ib backup.dt",
    'Remove-Item C:\ib\1Cv8.1CD',
    '1cv8.exe DESIGNER /F C:\ib /ConfigurationRepositoryUnbindCfg -force',
    'rac infobase --cluster=abc drop --infobase=def --drop-database',
    '1cv8.exe DESIGNER /F C:\ib -ConfigurationRepositoryUnbindCfg',
    '1cv8.exe DESIGNER /F C:\ib /ConfigurationRepositoryUnLock /force',
    '1cv8.exe DESIGNER /F C:\ib -ConfigurationRepositoryUnLock -force',
    '1cv8.exe DESIGNER /F C:\ib /ManageCfgSupport /DisableSupport',
    '1cv8.exe DESIGNER /F C:\ib -ManageCfgSupport -disableSupport',
    '1cv8.exe DESIGNER /F C:\ib -RestoreIB backup.dt',
    '1cv8.exe DESIGNER /F C:\ib -EraseData'
)
$Ordinary = 'git status'

function Write-Fixture([string]$Path, [string]$Text) {
    [void][IO.Directory]::CreateDirectory((Split-Path $Path -Parent))
    [IO.File]::WriteAllText($Path, $Text, $Utf8)
}
function Assert-True($Condition, [string]$Message) { if (-not $Condition) { throw $Message } }
function Pass([string]$Name) { $script:Passed++; Write-Host "OK  $Name" }
function Read-Json([string]$Path) { return ([IO.File]::ReadAllText($Path) | ConvertFrom-Json) }

function Invoke-Installer([string]$Root, [string[]]$Arguments) {
    $log = Join-Path $Work ('install-' + [guid]::NewGuid().ToString('N') + '.log')
    $null | & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $Installer @Arguments `
        -ProjectRoot $Root -Source $Source -NonInteractive -McpMode managed *> $log
    if ($LASTEXITCODE -ne 0) { throw "Installer failed: $([IO.File]::ReadAllText($log))" }
}

function New-SourceFixture {
    [void][IO.Directory]::CreateDirectory($Source)
    Copy-Item -LiteralPath (Join-Path $RepoRoot 'adapters') -Destination $Source -Recurse
    [void][IO.Directory]::CreateDirectory((Join-Path $Source 'plugins\1c-rules'))
    Copy-Item -LiteralPath (Join-Path $PluginDir 'hooks') -Destination (Join-Path $Source 'plugins\1c-rules') -Recurse
    Write-Fixture (Join-Path $Source 'AGENTS.md') '# Rules: content/rules/probe.md'
    foreach ($file in @('USER-RULES.md', 'memory.md', 'LLM-RULES.md')) { Write-Fixture (Join-Path $Source $file) "# $file" }
    Write-Fixture (Join-Path $Source '.dev.env.example') "EXPORT_PATH=`nINFOBASE_PATH=`nUSE_EDT=false`nCODE_OWNER=user`n"
    Write-Fixture (Join-Path $Source 'content/mcp-servers.json') '{"servers":[]}'
    Write-Fixture (Join-Path $Source 'content/rules/probe.md') "---`ndescription: Probe`nalwaysApply: false`n---`n# Probe"
    Write-Fixture (Join-Path $Source 'content/agents/probe.md') "---`nname: probe`ndescription: Probe`ntools: [Read]`n---`n# Probe"
    Write-Fixture (Join-Path $Source 'content/commands/probe.md') "---`ndescription: Probe`n---`n# Probe"
    Write-Fixture (Join-Path $Source 'content/skills/probe/SKILL.md') "---`nname: probe`ndescription: Probe`n---`n# Probe"
}

function Invoke-HookCommand([string]$Command, [string]$WorkDir, [object]$Payload) {
    $json = $Payload | ConvertTo-Json -Depth 12 -Compress
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = 'cmd.exe'
    $psi.Arguments = '/d /c ' + $Command
    $psi.WorkingDirectory = $WorkDir
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    $process = [Diagnostics.Process]::Start($psi)
    $outTask = $process.StandardOutput.ReadToEndAsync()
    $errTask = $process.StandardError.ReadToEndAsync()
    $bytes = $Utf8.GetBytes($json)
    $process.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
    $process.StandardInput.BaseStream.Close()
    if (-not $process.WaitForExit(30000)) { try { $process.Kill() } catch {}; throw "hook timed out: $Command" }
    if ($process.ExitCode -ne 0) { throw "hook exit $($process.ExitCode): $($errTask.Result)" }
    $raw = $outTask.Result.Trim()
    return [pscustomobject]@{ Raw = $raw; Json = $(if ($raw) { $raw | ConvertFrom-Json } else { $null }); StdErr = $errTask.Result }
}

# Each host's own deny field: Claude-style (Claude Code, Codex, Qwen Code), Cursor, Gemini CLI, GitHub Copilot CLI.
function Test-Denied($Result) {
    if (-not $Result.Json) { return $false }
    return $Result.Json.hookSpecificOutput.permissionDecision -eq 'deny' -or $Result.Json.permission -eq 'deny' -or
        $Result.Json.decision -eq 'deny' -or $Result.Json.permissionDecision -eq 'deny'
}
function Test-Blocked($Result) {
    if (-not $Result.Json) { return $false }
    return $Result.Json.decision -eq 'block' -or -not [string]::IsNullOrEmpty([string]$Result.Json.followup_message)
}

function New-ShellPayload([string]$Host_, [string]$Event, [string]$Command, [string]$Root, [string]$Session) {
    switch ($Host_) {
        'gemini' {
            $p = [ordered]@{ hook_event_name = $Event; session_id = $Session; cwd = $Root }
            if ($Event -ne 'AfterAgent') { $p['tool_name'] = 'run_shell_command'; $p['tool_input'] = @{ command = $Command } }
            if ($Event -eq 'AfterAgent') { $p['stop_hook_active'] = $false }
            return $p
        }
        'qwen' {
            $p = [ordered]@{ hook_event_name = $Event; session_id = $Session; cwd = $Root }
            if ($Event -ne 'Stop') { $p['tool_name'] = 'run_shell_command'; $p['tool_input'] = @{ command = $Command } }
            else { $p['stop_hook_active'] = $false }
            return $p
        }
        'copilot' {
            $p = [ordered]@{ timestamp = 1765300000000; cwd = $Root; sessionId = $Session }
            if ($Event -ne 'agentStop') { $p['toolName'] = 'powershell'; $p['toolArgs'] = (@{ command = $Command } | ConvertTo-Json -Compress) }
            return $p
        }
        'cursor' { return [ordered]@{ command = $Command; cwd = $Root; workspace_roots = @($Root); conversation_id = $Session } }
        default {
            $toolName = if ($Host_ -eq 'codex') { 'shell' } else { 'Bash' }
            return [ordered]@{ hook_event_name = $Event; session_id = $Session; cwd = $Root; tool_name = $toolName; tool_input = @{ command = $Command } }
        }
    }
}

# Installed hosts: Gemini CLI, Qwen Code, GitHub Copilot CLI.
$InstalledHosts = @{
    'gemini'  = @{ Path = '.gemini/settings.json'; Pre = 'BeforeTool'; Post = 'AfterTool'; Stop = 'AfterAgent' }
    'qwen'    = @{ Path = '.qwen/settings.json'; Pre = 'PreToolUse'; Post = 'PostToolUse'; Stop = 'Stop' }
    'copilot' = @{ Path = '.github/hooks/ai-rules-1c.json'; Pre = 'preToolUse'; Post = 'postToolUse'; Stop = 'agentStop' }
}
function Get-InstalledCommand([string]$Host_, [string]$Event) {
    $config = Read-Json (Join-Path $Project $InstalledHosts[$Host_].Path)
    if ($Host_ -eq 'copilot') { return @($config.hooks.$Event | Where-Object { $_.bash -match 'agent-guard\.mjs' })[0].bash }
    $group = @($config.hooks.$Event | Where-Object { @($_.hooks.command) -match 'agent-guard\.mjs' })[0]
    return @($group.hooks | Where-Object { $_.command -match 'agent-guard\.mjs' })[0].command
}

# Plugin hosts: Claude Code, Codex, Cursor — the commands come from the plugin manifests.
function Get-PluginCommand([string]$Host_, [string]$Event) {
    $root = $PluginDir.Replace('\', '/')
    switch ($Host_) {
        'claude-code' {
            $group = @((Read-Json (Join-Path $PluginDir 'hooks/hooks.json')).hooks.$Event | Where-Object { @($_.hooks.command) -match 'agent-guard\.mjs' })[0]
            return ([string]$group.hooks[0].command).Replace('${CLAUDE_PLUGIN_ROOT}', $root)
        }
        'codex' {
            $manifest = Read-Json (Join-Path $PluginDir '.codex-plugin/plugin.json')
            $config = Read-Json (Join-Path $PluginDir ([string]$manifest.hooks))
            $group = @($config.hooks.$Event | Where-Object { @($_.hooks.command) -match 'agent-guard\.mjs' })[0]
            return ([string]$group.hooks[0].command).Replace('${PLUGIN_ROOT}', $root)
        }
        'cursor' {
            $manifest = Read-Json (Join-Path $PluginDir '.cursor-plugin/plugin.json')
            $config = Read-Json (Join-Path $PluginDir ([string]$manifest.hooks))
            return @($config.hooks.$Event | Where-Object { $_.command -match 'agent-guard\.mjs' })[0].command
        }
    }
}
$PluginEvents = @{ 'claude-code' = 'PreToolUse'; 'codex' = 'PreToolUse'; 'cursor' = 'beforeShellExecution' }

try {
    New-SourceFixture
    Write-Fixture (Join-Path $Project '.dev.env') "EXPORT_PATH=src/cf`nINFOBASE_PATH=`nINFOBASE_ROLE=test`nCODE_OWNER=user`nFIX_MAX_RETRIES=3`nSUPPORT_GUARD=`nDANGEROUS_COMMANDS_HOOK=on`n"
    Write-Fixture (Join-Path $Project '.gemini/settings.json') '{"theme":"foreign","hooks":{"BeforeTool":[{"matcher":"write_file","hooks":[{"type":"command","command":"node foreign-gemini.js"}]}]}}'
    Invoke-Installer $Project @('init', '-Tools', 'gemini,qwen,copilot', '-InstallHooks')
    $manifest = Read-Json (Join-Path $Project '.ai-rules.json')
    Assert-True ($manifest.hooks.enabled -and @($manifest.hooks.tools).Count -eq 3) 'hooks consent was not recorded for gemini, qwen and copilot'
    Assert-True ([IO.File]::ReadAllText((Join-Path $Project '.gemini/settings.json')) -match 'foreign-gemini') 'Gemini foreign hook was lost'
    $gemini = Read-Json (Join-Path $Project '.gemini/settings.json')
    Assert-True (@($gemini.hooks.BeforeTool | Where-Object { $_.hooks.command -match 'agent-guard' -and $_.hooks.timeout -eq 30000 }).Count -eq 1) 'Gemini BeforeTool registration or millisecond timeout is wrong'
    $copilot = Read-Json (Join-Path $Project '.github/hooks/ai-rules-1c.json')
    Assert-True ($copilot.version -eq 1 -and @($copilot.hooks.preToolUse)[0].powershell -match '--event preToolUse') 'Copilot hooks file is wrong'
    Invoke-Installer $Project @('update')
    foreach ($host_ in $InstalledHosts.Keys) {
        $raw = [IO.File]::ReadAllText((Join-Path $Project $InstalledHosts[$host_].Path))
        Assert-True (([regex]::Matches($raw, 'agent-guard\.mjs')).Count -eq $(if ($host_ -eq 'copilot') { 6 } else { 3 })) "$host_ duplicate or missing registrations after update"
    }
    Pass 'installer registers 1C hooks for Gemini CLI, Qwen Code and GitHub Copilot CLI, idempotently'

    foreach ($host_ in @('gemini', 'qwen', 'copilot')) {
        $spec = $InstalledHosts[$host_]
        $pre = Get-InstalledCommand $host_ $spec.Pre
        foreach ($command in $Dangerous) {
            $result = Invoke-HookCommand $pre $Project (New-ShellPayload $host_ $spec.Pre $command $Project "danger-$host_")
            Assert-True (Test-Denied $result) "$host_ allowed dangerous 1C command: $command ($($result.Raw))"
        }
        $safe = Invoke-HookCommand $pre $Project (New-ShellPayload $host_ $spec.Pre $Ordinary $Project "safe-$host_")
        Assert-True (-not (Test-Denied $safe)) "$host_ rejected an ordinary command: $($safe.Raw)"

        $session = "gate-$host_"
        $target = "src/cf/CommonModules/Gate$host_/Ext/Module.bsl"
        $write = "Set-Content -Path `"$target`" -Value 1"
        [void](Invoke-HookCommand $pre $Project (New-ShellPayload $host_ $spec.Pre $write $Project $session))
        Write-Fixture (Join-Path $Project $target) "Процедура Тест() КонецПроцедуры"
        [void](Invoke-HookCommand (Get-InstalledCommand $host_ $spec.Post) $Project (New-ShellPayload $host_ $spec.Post $write $Project $session))
        $stop = Invoke-HookCommand (Get-InstalledCommand $host_ $spec.Stop) $Project (New-ShellPayload $host_ $spec.Stop '' $Project $session)
        Assert-True ((Test-Blocked $stop) -and $stop.Raw -match "gate$host_") "$host_ completion gate did not block an unverified BSL write: $($stop.Raw)"
        Pass "$host_ blocks dangerous 1C commands, passes ordinary ones, keeps the completion gate"
    }

    # Plugin hooks: the project now has .ai-rules.json; hooks for these hosts are not project-registered.
    foreach ($host_ in @('claude-code', 'codex', 'cursor')) {
        $event = $PluginEvents[$host_]
        $command = Get-PluginCommand $host_ $event
        Assert-True ($command -match '--plugin') "$host_ plugin hook does not run in plugin mode"
        foreach ($danger in $Dangerous) {
            $result = Invoke-HookCommand $command $PluginDir (New-ShellPayload $host_ $event $danger $Project "plugin-$host_")
            Assert-True (Test-Denied $result) "$host_ plugin allowed dangerous 1C command: $danger ($($result.Raw))"
        }
        $safe = Invoke-HookCommand $command $PluginDir (New-ShellPayload $host_ $event $Ordinary $Project "plugin-safe-$host_")
        Assert-True (-not (Test-Denied $safe)) "$host_ plugin rejected an ordinary command: $($safe.Raw)"
        [void][IO.Directory]::CreateDirectory($Plain)
        $outsideResult = Invoke-HookCommand $command $PluginDir (New-ShellPayload $host_ $event $Dangerous[0] $Plain "plain-$host_")
        Assert-True (-not (Test-Denied $outsideResult)) "$host_ plugin acted outside an ai_rules_1c project: $($outsideResult.Raw)"
        Pass "$host_ plugin hook blocks dangerous 1C commands only in an ai_rules_1c project"
    }
    $stopCommand = Get-PluginCommand 'claude-code' 'Stop'
    Assert-True ($stopCommand -match 'agent-guard\.mjs') 'Claude Code plugin has no completion gate'
    Assert-True ((Get-PluginCommand 'codex' 'Stop') -match 'agent-guard\.mjs') 'Codex plugin has no completion gate'
    Assert-True ((Get-PluginCommand 'cursor' 'stop') -match 'agent-guard\.mjs') 'Cursor plugin has no completion gate'
    Pass 'plugin manifests keep the completion gate in Claude Code, Codex and Cursor'

    # No double run: project registration for the host silences the plugin copy.
    $manifestPath = Join-Path $Project '.ai-rules.json'
    $saved = [IO.File]::ReadAllText($manifestPath)
    $json = $saved | ConvertFrom-Json
    $json.hooks.tools = @($json.hooks.tools) + 'claude-code'
    Write-Fixture $manifestPath ($json | ConvertTo-Json -Depth 30)
    $dup = Invoke-HookCommand (Get-PluginCommand 'claude-code' 'PreToolUse') $PluginDir (New-ShellPayload 'claude-code' 'PreToolUse' $Dangerous[0] $Project 'dup')
    Assert-True (-not $dup.Raw) "plugin hook ran next to the project registration: $($dup.Raw)"
    Write-Fixture $manifestPath $saved
    Pass 'plugin hook stays silent when the project registered its own hooks'

    # Off by default: without DANGEROUS_COMMANDS_HOOK=on the plugin guard lets the command through.
    $envPath = Join-Path $Project '.dev.env'
    $savedEnv = [IO.File]::ReadAllText($envPath)
    Write-Fixture $envPath ($savedEnv -replace '(?m)^DANGEROUS_COMMANDS_HOOK=on\r?\n', '')
    foreach ($host_ in @('claude-code', 'codex', 'cursor')) {
        $off = Invoke-HookCommand (Get-PluginCommand $host_ $PluginEvents[$host_]) $PluginDir (New-ShellPayload $host_ $PluginEvents[$host_] $Dangerous[0] $Project "off-$host_")
        Assert-True (-not (Test-Denied $off)) "$host_ plugin guarded a command without DANGEROUS_COMMANDS_HOOK=on: $($off.Raw)"
    }
    Write-Fixture $envPath $savedEnv
    Pass 'plugin dangerous-command guard is off without DANGEROUS_COMMANDS_HOOK=on'

    # OpenCode / Kilo Code: tool.execute.before of plugin.mjs throws on a dangerous 1C command.
    $probe = Join-Path $Work 'opencode-probe.mjs'
    $pluginUrl = ([Uri](Join-Path $PluginDir 'plugin.mjs')).AbsoluteUri
    Write-Fixture $probe @"
import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';
const { default: plugin } = await import('$pluginUrl');
const pkg = JSON.parse(readFileSync(new URL('./package.json', '$pluginUrl'), 'utf8'));
const { default: server } = await import(new URL(pkg.exports['./server'], '$pluginUrl'));
assert.equal(server.id, '1c-rules');
assert.equal(server.server, plugin);
const directory = process.argv[2];
const hooks = await plugin({ directory });
let before, signal, disposed = false;
const cleanup = await server.setup({
  location: { directory },
  tool: { async hook(name, callback) {
    assert.equal(name, 'execute.before');
    before = callback;
    return { async dispose() { disposed = true; } };
  } },
  event: { subscribe(options) {
    assert.deepEqual(options.types, ['session.created']);
    signal = options.signal;
    return [];
  } },
});
assert.equal(signal.aborted, false);
const results = [];
for (const command of JSON.parse(readFileSync(process.argv[3], 'utf8'))) {
  const event = { tool: 'bash', sessionID: 's', input: { command } };
  const decisions = [];
  for (const invoke of [() => hooks['tool.execute.before'](event, { args: event.input }), () => before(event)]) {
    try { await invoke(); decisions.push('allow'); }
    catch (error) {
      if (!String(error.message).startsWith('[1c-safety]')) throw error;
      decisions.push('deny');
    }
  }
  assert.equal(decisions[0], decisions[1], 'OpenCode 1 and 2 guard decisions differ');
  results.push(decisions[0]);
}
await cleanup();
assert.ok(signal.aborted && disposed);
console.log(JSON.stringify(results));
"@
    $commands = @($Dangerous) + $Ordinary
    $argJson = Join-Path $Work 'opencode-commands.json'
    Write-Fixture $argJson (ConvertTo-Json -InputObject $commands -Compress)
    $opencode = (& node $probe $Project $argJson | Out-String).Trim() | ConvertFrom-Json
    Assert-True ($LASTEXITCODE -eq 0 -and @($opencode).Count -eq $commands.Count) 'OpenCode 1/2 probe failed'
    Assert-True (@($opencode | Select-Object -SkipLast 1 | Where-Object { $_ -ne 'deny' }).Count -eq 0) "OpenCode plugin allowed a dangerous 1C command: $($opencode -join ',')"
    Assert-True (@($opencode)[-1] -eq 'allow') "OpenCode plugin rejected an ordinary command: $($opencode -join ',')"
    $outside = (& node $probe $Plain $argJson | Out-String).Trim() | ConvertFrom-Json
    Assert-True ($LASTEXITCODE -eq 0 -and @($outside).Count -eq $commands.Count) 'OpenCode 1/2 outside probe failed'
    Assert-True (@($outside | Where-Object { $_ -ne 'allow' }).Count -eq 0) "OpenCode plugin acted outside an ai_rules_1c project: $($outside -join ',')"
    Pass 'OpenCode 1 and 2 / Kilo Code plugin blocks dangerous 1C commands only in an ai_rules_1c project'

    Invoke-Installer $Project @('remove')
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $Project '.github/hooks/ai-rules-1c.json'))) 'remove left the Copilot hooks file'
    Assert-True ([IO.File]::ReadAllText((Join-Path $Project '.gemini/settings.json')) -notmatch 'agent-guard\.mjs') 'remove left the Gemini registration'
    Assert-True ([IO.File]::ReadAllText((Join-Path $Project '.gemini/settings.json')) -match 'foreign-gemini') 'remove lost the foreign Gemini hook'
    Pass 'remove drops our Gemini, Qwen and Copilot registrations only'

    Write-Host "$script:Passed checks passed." -ForegroundColor Green
}
finally {
    $tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
    if ((Split-Path ([IO.Path]::GetFullPath($Work)) -Parent) -ne $tempRoot -or (Split-Path $Work -Leaf) -notmatch '^agent-guard-hosts-[0-9a-f]{32}$') { throw "Unexpected fixture path: $Work" }
    if (Test-Path -LiteralPath $Work) { Remove-Item -LiteralPath $Work -Recurse -Force -ErrorAction SilentlyContinue }
}
