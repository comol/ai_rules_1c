#Requires -Version 5.1
<#
.SYNOPSIS
    Offline regression for re-init over an installed project (COM-9975).
.DESCRIPTION
    Runs the real installer against a small source fixture through a child
    PowerShell with -File:
      - `init -Tools cursor`, then `init -Tools dsh` (what `/rules1c deploy`
        passes) keeps Cursor in `tools` and its files in the manifest;
      - the next `update` refreshes the Cursor and the DSH copies alike;
      - `version` and `toolVersions` hold a plain sha: from `.ai-rules-release`
        without `.git`, from `git rev-parse HEAD` in a clone, `local` otherwise;
      - `doctor` reports managed files of a tool outside `tools` (also with the
        legacy `ownerTool` field), untracked copies left in its folder, a tool
        placed from another version, copies of one source with different
        `sourceHash` and a non-sha version; `remove -Tool` drops such a
        leftover tool;
      - untracked copies are matched by name inside the adapter folder (a
        user file under `.cursor/skills/` is not a copy of a rule named
        `skills`), with the adapters next to install.ps1 when the recorded
        source is gone;
      - `remove -Tool` honours the legacy `ownerTool` in the shared
        `.claude/skills/` folder of Claude Code and OpenCode (COM-9998).
    No network, client executable or infobase is touched.
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$RepoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$Installer = Join-Path $RepoRoot 'install.ps1'
$PsExe = if ($PSVersionTable.PSEdition -eq 'Core' -and -not $IsWindows) { Join-Path $PSHOME 'pwsh' } else { 'powershell.exe' }
$Work = Join-Path ([IO.Path]::GetTempPath()) ('installer-init-merge-' + [guid]::NewGuid().ToString('N'))
$SourceRoot = Join-Path $Work 'source'
$Utf8 = New-Object Text.UTF8Encoding $false
$script:Passed = 0

function Write-Fixture([string]$Path, [string]$Text) {
    [void][IO.Directory]::CreateDirectory((Split-Path $Path -Parent))
    [IO.File]::WriteAllText($Path, $Text, $Utf8)
}
function Assert-True($Condition, [string]$Message) { if (-not $Condition) { throw $Message } }
function Read-Text([string]$Path) { return [IO.File]::ReadAllText($Path) }
function Pass([string]$Name) { $script:Passed++; Write-Host "OK  $Name" }

function Invoke-Installer([string]$Project, [string[]]$Arguments) {
    $log = Join-Path $Work ('run-' + [guid]::NewGuid().ToString('N') + '.log')
    $null | & $PsExe -NoProfile -ExecutionPolicy Bypass -File $Installer @Arguments `
        -ProjectRoot $Project -Source $SourceRoot -NonInteractive -McpMode managed *> $log
    $code = $LASTEXITCODE
    $text = Get-Content -LiteralPath $log -Raw
    if ($code -ne 0) { throw "Installer exit $code for $($Arguments -join ' '):`n$text" }
    return $text
}
function Read-Manifest([string]$Project) { return (Read-Text (Join-Path $Project '.ai-rules.json') | ConvertFrom-Json) }
function Save-Manifest([string]$Project, $Manifest) { Write-Fixture (Join-Path $Project '.ai-rules.json') ($Manifest | ConvertTo-Json -Depth 20) }
function Get-Keys($Manifest, [string]$Prefix) { return @($Manifest.files.PSObject.Properties.Name | Where-Object { $_.StartsWith($Prefix) }) }
function Invoke-Git([string[]]$GitArgs) {
    & git -C $SourceRoot -c user.name=fixture -c user.email=fixture@example.invalid -c core.autocrlf=false @GitArgs 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "git $($GitArgs -join ' ') failed" }
}

try {
    [void][IO.Directory]::CreateDirectory($SourceRoot)
    Copy-Item -LiteralPath (Join-Path $RepoRoot 'adapters') -Destination $SourceRoot -Recurse
    Write-Fixture (Join-Path $SourceRoot 'AGENTS.md') '# Rules: content/rules/probe.md'
    foreach ($file in @('USER-RULES.md', 'memory.md', 'LLM-RULES.md')) { Write-Fixture (Join-Path $SourceRoot $file) "# $file" }
    Write-Fixture (Join-Path $SourceRoot '.dev.env.example') "EXPORT_PATH=`nINFOBASE_PATH=`nUSE_EDT=false`nCODE_OWNER=user`nPLATFORM_VERSION=`nPREFIX=`n"
    Write-Fixture (Join-Path $SourceRoot 'content/mcp-servers.json') '{"servers":[]}'
    Write-Fixture (Join-Path $SourceRoot 'content/rules/probe.md') "---`ndescription: Fixture probe`nalwaysApply: false`ncategory: workflow`n---`n# Shipped probe"
    Write-Fixture (Join-Path $SourceRoot 'content/agents/probe.md') "---`nname: probe`ndescription: Fixture`ntools: [Read, Grep, Glob, MCP]`nisSubagent: true`n---`n# Shipped agent"
    Write-Fixture (Join-Path $SourceRoot 'content/commands/probe.md') "---`ndescription: Fixture`n---`n# Command"
    # A source named like an adapter folder segment (`.cursor/skills/`).
    Write-Fixture (Join-Path $SourceRoot 'content/commands/skills.md') "---`ndescription: Fixture`n---`n# Skills command"
    Write-Fixture (Join-Path $SourceRoot 'content/skills/probe/SKILL.md') "---`nname: probe`ndescription: Fixture`n---`n# Skill v1"

    $project = Join-Path $Work 'project'
    Write-Fixture (Join-Path $project '.dev.env') "EXPORT_PATH=`nINFOBASE_PATH=`nUSE_EDT=false`nCODE_OWNER=user`n"
    $cursorSkill = Join-Path $project '.cursor/skills/probe/SKILL.md'
    $dshSkill = Join-Path $project '.dsh/skills/probe/SKILL.md'

    # ------------------------------------------------------------ cursor, no .git, no stamp
    $null = Invoke-Installer $project @('init', '-Tools', 'cursor')
    $m = Read-Manifest $project
    Assert-True ((@($m.tools) -join ',') -eq 'cursor') "init -Tools cursor: tools = $(@($m.tools) -join ',')"
    Assert-True ($m.version -eq 'local') "a source without .git and stamp must be 'local', got '$($m.version)'"
    $cursorKeys = (Get-Keys $m '.cursor/').Count
    Assert-True ($cursorKeys -gt 0 -and (Test-Path -LiteralPath $cursorSkill)) 'init -Tools cursor placed no Cursor files'
    Pass 'init -Tools cursor: tools, local version'

    # ------------------------------------------------------------ init -Tools dsh keeps cursor
    $shaA = '0123456789abcdef0123456789abcdef01234567'
    Write-Fixture (Join-Path $SourceRoot '.ai-rules-release') "$shaA`n"
    $out = Invoke-Installer $project @('init', '-Tools', 'dsh')
    $m = Read-Manifest $project
    Assert-True ((@($m.tools) -join ',') -eq 'cursor,dsh') "init -Tools dsh must keep cursor: tools = $(@($m.tools) -join ',')"
    Assert-True ($out -match 'Keeping installed tools: cursor') 'init -Tools dsh did not name the kept tool'
    Assert-True ((Get-Keys $m '.cursor/').Count -ge $cursorKeys) "init -Tools dsh dropped Cursor entries: $((Get-Keys $m '.cursor/').Count) of $cursorKeys"
    Assert-True ((Get-Keys $m '.dsh/').Count -gt 0 -and (Test-Path -LiteralPath $dshSkill)) 'init -Tools dsh placed no DSH files'
    Assert-True ($m.version -eq $shaA) "the .ai-rules-release sha must be the version, got '$($m.version)'"
    Assert-True ($m.toolVersions.cursor -eq $shaA -and $m.toolVersions.dsh -eq $shaA) 'toolVersions must record the sha for cursor and dsh'
    Pass 'init -Tools dsh on a Cursor install merges tools and keeps Cursor files'

    # ------------------------------------------------------------ update refreshes both copies; sha from git
    Write-Fixture (Join-Path $SourceRoot 'content/skills/probe/SKILL.md') "---`nname: probe`ndescription: Fixture`n---`n# Skill v2"
    Write-Fixture (Join-Path $SourceRoot '.ai-rules-release') "`$Format:%H`$`n"
    Invoke-Git @('init', '-q')
    Invoke-Git @('add', '-A')
    Invoke-Git @('commit', '-q', '-m', 'fixture')
    $head = ([string](& git -C $SourceRoot rev-parse HEAD)).Trim()
    $null = Invoke-Installer $project @('update')
    $m = Read-Manifest $project
    Assert-True ((Read-Text $cursorSkill) -match 'Skill v2') 'update did not refresh the Cursor copy'
    Assert-True ((Read-Text $dshSkill) -match 'Skill v2') 'update did not refresh the DSH copy'
    Assert-True ((Get-Keys $m '.cursor/').Count -ge $cursorKeys) "update dropped Cursor entries: $((Get-Keys $m '.cursor/').Count) of $cursorKeys"
    Assert-True ($m.version -eq $head) "a clone must record git rev-parse HEAD ($head), got '$($m.version)'"
    Assert-True ($m.toolVersions.cursor -eq $head -and $m.toolVersions.dsh -eq $head) 'update must refresh toolVersions'
    $out = Invoke-Installer $project @('doctor')
    Assert-True ($out -match 'OK .+every managed copy') "doctor must be clean after update:`n$out"
    Pass 'cursor -> dsh -> update refreshes both copies and records the clone sha'

    $cursorSkillKey = '.cursor/skills/probe/SKILL.md'
    Assert-True ($m.files.$cursorSkillKey.sourceHash -and $m.files.$cursorSkillKey.sourceHash -eq $m.files.'.dsh/skills/probe/SKILL.md'.sourceHash) 'copies of one source must share sourceHash'
    # ------------------------------------------------------------ doctor on a manifest left by the old init
    $m.tools = @('dsh')
    $m.version = 'local'
    $m.toolVersions.dsh = 'deadbee'
    $m.files.$cursorSkillKey.sourceHash = 'feedfacefeed'
    foreach ($key in (Get-Keys $m '.cursor/')) {
        $entry = $m.files.$key
        if ($entry.PSObject.Properties.Name -contains 'owners') {
            $entry.PSObject.Properties.Remove('owners')
            $entry | Add-Member -NotePropertyName ownerTool -NotePropertyValue 'cursor'
        }
    }
    Save-Manifest $project $m
    $out = Invoke-Installer $project @('doctor')
    Assert-True ($out -match 'cursor is not in tools, but \d+ managed file') "doctor must report Cursor files outside tools (ownerTool):`n$out"
    Assert-True ($out -match 'dsh copies were placed from deadbee') "doctor must report a tool placed from another version:`n$out"
    Assert-True ($out -match "Version 'local' is not a release sha") "doctor must report a non-sha version:`n$out"
    Assert-True ($out -match 'Copies of 1 source file\(s\) differ between adapters' -and $out -match 'content/skills/probe/SKILL\.md: .*feedfacefeed') "doctor must report copies of one source that differ:`n$out"
    Pass 'doctor reports copies outside tools, version drift, cross-adapter drift and a non-sha version'

    # ------------------------------------------------------------ remove drops the leftover tool
    $null = Invoke-Installer $project @('remove', '-Tool', 'cursor')
    $m = Read-Manifest $project
    Assert-True ((Get-Keys $m '.cursor/').Count -eq 0) 'remove -Tool cursor left Cursor entries'
    Assert-True (-not ($m.toolVersions.PSObject.Properties.Name -contains 'cursor')) 'remove -Tool cursor left toolVersions.cursor'
    Assert-True (-not (Test-Path -LiteralPath $cursorSkill)) 'remove -Tool cursor left the unchanged Cursor copy'
    Pass 'remove -Tool drops a tool left outside tools (legacy ownerTool)'

    # ------------------------------------------------------------ untracked copies an old init + update dropped
    $null = Invoke-Installer $project @('add', '-Tool', 'cursor')
    $m = Read-Manifest $project
    foreach ($key in (Get-Keys $m '.cursor/')) { $m.files.PSObject.Properties.Remove($key) }
    $m.tools = @('dsh')
    $m.toolVersions.PSObject.Properties.Remove('cursor')
    $m.source = Join-Path $Work 'moved-source'
    Save-Manifest $project $m
    $userFile = Join-Path $project '.cursor/skills/my-own/notes.md'
    Write-Fixture $userFile '# My notes'
    $out = Invoke-Installer $project @('doctor')
    Assert-True ($out -match 'cursor is not in tools, but \d+ untracked file') "doctor must report untracked Cursor copies (adapters next to install.ps1):`n$out"
    Assert-True ($out -notmatch 'OK .+every managed copy') "doctor must not report OK with untracked copies:`n$out"
    Pass 'doctor reports untracked copies in the folder of a tool outside tools, source gone'

    Remove-Item -LiteralPath (Join-Path $project '.cursor') -Recurse -Force
    Write-Fixture $userFile '# My notes'
    $out = Invoke-Installer $project @('doctor')
    Assert-True ($out -notmatch 'untracked file') "a user file under .cursor/skills/ is not a copy of the 'skills' command:`n$out"
    Assert-True ($out -match 'Folder of a tool outside tools: cursor') "doctor must still name the Cursor folder:`n$out"
    Pass 'doctor matches untracked copies inside the adapter folder only'

    # ------------------------------------------------------------ legacy ownerTool in a shared folder
    $shared = Join-Path $Work 'shared'
    Write-Fixture (Join-Path $shared '.dev.env') "EXPORT_PATH=`nINFOBASE_PATH=`nUSE_EDT=false`nCODE_OWNER=user`n"
    $null = Invoke-Installer $shared @('init', '-Tools', 'claude-code,opencode')
    $m = Read-Manifest $shared
    $sharedSkillKey = '.claude/skills/probe/SKILL.md'
    $sharedSkill = Join-Path $shared $sharedSkillKey
    Assert-True ((@($m.tools) -join ',') -eq 'claude-code,opencode') "init -Tools claude-code,opencode: tools = $(@($m.tools) -join ',')"
    Assert-True ((@($m.files.$sharedSkillKey.owners) -join ',') -eq 'claude-code,opencode') "shared skill owners = $(@($m.files.$sharedSkillKey.owners) -join ',')"
    $legacy = Get-Keys $m '.claude/skills/'
    foreach ($key in $legacy) {
        $entry = $m.files.$key
        $entry.PSObject.Properties.Remove('owners')
        $entry | Add-Member -NotePropertyName ownerTool -NotePropertyValue 'opencode'
    }
    Save-Manifest $shared $m
    $null = Invoke-Installer $shared @('remove', '-Tool', 'claude-code')
    $m = Read-Manifest $shared
    Assert-True ((Test-Path -LiteralPath $sharedSkill) -and $m.files.$sharedSkillKey) 'remove -Tool claude-code deleted a skill the legacy ownerTool gives to OpenCode'
    Assert-True ((Get-Keys $m '.claude/skills/').Count -eq $legacy.Count) "remove -Tool claude-code dropped shared skill entries: $((Get-Keys $m '.claude/skills/').Count) of $($legacy.Count)"
    $null = Invoke-Installer $shared @('remove', '-Tool', 'opencode')
    Assert-True (-not (Test-Path -LiteralPath $sharedSkill)) 'remove -Tool opencode left its skill in .claude/skills/ (legacy ownerTool)'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $shared '.ai-rules.json'))) 'removing the last tool must delete the manifest'
    Pass 'remove -Tool honours the legacy ownerTool in the shared .claude/skills/ folder'

    Write-Host "PASS: $script:Passed installer re-init checks"
}
finally {
    if (Test-Path -LiteralPath $Work) { Remove-Item -LiteralPath $Work -Recurse -Force -ErrorAction SilentlyContinue }
}
