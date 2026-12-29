#Requires -Version 5.1
<#
.SYNOPSIS
    Offline installer regressions for extended IDE adapters (copilot, windsurf,
    roocode, gemini, kiro, yandex) and optional 1C domain packs (`-Packs`, `packs`).
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$RepoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$Installer = Join-Path $RepoRoot 'install.ps1'
$Work = Join-Path ([IO.Path]::GetTempPath()) ('1c-packs-adapters-' + [guid]::NewGuid().ToString('N'))
$SourceRoot = Join-Path $Work 'source'
$Utf8 = New-Object Text.UTF8Encoding $false
$script:Passed = 0

function Write-Fixture([string]$Path, [string]$Text) {
    [void][IO.Directory]::CreateDirectory((Split-Path $Path -Parent))
    [IO.File]::WriteAllText($Path, $Text, $Utf8)
}

function Assert-True($Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

function Invoke-Installer([string]$Project, [string[]]$Arguments) {
    $log = Join-Path $Work ('run-' + [guid]::NewGuid().ToString('N') + '.log')
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $Installer @Arguments `
        -ProjectRoot $Project -Source $SourceRoot -NonInteractive -McpMode managed *> $log
    if ($LASTEXITCODE -ne 0) {
        throw "Installer exit $LASTEXITCODE for $($Arguments -join ' '):`n$(Get-Content -LiteralPath $log -Raw)"
    }
    return (Get-Content -LiteralPath $log -Raw)
}

function Pass([string]$Name) {
    $script:Passed++
    Write-Host "OK  $Name"
}

function Assert-KeptWorkflow($Project, $Name, $Before, $EditedDir) {
    $after = [IO.File]::ReadAllText((Join-Path $Project '.ai-rules.json')) | ConvertFrom-Json
    foreach ($dir in @('workflows', 'commands-1c')) {
        $rel = ".windsurf/$dir/$Name.md"
        $entry = $after.files.$rel
        $expected = $Before.files.$rel
        $text = [IO.File]::ReadAllText((Join-Path $Project $rel))
        Assert-True ($entry.installedHash -and $entry.installedHash -eq $expected.installedHash -and
            $entry.source -eq $expected.source -and $entry.owners -contains 'windsurf') "Lost ownership or baseline of $rel"
        Assert-True ([bool]$entry.userModified -eq ($dir -eq $EditedDir)) "Wrong userModified flag on $rel"
        if ($dir -eq $EditedDir) {
            Assert-True ($text.EndsWith('local edit')) "Lost local edit in $rel"
        } else {
            Assert-True ((Get-FileHash -LiteralPath (Join-Path $Project $rel)).Hash -eq $expected.installedHash) "Changed $rel"
        }
        if ($dir -eq 'workflows') {
            Assert-True ($text.Contains(".windsurf/commands-1c/$Name.md")) "Lost link for $Name"
        }
    }
}

try {
    [void][IO.Directory]::CreateDirectory($SourceRoot)
    Copy-Item -LiteralPath (Join-Path $RepoRoot 'adapters') -Destination $SourceRoot -Recurse
    Copy-Item -LiteralPath (Join-Path $RepoRoot 'content/packs') -Destination (Join-Path $SourceRoot 'content/packs') -Recurse
    Write-Fixture (Join-Path $SourceRoot 'AGENTS.md') '# Read content/rules/probe.md and content/skills/probe/SKILL.md on demand.'
    foreach ($file in @('USER-RULES.md', 'memory.md', 'LLM-RULES.md')) {
        Write-Fixture (Join-Path $SourceRoot $file) "# $file"
    }
    Write-Fixture (Join-Path $SourceRoot 'content/rules/probe.md') "---`ndescription: Fixture`nalwaysApply: false`ncategory: workflow`n---`n# Probe"
    Write-Fixture (Join-Path $SourceRoot 'content/commands/probe.md') "---`ndescription: Fixture command`nargumentHint: input`n---`n# Probe"
    Write-Fixture (Join-Path $SourceRoot 'content/skills/probe/SKILL.md') "---`nname: probe`ndescription: Fixture skill`n---`n# Probe"
    foreach ($name in @('explorer', 'cold-reader')) {
        $path = Join-Path $SourceRoot "content/agents/$name.md"
        [void][IO.Directory]::CreateDirectory((Split-Path $path -Parent))
        Copy-Item -LiteralPath (Join-Path $RepoRoot "content/agents/$name.md") -Destination $path
    }
    $catalog = '{"servers":[{"id":"fixture-http","url":"http://127.0.0.1:1/mcp","description":"fixture"},{"id":"fixture-stdio","command":"node","args":["probe.js"]}]}'
    Write-Fixture (Join-Path $SourceRoot 'content/mcp-servers.json') $catalog

    # 1. All 6 new IDE adapters + init with -Packs zup-hr
    $proj = Join-Path $Work 'multi'
    [void][IO.Directory]::CreateDirectory($proj)
    $null = Invoke-Installer $proj @('init', '-Tools', 'copilot,windsurf,roocode,gemini,kiro,yandex', '-Packs', 'zup-hr')

    foreach ($rel in @(
        '.github/copilot-instructions.md',
        '.github/rules-1c/probe.md',
        '.github/rules-1c/zup-hr-patterns.md',
        '.github/agents/cold-reader.agent.md',
        '.github/prompts/probe.prompt.md',
        '.github/skills/probe/SKILL.md',
        '.vscode/mcp.json',
        '.windsurf/rules-1c/probe.md',
        '.windsurf/workflows/probe.md',
        '.windsurf/skills/probe/SKILL.md',
        '.roo/rules-1c/probe.md',
        '.roo/commands/probe.md',
        '.roo/skills/probe/SKILL.md',
        '.roo/mcp.json',
        'GEMINI.md',
        '.gemini/rules-1c/probe.md',
        '.gemini/skills/probe/SKILL.md',
        '.gemini/settings.json',
        '.kiro/rules-1c/probe.md',
        '.kiro/skills/probe/SKILL.md',
        '.kiro/settings/mcp.json',
        '.codeassistant/rules-1c/probe.md',
        '.codeassistant/skills/probe/SKILL.md'
    )) {
        Assert-True (Test-Path -LiteralPath (Join-Path $proj $rel)) "Missing expected file: $rel"
    }

    # Verify VS Code / Copilot MCP schema uses top-level `servers`
    $vscodeMcp = Get-Content -LiteralPath (Join-Path $proj '.vscode/mcp.json') -Raw | ConvertFrom-Json
    Assert-True ($null -ne $vscodeMcp.servers.'fixture-http') 'Copilot .vscode/mcp.json missing servers.fixture-http'
    Assert-True ($vscodeMcp.servers.'fixture-http'.type -eq 'http') 'Copilot MCP entry type must be http'

    $rooMcp = [IO.File]::ReadAllText((Join-Path $proj '.roo/mcp.json')) | ConvertFrom-Json
    Assert-True ($rooMcp.mcpServers.'fixture-http'.type -eq 'streamable-http' -and
        $rooMcp.mcpServers.'fixture-http'.url -eq 'http://127.0.0.1:1/mcp') 'Roo HTTP transport missing'
    Assert-True ($rooMcp.mcpServers.'fixture-stdio'.command -eq 'node' -and
        -not $rooMcp.mcpServers.'fixture-stdio'.type) 'Roo applied HTTP transport to stdio'

    # Verify Gemini MCP schema uses `httpUrl`
    $geminiMcp = Get-Content -LiteralPath (Join-Path $proj '.gemini/settings.json') -Raw | ConvertFrom-Json
    Assert-True ($geminiMcp.mcpServers.'fixture-http'.httpUrl -eq 'http://127.0.0.1:1/mcp') 'Gemini MCP entry must use httpUrl'
    Pass '6 extended IDE adapters (copilot, windsurf, roocode, gemini, kiro, yandex) + init -Packs'

    # 2. Standalone packs list / add / update / remove
    $listOut = Invoke-Installer $proj @('packs', 'list')
    Assert-True ($listOut -match 'zup-hr\s+\[installed\s*\]') 'packs list did not show zup-hr as installed'
    Assert-True ($listOut -match 'meeting-to-tasks\s+\[not installed\]') 'packs list did not show meeting-to-tasks as not installed'

    $null = Invoke-Installer $proj @('packs', 'add', '-Packs', 'meeting-to-tasks')
    Assert-True (Test-Path -LiteralPath (Join-Path $proj '.github/skills/meeting-to-tasks/SKILL.md')) 'packs add did not install meeting-to-tasks skill'
    Assert-True (Test-Path -LiteralPath (Join-Path $proj '.codeassistant/skills/meeting-to-tasks/SKILL.md')) 'packs add did not install meeting-to-tasks for yandex'

    # Update preserves installed packs
    $null = Invoke-Installer $proj @('update')
    Assert-True (Test-Path -LiteralPath (Join-Path $proj '.github/rules-1c/zup-hr-patterns.md')) 'update dropped zup-hr pack'
    Assert-True (Test-Path -LiteralPath (Join-Path $proj '.github/skills/meeting-to-tasks/SKILL.md')) 'update dropped meeting-to-tasks pack'

    # Remove deletes pack files and updates manifest
    $null = Invoke-Installer $proj @('packs', 'remove', '-Packs', 'zup-hr')
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $proj '.github/rules-1c/zup-hr-patterns.md'))) 'packs remove left zup-hr rule in copilot'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $proj '.roo/rules-1c/zup-hr-patterns.md'))) 'packs remove left zup-hr rule in roocode'
    $manifest = Get-Content -LiteralPath (Join-Path $proj '.ai-rules.json') -Raw | ConvertFrom-Json
    Assert-True ($manifest.packs -notcontains 'zup-hr') 'packs remove left zup-hr in manifest.packs'
    Assert-True ($manifest.packs -contains 'meeting-to-tasks') 'packs remove dropped unrelated pack'
    Pass 'packs list, add, update preservation and remove'

    # 3. Scoped tool removal cleans up new adapter directories
    $null = Invoke-Installer $proj @('remove', 'gemini')
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $proj 'GEMINI.md'))) 'remove gemini left GEMINI.md'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $proj '.gemini/rules-1c/probe.md'))) 'remove gemini left rule'
    Pass 'scoped tool remove for new adapter'

    # 4. A pack with commands (1c-analyst) reaches DSH, Cursor, Claude Code and Codex
    $analyst = Join-Path $Work 'analyst'
    [void][IO.Directory]::CreateDirectory($analyst)
    $null = Invoke-Installer $analyst @('init', '-Tools', 'dsh,cursor,claude-code,codex', '-Packs', '1c-analyst')
    $expected = @(
        '.dsh/commands-1c/tz.md', '.cursor/commands/tz.md', '.claude/commands/tz.md', '.agents/skills/tz/SKILL.md',
        '.dsh/commands-1c/analyst-init.md', '.claude/commands/export-doc.md',
        '.dsh/rules-1c/analyst-contract.md', '.cursor/rules/analyst-contract.mdc',
        '.dsh/skills/1c-analyst-tz/templates/tz-1c.md', '.claude/skills/1c-analyst-interview/assets/project-template/CASES.md',
        '.agents/skills/humanizer-ru/LICENSE', '.cursor/skills/diagram-design/LICENSE'
    )
    foreach ($rel in $expected) {
        Assert-True (Test-Path -LiteralPath (Join-Path $analyst $rel)) "packs 1c-analyst did not place $rel"
    }
    $claudeTz = Get-Content -LiteralPath (Join-Path $analyst '.claude/commands/tz.md') -Raw
    Assert-True ($claudeTz -match '(?m)^argument-hint:') 'pack command skipped the Claude Code frontmatter transform'
    # Verify 1c-analyst-tz metadata block consistency checks and TZ object table / movement matrix
    $tzSkill = [IO.File]::ReadAllText((Join-Path $analyst '.dsh/skills/1c-analyst-tz/SKILL.md'), $Utf8)
    $tzTpl   = [IO.File]::ReadAllText((Join-Path $analyst '.dsh/skills/1c-analyst-tz/templates/tz-1c.md'), $Utf8)
    $tokStatusNew = [regex]::Unescape('\u041d\u043e\u0432\u044b\u0439')
    $tokStatusRen = [regex]::Unescape('\u041f\u0435\u0440\u0435\u0438\u043c\u0435\u043d\u043e\u0432\u0430\u043d \u0438\u0437')
    $tokPeriod    = [regex]::Unescape('\u041f\u0435\u0440\u0438\u043e\u0434')
    $tokDefType   = [regex]::Unescape('\u041e\u043f\u0440\u0435\u0434\u0435\u043b\u044f\u0435\u043c\u044b\u0439 \u0442\u0438\u043f')
    $tokRegCol    = [regex]::Unescape('\u0414\u043e\u043a\u0443\u043c\u0435\u043d\u0442-\u0440\u0435\u0433\u0438\u0441\u0442\u0440\u0430\u0442\u043e\u0440')
    function Assert-AnalystTzContract([string]$SkillText, [string]$TplText, [string]$Label) {
        Assert-True ($SkillText -match '(?i)Metadata block consistency check') "$Label missing metadata block consistency check"
        Assert-True ($SkillText -match '(?i)no duplicate object names' -and $SkillText -match '(?i)Graph integrity') "$Label missing uniqueness or graph integrity checks"
        Assert-True ($SkillText.Contains($tokStatusNew) -and $SkillText.Contains($tokStatusRen) -and $SkillText.Contains($tokPeriod)) "$Label missing lifecycle status or Period movement rule"
        Assert-True ($SkillText -match '(?i)numeric type' -and $SkillText -match '(?i)Never generate BSL code') "$Label missing numeric resource rule or BSL hard ban"
        Assert-True ($TplText.Contains($tokDefType) -and $TplText.Contains($tokStatusRen) -and $TplText.Contains($tokRegCol)) "$Label template missing canonical object order, lifecycle status or movement matrix"
    }
    Assert-AnalystTzContract -SkillText $tzSkill -TplText $tzTpl -Label '1c-analyst-tz'
    # Negative in-memory mutation check for 1c-analyst-tz
    foreach ($mut in @(
        @{ Name = 'drop block check'; S = ($tzSkill -replace 'Metadata block consistency check', 'Removed'); T = $tzTpl },
        @{ Name = 'drop graph integrity'; S = ($tzSkill -replace 'Graph integrity', 'Removed'); T = $tzTpl },
        @{ Name = 'drop movement matrix'; S = $tzSkill; T = ($tzTpl -replace [regex]::Escape($tokRegCol), 'Removed') }
    )) {
        $caught = $false
        try { Assert-AnalystTzContract -SkillText $mut.S -TplText $mut.T -Label $mut.Name } catch { $caught = $true }
        Assert-True $caught "1c-analyst-tz mutation not caught: $($mut.Name)"
    }
    $null = Invoke-Installer $analyst @('packs', 'remove', '-Packs', '1c-analyst')
    foreach ($rel in $expected) {
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $analyst $rel))) "packs remove left $rel"
    }
    Pass 'pack commands, rule and skills placed per adapter and removed'

    # 5. Windsurf / Devin Desktop caps a workflow file at 12000 characters
    # (adapters/windsurf.yaml `commands.maxChars`). A longer command becomes a
    # stub workflow pointing to its full text in `.windsurf/commands-1c/`.
    $longCmd = Join-Path $SourceRoot 'content/commands/longprobe.md'
    $longText = "---`ndescription: Long fixture command`nargumentHint: input`n---`n# Long probe`n" + (('Step text line for the long probe.' + "`n") * 400)
    Write-Fixture $longCmd $longText
    $commands = Join-Path $SourceRoot 'content/commands'
    foreach ($size in @(11999, 12000, 12001)) {
        Write-Fixture (Join-Path $commands "limit$size.md") ('x' * $size)
    }
    $description = 'd' * 11800
    Write-Fixture (Join-Path $commands 'verbose.md') ("---`ndescription: $description`n---`n" + ('y' * 500))
    Write-Fixture (Join-Path $commands 'foreign.md') '# working command'
    foreach ($name in @('editedstub', 'editedfull', 'reinit')) {
        Write-Fixture (Join-Path $commands "$name.md") $longText
    }
    $ws = Join-Path $Work 'windsurf'
    [void][IO.Directory]::CreateDirectory($ws)
    $null = Invoke-Installer $ws @('init', '-Tools', 'windsurf,roocode')
    $wsStubPath = Join-Path $ws '.windsurf/workflows/longprobe.md'
    $wsFullPath = Join-Path $ws '.windsurf/commands-1c/longprobe.md'
    foreach ($wf in Get-ChildItem -LiteralPath (Join-Path $ws '.windsurf/workflows') -Filter *.md) {
        $len = [IO.File]::ReadAllText($wf.FullName).Length
        Assert-True ($len -le 12000) "Windsurf workflow $($wf.Name) has $len characters, over the 12000 limit"
    }
    $stub = [IO.File]::ReadAllText($wsStubPath)
    Assert-True ($stub -match '(?m)^description:.*Long fixture command') 'long workflow stub lost its description'
    Assert-True ($stub.Contains('.windsurf/commands-1c/longprobe.md')) 'long workflow stub does not point to the full text'
    $fullText = [IO.File]::ReadAllText($wsFullPath)
    Assert-True ($fullText.Length -gt 12000 -and $fullText.Contains('# Long probe') -and $fullText -notmatch '(?m)^argumentHint:') 'full text of the long command is missing or not transformed'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $ws '.windsurf/commands-1c/probe.md'))) 'a short command got a full-text copy'
    Assert-True ([IO.File]::ReadAllText((Join-Path $ws '.roo/commands/longprobe.md')).Contains('Step text line')) 'the Windsurf limit leaked into another adapter'
    $wsManifest = Get-Content -LiteralPath (Join-Path $ws '.ai-rules.json') -Raw | ConvertFrom-Json
    Assert-True ($null -ne $wsManifest.files.'.windsurf/commands-1c/longprobe.md') 'full-text copy is not tracked in the manifest'
    foreach ($size in @(11999, 12000, 12001)) {
        $rel = ".windsurf/commands-1c/limit$size.md"
        Assert-True ((Test-Path -LiteralPath (Join-Path $ws $rel)) -eq ($size -gt 12000)) "Wrong limit for $size"
    }
    Assert-True ([IO.File]::ReadAllText((Join-Path $ws '.windsurf/workflows/verbose.md')).Contains('.windsurf/commands-1c/verbose.md') -and
        [IO.File]::ReadAllText((Join-Path $ws '.windsurf/commands-1c/verbose.md')).Contains($description)) 'Long description lost the link or the original text'

    # A foreign file blocks growth. Changes to either half block shrinking.
    $foreign = '.windsurf/commands-1c/foreign.md'
    $oldHash = $wsManifest.files.'.windsurf/workflows/foreign.md'.installedHash
    Write-Fixture (Join-Path $ws $foreign) 'foreign text'
    Write-Fixture (Join-Path $commands 'foreign.md') $longText
    [IO.File]::AppendAllText((Join-Path $ws '.windsurf/workflows/editedstub.md'), 'local edit')
    [IO.File]::AppendAllText((Join-Path $ws '.windsurf/commands-1c/editedfull.md'), 'local edit')
    $short = '# back under the limit'
    foreach ($name in @('editedstub', 'editedfull')) { Write-Fixture (Join-Path $commands "$name.md") $short }
    $log = Invoke-Installer $ws @('update')
    Assert-KeptWorkflow $ws 'editedstub' $wsManifest 'workflows'
    Assert-KeptWorkflow $ws 'editedfull' $wsManifest 'commands-1c'
    $wsManifest = Get-Content -LiteralPath (Join-Path $ws '.ai-rules.json') -Raw | ConvertFrom-Json
    Assert-True ($log.Contains($foreign) -and $wsManifest.foreignFiles.windsurf -contains $foreign -and
        -not $wsManifest.files.$foreign -and [IO.File]::ReadAllText((Join-Path $ws $foreign)) -eq 'foreign text') 'Foreign companion overwritten or claimed'
    Assert-True ($wsManifest.files.'.windsurf/workflows/foreign.md'.installedHash -eq $oldHash -and
        [IO.File]::ReadAllText((Join-Path $ws '.windsurf/workflows/foreign.md')) -eq '# working command') 'Conflict replaced the working command'
    Assert-True ((Test-Path -LiteralPath $wsFullPath) -and -not $wsManifest.files.'.windsurf/workflows/longprobe.md'.userModified -and
        -not $wsManifest.files.'.windsurf/commands-1c/longprobe.md'.userModified) 'update broke the stub or the full-text copy'

    Write-Fixture $longCmd "---`ndescription: Long fixture command`n---`n# Long probe, now short"
    $forced = '.windsurf/commands-1c/editedfull.md'
    $null = Invoke-Installer $ws @('update', '-ForcePaths', $forced)
    $afterForce = [IO.File]::ReadAllText((Join-Path $ws '.ai-rules.json')) | ConvertFrom-Json
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $ws $forced)) -and -not $afterForce.files.$forced -and
        [IO.File]::ReadAllText((Join-Path $ws '.windsurf/workflows/editedfull.md')) -eq $short) 'ForcePaths did not retire the modified companion'
    Assert-KeptWorkflow $ws 'editedstub' $wsManifest 'workflows'
    Assert-True (-not (Test-Path -LiteralPath $wsFullPath)) 'update left a stale full-text copy'
    Assert-True ([IO.File]::ReadAllText($wsStubPath).Contains('now short')) 'a command back under the limit is still a stub'

    Write-Fixture $longCmd $longText
    Write-Fixture (Join-Path $commands 'editedfull.md') $longText
    $null = Invoke-Installer $ws @('update')
    Assert-True ([IO.File]::ReadAllText((Join-Path $ws $forced)) -eq $fullText) 'Stale edit resurfaced after growth'
    Assert-True (Test-Path -LiteralPath $wsFullPath) 'a command over the limit again got no full-text copy'
    Pass 'Windsurf workflow limit, ownership, modified pairs and targeted reset'

    # Re-init and repeated packs add have no update hash scan.
    [IO.File]::AppendAllText((Join-Path $ws '.windsurf/commands-1c/reinit.md'), 'local edit')
    Write-Fixture (Join-Path $commands 'reinit.md') $short
    $null = Invoke-Installer $ws @('init', '-Tools', 'windsurf,roocode')
    Assert-KeptWorkflow $ws 'reinit' $wsManifest 'commands-1c'
    $packCommands = Join-Path $SourceRoot 'content/packs/1c-analyst/commands'
    foreach ($name in @('process', 'interview')) { Write-Fixture (Join-Path $packCommands "$name.md") $longText }
    $null = Invoke-Installer $ws @('packs', 'add', '-Packs', '1c-analyst')
    $packBefore = [IO.File]::ReadAllText((Join-Path $ws '.ai-rules.json')) | ConvertFrom-Json
    [IO.File]::AppendAllText((Join-Path $ws '.windsurf/commands-1c/process.md'), 'local edit')
    Write-Fixture (Join-Path $packCommands 'process.md') $short
    $null = Invoke-Installer $ws @('packs', 'add', '-Packs', '1c-analyst')
    Assert-KeptWorkflow $ws 'process' $packBefore 'commands-1c'
    [IO.File]::AppendAllText((Join-Path $ws '.windsurf/workflows/interview.md'), 'local edit')
    Write-Fixture (Join-Path $packCommands 'interview.md') $short
    $null = Invoke-Installer $ws @('update')
    Assert-KeptWorkflow $ws 'interview' $packBefore 'workflows'
    Assert-KeptWorkflow $ws 'process' $packBefore 'commands-1c'
    $null = Invoke-Installer $ws @('remove', 'windsurf')
    Assert-True (-not (Test-Path -LiteralPath $wsFullPath) -and -not (Test-Path -LiteralPath $wsStubPath)) 'remove windsurf left the stub or the full-text copy'
    Assert-True ([IO.File]::ReadAllText((Join-Path $ws $foreign)) -eq 'foreign text') 'remove windsurf removed the foreign file'
    Remove-Item -LiteralPath $longCmd -Force
    Pass 'Windsurf re-init, repeated packs add, pack update and scoped removal'

    # 7. data-exchange pack places both KD2 rules across adapters and preserves
    # both handler execution paths (XML text vs exchange-plan processor modules
    # verified on BSP 3.1.12.381, without extrapolating or declaring readiness from XML alone).
    $exch = Join-Path $Work 'data-exchange'
    [void][IO.Directory]::CreateDirectory($exch)
    $null = Invoke-Installer $exch @('init', '-Tools', 'dsh,cursor,claude-code,codex', '-Packs', 'data-exchange')
    $exchExpected = @(
        '.dsh/rules-1c/exchange-kd-patterns.md',
        '.dsh/rules-1c/exchange-kd2-trace.md',
        '.dsh/rules-1c/exchange-ed-trace.md',
        '.dsh/rules-1c/exchange-registration-trace.md',
        '.dsh/rules-1c/exchange-delivery-reconcile.md',
        '.cursor/rules/exchange-kd-patterns.mdc',
        '.cursor/rules/exchange-kd2-trace.mdc',
        '.claude/rules-1c/exchange-kd-patterns.md',
        '.claude/rules-1c/exchange-kd2-trace.md'
    )
    foreach ($rel in $exchExpected) {
        Assert-True (Test-Path -LiteralPath (Join-Path $exch $rel)) "packs data-exchange did not place $rel"
    }
    $tokExec = [regex]::Unescape('\u0412\u044b\u043f\u043e\u043b\u043d\u0438\u0442\u044c')
    $tokConv = [regex]::Unescape('\u041a\u043e\u043d\u0432\u0435\u0440\u0442\u0430\u0446\u0438\u044f\u041e\u0431\u044a\u0435\u043a\u0442\u043e\u0432\u0418\u043d\u0444\u043e\u0440\u043c\u0430\u0446\u0438\u043e\u043d\u043d\u044b\u0445\u0411\u0430\u0437')
    $tokInit = [regex]::Unescape('\u0418\u043d\u0438\u0446\u0438\u0430\u043b\u0438\u0437\u0438\u0440\u043e\u0432\u0430\u0442\u044c\u041e\u0431\u0440\u0430\u0431\u043e\u0442\u043a\u0438')
    $tokExp  = [regex]::Unescape('<\u041f\u043b\u0430\u043d\u041e\u0431\u043c\u0435\u043d\u0430>_\u0412\u044b\u0433\u0440\u0443\u0437\u043a\u0430')
    $tokImp  = [regex]::Unescape('<\u041f\u043b\u0430\u043d\u041e\u0431\u043c\u0435\u043d\u0430>_\u0417\u0430\u0433\u0440\u0443\u0437\u043a\u0430')
    $tokRulesXml = [regex]::Unescape('\u041f\u0440\u0430\u0432\u0438\u043b\u0430\u041e\u0431\u043c\u0435\u043d\u0430')
    $tokMsgXml   = [regex]::Unescape('\u0424\u0430\u0439\u043b\u041e\u0431\u043c\u0435\u043d\u0430')
    $tokExt1c    = [regex]::Unescape('\u0420\u0430\u0431\u043e\u0442\u0430\u0421\u041c\u0430\u043a\u0435\u0442\u0430\u043c\u0438\u041f\u0440\u0430\u0432\u0438\u043b\u041a\u043e\u043d\u0432\u0435\u0440\u0442\u0430\u0446\u0438\u0438XML')
    $tokPdoReg   = [regex]::Unescape('\u041f\u0440\u0430\u0432\u0438\u043b\u0430\u0414\u043b\u044f\u041e\u0431\u043c\u0435\u043d\u0430\u0414\u0430\u043d\u043d\u044b\u043c\u0438')
    $tokZnach    = [regex]::Unescape('\u0417\u043d\u0430\u0447')
    $tokPreIf    = [regex]::Unescape('#\u0415\u0441\u043b\u0438')
    $tokPreElse  = [regex]::Unescape('#\u0418\u043d\u0430\u0447\u0435')
    $tokServer   = [regex]::Unescape('\u0421\u0435\u0440\u0432\u0435\u0440')
    $escExec = [regex]::Escape($tokExec)
    $escConv = [regex]::Escape($tokConv)
    $escInit = [regex]::Escape($tokInit)
    $escExp  = [regex]::Escape($tokExp)
    $escImp  = [regex]::Escape($tokImp)
    $escRulesXml = [regex]::Escape($tokRulesXml)
    $escExt1c   = [regex]::Escape($tokExt1c)
    $escPdoReg  = [regex]::Escape($tokPdoReg)
    $escZnach   = [regex]::Escape($tokZnach)
    $escPreIf   = [regex]::Escape($tokPreIf)
    $escPreElse = [regex]::Escape($tokPreElse)
    $escServer  = [regex]::Escape($tokServer)

    function Assert-Kd2RuleContract([string]$Text, [string]$Label) {
        $lines = @($Text -split "`r?`n")
        # Path 1: XML text mode in its own paragraph (BSP 3.1.12.362, affirmative runs + Execute, XML rules)
        $xmlLines = @($lines | Where-Object {
            $_ -match '\*XML text mode\*' -and
            $_ -match '3\.1\.12\.(?:323[^0-9]+)?362\b' -and
            $_ -match ($escExec + '\(') -and
            $_ -match ('(?i)\b(?:the\s+executor\s+runs\s+`?' + $escExec + '\(|handler\s+BSL\s+runs\s+from\s+`?' + $escRulesXml + ')') -and
            $_ -notmatch ('(?i)\b(?:does\s+not\s+run|do\s+not\s+run|never\s+runs?|no|absent)\b') -and
            ($_ -match 'rule handler text' -or $_.Contains($tokRulesXml))
        })
        Assert-True ($xmlLines.Count -ge 1 -and $Text.Contains($tokRulesXml) -and $Text.Contains($tokMsgXml)) "$Label missing XML text mode paragraph"

        # Path 2: Exchange-plan processor module mode in its own paragraph (BSP 3.1.12.381)
        $procLines = @($lines | Where-Object {
            $_ -match '\*Processor-module mode\*' -and
            $_ -match '3\.1\.12\.381\b' -and
            $_ -match $escInit -and
            $_ -match $escExp -and
            $_ -match $escImp -and
            $_ -match ('(?i)(?:\bno\s+`?' + $escExec + '\(|' + $escExec + '\([^)]*\)`?\s+for XML handlers is absent)')
        })
        Assert-True ($procLines.Count -ge 1) "$Label missing processor-module mode paragraph"

        # Path 3 (COM-19291): Official 1C / executor-override extension on BSP 3.1.12.381
        $extLines = @($lines | Where-Object {
            $_ -match '\*Official 1C / executor-override extension on ' -and
            $_ -match '3\.1\.12\.381' -and
            $_ -match $escExt1c -and
            $_ -match $escPdoReg -and
            $_ -match '(?i)all active extensions in apply order' -and
            $_ -match '(?i)safe mode'
        })
        Assert-True ($extLines.Count -ge 1) "$Label missing official 1C extension paragraph"

        # Path 4 (COM-19291): Invalid extension method signature skipped by platform
        $sigLines = @($lines | Where-Object {
            $_ -match '\*Invalid extension method signature:' -and
            $_ -match $escZnach -and
            $_ -match '(?i)parameter count' -and
            $_ -match '(?i)skip' -and
            $_ -match '(?i)never treat'
        })
        Assert-True ($sigLines.Count -ge 1) "$Label missing invalid extension signature paragraph"

        # Path 5 (COM-19291): #Если client/server preprocessor branches
        $preLines = @($lines | Where-Object {
            $_ -match ('\*`?' + $escPreIf + '`? client/server branches:') -and
            $_ -match $escServer -and
            $_ -match $escPreElse -and
            $_ -match '(?i)client-only' -and
            $_ -match '(?i)does not exist on the server' -and
            $_ -match '(?i)unverified \(`?unknown`?\)'
        })
        Assert-True ($preLines.Count -ge 1) "$Label missing #If client/server paragraph"

        # Guardrail 1: executor-module check + explicit negations for version number and unverified releases
        $scopeLines = @($lines | Where-Object {
            $_ -match $escConv -and
            $_ -match '(?i)\bnever\s+(?:infer(?:\s+the\s+mode)?|guess)\s+from\s+a\b[^.;]*\bversion\s+number\s+alone\b,\s*and\s+do\s+not\s+extrapolate\s+to\s+unverified\s+releases\b'
        })
        Assert-True ($scopeLines.Count -ge 1) "$Label missing negated non-extrapolation guardrail"

        # Guardrail 2: explicit negation against declaring exchange readiness from XML or check_rules_in_1c alone
        $readyLines = @($lines | Where-Object {
            $_ -match '(?i)\b(?:do\s+not|never)\s+declare\s+exchange\s+readiness\s+from\s+XML\b' -and
            $_ -match '\bcheck_rules_in_1c\b' -and
            $_ -match '(?i)\bnot\s+handler\s+execution\b'
        })
        Assert-True ($readyLines.Count -ge 1) "$Label missing negated XML-readiness guardrail"

        # Negative guardrail (COM-19291): no competitor kd-rules-mcp command/field names attributed to our MCP
        foreach ($forbidden in @('structure_load_xml', 'structure_load_project', 'rules_validate', 'rules_save', 'handlers_extension_build', 'kd2_handlers', 'handlers.extension_method', 'workspace_list', 'expected_sha256')) {
            Assert-True (-not $Text.Contains($forbidden)) "$Label leaked competitor command/field: $forbidden"
        }
    }

    function Assert-Kd2MutationCaught([string]$MutatedText, [string]$MutationName) {
        $caught = $false
        try {
            Assert-Kd2RuleContract -Text $MutatedText -Label $MutationName
        } catch {
            $caught = $true
        }
        Assert-True $caught "Mutation was NOT caught: $MutationName"
    }

    foreach ($pair in @(
        @{ Rel = '.dsh/rules-1c/exchange-kd-patterns.md'; Name = 'dsh exchange-kd-patterns' },
        @{ Rel = '.dsh/rules-1c/exchange-kd2-trace.md';   Name = 'dsh exchange-kd2-trace' },
        @{ Rel = '.cursor/rules/exchange-kd-patterns.mdc'; Name = 'cursor exchange-kd-patterns' },
        @{ Rel = '.cursor/rules/exchange-kd2-trace.mdc';   Name = 'cursor exchange-kd2-trace' }
    )) {
        $txt = [IO.File]::ReadAllText((Join-Path $exch $pair.Rel), $Utf8)
        Assert-Kd2RuleContract -Text $txt -Label $pair.Name
    }

    # Verify in-memory mutations (removing either mode or flipping any prohibition) fail on BOTH rules
    foreach ($mutTarget in @(
        @{ Rel = '.dsh/rules-1c/exchange-kd-patterns.md'; Name = 'exchange-kd-patterns' },
        @{ Rel = '.dsh/rules-1c/exchange-kd2-trace.md';   Name = 'exchange-kd2-trace' }
    )) {
        $orig = [IO.File]::ReadAllText((Join-Path $exch $mutTarget.Rel), $Utf8)
        $origLines = @($orig -split "`r?`n")
        $noXml = (@($origLines | Where-Object { $_ -notmatch '\*XML text mode\*' }) -join "`n")
        $negXmlRun = (@($origLines | ForEach-Object { if ($_ -match '\*XML text mode\*') { $_ -replace '\bruns\b', 'does not run' } else { $_ } }) -join "`n")
        $noProc = (@($origLines | Where-Object { $_ -notmatch '\*Processor-module mode\*' }) -join "`n")
        $allowExtrap = $orig -replace '(?i)do\s+not\s+extrapolate\s+to\s+unverified\s+releases', 'extrapolate to unverified releases'
        $allowReady = $orig -replace '(?i)(?:do\s+not|never)\s+declare\s+exchange\s+readiness\s+from\s+XML', 'Declare exchange readiness from XML'
        $allowCheck = $orig -replace '(?i)not\s+handler\s+execution', 'handler execution'
        $allowVer = $orig -replace '(?i)never\s+(infer(?:\s+the\s+mode)?|guess)\s+from\s+a', '$1 from a'
        Assert-Kd2MutationCaught $noXml "$($mutTarget.Name): drop XML text mode"
        Assert-Kd2MutationCaught $negXmlRun "$($mutTarget.Name): flip XML text mode runs to does not run"
        Assert-Kd2MutationCaught $noProc "$($mutTarget.Name): drop Processor-module mode"
        Assert-Kd2MutationCaught $allowExtrap "$($mutTarget.Name): flip extrapolate negation"
        Assert-Kd2MutationCaught $allowReady "$($mutTarget.Name): flip XML readiness negation"
        Assert-Kd2MutationCaught $allowCheck "$($mutTarget.Name): flip check_rules_in_1c negation"
        Assert-Kd2MutationCaught $allowVer "$($mutTarget.Name): flip version-number negation"
        $noExt = (@($origLines | Where-Object { $_ -notmatch '\*Official 1C / executor-override extension' }) -join "`n")
        $noSig = (@($origLines | Where-Object { $_ -notmatch '\*Invalid extension method signature:' }) -join "`n")
        $noPre = (@($origLines | Where-Object { $_ -notmatch ('\*`?' + $escPreIf + '`? client/server branches:') }) -join "`n")
        $withCompetitor = $orig + "`nUse rules_validate and structure_load_xml."
        Assert-Kd2MutationCaught $noExt "$($mutTarget.Name): drop official 1C extension path"
        Assert-Kd2MutationCaught $noSig "$($mutTarget.Name): drop invalid signature path"
        Assert-Kd2MutationCaught $noPre "$($mutTarget.Name): drop #If client/server path"
        Assert-Kd2MutationCaught $withCompetitor "$($mutTarget.Name): leak competitor command"
    }
    $null = Invoke-Installer $exch @('packs', 'remove', '-Packs', 'data-exchange')
    foreach ($rel in $exchExpected) {
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $exch $rel))) "packs remove data-exchange left $rel"
    }
    Pass 'data-exchange pack placement, XML and processor-module KD2 paths, mutation guards, and removal'

    Write-Host "Passed: $script:Passed"
}
finally {
    if (Test-Path -LiteralPath $Work) {
        Remove-Item -LiteralPath $Work -Recurse -Force -ErrorAction SilentlyContinue
    }
}
