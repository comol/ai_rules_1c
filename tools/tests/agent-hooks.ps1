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

function Get-OwnCommand([string]$Tool) {
    $path = switch ($Tool) {
        'claude-code' { Join-Path $Project '.claude/settings.json' }
        'codex' { Join-Path $Project '.codex/hooks.json' }
        'cursor' { Join-Path $Project '.cursor/hooks.json' }
    }
    $config = Read-Json $path
    if ($Tool -eq 'cursor') {
        return @($config.hooks.preToolUse | Where-Object { $_.command -match 'agent-guard\.mjs' })[0].command
    }
    $group = @($config.hooks.PreToolUse | Where-Object { @($_.hooks.command) -match 'agent-guard\.mjs' })[0]
    return @($group.hooks | Where-Object { $_.command -match 'agent-guard\.mjs' })[0].command
}

function Invoke-Hook([string]$Tool, [string]$Event, [string]$Session, [object]$ToolInput, [string]$ToolName = 'Edit', $Response = $null) {
    $inputObject = [ordered]@{
        hook_event_name = $Event
        session_id = $Session
        conversation_id = $Session
        generation_id = $Session
        cwd = $Project
        workspace_roots = @($Project)
        tool_name = $ToolName
        tool_input = $ToolInput
    }
    if ($null -ne $Response) { $inputObject['tool_response'] = $Response; $inputObject['tool_output'] = $Response }
    $json = $inputObject | ConvertTo-Json -Depth 12 -Compress
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = 'cmd.exe'
    $psi.Arguments = '/d /c ' + (Get-OwnCommand $Tool)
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
    foreach ($tool in @('claude-code', 'codex', 'cursor')) {
        $configPath = if ($tool -eq 'claude-code') { '.claude/settings.json' } elseif ($tool -eq 'codex') { '.codex/hooks.json' } else { '.cursor/hooks.json' }
        $raw = [IO.File]::ReadAllText((Join-Path $Project $configPath))
        $ownCount = ([regex]::Matches($raw, 'agent-guard\.mjs')).Count
        Assert-True ($ownCount -eq $(if ($tool -eq 'cursor') { 7 } else { 3 })) "$tool duplicate or missing registrations after update"
        Pass "$tool installer preserves foreign hooks and is idempotent"

        foreach ($extension in @('bsl', 'xml')) {
            $file = Join-Path $Project "probe.$extension"
            Write-Fixture $file $(if ($extension -eq 'bsl') { 'probe text' } else { '<probe/>' })
            $session = "gate-$tool-$extension"
            [void](Invoke-Hook $tool 'PostToolUse' $session @{ file_path = $file })
            $stop = Invoke-Hook $tool 'Stop' $session @{}
            Assert-True (Test-Blocked $stop) "$tool $extension completion gate did not block"
            $validator = if ($extension -eq 'bsl') { 'mcp__onec_syntax__syntaxcheck_file' } else { 'mcp__onec_code__verify_xml' }
            [void](Invoke-Hook $tool 'PostToolUse' $session @{ file_path = $file } $validator @{ success = $true; isError = $false })
            $verified = Invoke-Hook $tool 'Stop' $session @{}
            Assert-True (-not (Test-Blocked $verified)) "$tool $extension gate ignored successful validation"
            Pass "$tool $extension completion gate and validation evidence"
        }

        $retryFile = Join-Path $Project 'retry.bsl'
        Write-Fixture $retryFile 'retry probe'
        $retrySession = "retry-$tool"
        [void](Invoke-Hook $tool 'PostToolUse' $retrySession @{ file_path = $retryFile })
        foreach ($attempt in 1..3) {
            Assert-True (Test-Blocked (Invoke-Hook $tool 'Stop' $retrySession @{})) "$tool retry $attempt was not blocked"
        }
        Assert-True (-not (Test-Blocked (Invoke-Hook $tool 'Stop' $retrySession @{}))) "$tool exceeded FIX_MAX_RETRIES"
        Pass "$tool FIX_MAX_RETRIES limit"

        $dangerous = @(
            'git reset --hard',
            'git push origin main --force',
            'rm -rf src/cf',
            '1cv8.exe DESIGNER /RestoreIB backup.dt',
            'ibcmd infobase config save /EraseData',
            'cat .env',
            'printenv IB_PASSWORD'
        )
        foreach ($command in $dangerous) {
            $result = Invoke-Hook $tool 'PreToolUse' "danger-$tool" @{ command = $command } 'Bash'
            Assert-True (Test-Denied $result) "$tool allowed dangerous command: $command ($($result.Raw))"
        }
        $secret = Invoke-Hook $tool 'PreToolUse' "secret-$tool" @{ file_path = (Join-Path $Project '.env') } 'Read'
        Assert-True (Test-Denied $secret) "$tool allowed direct .env read"
        Pass "$tool dangerous commands and secret reads are blocked"

        $rootUuid = '11111111-1111-1111-1111-111111111111'
        $lockedUuid = '22222222-2222-2222-2222-222222222222'
        $configXml = "<?xml version=`"1.0`"?><MetaDataObject><Configuration uuid=`"$rootUuid`"><Properties><Name>Probe</Name></Properties></Configuration></MetaDataObject>"
        $lockedXml = "<?xml version=`"1.0`"?><MetaDataObject><Catalog uuid=`"$lockedUuid`"><Properties><Name>Locked</Name></Properties></Catalog></MetaDataObject>"
        Write-Fixture (Join-Path $Project 'src/cf/Configuration.xml') $configXml
        Write-Fixture (Join-Path $Project 'src/cf/Catalogs/Locked.xml') $lockedXml
        $bin = "{6,0,1,aaaaaaaa-0000-0000-0000-000000000000,0,bbbbbbbb-0000-0000-0000-000000000000,`"1.0.0.1`",`"Vendor`",`"Typical`",2,1,0,$rootUuid,$rootUuid,0,0,$lockedUuid,$lockedUuid}"
        Write-Fixture (Join-Path $Project 'src/cf/Ext/ParentConfigurations.bin') $bin
        $support = Invoke-Hook $tool 'PreToolUse' "support-$tool" @{ file_path = (Join-Path $Project 'src/cf/Catalogs/Locked.xml') }
        Assert-True (-not (Test-Denied $support) -and $support.Raw -match 'support-guard') "$tool support guard did not warn by default: $($support.Raw)"
        Pass "$tool vendor-support object warns by default"
    }

    Write-Fixture (Join-Path $Project '.dev.env') "EXPORT_PATH=src/cf`nINFOBASE_PATH=`nINFOBASE_ROLE=prod`nCODE_OWNER=user`nFIX_MAX_RETRIES=3`nSUPPORT_GUARD=`n"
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
    Pass 'noninteractive install requires explicit hook consent'

    Write-Host "$script:Passed checks passed." -ForegroundColor Green
}
finally {
    if (Test-Path -LiteralPath $Work) { Remove-Item -LiteralPath $Work -Recurse -Force -ErrorAction SilentlyContinue }
}
