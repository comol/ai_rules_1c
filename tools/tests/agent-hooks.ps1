#Requires -Version 5.1
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$RepoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$Installer = Join-Path $RepoRoot 'install.ps1'
$Node = Get-Command node -ErrorAction SilentlyContinue
if (-not $Node) { throw 'Node 18+ is required for agent hook regressions.' }
$Work = Join-Path ([IO.Path]::GetTempPath()) ('agent-hooks-' + [guid]::NewGuid().ToString('N'))
$Source = Join-Path $Work 'source'
$Project = Join-Path $Work 'project'
$Utf8 = New-Object Text.UTF8Encoding $false
$script:Passed = 0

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
    Copy-Item -LiteralPath (Join-Path $RepoRoot 'plugins\1c-rules\hooks') -Destination (Join-Path $Source 'plugins\1c-rules') -Recurse
    Write-Fixture (Join-Path $Source 'AGENTS.md') '# Rules: content/rules/probe.md'
    foreach ($file in @('USER-RULES.md', 'memory.md', 'LLM-RULES.md')) { Write-Fixture (Join-Path $Source $file) "# $file" }
    Write-Fixture (Join-Path $Source '.dev.env.example') "EXPORT_PATH=`nINFOBASE_PATH=`nUSE_EDT=false`nCODE_OWNER=user`n"
    Write-Fixture (Join-Path $Source 'content/mcp-servers.json') '{"servers":[]}'
    Write-Fixture (Join-Path $Source 'content/rules/probe.md') "---`ndescription: Probe`nalwaysApply: false`n---`n# Probe"
    Write-Fixture (Join-Path $Source 'content/agents/probe.md') "---`nname: probe`ndescription: Probe`ntools: [Read]`n---`n# Probe"
    Write-Fixture (Join-Path $Source 'content/commands/probe.md') "---`ndescription: Probe`n---`n# Probe"
    Write-Fixture (Join-Path $Source 'content/skills/probe/SKILL.md') "---`nname: probe`ndescription: Probe`n---`n# Probe"
}

function New-ProjectFixture([string]$Root) {
    Write-Fixture (Join-Path $Root '.dev.env') "EXPORT_PATH=src/cf`nINFOBASE_PATH=`nINFOBASE_ROLE=test`nCODE_OWNER=user`nFIX_MAX_RETRIES=3`nSUPPORT_GUARD=`n"
    Write-Fixture (Join-Path $Root '.claude/settings.json') '{"theme":"foreign","hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"node foreign-claude.js"}]}]}}'
    Write-Fixture (Join-Path $Root '.codex/hooks.json') '{"description":"foreign","hooks":{"PreToolUse":[{"hooks":[{"type":"command","command":"node foreign-codex.js"}]}]}}'
    Write-Fixture (Join-Path $Root '.cursor/hooks.json') '{"version":1,"hooks":{"preToolUse":[{"command":"node foreign-cursor.js"}]}}'
}

function Get-OwnCommand([string]$Tool, [string]$Event) {
    $path = switch ($Tool) {
        'claude-code' { Join-Path $Project '.claude/settings.json' }
        'codex' { Join-Path $Project '.codex/hooks.json' }
        'cursor' { Join-Path $Project '.cursor/hooks.json' }
    }
    $config = Read-Json $path
    if ($Tool -eq 'cursor') {
        return @($config.hooks.$Event | Where-Object { $_.command -match 'agent-guard\.mjs' })[0].command
    }
    $group = @($config.hooks.$Event | Where-Object { @($_.hooks.command) -match 'agent-guard\.mjs' })[0]
    return @($group.hooks | Where-Object { $_.command -match 'agent-guard\.mjs' })[0].command
}

function Invoke-Hook([string]$Tool, [string]$Event, [string]$Session, [object]$ToolInput, [string]$ToolName = 'Edit', $Response = $null, [int]$Round = 0, [string]$CallId = '', [string]$PromptId = '', [object[]]$BackgroundTasks = $null) {
    $inputObject = [ordered]@{ cwd = $Project }
    if ($Tool -eq 'cursor') {
        $inputObject['workspace_roots'] = @($Project)
        $inputObject['conversation_id'] = $Session
        $inputObject['generation_id'] = "gen-$Session-$Round"
        switch ($Event) {
            'Stop' { $inputObject['status'] = 'completed'; $inputObject['loop_count'] = $Round }
            'beforeShellExecution' { $inputObject['command'] = $ToolInput.command }
            'afterFileEdit' { $inputObject['file_path'] = $ToolInput.file_path; $inputObject['edits'] = @($ToolInput.edits | Where-Object { $_ }) }
            'beforeReadFile' { $inputObject['file_path'] = $ToolInput.file_path }
            'afterMCPExecution' {
                $inputObject['tool_name'] = $ToolName
                $inputObject['tool_input'] = ConvertTo-Json -InputObject $ToolInput -Depth 12 -Compress
                $inputObject['result_json'] = ConvertTo-Json -InputObject $Response -Depth 12 -Compress
            }
            default {
                $inputObject['tool_name'] = $ToolName
                $inputObject['tool_input'] = $ToolInput
                if ($null -ne $Response) { $inputObject['tool_output'] = ConvertTo-Json -InputObject $Response -Depth 12 -Compress }
            }
        }
    } else {
        $inputObject['hook_event_name'] = $Event
        $inputObject['session_id'] = $Session
        if ($Tool -eq 'codex') { $inputObject['turn_id'] = "turn-$Session-$Round" }
        if ($Event -ne 'Stop') {
            $inputObject['tool_name'] = $ToolName
            $inputObject['tool_input'] = $ToolInput
            if ($null -ne $Response) { $inputObject['tool_response'] = $Response }
        } else {
            $inputObject['stop_hook_active'] = $Round -gt 0
            if ($null -ne $BackgroundTasks) { $inputObject['background_tasks'] = @($BackgroundTasks) }
        }
        if ($PromptId) { $inputObject['prompt_id'] = $PromptId }
    }
    if ($CallId) { $inputObject['tool_use_id'] = $CallId }
    $json = $inputObject | ConvertTo-Json -Depth 12 -Compress
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = 'cmd.exe'
    $psi.Arguments = '/d /c ' + (Get-OwnCommand $Tool $Event)
    $psi.WorkingDirectory = $Project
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
    if (-not $process.WaitForExit(30000)) { try { $process.Kill() } catch {}; throw "$Tool hook timed out" }
    if ($process.ExitCode -ne 0) { throw "$Tool hook exit $($process.ExitCode): $($errTask.Result)" }
    $raw = $outTask.Result.Trim()
    return [pscustomobject]@{ Raw = $raw; Json = $(if ($raw) { $raw | ConvertFrom-Json } else { $null }); StdErr = $errTask.Result }
}

function Test-Blocked($Result) {
    if (-not $Result.Json) { return $false }
    return $Result.Json.decision -eq 'block' -or -not [string]::IsNullOrEmpty([string]$Result.Json.followup_message)
}
function Test-Denied($Result) {
    if (-not $Result.Json) { return $false }
    return $Result.Json.permission -eq 'deny' -or $Result.Json.hookSpecificOutput.permissionDecision -eq 'deny'
}
function Assert-ForeignHooks([string]$Phase) {
    foreach ($pair in @(@('claude-code', '.claude/settings.json', 'foreign-claude'), @('codex', '.codex/hooks.json', 'foreign-codex'), @('cursor', '.cursor/hooks.json', 'foreign-cursor'))) {
        $raw = [IO.File]::ReadAllText((Join-Path $Project $pair[1]))
        Assert-True ($raw -match $pair[2]) "$Phase lost $($pair[0]) foreign hook"
    }
}

try {
    New-SourceFixture
    New-ProjectFixture $Project
    Invoke-Installer $Project @('init', '-Tools', 'claude-code,codex,cursor', '-InstallHooks')
    $manifest = Read-Json (Join-Path $Project '.ai-rules.json')
    Assert-True (@($manifest.hooks.tools).Count -eq 3 -and $manifest.hooks.enabled) 'hooks consent was not recorded for all tools'
    Assert-ForeignHooks 'init'
    Invoke-Installer $Project @('update')
    Assert-ForeignHooks 'update'
    $codexHooks = Read-Json (Join-Path $Project '.codex/hooks.json')
    $ownHandlers = @(foreach ($eventProp in $codexHooks.hooks.PSObject.Properties) {
        foreach ($handler in @($eventProp.Value | ForEach-Object { @($_.hooks) })) {
            if ([string]$handler.command -match 'agent-guard\.mjs') { [pscustomobject]@{ Event = $eventProp.Name; OnFailure = $handler.onFailure } }
        }
    })
    Assert-True (@($ownHandlers | Where-Object { $_.Event -eq 'PreToolUse' -and $_.OnFailure -eq 'block' }).Count -eq 1) 'Codex guard PreToolUse is not onFailure:block after update'
    Assert-True (@($ownHandlers | Where-Object { $_.Event -ne 'PreToolUse' -and $null -ne $_.OnFailure }).Count -eq 0) 'Codex onFailure leaked outside the guard PreToolUse'
    Pass 'Codex guard PreToolUse blocks on hook failure; PostToolUse and Stop keep the default'

    $generator = Join-Path $Project 'native-generator.ps1'
    Write-Fixture $generator @'
[IO.File]::WriteAllText((Join-Path $PSScriptRoot 'native-created.bsl'), 'created')
[IO.File]::AppendAllText((Join-Path $PSScriptRoot 'native-updated.xml'), ' updated')
'@
    Write-Fixture (Join-Path $Project 'native-updated.xml') 'initial'
    Write-Fixture (Join-Path $Project 'native-unchanged.bsl') 'untouched'
    $before = Invoke-Hook 'cursor' 'beforeShellExecution' 'native-writes' @{ command = '.\native-generator.ps1' }
    Assert-True ($before.Json.permission -eq 'allow') 'Cursor rejected the native generator'
    & $generator
    $stop = Invoke-Hook 'cursor' 'Stop' 'native-writes' @{}
    $pending = [string]$stop.Json.followup_message
    Assert-True ($pending.Contains('native-created.bsl') -and $pending.Contains('native-updated.xml') -and -not $pending.Contains('native-unchanged.bsl')) 'Cursor native shell did not report exactly the changed sources on stop'
    Pass 'Cursor standalone beforeShellExecution tracks created BSL and modified XML on stop'

    $before = Invoke-Hook 'cursor' 'beforeShellExecution' 'native-read' @{ command = 'Get-Content native-updated.xml' }
    Assert-True ($before.Json.permission -eq 'allow') 'Cursor rejected the native read'
    $null = Get-Content -LiteralPath (Join-Path $Project 'native-updated.xml')
    $stop = Invoke-Hook 'cursor' 'Stop' 'native-read' @{}
    Assert-True ($stop.Raw -eq '{}' -and -not $stop.StdErr) 'Cursor reported pending verification after a read-only native shell command'
    Pass 'Cursor standalone beforeShellExecution with no writes leaves stop empty'

    # The dangerous-command guard is off by default; .env and password reads are never blocked.
    foreach ($tool in @('claude-code', 'codex', 'cursor')) {
        $shellEvent = if ($tool -eq 'cursor') { 'beforeShellExecution' } else { 'PreToolUse' }
        foreach ($command in @('git reset --hard', '1cv8.exe DESIGNER /F C:\ib -EraseData', 'cat .env', 'printenv IB_PASSWORD')) {
            $result = Invoke-Hook $tool $shellEvent "off-$tool" @{ command = $command } 'Bash'
            Assert-True (-not (Test-Denied $result)) "$tool guarded a command without DANGEROUS_COMMANDS_HOOK=on: $command ($($result.Raw))"
        }
    }
    Pass 'dangerous-command guard is off without DANGEROUS_COMMANDS_HOOK=on'
    $probe = Join-Path $Project 'dash.bsl'
    $dash = [string][char]0x2014
    foreach ($enabled in @($false, $true)) {
        if ($enabled) { Invoke-Installer $Project @('update', '-DiffCheckHook') }
        $inputEdit = @{ file_path = $probe; content = $dash }
        $session = "diff-$enabled"
        [void](Invoke-Hook 'claude-code' 'PreToolUse' $session $inputEdit 'Write' -CallId 'dash')
        Write-Fixture $probe $dash
        $result = Invoke-Hook 'claude-code' 'PostToolUse' $session $inputEdit 'Write' -CallId 'dash'
        Assert-True (($result.Raw -match 'code-dash') -eq $enabled) "Diff check opt-in $enabled failed: $($result.Raw)"
        Assert-True (-not (Test-Blocked $result)) 'Advisory diff blocked a write'
        Remove-Item -LiteralPath $probe
    }
    Assert-True ([IO.File]::ReadAllText((Join-Path $Project '.dev.env')) -notmatch '(?m)^DANGEROUS_COMMANDS_HOOK=on') 'Diff switch enabled another guard'
    [void](Invoke-Hook 'cursor' 'PreToolUse' 'cursor-advice' $inputEdit 'Write')
    Write-Fixture $probe $dash
    [void](Invoke-Hook 'cursor' 'afterFileEdit' 'cursor-advice' @{ file_path = $probe })
    $verified = @{ structuredContent = @{ diagnostics = @(); summary = @{ total = 0 } } }
    [void](Invoke-Hook 'cursor' 'PostToolUse' 'cursor-advice' @{ file_path = $probe } 'mcp__syntax__syntaxcheck_file' $verified)
    $result = Invoke-Hook 'cursor' 'Stop' 'cursor-advice' @{}
    Assert-True ($result.Raw -eq '{}' -and $result.StdErr -match 'code-dash') "Cursor advice restarted a verified session or was lost: $($result.Raw)"
    Remove-Item -LiteralPath $probe
    Pass 'advisory diff opt-in is independent of the dangerous-command guard'
    Invoke-Installer $Project @('update', '-DangerousCommandsHook')
    Assert-True ([IO.File]::ReadAllText((Join-Path $Project '.dev.env')) -match '(?m)^DANGEROUS_COMMANDS_HOOK=on\r?$') 'update -DangerousCommandsHook did not write DANGEROUS_COMMANDS_HOOK=on'
    Invoke-Installer $Project @('update')
    Assert-True ([IO.File]::ReadAllText((Join-Path $Project '.dev.env')) -match '(?m)^DANGEROUS_COMMANDS_HOOK=on\r?$') 'plain update changed DANGEROUS_COMMANDS_HOOK=on'
    Assert-True ([IO.File]::ReadAllText((Join-Path $Project '.dev.env')) -match '(?m)^DIFF_CHECK_HOOK=on\r?$') 'plain update changed DIFF_CHECK_HOOK=on'
    Pass 'installer flag -DangerousCommandsHook turns the guard on and update keeps it'

    $codeExamples = (Read-Json (Join-Path $PSScriptRoot 'code-rule-fixtures.json')).bsl
    foreach ($tool in @('claude-code', 'codex', 'cursor')) {
        $configPath = if ($tool -eq 'claude-code') { '.claude/settings.json' } elseif ($tool -eq 'codex') { '.codex/hooks.json' } else { '.cursor/hooks.json' }
        $raw = [IO.File]::ReadAllText((Join-Path $Project $configPath))
        $ownCount = ([regex]::Matches($raw, 'agent-guard\.mjs')).Count
        Assert-True ($ownCount -eq $(if ($tool -eq 'cursor') { 6 } else { 3 })) "$tool duplicate or missing registrations after update"
        Pass "$tool installer preserves foreign hooks and is idempotent"

        $sourceFile = Join-Path $Project "code-$tool.bsl"
        $objectExample = $codeExamples | Where-Object rule -eq 'get-object-in-loop'
        $dynamicRule = if ($tool -eq 'cursor') { 'global-execute' } else { 'global-evaluate' }
        $dynamicExample = $codeExamples | Where-Object rule -eq $dynamicRule
        $editCall = @{ file_path = $sourceFile; content = $objectExample.bad }
        $editTool = 'Write'
        if ($tool -eq 'codex') {
            $lines = ($objectExample.bad -split "`n") | ForEach-Object { '+' + $_ }
            $editCall = @{ command = (@('*** Begin Patch', "*** Add File: $sourceFile") + $lines + '*** End Patch') -join "`n" }
            $editTool = 'apply_patch'
        }
        [void](Invoke-Hook $tool 'PreToolUse' "code-$tool" $editCall $editTool -CallId 'add')
        Write-Fixture $sourceFile $objectExample.bad
        $post = Invoke-Hook $tool 'PostToolUse' "code-$tool" $editCall $editTool -CallId 'add'
        $context = if ($tool -eq 'cursor') { $post.Json.additional_context } else { $post.Json.hookSpecificOutput.additionalContext }
        Assert-True ($context -match 'get-object-in-loop' -and $context.Contains($sourceFile.ToLowerInvariant()) -and $context -match ':4\b') "$tool missing immediate finding or location"
        $unsafe = @{ file_path = $sourceFile; content = $dynamicExample.bad }
        foreach ($attempt in 1..2) {
            Assert-True (Test-Denied (Invoke-Hook $tool 'PreToolUse' "code-$tool" $unsafe 'Write')) "$tool allowed dynamic code on attempt $attempt"
        }
        Write-Fixture $sourceFile $dynamicExample.bad
        $post = Invoke-Hook $tool 'PostToolUse' "code-$tool" $unsafe 'Write'
        Assert-True ($post.Raw -match 'dynamic-code') "$tool did not report dynamic code already on disk"
        $cleanResult = @{ structuredContent = @{ diagnostics = @(); summary = @{ total = 0 } } }
        [void](Invoke-Hook $tool 'PostToolUse' "code-$tool" @{ file_path = $sourceFile } 'mcp__syntax__syntaxcheck_file' $cleanResult)
        $stop = Invoke-Hook $tool 'Stop' "code-$tool" @{}
        Assert-True ((Test-Blocked $stop) -and $stop.Raw -match 'dynamic-code') "$tool accepted dynamic code after a clean validator receipt"
        if ($tool -eq 'cursor') {
            foreach ($round in 1..2) {
                $stop = Invoke-Hook $tool 'Stop' "code-$tool" @{} -Round $round
                Assert-True ($stop.Json.followup_message -match 'dynamic-code') "Cursor lost the dynamic-code finding on retry $($round + 1)"
            }
            $exhausted = Invoke-Hook $tool 'Stop' "code-$tool" @{} -Round 3
            Assert-True ($exhausted.Raw -eq '{}') 'Cursor requested another turn after FIX_MAX_RETRIES'
            Assert-True ($exhausted.StdErr -match 'dynamic-code' -and $exhausted.StdErr.Contains($sourceFile.ToLowerInvariant())) 'Cursor lost the finding or file in the final report'
            Pass 'Cursor stops at FIX_MAX_RETRIES and reports the remaining dynamic code'
        }
        $safe = @{ file_path = $sourceFile; content = $dynamicExample.good }
        Assert-True (-not (Test-Denied (Invoke-Hook $tool 'PreToolUse' "code-$tool" $safe 'Write'))) "$tool denied removal of dynamic code"
        Write-Fixture $sourceFile $dynamicExample.good
        $fixed = Invoke-Hook $tool 'PostToolUse' "code-$tool" $safe 'Write'
        Assert-True ($fixed.Raw -notmatch 'dynamic-code') "$tool kept reporting the removed call"
        Pass "$tool installed code rules: immediate model feedback, repeated denial, clean repair"

        if ($tool -eq 'cursor') {
            $path = Join-Path $Project 'cursor-event.bsl'
            Write-Fixture $path $objectExample.bad
            $edit = @{ old_string = $objectExample.good; new_string = $objectExample.bad }
            [void](Invoke-Hook $tool 'afterFileEdit' 'cursor-pair' @{ file_path = $path; edits = @($edit) })
            $joined = Invoke-Hook $tool 'PostToolUse' 'cursor-pair' @{ file_path = $path } 'StrReplace'
            Assert-True ($joined.Json.additional_context -match 'get-object-in-loop') 'Cursor lost the afterFileEdit delta before postToolUse'
            Pass 'Cursor delivers sibling edit-event findings in postToolUse'
        }

        foreach ($extension in @('bsl', 'xml')) {
            $relative = "src/cf/probe.$extension"
            $file = Join-Path $Project $relative
            Write-Fixture $file $(if ($extension -eq 'bsl') { 'probe text' } else { '<probe/>' })
            $session = "gate-$tool-$extension"
            if ($tool -eq 'codex') {
                [void](Invoke-Hook $tool 'PostToolUse' $session @{ command = "*** Begin Patch`n*** Update File: $relative`n*** End Patch" } 'apply_patch')
            } elseif ($tool -eq 'cursor') {
                [void](Invoke-Hook $tool 'afterFileEdit' $session @{ file_path = $file })
            } else {
                [void](Invoke-Hook $tool 'PostToolUse' $session @{ file_path = $file })
            }
            $stop = Invoke-Hook $tool 'Stop' $session @{}
            Assert-True (Test-Blocked $stop) "$tool $extension completion gate did not block"
            $checkEvent = if ($tool -eq 'cursor') { 'afterMCPExecution' } else { 'PostToolUse' }
            if ($extension -eq 'bsl') {
                $validator = 'mcp__onec_syntax__syntaxcheck_file'
                $arguments = @{ file_path = $relative }
                $bad = @{ structuredContent = @{ diagnostics = @(@{ severity = 'Error' }); summary = @{ by_severity = @{ Error = 1 } } } }
                $good = @{ structuredContent = @{ diagnostics = @(); summary = @{ total = 0; returned = 0; truncated = $false } } }
            } else {
                $validator = 'mcp__onec_code__verify_xml'
                $arguments = @{ object_type = 'Fixture'; xml_content = '<probe/>' }
                $bad = @{ content = @(@{ type = 'text'; text = '{"status":"success","data":{"status":"error","reason":"xsd_pending","errors":[]}}' }) }
                $good = @{ content = @(@{ type = 'text'; text = '{"status":"success","data":{"status":"valid","errors":[]}}' }) }
            }
            [void](Invoke-Hook $tool $checkEvent $session $arguments $validator $bad)
            $stop = Invoke-Hook $tool 'Stop' $session @{} -Round 1
            Assert-True ((Test-Blocked $stop) -and $stop.Raw -match '2/3') "$tool $extension accepted failed validation or lost its retry state"
            [void](Invoke-Hook $tool $checkEvent $session $arguments $validator @{ success = $true })
            $stop = Invoke-Hook $tool 'Stop' $session @{} -Round 2
            Assert-True ((Test-Blocked $stop) -and $stop.Raw -match '3/3') "$tool $extension accepted an acknowledgement"
            [void](Invoke-Hook $tool $checkEvent $session $arguments $validator $good)
            [void](Invoke-Hook $tool 'PostToolUse' $session @{ file_path = $file } 'Read')
            $verified = Invoke-Hook $tool 'Stop' $session @{} -Round 3
            Assert-True (-not (Test-Blocked $verified) -and -not $verified.StdErr -and -not $verified.Json.systemMessage) "$tool $extension ignored validation or read invalidated it"
            Write-Fixture $file 'changed after validation'
            Assert-True (Test-Blocked (Invoke-Hook $tool 'Stop' $session @{})) "$tool $extension reused stale evidence"
            Pass "$tool $extension raw MCP evidence, retries across turns, read-only event and changed content"
        }

        $shellSession = "shell-$tool"
        $shellPath = Join-Path $Project "shell $tool.bsl"
        $shell = @{ command = "Set-Content -LiteralPath '$shellPath' -Value probe" }
        Set-Content -LiteralPath $shellPath -Value probe
        [void](Invoke-Hook $tool 'PostToolUse' $shellSession $shell 'Bash')
        $shellStop = Invoke-Hook $tool 'Stop' $shellSession @{}
        Assert-True ((Test-Blocked $shellStop) -and $shellStop.Raw.Contains("shell $tool.bsl")) "$tool missed literal shell write"
        Pass "$tool standalone shell write"

        $scriptSession = "script-$tool"
        $generator = Join-Path $Project 'generate.ps1'
        Write-Fixture $generator 'param($Target) [IO.File]::WriteAllText((Join-Path $PSScriptRoot ("generated " + $Target + ".bsl")), "generated probe")'
        $scriptArgs = @{ command = ".\generate.ps1 $tool" }
        [void](Invoke-Hook $tool 'PreToolUse' $scriptSession $scriptArgs 'Bash' -CallId 'generator')
        $generated = Join-Path $Project "generated $tool.bsl"
        & $generator $tool
        [void](Invoke-Hook $tool 'PostToolUse' $scriptSession $scriptArgs 'Bash' -CallId 'generator')
        $scriptStop = Invoke-Hook $tool 'Stop' $scriptSession @{}
        Assert-True ((Test-Blocked $scriptStop) -and $scriptStop.Raw.Contains("generated $tool.bsl")) "$tool missed generated source"
        Pass "$tool shell changes discovered from disk"

        $interrupted = "interrupted-$tool"
        [void](Invoke-Hook $tool 'PreToolUse' $interrupted $scriptArgs 'Bash' -CallId 'interrupted-generator')
        Write-Fixture $generated 'write before interrupted command exit'
        Assert-True (Test-Blocked (Invoke-Hook $tool 'Stop' $interrupted @{})) "$tool lost shell changes without a post-event"
        Pass "$tool interrupted shell write"

        if ($tool -eq 'claude-code') {
            $lateExistingBsl = Join-Path $Project 'src/cf/late-existing.bsl'
            $lateExistingXml = Join-Path $Project 'src/cf/late-existing.xml'
            $lateUntouched = Join-Path $Project 'src/cf/late-untouched.bsl'
            Write-Fixture $lateExistingBsl 'initial bsl'
            Write-Fixture $lateExistingXml '<initial/>'
            Write-Fixture $lateUntouched 'untouched bsl'

            $lateCleanBsl = @{ structuredContent = @{ diagnostics = @(); summary = @{ total = 0; returned = 0; truncated = $false } } }
            $lateCleanXml = @{ content = @(@{ type = 'text'; text = '{"status":"success","data":{"status":"valid","errors":[]}}' }) }

            # Late created .bsl after early empty PostToolUse (empty string response).
            $lateCreatedBsl = Join-Path $Project 'src/cf/late-created.bsl'
            [void](Invoke-Hook 'claude-code' 'PreToolUse' 'late-bsl-create' @{ command = '.\bg.ps1' } 'Bash' -CallId 'late-1')
            [void](Invoke-Hook 'claude-code' 'PostToolUse' 'late-bsl-create' @{ command = '.\bg.ps1' } 'Bash' '' -CallId 'late-1')
            Write-Fixture $lateCreatedBsl 'late created bsl'
            $lateStop = Invoke-Hook 'claude-code' 'Stop' 'late-bsl-create' @{}
            Assert-True ((Test-Blocked $lateStop) -and $lateStop.Raw.Contains('late-created.bsl') -and -not $lateStop.Raw.Contains('late-untouched.bsl')) 'Claude Code missed late created BSL after early empty PostToolUse'
            [void](Invoke-Hook 'claude-code' 'PreToolUse' 'late-bsl-create' @{ file_path = 'late-created.bsl' } 'mcp__onec_syntax__syntaxcheck_file' -CallId 'late-chk-1')
            [void](Invoke-Hook 'claude-code' 'PostToolUse' 'late-bsl-create' @{ file_path = 'late-created.bsl' } 'mcp__onec_syntax__syntaxcheck_file' $lateCleanBsl -CallId 'late-chk-1')
            Assert-True (-not (Test-Blocked (Invoke-Hook 'claude-code' 'Stop' 'late-bsl-create' @{} -Round 1))) 'Claude Code did not clear verified late BSL'

            # Late modified .bsl after early empty PostToolUse ({stdout:"", stderr:"", interrupted:false}).
            [void](Invoke-Hook 'claude-code' 'PreToolUse' 'late-bsl-mod' @{ command = '.\bg.ps1' } 'Bash' -CallId 'late-2')
            [void](Invoke-Hook 'claude-code' 'PostToolUse' 'late-bsl-mod' @{ command = '.\bg.ps1' } 'Bash' @{ stdout = ''; stderr = ''; interrupted = $false } -CallId 'late-2')
            Write-Fixture $lateExistingBsl 'modified late bsl'
            $lateStop = Invoke-Hook 'claude-code' 'Stop' 'late-bsl-mod' @{}
            Assert-True ((Test-Blocked $lateStop) -and $lateStop.Raw.Contains('late-existing.bsl') -and -not $lateStop.Raw.Contains('late-untouched.bsl')) 'Claude Code missed late modified BSL after early empty PostToolUse'

            # Late created and modified .xml after early empty PostToolUse ({} and omitted response).
            $lateCreatedXml = Join-Path $Project 'src/cf/late-created.xml'
            [void](Invoke-Hook 'claude-code' 'PreToolUse' 'late-xml-create' @{ command = '.\bg.ps1' } 'Bash' -CallId 'late-3')
            [void](Invoke-Hook 'claude-code' 'PostToolUse' 'late-xml-create' @{ command = '.\bg.ps1' } 'Bash' @{} -CallId 'late-3')
            Write-Fixture $lateCreatedXml '<late-created/>'
            $lateStop = Invoke-Hook 'claude-code' 'Stop' 'late-xml-create' @{}
            Assert-True ((Test-Blocked $lateStop) -and $lateStop.Raw.Contains('late-created.xml') -and -not $lateStop.Raw.Contains('late-untouched.bsl')) 'Claude Code missed late created XML after early empty PostToolUse'
            [void](Invoke-Hook 'claude-code' 'PostToolUse' 'late-xml-create' @{ object_type = 'Fixture'; xml_content = '<late-created/>' } 'mcp__onec_code__verify_xml' $lateCleanXml -CallId 'late-chk-3')
            Assert-True (-not (Test-Blocked (Invoke-Hook 'claude-code' 'Stop' 'late-xml-create' @{} -Round 1))) 'Claude Code did not clear verified late XML'

            [void](Invoke-Hook 'claude-code' 'PreToolUse' 'late-xml-mod' @{ command = '.\bg.ps1' } 'Bash' -CallId 'late-4')
            [void](Invoke-Hook 'claude-code' 'PostToolUse' 'late-xml-mod' @{ command = '.\bg.ps1' } 'Bash' -CallId 'late-4')
            Write-Fixture $lateExistingXml '<modified-late/>'
            $lateStop = Invoke-Hook 'claude-code' 'Stop' 'late-xml-mod' @{}
            Assert-True ((Test-Blocked $lateStop) -and $lateStop.Raw.Contains('late-existing.xml')) 'Claude Code missed late modified XML after omitted-response PostToolUse'

            # PowerShell tool late write + sequential backgrounded then synchronous command.
            $latePsBsl = Join-Path $Project 'src/cf/late-ps.bsl'
            [void](Invoke-Hook 'claude-code' 'PreToolUse' 'late-ps-seq' @{ command = '.\bg.ps1' } 'PowerShell' -CallId 'late-5a')
            [void](Invoke-Hook 'claude-code' 'PostToolUse' 'late-ps-seq' @{ command = '.\bg.ps1' } 'PowerShell' @{ stdout = ''; stderr = ''; exitCode = 0 } -CallId 'late-5a')
            [void](Invoke-Hook 'claude-code' 'PreToolUse' 'late-ps-seq' @{ command = 'echo ok' } 'Bash' -CallId 'late-5b')
            [void](Invoke-Hook 'claude-code' 'PostToolUse' 'late-ps-seq' @{ command = 'echo ok' } 'Bash' @{ stdout = "ok`n"; stderr = '' } -CallId 'late-5b')
            Write-Fixture $latePsBsl 'late powershell bsl'
            $lateStop = Invoke-Hook 'claude-code' 'Stop' 'late-ps-seq' @{}
            Assert-True ((Test-Blocked $lateStop) -and $lateStop.Raw.Contains('late-ps.bsl')) 'Claude Code lost deferred baseline after a subsequent synchronous shell command'

            # Empty success with no writes passes and does not flag pre-existing files.
            [void](Invoke-Hook 'claude-code' 'PreToolUse' 'late-noop' @{ command = 'true' } 'Bash' -CallId 'late-6')
            [void](Invoke-Hook 'claude-code' 'PostToolUse' 'late-noop' @{ command = 'true' } 'Bash' @{ stdout = ''; stderr = ''; interrupted = $false } -CallId 'late-6')
            $noopStop = Invoke-Hook 'claude-code' 'Stop' 'late-noop' @{}
            Assert-True (-not (Test-Blocked $noopStop) -and -not $noopStop.StdErr) 'Claude Code falsely blocked an empty shell command with no file changes'

            # Post-Stop external modification in the same session is not flagged after deferred baseline cleanup.
            Write-Fixture $lateUntouched 'external edit after stop'
            Assert-True (-not (Test-Blocked (Invoke-Hook 'claude-code' 'Stop' 'late-noop' @{}))) 'Claude Code kept deferred shell baseline across Stop'

            # Normal synchronous write with empty stdout is tracked once and verified cleanly.
            $syncOnce = Join-Path $Project 'src/cf/sync-once.bsl'
            [void](Invoke-Hook 'claude-code' 'PreToolUse' 'late-sync-once' @{ command = '.\gen.ps1' } 'Bash' -CallId 'late-7')
            Write-Fixture $syncOnce $objectExample.bad
            $syncPost = Invoke-Hook 'claude-code' 'PostToolUse' 'late-sync-once' @{ command = '.\gen.ps1' } 'Bash' @{ stdout = ''; stderr = '' } -CallId 'late-7'
            Assert-True (([regex]::Matches([string]$syncPost.Json.hookSpecificOutput.additionalContext, 'get-object-in-loop')).Count -eq 1) 'Claude Code did not report normal shell write finding exactly once'
            [void](Invoke-Hook 'claude-code' 'PreToolUse' 'late-sync-once' @{ file_path = 'sync-once.bsl' } 'mcp__onec_syntax__syntaxcheck_file' -CallId 'late-7-chk')
            [void](Invoke-Hook 'claude-code' 'PostToolUse' 'late-sync-once' @{ file_path = 'sync-once.bsl' } 'mcp__onec_syntax__syntaxcheck_file' $lateCleanBsl -CallId 'late-7-chk')
            Assert-True (-not (Test-Blocked (Invoke-Hook 'claude-code' 'Stop' 'late-sync-once' @{}))) 'Claude Code re-blocked a verified synchronous shell write'

            # Late write verified before Stop (even after an earlier validator call) passes cleanly.
            $latePreVerified = Join-Path $Project 'src/cf/late-preverified.bsl'
            [void](Invoke-Hook 'claude-code' 'PreToolUse' 'late-preverify' @{ command = '.\bg.ps1' } 'Bash' -CallId 'late-8')
            [void](Invoke-Hook 'claude-code' 'PostToolUse' 'late-preverify' @{ command = '.\bg.ps1' } 'Bash' '' -CallId 'late-8')
            [void](Invoke-Hook 'claude-code' 'PostToolUse' 'late-preverify' @{ file_path = 'late-untouched.bsl' } 'mcp__onec_syntax__syntaxcheck_file' $lateCleanBsl -CallId 'late-8-early')
            Write-Fixture $latePreVerified 'verified before stop'
            [void](Invoke-Hook 'claude-code' 'PreToolUse' 'late-preverify' @{ file_path = 'late-preverified.bsl' } 'mcp__onec_syntax__syntaxcheck_file' -CallId 'late-8-chk')
            [void](Invoke-Hook 'claude-code' 'PostToolUse' 'late-preverify' @{ file_path = 'late-preverified.bsl' } 'mcp__onec_syntax__syntaxcheck_file' $lateCleanBsl -CallId 'late-8-chk')
            Assert-True (-not (Test-Blocked (Invoke-Hook 'claude-code' 'Stop' 'late-preverify' @{}))) 'Claude Code failed to credit validation of a late-written BSL before Stop'

            # Abandoned session deferred baseline never leaks into the next session.
            [void](Invoke-Hook 'claude-code' 'PreToolUse' 'late-abandoned-a' @{ command = '.\bg.ps1' } 'Bash' -CallId 'late-9')
            [void](Invoke-Hook 'claude-code' 'PostToolUse' 'late-abandoned-a' @{ command = '.\bg.ps1' } 'Bash' '' -CallId 'late-9')
            $lateLeaked = Join-Path $Project 'src/cf/late-leaked.bsl'
            Write-Fixture $lateLeaked 'written after session A'
            [void](Invoke-Hook 'claude-code' 'PostToolUse' 'late-next-b' @{ file_path = $lateLeaked } 'Read')
            Assert-True (-not (Test-Blocked (Invoke-Hook 'claude-code' 'Stop' 'late-next-b' @{}))) 'Claude Code leaked deferred shell state to the next session'

            # Multi-stop late writes (early empty PostToolUse): Stop 1 blocks on a.bsl, keeps refreshed baseline, Stop 2 blocks on b.bsl, Stop 3 allows and clears.
            $multiA = Join-Path $Project 'src/cf/multi-a.bsl'
            $multiB = Join-Path $Project 'src/cf/multi-b.bsl'
            [void](Invoke-Hook 'claude-code' 'PreToolUse' 'late-multi-empty' @{ command = '.\bg.ps1' } 'Bash' -CallId 'late-10' -PromptId 'p-multi-1')
            [void](Invoke-Hook 'claude-code' 'PostToolUse' 'late-multi-empty' @{ command = '.\bg.ps1' } 'Bash' '' -CallId 'late-10' -PromptId 'p-multi-1')
            Write-Fixture $multiA 'multi wave a'
            $s1 = Invoke-Hook 'claude-code' 'Stop' 'late-multi-empty' @{} -PromptId 'p-multi-1'
            Assert-True ((Test-Blocked $s1) -and $s1.Raw.Contains('multi-a.bsl')) 'Claude Code missed first late write on Stop 1'
            [void](Invoke-Hook 'claude-code' 'PreToolUse' 'late-multi-empty' @{ file_path = 'multi-a.bsl' } 'mcp__onec_syntax__syntaxcheck_file' -CallId 'late-10-a' -PromptId 'p-multi-1')
            [void](Invoke-Hook 'claude-code' 'PostToolUse' 'late-multi-empty' @{ file_path = 'multi-a.bsl' } 'mcp__onec_syntax__syntaxcheck_file' $lateCleanBsl -CallId 'late-10-a' -PromptId 'p-multi-1')
            Write-Fixture $multiB 'multi wave b'
            $s2 = Invoke-Hook 'claude-code' 'Stop' 'late-multi-empty' @{} -Round 1 -PromptId 'p-multi-1'
            Assert-True ((Test-Blocked $s2) -and $s2.Raw.Contains('multi-b.bsl') -and -not $s2.Raw.Contains('multi-a.bsl')) 'Claude Code lost second late write after first blocking Stop (empty PostToolUse)'
            [void](Invoke-Hook 'claude-code' 'PreToolUse' 'late-multi-empty' @{ file_path = 'multi-b.bsl' } 'mcp__onec_syntax__syntaxcheck_file' -CallId 'late-10-b' -PromptId 'p-multi-1')
            [void](Invoke-Hook 'claude-code' 'PostToolUse' 'late-multi-empty' @{ file_path = 'multi-b.bsl' } 'mcp__onec_syntax__syntaxcheck_file' $lateCleanBsl -CallId 'late-10-b' -PromptId 'p-multi-1')
            Assert-True (-not (Test-Blocked (Invoke-Hook 'claude-code' 'Stop' 'late-multi-empty' @{} -Round 2 -PromptId 'p-multi-1'))) 'Claude Code did not allow Stop after verifying both late waves'
            Write-Fixture $lateUntouched 'external edit after multi-stop allow'
            Assert-True (-not (Test-Blocked (Invoke-Hook 'claude-code' 'Stop' 'late-multi-empty' @{} -PromptId 'p-multi-1'))) 'Claude Code kept deferred baseline after allowing multi-stop'

            # Multi-stop late writes with explicit run_in_background + backgroundTaskId.
            $bgA = Join-Path $Project 'src/cf/bg-multi-a.bsl'
            $bgB = Join-Path $Project 'src/cf/bg-multi-b.bsl'
            $bgArgs = @{ command = '.\bg.ps1'; run_in_background = $true }
            $bgResp = @{ stdout = ''; stderr = ''; backgroundTaskId = 'bg-task-11' }
            [void](Invoke-Hook 'claude-code' 'PreToolUse' 'late-multi-bg' $bgArgs 'Bash' -CallId 'late-11' -PromptId 'p-bg-1')
            [void](Invoke-Hook 'claude-code' 'PostToolUse' 'late-multi-bg' $bgArgs 'Bash' $bgResp -CallId 'late-11' -PromptId 'p-bg-1')
            Write-Fixture $bgA 'bg wave a'
            $s1 = Invoke-Hook 'claude-code' 'Stop' 'late-multi-bg' @{} -PromptId 'p-bg-1'
            Assert-True ((Test-Blocked $s1) -and $s1.Raw.Contains('bg-multi-a.bsl')) 'Claude Code missed first background-task write on Stop 1'
            [void](Invoke-Hook 'claude-code' 'PreToolUse' 'late-multi-bg' @{ file_path = 'bg-multi-a.bsl' } 'mcp__onec_syntax__syntaxcheck_file' -CallId 'late-11-a' -PromptId 'p-bg-1')
            [void](Invoke-Hook 'claude-code' 'PostToolUse' 'late-multi-bg' @{ file_path = 'bg-multi-a.bsl' } 'mcp__onec_syntax__syntaxcheck_file' $lateCleanBsl -CallId 'late-11-a' -PromptId 'p-bg-1')
            Write-Fixture $bgB 'bg wave b'
            $s2 = Invoke-Hook 'claude-code' 'Stop' 'late-multi-bg' @{} -Round 1 -PromptId 'p-bg-1'
            Assert-True ((Test-Blocked $s2) -and $s2.Raw.Contains('bg-multi-b.bsl') -and -not $s2.Raw.Contains('bg-multi-a.bsl')) 'Claude Code lost second background-task write after first blocking Stop'

            # Running shell task in Stop.background_tasks preserves baseline across allowing Stop 1.
            $inflightA = Join-Path $Project 'src/cf/inflight-a.bsl'
            [void](Invoke-Hook 'claude-code' 'PreToolUse' 'late-inflight' @{ command = '.\bg.ps1' } 'Bash' -CallId 'late-12' -PromptId 'p-if-1')
            [void](Invoke-Hook 'claude-code' 'PostToolUse' 'late-inflight' @{ command = '.\bg.ps1' } 'Bash' @{ stdout = ''; stderr = ''; backgroundTaskId = 'task-12' } -CallId 'late-12' -PromptId 'p-if-1')
            $runningBg = @(@{ id = 'task-12'; type = 'shell'; status = 'running'; description = 'bg build'; command = '.\bg.ps1' })
            $s1 = Invoke-Hook 'claude-code' 'Stop' 'late-inflight' @{} -PromptId 'p-if-1' -BackgroundTasks $runningBg
            Assert-True (-not (Test-Blocked $s1)) 'Claude Code blocked Stop 1 before any file changed'
            Write-Fixture $inflightA 'written while running in background'
            $s2 = Invoke-Hook 'claude-code' 'Stop' 'late-inflight' @{} -PromptId 'p-if-2' -BackgroundTasks @()
            Assert-True ((Test-Blocked $s2) -and $s2.Raw.Contains('inflight-a.bsl')) 'Claude Code lost late write after Stop 1 with running shell task in background_tasks'
            [void](Invoke-Hook 'claude-code' 'PreToolUse' 'late-inflight' @{ file_path = 'inflight-a.bsl' } 'mcp__onec_syntax__syntaxcheck_file' -CallId 'late-12-chk' -PromptId 'p-if-2')
            [void](Invoke-Hook 'claude-code' 'PostToolUse' 'late-inflight' @{ file_path = 'inflight-a.bsl' } 'mcp__onec_syntax__syntaxcheck_file' $lateCleanBsl -CallId 'late-12-chk' -PromptId 'p-if-2')
            Assert-True (-not (Test-Blocked (Invoke-Hook 'claude-code' 'Stop' 'late-inflight' @{} -Round 1 -PromptId 'p-if-2' -BackgroundTasks @()))) 'Claude Code did not clear verified inflight BSL'

            # Explicit string response "Command running in background with ID: ..." is treated as background.
            $noticeFile = Join-Path $Project 'src/cf/bg-notice.bsl'
            [void](Invoke-Hook 'claude-code' 'PreToolUse' 'late-notice' @{ command = '.\bg.ps1' } 'Bash' -CallId 'late-13' -PromptId 'p-nt-1')
            [void](Invoke-Hook 'claude-code' 'PostToolUse' 'late-notice' @{ command = '.\bg.ps1' } 'Bash' 'Command running in background with ID: bg-13' -CallId 'late-13' -PromptId 'p-nt-1')
            Write-Fixture $noticeFile 'written by string-notice background command'
            $sNotice = Invoke-Hook 'claude-code' 'Stop' 'late-notice' @{} -PromptId 'p-nt-2'
            Assert-True ((Test-Blocked $sNotice) -and $sNotice.Raw.Contains('bg-notice.bsl')) 'Claude Code missed late write after string background notice'

            # User interruption (Esc -> no Stop) after empty-output command does not attribute later user edits in the next prompt of the same session.
            $escUserFile = Join-Path $Project 'src/cf/esc-user.bsl'
            [void](Invoke-Hook 'claude-code' 'PreToolUse' 'late-esc-same-session' @{ command = 'mkdir tmp-noop' } 'Bash' -CallId 'late-14' -PromptId 'p-esc-1')
            [void](Invoke-Hook 'claude-code' 'PostToolUse' 'late-esc-same-session' @{ command = 'mkdir tmp-noop' } 'Bash' '' -CallId 'late-14' -PromptId 'p-esc-1')
            Write-Fixture $escUserFile 'manual user edit after Esc'
            $sEsc = Invoke-Hook 'claude-code' 'Stop' 'late-esc-same-session' @{} -PromptId 'p-esc-2'
            Assert-True (-not (Test-Blocked $sEsc) -and -not $sEsc.StdErr) 'Claude Code falsely attributed user edit after Esc interruption to an earlier empty-output command'

            Pass 'Claude Code late BSL/XML writes after early empty PostToolUse (COM-12991)'
        }

        $race = "race-$tool"
        $racePath = Join-Path $Project 'src/cf/race.bsl'
        $checkArgs = @{ file_path = 'race.bsl' } # relative to EXPORT_PATH
        $syntaxTool = 'mcp__onec_syntax__syntaxcheck_file'
        $clean = @{ structuredContent = @{ diagnostics = @(); summary = @{ total = 0; returned = 0; truncated = $false } } }
        Write-Fixture $racePath 'version one'
        [void](Invoke-Hook $tool 'PostToolUse' $race @{ file_path = $racePath } 'Write')
        [void](Invoke-Hook $tool 'PreToolUse' $race $checkArgs $syntaxTool -CallId 'checking')
        Write-Fixture $racePath 'version two'
        [void](Invoke-Hook $tool 'PostToolUse' $race @{ file_path = $racePath } 'Write')
        [void](Invoke-Hook $tool 'PostToolUse' $race $checkArgs $syntaxTool $clean -CallId 'checking')
        if ($tool -eq 'cursor') { [void](Invoke-Hook $tool 'afterMCPExecution' $race $checkArgs $syntaxTool $clean) }
        Assert-True (Test-Blocked (Invoke-Hook $tool 'Stop' $race @{})) "$tool credited a check that started before a rewrite"
        [void](Invoke-Hook $tool 'PreToolUse' $race $checkArgs $syntaxTool -CallId 'fresh')
        [void](Invoke-Hook $tool $checkEvent $race $checkArgs $syntaxTool $clean -CallId 'fresh')
        Assert-True (-not (Test-Blocked (Invoke-Hook $tool 'Stop' $race @{}))) "$tool missed the new revision relative to EXPORT_PATH"
        Pass "$tool validation bound to the checked revision and export-relative path"

        $dshSession = "dsh-$tool"
        $dshPath = 'src/cf/race.bsl'
        [void](Invoke-Hook $tool 'PostToolUse' $dshSession @{ file_path = $racePath } 'Write')
        $dshResult = @{ value = @{ ok = $true; files = @(@{ path = $dshPath; ok = $true; result = @{ items = @(@{ severity = 1 }) } }) } }
        [void](Invoke-Hook $tool $checkEvent $dshSession @{ paths = @($dshPath) } 'onec_bsl_check' $dshResult)
        Assert-True (Test-Blocked (Invoke-Hook $tool 'Stop' $dshSession @{})) "$tool accepted a DSH error diagnostic"
        $dshResult.value.files[0].result.items = @()
        [void](Invoke-Hook $tool $checkEvent $dshSession @{ paths = @($dshPath) } 'onec_bsl_check' $dshResult)
        Assert-True (-not (Test-Blocked (Invoke-Hook $tool 'Stop' $dshSession @{}))) "$tool ignored a clean DSH file result"
        Pass "$tool DSH onec_bsl_check per-file results"

        $readSession = "read-$tool"
        [void](Invoke-Hook $tool 'PostToolUse' $readSession @{ file_path = $generated } 'Read')
        Assert-True (-not (Test-Blocked (Invoke-Hook $tool 'Stop' $readSession @{}))) "$tool treated a read as an edit"
        Pass "$tool read-only session"

        $retryFile = Join-Path $Project 'retry.bsl'
        Write-Fixture $retryFile 'retry probe'
        $retrySession = "retry-$tool"
        [void](Invoke-Hook $tool 'PostToolUse' $retrySession @{ file_path = $retryFile })
        foreach ($attempt in 1..3) {
            Assert-True (Test-Blocked (Invoke-Hook $tool 'Stop' $retrySession @{})) "$tool retry $attempt was not blocked"
        }
        $exhausted = Invoke-Hook $tool 'Stop' $retrySession @{} -Round 3
        Assert-True (-not (Test-Blocked $exhausted) -and ($exhausted.Raw + $exhausted.StdErr).Contains('retry.bsl')) "$tool lost unverified status after FIX_MAX_RETRIES"
        Pass "$tool FIX_MAX_RETRIES limit"

        $dangerous = @(
            'git reset --hard',
            'git push origin main --force',
            'git push -uf origin main',
            'git -C repo push --force',
            'git -C "repo with spaces" push origin -fu',
            'rm -rf src/cf',
            '1cv8.exe DESIGNER /RestoreIB backup.dt',
            'ibcmd infobase config save /EraseData',
            'git clean -fdx src/cf',
            'taskkill /F /IM 1cv8.exe',
            'ibcmd infobase restore --db-path=C:\ib backup.dt',
            'Remove-Item C:\ib\1Cv8.1CD',
            'rac infobase --cluster=abc drop --infobase=def',
            '1cv8.exe DESIGNER /F C:\ib -ConfigurationRepositoryUnbindCfg',
            '1cv8.exe DESIGNER /F C:\ib /ConfigurationRepositoryUnLock /force',
            '1cv8.exe DESIGNER /F C:\ib -ConfigurationRepositoryUnLock -force',
            '1cv8.exe DESIGNER /F C:\ib /ManageCfgSupport /DisableSupport',
            '1cv8.exe DESIGNER /F C:\ib -ManageCfgSupport -disableSupport',
            '1cv8.exe DESIGNER /F C:\ib -RestoreIB backup.dt',
            '1cv8.exe DESIGNER /F C:\ib -EraseData'
        )
        $shellEvent = if ($tool -eq 'cursor') { 'beforeShellExecution' } else { 'PreToolUse' }
        $safe = Invoke-Hook $tool $shellEvent "safe-$tool" @{ command = 'git -C repo push -u origin main' } 'Bash'
        Assert-True (-not (Test-Denied $safe)) "$tool rejected ordinary push"
        foreach ($command in $dangerous) {
            $result = Invoke-Hook $tool $shellEvent "danger-$tool" @{ command = $command } 'Bash'
            Assert-True (Test-Denied $result) "$tool allowed dangerous command: $command ($($result.Raw))"
        }
        $envRead = Invoke-Hook $tool 'PreToolUse' "env-read-$tool" @{ file_path = (Join-Path $Project '.env') } 'Read'
        Assert-True (-not (Test-Denied $envRead)) "$tool blocked a .env read: $($envRead.Raw)"
        foreach ($command in @('cat .env', 'printenv IB_PASSWORD')) {
            $result = Invoke-Hook $tool $shellEvent "env-$tool" @{ command = $command } 'Bash'
            Assert-True (-not (Test-Denied $result)) "$tool blocked a read: $command ($($result.Raw))"
        }
        Pass "$tool dangerous commands are blocked; .env and password reads are not"

        $rootUuid = '11111111-1111-1111-1111-111111111111'
        $lockedUuid = '22222222-2222-2222-2222-222222222222'
        $configXml = "<?xml version=`"1.0`"?><MetaDataObject><Configuration uuid=`"$rootUuid`"><Properties><Name>Probe</Name></Properties></Configuration></MetaDataObject>"
        $lockedXml = "<?xml version=`"1.0`"?><MetaDataObject><Catalog uuid=`"$lockedUuid`"><Properties><Name>Locked</Name></Properties></Catalog></MetaDataObject>"
        Write-Fixture (Join-Path $Project 'src/cf/Configuration.xml') $configXml
        Write-Fixture (Join-Path $Project 'src/cf/Catalogs/Locked.xml') $lockedXml
        $bin = "{6,0,1,aaaaaaaa-0000-0000-0000-000000000000,0,bbbbbbbb-0000-0000-0000-000000000000,`"1.0.0.1`",`"Vendor`",`"Typical`",2,1,0,$rootUuid,$rootUuid,0,0,$lockedUuid,$lockedUuid}"
        Write-Fixture (Join-Path $Project 'src/cf/Ext/ParentConfigurations.bin') $bin
        if ($tool -eq 'codex') {
            $support = Invoke-Hook $tool 'PreToolUse' "support-$tool" @{ command = "*** Begin Patch`n*** Update File: src/cf/Catalogs/Locked.xml`n*** End Patch" } 'apply_patch'
        } else {
            $support = Invoke-Hook $tool 'PreToolUse' "support-$tool" @{ file_path = (Join-Path $Project 'src/cf/Catalogs/Locked.xml') }
        }
        Assert-True (-not (Test-Denied $support) -and $support.Raw -match 'support-guard') "$tool support guard did not warn by default: $($support.Raw)"
        Pass "$tool vendor-support object warns by default"
    }

    Write-Fixture (Join-Path $Project '.dev.env') "EXPORT_PATH=src/cf`nINFOBASE_PATH=`nINFOBASE_ROLE=prod`nCODE_OWNER=user`nFIX_MAX_RETRIES=3`nSUPPORT_GUARD=`nDANGEROUS_COMMANDS_HOOK=on`n"
    foreach ($tool in @('claude-code', 'codex', 'cursor')) {
        $prod = Invoke-Hook $tool 'PreToolUse' "prod-$tool" @{ command = '1cv8.exe DESIGNER /UpdateDBCfg' } 'Bash'
        Assert-True (Test-Denied $prod) "$tool allowed a production infobase mutation"
    }
    Pass 'production infobase mutation is blocked in every host'

    Invoke-Installer $Project @('remove', '-Tool', 'codex')
    Assert-True ([IO.File]::ReadAllText((Join-Path $Project '.codex/hooks.json')) -notmatch 'agent-guard\.mjs') 'scoped remove left our Codex registration'
    Assert-True ([IO.File]::ReadAllText((Join-Path $Project '.codex/hooks.json')) -match 'foreign-codex') 'scoped remove lost the foreign Codex hook'
    Assert-True ([IO.File]::ReadAllText((Join-Path $Project '.claude/settings.json')) -match 'agent-guard\.mjs') 'scoped remove touched Claude hooks'
    Assert-True (Test-Path -LiteralPath (Join-Path $Project '.ai-rules/hooks/agent-guard.mjs')) 'scoped remove deleted the shared runtime still owned by other tools'
    Pass 'scoped remove preserves foreign hooks and other owners'

    Invoke-Installer $Project @('remove')
    Assert-ForeignHooks 'remove'
    foreach ($path in @('.claude/settings.json', '.codex/hooks.json', '.cursor/hooks.json')) {
        Assert-True ([IO.File]::ReadAllText((Join-Path $Project $path)) -notmatch 'agent-guard\.mjs') "remove left our registration in $path"
    }
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $Project '.ai-rules/hooks/agent-guard.mjs'))) 'remove left our hook runtime'
    Pass 'remove deletes only our hooks and runtime'

    $optOut = Join-Path $Work 'opt-out'
    New-ProjectFixture $optOut
    Invoke-Installer $optOut @('init', '-Tools', 'claude-code,codex,cursor')
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $optOut '.ai-rules/hooks/agent-guard.mjs'))) 'noninteractive init installed hooks without consent'
    Assert-True ([IO.File]::ReadAllText((Join-Path $optOut '.claude/settings.json')) -notmatch 'agent-guard\.mjs') 'opt-out config contains our hook'
    Assert-True ([IO.File]::ReadAllText((Join-Path $optOut '.dev.env')) -notmatch '(?m)^DANGEROUS_COMMANDS_HOOK=on') 'install without -DangerousCommandsHook turned the guard on'
    Pass 'noninteractive install requires explicit hook consent'

    # doctor compares the handlers recorded in the manifest with each tool's config.
    $script:DoctorRoot = Join-Path $Work 'doctor'
    New-ProjectFixture $script:DoctorRoot
    $settings = Join-Path $script:DoctorRoot '.claude/settings.json'
    function Get-InstallerLog([string[]]$Arguments) {
        Invoke-Installer $script:DoctorRoot $Arguments
        return [IO.File]::ReadAllText((Get-ChildItem -LiteralPath $Work -Filter 'install-*.log' | Sort-Object LastWriteTimeUtc, Name | Select-Object -Last 1).FullName)
    }
    function Edit-Settings([scriptblock]$Change) {
        $config = Read-Json $settings
        & $Change $config
        Write-Fixture $settings ($config | ConvertTo-Json -Depth 30)
    }
    function Get-ClaudeCommands([string]$Event) { return @((Read-Json $settings).hooks.$Event | ForEach-Object { $_.hooks } | ForEach-Object { $_.command }) }

    $logs = @(Get-InstallerLog @('init', '-Tools', 'claude-code,codex,cursor,gemini,qwen,copilot', '-InstallHooks'))
    $logs += Get-InstallerLog @('add', '-Tool', 'dsh')
    Assert-True ((Get-InstallerLog @('doctor')) -match ' 21 recorded handler\(s\) registered') 'doctor does not confirm the handlers of a fresh install'
    Edit-Settings { param($c) $c.hooks.PSObject.Properties.Remove('Stop'); $c.hooks.PostToolUse = @($c.hooks.PostToolUse) + @($c.hooks.PostToolUse) }
    $before = [IO.File]::ReadAllText($settings)
    $log = Get-InstallerLog @('doctor')
    Assert-True ($log -match 'settings\.json: Stop has no handler with the recorded command') 'doctor missed a removed handler'
    Assert-True ($log -match 'settings\.json: PostToolUse has the recorded command 2 times') 'doctor missed a duplicated handler'
    Assert-True ($log -match 'Mismatches with the manifest: 2\b' -and $log -notmatch 'foreign-claude') 'doctor reported a foreign handler'
    Assert-True ([IO.File]::ReadAllText($settings) -ceq $before) 'doctor changed the settings'
    $logs += Get-InstallerLog @('update')
    foreach ($event in @('PreToolUse', 'PostToolUse', 'Stop')) { Assert-True (@((Get-ClaudeCommands $event) -match 'agent-guard\.mjs').Count -eq 1) "update did not leave one $event handler" }
    Assert-True (@(Get-ClaudeCommands 'PreToolUse') -contains 'node foreign-claude.js' -and (Read-Json $settings).theme -eq 'foreign') 'update lost foreign settings'
    Assert-True ((Get-InstallerLog @('doctor')) -match ' 21 recorded handler') 'doctor still reports a mismatch after update'
    foreach ($text in @('[]', '{"hooks":[1,"x"]}', '{"hooks":{"Stop":"x","PreToolUse":[null,{"hooks":[1]}]}}', '{"hooks": ')) {
        Write-Fixture $settings $text
        Assert-True ((Get-InstallerLog @('doctor')) -match 'WARN:   \.claude/settings\.json: ') "doctor is silent about $text"
    }
    Pass 'doctor reports recorded handlers missing from or duplicated in the config'

    Assert-True (@($logs | Where-Object { $_ -cmatch '(?m)^(Checked|Ok|Skipped|Violations)\s' }).Count -eq 0) 'init, add or update prints an internal result table'
    Pass 'init, add and update print no internal result tables'

    Write-Host "$script:Passed checks passed." -ForegroundColor Green
}
finally {
    $tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
    if ((Split-Path ([IO.Path]::GetFullPath($Work)) -Parent) -ne $tempRoot -or (Split-Path $Work -Leaf) -notmatch '^agent-hooks-[0-9a-f]{32}$') { throw "Unexpected fixture path: $Work" }
    if (Test-Path -LiteralPath $Work) { Remove-Item -LiteralPath $Work -Recurse -Force -ErrorAction SilentlyContinue }
}
