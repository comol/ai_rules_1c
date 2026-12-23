#Requires -Version 5.1
<#
.SYNOPSIS
    Targeted tests for the marketplace wrapper around install.ps1.

.DESCRIPTION
    Pure-ASCII. Calls invoke-install.ps1 -DryRun, and once without it
    against a stub install.ps1 in a temp folder - it must not write into
    the repo or clone GitHub.
#>
[CmdletBinding()]
param(
    [string]$Filter = '*'
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$RepoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$Script = Join-Path $RepoRoot 'plugins\1c-rules\scripts\invoke-install.ps1'
$PowerShellCommand = if (Get-Command powershell.exe -ErrorAction SilentlyContinue) { 'powershell.exe' } else { 'pwsh' }

if (-not (Test-Path -LiteralPath $Script)) { throw "Missing $Script" }

$script:Failures = @()
$script:Passed = 0

function Read-Plan {
    param(
        [string]$Command,
        [string]$Tool = 'cursor',
        [string]$ProjectRoot,
        [string]$Source
    )
    $argList = @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass',
        '-File', $Script,
        '-Action', $Command,
        '-Tool', $Tool,
        '-DryRun'
    )
    if ($ProjectRoot) { $argList += @('-ProjectRoot', $ProjectRoot) }
    if ($Source) { $argList += @('-Source', $Source) }
    $raw = & $PowerShellCommand @argList
    if ($LASTEXITCODE -ne 0) { throw "DryRun failed: $raw" }
    $json = ($raw | Out-String).Trim()
    if (-not $json) { throw "DryRun produced no JSON" }
    return ($json | ConvertFrom-Json)
}

function Assert-Eq($Actual, $Expected, $Message) {
    if ($Actual -ne $Expected) {
        throw "$Message (expected='$Expected' actual='$Actual')"
    }
}

function Run-Case([string]$Name, [scriptblock]$Body) {
    if ($Name -notlike $Filter) { return }
    try {
        & $Body
        $script:Passed++
        Write-Host "OK  $Name"
    }
    catch {
        $script:Failures += "$Name : $($_.Exception.Message)"
        Write-Host "FAIL  $Name : $($_.Exception.Message)" -ForegroundColor Red
    }
}

$tempRoot = if ($env:TEMP) { $env:TEMP } else { [System.IO.Path]::GetTempPath() }
$work = Join-Path $tempRoot ("1c-rules-mp-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
$work = [System.IO.Path]::GetFullPath($work)
try {
    Run-Case 'source walks up to this checkout' {
        $oneC = Join-Path $work 'cf-project'
        New-Item -ItemType Directory -Path $oneC | Out-Null
        Set-Content -LiteralPath (Join-Path $oneC 'Configuration.xml') -Value '<MetaDataObject/>' -Encoding ASCII
        $plan = Read-Plan -Command ensure -Tool cursor -ProjectRoot $oneC
        Assert-Eq $plan.action 'init' 'expected first-install init'
        Assert-Eq $plan.reason 'first-install' 'reason'
        $sourceNorm = [System.IO.Path]::GetFullPath($plan.source).TrimEnd('\', '/').ToLowerInvariant()
        $repoNorm = [System.IO.Path]::GetFullPath($RepoRoot).TrimEnd('\', '/').ToLowerInvariant()
        Assert-Eq $sourceNorm $repoNorm 'source should be the repo root'
        if (-not $plan.installer) { throw 'installer path missing for a local checkout' }
    }

    Run-Case 'forbidden home is skipped' {
        $homeDir = Join-Path $work 'user-home'
        New-Item -ItemType Directory -Path $homeDir | Out-Null
        $savedProfile = $env:USERPROFILE
        try {
            $env:USERPROFILE = $homeDir
            $plan = Read-Plan -Command ensure -Tool cursor -ProjectRoot $homeDir
        }
        finally { $env:USERPROFILE = $savedProfile }
        Assert-Eq $plan.action 'skip' 'home must skip'
        Assert-Eq $plan.reason 'forbidden-root' 'home reason'
    }

    Run-Case 'random folder is not a 1C project' {
        $other = Join-Path $work 'go-app'
        New-Item -ItemType Directory -Path $other | Out-Null
        Set-Content -LiteralPath (Join-Path $other 'main.go') -Value 'package main' -Encoding ASCII
        $plan = Read-Plan -Command ensure -Tool cursor -ProjectRoot $other
        Assert-Eq $plan.action 'skip' 'non-1C must skip'
        Assert-Eq $plan.reason 'not-1c-project' 'non-1C reason'
    }

    Run-Case 'ensure discovers the current directory outside Git and the repository root inside Git' {
        $repo = Join-Path $work 'project root'
        $child = Join-Path $repo 'child'
        New-Item -ItemType Directory -Path $child -Force | Out-Null
        $savedCursor = $env:CURSOR_PROJECT_DIR
        $savedCeiling = $env:GIT_CEILING_DIRECTORIES
        $savedGitDir = $env:GIT_DIR
        $savedWorkTree = $env:GIT_WORK_TREE
        Push-Location -LiteralPath $child
        try {
            $env:CURSOR_PROJECT_DIR = $null
            $env:GIT_CEILING_DIRECTORIES = $work
            $env:GIT_DIR = $null
            $env:GIT_WORK_TREE = $null
            $plan = Read-Plan -Command ensure -Tool claude-code
            Assert-Eq $plan.projectRoot $child 'outside Git use the current directory'
            Assert-Eq $plan.action 'skip' 'empty directory must skip'
            Assert-Eq $plan.reason 'not-1c-project' 'empty directory reason'

            Set-Content -LiteralPath (Join-Path $child '.dev.env') -Value 'PREFIX=Test' -Encoding ASCII
            $plan = Read-Plan -Command ensure -Tool claude-code
            Assert-Eq $plan.action 'init' 'a 1C project does not require Git'

            & git init --quiet $repo
            if ($LASTEXITCODE -ne 0) { throw "git init failed: $LASTEXITCODE" }
            $plan = Read-Plan -Command ensure -Tool claude-code
            Assert-Eq $plan.projectRoot $repo 'Git root takes precedence over the child marker'
            Assert-Eq $plan.action 'skip' 'empty repository root must skip'
            Assert-Eq $plan.reason 'not-1c-project' 'empty repository reason'
        }
        finally {
            Pop-Location
            $env:CURSOR_PROJECT_DIR = $savedCursor
            $env:GIT_CEILING_DIRECTORIES = $savedCeiling
            $env:GIT_DIR = $savedGitDir
            $env:GIT_WORK_TREE = $savedWorkTree
        }
    }

    Run-Case 'existing tool is a no-op' {
        $proj = Join-Path $work 'installed'
        New-Item -ItemType Directory -Path $proj | Out-Null
        Set-Content -LiteralPath (Join-Path $proj 'Configuration.xml') -Value '<MetaDataObject/>' -Encoding ASCII
        Set-Content -LiteralPath (Join-Path $proj '.ai-rules.json') -Value '{"tools":["cursor"]}' -Encoding ASCII
        $plan = Read-Plan -Command ensure -Tool cursor -ProjectRoot $proj
        Assert-Eq $plan.action 'skip' 'already installed'
        Assert-Eq $plan.reason 'already-installed' 'already installed reason'
    }

    Run-Case 'marketplace copy uses a URL without resolving a local drive' {
        $package = Join-Path $work 'node_modules\1c-rules\scripts'
        $proj = Join-Path $work 'opencode-project'
        New-Item -ItemType Directory -Path $package, $proj -Force | Out-Null
        Copy-Item -LiteralPath $Script -Destination $package
        $Script = Join-Path $package 'invoke-install.ps1'
        $savedSource = $env:AI_RULES_1C_SOURCE
        try {
            $env:AI_RULES_1C_SOURCE = $null
            Set-Content -LiteralPath (Join-Path $proj 'Configuration.xml') -Value '<MetaDataObject/>' -Encoding ASCII
            $plan = Read-Plan -Command ensure -Tool opencode -ProjectRoot $proj
            Assert-Eq $plan.action 'init' 'detached first install'
            Assert-Eq $plan.source 'https://github.com/comol/ai_rules_1c.git' 'default remote source'
            if ($plan.installer) { throw 'remote installer must not be resolved during planning' }
            Set-Content -LiteralPath (Join-Path $proj '.ai-rules.json') -Value '{"tools":["opencode"]}' -Encoding ASCII
            $plan = Read-Plan -Command ensure -Tool opencode -ProjectRoot $proj
            Assert-Eq $plan.action 'skip' 'detached existing install'
            Assert-Eq $plan.reason 'already-installed' 'detached skip reason'
        }
        finally { $env:AI_RULES_1C_SOURCE = $savedSource }
    }

    Run-Case 'missing host tool becomes add' {
        $proj = Join-Path $work 'add-tool'
        New-Item -ItemType Directory -Path $proj | Out-Null
        Set-Content -LiteralPath (Join-Path $proj 'Configuration.xml') -Value '<MetaDataObject/>' -Encoding ASCII
        Set-Content -LiteralPath (Join-Path $proj '.ai-rules.json') -Value '{"tools":["claude-code"]}' -Encoding ASCII
        $plan = Read-Plan -Command ensure -Tool cursor -ProjectRoot $proj
        Assert-Eq $plan.action 'add' 'should add cursor'
        Assert-Eq $plan.reason 'missing-tool' 'add reason'
        Assert-Eq $plan.tool 'cursor' 'tool id'
    }

    Run-Case 'copilot host plans init and add' {
        $proj = Join-Path $work 'copilot-init'
        New-Item -ItemType Directory -Path $proj | Out-Null
        Set-Content -LiteralPath (Join-Path $proj 'Configuration.xml') -Value '<MetaDataObject/>' -Encoding ASCII
        $plan = Read-Plan -Command init -Tool copilot -ProjectRoot $proj
        Assert-Eq $plan.action 'init' 'copilot init'
        Assert-Eq $plan.tool 'copilot' 'copilot tool id'
        Set-Content -LiteralPath (Join-Path $proj '.ai-rules.json') -Value '{"tools":["cursor"]}' -Encoding ASCII
        $plan = Read-Plan -Command ensure -Tool copilot -ProjectRoot $proj
        Assert-Eq $plan.action 'add' 'should add copilot'
        Assert-Eq $plan.tool 'copilot' 'copilot add tool id'
    }

    Run-Case 'copilot home is skipped' {
        $fakeHome = Join-Path $work 'fake-home'
        $copilotHome = Join-Path $fakeHome '.copilot'
        New-Item -ItemType Directory -Path $copilotHome -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $copilotHome 'Configuration.xml') -Value '<MetaDataObject/>' -Encoding ASCII
        $savedProfile = $env:USERPROFILE
        try {
            $env:USERPROFILE = $fakeHome
            $plan = Read-Plan -Command init -Tool copilot -ProjectRoot $copilotHome
        }
        finally { $env:USERPROFILE = $savedProfile }
        Assert-Eq $plan.action 'skip' '~/.copilot must skip'
        Assert-Eq $plan.reason 'forbidden-root' '~/.copilot reason'
    }

    Run-Case 'install.ps1 receives named tool parameters' {
        # A stub source tree: the stub install.ps1 has the real positional layout
        # and records how the wrapper bound its parameters. No GitHub, no repo writes.
        $stub = Join-Path $work 'stub-source'
        New-Item -ItemType Directory -Path (Join-Path $stub 'adapters'), (Join-Path $stub 'content') -Force | Out-Null
        $stubCode = @(
            'param([Parameter(Position = 0)][string]$Command = ''init'', [Parameter(Position = 1)][string]$Tool,',
            '      [string[]]$Tools, [string]$Source, [string]$ProjectRoot, [switch]$NonInteractive, [switch]$AssumeYes)',
            '$bound = [ordered]@{ command = $Command; tool = $Tool; tools = (@($Tools) -join '',''); assumeYes = [bool]$AssumeYes }',
            '$bound | ConvertTo-Json -Compress | Set-Content -LiteralPath (Join-Path $PSScriptRoot ''bound.json'') -Encoding ASCII',
            'exit 0'
        )
        Set-Content -LiteralPath (Join-Path $stub 'install.ps1') -Value $stubCode -Encoding ASCII
        $proj = Join-Path $work 'stub-project'
        New-Item -ItemType Directory -Path $proj | Out-Null
        Set-Content -LiteralPath (Join-Path $proj 'Configuration.xml') -Value '<MetaDataObject/>' -Encoding ASCII
        $boundPath = Join-Path $stub 'bound.json'

        $null = & $PowerShellCommand -NoProfile -ExecutionPolicy Bypass -File $Script -Action init -Tool copilot -ProjectRoot $proj -Source $stub
        if ($LASTEXITCODE -ne 0) { throw "wrapper init exit $LASTEXITCODE" }
        $bound = (Get-Content -LiteralPath $boundPath -Raw) | ConvertFrom-Json
        Assert-Eq $bound.command 'init' 'init command'
        Assert-Eq $bound.tools 'copilot' 'init -Tools'
        Assert-Eq $bound.assumeYes $true 'init -AssumeYes'

        Remove-Item -LiteralPath $boundPath
        Set-Content -LiteralPath (Join-Path $proj '.ai-rules.json') -Value '{"tools":["cursor"]}' -Encoding ASCII
        $null = & $PowerShellCommand -NoProfile -ExecutionPolicy Bypass -File $Script -Action ensure -Tool copilot -ProjectRoot $proj -Source $stub
        if ($LASTEXITCODE -ne 0) { throw "wrapper add exit $LASTEXITCODE" }
        $bound = (Get-Content -LiteralPath $boundPath -Raw) | ConvertFrom-Json
        Assert-Eq $bound.command 'add' 'add command'
        Assert-Eq $bound.tool 'copilot' 'add -Tool'
    }

    Run-Case 'ensure never chooses update' {
        $proj = Join-Path $work 'no-update'
        New-Item -ItemType Directory -Path $proj | Out-Null
        Set-Content -LiteralPath (Join-Path $proj 'Configuration.xml') -Value '<MetaDataObject/>' -Encoding ASCII
        Set-Content -LiteralPath (Join-Path $proj '.ai-rules.json') -Value '{"tools":["cursor"],"version":"old"}' -Encoding ASCII
        $plan = Read-Plan -Command ensure -Tool cursor -ProjectRoot $proj
        Assert-Eq $plan.action 'skip' 'ensure must not update'
    }

    Run-Case 'catalogs and plugin manifests parse' {
        $files = @(
            '.cursor-plugin\marketplace.json',
            '.claude-plugin\marketplace.json',
            '.agents\plugins\marketplace.json',
            'plugins\1c-rules\.cursor-plugin\plugin.json',
            'plugins\1c-rules\.claude-plugin\plugin.json',
            'plugins\1c-rules\.codex-plugin\plugin.json',
            'plugins\1c-rules\package.json'
        )
        foreach ($rel in $files) {
            $path = Join-Path $RepoRoot $rel
            if (-not (Test-Path -LiteralPath $path)) { throw "missing $rel" }
            $null = (Get-Content -LiteralPath $path -Raw) | ConvertFrom-Json
        }
        $cursorMarket = (Get-Content -LiteralPath (Join-Path $RepoRoot '.cursor-plugin\marketplace.json') -Raw) | ConvertFrom-Json
        $kebabPattern = '^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$'
        $semverPattern = '^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-((?:0|[1-9]\d*|\d*[a-zA-Z-][0-9a-zA-Z-]*)(?:\.(?:0|[1-9]\d*|\d*[a-zA-Z-][0-9a-zA-Z-]*))*))?$'

        # Cursor marketplace.json schema (https://github.com/cursor/plugins schemas/marketplace.schema.json)
        $marketAllowed = @('name', 'owner', 'metadata', 'plugins')
        foreach ($prop in @($cursorMarket.PSObject.Properties.Name)) {
            if ($prop -notin $marketAllowed) { throw "Unexpected key in .cursor-plugin/marketplace.json: $prop" }
        }
        if (-not $cursorMarket.name -or -not $cursorMarket.plugins -or @($cursorMarket.plugins).Count -lt 1) {
            throw 'Cursor marketplace.json requires name and non-empty plugins array'
        }
        if ($cursorMarket.owner) {
            foreach ($prop in @($cursorMarket.owner.PSObject.Properties.Name)) {
                if ($prop -notin @('name', 'email')) { throw "Unexpected key in marketplace owner: $prop" }
            }
            if (-not $cursorMarket.owner.name) { throw 'Cursor marketplace owner requires name' }
        }
        $marketEntry = $cursorMarket.plugins[0]
        foreach ($prop in @($marketEntry.PSObject.Properties.Name)) {
            if ($prop -notin @('name', 'source', 'description', 'minClientVersions')) {
                throw "Unexpected key in Cursor marketplace pluginEntry: $prop"
            }
        }
        if ($marketEntry.name -notmatch $kebabPattern) {
            throw "Cursor marketplace plugin name violates kebab-case pattern: $($marketEntry.name)"
        }
        $pluginDir = Join-Path $RepoRoot ($marketEntry.source -replace '/', '\')
        $cursorManifestPath = Join-Path $pluginDir '.cursor-plugin\plugin.json'
        if (-not (Test-Path -LiteralPath $cursorManifestPath)) {
            throw 'Cursor marketplace source does not contain plugin.json'
        }

        # Cursor plugin.json schema (https://github.com/cursor/plugins schemas/plugin.schema.json)
        $cursorManifest = (Get-Content -LiteralPath $cursorManifestPath -Raw) | ConvertFrom-Json
        $pluginAllowed = @(
            'name', 'displayName', 'description', 'version', 'minClientVersions',
            'author', 'publisher', 'homepage', 'repository', 'license', 'logo',
            'keywords', 'category', 'tags', 'commands', 'agents', 'skills',
            'rules', 'hooks', 'variables', 'mcpServers'
        )
        foreach ($prop in @($cursorManifest.PSObject.Properties.Name)) {
            if ($prop -notin $pluginAllowed) { throw "Unexpected key in .cursor-plugin/plugin.json: $prop" }
        }
        if (-not $cursorManifest.name -or $cursorManifest.name -notmatch $kebabPattern) {
            throw "Cursor plugin.json name violates kebab-case pattern: $($cursorManifest.name)"
        }
        Assert-Eq $cursorManifest.name $marketEntry.name 'Cursor marketplace name must match plugin.json name'
        if ($cursorManifest.version -and ($cursorManifest.version -notmatch $semverPattern)) {
            throw "Cursor plugin.json version is not semver: $($cursorManifest.version)"
        }
        if ($cursorManifest.author) {
            foreach ($prop in @($cursorManifest.author.PSObject.Properties.Name)) {
                if ($prop -notin @('name', 'email')) { throw "Unexpected key in plugin.json author: $prop" }
            }
            if (-not $cursorManifest.author.name) { throw 'Cursor plugin.json author requires name' }
        }
        $claudeManifest = (Get-Content -LiteralPath (Join-Path $pluginDir '.claude-plugin\plugin.json') -Raw) | ConvertFrom-Json
        $pkgManifest = (Get-Content -LiteralPath (Join-Path $pluginDir 'package.json') -Raw) | ConvertFrom-Json
        Assert-Eq $cursorManifest.version $claudeManifest.version 'Cursor and Claude plugin manifest versions must match'
        Assert-Eq $cursorManifest.version $pkgManifest.version 'Cursor plugin.json and package.json versions must match'

        # All declared relative paths stay inside the plugin directory and exist.
        $pluginRootNorm = [System.IO.Path]::GetFullPath($pluginDir).TrimEnd('\', '/') + '\'
        foreach ($field in @('skills', 'commands', 'rules', 'agents', 'hooks', 'logo')) {
            $prop = $cursorManifest.PSObject.Properties[$field]
            if (-not $prop -or $prop.Value -isnot [string]) { continue }
            $relPath = [string]$prop.Value
            if ([System.IO.Path]::IsPathRooted($relPath) -or $relPath -match '(^|[\\/])\.\.([\\/]|$)') {
                throw "Cursor plugin.json $field must be a safe relative path: $relPath"
            }
            $resolved = [System.IO.Path]::GetFullPath((Join-Path $pluginDir ($relPath -replace '/', '\')))
            if (-not $resolved.StartsWith($pluginRootNorm, [System.StringComparison]::OrdinalIgnoreCase) -or -not (Test-Path -LiteralPath $resolved)) {
                throw "Cursor plugin.json $field does not resolve inside plugin dir: $relPath"
            }
        }

        # Cursor hooks config requires version: 1 and valid Cursor hook event names.
        $cursorHooksPath = Join-Path $pluginDir ($cursorManifest.hooks -replace '/', '\')
        $cursorHooks = (Get-Content -LiteralPath $cursorHooksPath -Raw) | ConvertFrom-Json
        Assert-Eq $cursorHooks.version 1 'Cursor plugin hooks config requires version: 1'
        if (-not $cursorHooks.hooks) { throw 'Cursor plugin hooks config missing hooks object' }
        $validCursorEvents = @(
            'sessionStart', 'sessionEnd', 'preToolUse', 'postToolUse', 'postToolUseFailure',
            'subagentStart', 'subagentStop', 'beforeShellExecution', 'afterShellExecution',
            'beforeMCPExecution', 'afterMCPExecution', 'beforeReadFile', 'afterFileEdit',
            'beforeSubmitPrompt', 'preCompact', 'stop', 'afterAgentResponse', 'afterAgentThought',
            'beforeTabFileRead', 'afterTabFileEdit', 'workspaceOpen'
        )
        foreach ($ev in @($cursorHooks.hooks.PSObject.Properties.Name)) {
            if ($ev -notin $validCursorEvents) { throw "Unknown Cursor hook event in cursor-hooks.json: $ev" }
            foreach ($entry in @($cursorHooks.hooks.$ev)) {
                if (-not $entry.command) { throw "Cursor hook $ev entry missing command" }
            }
        }

        # Plugin skill and command frontmatter requires name and description.
        foreach ($skillMd in (Get-ChildItem -LiteralPath (Join-Path $pluginDir 'skills') -Recurse -Filter 'SKILL.md')) {
            $txt = Get-Content -LiteralPath $skillMd.FullName -Raw
            $dirName = Split-Path -Leaf $skillMd.DirectoryName
            if ($txt -notmatch ('(?ms)\A---\r?\n.*?^name:\s*' + [regex]::Escape($dirName) + '\r?$.*?^description:\s*\S+.*?^---')) {
                throw "Plugin skill frontmatter missing matching name/description: $($skillMd.FullName)"
            }
        }
        foreach ($cmdMd in (Get-ChildItem -LiteralPath (Join-Path $pluginDir 'commands') -Filter '*.md')) {
            $txt = Get-Content -LiteralPath $cmdMd.FullName -Raw
            $stem = [System.IO.Path]::GetFileNameWithoutExtension($cmdMd.Name)
            if ($txt -notmatch ('(?ms)\A---\r?\n.*?^name:\s*' + [regex]::Escape($stem) + '\r?$.*?^description:\s*\S+.*?^---')) {
                throw "Plugin command frontmatter missing matching name/description: $($cmdMd.FullName)"
            }
        }
        $codexMarket = (Get-Content -LiteralPath (Join-Path $RepoRoot '.agents\plugins\marketplace.json') -Raw) | ConvertFrom-Json
        $codexPath = [string]$codexMarket.plugins[0].source.path
        if (-not $codexPath) { throw 'Codex marketplace entry has no source.path' }
        $codexPlugin = Join-Path $RepoRoot ($codexPath.TrimStart('.', '/', '\') -replace '/', '\')
        if (-not (Test-Path -LiteralPath (Join-Path $codexPlugin '.codex-plugin\plugin.json'))) {
            throw 'Codex marketplace source does not contain .codex-plugin/plugin.json'
        }
        $codexManifest = (Get-Content -LiteralPath (Join-Path $codexPlugin '.codex-plugin\plugin.json') -Raw) | ConvertFrom-Json
        # Codex reads the default hooks/hooks.json (written for Claude Code, with the
        # SessionStart ensure) unless the manifest names its own hooks. Codex 0.175+
        # gets a dedicated file with the 1C safety hooks only (COM-5064).
        $codexHooks = $codexManifest.PSObject.Properties['hooks']
        if (-not $codexHooks -or $codexHooks.Value -isnot [string] -or $codexHooks.Value -notmatch '^\./hooks/[^/]+\.json$' -or
            $codexHooks.Value -eq './hooks/hooks.json') {
            throw 'Codex must reference its own hooks file ("hooks": "./hooks/codex-hooks.json"), not the Claude Code hooks.json'
        }
        $codexHooksPath = Join-Path $codexPlugin ($codexHooks.Value.TrimStart('.', '/') -replace '/', '\')
        if (-not (Test-Path -LiteralPath $codexHooksPath)) { throw "Codex hooks file is missing: $codexHooksPath" }
        $codexHooksText = Get-Content -LiteralPath $codexHooksPath -Raw
        $codexHooksJson = $codexHooksText | ConvertFrom-Json
        if ($codexHooksJson.hooks.PSObject.Properties['SessionStart'] -or $codexHooksText -match 'invoke-install') {
            throw 'Codex plugin hooks must not run the installer (SessionStart ensure is for Claude Code only)'
        }
        foreach ($ev in @('PreToolUse', 'PostToolUse', 'Stop')) {
            if (-not (@($codexHooksJson.hooks.$ev.hooks.command) -match 'agent-guard\.mjs" --host codex --plugin')) {
                throw "Codex plugin hooks lack the 1C safety hook for $ev"
            }
        }
    }

    Run-Case 'plugin does not ship content rules' {
        $rules = Join-Path $RepoRoot 'plugins\1c-rules\rules'
        if (Test-Path -LiteralPath $rules) { throw 'plugin must not contain a rules/ dump' }
        $content = Join-Path $RepoRoot 'plugins\1c-rules\content'
        if (Test-Path -LiteralPath $content) { throw 'plugin must not vendor content/' }
    }
}
finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ""
Write-Host ("Passed {0}, failed {1}" -f $script:Passed, $script:Failures.Count)
if ($script:Failures.Count -gt 0) {
    foreach ($item in $script:Failures) { Write-Host $item -ForegroundColor Red }
    exit 1
}
exit 0
