#Requires -Version 5.1
<#
.SYNOPSIS
    1c-rules installer (PowerShell channel)

.DESCRIPTION
    Implements the same installation protocol as AGENT-INSTALL.md but
    deterministically through a CLI. Reads content/ and adapters/*.yaml,
    writes per-tool files and a shared .ai-rules.json manifest.

    Commands:
      init     First install (no manifest yet, or force re-init).
      update   Update installed rules to the current repo version.
      add      Add rules for an additional tool.
      remove   Remove rules (optionally only for one tool).
      doctor   Read-only diagnostic.
      eject    Delete manifest; leave files in place.

.PARAMETER Command
    Command to run. One of: init, update, add, remove, doctor, eject.

.PARAMETER Tool
    For `add` / `remove`: the tool id to operate on.

.PARAMETER Tools
    For `init` / `update`: explicit list of active tool ids. If omitted,
    the script auto-detects and prompts the user.

.PARAMETER Source
    Source repository URL or local path. Defaults to the directory where
    install.ps1 lives (supports running from a cloned repo directly).
    A URL value (https://..., git@host:..., or path ending with .git) is
    shallow-cloned into a deterministic cache directory under $env:TEMP
    (key derived from the URL hash) and reused on subsequent runs. Requires
    'git' on PATH when a URL is supplied.

.PARAMETER AgentModel
    Optional profile for a new .dev.env on init, including -NonInteractive.
    Use gpt-6.3-astra (gpt63), another supported name or off. Default: empty.
    Existing project settings and the client's model are unchanged.

.PARAMETER NonInteractive
    Do not prompt. Use defaults: accept detected tools, skip collisions,
    keep user-modified files on conflict.

.PARAMETER AssumeYes
    Answer "yes" to confirmation prompts (but still pause on destructive
    conflicts — those require -NonInteractive to auto-resolve).

.PARAMETER InstallHooks
    Explicit consent to install the Claude Code, Codex, Cursor, Gemini CLI,
    Qwen Code and GitHub Copilot CLI completion-gate and vendor-support
    hooks. Without this flag, interactive init asks once; non-interactive
    runs leave hooks uninstalled. The dangerous-command guard stays off.

.PARAMETER DiffCheckHook
    Enable advisory checks of changed BSL lines. Writes DIFF_CHECK_HOOK=on
    into .dev.env and installs the same hooks as -InstallHooks.

.PARAMETER DangerousCommandsHook
    Turn on the dangerous-command guard of the agent hooks: writes
    DANGEROUS_COMMANDS_HOOK=on into .dev.env and installs the hooks as
    -InstallHooks does. Without it the guard stays off (empty key = off).

.PARAMETER Force
    For `update`: overwrite user-modified files with the current shipped
    version ("take theirs") instead of keeping the user's edits. Without
    -ForcePaths this applies to every drifted file; combine with -ForcePaths
    to force only specific files. Applies uniformly to artefact files, the
    MCP config, the `entry` file (CLAUDE.md), and skill files.

.PARAMETER ForcePaths
    For `update`: restrict -Force to the listed project-relative paths
    (exact match or `*` wildcard, e.g. `.claude/rules-1c/tooling-playbooks.md`
    or `.claude/skills/*`). Implies -Force for the matching paths only; all
    other drifted files keep the user's edits. Multiple paths are passed
    COMMA-separated: `-ForcePaths .claude/skills/*,.claude/rules-1c/forms.md`.
    The list works as an array (`&` / `-Command`) and as one string
    (`powershell -File install.ps1 ... -ForcePaths "a,b"`); a space-separated
    list would bind only the first path. A leading `./` and an absolute path
    inside the project are accepted. A pattern that matches no managed path is
    reported at the end of the run.

.PARAMETER McpMode
    How to handle the MCP phase. `auto` (default) — detect an external MCP
    installation (INSTALL.md mode 3 of the MCP distribution) via the
    BASESAI_MCP_GLOBAL_ROOT user environment variable (fallback:
    MCP_GLOBAL_ROOT in the project .dev.env) plus `install.manifest.json`
    in that folder; when found, the installer does NOT touch any tool MCP
    config and instead syncs the `mcp:install_forme` section of
    USER-RULES.md from the actual install artifacts. `managed` — always
    render MCP configs from `content/mcp-servers.json` (legacy behaviour),
    even when an external installation is detected. `external` — require
    the external installation (fail if the env signal or manifest is
    missing) and skip MCP config rendering.

.PARAMETER ProjectRoot
    Project root directory to install into. Defaults to the current working
    directory. Use this when invoking install.ps1 from a different location
    (e.g. running a cached copy from $env:TEMP) and you want the rules
    written into a specific project folder.

.EXAMPLE
    .\install.ps1 init -Tools cursor,claude-code -NonInteractive

.EXAMPLE
    .\install.ps1 update -AssumeYes

.EXAMPLE
    & "$env:TEMP\install.ps1" init -ProjectRoot "C:\Work\MyProject" -Source "$env:TEMP\1c-rules" -AssumeYes

.EXAMPLE
    .\install.ps1 init -Source https://github.com/comol/ai_rules_1c -AssumeYes

.NOTES
    Target: Windows PowerShell 5.1+ (compatible with PowerShell 7+).
    Protocol version: 1.1. See AGENT-INSTALL.md for the specification.
#>

[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet('init', 'update', 'add', 'remove', 'doctor', 'eject', 'packs')]
    [string]$Command = 'init',

    [Parameter(Position = 1)]
    [string]$Tool,

    [string[]]$Tools,
    [string[]]$Packs,
    [string]$Source,
    [string]$ProjectRoot,
    [switch]$NonInteractive,
    [switch]$AssumeYes,
    [switch]$Force,
    [string[]]$ForcePaths,
    [switch]$InstallHooks,
    [switch]$DangerousCommandsHook,
    [switch]$DiffCheckHook,

    [ValidateSet('auto', 'managed', 'external')]
    [string]$McpMode = 'auto',

    [string]$AgentModel
)

# ============================================================================
# CONSTANTS
# ============================================================================

$script:ProtocolVersion = '1.1'
$script:ManifestFileName = '.ai-rules.json'
# Release stamp of a source without `.git`: `git archive` and GitHub ZIP downloads
# fill `$Format:%H$` through export-subst; a bundler (the DSH build) writes the sha.
$script:ReleaseStampFileName = '.ai-rules-release'
$script:AgentsMdFileName = 'AGENTS.md'
$script:UserRulesFileName = 'USER-RULES.md'
$script:MemoryFileName = 'memory.md'
$script:LlmRulesFileName = 'LLM-RULES.md'
$script:DevEnvFileName = '.dev.env'
$script:DevEnvExampleName = '.dev.env.example'
$script:UseEdtKey = 'USE_EDT'
# CODE_OWNER: who owns the project code (user | agent). Asked at most once per
# run - see Resolve-CodeOwnerAnswer.
$script:CodeOwnerKey = 'CODE_OWNER'
$script:CodeOwnerAnswer = $null
$script:CodeOwnerAsked = $false
$script:SupportKeys = @('SUPPORT_KEY', 'SUPPORT_EMAIL', 'SUPPORT_API_URL')
$script:SupportedTools = @('dsh', 'cursor', 'claude-code', 'codex', 'opencode', 'kilocode', 'kimi', 'qwen', 'command-code', 'cline', 'zcode', 'mimocode', 'pi', 'copilot', 'windsurf', 'roocode', 'gemini', 'kiro', 'yandex', 'other')
$script:HookTools = @('claude-code', 'codex', 'cursor', 'gemini', 'qwen', 'copilot')
$script:CursorHookEvents = @('preToolUse', 'beforeShellExecution', 'postToolUse', 'afterFileEdit', 'afterMCPExecution', 'stop')
# GitHub Copilot CLI: camelCase events without an event name in the payload, so each entry passes --event.
$script:CopilotHookEvents = @('preToolUse', 'postToolUse', 'agentStop')
# Hosts with a flat per-event list of handlers instead of Claude-style matcher groups.
$script:FlatHookTools = @('cursor', 'copilot')
# OpenCode configs belong to the user, including files tracked by older
# installers. Never migrate, rewrite or remove any of these paths.
$script:OpenCodeConfigPaths = @('opencode.json', 'opencode.jsonc', '.opencode/opencode.json', '.opencode/opencode.jsonc')
$script:ManagedBlocks = @('core', 'user-defined', 'openspec')
$script:LastChannel = 'powershell'
$script:Utf8NoBom = New-Object System.Text.UTF8Encoding $false
# Manifest entries before update pruning. Skill cleanup checks ownership by
# path. A workflow kept with its companion needs both original entries.
$script:PreviousFiles = @{}
$script:ForcedThisRun = @()
$script:KeptThisRun = @()

# ============================================================================
# SECTION 1: LOGGING AND USER INPUT
# ============================================================================

function Write-Info {
    param([string]$Message)
    Write-Host $Message
}

function Write-Warn {
    param([string]$Message)
    Write-Host "WARN: $Message" -ForegroundColor Yellow
}

function Write-Err {
    param([string]$Message)
    Write-Host "ERROR: $Message" -ForegroundColor Red
}

function Write-Section {
    param([string]$Title)
    Write-Host ''
    Write-Host "== $Title ==" -ForegroundColor Cyan
}

function Read-YesNo {
    param(
        [string]$Prompt,
        [bool]$Default = $true
    )
    if ($NonInteractive -or $AssumeYes) { return $true }
    $suffix = if ($Default) { '[Y/n]' } else { '[y/N]' }
    $ans = Read-Host "$Prompt $suffix"
    if ([string]::IsNullOrWhiteSpace($ans)) { return $Default }
    return ($ans -match '^[Yy]')
}

function Read-Choice {
    param(
        [string]$Prompt,
        [string[]]$Options,
        [string]$Default
    )
    if ($NonInteractive) { return $Default }
    $optsText = ($Options | ForEach-Object { if ($_ -eq $Default) { "[$_]" } else { $_ } }) -join '/'
    $ans = Read-Host "$Prompt ($optsText)"
    if ([string]::IsNullOrWhiteSpace($ans)) { return $Default }
    $match = $Options | Where-Object { $_ -like "${ans}*" } | Select-Object -First 1
    if ($match) { return $match }
    return $Default
}

# ============================================================================
# SECTION 2: FILE IO WITH ENCODING CONTROL
# ============================================================================

function Read-TextFile {
    param([string]$Path)
    return [System.IO.File]::ReadAllText((Resolve-Path $Path).Path)
}

function Resolve-InstallerExistingPath {
    # Resolve-Path preserves Windows 8.3 aliases while enumeration can return
    # long names. Resolve through a handle so restricted ancestor enumeration
    # does not break valid paths; junctions also resolve before containment.
    param([string]$Path)
    $full = [IO.Path]::GetFullPath((Resolve-Path -LiteralPath $Path -ErrorAction Stop).ProviderPath)
    if ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) {
        if (-not ('RulesInstaller.NativePaths' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
namespace RulesInstaller {
    public static class NativePaths {
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        public static extern SafeFileHandle CreateFile(string path, uint access, uint share,
            IntPtr security, uint creation, uint flags, IntPtr template);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        public static extern uint GetFinalPathNameByHandle(SafeFileHandle file,
            StringBuilder result, uint capacity, uint flags);
    }
}
'@
        }
        # No data access requested; share read/write/delete and allow directories.
        $handle = [RulesInstaller.NativePaths]::CreateFile($full, 0, 7, [IntPtr]::Zero, 3, 0x02000000, [IntPtr]::Zero)
        try {
            if ($handle.IsInvalid) { throw "Cannot open existing installer path: $Path" }
            $buffer = New-Object Text.StringBuilder 32768
            $length = [RulesInstaller.NativePaths]::GetFinalPathNameByHandle($handle, $buffer, $buffer.Capacity, 0)
            if ($length -eq 0 -or $length -ge $buffer.Capacity) {
                throw "Cannot normalize existing installer path: $Path"
            }
            $full = $buffer.ToString()
            if ($full.StartsWith('\\?\UNC\', [StringComparison]::OrdinalIgnoreCase)) {
                $full = '\\' + $full.Substring(8)
            }
            elseif ($full.StartsWith('\\?\')) { $full = $full.Substring(4) }
        }
        finally { $handle.Dispose() }
    }
    return $full
}

function Get-InstallerRelativePath {
    param([string]$BasePath, [string]$ChildPath)
    $base = (Resolve-InstallerExistingPath $BasePath).TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
    $child = Resolve-InstallerExistingPath $ChildPath
    $comparison = if ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) {
        [StringComparison]::OrdinalIgnoreCase
    } else { [StringComparison]::Ordinal }
    if (-not $child.StartsWith($base, $comparison)) {
        throw "Installer path is outside its base: $ChildPath (base: $BasePath)"
    }
    return $child.Substring($base.Length).Replace('\', '/')
}

function Write-TextFile {
    param(
        [string]$Path,
        [string]$Content
    )
    $full = [System.IO.Path]::GetFullPath($Path)
    $dir = [System.IO.Path]::GetDirectoryName($full)
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    [System.IO.File]::WriteAllText($full, $Content, $script:Utf8NoBom)
}

function Get-FileSha256 {
    param([string]$Path)
    return (Get-FileHash -Path $Path -Algorithm SHA256).Hash.ToLower()
}

function Get-StringSha256 {
    param([string]$Text)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Text)
    $hash = $sha.ComputeHash($bytes)
    $sha.Dispose()
    return (($hash | ForEach-Object { $_.ToString('x2') }) -join '')
}

# ============================================================================
# SECTION 3: YAML PARSING (frontmatter + adapter subset)
# ============================================================================

# Parse a flat YAML frontmatter block. Supports scalars, quoted strings,
# booleans, flow arrays [a, b]. No nesting.
function ConvertFrom-FrontmatterYaml {
    param([string]$Text)

    $result = [ordered]@{}
    foreach ($rawLine in ($Text -split "`r?`n")) {
        $line = $rawLine -replace '\s+$', ''
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        if ($line -match '^\s*#') { continue }
        if ($line -notmatch '^([\w-]+)\s*:\s*(.*)$') { continue }
        $key = $Matches[1]
        $val = $Matches[2]
        $result[$key] = ConvertFrom-ScalarOrArray $val
    }
    return $result
}

function ConvertFrom-ScalarOrArray {
    param([string]$Raw)
    $trim = $Raw.Trim()
    if ($trim -eq '') { return '' }
    if ($trim -match '^\[(.*)\]$') {
        $inside = $Matches[1]
        if ($inside.Trim() -eq '') { return @() }
        $items = $inside -split ','
        return @($items | ForEach-Object { ConvertFrom-Scalar ($_.Trim()) })
    }
    return (ConvertFrom-Scalar $trim)
}

function ConvertFrom-Scalar {
    param([string]$Raw)
    if ($Raw.Length -eq 0) { return '' }
    $c = $Raw[0]
    if ($c -eq '"' -and $Raw.EndsWith('"')) {
        $inner = $Raw.Substring(1, $Raw.Length - 2)
        return [regex]::Replace($inner, '\\([\\nrt"])', {
            param($m)
            switch ($m.Groups[1].Value) {
                'n' { "`n" }
                'r' { "`r" }
                't' { "`t" }
                '"' { '"' }
                '\' { '\' }
            }
        })
    }
    if ($c -eq "'" -and $Raw.EndsWith("'")) {
        return $Raw.Substring(1, $Raw.Length - 2)
    }
    if ($Raw -eq 'true') { return $true }
    if ($Raw -eq 'false') { return $false }
    if ($Raw -eq 'null' -or $Raw -eq '~') { return $null }
    if ($Raw -match '^-?\d+$') { return [int]$Raw }
    return $Raw
}

# Parse an adapter YAML file. Supports:
#   - Scalars (string, int, bool)
#   - Flow arrays [a, b]
#   - Flow dicts { k: v, k2: v2 }
#   - Block-style nested dicts via indentation
#   - Block literal (|) for multi-line strings
#   - Comments (# to end of line, but not inside quoted strings)
function ConvertFrom-AdapterYaml {
    param([string]$Path)

    $text = Read-TextFile $Path
    $allLines = $text -split "`r?`n"
    # Strip end-of-line comments but preserve content lines.
    $lines = @()
    foreach ($ln in $allLines) {
        $stripped = $ln
        # Remove comments only if the # is not inside quotes
        $inS = $false; $inD = $false; $cutAt = -1
        for ($i = 0; $i -lt $stripped.Length; $i++) {
            $ch = $stripped[$i]
            if (-not $inD -and $ch -eq "'") { $inS = -not $inS }
            elseif (-not $inS -and $ch -eq '"') { $inD = -not $inD }
            elseif (-not $inS -and -not $inD -and $ch -eq '#') { $cutAt = $i; break }
        }
        if ($cutAt -ge 0) { $stripped = $stripped.Substring(0, $cutAt) }
        $lines += $stripped.TrimEnd()
    }

    $parser = [PSCustomObject]@{ Lines = $lines; Index = 0 }
    return Invoke-YamlBlock -Parser $parser -BaseIndent 0
}

function Get-YamlIndent {
    param([string]$Line)
    if ($Line -match '^(\s*)') { return $Matches[1].Length }
    return 0
}

function Test-YamlBlank {
    param([string]$Line)
    return [string]::IsNullOrWhiteSpace($Line)
}

# Parse a YAML block (dict) starting at Parser.Index with BaseIndent.
# Returns an ordered hashtable.
function Invoke-YamlBlock {
    param(
        [Parameter(Mandatory)][PSCustomObject]$Parser,
        [Parameter(Mandatory)][int]$BaseIndent
    )
    $result = [ordered]@{}
    while ($Parser.Index -lt $Parser.Lines.Count) {
        $line = $Parser.Lines[$Parser.Index]
        if (Test-YamlBlank $line) { $Parser.Index++; continue }
        $indent = Get-YamlIndent $line
        if ($indent -lt $BaseIndent) { break }
        if ($indent -gt $BaseIndent) {
            throw "YAML parse error at line $($Parser.Index + 1): unexpected indent (expected $BaseIndent, got $indent)"
        }
        $trim = $line.Trim()
        # Dict entries look like "key:" or "key: value"
        if ($trim -notmatch '^("([^"]+)"|[\w!-][\w-]*)\s*:\s*(.*)$') {
            throw "YAML parse error at line $($Parser.Index + 1): expected key-value, got '$trim'"
        }
        $rawKey = $Matches[1]
        $quotedKey = $Matches[2]
        $rawVal = $Matches[3]
        $key = if ($quotedKey) { $quotedKey } else { $rawKey }
        $Parser.Index++

        if ($rawVal -eq '|') {
            # Block literal: collect indented lines
            $blockLines = @()
            $blockIndent = -1
            while ($Parser.Index -lt $Parser.Lines.Count) {
                $l = $Parser.Lines[$Parser.Index]
                if (Test-YamlBlank $l) { $blockLines += ''; $Parser.Index++; continue }
                $li = Get-YamlIndent $l
                if ($li -le $BaseIndent) { break }
                if ($blockIndent -lt 0) { $blockIndent = $li }
                if ($li -lt $blockIndent) { break }
                $blockLines += $l.Substring($blockIndent)
                $Parser.Index++
            }
            # Trim trailing empty lines
            while ($blockLines.Count -gt 0 -and $blockLines[-1] -eq '') {
                $blockLines = $blockLines[0..($blockLines.Count - 2)]
            }
            $result[$key] = ($blockLines -join "`n") + "`n"
        }
        elseif ($rawVal -eq '') {
            # Nested block — could be dict or array. Skip blank lines first
            # (comment-only lines are blanked by the comment stripper above);
            # otherwise a comment between `key:` and its first child would be
            # mistaken for an empty value and break the nesting detection.
            while ($Parser.Index -lt $Parser.Lines.Count -and (Test-YamlBlank $Parser.Lines[$Parser.Index])) {
                $Parser.Index++
            }
            if ($Parser.Index -lt $Parser.Lines.Count) {
                $next = $Parser.Lines[$Parser.Index]
                $nextIndent = Get-YamlIndent $next
                $nextTrim = $next.Trim()
                if ($nextTrim.StartsWith('- ') -or $nextTrim -eq '-') {
                    $result[$key] = Invoke-YamlBlockArray -Parser $Parser -BaseIndent $nextIndent
                }
                elseif ($nextIndent -gt $BaseIndent) {
                    $result[$key] = Invoke-YamlBlock -Parser $Parser -BaseIndent $nextIndent
                }
                else {
                    $result[$key] = $null
                }
            }
            else {
                $result[$key] = $null
            }
        }
        else {
            $result[$key] = ConvertFrom-YamlInlineValue $rawVal
        }
    }
    return $result
}

# Parse a block-style array at BaseIndent (each line starts with "- ").
function Invoke-YamlBlockArray {
    param(
        [Parameter(Mandatory)][PSCustomObject]$Parser,
        [Parameter(Mandatory)][int]$BaseIndent
    )
    $items = @()
    while ($Parser.Index -lt $Parser.Lines.Count) {
        $line = $Parser.Lines[$Parser.Index]
        if (Test-YamlBlank $line) { $Parser.Index++; continue }
        $indent = Get-YamlIndent $line
        if ($indent -lt $BaseIndent) { break }
        if ($indent -gt $BaseIndent) {
            throw "YAML parse error at line $($Parser.Index + 1): unexpected indent in array"
        }
        $trim = $line.Trim()
        if ($trim -notmatch '^-\s*(.*)$') { break }
        $rest = $Matches[1]
        $Parser.Index++
        if ([string]::IsNullOrWhiteSpace($rest)) {
            # Nested dict item
            if ($Parser.Index -lt $Parser.Lines.Count) {
                $next = $Parser.Lines[$Parser.Index]
                $nextIndent = Get-YamlIndent $next
                $items += (Invoke-YamlBlock -Parser $Parser -BaseIndent $nextIndent)
            }
        }
        elseif ($rest -match '^([\w-]+)\s*:\s*(.*)$') {
            # Inline dict with single key on the - line; possibly followed by more keys
            # We support single-line flow for simplicity:
            #   - exists: ".cursor/"
            $dict = [ordered]@{}
            $dict[$Matches[1]] = ConvertFrom-YamlInlineValue $Matches[2]
            $items += $dict
        }
        else {
            $items += (ConvertFrom-YamlInlineValue $rest)
        }
    }
    return , $items
}

# Parse an inline YAML value: scalar, flow array, flow dict.
function ConvertFrom-YamlInlineValue {
    param([string]$Raw)
    $trim = $Raw.Trim()
    if ($trim -eq '') { return '' }
    if ($trim -match '^\{(.*)\}$') {
        $inside = $Matches[1].Trim()
        if ($inside -eq '') { return [ordered]@{} }
        $dict = [ordered]@{}
        $parts = Split-YamlFlow $inside
        foreach ($p in $parts) {
            if ($p -match '^("([^"]+)"|[\w!-][\w-]*)\s*:\s*(.*)$') {
                $k = if ($Matches[2]) { $Matches[2] } else { $Matches[1] }
                $dict[$k] = ConvertFrom-YamlInlineValue $Matches[3]
            }
        }
        return $dict
    }
    if ($trim -match '^\[(.*)\]$') {
        $inside = $Matches[1].Trim()
        if ($inside -eq '') { return , @() }
        $items = Split-YamlFlow $inside
        return , ($items | ForEach-Object { ConvertFrom-YamlInlineValue $_ })
    }
    return (ConvertFrom-Scalar $trim)
}

# Split a flow-style inner (e.g. "a, b, { k: v }, [x, y]") on commas that
# are not inside brackets, braces, or quotes.
function Split-YamlFlow {
    param([string]$Raw)
    $parts = @()
    $buf = ''
    $depthB = 0; $depthC = 0; $inD = $false; $inS = $false
    for ($i = 0; $i -lt $Raw.Length; $i++) {
        $ch = $Raw[$i]
        if (-not $inD -and $ch -eq "'") { $inS = -not $inS; $buf += $ch; continue }
        if (-not $inS -and $ch -eq '"') { $inD = -not $inD; $buf += $ch; continue }
        if ($inS -or $inD) { $buf += $ch; continue }
        switch ($ch) {
            '[' { $depthB++; $buf += $ch; continue }
            ']' { $depthB--; $buf += $ch; continue }
            '{' { $depthC++; $buf += $ch; continue }
            '}' { $depthC--; $buf += $ch; continue }
            ',' {
                if ($depthB -eq 0 -and $depthC -eq 0) {
                    $parts += $buf.Trim(); $buf = ''; continue
                }
                else { $buf += $ch; continue }
            }
            default { $buf += $ch }
        }
    }
    if ($buf.Trim() -ne '') { $parts += $buf.Trim() }
    return $parts
}

# ============================================================================
# SECTION 4: FRONTMATTER EXTRACTION AND SERIALIZATION
# ============================================================================

function Split-FrontmatterAndBody {
    param([string]$Text)
    $lines = $Text -split "`r?`n"
    if ($lines.Count -lt 2 -or $lines[0] -ne '---') {
        return @{ Frontmatter = $null; Body = $Text }
    }
    $closer = -1
    for ($i = 1; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -eq '---') { $closer = $i; break }
    }
    if ($closer -lt 0) {
        return @{ Frontmatter = $null; Body = $Text }
    }
    $fmText = ($lines[1..($closer - 1)] -join "`n")
    $bodyText = ($lines[($closer + 1)..($lines.Count - 1)] -join "`n")
    $fm = ConvertFrom-FrontmatterYaml $fmText
    return @{ Frontmatter = $fm; Body = $bodyText }
}

function Format-Frontmatter {
    param([System.Collections.IDictionary]$Fm)
    if ($null -eq $Fm -or $Fm.Keys.Count -eq 0) { return '' }
    $lines = @('---')
    foreach ($k in $Fm.Keys) {
        $v = $Fm[$k]
        $lines += (Format-FrontmatterEntry $k $v)
    }
    $lines += '---'
    return ($lines -join "`n")
}

function Format-FrontmatterEntry {
    param(
        [string]$Key,
        $Value
    )
    if ($null -eq $Value) { return "${Key}:" }
    if ($Value -is [bool]) {
        $s = if ($Value) { 'true' } else { 'false' }
        return "${Key}: $s"
    }
    if ($Value -is [int]) { return "${Key}: $Value" }
    if ($Value -is [System.Collections.IDictionary]) {
        # Nested block-style dict (e.g. OpenCode `permission:` object).
        $lines = @("${Key}:")
        foreach ($subKey in $Value.Keys) {
            $subVal = $Value[$subKey]
            $rendered =
                if ($null -eq $subVal) { '' }
                elseif ($subVal -is [bool]) { if ($subVal) { 'true' } else { 'false' } }
                elseif ($subVal -is [int]) { "$subVal" }
                elseif ($subVal -is [string]) { Format-FrontmatterStringValue $subVal }
                else { [string]$subVal }
            # A wildcard permission key must be quoted in YAML.
            $label = if ($subKey -eq '*') { '"*"' } else { $subKey }
            $lines += "  ${label}: $rendered"
        }
        return ($lines -join "`n")
    }
    if ($Value -is [array]) {
        $items = @($Value | ForEach-Object { Format-FrontmatterInlineString $_ })
        return "${Key}: [$(($items -join ', '))]"
    }
    if ($Value -is [string]) {
        return "${Key}: " + (Format-FrontmatterStringValue $Value)
    }
    return "${Key}: " + $Value.ToString()
}

function Format-FrontmatterInlineString {
    param([string]$S)
    if ($S -match '[,\[\]"'':]') {
        return '"' + ($S -replace '"', '\"') + '"'
    }
    return '"' + $S + '"'
}

function Format-FrontmatterStringValue {
    param([string]$S)
    if ($S -match '^[\w./\-]+$' -and -not ($S -match '^(true|false|null|~)$')) {
        return $S
    }
    return '"' + ($S -replace '"', '\"') + '"'
}

# ============================================================================
# SECTION 5: FRONTMATTER OPERATIONS
# ============================================================================

function Invoke-FrontmatterOps {
    param(
        [System.Collections.IDictionary]$Source,
        $Ops
    )
    $src = [ordered]@{}
    if ($Source) { foreach ($k in $Source.Keys) { $src[$k] = $Source[$k] } }

    if ($null -eq $Ops) { return $src }

    $keep = if ($Ops.keep) { @($Ops.keep) } else { @() }
    $drop = if ($Ops.drop) { @($Ops.drop) } else { @() }
    $rename = if ($Ops.rename) { $Ops.rename } else { @{} }
    $addIf = if ($Ops.addIf) { $Ops.addIf } else { @{} }
    $toolsToPermission = if ($Ops.toolsToPermission) { $Ops.toolsToPermission } else { $null }
    $toolsToDenylist = if ($Ops.toolsToDenylist) { $Ops.toolsToDenylist } else { $null }
    $toolsToFlag = if ($Ops.toolsToFlag) { $Ops.toolsToFlag } else { $null }

    # Phase 0: tools array -> permission object (OpenCode).
    # Runs BEFORE keep/drop so it can still read the source `tools` list.
    # Each mapped source tool present in the list -> `grant` (allow);
    # every mapped permission key NOT granted -> `deny`, so a read-only agent
    # (no Write/Edit/Shell in its `tools`) is actually denied edit/bash instead
    # of falling back to OpenCode's permissive default tool set.
    if ($toolsToPermission) {
        $srcKey = if ($toolsToPermission.source) { $toolsToPermission.source } else { 'tools' }
        $grantVal = if ($toolsToPermission.grant) { $toolsToPermission.grant } else { 'allow' }
        $denyVal = if ($toolsToPermission.deny) { $toolsToPermission.deny } else { 'deny' }
        $map = $toolsToPermission.map
        if ($map -and $src.Contains($srcKey)) {
            $granted = @($src[$srcKey])
            $permission = [ordered]@{}
            foreach ($srcTool in $map.Keys) {
                $permKey = $map[$srcTool]
                if ([string]::IsNullOrEmpty([string]$permKey)) { continue }
                $isGranted = $granted -contains $srcTool
                if (-not $permission.Contains($permKey)) {
                    $permission[$permKey] = if ($isGranted) { $grantVal } else { $denyVal }
                }
                elseif ($isGranted) {
                    # Multiple source tools can map to one key (Write/Edit -> edit):
                    # any granting tool wins.
                    $permission[$permKey] = $grantVal
                }
            }
            if ($permission.Keys.Count -gt 0) { $src['permission'] = $permission }
        }
    }

    # Phase 0b: tools array -> host denylist (Claude Code, Kimi Code, Qwen Code).
    # Also runs BEFORE keep/drop so it can still read the source `tools` list.
    # Those hosts resolve `tools` as a strict allowlist of THEIR OWN tool names,
    # so the abstract source vocabulary (`Shell`, `MCP`) matches nothing and the
    # subagent silently loses shell and every MCP server. Omitting `tools` makes
    # it inherit the parent pool (MCP included) and the capabilities the source
    # list withholds are re-imposed through the host's denylist field, which is
    # applied to that inherited pool.
    if ($toolsToDenylist) {
        $srcKey = if ($toolsToDenylist.source) { $toolsToDenylist.source } else { 'tools' }
        $targetKey = if ($toolsToDenylist.target) { $toolsToDenylist.target } else { 'disallowedTools' }
        $map = $toolsToDenylist.map
        if ($map -and $src.Contains($srcKey)) {
            $granted = @($src[$srcKey])
            $grantedHostTools = @()
            $candidates = @()
            foreach ($srcTool in $map.Keys) {
                $hostTools = @($map[$srcTool])
                if ($granted -contains $srcTool) { $grantedHostTools += $hostTools }
                else { $candidates += $hostTools }
            }
            $denied = @()
            foreach ($hostTool in $candidates) {
                if ([string]::IsNullOrWhiteSpace([string]$hostTool)) { continue }
                # Several source tools can map to one host tool (Write/Edit ->
                # NotebookEdit): any granting tool keeps it out of the denylist.
                if ($grantedHostTools -contains $hostTool) { continue }
                if ($denied -contains $hostTool) { continue }
                $denied += $hostTool
            }
            # Read-only agents (the source list grants none of
            # `readOnly.whenNoneOf`) also lose `readOnly.deny`: host tool names
            # the abstract map cannot express, such as the state-changing MCP
            # tools that `MCP` would otherwise hand over with the read ones.
            $readOnly = $toolsToDenylist.readOnly
            if ($readOnly -and $readOnly.whenNoneOf -and $readOnly.deny) {
                $grantsChange = $false
                foreach ($srcTool in @($readOnly.whenNoneOf)) {
                    if ($granted -contains $srcTool) { $grantsChange = $true; break }
                }
                if (-not $grantsChange) {
                    foreach ($hostTool in @($readOnly.deny)) {
                        if ([string]::IsNullOrWhiteSpace([string]$hostTool)) { continue }
                        if ($denied -contains $hostTool) { continue }
                        $denied += $hostTool
                    }
                }
            }
            # Comma-separated string: the form all three hosts document.
            if ($denied.Count -gt 0) { $src[$targetKey] = ($denied -join ', ') }
            elseif ($src.Contains($targetKey)) { $src.Remove($targetKey) }
        }
    }

    # Phase 0c: tools array -> a host flag, allowlist or permission map.
    # Preserve the map from phase 0 when a stricter role does not apply.
    # Also runs BEFORE keep/drop. Cursor has no per-tool field for custom
    # agents; the one documented restriction is the boolean `readonly`, which
    # covers exactly "no file edits, no state-changing shell commands". The
    # flag is set only when the source list grants none of `whenNoneOf`, and
    # omitted otherwise — an agent that may write must not carry `readonly:
    # false`, which would read as a deliberate grant rather than a default.
    if ($toolsToFlag) {
        $srcKey = if ($toolsToFlag.source) { $toolsToFlag.source } else { 'tools' }
        $targetKey = $toolsToFlag.target
        $whenNoneOf = @($toolsToFlag.whenNoneOf)
        $value = if ($null -ne $toolsToFlag.value) { $toolsToFlag.value } else { $true }
        if ($targetKey -and $whenNoneOf.Count -gt 0 -and $src.Contains($srcKey)) {
            $granted = @($src[$srcKey])
            $anyGranted = $false
            foreach ($srcTool in $whenNoneOf) {
                if ($granted -contains $srcTool) { $anyGranted = $true; break }
            }
            if (-not $anyGranted) { $src[$targetKey] = $value }
            elseif ($toolsToFlag.Contains('otherwise')) { $src[$targetKey] = $toolsToFlag.otherwise }
            elseif ($Source.Contains($targetKey)) { $src.Remove($targetKey) }
        }
    }

    # Phase 1: keep/drop filtering
    if ($keep.Count -gt 0) {
        $filtered = [ordered]@{}
        foreach ($k in $src.Keys) {
            if ($keep -contains $k) { $filtered[$k] = $src[$k] }
        }
        $src = $filtered
    }
    elseif ($drop.Count -gt 0) {
        $filtered = [ordered]@{}
        foreach ($k in $src.Keys) {
            if (-not ($drop -contains $k)) { $filtered[$k] = $src[$k] }
        }
        $src = $filtered
    }

    # Phase 2: rename
    if ($rename -and $rename.Keys.Count -gt 0) {
        $renamed = [ordered]@{}
        foreach ($k in $src.Keys) {
            $newName = if ($rename.Contains($k)) { $rename[$k] } else { $k }
            $renamed[$newName] = $src[$k]
        }
        $src = $renamed
    }

    # Phase 3: addIf — add fields conditionally
    if ($addIf -and $addIf.Keys.Count -gt 0) {
        foreach ($cond in $addIf.Keys) {
            $negated = $cond.StartsWith('!')
            $field = if ($negated) { $cond.Substring(1) } else { $cond }
            $hasField = $Source.Contains($field)
            $truthy = $hasField -and $Source[$field]
            $shouldAdd = if ($negated) { -not $truthy } else { $truthy }
            if ($shouldAdd) {
                $toAdd = $addIf[$cond]
                if ($toAdd -is [System.Collections.IDictionary]) {
                    foreach ($k in $toAdd.Keys) { $src[$k] = $toAdd[$k] }
                }
            }
        }
    }
    return $src
}

# ============================================================================
# SECTION 6: TOML RENDERING (for Codex rebuild-toml and MCP config)
# ============================================================================

function Format-TomlString {
    param([string]$Value)
    # Simple TOML string escape: quotes and backslashes
    $s = $Value -replace '\\', '\\\\' -replace '"', '\"'
    return '"' + $s + '"'
}

function Format-TomlArray {
    param([array]$Values)
    $items = @($Values | ForEach-Object { Format-TomlString $_ })
    return '[' + ($items -join ', ') + ']'
}

function Invoke-CodexAgentTemplate {
    param(
        [string]$Template,
        [System.Collections.IDictionary]$Fm,
        [string]$Body
    )
    $outLines = @()
    foreach ($line in ($Template -split "`n")) {
        # Find placeholders {field}
        $placeholders = [regex]::Matches($line, '\{([\w-]+)\}')
        $hasMissing = $false
        $rendered = $line
        $placeholderKeys = @()
        foreach ($m in $placeholders) {
            $k = $m.Groups[1].Value
            if ($k -eq 'body') { continue }
            $placeholderKeys += $k
            if (-not $Fm.Contains($k) -or [string]::IsNullOrEmpty([string]$Fm[$k])) {
                $hasMissing = $true
                break
            }
        }
        if ($hasMissing) { continue }

        foreach ($k in $placeholderKeys) {
            $v = $Fm[$k]
            $rendered = $rendered -replace ('\{' + [regex]::Escape($k) + '\}'), ($v -replace '\$', '$$$$')
        }
        if ($rendered -match '\{body\}') {
            $rendered = $rendered -replace '\{body\}', ($Body -replace '\$', '$$$$')
        }
        $outLines += $rendered
    }
    return ($outLines -join "`n")
}

# ============================================================================
# SECTION 7: MCP CONFIG RENDERERS
# ============================================================================

function Read-McpServers {
    param([string]$Root)
    $path = Join-Path $Root 'content/mcp-servers.json'
    if (-not (Test-Path $path)) {
        throw "MCP servers list not found: $path"
    }
    $json = Read-TextFile $path
    $obj = $json | ConvertFrom-Json
    return $obj.servers
}

# Known UI locale codes that may appear as the trailing path segment of
# INFOBASE_PUBLISH_URL (the web-publication URL is typically
# `http://host/<infobase>/<locale>/`). The HTTP-service endpoint is served
# under `<host>/<infobase>/hs/<service>` — without the locale subpath — so the
# locale must be stripped before substituting into MCP server URL templates.
$script:KnownInfobaseLocales = @(
    'ru', 'en', 'uk', 'kk', 'be', 'de', 'fr', 'es', 'it', 'pl', 'tr',
    'vi', 'zh', 'ja', 'ka', 'lt', 'lv', 'hu', 'bg', 'ro', 'sk', 'cs',
    'sl', 'hr', 'sr', 'et', 'fi', 'sv', 'no', 'da', 'nl', 'pt', 'el',
    'az', 'hy', 'mn', 'mk', 'th', 'ko', 'ar', 'he'
)

function Get-InfobasePublishUrlBase {
    # Reads INFOBASE_PUBLISH_URL from `.dev.env` in the project root and
    # normalizes it for use as the base URL of HTTP services published on the
    # infobase:
    #   1) trim whitespace, strip the trailing slash;
    #   2) strip the trailing `/<locale>` segment when it matches a known
    #      1C UI locale code from $script:KnownInfobaseLocales — HTTP services
    #      live at `<base>/hs/<service>`, not under the locale subpath.
    # Returns an empty string when `.dev.env` is missing, the key is absent,
    # or the value is empty.
    param([string]$Root)

    $envPath = Join-Path $Root $script:DevEnvFileName
    if (-not (Test-Path $envPath)) { return '' }

    $keys = Read-DevEnvKeys -Path $envPath
    if (-not $keys.Contains('INFOBASE_PUBLISH_URL')) { return '' }

    $raw = [string]$keys['INFOBASE_PUBLISH_URL']
    if ([string]::IsNullOrWhiteSpace($raw)) { return '' }

    $url = $raw.Trim().TrimEnd('/')
    if ($url -match '/([a-z]{2,3})$') {
        if ($script:KnownInfobaseLocales -contains $Matches[1]) {
            $url = $url.Substring(0, $url.LastIndexOf('/'))
        }
    }
    return $url
}

function Resolve-McpServerPlaceholders {
    # Substitutes {INFOBASE_PUBLISH_URL} in the `url` field of every server
    # entry that contains it. Mutates the input collection. Returns the list
    # of server ids whose placeholder could not be resolved because
    # INFOBASE_PUBLISH_URL was empty / `.dev.env` was missing — the caller
    # uses this to warn the user.
    param(
        [array]$Servers,
        [string]$InfobaseBase
    )
    $unresolved = @()
    foreach ($s in $Servers) {
        if (-not $s.url) { continue }
        if ($s.url -notmatch '\{INFOBASE_PUBLISH_URL\}') { continue }
        if ($InfobaseBase) {
            $s.url = $s.url.Replace('{INFOBASE_PUBLISH_URL}', $InfobaseBase)
        }
        else {
            $unresolved += $s.id
        }
    }
    return , $unresolved
}

function Resolve-McpServerHeadersFromEnv {
    # Secret headers are described in the public catalogue by environment
    # variable name, never by value. Resolve them only in memory immediately
    # before rendering local client configs. Missing variables leave the header
    # absent (read-only tools still work) and are reported to the caller.
    param([array]$Servers)

    $unresolved = @()
    foreach ($s in $Servers) {
        if (-not $s.headersFromEnv) { continue }

        $headers = [ordered]@{}
        if ($s.headers) {
            foreach ($p in $s.headers.PSObject.Properties) {
                $headers[$p.Name] = [string]$p.Value
            }
        }

        foreach ($p in $s.headersFromEnv.PSObject.Properties) {
            $spec = $p.Value
            $envName = [string]$spec.env
            $raw = [Environment]::GetEnvironmentVariable($envName)
            if ([string]::IsNullOrWhiteSpace($raw)) {
                $unresolved += ($s.id + ':' + $envName)
                continue
            }
            $prefix = if ($null -ne $spec.prefix) { [string]$spec.prefix } else { '' }
            $headers[$p.Name] = $prefix + $raw
        }

        if ($headers.Count -gt 0) {
            $s | Add-Member -NotePropertyName headers -NotePropertyValue $headers -Force
        }
    }
    return , $unresolved
}

function Test-McpHttpEndpoint {
    # Probes an HTTP endpoint with a short timeout. Used to detect whether a
    # 1C HTTP-service-based MCP server (`1c-data-mcp`) is reachable AND
    # whether the publication allows anonymous access (no Basic auth) — the
    # MCP client does not pass credentials, so HTTP 401 / 403 means the user
    # must reconfigure the publication.
    #
    # Returns a hashtable:
    #   Code      — HTTP status code (int) when the server responded with one,
    #               or the string 'down' when the connection was refused /
    #               timed out, or 'error' on any other client-side failure.
    #   Reachable — $true if any HTTP response was received (even 4xx / 5xx).
    param(
        [string]$Url,
        [int]$TimeoutSec = 3
    )
    try {
        $r = Invoke-WebRequest -Uri $Url -Method Get -TimeoutSec $TimeoutSec -UseBasicParsing -ErrorAction Stop
        return @{ Code = [int]$r.StatusCode; Reachable = $true }
    }
    catch {
        if ($_.Exception -and $_.Exception.Response) {
            try { return @{ Code = [int]$_.Exception.Response.StatusCode; Reachable = $true } } catch { }
        }
        # No HTTP response was received — the server is not listening, the
        # name does not resolve, or the request timed out. From the
        # installer's point of view all three are equivalent ("endpoint not
        # reachable, not blocking install"), so report a single 'down' code.
        return @{ Code = 'down'; Reachable = $false }
    }
}

function ConvertTo-McpServersJsonDict {
    param([array]$Servers, [string]$UrlType)
    $dict = [ordered]@{}
    foreach ($s in $Servers) {
        $entry = [ordered]@{}
        if ($s.url) {
            if ($UrlType) { $entry['type'] = $UrlType }
            $entry['url'] = $s.url
        }
        if ($s.connectionId) { $entry['connection_id'] = $s.connectionId }
        if ($s.headers) { $entry['headers'] = $s.headers }
        if ($s.description) { $entry['description'] = $s.description }
        if ($s.command) { $entry['command'] = $s.command }
        if ($s.args) { $entry['args'] = $s.args }
        if ($s.env) { $entry['env'] = $s.env }
        $dict[$s.id] = $entry
    }
    return $dict
}

function New-McpConfig-Cursor {
    param([array]$Servers)
    $root = [ordered]@{ mcpServers = (ConvertTo-McpServersJsonDict $Servers) }
    return (ConvertTo-Json $root -Depth 10)
}

function New-McpConfig-ClaudeCode {
    # Claude Code `.mcp.json` schema (https://code.claude.com/docs/en/mcp).
    # Remote servers MUST carry an explicit `"type": "http"` — without it the
    # current Claude Code (VS Code extension and CLI) does not load the server
    # and it silently never appears in the tool list. The documented keys for
    # an HTTP entry are `type`, `url`, `headers`; for a local (stdio) entry
    # `command`, `args`, `env`. The Cursor-only `connection_id` / `description`
    # keys are NOT part of the Claude Code schema, so they are omitted here.
    param([array]$Servers)
    $dict = [ordered]@{}
    foreach ($s in $Servers) {
        $entry = [ordered]@{}
        if ($s.url) {
            $entry['type'] = 'http'
            $entry['url'] = $s.url
            if ($s.headers) { $entry['headers'] = $s.headers }
        }
        elseif ($s.command) {
            $entry['command'] = $s.command
            if ($s.args) { $entry['args'] = $s.args }
            if ($s.env) { $entry['env'] = $s.env }
        }
        $dict[$s.id] = $entry
    }
    $root = [ordered]@{ mcpServers = $dict }
    return (ConvertTo-Json $root -Depth 10)
}

function New-McpConfig-Zcode {
    # Native workspace config: .zcode/config.json -> mcp.servers.
    # Its strict schema accepts type/http/url or type/stdio/command.
    param([array]$Servers)
    $dict = [ordered]@{}
    foreach ($s in $Servers) {
        $entry = [ordered]@{}
        if ($s.url) {
            $entry['type'] = 'http'
            $entry['url'] = $s.url
            if ($s.headers) { $entry['headers'] = $s.headers }
        }
        elseif ($s.command) {
            $entry['type'] = 'stdio'
            $entry['command'] = $s.command
            if ($s.args) { $entry['args'] = $s.args }
            if ($s.env) { $entry['env'] = $s.env }
        }
        $dict[$s.id] = $entry
    }
    return (ConvertTo-Json ([ordered]@{ mcp = [ordered]@{ servers = $dict } }) -Depth 10)
}

function New-McpConfig-Copilot {
    # VS Code / GitHub Copilot workspace MCP config: .vscode/mcp.json -> servers.
    param([array]$Servers)
    $dict = [ordered]@{}
    foreach ($s in $Servers) {
        $entry = [ordered]@{}
        if ($s.url) {
            $entry['type'] = 'http'
            $entry['url'] = $s.url
            if ($s.headers) { $entry['headers'] = $s.headers }
        }
        elseif ($s.command) {
            $entry['type'] = 'stdio'
            $entry['command'] = $s.command
            if ($s.args) { $entry['args'] = $s.args }
            if ($s.env) { $entry['env'] = $s.env }
        }
        $dict[$s.id] = $entry
    }
    return (ConvertTo-Json ([ordered]@{ servers = $dict }) -Depth 10)
}

function New-McpConfig-Kilocode {
    # Current Kilo CLI / Kilo Code extension MCP schema (v7.x+, see
    # https://kilo.ai/docs/automate/mcp/using-in-cli):
    #
    #   {
    #     "mcp": {
    #       "<server-id>": {
    #         "type": "remote" | "local",
    #         "url": "...",            # remote only
    #         "command": ["..."],      # local only
    #         "environment": {...},    # local, optional
    #         "headers": {...},        # remote, optional
    #         "enabled": true,
    #         "timeout": 5000          # optional
    #       }
    #     }
    #   }
    #
    # The legacy `.kilocode/mcp.json` with the `mcpServers` dictionary is no
    # longer read by the current Kilo CLI nor by the current Kilo Code VS
    # Code extension — both look up MCP under the top-level `mcp` key of
    # `kilo.json` / `kilo.jsonc` / `.kilo/kilo.json` / `.kilo/kilo.jsonc`
    # (see `adapters/kilocode.yaml > mcp.target`). Writing the legacy
    # `mcpServers` shape into `.kilocode/mcp.json` results in silently empty
    # MCP listings in `/mcps` and during agent tool discovery.
    param([array]$Servers)
    $mcp = [ordered]@{}
    foreach ($s in $Servers) {
        $entry = [ordered]@{}
        if ($s.url) {
            $entry['type'] = 'remote'
            $entry['url'] = $s.url
            if ($s.headers) { $entry['headers'] = $s.headers }
        }
        elseif ($s.command) {
            $entry['type'] = 'local'
            $cmd = @($s.command) + @($s.args)
            $entry['command'] = $cmd
            if ($s.env) { $entry['environment'] = $s.env }
        }
        $entry['enabled'] = $true
        $mcp[$s.id] = $entry
    }
    $root = [ordered]@{ mcp = $mcp }
    return (ConvertTo-Json $root -Depth 10)
}

function New-McpConfig-Other {
    # Universal fallback adapter — uses the standard `mcpServers` JSON
    # dictionary schema (same shape as Cursor / Claude Code / Kilo Code), so
    # reuse the same renderer. The output is written to `.ai-agent/mcp.json`
    # per `adapters/other.yaml` and is consumable by any AI client that
    # supports the de-facto `mcpServers` JSON convention.
    param([array]$Servers)
    return New-McpConfig-Cursor $Servers
}

function New-McpConfig-Qwen {
    # Qwen Code project MCP lives in `.qwen/settings.json` under `mcpServers`
    # (https://qwenlm.github.io/qwen-code-docs/en/users/features/mcp/).
    # HTTP (streamable) servers MUST use `httpUrl`; `url` is SSE-only.
    # Stdio servers use `command` / `args` / `env`. The installer deep-merges
    # only the `mcpServers` key (see adapter `mcp.mergeKey`) so other
    # settings survive `update`.
    param([array]$Servers)
    $dict = [ordered]@{}
    foreach ($s in $Servers) {
        $entry = [ordered]@{}
        if ($s.url) {
            $entry['httpUrl'] = $s.url
            if ($s.headers) { $entry['headers'] = $s.headers }
        }
        elseif ($s.command) {
            $entry['command'] = $s.command
            if ($s.args) { $entry['args'] = $s.args }
            if ($s.env) { $entry['env'] = $s.env }
        }
        $dict[$s.id] = $entry
    }
    $root = [ordered]@{ mcpServers = $dict }
    return (ConvertTo-Json $root -Depth 10)
}

function ConvertTo-OpenCodeMcpKey {
    # OpenCode exposes MCP tools to the model as `<server-key>_<tool>`, taking
    # the key verbatim from the `mcp` object (it only replaces characters
    # outside [a-zA-Z0-9_-] with `_`, it does NOT force a leading letter). Some
    # providers — Moonshot/Kimi in particular — reject any function name that
    # does not start with a letter (`^[a-zA-Z_][a-zA-Z0-9-_]{2,63}$`), so a key
    # like `1c-syntax-checker-mcp` produces `1c-syntax-checker-mcp_syntaxcheck`
    # and the whole request fails with "function name is invalid, must start
    # with a letter". Normalize the well-known `1c`/`1C` prefix to the readable
    # `onec`; guarantee any other non-letter-leading id also starts with a
    # letter. Canonical ids in content/mcp-servers.json stay `1c-...`; only the
    # OpenCode-rendered key changes (tool detection in /checkmcp keys off the
    # bare tool names, not the server prefix, so it is unaffected).
    param([string]$Id)
    $key = $Id
    if ($key -match '^1c(.*)$') { $key = 'onec' + $Matches[1] }
    if ($key -notmatch '^[A-Za-z]') { $key = 'mcp-' + $key }
    return $key
}

function New-McpConfig-OpenCode {
    # OpenCode MCP schema (https://opencode.ai/docs/mcp-servers/). The config
    # defaults to `opencode.json` at the project root for a fresh installation.
    # Existing configs (including .opencode/ and JSONC) are preserved in place.
    # Each entry is validated with Zod `.strict()`: ONLY the documented keys are
    # allowed, and any unknown key (e.g. `description`, `connection_id`) makes
    # OpenCode reject the whole config so the servers silently never load.
    # Emit only:
    #   remote -> { type: "remote", url, enabled, headers? }
    #   local  -> { type: "local",  command: [...], enabled, environment? }
    # `enabled: true` is written explicitly (matches OpenCode's documented
    # examples). `$schema` is added for editor validation; on merge an existing
    # `$schema` is preserved.
    param([array]$Servers)
    $mcp = [ordered]@{}
    foreach ($s in $Servers) {
        $entry = [ordered]@{}
        if ($s.url) {
            $entry['type'] = 'remote'
            $entry['url'] = $s.url
            if ($s.headers) { $entry['headers'] = $s.headers }
        }
        elseif ($s.command) {
            $entry['type'] = 'local'
            $cmd = @($s.command) + @($s.args)
            $entry['command'] = $cmd
            if ($s.env) { $entry['environment'] = $s.env }
        }
        $entry['enabled'] = $true
        $mcp[(ConvertTo-OpenCodeMcpKey $s.id)] = $entry
    }
    $root = [ordered]@{ '$schema' = 'https://opencode.ai/config.json'; mcp = $mcp }
    return (ConvertTo-Json $root -Depth 10)
}

function New-McpConfig-Codex {
    param([array]$Servers)
    $lines = @('# MCP server configuration for Codex CLI')
    $lines += '# Generated by 1c-rules installer'
    $lines += ''
    foreach ($s in $Servers) {
        $lines += "[mcp_servers.`"$($s.id)`"]"
        if ($s.url) { $lines += 'url = ' + (Format-TomlString $s.url) }
        if ($s.connectionId) { $lines += 'connection_id = ' + (Format-TomlString $s.connectionId) }
        if ($s.description) { $lines += 'description = ' + (Format-TomlString $s.description) }
        if ($s.headers) {
            $parts = @()
            foreach ($p in $s.headers.PSObject.Properties) {
                $parts += ((Format-TomlString $p.Name) + ' = ' + (Format-TomlString ([string]$p.Value)))
            }
            $lines += 'http_headers = { ' + ($parts -join ', ') + ' }'
        }
        if ($s.command) {
            $lines += 'command = ' + (Format-TomlString $s.command)
            if ($s.args) { $lines += 'args = ' + (Format-TomlArray $s.args) }
        }
        $lines += ''
    }
    return ($lines -join "`n")
}

function New-McpConfig {
    param(
        [string]$ToolId,
        [array]$Servers
    )
    switch ($ToolId) {
        'cursor' { return (New-McpConfig-Cursor $Servers) }
        'claude-code' { return (New-McpConfig-ClaudeCode $Servers) }
        'command-code' { return (New-McpConfig-ClaudeCode $Servers) }
        'zcode' { return (New-McpConfig-Zcode $Servers) }
        'mimocode' { return (New-McpConfig-Kilocode $Servers) }
        'codex' { return (New-McpConfig-Codex $Servers) }
        'opencode' { return (New-McpConfig-OpenCode $Servers) }
        'kilocode' { return (New-McpConfig-Kilocode $Servers) }
        'kimi' { return (New-McpConfig-Other $Servers) }
        'qwen' { return (New-McpConfig-Qwen $Servers) }
        'copilot' { return (New-McpConfig-Copilot $Servers) }
        'roocode' {
            # Roo requires an explicit transport for URL entries (adapters/roocode.yaml).
            $root = [ordered]@{ mcpServers = (ConvertTo-McpServersJsonDict $Servers -UrlType 'streamable-http') }
            return (ConvertTo-Json $root -Depth 10)
        }
        'gemini' { return (New-McpConfig-Qwen $Servers) }
        'kiro' { return (New-McpConfig-Other $Servers) }
        'other' { return (New-McpConfig-Other $Servers) }
        default { throw "Unknown tool id: $ToolId" }
    }
}

# ============================================================================
# SECTION 8: MANIFEST
# ============================================================================

function New-Manifest {
    param(
        [string]$Source,
        [string]$Version
    )
    $ts = [datetime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
    $m = [ordered]@{
        protocol      = $script:ProtocolVersion
        source        = $Source
        version       = $Version
        installedAt   = $ts
        updatedAt     = $ts
        lastUpdatesCheckAt = $ts
        lastChannel   = $script:LastChannel
        tools         = @()
        language      = 'en'
        mcpServers    = @()
        files         = [ordered]@{}
        foreignFiles  = [ordered]@{}
        integrations  = [ordered]@{}
    }
    return $m
}

function Read-Manifest {
    param([string]$Root)
    $path = Join-Path $Root $script:ManifestFileName
    if (-not (Test-Path $path)) { return $null }
    $json = Read-TextFile $path
    $obj = $json | ConvertFrom-Json
    return (ConvertTo-OrderedHashtable $obj)
}

function Write-Manifest {
    param(
        [string]$Root,
        [System.Collections.IDictionary]$Manifest
    )
    $path = Join-Path $Root $script:ManifestFileName
    $json = ConvertTo-Json $Manifest -Depth 15
    Write-TextFile -Path $path -Content ($json + "`n")
}

function ConvertTo-OrderedHashtable {
    param($Obj)
    if ($null -eq $Obj) { return $null }
    # Primitives: return as-is. Check BEFORE IEnumerable because strings are IEnumerable in .NET.
    if ($Obj -is [string] -or $Obj -is [bool] -or $Obj -is [int] -or $Obj -is [long] -or $Obj -is [double] -or $Obj -is [datetime]) {
        return $Obj
    }
    if ($Obj -is [System.Collections.IDictionary]) {
        $h = [ordered]@{}
        foreach ($k in $Obj.Keys) { $h[$k] = ConvertTo-OrderedHashtable $Obj[$k] }
        return $h
    }
    if ($Obj -is [PSCustomObject]) {
        $h = [ordered]@{}
        foreach ($p in $Obj.PSObject.Properties) { $h[$p.Name] = ConvertTo-OrderedHashtable $p.Value }
        return $h
    }
    if ($Obj -is [array] -or $Obj -is [System.Collections.IList]) {
        $list = New-Object System.Collections.ArrayList
        foreach ($item in $Obj) { [void]$list.Add((ConvertTo-OrderedHashtable $item)) }
        return , ($list.ToArray())
    }
    return $Obj
}

# ============================================================================
# SECTION 9: DETECTION AND SCANNING
# ============================================================================

function Get-ToolDetectionSignals {
    param([string]$Root)
    $signals = @{
        'dsh'          = @((Test-Path -LiteralPath (Join-Path $Root '.dsh') -PathType Container))
        'cursor'       = @((Test-Path (Join-Path $Root '.cursor')))
        'claude-code'  = @((Test-Path (Join-Path $Root '.claude')), (Test-Path (Join-Path $Root 'CLAUDE.md')))
        'codex'        = @((Test-Path (Join-Path $Root '.codex')))
        'opencode'     = @((Test-Path (Join-Path $Root '.opencode')), (Test-Path (Join-Path $Root 'opencode.json')), (Test-Path (Join-Path $Root 'opencode.jsonc')))
        'kilocode'     = @((Test-Path (Join-Path $Root '.kilo')), (Test-Path (Join-Path $Root '.kilocode')))
        'kimi'         = @((Test-Path (Join-Path $Root '.kimi-code')), (Test-Path (Join-Path $Root '.kimi')))
        'qwen'         = @((Test-Path (Join-Path $Root '.qwen')), (Test-Path (Join-Path $Root 'QWEN.md')))
        'command-code' = @((Test-Path (Join-Path $Root '.commandcode')))
        'cline'        = @((Test-Path (Join-Path $Root '.cline')), (Test-Path (Join-Path $Root '.clinerules')))
        'zcode'        = @((Test-Path (Join-Path $Root '.zcode')))
        'mimocode'     = @((Test-Path (Join-Path $Root '.mimocode')), (Test-Path (Join-Path $Root 'mimocode.json')), (Test-Path (Join-Path $Root 'mimocode.jsonc')))
        'pi'           = @((Test-Path (Join-Path $Root '.pi')))
        'copilot'      = @((Test-Path (Join-Path $Root '.github/copilot-instructions.md')), (Test-Path (Join-Path $Root '.github/agents')), (Test-Path (Join-Path $Root '.github/skills')))
        'windsurf'     = @((Test-Path (Join-Path $Root '.windsurf')), (Test-Path (Join-Path $Root '.windsurfrules')))
        'roocode'      = @((Test-Path (Join-Path $Root '.roo')), (Test-Path (Join-Path $Root '.roorules')))
        'gemini'       = @((Test-Path (Join-Path $Root '.gemini')), (Test-Path (Join-Path $Root 'GEMINI.md')))
        'kiro'         = @((Test-Path (Join-Path $Root '.kiro')))
        'yandex'       = @((Test-Path (Join-Path $Root '.codeassistant')))
        # 'other' is a manual-only fallback — never auto-detected.
        'other'        = @()
    }
    $detected = @()
    foreach ($t in $script:SupportedTools) {
        if ($signals[$t] -contains $true) { $detected += $t }
    }
    return $detected
}

function Invoke-Detection {
    param(
        [string]$Root,
        [string[]]$RequestedTools
    )
    $detected = Get-ToolDetectionSignals $Root
    if ($RequestedTools -and $RequestedTools.Count -gt 0) {
        $invalid = $RequestedTools | Where-Object { $_ -notin $script:SupportedTools }
        if ($invalid) {
            throw "Unknown tool id(s): $($invalid -join ', '). Supported: $($script:SupportedTools -join ', ')"
        }
        return $RequestedTools
    }
    # Auto-silent semantics:
    #   - exactly 1 detected -> proceed without prompting (single common case)
    #   - 0 detected         -> ask once (or throw in NonInteractive)
    #   - 2+ detected        -> ask once to confirm/edit (or accept all in NonInteractive)
    $detectedArr = @($detected)
    if ($detectedArr.Count -eq 1) {
        Write-Info ("Detected tool: " + $detectedArr[0] + " (auto-selected)")
        return $detectedArr
    }
    if ($detectedArr.Count -eq 0) {
        if ($NonInteractive) {
            throw 'No tools detected and no -Tools provided. Refusing to guess in non-interactive mode.'
        }
        Write-Info 'No AI tool directories detected in this project.'
        Write-Info "Supported tools: $($script:SupportedTools -join ', ')"
        $ans = Read-Host 'Enter comma-separated tool ids to install for'
        $list = @($ans -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        if ($list.Count -eq 0) { throw 'No tools selected; aborting.' }
        return $list
    }
    Write-Info ("Detected tools: " + ($detectedArr -join ', '))
    if ($NonInteractive -or $AssumeYes) { return $detectedArr }
    $ans = Read-Host "Press Enter to accept all, or enter comma-separated subset"
    if ([string]::IsNullOrWhiteSpace($ans)) { return $detectedArr }
    $list = @($ans -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if ($list.Count -eq 0) { return $detectedArr }
    return $list
}

# Return the canonical primary directory for a tool — the leading top-level
# segment of the first defined `<section>.copyTo` (rules → agents → commands
# → skills). Used purely for human-readable progress messages so the user
# sees the real install location (e.g. `.kilo` for Kilo Code, `.ai-agent`
# for the universal `other` fallback) instead of a heuristic `.<tool-id>`
# guess that is wrong for those two adapters.
function Get-AdapterPrimaryDir {
    param([System.Collections.IDictionary]$Adapter)
    if (-not $Adapter) { return '' }
    foreach ($section in @('rules', 'agents', 'commands', 'skills')) {
        if (-not $Adapter.Contains($section)) { continue }
        $copyTo = [string]$Adapter[$section].copyTo
        if (-not $copyTo) { continue }
        # Skip user-scope paths like `~/.codex/prompts/...` — they are not
        # representative of the project-local install location.
        if ($copyTo.StartsWith('~/') -or $copyTo.StartsWith('~\')) { continue }
        $normalized = $copyTo.Replace('\', '/').TrimStart('/')
        $firstSeg = ($normalized -split '/', 2)[0]
        if ($firstSeg) { return $firstSeg }
    }
    return ''
}

function Get-AdapterTargetDirs {
    param([System.Collections.IDictionary]$Adapter)
    $dirs = @()
    foreach ($section in @('rules', 'agents', 'commands', 'skills')) {
        if (-not $Adapter.Contains($section)) { continue }
        $s = $Adapter[$section]
        foreach ($tpl in @($s.copyTo, $s.fullTextTo)) {
            if (-not $tpl) { continue }
            $tpl = $tpl -replace '\{name\}.*$', ''
            $tpl = $tpl.TrimEnd('/', '\')
            if ($tpl) { $dirs += $tpl }
        }
    }
    return ($dirs | Sort-Object -Unique)
}

function Invoke-ScanForeign {
    param(
        [string]$Root,
        [string[]]$ActiveTools,
        [System.Collections.IDictionary]$Manifest,
        [hashtable]$Adapters
    )
    $result = [ordered]@{}
    $managedFiles = @{}
    if ($Manifest -and $Manifest.files) {
        foreach ($k in $Manifest.files.Keys) { $managedFiles[$k] = $true }
    }
    foreach ($tool in $ActiveTools) {
        $adapter = $Adapters[$tool]
        if (-not $adapter) { continue }
        $dirs = Get-AdapterTargetDirs $adapter
        $foreign = @()
        foreach ($d in $dirs) {
            $abs = Join-Path $Root $d
            if (-not (Test-Path $abs)) { continue }
            $files = Get-ChildItem -Recurse -File -Path $abs -ErrorAction SilentlyContinue
            foreach ($f in $files) {
                $rel = Get-InstallerRelativePath -BasePath $Root -ChildPath $f.FullName
                if (-not $managedFiles.ContainsKey($rel)) { $foreign += $rel }
            }
        }
        $result[$tool] = @($foreign | Sort-Object -Unique)
    }
    return $result
}

function Invoke-ScanIntegrations {
    param([string]$Root)
    $result = [ordered]@{}
    $specsDir = Join-Path $Root 'openspec/specs'
    $changesDir = Join-Path $Root 'openspec/changes'
    if ((Test-Path $specsDir) -or (Test-Path $changesDir)) {
        $files = @()
        foreach ($d in @($specsDir, $changesDir)) {
            if (Test-Path $d) {
                Get-ChildItem -Recurse -File -Path $d -Filter *.md -ErrorAction SilentlyContinue | ForEach-Object {
                    $files += Get-InstallerRelativePath -BasePath $Root -ChildPath $_.FullName
                }
            }
        }
        $result['openspec'] = [ordered]@{
            detected = $true
            files    = @($files | Sort-Object -Unique)
        }
    }
    return $result
}

# Scaffold the OpenSpec workspace (`openspec/`) into the project root from the
# source repository. Always runs as part of installation regardless of active
# tools — OpenSpec lives at the project root and is tool-agnostic. The copy is
# strict skip-if-exists per file: existing user content (specs, change
# proposals, customised README/config) is never overwritten. Scaffolded files
# are NOT added to `manifest.files` so future updates do not try to refresh
# them after the user has filled them with content; the installer only flips
# `manifest.integrations.openspec.scaffolded = true`.
function Invoke-OpenSpecScaffold {
    param(
        [string]$Root,
        [string]$SourceRoot,
        [System.Collections.IDictionary]$Manifest
    )
    $sourceOpenSpec = Join-Path $SourceRoot 'openspec'
    if (-not (Test-Path $sourceOpenSpec)) {
        Write-Warn "OpenSpec scaffold: source folder not found at $sourceOpenSpec — skipped."
        return
    }

    $copied = 0
    $skipped = 0
    Get-ChildItem -Recurse -File -Path $sourceOpenSpec -ErrorAction SilentlyContinue | ForEach-Object {
        $rel = Get-InstallerRelativePath -BasePath $sourceOpenSpec -ChildPath $_.FullName
        $targetRel = "openspec/$rel"
        $targetAbs = Join-Path $Root $targetRel
        if (Test-Path $targetAbs) {
            $skipped++
            return
        }
        $targetDir = Split-Path -Parent $targetAbs
        if ($targetDir -and -not (Test-Path $targetDir)) {
            New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
        }
        Copy-Item -Path $_.FullName -Destination $targetAbs -Force
        $copied++
    }

    if (-not $Manifest.integrations) { $Manifest.integrations = [ordered]@{} }
    if (-not $Manifest.integrations.Contains('openspec')) {
        $Manifest.integrations['openspec'] = [ordered]@{ detected = $true; files = @() }
    }
    $Manifest.integrations['openspec']['scaffolded'] = $true
    $Manifest.integrations['openspec']['detected'] = $true

    Write-Info "  OpenSpec scaffold: $copied file(s) copied, $skipped preserved"
}

# Map an OpenSpec bundle relative path to its real install destination for a
# given tool. The bundle mirrors the layout `openspec init` produces, which for
# Kilo Code is the legacy `.kilocode/` tree (`workflows/` + `skills/`). Every
# other piece of Kilo Code content is installed into `.kilo/` (see
# `adapters/kilocode.yaml`), so copying the bundle verbatim would leave Kilo
# Code with two project folders (`.kilo` + `.kilocode`). Remap the Kilo Code
# artefacts onto the same `.kilo/` root — commands into `.kilo/commands/`
# (Kilo's current location for what upstream calls "workflows") and skills into
# `.kilo/skills/`. Since OpenSpec 1.13 OpenCode commands come as
# `.opencode/commands/` (the OpenCode adapter uses `.opencode/command/`) and
# are remapped the same way, so the tool keeps a single commands folder. Codex
# skills come as `.agents/skills/`, which is the Codex adapter's own skills
# folder, and pass through like all other paths.
function Get-OpenSpecBundleDestRel {
    param(
        [string]$Tool,
        [string]$Rel
    )
    if ($Tool -eq 'opencode' -and $Rel -like '.opencode/commands/*') {
        return '.opencode/command/' + $Rel.Substring('.opencode/commands/'.Length)
    }
    if ($Tool -eq 'kilocode') {
        if ($Rel -like '.kilocode/workflows/*') {
            return '.kilo/commands/' + $Rel.Substring('.kilocode/workflows/'.Length)
        }
        if ($Rel -like '.kilocode/skills/*') {
            return '.kilo/skills/' + $Rel.Substring('.kilocode/skills/'.Length)
        }
        if ($Rel -like '.kilocode/*') {
            return '.kilo/' + $Rel.Substring('.kilocode/'.Length)
        }
    }
    return $Rel
}

# Kimi Code, Pi and Command Code also read `.agents/skills/`, the one project
# skills folder Codex scans (moonshotai.github.io/kimi-code/en/customization/
# skills, earendil-works/pi packages/coding-agent/docs/skills.md,
# commandcode.ai/docs/skills; checked 2026-11-20). Installed beside Codex, their
# own skills folder would show every skill twice, and Codex's command skills
# would repeat their commands. So the rule above holds here too — every tool
# keeps a single skills / commands folder: with Codex active these tools take
# Codex's `skills` and `commands` sections, each file is placed once in
# `.agents/skills/` and owned by every tool that reads it.
$script:AgentsSkillsReaders = @('kimi', 'pi', 'command-code')

function Get-SharedSkillsAdapters {
    param(
        [string[]]$Tools,
        [hashtable]$Adapters
    )
    $result = @{}
    foreach ($key in $Adapters.Keys) { $result[$key] = $Adapters[$key] }
    $codex = $Adapters['codex']
    if ($Tools -notcontains 'codex' -or -not $codex) { return $result }
    foreach ($tool in $script:AgentsSkillsReaders) {
        if ($Tools -notcontains $tool -or -not $Adapters[$tool]) { continue }
        $copy = [ordered]@{}
        foreach ($k in $Adapters[$tool].Keys) { $copy[$k] = $Adapters[$tool][$k] }
        $copy['skills'] = $codex['skills']
        $copy['commands'] = $codex['commands']
        $result[$tool] = $copy
    }
    return $result
}

# Our copies a change of that layout leaves behind: in a reader's own skills
# and commands folders once it shares `.agents/skills/`, or in `.agents/skills/`
# once Codex is gone. Unchanged copies are deleted; an edited one stays on disk,
# untracked, with a warning. Nothing untracked is touched.
function Remove-UnsharedSkillCopies {
    param(
        [string]$Root,
        [System.Collections.IDictionary]$Manifest,
        [string[]]$Tools,
        [hashtable]$NativeAdapters
    )
    $prefixes = @()
    if ($Tools -contains 'codex') {
        foreach ($tool in $script:AgentsSkillsReaders) {
            $adapter = $NativeAdapters[$tool]
            if ($Tools -notcontains $tool -or -not $adapter) { continue }
            $own = [ordered]@{}
            foreach ($section in @('skills', 'commands')) { if ($adapter.Contains($section)) { $own[$section] = $adapter[$section] } }
            $prefixes += @(Get-AdapterTargetDirs $own)
        }
    }
    else { $prefixes = @('.agents/skills') }
    if ($prefixes.Count -eq 0) { return }
    $removed = 0
    $kept = @()
    foreach ($k in @(@($Manifest.files.Keys) + @($script:PreviousFiles.Keys) | Select-Object -Unique)) {
        $rel = ([string]$k).Replace('\', '/')
        if (@($prefixes | Where-Object { $rel.StartsWith($_ + '/') }).Count -eq 0) { continue }
        $abs = Join-Path $Root $rel
        $exists = Test-Path -LiteralPath $abs
        if ($Manifest.files.Contains($k)) {
            $entry = $Manifest.files[$k]
            $clean = -not $entry.userModified -and $exists -and ((Get-FileSha256 $abs) -eq $entry.installedHash)
            if ($exists -and -not $clean) { $kept += $rel }
            [void]$Manifest.files.Remove($k)
        }
        else { $clean = $exists }  # update dropped it as unchanged and nothing placed it again
        if ($clean) {
            Remove-Item -LiteralPath $abs -Force -ErrorAction SilentlyContinue
            $removed++
        }
    }
    foreach ($p in $prefixes) {
        $dir = Join-Path $Root $p
        if ($removed -eq 0 -or -not (Test-Path -LiteralPath $dir)) { continue }
        foreach ($d in @(Get-ChildItem -LiteralPath $dir -Recurse -Directory -ErrorAction SilentlyContinue |
                Sort-Object { $_.FullName.Length } -Descending) + @(Get-Item -LiteralPath $dir)) {
            if (-not (Get-ChildItem -LiteralPath $d.FullName -Force -ErrorAction SilentlyContinue)) {
                Remove-Item -LiteralPath $d.FullName -Force -ErrorAction SilentlyContinue
            }
        }
    }
    if ($removed -gt 0) {
        Write-Info "  skills folder layout changed: removed $removed copy(ies) from $($prefixes -join ', ')"
    }
    if ($kept.Count -gt 0) {
        Write-Warn "  Kept $($kept.Count) edited copy(ies) the shared skills folder replaces; they are no longer tracked:"
        $kept | ForEach-Object { Write-Warn "    $_" }
    }
}

# Remove OpenSpec artefacts left in the legacy `.kilocode/` tree by an earlier
# installer version (which copied the bundle verbatim into `.kilocode/`). Only
# files 1c-rules previously managed there are deleted — identified via the
# current manifest or the pre-update snapshot ($script:PreviousFiles) — and only
# when not flagged userModified, so user content is never touched. Empty
# `.kilocode/` sub-directories left behind are pruned. Returns the count of
# files removed. Safe to call on both `init` (over an existing install) and
# `update`.
function Remove-LegacyKilocodeOpenSpec {
    param(
        [string]$Root,
        [System.Collections.IDictionary]$Manifest
    )
    $candidates = [System.Collections.Generic.HashSet[string]]::new()
    if ($Manifest -and $Manifest.files) {
        foreach ($k in @($Manifest.files.Keys)) { [void]$candidates.Add($k) }
    }
    if ($script:PreviousFiles) {
        foreach ($k in @($script:PreviousFiles.Keys)) { [void]$candidates.Add($k) }
    }
    $removed = 0
    foreach ($rel in @($candidates)) {
        if ($rel -notlike '.kilocode/workflows/*' -and $rel -notlike '.kilocode/skills/*') { continue }
        if ($Manifest -and $Manifest.files -and $Manifest.files.Contains($rel)) {
            $entry = $Manifest.files[$rel]
            if ($entry -and $entry.userModified) { continue }
            [void]$Manifest.files.Remove($rel)
        }
        $abs = Join-Path $Root $rel
        if (Test-Path $abs) {
            Remove-Item -Path $abs -Force -ErrorAction SilentlyContinue
            $removed++
        }
    }
    foreach ($sub in @('.kilocode/workflows', '.kilocode/skills', '.kilocode')) {
        $absSub = Join-Path $Root $sub
        if (Test-Path $absSub) {
            $left = Get-ChildItem -Recurse -File -Path $absSub -ErrorAction SilentlyContinue
            if (-not $left -or $left.Count -eq 0) {
                Remove-Item -Path $absSub -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }
    return $removed
}

# Earlier Codex installs wrote commands as custom prompts into the user-level
# `~/.codex/prompts/` and skills into a project `.codex/skills/`. Codex
# deprecated custom prompts and never scanned a project `.codex/skills/`; both
# now live in `.agents/skills/`. Our copies are deleted and untracked; a copy
# the user edited is untracked and kept on disk, with a warning, so the edit is
# not lost. The user's prompts directory itself is never removed.
function Remove-LegacyCodexArtifacts {
    param(
        [string]$Root,
        [System.Collections.IDictionary]$Manifest
    )
    if (-not $Manifest -or -not $Manifest.files) { return }
    $legacy = @($Manifest.files.Keys | Where-Object {
        $k = [string]$_
        $k -like '.codex/skills/*' -or (
            [System.IO.Path]::IsPathRooted($k) -and
            $k.Replace('\', '/') -match '/\.codex/prompts/[^/]+\.md$' -and
            ([string]$Manifest.files[$k].source) -like 'content/commands/*')
    })
    if ($legacy.Count -eq 0) { return }
    $removed = 0
    $kept = @()
    foreach ($k in $legacy) {
        $entry = $Manifest.files[$k]
        $abs = Resolve-ManifestPath -Root $Root -Rel $k
        if (Test-Path -LiteralPath $abs) {
            $clean = $entry -and -not $entry.userModified -and $entry.installedHash -and
                ((Get-FileSha256 $abs) -eq $entry.installedHash)
            if ($clean) {
                Remove-Item -LiteralPath $abs -Force -ErrorAction SilentlyContinue
                $removed++
            }
            else { $kept += $k }
        }
        [void]$Manifest.files.Remove($k)
    }
    $skillsDir = Join-Path $Root '.codex/skills'
    if (Test-Path -LiteralPath $skillsDir) {
        foreach ($d in @(Get-ChildItem -LiteralPath $skillsDir -Recurse -Directory -ErrorAction SilentlyContinue |
                Sort-Object { $_.FullName.Length } -Descending) + @(Get-Item -LiteralPath $skillsDir)) {
            if (-not (Get-ChildItem -LiteralPath $d.FullName -Force -ErrorAction SilentlyContinue)) {
                Remove-Item -LiteralPath $d.FullName -Force -ErrorAction SilentlyContinue
            }
        }
    }
    Write-Info "Migrated: removed $removed Codex prompt / .codex/skills file(s) of an earlier install (commands and skills now live in .agents/skills/)"
    if ($kept.Count -gt 0) {
        Write-Warn "  Kept $($kept.Count) of them because they were edited; Codex no longer reads them, and they are no longer tracked:"
        $kept | ForEach-Object { Write-Warn "    $_" }
    }
}

# Place OpenSpec artefacts (slash commands / workflows + SKILLs) bundled under
# `content/openspec-bundle/<tool>/...`. Each file under a tool's bundle is
# copied to its real install destination (see Get-OpenSpecBundleDestRel), so the
# resulting layout matches what the active tool actually reads — but without
# requiring npm or the OpenSpec CLI at install time.
#
# Files are tracked in `manifest.files` like any other managed content, so
# `update` refreshes them, `remove` deletes them, and `userModified` is
# honoured. The OpenSpec CLI version of the snapshot is recorded in
# `manifest.integrations.openspec.artifactsBundleVersion` for diagnostics.
function Invoke-OpenSpecArtifacts {
    param(
        [string]$Root,
        [string]$SourceRoot,
        [string[]]$ActiveTools,
        [System.Collections.IDictionary]$Manifest
    )
    $bundleRoot = Join-Path $SourceRoot 'content/openspec-bundle'
    if (-not (Test-Path $bundleRoot)) {
        Write-Warn "OpenSpec artefacts: bundle not found at $bundleRoot — skipped."
        return
    }

    $bundleVersion = ''
    $verFile = Join-Path $bundleRoot 'version.txt'
    if (Test-Path $verFile) {
        $bundleVersion = ((Get-Content -Raw -Path $verFile) -replace '\s+$', '').Trim()
    }

    $totalCopied = 0
    $totalKept = 0
    $skippedTools = @()
    foreach ($tool in $ActiveTools) {
        $toolBundle = Join-Path $bundleRoot $tool
        if (-not (Test-Path $toolBundle)) {
            $skippedTools += $tool
            continue
        }
        $toolCopied = 0
        $toolKept = 0
        # -Force: the bundle lives under dot directories, hidden on Linux / macOS.
        Get-ChildItem -Recurse -Force -File -LiteralPath $toolBundle -ErrorAction SilentlyContinue | ForEach-Object {
            $rel = Get-InstallerRelativePath -BasePath $toolBundle -ChildPath $_.FullName
            $destRel = Get-OpenSpecBundleDestRel -Tool $tool -Rel $rel
            if ($Manifest.files.Contains($destRel)) {
                $existing = $Manifest.files[$destRel]
                if ($existing -and $existing.userModified -and -not (Test-ForcePath $destRel)) {
                    $toolKept++
                    return
                }
            }
            $absTarget = Join-Path $Root $destRel
            if ((Test-Path $absTarget) -and -not $Manifest.files.Contains($destRel) -and
                -not (Test-ForcePath $destRel) -and
                (Get-FileSha256 $absTarget) -ne (Get-FileSha256 $_.FullName)) {
                # Pre-existing OpenSpec command/skill is user-owned. The bundle
                # is skip-if-exists on first install; never adopt and overwrite it.
                # A byte-identical copy is ours already (an update before the
                # manifest kept bundle entries dropped them) and is adopted;
                # -Force / -ForcePaths take an older untracked copy back.
                $toolKept++
                return
            }
            $parentDir = Split-Path -Parent $absTarget
            if ($parentDir -and -not (Test-Path $parentDir)) {
                New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
            }
            Copy-Item -Path $_.FullName -Destination $absTarget -Force
            $Manifest.files[$destRel] = [ordered]@{
                source        = "content/openspec-bundle/$tool/$rel"
                installedHash = (Get-FileSha256 $absTarget)
            }
            $toolCopied++
        }
        if ($toolCopied -gt 0 -or $toolKept -gt 0) {
            $msg = "  [$tool] OpenSpec artefacts: $toolCopied placed"
            if ($toolKept -gt 0) { $msg += ", $toolKept kept (user-owned)" }
            Write-Info $msg
        }
        $totalCopied += $toolCopied
        $totalKept += $toolKept

        if ($tool -eq 'kilocode') {
            $removedLegacy = Remove-LegacyKilocodeOpenSpec -Root $Root -Manifest $Manifest
            if ($removedLegacy -gt 0) {
                Write-Info "  [kilocode] legacy .kilocode/ OpenSpec artefacts removed: $removedLegacy (migrated to .kilo/)"
            }
        }
    }

    if (-not $Manifest.integrations) { $Manifest.integrations = [ordered]@{} }
    if (-not $Manifest.integrations.Contains('openspec')) {
        $Manifest.integrations['openspec'] = [ordered]@{ detected = $false; files = @() }
    }
    if ($bundleVersion) {
        $Manifest.integrations['openspec']['artifactsBundleVersion'] = $bundleVersion
    }
    if ($skippedTools.Count -gt 0) {
        $Manifest.integrations['openspec']['bundleSkipped'] = $skippedTools
    }
    elseif ($Manifest.integrations['openspec'].Contains('bundleSkipped')) {
        [void]$Manifest.integrations['openspec'].Remove('bundleSkipped')
    }
    Write-Info "  OpenSpec artefacts: $totalCopied placed, $totalKept kept (bundle v$bundleVersion)"
}

# ============================================================================
# SECTION 9b: 1C PROJECT DETECTION + openspec/project.md GENERATOR
# ============================================================================
#
# Inspects the project root for 1C metadata signals (Configuration.xml,
# CommonModules/СтандартныеПодсистемыСервер, top-level subsystems, kind
# subdirectories) and renders a Russian-language openspec/project.md.
#
# The file is tracked in manifest.files like any other managed content,
# so update refreshes it when the source 1C metadata changes, but a
# user-edited project.md is preserved (userModified flag, identical to
# the rest of the place phase).

function Get-1cFieldValue {
    # Single-line tag extractor for the simple, regular 1C XML format.
    # Handles `<Tag>value</Tag>` and `<Tag />` (empty); ignores attributes.
    param(
        [string]$Xml,
        [string]$Tag
    )
    if (-not $Xml) { return '' }
    $pattern = '<' + [regex]::Escape($Tag) + '\s*(?:/>|>([^<]*)</' + [regex]::Escape($Tag) + '>)'
    $m = [regex]::Match($Xml, $pattern)
    if ($m.Success) {
        $val = $m.Groups[1].Value
        return $val.Trim()
    }
    return ''
}

function Get-1cSynonymRu {
    # Pulls the Russian synonym (v8:item with v8:lang=ru) from a Synonym block.
    param([string]$Xml)
    if (-not $Xml) { return '' }
    $synBlock = [regex]::Match($Xml, '(?s)<Synonym>(.*?)</Synonym>')
    if (-not $synBlock.Success) { return '' }
    $items = [regex]::Matches($synBlock.Groups[1].Value,
        '(?s)<v8:item>\s*<v8:lang>([^<]+)</v8:lang>\s*<v8:content>([^<]*)</v8:content>\s*</v8:item>')
    foreach ($it in $items) {
        if ($it.Groups[1].Value.Trim() -eq 'ru') { return $it.Groups[2].Value.Trim() }
    }
    if ($items.Count -gt 0) { return $items[0].Groups[2].Value.Trim() }
    return ''
}

function Get-1cProjectInfo {
    param([string]$Root)

    # Root owns settings and generated documents; only the explicitly selected
    # EXPORT_PATH owns the source metadata. Never guess among nested dumps.
    $exportPath = Get-EnvFileValue -FilePath (Join-Path $Root $script:DevEnvFileName) -Key 'EXPORT_PATH'
    $sourceRoot = if ([string]::IsNullOrWhiteSpace($exportPath)) { $Root }
        elseif ([IO.Path]::IsPathRooted($exportPath)) { $exportPath }
        else { Join-Path $Root $exportPath }

    $info = [ordered]@{
        Detected        = $false
        ConfigPath      = ''
        IsExtension     = $false
        Name            = ''
        Synonym         = ''
        Description     = ''
        Vendor          = ''
        Version         = ''
        PlatformVersion = ''
        DefaultRunMode  = ''
        FormMode        = ''
        ScriptVariant   = ''
        NamePrefix      = ''
        BspDetected     = $false
        BspVersion      = ''
        Subsystems      = @()
        Counts          = [ordered]@{}
    }

    $configXml = Join-Path $sourceRoot 'Configuration.xml'
    $extXml = Join-Path $sourceRoot 'ConfigurationExtension.xml'
    $xmlPath = $null
    if (Test-Path $configXml) { $xmlPath = $configXml }
    elseif (Test-Path $extXml) { $xmlPath = $extXml; $info.IsExtension = $true }
    if (-not $xmlPath) { return $info }

    $info.Detected = $true
    $info.ConfigPath = (Split-Path -Leaf $xmlPath)

    $xml = ''
    try { $xml = Get-Content -Raw -Path $xmlPath -ErrorAction Stop }
    catch { return $info }

    # Narrow the search to the Properties block of the top-level Configuration
    # (or ConfigurationExtension) element so that nested objects (when present)
    # do not bleed into single-tag matches.
    $propsMatch = [regex]::Match($xml, '(?s)<Properties>(.*?)</Properties>')
    $props = if ($propsMatch.Success) { $propsMatch.Groups[1].Value } else { $xml }

    $info.Name = Get-1cFieldValue -Xml $props -Tag 'Name'
    $info.Description = Get-1cFieldValue -Xml $props -Tag 'Comment'
    $info.Vendor = Get-1cFieldValue -Xml $props -Tag 'Vendor'
    $info.Version = Get-1cFieldValue -Xml $props -Tag 'Version'
    $info.NamePrefix = Get-1cFieldValue -Xml $props -Tag 'NamePrefix'
    $info.ScriptVariant = Get-1cFieldValue -Xml $props -Tag 'ScriptVariant'
    $info.DefaultRunMode = Get-1cFieldValue -Xml $props -Tag 'DefaultRunMode'

    $compat = Get-1cFieldValue -Xml $props -Tag 'CompatibilityMode'
    if (-not $compat) { $compat = Get-1cFieldValue -Xml $props -Tag 'ConfigurationExtensionCompatibilityMode' }
    if ($compat -and $compat -match 'Version(\d+)_(\d+)_(\d+)') {
        $info.PlatformVersion = "$($matches[1]).$($matches[2]).$($matches[3])"
    }
    elseif ($compat) {
        $info.PlatformVersion = $compat
    }

    $useManagedInOrdinary = (Get-1cFieldValue -Xml $props -Tag 'UseManagedFormInOrdinaryApplication') -eq 'true'
    $useOrdinaryInManaged = (Get-1cFieldValue -Xml $props -Tag 'UseOrdinaryFormInManagedApplication') -eq 'true'
    switch ($info.DefaultRunMode) {
        'ManagedApplication'  { $info.FormMode = if ($useOrdinaryInManaged) { 'mixed' } else { 'managed' } }
        'OrdinaryApplication' { $info.FormMode = if ($useManagedInOrdinary) { 'mixed' } else { 'ordinary' } }
        default               { $info.FormMode = '' }
    }

    $info.Synonym = Get-1cSynonymRu -Xml $props

    if ($info.NamePrefix -and -not $info.IsExtension) { $info.IsExtension = $true }

    # БСП detection — common module path is the canonical signal; fall back to
    # the matching subsystem .xml. Version comes from `Описание.Версия` in
    # `ПриДобавленииПодсистемы` of ОбновлениеИнформационнойБазыБСП (English
    # `OnAddSubsystem` of InfobaseUpdateSSL); old БСП without that module return a
    # literal from `ВерсияБиблиотеки()` (`LibraryVersion()`). Both searches stay
    # inside their own procedure: modern `ВерсияБиблиотеки()` returns an
    # expression, and an unbounded search ran on to the next `Возврат "<digits>"`
    # of the module - the minimum platform version.
    $bspCandidates = @(
        'CommonModules\СтандартныеПодсистемыСервер\Ext\Module.bsl',
        'CommonModules\StandardSubsystemsServer\Ext\Module.bsl'
    )
    $bspFile = $null
    foreach ($c in $bspCandidates) {
        $p = Join-Path $sourceRoot $c
        if (Test-Path $p) { $bspFile = $p; break }
    }
    if (-not $bspFile) {
        foreach ($n in @('СтандартныеПодсистемы.xml', 'StandardSubsystems.xml')) {
            if (Test-Path (Join-Path $sourceRoot "Subsystems\$n")) { $info.BspDetected = $true; break }
        }
    }
    foreach ($c in @('CommonModules\ОбновлениеИнформационнойБазыБСП\Ext\Module.bsl',
                     'CommonModules\InfobaseUpdateSSL\Ext\Module.bsl')) {
        $p = Join-Path $sourceRoot $c
        if (-not (Test-Path $p)) { continue }
        $info.BspDetected = $true
        try {
            $updContent = Get-Content -Raw -Path $p -ErrorAction Stop
            $pm = [regex]::Match($updContent, '(?ms)^\s*(?:Процедура|Procedure)\s+(?:ПриДобавленииПодсистемы|OnAddSubsystem)\s*\([^)]*\)(.*?)^\s*(?:КонецПроцедуры|EndProcedure)')
            if ($pm.Success) {
                $vm = [regex]::Match($pm.Groups[1].Value, '\.\s*(?:Версия|Version)\s*=\s*"([0-9.]+)"')
                if ($vm.Success) { $info.BspVersion = $vm.Groups[1].Value }
            }
        }
        catch {}
        break
    }
    if ($bspFile) {
        $info.BspDetected = $true
        if (-not $info.BspVersion) {
            try {
                $bspContent = Get-Content -Raw -Path $bspFile -ErrorAction Stop
                $rxRu = [regex]'(?ms)Функция\s+ВерсияБиблиотеки\s*\(\s*\)\s+Экспорт(.*?)КонецФункции'
                $rxEn = [regex]'(?ms)Function\s+LibraryVersion\s*\(\s*\)\s+Export(.*?)EndFunction'
                $fm = $rxRu.Match($bspContent)
                if (-not $fm.Success) { $fm = $rxEn.Match($bspContent) }
                if ($fm.Success) {
                    $vm = [regex]::Match($fm.Groups[1].Value, '(?:Возврат|Return)\s+"([0-9.]+)"')
                    if ($vm.Success) { $info.BspVersion = $vm.Groups[1].Value }
                }
            }
            catch {}
        }
    }

    $subsDir = Join-Path $sourceRoot 'Subsystems'
    if (Test-Path $subsDir) {
        $info.Subsystems = @(
            Get-ChildItem -File $subsDir -Filter *.xml -ErrorAction SilentlyContinue |
                ForEach-Object { [System.IO.Path]::GetFileNameWithoutExtension($_.Name) } |
                Sort-Object
        )
    }

    $kinds = [ordered]@{
        'Catalogs'                    = 'Справочники'
        'Documents'                   = 'Документы'
        'InformationRegisters'        = 'Регистры сведений'
        'AccumulationRegisters'       = 'Регистры накопления'
        'AccountingRegisters'         = 'Регистры бухгалтерии'
        'CalculationRegisters'        = 'Регистры расчёта'
        'CommonModules'               = 'Общие модули'
        'Reports'                     = 'Отчёты'
        'DataProcessors'              = 'Обработки'
        'Enums'                       = 'Перечисления'
        'ChartsOfCharacteristicTypes' = 'Планы видов характеристик'
        'BusinessProcesses'           = 'Бизнес-процессы'
        'Tasks'                       = 'Задачи'
    }
    foreach ($k in $kinds.Keys) {
        $d = Join-Path $sourceRoot $k
        if (Test-Path $d) {
            $count = @(Get-ChildItem -File $d -Filter *.xml -ErrorAction SilentlyContinue).Count
            if ($count -gt 0) { $info.Counts[$kinds[$k]] = $count }
        }
    }

    return $info
}

function Format-1cProjectMd {
    param([System.Collections.IDictionary]$Info)

    $lines = New-Object System.Collections.ArrayList
    $title = if ($Info.Synonym) { $Info.Synonym } elseif ($Info.Name) { $Info.Name } else { 'Проект 1С' }
    [void]$lines.Add("# Проект: $title")
    [void]$lines.Add('')
    [void]$lines.Add('> Этот файл сгенерирован автоматически установщиком `1c-rules` на основе')
    [void]$lines.Add('> данных репозитория (`Configuration.xml`, БСП-модуль, состав каталогов')
    [void]$lines.Add('> метаданных). Обновляется при `update` параллельно с остальными правилами.')
    [void]$lines.Add('> Если вы редактируете файл вручную, ваши правки сохраняются — установщик')
    [void]$lines.Add('> отметит его как `userModified` в `.ai-rules.json` и больше не будет')
    [void]$lines.Add('> перезаписывать. Чтобы пересобрать с нуля, удалите файл и запустите `update`.')
    [void]$lines.Add('')
    [void]$lines.Add('## Конфигурация')
    [void]$lines.Add('')
    if ($Info.Name) { [void]$lines.Add("- Имя метаданных: ``$($Info.Name)``") }
    if ($Info.Synonym) { [void]$lines.Add("- Синоним: $($Info.Synonym)") }
    if ($Info.Vendor) { [void]$lines.Add("- Поставщик: $($Info.Vendor)") }
    if ($Info.Version) { [void]$lines.Add("- Редакция / версия: $($Info.Version)") }
    $type = if ($Info.IsExtension) { 'расширение конфигурации (CFE)' } else { 'основная конфигурация (CF)' }
    [void]$lines.Add("- Тип: $type")
    if ($Info.NamePrefix) { [void]$lines.Add("- Префикс расширения (NamePrefix): ``$($Info.NamePrefix)``") }
    if ($Info.Description) {
        [void]$lines.Add('')
        [void]$lines.Add($Info.Description)
    }
    [void]$lines.Add('')

    [void]$lines.Add('## Платформа')
    [void]$lines.Add('')
    if ($Info.PlatformVersion) { [void]$lines.Add("- Совместимость: 1С:Предприятие $($Info.PlatformVersion)") }
    else { [void]$lines.Add('- Совместимость: не определена в `Configuration.xml`') }
    if ($Info.DefaultRunMode) { [void]$lines.Add("- Режим запуска по умолчанию: ``$($Info.DefaultRunMode)``") }
    if ($Info.FormMode) {
        $formText = switch ($Info.FormMode) {
            'managed'  { 'управляемые' }
            'ordinary' { 'обычные' }
            'mixed'    { 'смешанный (управляемые и обычные)' }
            default    { $Info.FormMode }
        }
        [void]$lines.Add("- Режим форм: $formText")
    }
    if ($Info.ScriptVariant) { [void]$lines.Add("- Вариант встроенного языка: $($Info.ScriptVariant)") }
    [void]$lines.Add('')

    [void]$lines.Add('## Стандартная библиотека (БСП)')
    [void]$lines.Add('')
    if ($Info.BspDetected) {
        $ver = if ($Info.BspVersion) { $Info.BspVersion } else { 'версия не определена' }
        [void]$lines.Add('- Используется: да')
        [void]$lines.Add("- Версия: $ver")
    }
    else {
        [void]$lines.Add('- Используется: нет (общий модуль `СтандартныеПодсистемыСервер` не обнаружен)')
    }
    [void]$lines.Add('')

    if ($Info.Subsystems.Count -gt 0) {
        [void]$lines.Add("## Подсистемы верхнего уровня ($($Info.Subsystems.Count))")
        [void]$lines.Add('')
        foreach ($s in $Info.Subsystems) { [void]$lines.Add("- $s") }
        [void]$lines.Add('')
    }

    if ($Info.Counts.Count -gt 0) {
        [void]$lines.Add('## Состав метаданных')
        [void]$lines.Add('')
        foreach ($k in $Info.Counts.Keys) { [void]$lines.Add("- ${k}: $($Info.Counts[$k])") }
        [void]$lines.Add('')
    }

    [void]$lines.Add('## Соглашения и ограничения')
    [void]$lines.Add('')
    [void]$lines.Add('- Язык платформы: 1С (BSL); комментарии и UI-строки — на русском')
    [void]$lines.Add('- Стандарты ИТС, расширенные правилами проекта (см. `AGENTS.md` и каталог on-demand правил активного инструмента)')
    [void]$lines.Add('- Запрет на тернарный оператор `?(...)`, `Сообщить()`, обращение к реквизитам через точку')
    [void]$lines.Add('- Перед написанием кода — поиск по `templatesearch` / `codesearch` / `search_code`')
    [void]$lines.Add('- После написания кода — `syntaxcheck` → `check_1c_code` → `review_1c_code` (≤ 3 раза за цикл)')
    [void]$lines.Add('- Полный список запретов и стандартов — `AGENTS.md`, раздел *Forbidden Calls and Constructs*')
    return ($lines -join "`n") + "`n"
}

function Invoke-OpenSpecProjectMd {
    param(
        [string]$Root,
        [System.Collections.IDictionary]$Manifest
    )
    $rel = 'openspec/project.md'
    $info = Get-1cProjectInfo -Root $Root

    if (-not $info.Detected) {
        Write-Info '  OpenSpec project.md: 1С-сигналов не найдено (нет Configuration.xml) — пропуск'
        return
    }

    if ($Manifest.files.Contains($rel)) {
        $existing = $Manifest.files[$rel]
        if ($existing -and $existing.userModified) {
            Write-Info '  OpenSpec project.md: оставлен без изменений (userModified)'
            return
        }
    }

    $abs = Join-Path $Root $rel
    $parent = Split-Path -Parent $abs
    if ($parent -and -not (Test-Path $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }

    $content = Format-1cProjectMd -Info $info
    Write-TextFile -Path $abs -Content $content
    $hash = Get-FileSha256 $abs
    $Manifest.files[$rel] = [ordered]@{
        source        = '<auto-generated:1c-rules>'
        installedHash = $hash
    }

    if (-not $Manifest.integrations) { $Manifest.integrations = [ordered]@{} }
    if (-not $Manifest.integrations.Contains('openspec')) {
        $Manifest.integrations['openspec'] = [ordered]@{ detected = $false; files = @() }
    }
    $Manifest.integrations['openspec']['projectMdGenerated'] = $true

    $summaryParts = @()
    if ($info.Synonym) { $summaryParts += $info.Synonym }
    elseif ($info.Name) { $summaryParts += $info.Name }
    if ($info.PlatformVersion) { $summaryParts += "8.3.x: $($info.PlatformVersion)" }
    if ($info.BspDetected) {
        $bspTag = 'БСП'
        if ($info.BspVersion) { $bspTag += " $($info.BspVersion)" }
        $summaryParts += $bspTag
    }
    if ($info.FormMode) { $summaryParts += "формы: $($info.FormMode)" }
    if ($info.IsExtension) { $summaryParts += 'CFE' }
    Write-Info ('  OpenSpec project.md: ' + ($summaryParts -join ' | '))
}

# ============================================================================
# SECTION 10: PLACE PHASE
# ============================================================================

function Get-AdapterForTool {
    param(
        [string]$Root,
        [string]$Tool
    )
    $path = Join-Path $Root "adapters/$Tool.yaml"
    if (-not (Test-Path $path)) {
        throw "Adapter not found: $path"
    }
    return (ConvertFrom-AdapterYaml $path)
}

function Resolve-CopyToPath {
    param(
        [string]$Template,
        [string]$Name
    )
    $p = $Template -replace '\{name\}', $Name
    if ($p.StartsWith('~/')) {
        $userHome = [Environment]::GetFolderPath('UserProfile')
        $tail = $p.Substring(2).Replace('/', [System.IO.Path]::DirectorySeparatorChar)
        $p = [System.IO.Path]::Combine($userHome, $tail)
    }
    return $p
}

# Decide on the workflow and its full text together, before writing either.
# Update already compared hashes and resolved keep/take. Re-init, add and
# packs add place directly, so detect local edits here on those paths.
function Test-WorkflowPlacement {
    param($Root, $Manifest, $Tool, $Workflow, $FullText, $NeedsFullText)
    $keep = $false
    foreach ($rel in @($Workflow, $FullText)) {
        if (-not $Manifest.files.Contains($rel) -and $script:PreviousFiles.Contains($rel)) {
            $Manifest.files[$rel] = $script:PreviousFiles[$rel]
        }
        $entry = $Manifest.files[$rel]
        if ($rel -eq $FullText -and -not $NeedsFullText -and -not $entry) { continue }
        $abs = Join-Path $Root $rel
        $exists = Test-Path -LiteralPath $abs
        if (-not $entry) {
            if (-not $exists) { continue }
            if ($rel -notin $Manifest.foreignFiles[$Tool]) {
                $Manifest.foreignFiles[$Tool] = @($Manifest.foreignFiles[$Tool]) + $rel
            }
            Write-Warn "  [$Tool] Пропускаю $Workflow — файл $rel не принадлежит установщику."
            $keep = $true
            continue
        }
        if (Test-ForcePath $rel) { continue }
        if ($exists -and -not $script:PreviousFiles.Contains($rel) -and (Get-FileSha256 $abs) -ne $entry.installedHash) {
            $entry['userModified'] = $true
        }
        if ($entry.userModified) {
            Write-Warn "  [$Tool] Сохраняю $Workflow вместе с полным текстом — изменён $rel."
            $keep = $true
        }
    }
    return (-not $keep)
}

# Places one command file through the adapter `commands` section. Shared by
# the core content/commands loop and by optional packs that ship commands, so
# a pack command gets the same per-tool shape (Codex skill, Claude Code
# frontmatter, user-scope warning) as a core one.
function Invoke-PlaceCommandFile {
    param(
        [string]$Root,
        [string]$SourceRoot,
        [string]$SourcePath,
        [string]$ContentSource,
        [string]$CopyTpl,
        $FmOps,
        [string]$Mode,
        [System.Collections.IDictionary]$Manifest,
        [string]$Tool,
        [hashtable]$Layouts,
        # `commands.maxChars` / `commands.fullTextTo`: a client that caps a
        # command file (Windsurf / Devin Desktop workflows, 12 000 characters)
        # gets a longer command as a short stub; the full text goes to
        # `fullTextTo`, outside the client's auto-discovered folders.
        [int]$MaxChars = 0,
        [string]$FullTextTpl = ''
    )
    $parts = Split-FrontmatterAndBody (Read-TextFile $SourcePath)
    $name = [System.IO.Path]::GetFileNameWithoutExtension($SourcePath)
    if ($Mode -eq 'skill') {
        $skillName = Get-CommandSkillName -SourceRoot $SourceRoot -Name $name
        $targetRaw = Resolve-CopyToPath $CopyTpl $skillName
        $skillDir = Split-Path -Parent $targetRaw
        if (Test-ForeignSkillDir -Root $Root -TargetDir $skillDir -Manifest $Manifest) { return }
        Invoke-PlaceArtifactFile -Root $Root -SourcePath $SourcePath `
            -TargetRel $targetRaw -SourceFm $parts.Frontmatter -SourceBody $parts.Body `
            -FrontmatterOps $FmOps -Mode $Mode `
            -Manifest $Manifest -ContentSource $ContentSource -OwnerTool $Tool -Layouts $Layouts
        if ($parts.Frontmatter -and [string]$parts.Frontmatter['userOnly'] -eq 'True') {
            # Codex: no implicit invocation of a service command.
            Invoke-PlaceArtifactFile -Root $Root -SourcePath $SourcePath `
                -TargetRel ($skillDir.Replace('\', '/') + '/agents/openai.yaml') `
                -SourceBody "policy:`n  allow_implicit_invocation: false`n" -Mode 'generated' `
                -Manifest $Manifest -ContentSource $ContentSource -OwnerTool $Tool -Layouts $Layouts
        }
        return
    }
    $targetRaw = Resolve-CopyToPath $CopyTpl $name
    if ($MaxChars -gt 0 -and $FullTextTpl -and $Mode -eq 'transform') {
        $fullRel = (Resolve-CopyToPath $FullTextTpl $name).Replace('\', '/')
        $rendered = Format-TransformedArtifact -SourceFm $parts.Frontmatter -SourceBody $parts.Body `
            -FrontmatterOps $FmOps -Layouts $Layouts
        $wrapped = $rendered.Length -gt $MaxChars
        if (-not (Test-WorkflowPlacement $Root $Manifest $Tool $targetRaw $fullRel $wrapped)) { return }
        if ($wrapped) {
            $stubBody = "# /$name`n`n" +
                "The full text of this workflow is longer than the client's $MaxChars-character workflow limit, so it is installed as ``$fullRel``.`n`n" +
                "Read ``$fullRel`` in full now and follow it exactly as the ``/$name`` workflow, applying the arguments the user gave with ``/$name``.`n"
            $stub = Format-TransformedArtifact -SourceFm $parts.Frontmatter -SourceBody $stubBody `
                -FrontmatterOps $FmOps -Layouts $Layouts
            if ($stub.Length -gt $MaxChars) {
                # Keep a valid description even if the original alone fills the workflow.
                $stub = (Format-Frontmatter @{ description = "Run /$name" }) + "`n" + $stubBody
            }
            if ($stub.Length -gt $MaxChars) { throw "Обёртка $targetRaw длиннее $MaxChars символов." }
            Invoke-PlaceArtifactFile -Root $Root -SourcePath $SourcePath `
                -TargetRel $fullRel -SourceBody $rendered -Mode 'generated' `
                -Manifest $Manifest -ContentSource $ContentSource -OwnerTool $Tool -Layouts $Layouts
            $rendered = $stub
        }
        Invoke-PlaceArtifactFile -Root $Root -SourcePath $SourcePath `
            -TargetRel $targetRaw -SourceBody $rendered -Mode 'generated' `
            -Manifest $Manifest -ContentSource $ContentSource -OwnerTool $Tool -Layouts $Layouts
        # Retire a managed companion only after replacing the workflow that references it.
        if (-not $wrapped -and $Manifest.files.Contains($fullRel)) {
            $fullAbs = Join-Path $Root $fullRel
            if (Test-Path -LiteralPath $fullAbs) { Remove-Item -LiteralPath $fullAbs -Force }
            [void]$Manifest.files.Remove($fullRel)
        }
        return
    }
    Invoke-PlaceArtifactFile -Root $Root -SourcePath $SourcePath `
        -TargetRel $targetRaw -SourceFm $parts.Frontmatter -SourceBody $parts.Body `
        -FrontmatterOps $FmOps -Mode $Mode `
        -Manifest $Manifest -ContentSource $ContentSource -OwnerTool $Tool -Layouts $Layouts
    # A target starting with ~/ is the user's home: shared across projects.
    if ($CopyTpl.StartsWith('~/')) {
        Write-Warn "  command written to user scope: $targetRaw (shared across projects)"
    }
}

# The skill name a command gets under `commands.mode: skill` (Codex). A command
# named like a source skill (`caveman`) cannot share that skill's directory,
# so it is installed as `<name>-command`; every other command keeps its name.
function Get-CommandSkillName {
    param(
        [string]$SourceRoot,
        [string]$Name
    )
    if ($SourceRoot -and (Test-Path -LiteralPath (Join-Path $SourceRoot "content/skills/$Name/SKILL.md"))) {
        return "$Name-command"
    }
    return $Name
}

# `SKILL.md` text for a command placed as an agent skill. A skill carries only
# `name` and `description`; the argument hint and the explicit-only marker of
# a `userOnly` command go into the text, so a host without `agents/openai.yaml`
# still sees them, and `$ARGUMENTS` is explained instead of expanded.
function Format-CommandSkill {
    param(
        [string]$Name,
        [string]$CommandName,
        [System.Collections.IDictionary]$SourceFm,
        [string]$Body
    )
    $fm = [ordered]@{ name = $Name }
    if ($SourceFm -and $SourceFm.Contains('description')) { $fm['description'] = [string]$SourceFm['description'] }
    $notes = @("The ``/$CommandName`` command as the skill ``$Name`` (in Codex: ``$" + $Name + "``). Another ``/<command>`` named below is the skill of that name.")
    $hint = if ($SourceFm -and $SourceFm.Contains('argumentHint')) { [string]$SourceFm['argumentHint'] } else { '' }
    if ($hint) { $notes += "Arguments: ``$hint`` — the text the user writes after invoking this skill." }
    if ($Body -match '\$ARGUMENTS') { $notes += '`$ARGUMENTS` below means those arguments (empty when none were given).' }
    if ($SourceFm -and $SourceFm.Contains('userOnly') -and [string]$SourceFm['userOnly'] -eq 'True') {
        $notes += 'Run only when the user invokes this skill explicitly; never start it on your own.'
    }
    $text = (Format-Frontmatter $fm) + "`n`n" + (($notes | ForEach-Object { "> $_" }) -join "`n>`n") + "`n"
    return $text + $Body
}

# A skill directory under a shared, cross-tool root (`.agents/skills/`) that
# holds files none of which this installer placed belongs to the user or to
# another tool: it is kept, not overwritten (AGENT-INSTALL.md → Confirm before
# destructive actions). -Force / -ForcePaths on the directory takes it over.
function Test-ForeignSkillDir {
    param(
        [string]$Root,
        [string]$TargetDir,
        [System.Collections.IDictionary]$Manifest
    )
    $rel = ($TargetDir -replace '[\\/]+$', '').Replace('\', '/')
    if (-not $rel.StartsWith('.agents/skills/')) { return $false }
    $abs = Join-Path $Root $rel
    if (-not (Test-Path -LiteralPath $abs)) { return $false }
    if (Test-ForcePath "$rel/SKILL.md") { return $false }
    $files = @(Get-ChildItem -LiteralPath $abs -Recurse -File -ErrorAction SilentlyContinue)
    if ($files.Count -eq 0) { return $false }
    foreach ($f in $files) {
        $key = "$rel/" + (Get-InstallerRelativePath -BasePath (Resolve-InstallerExistingPath $abs) -ChildPath $f.FullName)
        if ($Manifest.files.Contains($key) -or $script:PreviousFiles.Contains($key)) { return $false }
    }
    Write-Warn "  $rel exists and was not installed by 1c-rules — kept as is (-ForcePaths '$rel/*' replaces it)"
    return $true
}

# Resolve a manifest key (relative or already-absolute) to an absolute filesystem
# path. Manifest keys for adapters whose `copyTo` starts with `~/` (no current
# adapter; Codex `commands` before they became skills, see
# Remove-LegacyCodexArtifacts) are stored as absolute paths by `Invoke-PlaceArtifactFile`;
# every other key is project-relative. Iteration over `$manifest.files.Keys`
# must go through this helper instead of `Join-Path $Root $rel`, otherwise
# absolute keys turn into garbage like `C:\Project\C:\Users\...` and Test-Path
# falsely reports the files as missing.
function Resolve-ManifestPath {
    param(
        [string]$Root,
        [string]$Rel
    )
    if ([System.IO.Path]::IsPathRooted($Rel)) { return $Rel }
    return (Join-Path $Root $Rel)
}

# Decide whether a drifted (user-modified) target should be overwritten with
# the shipped version on `update`. Driven by the global -Force / -ForcePaths
# switches. -Force with no -ForcePaths forces every path; -ForcePaths narrows
# the force to paths matching one of the patterns (exact match or `*`/`?`
# wildcard via -like). Used uniformly by the artefact, MCP, entry, and skill
# placement paths so the overwrite contract is identical everywhere.
function ConvertTo-ForcePathPattern {
    # One -ForcePaths item in the form manifest keys use: forward slashes,
    # project-relative, no leading `./`. A path outside the project is returned
    # as given (user-scope keys are absolute).
    param(
        [string]$Pattern,
        [string]$Root
    )
    $p = ([string]$Pattern).Trim().Trim('"', "'").Replace('\', '/')
    if (-not $p) { return '' }
    $base = ([string]$Root).Replace('\', '/').TrimEnd('/') + '/'
    if ($base -ne '/' -and $p.StartsWith($base, [StringComparison]::OrdinalIgnoreCase)) { $p = $p.Substring($base.Length) }
    while ($p.StartsWith('./')) { $p = $p.Substring(2) }
    return $p
}

function Resolve-ForcePathList {
    # `powershell -File` does not split `a,b` into an array, so every element is
    # split here. An explicit list that comes out empty is an error: treating it
    # as "no list" would turn `-Force -ForcePaths ","` into "force everything".
    param(
        [string[]]$Paths,
        [string]$Root
    )
    $result = @()
    foreach ($item in @($Paths)) {
        foreach ($part in ([string]$item).Split(',')) {
            $p = ConvertTo-ForcePathPattern -Pattern $part -Root $Root
            if ($p -and $result -notcontains $p) { $result += $p }
        }
    }
    if ($result.Count -eq 0) { throw '-ForcePaths is given but names no path.' }
    return , $result
}

function Get-UnmatchedForcePaths {
    # Patterns of -ForcePaths that match none of the given project-relative
    # paths: a typo or a wrong separator must not look like a done overwrite.
    param([string[]]$KnownPaths)
    $unmatched = @()
    foreach ($pat in @($script:ForcePaths)) {
        if (-not $pat) { continue }
        $hit = $false
        foreach ($known in @($KnownPaths)) {
            if (([string]$known).Replace('\', '/') -like $pat) { $hit = $true; break }
        }
        if (-not $hit) { $unmatched += $pat }
    }
    return , $unmatched
}

function Test-ForcePath {
    param([string]$Rel)
    # -ForcePaths implies -Force for the listed paths (per the documented
    # contract), so a bare `update -ForcePaths <path>` works without -Force.
    $hasPaths = ($script:ForcePaths -and $script:ForcePaths.Count -gt 0)
    if (-not $script:Force -and -not $hasPaths) { return $false }
    if (-not $hasPaths) { return $true }
    $norm = ([string]$Rel).Replace('\', '/')
    foreach ($pat in $script:ForcePaths) {
        if (-not $pat) { continue }
        # Patterns are already in manifest form (Resolve-ForcePathList).
        if ($norm -like $pat) { return $true }
    }
    return $false
}

function Merge-ManifestOwners {
    param(
        [System.Collections.IDictionary]$Entry,
        [string]$OwnerTool
    )
    $owners = @()
    if ($Entry -and $Entry.Contains('owners')) {
        $owners += @($Entry['owners'])
    }
    elseif ($Entry -and $Entry.Contains('ownerTool') -and $Entry['ownerTool']) {
        # Compatibility with short-lived manifests that used a singular field.
        $owners += [string]$Entry['ownerTool']
    }
    if ($OwnerTool) { $owners += $OwnerTool }
    return @($owners | Where-Object { $_ } | Select-Object -Unique)
}

function Invoke-PlaceArtifactFile {
    param(
        [string]$Root,
        [string]$SourcePath,
        [string]$TargetRel,
        [System.Collections.IDictionary]$SourceFm,
        [string]$SourceBody,
        [System.Collections.IDictionary]$FrontmatterOps,
        [string]$Mode,
        [string]$Template,
        [System.Collections.IDictionary]$Manifest,
        [string]$ContentSource,
        [string]$OwnerTool,
        [System.Collections.IDictionary]$Layouts
    )
    # Respect user modifications: if manifest marks this path as userModified,
    # keep the user's edits and leave the manifest entry unchanged — unless the
    # user asked to force this path (-Force / -ForcePaths), in which case fall
    # through and overwrite with the shipped version.
    if ($Manifest -and $Manifest.files -and $Manifest.files.Contains($TargetRel)) {
        $existing = $Manifest.files[$TargetRel]
        if ($existing -and $existing.userModified -and -not (Test-ForcePath $TargetRel)) {
            $existing['owners'] = @(Merge-ManifestOwners -Entry $existing -OwnerTool $OwnerTool)
            return
        }
    }
    if ([System.IO.Path]::IsPathRooted($TargetRel)) {
        $absTarget = $TargetRel
    }
    else {
        $absTarget = Join-Path $Root $TargetRel
    }
    if ($Mode -eq 'rebuild-toml') {
        $SourceBody = Convert-AgentsMdPaths -Text $SourceBody -Layouts $Layouts
        $rendered = Invoke-CodexAgentTemplate -Template $Template -Fm $SourceFm -Body $SourceBody
        Write-TextFile -Path $absTarget -Content $rendered
    }
    elseif ($Mode -eq 'verbatim') {
        $parentDir = Split-Path -Parent $absTarget
        if ($parentDir -and -not (Test-Path $parentDir)) {
            New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
        }
        if ([IO.Path]::GetExtension($SourcePath) -ieq '.md') {
            $rendered = Convert-AgentsMdPaths -Text (Read-TextFile $SourcePath) -Layouts $Layouts
            Write-TextFile -Path $absTarget -Content $rendered
        }
        else { Copy-Item -LiteralPath $SourcePath -Destination $absTarget -Force }
    }
    elseif ($Mode -eq 'skill') {
        # A command placed as an agent skill: `<skills>/<skill>/SKILL.md`, the
        # skill named after its directory.
        $skillName = Split-Path -Leaf (Split-Path -Parent $absTarget)
        $full = Format-CommandSkill -Name $skillName -CommandName ([IO.Path]::GetFileNameWithoutExtension($SourcePath)) `
            -SourceFm $SourceFm -Body $SourceBody
        Write-TextFile -Path $absTarget -Content (Convert-AgentsMdPaths -Text $full -Layouts $Layouts)
    }
    elseif ($Mode -eq 'generated') {
        # Text the installer composed itself (a skill's `agents/openai.yaml`).
        Write-TextFile -Path $absTarget -Content $SourceBody
    }
    else {
        $full = Format-TransformedArtifact -SourceFm $SourceFm -SourceBody $SourceBody `
            -FrontmatterOps $FrontmatterOps -Layouts $Layouts
        Write-TextFile -Path $absTarget -Content $full
    }
    $hash = Get-FileSha256 $absTarget
    $previousEntry = if ($Manifest.files.Contains($TargetRel)) { $Manifest.files[$TargetRel] } else { $null }
    $entry = [ordered]@{
        source        = $ContentSource
        installedHash = $hash
    }
    $stamp = Get-SourceFileStamp $SourcePath
    if ($stamp) { $entry['sourceHash'] = $stamp }
    $owners = @(Merge-ManifestOwners -Entry $previousEntry -OwnerTool $OwnerTool)
    if ($owners.Count -gt 0) { $entry['owners'] = $owners }
    $Manifest.files[$TargetRel] = $entry
}

# Text of an artefact placed in the default `transform` mode: adapter
# frontmatter operations, then source paths rewritten to installed ones.
function Format-TransformedArtifact {
    param(
        [System.Collections.IDictionary]$SourceFm,
        [string]$SourceBody,
        $FrontmatterOps,
        [System.Collections.IDictionary]$Layouts
    )
    $fmText = Format-Frontmatter (Invoke-FrontmatterOps -Source $SourceFm -Ops $FrontmatterOps)
    $full = if ($fmText) { $fmText + "`n" + $SourceBody } else { $SourceBody }
    return (Convert-AgentsMdPaths -Text $full -Layouts $Layouts)
}

function Invoke-PlaceSkill {
    # Per-file sync of a skill directory. Earlier versions wiped the whole
    # target dir (`Remove-Item -Recurse`) and re-copied, which silently
    # destroyed any user edit inside `<skills>/<name>/` on every update. Now
    # each file follows the same userModified contract as other artefacts:
    #   - a file flagged userModified by a prior `update` is preserved
    #     (unless -Force / -ForcePaths targets it);
    #   - files removed from the source are pruned from disk and manifest,
    #     except user-modified ones, so stale shipped files do not linger.
    param(
        [string]$Root,
        [string]$SourceDir,
        [string]$TargetDir,
        [System.Collections.IDictionary]$Manifest,
        [string]$ContentSource,
        [string]$OwnerTool,
        [System.Collections.IDictionary]$Layouts
    )
    $absTarget = Join-Path $Root $TargetDir
    $srcFull = Resolve-InstallerExistingPath $SourceDir
    $targetRelBase = ($TargetDir -replace '[\\/]+$', '').Replace('\', '/')
    if (Test-ForeignSkillDir -Root $Root -TargetDir $TargetDir -Manifest $Manifest) { return }
    if (-not (Test-Path $absTarget)) {
        New-Item -ItemType Directory -Force -Path $absTarget | Out-Null
    }

    # Local dependencies and bytecode are not part of a skill. Match within
    # the skill so a checkout under a package directory still works.
    $sourceRels = @{}
    foreach ($sf in Get-ChildItem -Recurse -File -Path $srcFull) {
        $relWithin = Get-InstallerRelativePath -BasePath $srcFull -ChildPath $sf.FullName
        if ($relWithin -match '(^|/)(__pycache__|node_modules)/' -or $sf.Extension -eq '.pyc') { continue }
        $sourceRels[$relWithin] = $true
        $key = "$targetRelBase/$relWithin"
        if ($Manifest.files.Contains($key)) {
            $skEntry = $Manifest.files[$key]
            if ($skEntry -and $skEntry.userModified -and -not (Test-ForcePath $key)) {
                $skEntry['owners'] = @(Merge-ManifestOwners -Entry $skEntry -OwnerTool $OwnerTool)
                continue
            }
        }
        $destFull = Join-Path $absTarget $relWithin
        $destDir = Split-Path -Parent $destFull
        if ($destDir -and -not (Test-Path $destDir)) {
            New-Item -ItemType Directory -Force -Path $destDir | Out-Null
        }
        if ($sf.Extension -ieq '.md') {
            $rendered = Convert-AgentsMdPaths -Text (Read-TextFile $sf.FullName) -Layouts $Layouts
            Write-TextFile -Path $destFull -Content $rendered
        }
        else { Copy-Item -LiteralPath $sf.FullName -Destination $destFull -Force }
        $previousEntry = if ($Manifest.files.Contains($key)) { $Manifest.files[$key] } else { $null }
        $entry = [ordered]@{
            source        = $ContentSource
            installedHash = (Get-FileSha256 $destFull)
        }
        $stamp = Get-SourceFileStamp $sf.FullName
        if ($stamp) { $entry['sourceHash'] = $stamp }
        $owners = @(Merge-ManifestOwners -Entry $previousEntry -OwnerTool $OwnerTool)
        if ($owners.Count -gt 0) { $entry['owners'] = $owners }
        $Manifest.files[$key] = $entry
    }

    # 2) Prune files that are no longer shipped, keeping user-modified ones.
    $absTargetFull = Resolve-InstallerExistingPath $absTarget
    foreach ($ef in Get-ChildItem -Recurse -File -Path $absTargetFull) {
        $relWithin = Get-InstallerRelativePath -BasePath $absTargetFull -ChildPath $ef.FullName
        if ($sourceRels.Contains($relWithin)) { continue }
        $key = "$targetRelBase/$relWithin"
        if ($Manifest.files.Contains($key)) {
            $skEntry = $Manifest.files[$key]
            if ($skEntry -and $skEntry.userModified -and -not (Test-ForcePath $key)) { continue }
            [void]$Manifest.files.Remove($key)
            Remove-Item -Path $ef.FullName -Force -ErrorAction SilentlyContinue
            continue
        }
        # Not currently tracked. Only delete it if WE shipped it in a previous
        # version (recorded in PreviousFiles before the prune); a file the user
        # placed into the skill dir themselves is never tracked and is kept.
        if ($script:PreviousFiles.Contains($key)) {
            Remove-Item -Path $ef.FullName -Force -ErrorAction SilentlyContinue
        }
    }
}

# ============================================================================
# SECTION 7b: SUBAGENT MODEL TIERS
# ============================================================================
#
# Source agent files in content/agents/*.md declare an abstract `modelTier`
# (coding | analysis | light) instead of a concrete model name. The concrete
# model per tier is a project setting in .dev.env:
#   SUBAGENT_MODEL_CODING   — code / metadata authorship, architecture design
#                             (1c-developer, 1c-metadata-manager, 1c-architect,
#                             1c-performance-optimizer, 1c-refactoring);
#   SUBAGENT_MODEL_ANALYSIS — planning / analysis / review / testing / docs
#                             (1c-planner, 1c-analytic, 1c-arch-reviewer,
#                             1c-code-reviewer, 1c-doc-writer, 1c-tester);
#   SUBAGENT_MODEL_LIGHT    — small bounded read-only tasks: repo scouting /
#                             search / impact lists (1c-explorer).
# All three are DEFAULTED parameters: an empty value means the model field is
# omitted from the installed agent file and the AI client uses its default
# model. The install never blocks on them.
# On first init (no .dev.env yet) the values are asked interactively once
# during agent placement (a benchmark-based profile picker, see
# Read-SubagentModelProfile) and persisted into the rendered .dev.env by
# Place-DevEnv. On update they are read from the existing .dev.env silently.

$script:ModelTierKeys = [ordered]@{ coding = 'SUBAGENT_MODEL_CODING'; analysis = 'SUBAGENT_MODEL_ANALYSIS'; light = 'SUBAGENT_MODEL_LIGHT' }
$script:ModelTierValues = $null

# Recommended model profiles derived from the 1C benchmark
# (https://vibecoding1c.ru/bench, results of 07.12.2026). Slugs are Grok Build
# (formerly Cursor) model ids as listed by its model picker / `agent models`
# on 08.12.2026; on other AI clients pick the "custom" option and enter the
# client's own slug.
$script:SubagentModelProfiles = [ordered]@{
    balanced = [ordered]@{ coding = 'grok-4.7-high';                analysis = 'deepseek-v41-flash-1017-max'; light = 'composer-2.5-fast' }
    economy  = [ordered]@{ coding = 'deepseek-v41-flash-1017-max';  analysis = 'deepseek-v41-flash-1017-max'; light = 'composer-2.5-fast' }
    quality  = [ordered]@{ coding = 'claude-opus-5-5-high';         analysis = 'gpt-6.2-astra-high';          light = 'grok-4.7-high-fast' }
}

function Read-SubagentModelProfile {
    # Interactive picker for subagent model tiers. Offers benchmark-based
    # profiles (vibecoding1c.ru/bench) with a recommended default, an
    # "inherit from parent" option, and a per-tier custom entry. Returns an
    # ordered hashtable tier -> model ('' = inherit / AI client default).
    $b = $script:SubagentModelProfiles['balanced']
    $e = $script:SubagentModelProfiles['economy']
    $q = $script:SubagentModelProfiles['quality']
    Write-Info ''
    Write-Info '  Модели субагентов — рекомендации по бенчу https://vibecoding1c.ru/bench (слаги для Grok Build, бывший Cursor):'
    Write-Info "    [1] Сбалансированный (реком.): coding=$($b.coding), analysis=$($b.analysis), light=$($b.light)"
    Write-Info "    [2] Экономия: coding/analysis=$($e.coding), light=$($e.light)"
    Write-Info "    [3] Качество: coding=$($q.coding), analysis=$($q.analysis), light=$($q.light)"
    Write-Info '    [4] Наследовать от родителя (модель AI-клиента по умолчанию)'
    Write-Info '    [5] Настроить вручную (свой слаг на каждый ярус)'
    $choice = Read-Required '  Выбор профиля моделей субагентов' '1'
    switch ($choice) {
        '2' { return [ordered]@{ coding = $e.coding; analysis = $e.analysis; light = $e.light } }
        '3' { return [ordered]@{ coding = $q.coding; analysis = $q.analysis; light = $q.light } }
        '4' { return [ordered]@{ coding = ''; analysis = ''; light = '' } }
        '5' {
            Write-Info '  Введите слаг модели (Enter — наследовать от родителя):'
            return [ordered]@{
                coding   = Read-Required "  SUBAGENT_MODEL_CODING   (код/метаданные/архитектура; реком. $($b.coding))" ''
                analysis = Read-Required "  SUBAGENT_MODEL_ANALYSIS (план/аналитика/ревью/тест/доки; реком. $($b.analysis))" ''
                light    = Read-Required "  SUBAGENT_MODEL_LIGHT    (исследование/поиск/фиксы; реком. $($b.light))" ''
            }
        }
        default { return [ordered]@{ coding = $b.coding; analysis = $b.analysis; light = $b.light } }
    }
}

function Resolve-ModelTiers {
    # Returns an ordered hashtable tier -> concrete model name ('' = client
    # default). Cached for the whole run so the interactive prompt fires once.
    param([string]$Root)
    if ($null -ne $script:ModelTierValues) { return $script:ModelTierValues }
    $vals = [ordered]@{ coding = ''; analysis = ''; light = '' }
    $envPath = Join-Path $Root $script:DevEnvFileName
    if (Test-Path $envPath) {
        $keys = Read-DevEnvKeys -Path $envPath
        foreach ($tier in @($script:ModelTierKeys.Keys)) {
            $k = $script:ModelTierKeys[$tier]
            if ($keys.Contains($k)) { $vals[$tier] = ([string]$keys[$k]).Trim() }
        }
        # Backward compatibility with legacy 2-tier .dev.env files (no
        # SUBAGENT_MODEL_ANALYSIS key): analysis-tier agents keep the previously
        # configured coding model instead of silently dropping to inherit.
        if (-not $vals['analysis'] -and $vals['coding'] -and -not $keys.Contains($script:ModelTierKeys['analysis'])) {
            $vals['analysis'] = $vals['coding']
        }
    }
    elseif (-not $NonInteractive) {
        $picked = Read-SubagentModelProfile
        foreach ($tier in @($vals.Keys)) { $vals[$tier] = [string]$picked[$tier] }
    }
    $anySet = $false
    foreach ($tier in @($vals.Keys)) { if ($vals[$tier]) { $anySet = $true; break } }
    if (-not $anySet) {
        Write-Info '  subagent models not set (SUBAGENT_MODEL_CODING / SUBAGENT_MODEL_ANALYSIS / SUBAGENT_MODEL_LIGHT in .dev.env) — agents will use the AI client default model'
    }
    $script:ModelTierValues = $vals
    return $vals
}

# ----------------------------------------------------------------------------
# Active-model profile of the PARENT agent (AGENT_MODEL in .dev.env)
#
# Not to be confused with SUBAGENT_MODEL_* above: those pick the models the
# SUBAGENTS run on and are stamped into agent files at placement time.
# AGENT_MODEL is a fallback when the parent cannot identify its model.
# All profiles ship as on-demand rules. Only a new .dev.env gets a choice.
# Keep aliases in sync with content/commands/rulesmodel.md.

$script:AgentModelKey = 'AGENT_MODEL'
$script:AgentModelProfiles = [ordered]@{
    opus56  = 'Claude Opus 5.6 / Sonnet 5.6'
    opus5   = 'Claude Opus 5.0'
    sonnet5 = 'Claude Sonnet 5.0'
    fable5  = 'Claude Fable 5 / Mythos 5'
    gpt56   = 'GPT-5.6'
    gpt6    = 'GPT-6 / 6.1 / 6.2 (Astra, Sol, Terra, Luna)'
    gpt63   = 'GPT-6.3 Astra'
    deepseekglmqwen = 'DeepSeek V4 / GLM 5 / Qwen 3.6+ (без VPN)'
}

function Resolve-AgentModelSlug {
    # Normalises a free-form model name to a profile slug from
    # $script:AgentModelProfiles, 'off' or '' for an unknown name.
    param([string]$Raw)

    if ([string]::IsNullOrWhiteSpace($Raw)) { return '' }
    $s = $Raw.Trim().ToLowerInvariant()
    # Russian spellings first (before punctuation is stripped).
    $s = $s -replace 'клод', 'claude' -replace 'опус', 'opus' -replace 'соннет', 'sonnet' `
            -replace 'сонет', 'sonnet' -replace 'фейбл', 'fable' -replace 'фабл', 'fable' `
            -replace 'мифос', 'mythos' -replace 'астра', 'astra' -replace 'гпт', 'gpt' -replace 'опенаи', 'openai' `
            -replace 'дипсик', 'deepseek' -replace 'глм', 'glm' -replace 'квен', 'qwen'
    if ($s -eq 'off') { return 'off' }
    # Remove known decorations only. Preserve the minor version and tier:
    # a future id containing 'gpt6' or 'astra' is not a supported model.
    $s = $s -replace '^.*[\\/]','' -replace '^((global|us|eu|apac)\.)?anthropic\.(?=claude-)','' -replace '^(openai|anthropic)[ _-]*',''
    $s = $s -replace '([ #_-](thinking|low|medium|high|xhigh|max|fast|\d{4}-\d{2}-\d{2}|\d{4}\.\d{2}\.\d{2}|\d{8}))+$',''
    # Keep version boundaries: gpt63 is a slug, gpt-6.3 is a model, gpt-63 is neither.
    $s = $s -replace '\s+|[._‐‑–]', '-'

    foreach ($slug in @($script:AgentModelProfiles.Keys)) {
        if ($s -eq $slug) { return $slug }
    }
    if ($s -match '^(gpt-?6-3(-?astra)?|astra-?6-3)$') { return 'gpt63' }
    if ($s -match '^(gpt-?6(-[012])?(-?(astra|sol|terra|luna))?|astra-?6(-[012])?)$') { return 'gpt6' }
    if ($s -match '^gpt-?5-6(-?(sol|terra|luna))?$') { return 'gpt56' }
    if ($s -match '^(claude-?)?(fable|mythos)-?5(-[012])?$') { return 'fable5' }
    if ($s -match '^(claude-?)?(opus|sonnet)-?5-6$') { return 'opus56' }
    if ($s -match '^(claude-?)?opus-?5(-0)?$') { return 'opus5' }
    if ($s -match '^(claude-?)?sonnet-?5(-0)?$') { return 'sonnet5' }
    # Bare families select the shared profile. Match explicit versions in full,
    # including the V4.1 Flash snapshot used in the subagent presets.
    if ($s -match '^deepseek(-?(v?4(-?(pro|flash))?|v?4-1-?flash|v41-flash-1017|flash))?$') { return 'deepseekglmqwen' }
    if ($s -match '^glm(-?(5(-[1-4])?(-?flash)?|latest))?$') { return 'deepseekglmqwen' }
    if ($s -match '^qwen(-?((3-[6-8]|4)(-?(max|plus|flash))?|4-35b-a3b|latest))?$') { return 'deepseekglmqwen' }
    return ''
}

function Read-AgentModelChoice {
    # Interactive picker for AGENT_MODEL. Returns a slug or '' (no profile).
    if ($NonInteractive) { return '' }
    Write-Info ''
    Write-Info '  Профиль правил на случай, если агент не определит свою модель (модель клиента не меняется):'
    Write-Info '    [1] Claude Opus 5.0             (opus5)'
    Write-Info '    [2] Claude Sonnet 5.0           (sonnet5)'
    Write-Info '    [3] Claude Fable 5 / Mythos 5   (fable5)'
    Write-Info '    [4] GPT-5.6                     (gpt56)'
    Write-Info '    [5] GPT-6 / 6.1 / 6.2           (gpt6: Astra, Sol, Terra, Luna)'
    Write-Info '    [6] DeepSeek / GLM / Qwen       (deepseekglmqwen: модели без VPN)'
    Write-Info '    [7] другая модель / не задавать (агент сам применит профиль своей модели, если он есть)'
    Write-Info '    [8] ввести название модели или off (выключить профили)'
    Write-Info '    [9] GPT-6.3 Astra               (gpt63)'
    Write-Info '    [10] Claude Opus 5.6 / Sonnet 5.6 (opus56)'
    $choice = Read-Required '  Выбор модели головного агента' '7'
    switch ($choice) {
        '1' { return 'opus5' }
        '2' { return 'sonnet5' }
        '3' { return 'fable5' }
        '4' { return 'gpt56' }
        '5' { return 'gpt6' }
        '6' { return 'deepseekglmqwen' }
        '9' { return 'gpt63' }
        '10' { return 'opus56' }
        '8' { return Resolve-RequestedAgentModel -Raw (Read-Required '  Название модели или off (Enter — не задавать)' '') }
        default { return '' }
    }
}

function Resolve-RequestedAgentModel {
    param([string]$Raw)
    $slug = Resolve-AgentModelSlug -Raw $Raw
    if (-not $slug -and $Raw) {
        Write-Warn "  модель '$Raw' не распознана — AGENT_MODEL останется пустым (сменить позже: /rulesmodel)"
    }
    return $slug
}

function Resolve-AgentModelTier {
    # Replaces the abstract `modelTier` key in an agent's frontmatter with the
    # concrete `modelHint` consumed by the adapters' keep/rename ops (and by
    # the Codex rebuild-toml template). When the tier is unknown or its model
    # is not configured, the key is removed and no model is emitted — the AI
    # client falls back to its default model.
    param(
        [System.Collections.IDictionary]$Frontmatter,
        [string]$Root
    )
    if (-not $Frontmatter -or -not $Frontmatter.Contains('modelTier')) { return $Frontmatter }
    $tiers = Resolve-ModelTiers -Root $Root
    $tier = ([string]$Frontmatter['modelTier']).Trim().ToLowerInvariant()
    $model = if ($tiers.Contains($tier)) { [string]$tiers[$tier] } else { '' }
    $result = [ordered]@{}
    foreach ($k in $Frontmatter.Keys) {
        if ($k -eq 'modelTier') {
            if ($model) { $result['modelHint'] = $model }
            continue
        }
        $result[$k] = $Frontmatter[$k]
    }
    return $result
}

function Invoke-PlacePhase {
    param(
        [string]$Root,
        [string]$SourceRoot,
        [string[]]$ActiveTools,
        [hashtable]$Adapters,
        [System.Collections.IDictionary]$Manifest
    )
    # `add` places only the new client, but its links still use the canonical
    # layout of the complete active tool set, including previously installed tools.
    $canonicalTools = @(@($ActiveTools) + @($Manifest.tools) | Select-Object -Unique)
    $canonicalAdapters = @{}
    foreach ($key in $Adapters.Keys) { $canonicalAdapters[$key] = $Adapters[$key] }
    $missingAdapters = @($canonicalTools | Where-Object { -not $canonicalAdapters.ContainsKey($_) })
    if ($missingAdapters.Count -gt 0) {
        $loadedAdapters = Load-Adapters -SourceRoot $SourceRoot -Tools $missingAdapters
        foreach ($key in $loadedAdapters.Keys) { $canonicalAdapters[$key] = $loadedAdapters[$key] }
    }
    $nativeAdapters = $canonicalAdapters
    $canonicalAdapters = Get-SharedSkillsAdapters -Tools $canonicalTools -Adapters $nativeAdapters
    $layouts = Resolve-CanonicalArtifactLayouts -ActiveTools $canonicalTools -Adapters $canonicalAdapters -SourceRoot $SourceRoot
    # `add -Tool codex` beside an installed reader of `.agents/skills/`: the
    # reader is placed again for its now shared skills and commands only, so it
    # becomes an owner of the copies it reads.
    $sharedOnly = @()
    if ($ActiveTools -contains 'codex') {
        $sharedOnly = @($script:AgentsSkillsReaders | Where-Object { $canonicalTools -contains $_ -and $ActiveTools -notcontains $_ })
    }
    foreach ($tool in @(@($ActiveTools) + $sharedOnly)) {
        $adapter = $canonicalAdapters[$tool]
        $ownSections = $sharedOnly -notcontains $tool
        Write-Info "  [$tool] placing files"

        # rules
        if ($ownSections -and $adapter.rules -and $adapter.rules.copyTo) {
            $copyTpl = $adapter.rules.copyTo
            $fmOps = $adapter.rules.frontmatter
            $mode = if ($adapter.rules.mode) { $adapter.rules.mode } else { 'transform' }
            foreach ($f in Get-ChildItem -File (Join-Path $SourceRoot 'content/rules') -Filter *.md) {
                $parts = Split-FrontmatterAndBody (Read-TextFile $f.FullName)
                $name = [System.IO.Path]::GetFileNameWithoutExtension($f.Name)
                $target = Resolve-CopyToPath $copyTpl $name
                Invoke-PlaceArtifactFile -Root $Root -SourcePath $f.FullName `
                    -TargetRel $target -SourceFm $parts.Frontmatter -SourceBody $parts.Body `
                    -FrontmatterOps $fmOps -Mode $mode `
                    -Manifest $Manifest -ContentSource ("content/rules/" + $f.Name) -OwnerTool $tool -Layouts $layouts
            }
        }

        # agents
        if ($ownSections -and $adapter.agents -and $adapter.agents.copyTo) {
            $copyTpl = $adapter.agents.copyTo
            $fmOps = $adapter.agents.frontmatter
            $mode = if ($adapter.agents.mode) { $adapter.agents.mode } else { 'transform' }
            $template = $adapter.agents.template
            foreach ($f in Get-ChildItem -File (Join-Path $SourceRoot 'content/agents') -Filter *.md) {
                $parts = Split-FrontmatterAndBody (Read-TextFile $f.FullName)
                $agentFm = Resolve-AgentModelTier -Frontmatter $parts.Frontmatter -Root $Root
                $name = [System.IO.Path]::GetFileNameWithoutExtension($f.Name)
                $target = Resolve-CopyToPath $copyTpl $name
                Invoke-PlaceArtifactFile -Root $Root -SourcePath $f.FullName `
                    -TargetRel $target -SourceFm $agentFm -SourceBody $parts.Body `
                    -FrontmatterOps $fmOps -Mode $mode -Template $template `
                    -Manifest $Manifest -ContentSource ("content/agents/" + $f.Name) -OwnerTool $tool -Layouts $layouts
            }
        }

        # commands
        if ($adapter.commands -and $adapter.commands.copyTo) {
            $copyTpl = $adapter.commands.copyTo
            $fmOps = $adapter.commands.frontmatter
            $mode = if ($adapter.commands.mode) { $adapter.commands.mode } else { 'transform' }
            foreach ($f in Get-ChildItem -File (Join-Path $SourceRoot 'content/commands') -Filter *.md) {
                Invoke-PlaceCommandFile -Root $Root -SourceRoot $SourceRoot -SourcePath $f.FullName `
                    -ContentSource ("content/commands/" + $f.Name) -CopyTpl $copyTpl -FmOps $fmOps -Mode $mode `
                    -Manifest $Manifest -Tool $tool -Layouts $layouts `
                    -MaxChars ([int]$adapter.commands.maxChars) -FullTextTpl ([string]$adapter.commands.fullTextTo)
            }
        }

        # skills
        if ($adapter.skills -and $adapter.skills.copyTo) {
            $dirTpl = $adapter.skills.copyTo.TrimEnd('/', '\')
            foreach ($sd in Get-ChildItem -Directory (Join-Path $SourceRoot 'content/skills')) {
                $skillMd = Join-Path $sd.FullName 'SKILL.md'
                if (-not (Test-Path $skillMd)) { continue }
                $name = $sd.Name
                $targetDir = Resolve-CopyToPath $dirTpl $name
                Invoke-PlaceSkill -Root $Root -SourceDir $sd.FullName -TargetDir $targetDir `
                    -Manifest $Manifest -ContentSource ("content/skills/" + $name) -OwnerTool $tool -Layouts $layouts
            }
        }

        # entry (Claude Code CLAUDE.md and similar). This file frequently holds
        # user project context, so it must NOT be clobbered on update. Same
        # contract as AGENTS.md: write only when the file is missing, or it was
        # installed by us and is byte-identical to what we recorded (lets a
        # changed stub template refresh cleanly); otherwise keep the user's
        # file. -Force / -ForcePaths overrides and rewrites the shipped stub.
        if ($ownSections -and $adapter.entry) {
            $etarget = $adapter.entry.target
            $etpl = $adapter.entry.template
            if ($etarget) {
                $eabs = Join-Path $Root $etarget
                $shouldWriteEntry = $false
                if (-not (Test-Path $eabs)) {
                    $shouldWriteEntry = $true
                }
                elseif (Test-ForcePath $etarget) {
                    $shouldWriteEntry = $true
                }
                elseif ($Manifest.files.Contains($etarget)) {
                    $eentry = $Manifest.files[$etarget]
                    if ($eentry -and -not $eentry.userModified -and ((Get-FileSha256 $eabs) -eq $eentry.installedHash)) {
                        $shouldWriteEntry = $true
                    }
                }
                if ($shouldWriteEntry) {
                    Write-TextFile -Path $eabs -Content $etpl
                    $Manifest.files[$etarget] = [ordered]@{
                        source        = 'adapters/' + $tool + '.yaml#entry'
                        installedHash = (Get-FileSha256 $eabs)
                    }
                }
                elseif ((Test-Path $eabs) -and -not $Manifest.files.Contains($etarget)) {
                    # Pre-existing file we did NOT write (user had their own
                    # CLAUDE.md before init). Track it as user-owned so a later
                    # update never mistakes it for our pristine stub and
                    # overwrites it. Recording it as "ours" with its current
                    # hash would do exactly that on the next run.
                    $Manifest.files[$etarget] = [ordered]@{
                        source        = 'adapters/' + $tool + '.yaml#entry'
                        installedHash = (Get-FileSha256 $eabs)
                        userModified  = $true
                    }
                }
                # Skipped but already tracked: leave the manifest entry as-is
                # (preserves userModified and the original installedHash).
            }
        }
    }

    # On-demand rules go to each active tool's rules directory only. The shared
    # `.ai-rules/rules/` mirror is no longer created — `AGENTS.md` references
    # the canonical tool's directory, resolved by `Resolve-CanonicalRulesDir`.

    if ($Manifest -and $Manifest.Contains('packs') -and $Manifest['packs'] -and @($Manifest['packs']).Count -gt 0) {
        Invoke-PlacePacks -Root $Root -SourceRoot $SourceRoot -ActiveTools $ActiveTools `
            -Adapters $canonicalAdapters -Manifest $Manifest -PackIds @($Manifest['packs']) -Layouts $layouts
    }

    Remove-UnsharedSkillCopies -Root $Root -Manifest $Manifest -Tools $canonicalTools -NativeAdapters $nativeAdapters
}

function Read-PacksCatalog {
    param([string]$SourceRoot)
    $path = Join-Path $SourceRoot 'content/packs/packs.json'
    if (-not (Test-Path -LiteralPath $path)) { return @() }
    $raw = Read-TextFile $path
    if ([string]::IsNullOrWhiteSpace($raw)) { return @() }
    $parsed = $raw | ConvertFrom-Json
    if (-not $parsed -or -not $parsed.packs) { return @() }
    return @($parsed.packs)
}

function Resolve-RequestedPacks {
    param(
        [array]$Catalog,
        [string[]]$Requested,
        [string[]]$Existing,
        [switch]$PromptIfInteractive
    )
    if (-not $Catalog -or $Catalog.Count -eq 0) { return @() }
    $validIds = @($Catalog | ForEach-Object { [string]$_.id })

    if ($Requested -and $Requested.Count -gt 0) {
        $norm = @($Requested | ForEach-Object { ([string]$_).Trim().ToLowerInvariant() } | Where-Object { $_ })
        if ($norm -contains 'none') { return @() }
        if ($norm -contains 'all') { return $validIds }
        $unknown = @($norm | Where-Object { $_ -notin $validIds })
        if ($unknown.Count -gt 0) {
            throw "Unknown pack id(s): $($unknown -join ', '). Available: $($validIds -join ', ')"
        }
        return @($norm | Select-Object -Unique)
    }

    if ($Existing -and $Existing.Count -gt 0) {
        return @($Existing | Where-Object { $_ -in $validIds } | Select-Object -Unique)
    }

    if ($PromptIfInteractive -and -not $NonInteractive -and -not $AssumeYes) {
        Write-Info 'Optional 1C domain packs available:'
        foreach ($p in $Catalog) {
            Write-Info "  - $($p.id): $($p.title)"
        }
        $ans = Read-Host "Install domain packs? Enter comma-separated ids, 'all', or press Enter for none [none]"
        if (-not [string]::IsNullOrWhiteSpace($ans)) {
            $picked = @($ans -split ',' | ForEach-Object { $_.Trim().ToLowerInvariant() } | Where-Object { $_ })
            return (Resolve-RequestedPacks -Catalog $Catalog -Requested $picked -Existing @())
        }
    }
    return @()
}

function Invoke-PlacePacks {
    param(
        [string]$Root,
        [string]$SourceRoot,
        [string[]]$ActiveTools,
        [hashtable]$Adapters,
        [System.Collections.IDictionary]$Manifest,
        [string[]]$PackIds,
        [hashtable]$Layouts
    )
    $catalog = Read-PacksCatalog -SourceRoot $SourceRoot
    if ($catalog.Count -eq 0 -or -not $PackIds -or $PackIds.Count -eq 0) { return }

    $byId = @{}
    foreach ($p in $catalog) { $byId[[string]$p.id] = $p }

    foreach ($packId in @($PackIds | Select-Object -Unique)) {
        if (-not $byId.ContainsKey($packId)) {
            Write-Warn "Pack '$packId' not found in source catalog; skipping."
            continue
        }
        $pack = $byId[$packId]
        $packRoot = Join-Path $SourceRoot ("content/packs/" + $packId)
        if (-not (Test-Path -LiteralPath $packRoot)) { continue }
        Write-Info "  [pack:$packId] placing files"

        foreach ($tool in $ActiveTools) {
            $adapter = $Adapters[$tool]
            if (-not $adapter) { continue }

            if ($pack.rules -and $adapter.rules -and $adapter.rules.copyTo) {
                $copyTpl = $adapter.rules.copyTo
                $fmOps = $adapter.rules.frontmatter
                $mode = if ($adapter.rules.mode) { $adapter.rules.mode } else { 'transform' }
                foreach ($relRule in @($pack.rules)) {
                    $srcFile = Join-Path $packRoot $relRule
                    if (-not (Test-Path -LiteralPath $srcFile)) { continue }
                    $parts = Split-FrontmatterAndBody (Read-TextFile $srcFile)
                    $name = [System.IO.Path]::GetFileNameWithoutExtension($srcFile)
                    $target = Resolve-CopyToPath $copyTpl $name
                    $srcKey = ('content/packs/' + $packId + '/' + ($relRule -replace '\\', '/'))
                    Invoke-PlaceArtifactFile -Root $Root -SourcePath $srcFile `
                        -TargetRel $target -SourceFm $parts.Frontmatter -SourceBody $parts.Body `
                        -FrontmatterOps $fmOps -Mode $mode `
                        -Manifest $Manifest -ContentSource $srcKey -OwnerTool $tool -Layouts $Layouts
                }
            }

            if ($pack.commands -and $adapter.commands -and $adapter.commands.copyTo) {
                $cmdMode = if ($adapter.commands.mode) { $adapter.commands.mode } else { 'transform' }
                foreach ($relCmd in @($pack.commands)) {
                    $srcFile = Join-Path $packRoot $relCmd
                    if (-not (Test-Path -LiteralPath $srcFile)) { continue }
                    $srcKey = ('content/packs/' + $packId + '/' + ($relCmd -replace '\\', '/'))
                    Invoke-PlaceCommandFile -Root $Root -SourceRoot $SourceRoot -SourcePath $srcFile `
                        -ContentSource $srcKey -CopyTpl $adapter.commands.copyTo -FmOps $adapter.commands.frontmatter `
                        -Mode $cmdMode -Manifest $Manifest -Tool $tool -Layouts $Layouts `
                        -MaxChars ([int]$adapter.commands.maxChars) -FullTextTpl ([string]$adapter.commands.fullTextTo)
                }
            }

            if ($pack.skills -and $adapter.skills -and $adapter.skills.copyTo) {
                $dirTpl = $adapter.skills.copyTo.TrimEnd('/', '\')
                foreach ($relSkill in @($pack.skills)) {
                    $srcDir = Join-Path $packRoot $relSkill
                    if (-not (Test-Path -LiteralPath (Join-Path $srcDir 'SKILL.md'))) { continue }
                    $name = Split-Path -Leaf $srcDir
                    $targetDir = Resolve-CopyToPath $dirTpl $name
                    $srcKey = ('content/packs/' + $packId + '/' + ($relSkill -replace '\\', '/'))
                    Invoke-PlaceSkill -Root $Root -SourceDir $srcDir -TargetDir $targetDir `
                        -Manifest $Manifest -ContentSource $srcKey -OwnerTool $tool -Layouts $Layouts
                }
            }
        }
    }
}

function Invoke-Packs {
    param(
        [string]$Root,
        [string]$SourceRootRequested,
        [string]$Action,
        [string[]]$RequestedPacks
    )
    $act = if ($Action) { $Action.Trim().ToLowerInvariant() } else { 'list' }
    if ($act -notin @('list', 'status', 'add', 'remove')) {
        throw "Unknown packs action: '$Action'. Use: list | status | add | remove."
    }

    $manifest = Read-Manifest -Root $Root
    $sourceHint = if ($SourceRootRequested) { $SourceRootRequested } elseif ($manifest -and $manifest.source) { $manifest.source } else { '' }
    $sourceRoot = Resolve-SourceRoot -Requested $sourceHint
    $catalog = Read-PacksCatalog -SourceRoot $sourceRoot
    $installed = if ($manifest -and $manifest.Contains('packs') -and $manifest['packs']) { @($manifest['packs']) } else { @() }

    if ($act -in @('list', 'status')) {
        Write-Section 'Optional 1C Domain Packs'
        foreach ($p in $catalog) {
            $state = if ($installed -contains [string]$p.id) { 'installed' } else { 'not installed' }
            Write-Info ("  {0,-18} [{1,-13}] {2}" -f $p.id, $state, $p.title)
        }
        return
    }

    if (-not $manifest) {
        throw 'No .ai-rules.json manifest found. Run install.ps1 init first.'
    }
    $activeTools = @($manifest.tools)
    if ($activeTools.Count -eq 0) { throw 'Manifest lists no active tools.' }

    if ($act -eq 'add') {
        if (-not $RequestedPacks -or $RequestedPacks.Count -eq 0) {
            throw 'Specify pack ids with -Packs <id1,id2|all>.'
        }
        $toAdd = Resolve-RequestedPacks -Catalog $catalog -Requested $RequestedPacks -Existing @()
        $combined = @(@($installed) + @($toAdd) | Select-Object -Unique)
        $adapters = Load-Adapters -SourceRoot $sourceRoot -Tools $activeTools
        $sharedAdapters = Get-SharedSkillsAdapters -Tools $activeTools -Adapters $adapters
        $layouts = Resolve-CanonicalArtifactLayouts -ActiveTools $activeTools -Adapters $sharedAdapters -SourceRoot $sourceRoot
        $manifest['packs'] = @($combined)
        Invoke-PlacePacks -Root $Root -SourceRoot $sourceRoot -ActiveTools $activeTools `
            -Adapters $sharedAdapters -Manifest $manifest -PackIds $toAdd -Layouts $layouts
        $manifest.updatedAt = [datetime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
        Write-Manifest -Root $Root -Manifest $manifest
        Write-Info ("Installed pack(s): " + ($toAdd -join ', '))
        return
    }

    if ($act -eq 'remove') {
        if (-not $RequestedPacks -or $RequestedPacks.Count -eq 0) {
            throw 'Specify pack ids with -Packs <id1,id2|all>.'
        }
        $toRemove = Resolve-RequestedPacks -Catalog $catalog -Requested $RequestedPacks -Existing @()
        $removedFiles = 0
        foreach ($packId in $toRemove) {
            $prefix = 'content/packs/' + $packId + '/'
            foreach ($rel in @($manifest.files.Keys)) {
                $entry = $manifest.files[$rel]
                if (-not $entry -or -not ([string]$entry.source).StartsWith($prefix)) { continue }
                $abs = Resolve-ManifestPath -Root $Root -Rel $rel
                if ($entry.userModified -and -not $Force) {
                    Write-Warn "  Kept user-modified pack file: $rel"
                    continue
                }
                if (Test-Path -LiteralPath $abs) {
                    Remove-Item -LiteralPath $abs -Force
                    $removedFiles++
                }
                [void]$manifest.files.Remove($rel)
            }
        }
        $remaining = @($installed | Where-Object { $_ -notin $toRemove })
        $manifest['packs'] = @($remaining)
        $manifest.updatedAt = [datetime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
        Write-Manifest -Root $Root -Manifest $manifest
        Write-Info ("Removed pack(s): " + ($toRemove -join ', ') + " ($removedFiles file(s) deleted)")
    }
}

# Priority order for choosing the "canonical" rules directory referenced by
# AGENTS.md. Lower index = higher priority. The first active tool in this
# order whose adapter defines a `rules.copyTo` wins. The universal fallback
# `other` is intentionally last: when combined with any "real" tool the real
# tool's rules dir wins; `.ai-agent/rules/` becomes canonical only when
# `other` is the only active tool.
$script:RulesDirPriority = @('cursor', 'claude-code', 'kilocode', 'kimi', 'qwen', 'command-code', 'cline', 'zcode', 'mimocode', 'opencode', 'codex', 'pi', 'copilot', 'windsurf', 'roocode', 'gemini', 'kiro', 'yandex', 'dsh', 'other')

function Resolve-CanonicalRulesLayout {
    # Returns @{ Dir = <path>; Ext = <ext-without-dot> } for the highest-priority
    # active tool whose adapter declares `rules.copyTo`. Returns $null if none.
    param(
        [string[]]$ActiveTools,
        [hashtable]$Adapters
    )
    $layouts = Resolve-CanonicalArtifactLayouts -ActiveTools $ActiveTools -Adapters $Adapters
    if ($layouts -and $layouts.Contains('rules')) {
        return @{ Dir = [string]$layouts['rules'].Dir; Ext = [string]$layouts['rules'].Ext }
    }
    return $null
}

# Compute the canonical installed location for every artefact section (rules,
# agents, commands, skills) by walking the same priority order as
# Resolve-CanonicalRulesLayout and picking, per section, the highest-priority
# active tool whose adapter declares `<section>.copyTo`. Returns an ordered
# hashtable `{ rules = @{Dir=..; Ext=..}; agents = ...; commands = ...; skills = ... }`.
# Sections without a defined canonical layout are simply omitted.
#
# Used by the place phase and Update-AgentsMd so every installed Markdown
# document and agent body can resolve source references from the project root.
function Resolve-CanonicalArtifactLayouts {
    param(
        [string[]]$ActiveTools,
        [hashtable]$Adapters,
        # Lets a `commands.mode: skill` layout know which commands are
        # installed under another name (Get-CommandSkillName).
        [string]$SourceRoot
    )
    $layouts = [ordered]@{}
    foreach ($section in @('rules', 'agents', 'commands', 'skills')) {
        foreach ($tool in $script:RulesDirPriority) {
            if ($ActiveTools -notcontains $tool) { continue }
            $adapter = $Adapters[$tool]
            if (-not $adapter -or -not $adapter.Contains($section)) { continue }
            $copyTo = [string]$adapter[$section].copyTo
            if (-not $copyTo) { continue }
            $dir = $copyTo -replace '\{name\}.*$', ''
            $dir = $dir.TrimEnd('/', '\')
            if (-not $dir) { continue }
            $ext = ''
            if ($copyTo -match '\{name\}\.([A-Za-z0-9]+)$') { $ext = $Matches[1] }
            $layouts[$section] = [ordered]@{ Dir = $dir; Ext = $ext; Tool = $tool; Template = $copyTo.Replace('\', '/') }
            if ($section -eq 'commands' -and [string]$adapter[$section].mode -eq 'skill' -and $SourceRoot) {
                $rename = @{}
                foreach ($f in Get-ChildItem -File (Join-Path $SourceRoot 'content/commands') -Filter *.md -ErrorAction SilentlyContinue) {
                    $name = [System.IO.Path]::GetFileNameWithoutExtension($f.Name)
                    $skillName = Get-CommandSkillName -SourceRoot $SourceRoot -Name $name
                    if ($skillName -ne $name) { $rename[$name] = $skillName }
                }
                $layouts[$section]['Rename'] = $rename
            }
            break
        }
    }
    return $layouts
}

# Rewrite source-repo paths (`content/<section>/<name>.md`,
# `content/skills/<rest>`) to the per-section canonical installed paths. The
# source is maintained with readable repo-relative paths; the installer
# substitutes them in installed Markdown and generated agent bodies.
#
# Substitutions performed (when the corresponding section layout is known):
#   content/rules/<name>.md     -> <rulesDir>/<name>.<rulesExt>
#   content/agents/<name>.md    -> <agentsDir>/<name>.<agentsExt>
#   content/commands/<name>.md  -> <commandsDir>/<name>.<commandsExt>
#   content/skills/<rest>       -> <skillsDir>/<rest>      (verbatim subpath)
#
# The name regex accepts `<` and `>` so placeholder paths like
# `content/agents/<name>.md` in prose are also rewritten to the installed
# directory but keep the literal `<name>` token.
function Convert-AgentsMdPaths {
    param(
        [string]$Text,
        [System.Collections.IDictionary]$Layouts
    )
    if ([string]::IsNullOrEmpty($Text)) { return $Text }
    if ($null -eq $Layouts -or $Layouts.Count -eq 0) { return $Text }

    $result = $Text
    $sectionRegexes = @(
        @{ Section = 'rules';    Pattern = 'content/rules/([\w\-<>]+)\.md' },
        @{ Section = 'agents';   Pattern = 'content/agents/([\w\-<>]+)\.md' },
        @{ Section = 'commands'; Pattern = 'content/commands/([\w\-<>]+)\.md' }
    )
    foreach ($entry in $sectionRegexes) {
        $section = $entry.Section
        if (-not $Layouts.Contains($section)) { continue }
        $dir = [string]$Layouts[$section].Dir
        if (-not $dir) { continue }
        $ext = [string]$Layouts[$section].Ext
        if (-not $ext) { $ext = 'md' }
        # Closure capture for callback
        $captureDir = $dir
        $captureExt = $ext
        $captureTemplate = [string]$Layouts[$section].Template
        $captureRename = $Layouts[$section].Rename
        # Pass 1: file references — both directory and extension are rewritten
        # (the extension swap matters for Cursor's `.mdc` rules and Codex's
        # `.toml` agents).
        $result = [regex]::Replace($result, $entry.Pattern, {
            param($m)
            $name = $m.Groups[1].Value
            if ($captureRename -and $captureRename.Contains($name)) { $name = $captureRename[$name] }
            if ($captureTemplate) { return $captureTemplate.Replace('{name}', $name) }
            return "$captureDir/$name.$captureExt"
        })
        # Pass 2: bare directory references like `content/rules/` (used in the
        # source-language policy bullet, etc.). Substring replace is sufficient
        # because pass 1 already consumed all preceding file references.
        $result = $result.Replace("content/$section/", "$captureDir/")
    }

    if ($Layouts.Contains('skills')) {
        $skillsDir = [string]$Layouts['skills'].Dir
        if ($skillsDir) {
            # Skills keep their directory layout — anything after `content/skills/`
            # (SKILL.md, docs/<file>.md, tools/<…>) is preserved by the
            # place phase, so a single prefix swap covers both file
            # references (`content/skills/<name>/SKILL.md`) and bare
            # directory references (`content/skills/`).
            $result = $result.Replace('content/skills/', "$skillsDir/")
        }
    }

    return $result
}

# ============================================================================
# SECTION 11: MCP PHASE
# ============================================================================

function Unregister-OpenCodeConfigs {
    # Older manifests may claim the whole config or its entire `mcp` section.
    # Drop that ownership before drift checks and removal, without touching disk.
    param([System.Collections.IDictionary]$Manifest)
    foreach ($rel in @($Manifest.files.Keys)) {
        if ([string]$rel.Replace('\', '/') -in $script:OpenCodeConfigPaths) {
            [void]$Manifest.files.Remove($rel)
        }
    }
}

function Get-McpConfigMap {
    # Resolve a dictionary path, including ZCode's nested mcp.servers.
    # Reject malformed config instead of replacing user data with an object.
    param(
        [System.Collections.IDictionary]$Config,
        [string]$Key,
        [switch]$Create
    )
    $node = $Config
    foreach ($part in ($Key -split '\.')) {
        if (-not $node.Contains($part)) {
            if (-not $Create) { return $null }
            $node[$part] = [ordered]@{}
        }
        if ($node[$part] -isnot [System.Collections.IDictionary]) {
            throw "MCP config path '$Key' must contain JSON objects."
        }
        $node = $node[$part]
    }
    return $node
}

function Invoke-McpPhase {
    param(
        [string]$Root,
        [string]$SourceRoot,
        [string[]]$ActiveTools,
        [hashtable]$Adapters,
        [System.Collections.IDictionary]$Manifest
    )
    Unregister-OpenCodeConfigs -Manifest $Manifest
    # With no project MCP target (e.g. DSH), skip catalog reads and probes.
    # During "add" the manifest still belongs to the already installed tools.
    $otherInstalledTools = @($Manifest.tools | Where-Object { $_ -notin $ActiveTools })
    $ActiveTools = @($ActiveTools | Where-Object { $Adapters[$_].mcp.target })
    if ('opencode' -in $ActiveTools) {
        $existingConfigs = @($script:OpenCodeConfigPaths | Where-Object { Test-Path -LiteralPath (Join-Path $Root $_) })
        if ($existingConfigs.Count -gt 0) {
            Write-Info ("  [opencode] MCP config: сохраняю существующие файлы без изменений: " + ($existingConfigs -join ', ') + '. Для изменения подключений используйте /setupmcp.')
            $ActiveTools = @($ActiveTools | Where-Object { $_ -ne 'opencode' })
        }
    }
    if ($ActiveTools.Count -eq 0) {
        if ($otherInstalledTools.Count -eq 0) { $Manifest.mcpServers = @() }
        return
    }
    $servers = Read-McpServers -Root $SourceRoot

    # Substitute {INFOBASE_PUBLISH_URL} placeholders in server URLs from the
    # project's .dev.env (Place-DevEnv runs earlier in the pipeline so the
    # file is in place by now). Servers whose placeholder cannot be resolved
    # keep the literal placeholder in the rendered config — the user sees a
    # clear TODO marker and a warning telling them what to fill in.
    $infobaseBase = Get-InfobasePublishUrlBase -Root $Root
    $unresolved = Resolve-McpServerPlaceholders -Servers $servers -InfobaseBase $infobaseBase
    if ($unresolved.Count -gt 0) {
        Write-Warn ("  MCP config: следующие серверы используют плейсхолдер {INFOBASE_PUBLISH_URL}, но INFOBASE_PUBLISH_URL в .dev.env пуст: " + ($unresolved -join ', ') + '.')
        Write-Warn '  Заполните INFOBASE_PUBLISH_URL в .dev.env (URL веб-публикации ИБ, напр. http://localhost/<infobase_name>/ru/) и запустите установщик повторно — MCP-конфиг будет перерендерен с подставленным URL.'
    }

    $unresolvedHeaders = Resolve-McpServerHeadersFromEnv -Servers $servers
    if ($unresolvedHeaders.Count -gt 0) {
        Write-Warn ("  MCP config: не заданы переменные для защищённых заголовков: " + ($unresolvedHeaders -join ', ') + '.')
        Write-Warn '  Читающие инструменты останутся доступны, но защищённые мутации Templates (`remember`, `add_template`, `plugin_reload`) потребуют повторного рендера с MCP_OPERATOR_TOKEN в окружении процесса установщика.'
    }

    # Probe HTTP-service-based MCP servers (1c-data-mcp). The MCP HTTP client
    # does not pass any Authorization header to /hs/<service>, so the 1C
    # publication MUST allow anonymous access to the endpoint — otherwise the
    # server returns HTTP 401 / 403 and the MCP tools simply do not appear in
    # the agent's session. We probe right after substitution so the user is
    # told at install time, not later when they wonder why `1c-data-mcp` is
    # missing from the tool list.
    foreach ($s in $servers) {
        if (-not $s.url) { continue }
        if ($s.url -match '\{INFOBASE_PUBLISH_URL\}') { continue }  # already warned above
        if ($s.url -notmatch '/hs/') { continue }                   # only HTTP-service URLs
        $probe = Test-McpHttpEndpoint -Url $s.url -TimeoutSec 3
        switch -Regex ([string]$probe.Code) {
            '^401$' {
                Write-Warn ("  MCP config: " + $s.id + " — endpoint " + $s.url + " вернул HTTP 401 (требуется Basic-аутентификация).")
                Write-Warn '  MCP-клиент НЕ передаёт логин/пароль на /hs/<service> — публикация ИБ должна разрешать анонимный доступ к этому HTTP-сервису:'
                Write-Warn '    1. В default.vrd публикации укажите технического пользователя без пароля для HTTP-сервиса:'
                Write-Warn '         <ws publishByDefault="true"/>'
                Write-Warn '         <usr name="МCPПользователь" pwd=""/>   (или <usr name="" pwd=""/> для анонимного доступа, если в ИБ разрешены пустые пароли).'
                Write-Warn '    2. Либо в админке кластера 1С разрешите пустые пароли и заведите пользователя ИБ без пароля с ролью, позволяющей вызов HTTP-сервиса mcp.'
                Write-Warn '    3. После изменения публикации перезапустите веб-сервер (IIS / Apache) и повторите проверку: Invoke-WebRequest "' + $s.url + '" -Method Get -UseBasicParsing.'
            }
            '^403$' {
                Write-Warn ("  MCP config: " + $s.id + " — endpoint " + $s.url + " вернул HTTP 403 (пользователь по умолчанию не имеет прав на HTTP-сервис).")
                Write-Warn '  У пользователя, заданного в публикации (default.vrd → <usr name=...>), должны быть права на роль, разрешающую вызов HTTP-сервиса mcp.'
            }
            '^(200|201|204|405|406|400)$' {
                Write-Info ("  MCP config: " + $s.id + " — endpoint " + $s.url + " отвечает анонимно (HTTP " + $probe.Code + '), OK.')
            }
            '^4\d{2}$' {
                Write-Info ("  MCP config: " + $s.id + " — endpoint " + $s.url + " ответил HTTP " + $probe.Code + '. Проверьте, что HTTP-сервис `mcp` опубликован и не требует аутентификации.')
            }
            '^5\d{2}$' {
                Write-Info ("  MCP config: " + $s.id + " — endpoint " + $s.url + " ответил HTTP " + $probe.Code + ' (ошибка сервера). Проверьте журнал веб-сервера и состояние ИБ.')
            }
            'down' {
                Write-Info ("  MCP config: " + $s.id + " — endpoint " + $s.url + " не отвечает (веб-публикация не запущена или недоступна). Это не блокирует установку: повторите проверку через /checkmcp после старта публикации.")
            }
            default {
                Write-Info ("  MCP config: " + $s.id + " — не удалось проверить endpoint " + $s.url + " (status=" + $probe.Code + '). Это не блокирует установку.')
            }
        }
    }

    $installedIds = @($servers | ForEach-Object { $_.id })
    $Manifest.mcpServers = @($installedIds)

    foreach ($tool in $ActiveTools) {
        $adapter = $Adapters[$tool]
        $target = $adapter.mcp.target
        $content = New-McpConfig -ToolId $tool -Servers $servers
        $absTarget = Join-Path $Root $target

        # `mcp.legacyTargets` (set in adapter yaml) — list of relative paths
        # that previous installer versions wrote to and that the current
        # tool no longer reads. Delete them so they do not confuse
        # `/checkmcp` and tool diagnostics, and prune them from the
        # manifest if a prior install recorded them.
        $legacyTargets = @()
        if ($adapter.mcp.PSObject.Properties.Match('legacyTargets').Count -gt 0) {
            $legacyTargets = @($adapter.mcp.legacyTargets)
        }
        elseif ($adapter.mcp -is [System.Collections.IDictionary] -and $adapter.mcp.Contains('legacyTargets')) {
            $legacyTargets = @($adapter.mcp['legacyTargets'])
        }
        foreach ($legacy in $legacyTargets) {
            if (-not $legacy) { continue }
            $absLegacy = Join-Path $Root $legacy
            if (Test-Path $absLegacy) {
                try {
                    Remove-Item -Path $absLegacy -Force -ErrorAction Stop
                    Write-Info "  [$tool] MCP legacy removed: $legacy"
                }
                catch {
                    Write-Info "  [$tool] MCP legacy: не удалось удалить $legacy — $($_.Exception.Message)"
                }
            }
            if ($Manifest.files.Contains($legacy)) { [void]$Manifest.files.Remove($legacy) }
        }

        # Respect user modifications to the MCP config the same way artefact
        # files are respected: if a previous `update` flagged this target as
        # userModified (the user trimmed the server list, switched the format,
        # etc.), DO NOT regenerate it from the full catalog — that would
        # silently bring back servers the user removed. Honour -Force /
        # -ForcePaths as the explicit opt-in to regenerate.
        if ($Manifest.files.Contains($target)) {
            $mcpExisting = $Manifest.files[$target]
            if ($mcpExisting -and $mcpExisting.userModified -and -not (Test-ForcePath $target)) {
                Write-Warn "  [$tool] MCP config: $target помечен как изменённый пользователем — оставляю без изменений (ваш выбор серверов сохранён). Чтобы перегенерировать из полного каталога: update -Force -ForcePaths $target — ваши правки будут заменены."
                continue
            }
        }

        # A config that exists and was never ours holds the user's own servers
        # and, in Codex, every other client setting. JSON is merged per server
        # below; TOML has no safe key-level merge here and is left untouched
        # and untracked, so no update or remove ever touches it.
        $isUserConfig = (Test-Path -LiteralPath $absTarget) -and
            -not $Manifest.files.Contains($target) -and -not $script:PreviousFiles.Contains($target)
        $isJsonConfig = ([string]$adapter.mcp.format) -eq 'json'
        if ($isUserConfig -and -not $isJsonConfig) {
            Write-Warn "  [$tool] MCP config: $target создан не установщиком — оставляю без изменений. Подключения 1С добавьте через /setupmcp."
            continue
        }

        # `mcp.merge: true` (set in adapter yaml) — when the target file is
        # a SHARED tool config (e.g. `.kilo/kilo.json` carries not only MCP
        # but also `instructions`, `skills.paths`, custom permissions; or
        # `.qwen/settings.json` carries model / permissions beside
        # `mcpServers`), do not overwrite the whole file. Instead read
        # existing JSON, replace the top-level merge key (default `mcp`,
        # overridable via `mcp.mergeKey`) with our rendered value, keep
        # every other key untouched. New file path → write whole rendered
        # JSON as before.
        $mergeRequested = $false
        if ($adapter.mcp.PSObject.Properties.Match('merge').Count -gt 0) {
            $mergeRequested = [bool]$adapter.mcp.merge
        }
        elseif ($adapter.mcp -is [System.Collections.IDictionary] -and $adapter.mcp.Contains('merge')) {
            $mergeRequested = [bool]$adapter.mcp['merge']
        }
        $mergeKey = 'mcp'
        if ($adapter.mcp.PSObject.Properties.Match('mergeKey').Count -gt 0 -and $adapter.mcp.mergeKey) {
            $mergeKey = [string]$adapter.mcp.mergeKey
        }
        elseif ($adapter.mcp -is [System.Collections.IDictionary] -and $adapter.mcp.Contains('mergeKey') -and $adapter.mcp['mergeKey']) {
            $mergeKey = [string]$adapter.mcp['mergeKey']
        }

        $finalContent = $content
        $mergeServers = [bool]($adapter.mcp -is [System.Collections.IDictionary] -and $adapter.mcp['mergeServers'])
        # The user's own config (see above), now or at an earlier install, takes
        # the per-server merge whatever the adapter says: user servers, their
        # URLs and headers, and all other settings stay.
        $tracksServers = $Manifest.files.Contains($target) -and $Manifest.files[$target].Contains('managedServers')
        if (-not $mergeServers -and $isJsonConfig -and ($isUserConfig -or $tracksServers)) {
            if (-not $mergeRequested) {
                $renderedKeys = @(($content | ConvertFrom-Json).PSObject.Properties.Name)
                $mergeKey = @(@('mcpServers', 'mcp', 'servers') | Where-Object { $renderedKeys -contains $_ })[0]
            }
            $userProblem = ''
            if (Test-Path -LiteralPath $absTarget) {
                try {
                    $probe = ConvertTo-OrderedHashtable (Get-Content -LiteralPath $absTarget -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop)
                    if ($probe -isnot [System.Collections.IDictionary]) { throw 'not a JSON object' }
                    $null = Get-McpConfigMap -Config $probe -Key $mergeKey -Create
                }
                catch { $userProblem = $_.Exception.Message }
            }
            if ($userProblem) {
                Write-Warn "  [$tool] MCP config: $target не разбирается как JSON-объект — не перезаписываю ($userProblem). Исправьте файл и повторите update или добавьте подключения через /setupmcp."
                continue
            }
            $mergeServers = $true
            $mergeRequested = $true
        }
        $managedServers = @()
        if ($mergeRequested -and $mergeServers) {
            # New adapters merge individual servers. A pre-existing server
            # with the same id belongs to the user unless our manifest owns
            # it; keep it on init/add. Invalid JSON must never be overwritten.
            $merged = [ordered]@{}
            if (Test-Path -LiteralPath $absTarget) {
                $merged = ConvertTo-OrderedHashtable (Get-Content -LiteralPath $absTarget -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop)
            }
            $currentServers = Get-McpConfigMap -Config $merged -Key $mergeKey -Create
            $renderedObj = ConvertTo-OrderedHashtable ($content | ConvertFrom-Json)
            $newServers = Get-McpConfigMap -Config $renderedObj -Key $mergeKey
            $previousServers = @()
            if ($Manifest.files.Contains($target) -and $Manifest.files[$target].Contains('managedServers')) {
                $previousServers = @($Manifest.files[$target]['managedServers'])
            }
            foreach ($id in $previousServers) {
                if (-not $newServers.Contains($id) -and $currentServers.Contains($id)) {
                    [void]$currentServers.Remove($id)
                }
            }
            foreach ($id in $newServers.Keys) {
                if ($currentServers.Contains($id) -and $id -notin $previousServers) {
                    Write-Info "  [$tool] MCP server kept (user-owned): $id"
                    continue
                }
                $currentServers[$id] = $newServers[$id]
                $managedServers += $id
            }
            $finalContent = ConvertTo-Json $merged -Depth 20
        }
        elseif ($mergeRequested -and (Test-Path $absTarget)) {
            try {
                $existingRaw = Get-Content -Path $absTarget -Raw -ErrorAction Stop
                $existingObj = $existingRaw | ConvertFrom-Json -ErrorAction Stop
                $renderedObj = $content | ConvertFrom-Json -ErrorAction Stop
                $merged = [ordered]@{}
                # Preserve user keys in their original order, replacing only $mergeKey.
                foreach ($prop in $existingObj.PSObject.Properties) {
                    if ($prop.Name -ne $mergeKey) { $merged[$prop.Name] = $prop.Value }
                }
                if ($renderedObj.PSObject.Properties.Match($mergeKey).Count -gt 0) {
                    $merged[$mergeKey] = $renderedObj.$mergeKey
                }
                # Append any non-mergeKey keys from rendered that the existing
                # file lacks (defensive: future-proofs adapters that emit more
                # than the merge key).
                foreach ($prop in $renderedObj.PSObject.Properties) {
                    if ($prop.Name -eq $mergeKey) { continue }
                    if (-not $merged.Contains($prop.Name)) { $merged[$prop.Name] = $prop.Value }
                }
                $finalContent = (ConvertTo-Json $merged -Depth 20)
            }
            catch {
                # A shared config holds user settings beside the MCP key; an
                # unreadable one is never replaced, not even by -Force.
                Write-Warn "  [$tool] MCP merge: $target не парсится как JSON — не перезаписываю: в нём могут быть ваши настройки. Исправьте файл и повторите. Ошибка: $($_.Exception.Message)"
                continue
            }
        }

        Write-TextFile -Path $absTarget -Content ($finalContent + "`n")
        if ($tool -eq 'opencode') {
            # A fresh config is a starter template, not an installer-owned file.
            # Later updates and removal must preserve even a byte-identical copy.
            Write-Info "  [$tool] MCP config создан: $target (пользовательский файл)"
            continue
        }
        $previousMcpEntry = $null
        if ($Manifest.files.Contains($target)) { $previousMcpEntry = $Manifest.files[$target] }
        $mcpEntry = [ordered]@{
            source        = 'content/mcp-servers.json'
            installedHash = (Get-FileSha256 $absTarget)
        }
        # `merged` marks a SHARED config (opencode.json / .kilo/kilo.json /
        # `.qwen/settings.json`) that carries user keys besides the MCP
        # payload. On `remove`, such a file must NOT be deleted — only its
        # merge key is stripped (see Invoke-Remove).
        if ($mergeRequested) {
            $mcpEntry['merged'] = $true
            $mcpEntry['mergeKey'] = $mergeKey
            if ($mergeServers) { $mcpEntry['managedServers'] = @($managedServers) }
        }
        # Track joint ownership when several tools share one MCP target
        # (currently Claude Code + Command Code both write `.mcp.json`).
        $mcpOwners = @(Merge-ManifestOwners -Entry $previousMcpEntry -OwnerTool $tool)
        if ($mcpOwners.Count -gt 0) { $mcpEntry['owners'] = $mcpOwners }
        $Manifest.files[$target] = $mcpEntry
        Write-Info "  [$tool] MCP config: $target"
    }
}

# ============================================================================
# SECTION 11B: EXTERNAL MCP (INSTALL.md MODE 3 OF THE MCP DISTRIBUTION)
# ============================================================================
#
# When the MCP servers were installed by the MCP distribution's INSTALL.md in
# multi-project mode (mode 3: GLOBAL_ROOT + projects.registry.json + dynamic
# per-project ports + two-level mcp.json), the rules installer must NOT
# overwrite the tool MCP configs with the static catalog from
# `content/mcp-servers.json` — that would break the working per-project port
# layout. Instead it:
#   1. Detects the external installation: user env BASESAI_MCP_GLOBAL_ROOT
#      (fallback: MCP_GLOBAL_ROOT in the project .dev.env) pointing at a
#      folder that contains `install.manifest.json`.
#   2. Resolves every artifact path through the manifest contract
#      (`schema_version` / `artifacts` / `consumers` / `resolution`) — no
#      hardcoded paths, ids, or ports in this consumer. Legacy manifests
#      without `schema_version` fall back to the schema-v1 default contract.
#   3. Skips Invoke-McpPhase entirely (MCP configs untouched) and syncs the
#      `mcp:install_forme` section of USER-RULES.md from the ACTUAL servers
#      found in the resolved global/project mcp.json files.
# No detection signal (or manifest missing) → managed mode, the legacy
# behaviour above. Spec: 1C-RULES-MCP-INTEGRATION-PROPOSAL.md (Comol package).

function Get-EnvFileValue {
    # Reads a single KEY value from a dotenv-style file (.dev.env, config.env)
    # via the shared Read-DevEnvKeys parser. Returns '' when the file or the
    # key is missing. Surrounding quotes are stripped: a path written as
    # MCP_GLOBAL_ROOT="C:\mcp" must still resolve with Test-Path.
    param(
        [string]$FilePath,
        [string]$Key
    )
    $keys = Read-DevEnvKeys -Path $FilePath
    if (-not $keys.Contains($Key)) { return '' }
    $val = ([string]$keys[$Key]).Trim()
    if ($val.Length -ge 2 -and
        (($val.StartsWith('"') -and $val.EndsWith('"')) -or
         ($val.StartsWith("'") -and $val.EndsWith("'")))) {
        $val = $val.Substring(1, $val.Length - 2)
    }
    return $val
}

function Normalize-PathForCompare {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return '' }
    try {
        return ([System.IO.Path]::GetFullPath($Path)).TrimEnd('\', '/').ToLowerInvariant()
    }
    catch {
        return $Path.Trim().TrimEnd('\', '/').ToLowerInvariant()
    }
}

function Read-JsonFile {
    param([string]$Path)
    if (-not $Path -or -not (Test-Path $Path)) { return $null }
    $raw = Read-TextFile $Path
    try { return ($raw | ConvertFrom-Json) } catch { return $null }
}

# Default manifest contract (schema_version 1). Used as the fallback for
# legacy manifests and as the merge base: a manifest only has to declare the
# keys it overrides.
function Get-DefaultMcpManifestContract {
    return [ordered]@{
        schema_version = 1
        artifacts      = [ordered]@{
            registry      = [ordered]@{
                path        = 'projects.registry.json'
                description = 'Multi-project index: id, label, path_code, mcp_root, ports, containers, mcp_cursor'
            }
            global_config = [ordered]@{
                path        = 'config.env'
                description = 'Shared API keys, IMAGE_TAG'
            }
            help_config   = [ordered]@{
                path_pattern = 'help_*/config.env'
                description  = 'PORT_HELP, PATH_1C_BIN per help_* folder under GLOBAL_ROOT'
            }
            ssl_config    = [ordered]@{
                path_pattern = 'ssl_*/config.env'
                description  = 'PORT_SSL, SSL_VERSION per ssl_* folder under GLOBAL_ROOT'
            }
        }
        consumers      = [ordered]@{
            cursor_global_mcp  = [ordered]@{
                path        = '%USERPROFILE%/.cursor/mcp.json'
                scope       = 'global'
                description = 'Help, SSL, Templates, Syntax, CodeChecker — actual id, url, description'
            }
            cursor_project_mcp = [ordered]@{
                primary_path_pattern  = '{path_code}/.cursor/mcp.json'
                fallback_path_pattern = '{mcp_root}/.cursor/mcp.json'
                scope                 = 'per-project'
                description           = 'Code and Graph metadata MCP for workspace'
            }
            project_dev_env    = [ordered]@{
                path_pattern = '{path_code}/.dev.env'
                keys         = @('MCP_GLOBAL_ROOT')
                description  = 'Fallback env signal for external MCP detection'
            }
            project_mcp_config = [ordered]@{
                path_pattern = '{mcp_root}/config.env'
                description  = 'PATH_METADATA, PATH_CODE, PATH_BASES (reference)'
            }
        }
        resolution     = [ordered]@{
            project_match = [ordered]@{
                source  = 'registry'
                field   = 'path_code'
                compare = 'workspace_root_normalized'
            }
            detection     = [ordered]@{
                entry_env        = 'BASESAI_MCP_GLOBAL_ROOT'
                fallback_env_key = 'MCP_GLOBAL_ROOT'
                manifest_file    = 'install.manifest.json'
            }
        }
    }
}

function Merge-McpManifestContractNode {
    param(
        $Default,
        $Override
    )
    if ($null -eq $Override) { return $Default }
    $result = [ordered]@{}
    foreach ($key in $Default.Keys) {
        $defVal = $Default[$key]
        $ovVal = $null
        if ($Override.PSObject.Properties.Name -contains $key) {
            $ovVal = $Override.$key
        }
        if ($defVal -is [System.Collections.IDictionary] -and $null -ne $ovVal) {
            $result[$key] = Merge-McpManifestContractNode -Default $defVal -Override $ovVal
        }
        elseif ($null -ne $ovVal -and "$ovVal" -ne '') {
            $result[$key] = $ovVal
        }
        else {
            $result[$key] = $defVal
        }
    }
    foreach ($prop in $Override.PSObject.Properties) {
        if (-not $result.Contains($prop.Name)) {
            $result[$prop.Name] = $prop.Value
        }
    }
    return $result
}

# Merge the contract declared inside install.manifest.json over the schema-v1
# defaults. A $null manifest (or one without contract sections) yields the
# pure defaults — that is the legacy-manifest path.
function Get-McpManifestContract {
    param($Manifest)
    $defaults = Get-DefaultMcpManifestContract
    if (-not $Manifest) { return $defaults }
    $schemaVer = 1
    if ($Manifest.PSObject.Properties.Name -contains 'schema_version' -and $Manifest.schema_version) {
        $schemaVer = [int]$Manifest.schema_version
    }
    $contract = [ordered]@{ schema_version = $schemaVer }
    foreach ($section in @('artifacts', 'consumers', 'resolution')) {
        $defSection = $defaults[$section]
        $manSection = $null
        if ($Manifest.PSObject.Properties.Name -contains $section) {
            $manSection = $Manifest.$section
        }
        $merged = [ordered]@{}
        foreach ($key in $defSection.Keys) {
            $ov = $null
            if ($manSection -and $manSection.PSObject.Properties.Name -contains $key) {
                $ov = $manSection.$key
            }
            $merged[$key] = Merge-McpManifestContractNode -Default $defSection[$key] -Override $ov
        }
        if ($manSection) {
            foreach ($prop in $manSection.PSObject.Properties) {
                if (-not $merged.Contains($prop.Name)) {
                    $merged[$prop.Name] = $prop.Value
                }
            }
        }
        $contract[$section] = $merged
    }
    return $contract
}

function Expand-McpManifestPath {
    # Substitutes %USERPROFILE%, {global_root}, {path_code}, {mcp_root} in a
    # contract path pattern. Relative results resolve under GLOBAL_ROOT.
    param(
        [string]$Pattern,
        [string]$GlobalRoot,
        [string]$ProjectRoot,
        $Project
    )
    if ([string]::IsNullOrWhiteSpace($Pattern)) { return '' }
    $pathCode = if ($Project -and $Project.path_code) { [string]$Project.path_code } else { $ProjectRoot }
    $mcpRoot = if ($Project -and $Project.mcp_root) { [string]$Project.mcp_root } else { '' }
    # Plain string replacement on purpose: substituted values are Windows
    # paths that regex replacement would mishandle ($, \ tokens).
    $expanded = $Pattern.
        Replace('%USERPROFILE%', [Environment]::GetFolderPath('UserProfile')).
        Replace('{global_root}', $GlobalRoot).
        Replace('{path_code}', $pathCode).
        Replace('{mcp_root}', $mcpRoot)
    if (-not [System.IO.Path]::IsPathRooted($expanded)) {
        $expanded = Join-Path $GlobalRoot $expanded
    }
    return $expanded
}

function Resolve-McpArtifactPath {
    param(
        $ArtifactDef,
        [string]$GlobalRoot
    )
    if ($ArtifactDef -and $ArtifactDef.path) {
        $rel = [string]$ArtifactDef.path
        if ([System.IO.Path]::IsPathRooted($rel)) { return $rel }
        return Join-Path $GlobalRoot $rel
    }
    return ''
}

function Resolve-McpConsumerPath {
    # Resolves a consumer path from the contract: explicit `path`, then
    # `primary_path_pattern`, then `fallback_path_pattern`. The first
    # candidate that exists on disk wins; otherwise the first candidate is
    # returned so the caller can report a meaningful missing path.
    param(
        $ConsumerDef,
        [string]$GlobalRoot,
        [string]$ProjectRoot,
        $Project
    )
    $candidates = @()
    foreach ($key in @('path', 'primary_path_pattern', 'fallback_path_pattern')) {
        $pattern = $null
        if ($ConsumerDef -is [System.Collections.IDictionary]) {
            if ($ConsumerDef.Contains($key)) { $pattern = $ConsumerDef[$key] }
        }
        elseif ($ConsumerDef.PSObject.Properties.Name -contains $key) {
            $pattern = $ConsumerDef.$key
        }
        if ($pattern) {
            $candidates += Expand-McpManifestPath -Pattern ([string]$pattern) -GlobalRoot $GlobalRoot -ProjectRoot $ProjectRoot -Project $Project
        }
    }
    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path $candidate)) { return $candidate }
    }
    if ($candidates.Count -gt 0) { return $candidates[0] }
    return ''
}

function Get-McpGlobalRootFromEnv {
    param([string]$ProjectRoot)
    $globalRoot = [Environment]::GetEnvironmentVariable('BASESAI_MCP_GLOBAL_ROOT', 'User')
    if (-not $globalRoot) { $globalRoot = $env:BASESAI_MCP_GLOBAL_ROOT }
    if (-not $globalRoot) {
        $globalRoot = Get-EnvFileValue -FilePath (Join-Path $ProjectRoot $script:DevEnvFileName) -Key 'MCP_GLOBAL_ROOT'
    }
    return $globalRoot
}

# Detection: external mode requires BOTH the env signal AND
# `install.manifest.json` inside the folder it points at. Anything else is
# managed mode (legacy behaviour). Returns a hashtable; `Warn` carries an
# optional message for the caller to surface.
function Detect-ExternalMcp {
    param([string]$ProjectRoot)

    $globalRoot = Get-McpGlobalRootFromEnv -ProjectRoot $ProjectRoot
    if ([string]::IsNullOrWhiteSpace($globalRoot)) {
        return @{ Mode = 'managed' }
    }

    $manifestPath = Join-Path $globalRoot 'install.manifest.json'
    if (-not (Test-Path $manifestPath)) {
        return @{
            Mode = 'managed'
            Warn = "Сигнал внешней установки MCP задан (BASESAI_MCP_GLOBAL_ROOT либо MCP_GLOBAL_ROOT в .dev.env: $globalRoot), но install.manifest.json там не найден — fallback на managed MCP (конфиг будет отрендерен из content/mcp-servers.json)."
        }
    }

    $mcpManifest = Read-JsonFile -Path $manifestPath
    $contract = Get-McpManifestContract -Manifest $mcpManifest

    $warnEnvMismatch = $null
    $effectiveRoot = $globalRoot
    if ($mcpManifest -and $mcpManifest.PSObject.Properties.Name -contains 'global_root' -and $mcpManifest.global_root) {
        $effectiveRoot = [string]$mcpManifest.global_root
        if ((Normalize-PathForCompare $effectiveRoot) -ne (Normalize-PathForCompare $globalRoot)) {
            $warnEnvMismatch = "BASESAI_MCP_GLOBAL_ROOT ($globalRoot) не совпадает с manifest.global_root ($effectiveRoot); используется значение из манифеста."
        }
    }

    $registryPath = Resolve-McpArtifactPath -ArtifactDef $contract.artifacts.registry -GlobalRoot $effectiveRoot

    $result = @{
        Mode         = 'external'
        GlobalRoot   = $effectiveRoot
        ManifestPath = $manifestPath
        RegistryPath = $registryPath
        Contract     = $contract
    }
    if ($warnEnvMismatch) { $result['Warn'] = $warnEnvMismatch }
    return $result
}

# Applies the -McpMode CLI override on top of detection.
function Resolve-ExternalMcpMode {
    param([string]$ProjectRoot)
    switch ($script:McpMode) {
        'managed' { return @{ Mode = 'managed' } }
        'external' {
            $det = Detect-ExternalMcp -ProjectRoot $ProjectRoot
            if ($det.Mode -ne 'external') {
                $reason = if ($det.Warn) { $det.Warn } else { 'переменная BASESAI_MCP_GLOBAL_ROOT (или MCP_GLOBAL_ROOT в .dev.env) не задана.' }
                throw "-McpMode external: внешняя установка MCP не обнаружена — $reason"
            }
            return $det
        }
        default {
            $det = Detect-ExternalMcp -ProjectRoot $ProjectRoot
            if ($det.Warn) { Write-Warn "  $($det.Warn)" }
            return $det
        }
    }
}

function Get-RegistryProjectForRoot {
    param(
        $Registry,
        [string]$ProjectRoot,
        $Contract
    )
    if (-not $Registry -or -not ($Registry.PSObject.Properties.Name -contains 'projects') -or -not $Registry.projects) { return $null }
    $matchField = 'path_code'
    if ($Contract -and $Contract.resolution -and $Contract.resolution.project_match -and $Contract.resolution.project_match.field) {
        $matchField = [string]$Contract.resolution.project_match.field
    }
    $normRoot = Normalize-PathForCompare $ProjectRoot
    foreach ($p in $Registry.projects) {
        $fieldVal = $null
        if ($p.PSObject.Properties.Name -contains $matchField) {
            $fieldVal = $p.$matchField
        }
        if (-not $fieldVal) { continue }
        if ((Normalize-PathForCompare $fieldVal) -eq $normRoot) { return $p }
    }
    return $null
}

function Parse-McpJsonServers {
    # Reads ACTUAL server entries from an mcp.json: ids as the user/installer
    # named them, ports parsed from the url — never from constants.
    param([string]$McpJsonPath)
    $result = [ordered]@{}
    if (-not $McpJsonPath -or -not (Test-Path $McpJsonPath)) { return $result }
    $obj = Read-JsonFile -Path $McpJsonPath
    if (-not $obj -or -not ($obj.PSObject.Properties.Name -contains 'mcpServers') -or -not $obj.mcpServers) { return $result }
    foreach ($prop in $obj.mcpServers.PSObject.Properties) {
        $entry = $prop.Value
        $url = if ($entry.PSObject.Properties.Name -contains 'url' -and $entry.url) { [string]$entry.url } else { '' }
        $port = ''
        if ($url -match ':(\d+)(/|$)') { $port = $Matches[1] }
        $result[$prop.Name] = [ordered]@{
            Id          = $prop.Name
            Url         = $url
            Port        = $port
            Description = if ($entry.PSObject.Properties.Name -contains 'description' -and $entry.description) { [string]$entry.description } else { '' }
        }
    }
    return $result
}

function Read-McpPatternConfigs {
    # Expands a `prefix_*/suffix` contract pattern under GLOBAL_ROOT into the
    # list of existing config files (e.g. help_8_3_27/config.env).
    param(
        [string]$GlobalRoot,
        [string]$PathPattern
    )
    $items = @()
    if (-not $GlobalRoot -or -not (Test-Path $GlobalRoot)) { return $items }
    if ($PathPattern -match '^([^*]+)\*/(.+)$') {
        $prefix = $Matches[1]
        $suffix = $Matches[2]
        Get-ChildItem -Directory -Path $GlobalRoot -Filter "${prefix}*" -ErrorAction SilentlyContinue | ForEach-Object {
            $cfg = Join-Path $_.FullName $suffix
            if (Test-Path $cfg) {
                $items += [ordered]@{ Folder = $_.Name; Path = $cfg }
            }
        }
    }
    return $items
}

# Single entry point for reading the external installation: manifest →
# contract → registry + global/project mcp.json + optional help_*/ssl_*
# config.env enrichment. Everything downstream (USER-RULES section,
# .ai-rules.json record) renders from this result only.
function Read-McpInstallArtifacts {
    param(
        [string]$ProjectRoot,
        [string]$GlobalRoot,
        [string]$ManifestPath,
        [string]$RegistryPath,
        $Contract
    )

    $mcpManifest = Read-JsonFile -Path $ManifestPath
    if (-not $Contract) {
        $Contract = Get-McpManifestContract -Manifest $mcpManifest
    }
    if (-not $RegistryPath) {
        $RegistryPath = Resolve-McpArtifactPath -ArtifactDef $Contract.artifacts.registry -GlobalRoot $GlobalRoot
    }

    $registry = Read-JsonFile -Path $RegistryPath
    $project = Get-RegistryProjectForRoot -Registry $registry -ProjectRoot $ProjectRoot -Contract $Contract

    $globalMcpPath = Resolve-McpConsumerPath -ConsumerDef $Contract.consumers.cursor_global_mcp -GlobalRoot $GlobalRoot -ProjectRoot $ProjectRoot -Project $project
    $projectMcpPath = Resolve-McpConsumerPath -ConsumerDef $Contract.consumers.cursor_project_mcp -GlobalRoot $GlobalRoot -ProjectRoot $ProjectRoot -Project $project

    $globalServers = Parse-McpJsonServers -McpJsonPath $globalMcpPath
    $projectServers = Parse-McpJsonServers -McpJsonPath $projectMcpPath

    # Optional enrichment: platform/SSL version suffix + HOST ports from the
    # help_*/ssl_* config.env folders, only when those folders exist. No
    # default port is assumed when the key is absent.
    $helpNotes = @()
    foreach ($item in (Read-McpPatternConfigs -GlobalRoot $GlobalRoot -PathPattern ([string]$Contract.artifacts.help_config.path_pattern))) {
        $p = Get-EnvFileValue -FilePath $item.Path -Key 'PORT_HELP'
        $helpNotes += ("{0}{1}" -f $item.Folder, $(if ($p) { " (PORT_HELP=$p)" } else { '' }))
    }
    foreach ($item in (Read-McpPatternConfigs -GlobalRoot $GlobalRoot -PathPattern ([string]$Contract.artifacts.ssl_config.path_pattern))) {
        $p = Get-EnvFileValue -FilePath $item.Path -Key 'PORT_SSL'
        $helpNotes += ("{0}{1}" -f $item.Folder, $(if ($p) { " (PORT_SSL=$p)" } else { '' }))
    }

    return [ordered]@{
        Manifest       = $mcpManifest
        Contract       = $Contract
        Registry       = $registry
        RegistryPath   = $RegistryPath
        Project        = $project
        GlobalMcpPath  = $globalMcpPath
        ProjectMcpPath = $projectMcpPath
        GlobalServers  = $globalServers
        ProjectServers = $projectServers
        ConfigNotes    = $helpNotes
        GlobalRoot     = $GlobalRoot
    }
}

function Format-McpServerTableRows {
    param([System.Collections.IDictionary]$Servers)
    $lines = New-Object System.Collections.ArrayList
    foreach ($id in $Servers.Keys) {
        $s = $Servers[$id]
        $desc = ($s.Description -replace '\|', '/')
        [void]$lines.Add("| ``$id`` | ``$($s.Url)`` | $desc |")
    }
    if ($lines.Count -eq 0) {
        [void]$lines.Add('| *(нет записей в mcp.json)* | | |')
    }
    return ($lines -join "`n")
}

# Generates / refreshes the block between the `mcp:install_forme` markers in
# USER-RULES.md. Only the block is replaced; everything outside the markers
# is preserved. A `userModified: mcp:install_forme` marker anywhere in the
# file opts the section out of regeneration.
function Update-UserRulesMcpSection {
    param(
        [string]$ProjectRoot,
        [System.Collections.IDictionary]$Artifacts
    )

    $userRulesPath = Join-Path $ProjectRoot $script:UserRulesFileName
    $startMarker = '<!-- mcp:install_forme — generated by 1c-rules from install artifacts; manual edits may be overwritten on update -->'
    $endMarker = '<!-- /mcp:install_forme -->'

    $project = $Artifacts.Project
    $label = if ($project -and $project.label) { $project.label } else { '(не найден в registry)' }
    $projId = if ($project -and $project.id) { $project.id } else { '—' }
    $mcpRoot = if ($project -and $project.mcp_root) { $project.mcp_root } else { '—' }

    $globalRows = Format-McpServerTableRows -Servers $Artifacts.GlobalServers
    $projectRows = New-Object System.Collections.ArrayList
    foreach ($id in $Artifacts.ProjectServers.Keys) {
        $s = $Artifacts.ProjectServers[$id]
        $container = '—'
        if ($project -and ($project.PSObject.Properties.Name -contains 'containers') -and $project.containers) {
            if ($id -match 'code' -and $project.containers.PSObject.Properties.Name -contains 'code' -and $project.containers.code) { $container = $project.containers.code }
            if ($id -match 'graph' -and $project.containers.PSObject.Properties.Name -contains 'graph' -and $project.containers.graph) { $container = $project.containers.graph }
        }
        $desc = ($s.Description -replace '\|', '/')
        [void]$projectRows.Add("| ``$id`` | ``$($s.Url)`` | ``$container`` | ``$mcpRoot`` | $desc |")
    }
    if ($projectRows.Count -eq 0) {
        [void]$projectRows.Add('| *(нет записей в project mcp.json)* | | | | |')
    }

    $manifestVer = ''
    if ($Artifacts.Manifest -and $Artifacts.Manifest.PSObject.Properties.Name -contains 'install_for_me_version' -and $Artifacts.Manifest.install_for_me_version) {
        $manifestVer = $Artifacts.Manifest.install_for_me_version
    }
    $schemaVer = if ($Artifacts.Contract) { $Artifacts.Contract.schema_version } else { 1 }
    $registryPath = if ($Artifacts.RegistryPath) { $Artifacts.RegistryPath } else { '—' }
    $configNotesLine = ''
    if ($Artifacts.ConfigNotes -and @($Artifacts.ConfigNotes).Count -gt 0) {
        $configNotesLine = "`nДополнительно из config.env под GLOBAL_ROOT: " + (@($Artifacts.ConfigNotes) -join ', ') + '.'
    }

    $section = @"
$startMarker
## MCP (внешняя установка через INSTALL.md, режим 3)

### Обнаружение
- Сигнал: ``BASESAI_MCP_GLOBAL_ROOT`` (или ``MCP_GLOBAL_ROOT`` в ``.dev.env``)
- ``install.manifest.json``: найден в ``$($Artifacts.GlobalRoot)``
- ``schema_version``: $schemaVer · ``install_for_me_version``: $manifestVer
- Проект в registry: **$label** (``id``: ``$projId``)

### Контракт манифеста (куда смотреть)
Источник структуры — ``install.manifest.json`` (блоки ``artifacts``, ``consumers``, ``resolution``), не хардкод в потребителе.

| потребитель | путь (разрешённый) |
|-------------|-------------------|
| ``cursor_global_mcp`` | ``$($Artifacts.GlobalMcpPath)`` |
| ``cursor_project_mcp`` | ``$($Artifacts.ProjectMcpPath)`` |
| ``registry`` | ``$registryPath`` |

### Глобальные серверы
Источник: ``$($Artifacts.GlobalMcpPath)`` (из ``consumers.cursor_global_mcp``)

| id (фактический ключ) | url | description |
|-----------------------|-----|-------------|
$globalRows
$configNotesLine
### Проектные серверы
Источник: ``$($Artifacts.ProjectMcpPath)`` + ``$registryPath``

| id | url | Docker container | mcp_root | description |
|----|-----|------------------|----------|-------------|
$($projectRows -join "`n")

### Правило для агента
Глобальные серверы **не дублировать** в проектном ``.cursor/mcp.json``. При ``/checkmcp`` читать ``install.manifest.json`` → разрешать пути по контракту → брать **фактические** id, url и порты из таблиц выше, не шаблон ``content/mcp-servers.json``. Установщик 1c-rules в этом режиме MCP-конфиги не трогает.
$endMarker
"@

    if (-not (Test-Path $userRulesPath)) {
        Write-TextFile -Path $userRulesPath -Content ("# User Rules`n`n$section`n")
        return @{ Updated = $true; Created = $true }
    }

    $existing = Read-TextFile $userRulesPath
    if ($existing -match 'userModified:\s*mcp:install_forme') {
        Write-Warn "  USER-RULES.md: секция mcp:install_forme помечена как userModified — пропускаю регенерацию."
        return @{ Updated = $false; Skipped = 'userModified' }
    }
    if ($existing -match '(?s)<!-- mcp:install_forme.*?<!-- /mcp:install_forme -->') {
        $newContent = [regex]::Replace(
            $existing,
            '(?s)<!-- mcp:install_forme.*?<!-- /mcp:install_forme -->',
            $section.Replace('$', '$$')
        )
    }
    else {
        $newContent = $existing.TrimEnd() + "`n`n" + $section + "`n"
    }

    Write-TextFile -Path $userRulesPath -Content $newContent
    return @{ Updated = $true; Created = $false }
}

# External-mode replacement for Invoke-McpPhase: reads the install artifacts,
# syncs USER-RULES.md, records `integrations.mcp` in .ai-rules.json. Tool MCP
# configs are NOT written and `manifest.mcpServers` is cleared — the external
# installation owns the server list.
function Invoke-ExternalMcpPhase {
    param(
        [string]$ProjectRoot,
        [hashtable]$Detection,
        [System.Collections.IDictionary]$Manifest,
        [string[]]$ActiveTools,
        [hashtable]$Adapters
    )

    $artifacts = Read-McpInstallArtifacts `
        -ProjectRoot $ProjectRoot `
        -GlobalRoot $Detection.GlobalRoot `
        -ManifestPath $Detection.ManifestPath `
        -RegistryPath $Detection.RegistryPath `
        -Contract $Detection.Contract

    if (-not $artifacts.Project) {
        Write-Warn "  External MCP: проект не найден в registry ($($artifacts.RegistryPath)) по path_code = $ProjectRoot. Секция USER-RULES будет без проектных контейнеров — проверьте регистрацию проекта в установке MCP."
    }

    $updateResult = Update-UserRulesMcpSection -ProjectRoot $ProjectRoot -Artifacts $artifacts

    # Keep the manifest hash of USER-RULES.md in sync with what we just wrote,
    # so the next `update` does not flag our own write as a user modification.
    if ($updateResult.Updated -and $Manifest.files.Contains($script:UserRulesFileName)) {
        $entry = $Manifest.files[$script:UserRulesFileName]
        if ($entry -and -not $entry.userModified) {
            $entry['installedHash'] = Get-FileSha256 (Join-Path $ProjectRoot $script:UserRulesFileName)
        }
    }

    if (-not $Manifest.integrations) { $Manifest.integrations = [ordered]@{} }
    $globalIds = @($artifacts.GlobalServers.Keys)
    $projectIds = @($artifacts.ProjectServers.Keys)
    $Manifest.integrations['mcp'] = [ordered]@{
        mode              = 'external'
        schemaVersion     = $artifacts.Contract.schema_version
        contractSource    = 'install.manifest.json'
        manifestPath      = $Detection.ManifestPath
        registryPath      = $artifacts.RegistryPath
        registryProjectId = if ($artifacts.Project -and $artifacts.Project.id) { [string]$artifacts.Project.id } else { '' }
        globalMcpConfig   = $artifacts.GlobalMcpPath
        projectMcpConfig  = $artifacts.ProjectMcpPath
        globalServerIds   = $globalIds
        projectServerIds  = $projectIds
        userRulesSection  = 'mcp:install_forme'
        detectedAt        = [datetime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
    }

    # The external installation owns the MCP configs; the rules installer
    # manages zero servers in this mode (also disables the restart nag —
    # nothing was rewritten).
    $Manifest.mcpServers = @()

    # Untrack the tool MCP targets a previous MANAGED install may have
    # recorded. The files themselves are NOT deleted (they now belong to the
    # external installation), but keeping them in `manifest.files` would make
    # every subsequent update flag them as drifted/user-modified noise, and
    # `remove` would wrongly delete a config we no longer own.
    if ($ActiveTools -and $Adapters) {
        foreach ($tool in $ActiveTools) {
            $adapter = $Adapters[$tool]
            if (-not $adapter -or -not $adapter.mcp) { continue }
            $mcpTarget = $adapter.mcp.target
            if ($mcpTarget -and $Manifest.files.Contains($mcpTarget)) {
                [void]$Manifest.files.Remove($mcpTarget)
                Write-Info "  [$tool] MCP config: $mcpTarget снят с учёта манифеста (принадлежит внешней установке MCP)."
            }
        }
    }

    return @{
        Artifacts    = $artifacts
        UserRules    = $updateResult
        GlobalCount  = $globalIds.Count
        ProjectCount = $projectIds.Count
    }
}

# ============================================================================
# SECTION 12: AGENTS.MD (READABLE COPY + PATH REWRITER)
# ============================================================================
#
# AGENTS.md is shipped as a fully readable file in the source repository,
# using repo-relative paths (`content/rules/<name>.md`, `content/agents/...`,
# `content/skills/...`). The installer copies it into the project root and,
# in the same step, rewrites every `content/<section>/...` path to the
# per-section canonical installed path resolved from the active tool set
# (see Resolve-CanonicalArtifactLayouts + Convert-AgentsMdPaths). The result
# is that every path in the project-root AGENTS.md resolves to an existing
# file for the active tool(s) — no broken links.
#
# Refresh on update is gated on `userModified` (manifest hash match), so user
# edits are preserved. There are no dynamic blocks and no @-imports injected
# for foreign files or SDD integrations — the installer records those in the
# manifest (`foreignFiles`, `integrations`) for bookkeeping only, and the
# shipped `AGENTS.md` documents how the user can link them manually.

function Update-AgentsMd {
    param(
        [string]$Root,
        [string]$SourceRoot,
        [string[]]$ActiveTools,
        [hashtable]$Adapters,
        [System.Collections.IDictionary]$Manifest
    )
    $agentsPath = Join-Path $Root $script:AgentsMdFileName
    $sourceAgentsPath = Join-Path $SourceRoot $script:AgentsMdFileName

    if (-not (Test-Path $sourceAgentsPath)) { return }

    # Resolve the canonical installed location for every artefact section
    # (rules / agents / commands / skills) so the readable source AGENTS.md
    # can be rewritten into a project-local file with no broken links.
    $layouts = Resolve-CanonicalArtifactLayouts -ActiveTools $ActiveTools `
        -Adapters (Get-SharedSkillsAdapters -Tools $ActiveTools -Adapters $Adapters) -SourceRoot $SourceRoot

    if (-not $layouts -or -not $layouts.Contains('rules')) {
        Write-Warn 'No active tool defines a rules directory; AGENTS.md content/<section>/ paths will not be rewritten.'
        $rulesDir = '{{ rulesDir }}'
        $rulesExt = '{{ rulesExt }}'
    }
    else {
        $rulesDir = [string]$layouts['rules'].Dir
        $rulesExt = [string]$layouts['rules'].Ext
        if (-not $rulesExt) { $rulesExt = 'md' }
    }

    $sourceText = Read-TextFile $sourceAgentsPath
    # 1) Rewrite content/<section>/... → <canonical installed dir>/...
    $rendered = Convert-AgentsMdPaths -Text $sourceText -Layouts $layouts
    # 2) Backward-compat: still substitute the legacy {{ rulesDir }} /
    #    {{ rulesExt }} placeholders for source revisions that pre-date the
    #    rewriter (no-op when the source already uses content/<section>/ paths).
    $rendered = $rendered.Replace('{{ rulesDir }}', $rulesDir).Replace('{{ rulesExt }}', $rulesExt)

    # Copy or refresh only when safe: the file does not exist locally, or it
    # was installed by us previously and has not been user-modified since.
    $shouldRefresh = $false
    if (-not (Test-Path $agentsPath)) {
        $shouldRefresh = $true
    }
    elseif (Test-ForcePath $script:AgentsMdFileName) {
        $shouldRefresh = $true
    }
    elseif ($Manifest.files.Contains($script:AgentsMdFileName)) {
        $entry = $Manifest.files[$script:AgentsMdFileName]
        if (-not $entry.userModified) {
            $currentHash = Get-FileSha256 $agentsPath
            if ($currentHash -eq $entry.installedHash) {
                $shouldRefresh = $true
            }
        }
    }
    if ($shouldRefresh) {
        Write-TextFile -Path $agentsPath -Content $rendered
        $Manifest.files[$script:AgentsMdFileName] = [ordered]@{
            source        = 'AGENTS.md'
            rulesDir      = $rulesDir
            rulesExt      = $rulesExt
            installedHash = (Get-FileSha256 $agentsPath)
        }
    }
    elseif ((Test-Path $agentsPath) -and -not $Manifest.files.Contains($script:AgentsMdFileName)) {
        # Pre-existing AGENTS.md we did NOT write: track as user-owned.
        # Recording it as "ours" with its current hash would make the next
        # update see "installed by us, unchanged" and overwrite the user's
        # file with the rendered template.
        $Manifest.files[$script:AgentsMdFileName] = [ordered]@{
            source        = 'AGENTS.md'
            rulesDir      = $rulesDir
            rulesExt      = $rulesExt
            installedHash = (Get-FileSha256 $agentsPath)
            userModified  = $true
        }
    }
    # Skipped but already tracked: leave the manifest entry as-is (preserves
    # userModified and the installedHash recorded at the time we wrote it).
}

function Get-UniqueMigrationBackupPath {
    param(
        [string]$Root,
        [string]$FileName
    )
    $candidate = Join-Path $Root ($FileName + '.bak.md')
    if (-not (Test-Path $candidate)) { return $candidate }
    $index = 2
    do {
        $candidate = Join-Path $Root ($FileName + ".bak.$index.md")
        $index++
    } while (Test-Path $candidate)
    return $candidate
}

function Invoke-FirstInstallRuleMigration {
    # Move pre-existing root instruction files out of the installer's target
    # paths and preserve their active content inside USER-RULES.md.
    param(
        [string]$Root,
        [string]$SourceRoot
    )
    try {
        if ((Resolve-Path $Root).Path -eq (Resolve-Path $SourceRoot).Path) {
            # The 1c-rules source repository is not an installation target.
            return
        }
    }
    catch {}

    $blocks = @()
    foreach ($name in @('AGENTS.md', 'CLAUDE.md')) {
        $path = Join-Path $Root $name
        if (-not (Test-Path $path -PathType Leaf)) { continue }
        $original = Read-TextFile $path
        $backup = Get-UniqueMigrationBackupPath -Root $Root -FileName $name
        Move-Item -Path $path -Destination $backup
        $backupName = Split-Path -Leaf $backup
        $blocks += "## Migrated from ``$name``"
        $blocks += ''
        $blocks += "Backup: ``$backupName``"
        $blocks += ''
        $blocks += $original.TrimEnd()
        $blocks += ''
        Write-Info "  migrated: $name -> $backupName + USER-RULES.md"
    }
    if ($blocks.Count -eq 0) { return }

    $userRulesPath = Join-Path $Root $script:UserRulesFileName
    if (Test-Path $userRulesPath) {
        $text = Read-TextFile $userRulesPath
    }
    else {
        $template = Join-Path $SourceRoot $script:UserRulesFileName
        $text = if (Test-Path $template) { Read-TextFile $template } else { "# User Rules`n" }
    }

    $startMarker = '<!-- start of migrated content -->'
    $endMarker = '<!-- end of migrated content -->'
    $payload = ($blocks -join "`n").Trim()
    $startIndex = $text.IndexOf($startMarker, [System.StringComparison]::Ordinal)
    $endIndex = $text.IndexOf($endMarker, [System.StringComparison]::Ordinal)
    if ($startIndex -ge 0 -and $endIndex -gt $startIndex) {
        $contentStart = $startIndex + $startMarker.Length
        $existing = $text.Substring($contentStart, $endIndex - $contentStart).Trim()
        $combined = if ($existing) { $existing + "`n`n" + $payload } else { $payload }
        $text = $text.Substring(0, $contentStart) + "`n" + $combined + "`n" + $text.Substring($endIndex)
    }
    else {
        $text = $text.TrimEnd() + "`n`n" + $startMarker + "`n" + $payload + "`n" + $endMarker + "`n"
    }
    Write-TextFile -Path $userRulesPath -Content $text
}

# Place USER-RULES.md, memory.md and LLM-RULES.md from source templates into
# the project root, but ONLY if they do not already exist. The installer never
# overwrites these files — they belong to the user/project (LLM-RULES.md is
# additionally maintained by the /evolve command). Manifest records them with
# `template = $true` so update flows know these are placed-once templates and
# their hashes are not re-validated.
function Place-RootTemplates {
    param(
        [string]$Root,
        [string]$SourceRoot,
        [System.Collections.IDictionary]$Manifest
    )
    $names = @($script:UserRulesFileName, $script:MemoryFileName, $script:LlmRulesFileName)
    foreach ($name in $names) {
        $target = Join-Path $Root $name
        $source = Join-Path $SourceRoot $name
        if (Test-Path $target) {
            # Keep manifest entry consistent if the file was created earlier
            # but is missing from the current manifest (e.g. legacy install).
            if (-not $Manifest.files.Contains($name)) {
                $Manifest.files[$name] = [ordered]@{
                    source        = $name
                    template      = $true
                    installedHash = (Get-FileSha256 $target)
                }
            }
            continue
        }
        if (-not (Test-Path $source)) {
            Write-Warn "Template not found in source: $name"
            continue
        }
        $content = Read-TextFile $source
        Write-TextFile -Path $target -Content $content
        $Manifest.files[$name] = [ordered]@{
            source        = $name
            template      = $true
            installedHash = (Get-FileSha256 $target)
        }
        Write-Info "  placed (template, will not be overwritten on update): $name"
    }
}

# ============================================================================
# SECTION 12b: .dev.env BOOTSTRAP
# ============================================================================
#
# .dev.env is the single source of truth for project parameters used by
# all rules / commands / subagents (code-generation params + infobase
# connection params + web-publish URL for tests).
#
# Behaviour:
#   - If the file already exists in the project root — preserve every user
#     value. Migrations may append missing USE_EDT, CODE_OWNER and TOOL_*
#     keys; a missing CODE_OWNER is asked when a person can answer.
#   - If missing — render from the source `.dev.env.example` template,
#     auto-fill what we can detect (PLATFORM_VERSION from Configuration.xml,
#     PLATFORM_PATH from C:\Program Files\1cv8\, PREFIX from extension's
#     NamePrefix), ask once whether the project uses EDT and who owns the
#     code (CODE_OWNER), and either prompt the
#     user for the remaining setup values (interactive mode) or use documented
#     defaults / leave optional values empty with a warning (non-interactive).
#
# Critical fields (treated as blocking for IB-related commands when empty):
#   PREFIX, COMPANY, DEVELOPER, PLATFORM_VERSION, PLATFORM_PATH,
#   INFOBASE_PATH.
# Recommended fields (warned about, but not blocking):
#   IB_USER, INFOBASE_PUBLISH_URL.
# Defaulted fields (empty = silently fall back to a documented default;
# never re-asked at task time):
#   IB_PASSWORD (empty = no password; /P omitted),
#   LOG_PATH    (empty = $env:TEMP\1cv8.log),
#   SUBAGENT_MODEL_CODING / SUBAGENT_MODEL_ANALYSIS / SUBAGENT_MODEL_LIGHT
#   (empty = AI client default model; see SECTION 7b),
#   AGENT_MODEL (empty = the agent applies the profile of the model it knows
#   it runs; a slug decides only for an agent that cannot tell; off = no
#   profile; edited by the /rulesmodel command),
#   ORCHESTRATION (empty = standard; toggled by the /economymode command),
#   QUICKFIX_MAX_LINES (empty = 40; quick-fix line budget),
#   FIX_MAX_RETRIES=3 (fix-and-recheck rounds after the initial failure),
#   DEBUG_FAST_PATH (empty = standard; debugging fast-path mode),
#   VERIFICATION_DEPTH (empty = standard; code-verification depth, toggled by
#   the /sdlc command; /litemode is a compatibility alias),
#   CAVEMAN (empty = auto; caveman communication-style auto-activation, toggled
#   by the /caveman command),
#   METADATA_PREVIEW (empty = auto; when the wrapper -Preview runs before a
#   metadata write, toggled by the /previewmode command),
#   PLATFORM_ARGS / IBCMD_ARGS (empty = no extra platform arguments; passed to
#   1cv8.exe / ibcmd by the 1c-metadata-manage db-* / epf-* tools),
#   SUPPORT_GUARD (empty = deny; reaction of the vendor-support guard in the
#   1c-metadata-manage mutating tools — deny | warn | off).
#   DANGEROUS_COMMANDS_HOOK (empty = off; on = the agent hooks deny the
#   dangerous 1C commands of dangerous-commands.json; set by -DangerousCommandsHook).
#   SUPPORT_API_URL (empty = the default support-service endpoint; SUPPORT_KEY
#   and SUPPORT_EMAIL stay empty until the user fills them in — see SECTION 5).

function Find-PlatformPath {
    # Returns the path to the most recent installed 1C platform under
    # `C:\Program Files\1cv8\<version>\bin\1cv8.exe` or its (x86) sibling,
    # or empty string when nothing is found.
    param([string]$PreferredVersion)

    $roots = @()
    foreach ($pf in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) {
        if (-not $pf) { continue }
        $r = Join-Path $pf '1cv8'
        if (Test-Path $r) { $roots += $r }
    }
    if ($roots.Count -eq 0) { return '' }

    $candidates = @()
    foreach ($r in $roots) {
        $dirs = Get-ChildItem -Directory -Path $r -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match '^\d+(\.\d+){2,3}$' -and (Test-Path (Join-Path $_.FullName 'bin\1cv8.exe')) }
        foreach ($d in $dirs) {
            $verParts = ($d.Name -split '\.') | ForEach-Object { [int]$_ }
            while ($verParts.Count -lt 4) { $verParts += 0 }
            $candidates += [PSCustomObject]@{
                Path     = $d.FullName
                Version  = $d.Name
                SortKey  = ($verParts[0] * 1000000000L) + ($verParts[1] * 1000000L) + ($verParts[2] * 1000L) + $verParts[3]
            }
        }
    }
    if ($candidates.Count -eq 0) { return '' }

    if ($PreferredVersion -and $PreferredVersion -match '^\d+(\.\d+){1,3}$') {
        $prefMatch = $candidates | Where-Object { $_.Version.StartsWith($PreferredVersion + '.') -or $_.Version -eq $PreferredVersion } |
            Sort-Object SortKey -Descending | Select-Object -First 1
        if ($prefMatch) { return $prefMatch.Path }
    }
    return ($candidates | Sort-Object SortKey -Descending | Select-Object -First 1).Path
}

function Read-DevEnvKeys {
    # Parses a .dev.env file and returns an ordered hashtable of keys → values
    # for the lines that look like KEY=VALUE (no comments, no blanks).
    param([string]$Path)

    $result = [ordered]@{}
    if (-not (Test-Path $Path)) { return $result }
    foreach ($line in (Get-Content -Path $Path -Encoding UTF8 -ErrorAction SilentlyContinue)) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        $trim = $line.TrimStart()
        if ($trim.StartsWith('#')) { continue }
        if ($trim -match '^([A-Z_][A-Z0-9_]*)\s*=\s*(.*)$') {
            $result[$Matches[1]] = $Matches[2]
        }
    }
    return $result
}

function Get-SourceScanSkipDirs {
    # Directories that never hold 1C sources: installed rules and dependencies.
    return @('.git', '.dsh', '.cursor', '.claude', '.kilo', '.kilocode', '.codex', '.agents',
        '.opencode', '.kimi-code', '.qwen', '.commandcode', '.cline', '.zcode',
        '.mimocode', '.pi', '.github', '.windsurf', '.roo', '.gemini', '.kiro',
        '.codeassistant', '.ai-agent', 'node_modules', '.venv')
}

function Find-SourceFormats {
    # Which source formats the working tree holds: EDT projects (`.project` plus
    # `DT-INF/` or `src/Configuration/Configuration.mdo`) and Designer dumps
    # (`Configuration.xml`). Looks at the project root and three levels below -
    # an EDT workspace keeps the projects in subdirectories - and at EXPORT_PATH.
    # Reads directory listings only; links are not followed.
    param(
        [string]$Root,
        [string]$ExportPath
    )
    $skipDirs = Get-SourceScanSkipDirs
    $edt = @()
    $designer = @()
    $level = @($Root)
    if ($ExportPath) {
        $exportAbs = if ([IO.Path]::IsPathRooted($ExportPath)) { $ExportPath } else { Join-Path $Root $ExportPath }
        if (Test-Path -LiteralPath (Join-Path $exportAbs 'Configuration.xml') -PathType Leaf) { $designer += $exportAbs }
    }
    for ($depth = 0; $depth -le 3 -and $level.Count -gt 0; $depth++) {
        $next = @()
        foreach ($dir in $level) {
            # .NET checks: a tree may have thousands of directories at this depth.
            $isEdtProject = [IO.File]::Exists([IO.Path]::Combine($dir, '.project')) -and
                ([IO.Directory]::Exists([IO.Path]::Combine($dir, 'DT-INF')) -or
                [IO.File]::Exists([IO.Path]::Combine($dir, 'src', 'Configuration', 'Configuration.mdo')))
            if ($isEdtProject) {
                # A root project may sit beside a Designer dump, so only a nested
                # EDT project ends the descent; the sources of the root one are
                # skipped below.
                $edt += $dir
                if ($depth -gt 0) { continue }
            }
            if ([IO.File]::Exists([IO.Path]::Combine($dir, 'Configuration.xml'))) {
                if ($designer -notcontains $dir) { $designer += $dir }
                continue
            }
            if ($depth -eq 3) { continue }
            foreach ($sub in @(Get-ChildItem -LiteralPath $dir -Directory -Force -ErrorAction SilentlyContinue)) {
                if ($skipDirs -contains $sub.Name) { continue }
                if ($isEdtProject -and $sub.Name -in @('src', 'DT-INF')) { continue }
                if ($sub.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
                $next += $sub.FullName
            }
        }
        $level = $next
    }
    return @{ Edt = @($edt); Designer = @($designer) }
}

function Resolve-EdtUsageDefault {
    # Default for USE_EDT taken from the tree: 'true' only when it holds an EDT
    # project and no Designer dump. Both formats = the user decides which one is
    # authoritative (edt-workflow.md), so the default stays 'false'.
    param(
        [string]$Root,
        [string]$ExportPath
    )
    $formats = Find-SourceFormats -Root $Root -ExportPath ([string]$ExportPath).Trim().Trim('"', "'")
    $edtPath = ''
    if ($formats.Edt.Count -gt 0) {
        $edtPath = $formats.Edt[0].Substring($Root.TrimEnd('\', '/').Length).TrimStart('\', '/').Replace('\', '/')
        if (-not $edtPath) { $edtPath = '.' }
    }
    $value = if ($edtPath -and $formats.Designer.Count -eq 0) { 'true' } else { 'false' }
    return @{ Value = $value; EdtPath = $edtPath; Hybrid = ([bool]$edtPath -and $formats.Designer.Count -gt 0) }
}

function Test-InitialDumpSources {
    # Ignore installed rules and dependencies, but include partial dumps and EDT.
    param([string]$Root)

    $skipDirs = Get-SourceScanSkipDirs
    $pending = New-Object 'System.Collections.Generic.Queue[string]'
    $pending.Enqueue($Root)
    while ($pending.Count -gt 0) {
        foreach ($item in (Get-ChildItem -LiteralPath $pending.Dequeue() -Force -ErrorAction Stop)) {
            if ($item.PSIsContainer) {
                if ($skipDirs -contains $item.Name) { continue }
                # Unknown linked source trees are not an empty project.
                if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { return $true }
                $pending.Enqueue($item.FullName)
            }
            elseif ($item.Name -in @('Configuration.xml', 'ConfigurationExtension.xml', 'ConfigDumpInfo.xml') -or
                $item.Extension -in @('.bsl', '.mdo')) { return $true }
        }
    }
    return $false
}

function Invoke-InitialSourceDump {
    # Optional first-install step. Installation is already complete; a declined
    # or failed export must not undo it. Never infer consent from installer flags.
    param([string]$Root, [string]$SourceRoot, [System.Collections.IDictionary]$Manifest)

    $envPath = Join-Path $Root $script:DevEnvFileName
    $settings = Read-DevEnvKeys -Path $envPath
    foreach ($key in @($settings.Keys)) {
        $value = ([string]$settings[$key]).Trim()
        if ($value.Length -ge 2 -and (($value.StartsWith('"') -and $value.EndsWith('"')) -or
            ($value.StartsWith("'") -and $value.EndsWith("'")))) { $value = $value.Substring(1, $value.Length - 2) }
        $settings[$key] = $value
    }
    if ([string]::IsNullOrWhiteSpace($settings['INFOBASE_PATH'])) { return }
    try {
        if (Test-InitialDumpSources -Root $Root) { return }
        foreach ($key in @('EXPORT_PATH', 'EXTENSIONS_PATH')) {
            if (-not $settings[$key]) { continue }
            $sourcePath = if ([IO.Path]::IsPathRooted($settings[$key])) { $settings[$key] } else { Join-Path $Root $settings[$key] }
            if ((Test-Path -LiteralPath $sourcePath -PathType Container) -and (Test-InitialDumpSources -Root $sourcePath)) { return }
        }
        Write-Info 'В проекте нет исходников 1С, но в .dev.env указана информационная база.'
        if ($NonInteractive -or $AssumeYes) {
            Write-Info 'Выгрузка необязательна и пропущена без диалога. Для выгрузки позже запустите /loadfrom1cbase full.'
            return
        }
        $extension = ([string]$settings['EXTENSION_NAME']).Trim()
        $relativeDestination = ([string]$settings['EXPORT_PATH']).Trim()
        $newPaths = [ordered]@{}
        if ($extension) {
            if ($extension -in @('.', '..') -or $extension -match '[\\/:*?"<>|]') {
                throw 'EXTENSION_NAME не подходит для имени каталога; выберите цель через /loadfrom1cbase full.'
            }
            $extensionsRoot = ([string]$settings['EXTENSIONS_PATH']).Trim()
            if (-not $extensionsRoot) { $extensionsRoot = 'src/cfe'; $newPaths['EXTENSIONS_PATH'] = $extensionsRoot }
            $relativeDestination = Join-Path $extensionsRoot $extension
        }
        elseif (-not $relativeDestination) {
            $relativeDestination = 'src/cf'
            $newPaths['EXPORT_PATH'] = $relativeDestination
        }
        $destination = if ([IO.Path]::IsPathRooted($relativeDestination)) {
            [IO.Path]::GetFullPath($relativeDestination)
        } else { [IO.Path]::GetFullPath((Join-Path $Root $relativeDestination)) }
        $targetLabel = if ($extension) { "расширение $extension" } else { 'основная конфигурация' }
        Write-Info "Цель: $targetLabel. Каталог XML-выгрузки: $destination"
        if (-not (Read-YesNo 'Выгрузить исходники из указанной ИБ сейчас? Отказ не отменяет установку правил.' $false)) {
            Write-Info 'Выгрузка пропущена. Позже можно запустить /loadfrom1cbase full.'
            return
        }
        # Complex target selection and EDT conversion belong to the agent command.
        if ($settings['USE_EDT'] -eq 'true') {
            Write-Info 'Для EDT выполните /loadfrom1cbase full через агента: он выберет отдельный каталог XML-выгрузки.'
            return
        }
        if (Test-Path -LiteralPath $destination) {
            if (-not (Test-Path -LiteralPath $destination -PathType Container) -or
                (Get-ChildItem -LiteralPath $destination -Force -ErrorAction Stop | Select-Object -First 1)) {
                throw 'Каталог выгрузки уже содержит файлы. Для выбора безопасного назначения выполните /loadfrom1cbase full.'
            }
        }
        $kind = ([string]$settings['INFOBASE_KIND']).Trim()
        if (-not $kind) { $kind = 'file' }
        $dumpArgs = @{ ConfigDir = $destination; Mode = 'Full' }
        if ($kind -eq 'server') {
            $connection = ([string]$settings['INFOBASE_PATH']).Trim() -split '[/\\]', 2
            if ($connection.Count -ne 2 -or -not $connection[0] -or -not $connection[1]) {
                throw 'Для серверной ИБ INFOBASE_PATH должен иметь вид server/base.'
            }
            $dumpArgs.InfoBaseServer = $connection[0]
            $dumpArgs.InfoBaseRef = $connection[1]
        }
        elseif ($kind -eq 'file') {
            $dumpArgs.InfoBasePath = $settings['INFOBASE_PATH']
        }
        else { throw 'INFOBASE_KIND должен быть file или server.' }
        if ($settings['PLATFORM_PATH']) { $dumpArgs.V8Path = $settings['PLATFORM_PATH'] }
        if ($settings['IB_USER']) { $dumpArgs.UserName = $settings['IB_USER'] }
        if ($settings['IB_PASSWORD']) { $dumpArgs.Password = $settings['IB_PASSWORD'] }
        if ($extension) { $dumpArgs.Extension = $extension }
        $dumpScript = Join-Path $SourceRoot 'content/skills/1c-metadata-manage/tools/1c-db-ops/scripts/db-dump-xml.ps1'
        if (-not (Test-Path -LiteralPath $dumpScript -PathType Leaf)) { throw 'Скрипт db-dump-xml.ps1 не найден в комплекте правил.' }
        if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
            throw 'В этой ОС выгрузку выполняет агент через /loadfrom1cbase full.'
        }

        # Persist only newly chosen source roots; preserve all other user settings.
        if ($newPaths.Count -gt 0) {
            $envText = Read-TextFile $envPath
            $newline = if ($envText.Contains("`r`n")) { "`r`n" } else { "`n" }
            foreach ($key in $newPaths.Keys) {
                $pattern = '(?m)^' + $key + '\s*=[^\r\n]*'
                $entry = $key + '=' + $newPaths[$key]
                if ([regex]::IsMatch($envText, $pattern)) {
                    $envText = [regex]::Replace($envText, $pattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($match) $entry })
                }
                else {
                    if ($envText -and -not $envText.EndsWith("`n")) { $envText += $newline }
                    $envText += $entry + $newline
                }
            }
            Write-TextFile -Path $envPath -Content $envText
            if ($Manifest -and $Manifest.files.Contains($script:DevEnvFileName)) {
                $Manifest.files[$script:DevEnvFileName].installedHash = Get-FileSha256 $envPath
                Write-Manifest -Root $Root -Manifest $Manifest
            }
        }
        Write-Info "Выгрузка исходников в $destination"
        Push-Location -LiteralPath $Root
        try {
            # Call operator contains the child script's exit; no command-string
            # interpolation and no credentials in installer output.
            $global:LASTEXITCODE = 0
            & $dumpScript @dumpArgs
            $dumpExitCode = $LASTEXITCODE
        }
        finally { Pop-Location }
        if ($dumpExitCode -ne 0 -or -not (Test-Path -LiteralPath (Join-Path $destination 'Configuration.xml') -PathType Leaf)) {
            throw 'Выгрузка не подтверждена. Проверьте сообщения скрипта и повторите /loadfrom1cbase full через агента.'
        }
        Write-Info 'Исходники выгружены. Правила установлены; файлы выгрузки принадлежат проекту.'
        return $true
    }
    catch {
        Write-Warn $_.Exception.Message
        Write-Info 'Правила установлены. Необязательная выгрузка не завершена; продолжите через /loadfrom1cbase full.'
    }
    finally { $global:LASTEXITCODE = 0 }
}

function Set-DevEnvValue {
    # In-place rewrite of a single KEY= line in the rendered template text.
    # Idempotent: only the first occurrence of `<Key>=...` at line start is
    # touched. If the key is not present, the text is returned unchanged.
    param(
        [string]$Text,
        [string]$Key,
        [string]$Value
    )
    if (-not $Text) { return $Text }
    $pattern = '(?m)^' + [regex]::Escape($Key) + '=.*$'
    $escVal = $Value -replace '\$', '$$$$'
    return [regex]::Replace($Text, $pattern, ($Key + '=' + $escVal), 1)
}

function Read-Required {
    # Asks the user for a value. Empty input returns empty string and lets the
    # caller decide whether to leave the field blank.
    param(
        [string]$Prompt,
        [string]$DefaultValue
    )
    if ($NonInteractive) { return $DefaultValue }
    $hint = if ($DefaultValue) { " [$DefaultValue]" } else { '' }
    $ans = Read-Host "$Prompt$hint"
    if ([string]::IsNullOrWhiteSpace($ans)) { return $DefaultValue }
    return $ans.Trim()
}

function Place-DevEnv {
    param(
        [string]$Root,
        [string]$SourceRoot,
        [System.Collections.IDictionary]$Manifest
    )
    $target = Join-Path $Root $script:DevEnvFileName
    $source = Join-Path $SourceRoot $script:DevEnvExampleName

    if (-not (Test-Path $source)) {
        Write-Warn "Template not found in source: $script:DevEnvExampleName"
        return
    }

    if (Test-Path $target) {
        if (-not $Manifest.files.Contains($script:DevEnvFileName)) {
            $Manifest.files[$script:DevEnvFileName] = [ordered]@{
                source        = $script:DevEnvExampleName
                template      = $true
                installedHash = (Get-FileSha256 $target)
            }
        }
        Ensure-ToolPolicySettings -Root $Root -SourceRoot $SourceRoot -Manifest $Manifest
        Write-Info "  .dev.env: already exists, leaving user values untouched"
        return
    }

    # Detect what we can without asking
    $info = Get-1cProjectInfo -Root $Root
    $detectedVersion = if ($info.PlatformVersion) { $info.PlatformVersion } else { '' }
    $detectedPath    = Find-PlatformPath -PreferredVersion $detectedVersion
    $detectedPrefix  = if ($info.NamePrefix) { $info.NamePrefix } else { '' }

    $text = Read-TextFile $source

    # Prefill auto-detected values
    if ($detectedVersion) { $text = Set-DevEnvValue -Text $text -Key 'PLATFORM_VERSION' -Value $detectedVersion }
    if ($detectedPath)    { $text = Set-DevEnvValue -Text $text -Key 'PLATFORM_PATH'    -Value $detectedPath }
    if ($detectedPrefix)  { $text = Set-DevEnvValue -Text $text -Key 'PREFIX'           -Value $detectedPrefix }

    # Interactive prompts for the human-only fields
    $edtDefault = Resolve-EdtUsageDefault -Root $Root
    $edtUsage = $edtDefault.Value
    if (-not $NonInteractive) {
        Write-Info ''
        Write-Info '  Заполнение .dev.env (Enter — оставить поле пустым/значением по умолчанию):'
        if (-not $detectedPrefix)  { $val = Read-Required 'PREFIX (префикс новых объектов, напр. рлф)' '';                                     if ($val) { $text = Set-DevEnvValue -Text $text -Key 'PREFIX'              -Value $val } }
        $val = Read-Required 'COMPANY (название компании/проекта для комментариев)' '';                                                       if ($val) { $text = Set-DevEnvValue -Text $text -Key 'COMPANY'             -Value $val }
        $val = Read-Required 'DEVELOPER (идентификатор разработчика)'                ''; if (-not $val) { $val = $env:USERNAME };             if ($val) { $text = Set-DevEnvValue -Text $text -Key 'DEVELOPER'           -Value $val }
        if (-not $detectedVersion) { $val = Read-Required 'PLATFORM_VERSION (мин. совместимость, напр. 8.3.23)' '';                            if ($val) { $text = Set-DevEnvValue -Text $text -Key 'PLATFORM_VERSION'    -Value $val } }
        if (-not $detectedPath)    { $val = Read-Required 'PLATFORM_PATH (каталог установки 1С, содержит bin\1cv8.exe)' '';                    if ($val) { $text = Set-DevEnvValue -Text $text -Key 'PLATFORM_PATH'       -Value $val } }
        $kindAns = Read-Choice 'INFOBASE_KIND' @('file', 'server') 'file';                                                                     $text = Set-DevEnvValue -Text $text -Key 'INFOBASE_KIND' -Value $kindAns
        $val = Read-Required 'INFOBASE_PATH (путь к файловой ИБ или строка подключения)'  '';                                                  if ($val) { $text = Set-DevEnvValue -Text $text -Key 'INFOBASE_PATH'       -Value $val }
        $val = Read-Required 'IB_USER (пусто — без аутентификации, /N опускается)'         '';                                                  if ($val) { $text = Set-DevEnvValue -Text $text -Key 'IB_USER'             -Value $val }
        $val = Read-Required 'IB_PASSWORD (пусто — без пароля, /P опускается; не храните прод-пароли)' '';                                       if ($val) { $text = Set-DevEnvValue -Text $text -Key 'IB_PASSWORD'         -Value $val }
        $val = Read-Required 'LOG_PATH (файл лога Designer''а; пусто — $env:TEMP\1cv8.log)' '';                                                if ($val) { $text = Set-DevEnvValue -Text $text -Key 'LOG_PATH'            -Value $val }
        $val = Read-Required 'INFOBASE_PUBLISH_URL (URL веб-публикации для UI-тестов; пусто — UI-тесты пропускаются)' '';                      if ($val) { $text = Set-DevEnvValue -Text $text -Key 'INFOBASE_PUBLISH_URL' -Value $val }
        $edtHint = if ($edtDefault.EdtPath) { " (найден проект EDT: $($edtDefault.EdtPath))" } else { '' }
        $edtSuggested = if ($edtDefault.Value -eq 'true') { 'да' } else { 'нет' }
        $edtAnswer = Read-Choice "Используется ли в этом проекте 1C:EDT$($edtHint)? Это повлияет на рекомендации и EDT-интеграции" @('да', 'нет') $edtSuggested
        $edtUsage = if ($edtAnswer -eq 'да') { 'true' } else { 'false' }
    }
    $text = Set-DevEnvValue -Text $text -Key $script:UseEdtKey -Value $edtUsage

    # Code owner (CODE_OWNER): asked with an explanation of both owners when a
    # person can answer, otherwise the default 'user'. If the template lacks
    # the key, Ensure-CodeOwnerSetting appends it and reuses this answer.
    $codeOwner = Resolve-CodeOwnerAnswer
    $text = Set-DevEnvValue -Text $text -Key $script:CodeOwnerKey -Value $codeOwner

    # Existing .dev.env files returned above. A silent init without a choice
    # leaves selection to the agent that knows the model it actually runs.
    $agentModel = if ($script:Command -eq 'init' -and $script:AgentModel) {
        Resolve-RequestedAgentModel -Raw $script:AgentModel
    } else {
        Read-AgentModelChoice
    }
    if ($agentModel) { $text = Set-DevEnvValue -Text $text -Key $script:AgentModelKey -Value $agentModel }

    # Persist subagent model tiers. The values were either asked once during
    # agent placement (Resolve-ModelTiers, init without .dev.env) or are still
    # unset; ask here only if placement never ran (e.g. degenerate tool set).
    if ($null -eq $script:ModelTierValues -and -not $NonInteractive) {
        Resolve-ModelTiers -Root $Root | Out-Null
    }
    if ($script:ModelTierValues) {
        foreach ($tier in @($script:ModelTierKeys.Keys)) {
            $mval = [string]$script:ModelTierValues[$tier]
            if ($mval) { $text = Set-DevEnvValue -Text $text -Key $script:ModelTierKeys[$tier] -Value $mval }
        }
    }

    Write-TextFile -Path $target -Content $text
    $Manifest.files[$script:DevEnvFileName] = [ordered]@{
        source        = $script:DevEnvExampleName
        template      = $true
        installedHash = (Get-FileSha256 $target)
    }

    Write-Info "  placed: .dev.env (single source of truth for project parameters)"
    if ($detectedVersion) { Write-Info "    autodetected PLATFORM_VERSION = $detectedVersion" }
    if ($detectedPath)    { Write-Info "    autodetected PLATFORM_PATH    = $detectedPath" }
    if ($detectedPrefix)  { Write-Info "    autodetected PREFIX           = $detectedPrefix" }
    Write-Info "    USE_EDT = $edtUsage"
    if ($edtDefault.EdtPath -and -not $edtDefault.Hybrid) {
        Write-Info "      (в дереве найден проект EDT: $($edtDefault.EdtPath))"
    }
    if ($edtDefault.Hybrid) {
        Write-Warn "    Найдены и проект EDT ($($edtDefault.EdtPath)), и выгрузка Конфигуратора: решите, какая из них основная (edt-workflow.md)."
    }
    Write-Info "    CODE_OWNER = $codeOwner"
    if ($agentModel -eq 'off') {
        Write-Info '    AGENT_MODEL=off — профили выключены.'
    }
    elseif ($agentModel) {
        Write-Info ("    AGENT_MODEL = $agentModel (" + [string]$script:AgentModelProfiles[$agentModel] + ") — профиль правил model-$agentModel.md")
    }
    else {
        Write-Info '    AGENT_MODEL не задан — агент сам применит профиль своей модели, если он есть (задать явно: /rulesmodel <модель>, выключить: /rulesmodel off)'
    }

    # Final sanity check: report only operation-scoped empty fields. No field
    # is globally mandatory; advisory values must never be presented as errors.
    $values = Read-DevEnvKeys -Path $target
    $operationScopedEmpty = @()
    foreach ($k in @('PLATFORM_VERSION', 'PLATFORM_PATH', 'INFOBASE_PATH', 'INFOBASE_PUBLISH_URL')) {
        if (-not $values.Contains($k) -or [string]::IsNullOrWhiteSpace($values[$k])) { $operationScopedEmpty += $k }
    }
    if ($operationScopedEmpty.Count -gt 0) {
        Write-Info ("  .dev.env: operation-scoped fields left empty: " + ($operationScopedEmpty -join ', '))
        Write-Info '  This is valid; the relevant command will ask or apply its documented fallback when invoked.'
    }
}

function Ensure-ToolPolicySettings {
    # Append only missing policy keys from the canonical template. Never infer
    # availability from installation, rewrite choices, or prompt during update.
    param(
        [string]$Root,
        [string]$SourceRoot,
        [System.Collections.IDictionary]$Manifest
    )

    $target = Join-Path $Root $script:DevEnvFileName
    $source = Join-Path $SourceRoot $script:DevEnvExampleName
    if (-not (Test-Path -LiteralPath $target -PathType Leaf) -or
        -not (Test-Path -LiteralPath $source -PathType Leaf)) { return }

    $values = Read-DevEnvKeys -Path $target
    $template = Read-DevEnvKeys -Path $source
    $missing = @($template.Keys | Where-Object { $_ -match '^TOOL_[A-Z_]+$' -and -not $values.Contains($_) })
    if ($missing.Count -eq 0) { return }

    $text = Read-TextFile $target
    $newline = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    if ($text.Length -gt 0 -and -not $text.EndsWith("`n")) { $text += $newline }
    $text += $newline + '# Tool policy: auto (default), off, required; availability is checked separately.' + $newline
    foreach ($key in $missing) {
        $value = 'auto'
        if ($key -eq 'TOOL_AGENT_DESKTOP' -and $values.Contains('TOOL_WINDOWS_MCP')) {
            $value = $values['TOOL_WINDOWS_MCP']
        }
        $text += $key + '=' + $value + $newline
    }
    Write-TextFile -Path $target -Content $text
    if ($Manifest.files.Contains($script:DevEnvFileName)) {
        $Manifest.files[$script:DevEnvFileName]['installedHash'] = Get-FileSha256 $target
    }
    Write-Info ('  .dev.env: added missing tool policy keys (' + ($missing -join ', ') + ')')
}

function Ensure-EdtUsageSetting {
    # Migration for projects whose user-owned .dev.env predates USE_EDT.
    # It runs on update / add, where it would be the only interactive question
    # of an otherwise unattended run — so it never asks. The value follows the
    # tree (Resolve-EdtUsageDefault) and is reported; the question itself
    # belongs to /installtools and /install-edt-mcp, which the user invokes
    # deliberately.
    param(
        [string]$Root,
        [System.Collections.IDictionary]$Manifest
    )

    $target = Join-Path $Root $script:DevEnvFileName
    if (-not (Test-Path $target -PathType Leaf)) { return }

    $values = Read-DevEnvKeys -Path $target
    $current = if ($values.Contains($script:UseEdtKey)) { ([string]$values[$script:UseEdtKey]).Trim().ToLowerInvariant() } else { '' }
    if ($current -in @('true', 'false')) { return }

    $exportPath = if ($values.Contains('EXPORT_PATH')) { [string]$values['EXPORT_PATH'] } else { '' }
    $edtDefault = Resolve-EdtUsageDefault -Root $Root -ExportPath $exportPath
    $edtUsage = $edtDefault.Value

    $text = Read-TextFile $target
    if ($text -match ('(?m)^' + [regex]::Escape($script:UseEdtKey) + '=')) {
        $text = Set-DevEnvValue -Text $text -Key $script:UseEdtKey -Value $edtUsage
    }
    else {
        $newline = if ($text.EndsWith("`r`n")) { '' } elseif ($text.EndsWith("`n")) { '' } else { [Environment]::NewLine }
        $text += $newline + [Environment]::NewLine +
            '# Uses 1C:EDT in this project; true activates the EDT branch of the ruleset' + [Environment]::NewLine +
            '# (content/rules/edt-workflow.md) and the EDT-MCP recommendation in /installtools.' + [Environment]::NewLine +
            'USE_EDT=' + $edtUsage + [Environment]::NewLine
    }

    Write-TextFile -Path $target -Content $text
    if ($Manifest.files.Contains($script:DevEnvFileName)) {
        $Manifest.files[$script:DevEnvFileName]['installedHash'] = Get-FileSha256 $target
    }
    if ($edtUsage -eq 'true') {
        Write-Info "  .dev.env: added USE_EDT=true (найден проект EDT: $($edtDefault.EdtPath); выгрузки Конфигуратора нет)"
        Write-Info '    Если проект ведётся не в EDT, исправьте значение в .dev.env на false.'
        return
    }
    if ($edtDefault.Hybrid) {
        Write-Warn "  .dev.env: added USE_EDT=false, но в дереве есть и проект EDT ($($edtDefault.EdtPath)), и выгрузка Конфигуратора."
        Write-Warn '    Решите, какая из них основная (edt-workflow.md), и при работе в EDT впишите в .dev.env USE_EDT=true.'
        return
    }
    Write-Info "  .dev.env: added USE_EDT=$edtUsage (проект EDT в дереве не найден)"
    Write-Info '    Проект разрабатывается в 1C:EDT? Запустите /installtools или /install-edt-mcp — они спросят и запишут USE_EDT=true (можно просто исправить значение в .dev.env).'
}

function Test-CodeOwnerPromptAllowed {
    # The code-owner question needs a person at the console. With
    # -NonInteractive, or when input is redirected (an agent shell, CI), no
    # prompt is shown: an update must never block or fail on it.
    if ($NonInteractive) { return $false }
    try { return -not [Console]::IsInputRedirected } catch { return $false }
}

function Read-CodeOwnerChoice {
    # Explains both owners and returns 'user' or 'agent'. Enter, an unknown
    # answer or a failing prompt keep the default 'user'.
    Write-Info ''
    Write-Info '  Кто владелец кода проекта? От ответа зависит, чьим правилам агент следует при правках.'
    Write-Info '    [1] Пользователь (по умолчанию). Правила задаёте вы: агент следует архитектуре и соглашениям,'
    Write-Info '        которые уже есть в коде, меняет только то, что нужно задаче, а о посторонних проблемах сообщает.'
    Write-Info '    [2] Модель. Правила устройства кода задаёт агент: он ведёт собственный код проекта как владелец,'
    Write-Info '        по ходу задачи объединяет дублирующийся код и исправляет связанную структуру.'
    Write-Info '        Правок и расхода токенов заметно больше, итоговый diff нужно просматривать внимательнее.'
    Write-Info '    В обоих случаях типовой код поставщика, обязательные проверки и подтверждение опасных действий не меняются.'
    $choice = '1'
    try { $choice = [string](Read-Required '  Владелец кода (1 — пользователь, 2 — модель)' '1') } catch { $choice = '1' }
    if ($choice.Trim() -match '^(2|agent|модель)$') { return 'agent' }
    return 'user'
}

function Resolve-CodeOwnerAnswer {
    # Returns the CODE_OWNER value for this run; the question fires at most once.
    if ($null -ne $script:CodeOwnerAnswer) { return $script:CodeOwnerAnswer }
    $script:CodeOwnerAsked = [bool](Test-CodeOwnerPromptAllowed)
    $script:CodeOwnerAnswer = if ($script:CodeOwnerAsked) { Read-CodeOwnerChoice } else { 'user' }
    return $script:CodeOwnerAnswer
}

function Ensure-CodeOwnerSetting {
    # Migration for a .dev.env that predates CODE_OWNER. Unlike USE_EDT, the
    # key is asked on update / add / init over an existing file as well: the
    # owner changes how agents edit code, so an explicit answer beats a silent
    # default. The question appears only where a person can answer
    # (Test-CodeOwnerPromptAllowed); otherwise 'user' is written and reported.
    # A present key - empty or invalid included - is the user's and is never
    # touched.
    param(
        [string]$Root,
        [System.Collections.IDictionary]$Manifest
    )

    $target = Join-Path $Root $script:DevEnvFileName
    if (-not (Test-Path -LiteralPath $target -PathType Leaf)) { return }
    $values = Read-DevEnvKeys -Path $target
    if ($values.Contains($script:CodeOwnerKey)) { return }

    $codeOwner = Resolve-CodeOwnerAnswer
    $text = Read-TextFile $target
    $newline = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    if ($text.Length -gt 0 -and -not $text.EndsWith("`n")) { $text += $newline }
    $text += $newline +
        '# Владелец кода: user — агент следует правилам, уже принятым в коде (по умолчанию);' + $newline +
        '# agent — устройство собственного кода проекта задаёт агент (dev-standards-env-process.md → CODE_OWNER).' + $newline +
        $script:CodeOwnerKey + '=' + $codeOwner + $newline
    Write-TextFile -Path $target -Content $text
    if ($Manifest.files.Contains($script:DevEnvFileName)) {
        $Manifest.files[$script:DevEnvFileName]['installedHash'] = Get-FileSha256 $target
    }
    if ($script:CodeOwnerAsked) {
        Write-Info "  .dev.env: added CODE_OWNER=$codeOwner"
    }
    else {
        Write-Info '  .dev.env: added CODE_OWNER=user — владелец кода пользователь; вопрос не задан, потому что запуск идёт без интерактивного ввода.'
        Write-Info '    Чтобы устройство кода задавал агент, впишите в .dev.env CODE_OWNER=agent.'
    }
}

function Ensure-SupportSettings {
    # Migration for projects whose user-owned .dev.env predates the support
    # channel (/support, /supportstatus). Appends the missing keys as empty
    # placeholders and never touches a filled-in value: the key itself is a
    # secret that ships with the MCP distribution, so the installer has nothing
    # to auto-fill and nothing to ask about in an unattended run.
    param(
        [string]$Root,
        [System.Collections.IDictionary]$Manifest
    )

    $target = Join-Path $Root $script:DevEnvFileName
    if (-not (Test-Path $target -PathType Leaf)) { return }

    $values = Read-DevEnvKeys -Path $target
    $missing = @($script:SupportKeys | Where-Object { -not $values.Contains($_) })
    if ($missing.Count -eq 0) { return }

    $text = Read-TextFile $target
    $newline = if ($text.EndsWith("`r`n") -or $text.EndsWith("`n")) { '' } else { [Environment]::NewLine }
    $text += $newline + [Environment]::NewLine +
        '# Support channel for MCP / ruleset problem reports (/support, /supportstatus).' + [Environment]::NewLine +
        '# SUPPORT_KEY comes with the MCP distribution (config.env, section 6);' + [Environment]::NewLine +
        '# SUPPORT_EMAIL is your working e-mail. Both empty = the channel is off.' + [Environment]::NewLine
    foreach ($key in $missing) {
        $text += $key + '=' + [Environment]::NewLine
    }

    Write-TextFile -Path $target -Content $text
    if ($Manifest.files.Contains($script:DevEnvFileName)) {
        $Manifest.files[$script:DevEnvFileName]['installedHash'] = Get-FileSha256 $target
    }
    Write-Info ("  .dev.env: added support keys (" + ($missing -join ', ') + ") — пустые значения")
    Write-Info '    Заполните SUPPORT_KEY из config.env дистрибутива MCP и свой SUPPORT_EMAIL, иначе /support ничего не отправит.'
}

function Ensure-OptInHookSettings {
    # Only explicit installer switches change the user's existing choices.
    param(
        [string]$Root,
        [System.Collections.IDictionary]$Manifest
    )
    $keys = @()
    if ($DangerousCommandsHook) { $keys += 'DANGEROUS_COMMANDS_HOOK' }
    if ($DiffCheckHook) { $keys += 'DIFF_CHECK_HOOK' }
    if (-not $keys.Count) { return }
    $target = Join-Path $Root $script:DevEnvFileName
    if (-not (Test-Path $target -PathType Leaf)) { return }

    $text = Read-TextFile $target
    foreach ($key in $keys) {
        $pattern = '(?m)^[ \t]*' + $key + '[ \t]*=[^\r\n]*'
        if ([regex]::IsMatch($text, $pattern)) {
            $text = ([regex]$pattern).Replace($text, "$key=on", 1)
        } else {
            $newline = if (-not $text -or $text.EndsWith("`n")) { '' } else { [Environment]::NewLine }
            $text += $newline + "$key=on" + [Environment]::NewLine
        }
    }
    Write-TextFile -Path $target -Content $text
    if ($Manifest.files.Contains($script:DevEnvFileName)) {
        $Manifest.files[$script:DevEnvFileName]['installedHash'] = Get-FileSha256 $target
    }
    foreach ($key in $keys) { Write-Info "  .dev.env: $key=on" }
}

function Read-LegacyInfobaseSettings {
    param([string]$Path)
    $values = [ordered]@{}
    $unknownLines = @()
    if (-not (Test-Path $Path -PathType Leaf)) {
        return [ordered]@{ Values = $values; UnknownLines = $unknownLines }
    }
    foreach ($rawLine in (Get-Content -Path $Path -Encoding UTF8)) {
        $line = $rawLine.Trim()
        if (-not $line -or
            $line.StartsWith('#') -or
            $line.StartsWith('<!--') -or
            $line -match '^\|?[\s:\-]+\|[\s|:\-]*$') {
            continue
        }
        $key = ''
        $value = ''
        if ($line -match '^\|\s*`?([A-Z_][A-Z0-9_]*)`?\s*\|\s*`?([^|`]*)`?\s*\|') {
            $key = $Matches[1]
            $value = $Matches[2].Trim()
        }
        else {
            $normalized = $line -replace '^[\-\*\+]\s*', ''
            $normalized = $normalized -replace '^`|`$', ''
            if ($normalized -match '^([A-Z_][A-Z0-9_]*)\s*(?:=|:)\s*(.*)$') {
                $key = $Matches[1]
                $value = $Matches[2].Trim().Trim('`').Trim()
            }
        }
        if ($key) {
            $values[$key] = $value
        }
        else {
            $unknownLines += $line
        }
    }
    return [ordered]@{ Values = $values; UnknownLines = $unknownLines }
}

function Invoke-LegacyInfobaseSettingsMigration {
    param(
        [string]$Root,
        [System.Collections.IDictionary]$Manifest
    )
    $legacyPath = Join-Path $Root 'infobasesettings.md'
    if (-not (Test-Path $legacyPath -PathType Leaf)) { return }
    $devEnvPath = Join-Path $Root $script:DevEnvFileName
    if (-not (Test-Path $devEnvPath -PathType Leaf)) {
        Write-Warn '  infobasesettings.md found, but .dev.env is unavailable; migration skipped'
        return
    }

    $legacyData = Read-LegacyInfobaseSettings -Path $legacyPath
    $legacyValues = $legacyData.Values
    if ($legacyValues.Count -eq 0) {
        Write-Warn '  infobasesettings.md contains no recognized KEY=value or KEY: value entries; file kept'
        return
    }

    $text = Read-TextFile $devEnvPath
    $current = Read-DevEnvKeys -Path $devEnvPath
    $migratedKeys = @()
    $recognizedKeys = @()
    foreach ($key in @($legacyValues.Keys)) {
        if ($text -notmatch ('(?m)^' + [regex]::Escape($key) + '=')) { continue }
        $recognizedKeys += $key
        if ($current.Contains($key) -and -not [string]::IsNullOrWhiteSpace([string]$current[$key])) {
            continue
        }
        $value = [string]$legacyValues[$key]
        if ([string]::IsNullOrWhiteSpace($value)) { continue }
        $text = Set-DevEnvValue -Text $text -Key $key -Value $value
        $migratedKeys += $key
    }
    if ($recognizedKeys.Count -eq 0) {
        Write-Warn '  infobasesettings.md has no keys present in .dev.env; file kept'
        return
    }

    if ($migratedKeys.Count -gt 0) {
        Write-TextFile -Path $devEnvPath -Content $text
        if ($Manifest.files.Contains($script:DevEnvFileName)) {
            $Manifest.files[$script:DevEnvFileName]['installedHash'] = Get-FileSha256 $devEnvPath
        }
    }

    $after = Read-DevEnvKeys -Path $devEnvPath
    foreach ($key in $recognizedKeys) {
        $legacyValue = [string]$legacyValues[$key]
        if ($legacyValue -and
            (-not $after.Contains($key) -or [string]::IsNullOrWhiteSpace([string]$after[$key]))) {
            Write-Warn "  infobasesettings.md migration could not persist $key; legacy file kept"
            return
        }
    }

    if ($legacyData.UnknownLines.Count -gt 0) {
        Write-Warn ("  infobasesettings.md contains unrecognized content and was kept after migrating known keys " +
            "($($legacyData.UnknownLines.Count) line(s) require manual review)")
        return
    }

    Remove-Item -Path $legacyPath -Force
    Write-Info ("  migrated infobasesettings.md into .dev.env; keys filled: " +
        $(if ($migratedKeys.Count -gt 0) { $migratedKeys -join ', ' } else { 'none (existing values preserved)' }))
}

# ============================================================================
# SECTION 13: COMMANDS
# ============================================================================

function Test-SourceIsUrl {
    param([string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return $false }
    if ($Value -match '^(https?|git|ssh)://') { return $true }
    if ($Value -match '^git@[^:]+:.+') { return $true }
    if ($Value -match '\.git/?$') { return $true }
    return $false
}

# Shallow-clone a remote repository to a deterministic cache directory under
# $env:TEMP and return its path. The cache key is derived from the URL so
# repeated runs reuse the same checkout (refreshed via fetch + reset).
function Get-SourceFromUrl {
    param([string]$Url)

    $git = Get-Command git -ErrorAction SilentlyContinue
    if (-not $git) {
        throw "Source is a URL ($Url) but 'git' was not found in PATH. Install git or pass a local path via -Source."
    }

    $hash = (Get-StringSha256 $Url).Substring(0, 12)
    $cacheRoot = if ($env:TEMP) { $env:TEMP } else { [System.IO.Path]::GetTempPath() }
    $cacheDir = Join-Path $cacheRoot "1c-rules-source-$hash"

    if (Test-Path (Join-Path $cacheDir '.git')) {
        Write-Info "Refreshing cached source: $cacheDir"
        & git -C $cacheDir fetch --depth 1 origin HEAD 2>&1 | Out-Null
        if ($LASTEXITCODE -eq 0) {
            & git -C $cacheDir reset --hard FETCH_HEAD 2>&1 | Out-Null
        }
        if ($LASTEXITCODE -ne 0) {
            # A silent fallback to a stale checkout would install outdated rules
            # while reporting success. Fail instead; the cached copy stays usable
            # via an explicit -Source when offline work is intended.
            throw ("Failed to refresh the cached source from {0} (git exit code {1}). Retry when the network is available, or pass the cached checkout explicitly: -Source `"{2}`"" -f $Url, $LASTEXITCODE, $cacheDir)
        }
    }
    else {
        if (Test-Path $cacheDir) {
            Remove-Item -Recurse -Force $cacheDir
        }
        Write-Info "Cloning source: $Url -> $cacheDir"
        & git clone --depth 1 $Url $cacheDir 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path (Join-Path $cacheDir '.git'))) {
            throw "git clone failed for $Url (exit code $LASTEXITCODE)."
        }
    }

    return (Resolve-Path $cacheDir).Path
}

function Resolve-SourceRoot {
    param([string]$Requested)
    if ($Requested) {
        if (Test-SourceIsUrl $Requested) {
            return (Get-SourceFromUrl -Url $Requested)
        }
        if (Test-Path $Requested) { return (Resolve-Path $Requested).Path }
        throw "Source path does not exist: $Requested"
    }
    # Default: directory where install.ps1 lives
    $scriptPath = $MyInvocation.ScriptName
    if (-not $scriptPath) { $scriptPath = $PSCommandPath }
    if (-not $scriptPath) { $scriptPath = $script:MyInvocation.MyCommand.Path }
    if (-not $scriptPath) {
        # Fallback — cwd
        return (Get-Location).Path
    }
    return (Split-Path -Parent $scriptPath)
}

function Load-Adapters {
    param([string]$SourceRoot, [string[]]$Tools)
    $result = @{}
    foreach ($t in $Tools) {
        $result[$t] = Get-AdapterForTool -Root $SourceRoot -Tool $t
    }
    return $result
}

# The release commit sha of the source: `git rev-parse HEAD` of a clone, else the
# sha in `.ai-rules-release`, else `local`. `/checkupdates` compares it with the
# GitHub HEAD, so it is a plain sha, never `git describe` output (`<tag>-N-g<sha>`).
function Get-SourceVersion {
    param([string]$SourceRoot)
    $gitDir = Join-Path $SourceRoot '.git'
    if (Test-Path $gitDir) {
        try {
            # No pipeline: `| Select-Object -First 1` stops git early and Windows
            # PowerShell 5.1 then reports exit code -1 for a clean run.
            $lines = @(& git -C $SourceRoot rev-parse HEAD 2>$null)
            if ($LASTEXITCODE -eq 0 -and $lines.Count -gt 0) {
                $ver = ([string]$lines[0]).Trim()
                if ($ver -match '^[0-9a-f]{40}$') { return $ver.ToLowerInvariant() }
            }
        }
        catch {}
    }
    $stamp = Join-Path $SourceRoot $script:ReleaseStampFileName
    if (Test-Path -LiteralPath $stamp -PathType Leaf) {
        $sha = ([string](Read-TextFile $stamp)).Trim()
        if ($sha -match '^[0-9a-f]{7,40}$') { return $sha.ToLowerInvariant() }
    }
    return 'local'
}

# Short hash of the source file a managed copy was placed from (`sourceHash`).
# Copies of one source in several adapters differ by adapter transforms, so
# doctor compares this stamp, not `installedHash`, to find a stale copy.
$script:SourceStampCache = @{}
function Get-SourceFileStamp {
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    if (-not $script:SourceStampCache.ContainsKey($Path)) {
        $script:SourceStampCache[$Path] = ([string](Get-FileSha256 $Path)).Substring(0, 12).ToLowerInvariant()
    }
    return $script:SourceStampCache[$Path]
}

# Source version each tool's copies were placed from. doctor compares it with
# `version` and `tools` to find copies an update left behind.
function Set-ManifestToolVersions {
    param(
        [System.Collections.IDictionary]$Manifest,
        [string[]]$Tools,
        [string]$Version
    )
    $map = [ordered]@{}
    if ($Manifest.Contains('toolVersions') -and $Manifest['toolVersions'] -is [System.Collections.IDictionary]) {
        foreach ($k in $Manifest['toolVersions'].Keys) { $map[$k] = $Manifest['toolVersions'][$k] }
    }
    foreach ($t in $Tools) { if ($t) { $map[$t] = $Version } }
    $Manifest['toolVersions'] = $map
}

# ============================================================================
# SECTION 13a: OPT-IN AGENT HOOKS (Claude Code, Codex, Cursor, Gemini CLI, Qwen Code, GitHub Copilot CLI)
# ============================================================================

function Get-HookConfigRel {
    param([string]$Tool)
    switch ($Tool) {
        'claude-code' { return '.claude/settings.json' }
        'codex' { return '.codex/hooks.json' }
        'cursor' { return '.cursor/hooks.json' }
        'gemini' { return '.gemini/settings.json' }
        'qwen' { return '.qwen/settings.json' }
        'copilot' { return '.github/hooks/ai-rules-1c.json' }
    }
    return ''
}

function Resolve-HookConsent {
    param(
        [string[]]$ActiveTools,
        [System.Collections.IDictionary]$Manifest
    )
    $eligible = @($ActiveTools | Where-Object { $_ -in $script:HookTools })
    if ($eligible.Count -eq 0) { return @() }
    $selected = @()
    if ($InstallHooks -or $DangerousCommandsHook -or $DiffCheckHook) { $selected = @($eligible) }
    elseif ($Manifest -and $Manifest.Contains('hooks') -and $Manifest['hooks'].enabled) {
        $selected = @($eligible)
    }
    elseif (-not $NonInteractive -and -not $AssumeYes) {
        if (Read-YesNo 'Установить хуки 1С: гейт проверки BSL/XML и предупреждения об объектах на поддержке?' $true) {
            $selected = @($eligible)
        }
    }
    return @($selected | Select-Object -Unique)
}

function Get-HookCommand {
    param([string]$Root, [string]$Tool)
    $scriptPath = $Root.Replace('\', '/') + '/.ai-rules/hooks/agent-guard.mjs'
    return "node `"$scriptPath`" --host $Tool"
}

function Remove-HookCommandsFromConfig {
    param(
        [System.Collections.IDictionary]$Config,
        [string]$Tool,
        [string[]]$Commands
    )
    if (-not $Config.Contains('hooks') -or -not $Config['hooks']) { return }
    $events = $Config['hooks']
    foreach ($event in @($events.Keys)) {
        $items = @($events[$event])
        if ($Tool -in $script:FlatHookTools) {
            $kept = @($items | Where-Object { $null -ne $_ -and -not (($_.Contains('command') -and [string]$_.command -in $Commands) -or ($_.Contains('bash') -and [string]$_.bash -in $Commands)) })
            if ($kept.Count -eq 0) { [void]$events.Remove($event) } else { $events[$event] = $kept }
            continue
        }
        $groups = @()
        foreach ($group in $items) {
            if ($null -eq $group) { continue }
            if (-not $group.Contains('hooks')) { $groups += $group; continue }
            $handlers = @($group['hooks'] | Where-Object { $null -ne $_ -and -not ($_.Contains('command') -and [string]$_.command -in $Commands) })
            if ($handlers.Count -gt 0) {
                $group['hooks'] = $handlers
                $groups += $group
            }
        }
        if ($groups.Count -eq 0) { [void]$events.Remove($event) } else { $events[$event] = $groups }
    }
}

function Add-HookCommandsToConfig {
    param(
        [System.Collections.IDictionary]$Config,
        [string]$Tool,
        [string]$Command
    )
    if (-not $Config.Contains('hooks') -or -not $Config['hooks']) { $Config['hooks'] = [ordered]@{} }
    $events = $Config['hooks']
    if ($Tool -eq 'cursor') {
        if (-not $Config.Contains('version')) { $Config['version'] = 1 }
        foreach ($name in $script:CursorHookEvents) {
            $entry = [ordered]@{ command = "$Command --event $name"; timeout = 30 }
            if ($name -in @('preToolUse', 'beforeShellExecution', 'beforeReadFile')) { $entry['failClosed'] = $true }
            if ($name -eq 'stop') { $entry['loop_limit'] = 10 }
            $events[$name] = @($events[$name] | Where-Object { $null -ne $_ }) + $entry
        }
        return
    }
    if ($Tool -eq 'copilot') {
        if (-not $Config.Contains('version')) { $Config['version'] = 1 }
        foreach ($name in $script:CopilotHookEvents) {
            $entry = [ordered]@{ type = 'command'; bash = "$Command --event $name"; powershell = "$Command --event $name"; timeoutSec = 30 }
            $events[$name] = @($events[$name] | Where-Object { $null -ne $_ }) + $entry
        }
        return
    }
    # Gemini CLI: BeforeTool / AfterTool / AfterAgent, timeout in milliseconds.
    # Qwen Code: Claude-compatible names; its timeout unit is not pinned, so the host default applies.
    $eventNames = if ($Tool -eq 'gemini') { @('BeforeTool', 'AfterTool', 'AfterAgent') } else { @('PreToolUse', 'PostToolUse', 'Stop') }
    foreach ($name in $eventNames) {
        $handler = [ordered]@{ type = 'command'; command = $Command }
        if ($Tool -eq 'gemini') { $handler['timeout'] = 30000 }
        elseif ($Tool -ne 'qwen') { $handler['timeout'] = 30 }
        # Codex 0.173+: when the guard itself fails (crash, timeout, unusable
        # output) the tool call is blocked instead of let through. Older Codex
        # ignores the unknown key.
        if ($Tool -eq 'codex' -and $name -eq 'PreToolUse') { $handler['onFailure'] = 'block' }
        $group = [ordered]@{ hooks = @($handler) }
        if ($Tool -eq 'gemini' -and $name -ne 'AfterAgent') { $group = [ordered]@{ matcher = '.*'; hooks = @($handler) } }
        $events[$name] = @($events[$name] | Where-Object { $null -ne $_ }) + $group
    }
}

function Read-HookConfig {
    param([string]$Path, [string]$Tool)
    if (Test-Path -LiteralPath $Path) {
        try { return (ConvertTo-OrderedHashtable ((Read-TextFile $Path) | ConvertFrom-Json -ErrorAction Stop)) }
        catch { throw "Cannot safely merge hooks into $Path — invalid JSON. The file was not changed." }
    }
    $config = [ordered]@{}
    if ($Tool -in $script:FlatHookTools) { $config['version'] = 1 }
    return $config
}

function Remove-HookToolRegistration {
    param(
        [string]$Root,
        [System.Collections.IDictionary]$Manifest,
        [string]$Tool
    )
    if (-not $Manifest.Contains('hooks') -or -not $Manifest['hooks']) { return }
    $hooks = $Manifest['hooks']
    if (-not $hooks.Contains('configs') -or -not $hooks['configs'].Contains($Tool)) { return }
    $owned = $hooks['configs'][$Tool]
    $path = Resolve-ManifestPath -Root $Root -Rel ([string]$owned.path)
    if (Test-Path -LiteralPath $path) {
        try {
            $config = Read-HookConfig -Path $path -Tool $Tool
            Remove-HookCommandsFromConfig -Config $config -Tool $Tool -Commands @($owned['commands'])
            # .github/hooks/ai-rules-1c.json is our own file: drop it once no handler is left.
            if ($Tool -eq 'copilot' -and (-not $config.Contains('hooks') -or @($config['hooks'].Keys).Count -eq 0)) {
                Remove-Item -LiteralPath $path -Force
            } else {
                Write-TextFile -Path $path -Content ((ConvertTo-Json $config -Depth 30) + "`n")
            }
        }
        catch { throw "Hook config $path was not changed; removal stopped: $($_.Exception.Message)" }
    }
    [void]$hooks['configs'].Remove($Tool)
    $hooks['tools'] = @($hooks['tools'] | Where-Object { $_ -ne $Tool })
    if (@($hooks['tools']).Count -eq 0) { $hooks['enabled'] = $false }
}

function Get-HookEventCommands {
    param($Config, [string]$Event, [string]$Tool)
    if ($Config -isnot [System.Collections.IDictionary] -or $Config['hooks'] -isnot [System.Collections.IDictionary]) { return }
    foreach ($item in @($Config['hooks'][$Event])) {
        if ($item -isnot [System.Collections.IDictionary]) { continue }
        $handlers = if ($Tool -in $script:FlatHookTools) { @($item) } else { @($item['hooks']) }
        foreach ($handler in $handlers) {
            if ($handler -isnot [System.Collections.IDictionary]) { continue }
            if ($handler.Contains('command')) { [string]$handler['command'] } elseif ($handler.Contains('bash')) { [string]$handler['bash'] }
        }
    }
}

# Read-only, for doctor: each command recorded in the manifest (`hooks.configs`)
# must be registered once per event in the tool's config file. Handlers the
# installer did not record are foreign and are not reported.
function Test-HookRegistration {
    param(
        [string]$Root,
        [System.Collections.IDictionary]$Manifest
    )
    $result = @{ Checked = 0; Mismatches = @() }
    if (-not $Manifest.Contains('hooks') -or -not $Manifest['hooks'] -or -not $Manifest['hooks']['configs']) { return $result }
    $configs = $Manifest['hooks']['configs']
    foreach ($tool in @($configs.Keys)) {
        $rel = [string]$configs[$tool]['path']
        $commands = @($configs[$tool]['commands'])
        if (-not $rel -or $commands.Count -eq 0) { continue }
        # The events come from the writer itself, run on an empty config.
        $expected = [ordered]@{}
        Add-HookCommandsToConfig -Config $expected -Tool $tool -Command ([string]$commands[0] -replace ' --event \S+$', '')
        $events = @($expected['hooks'].Keys | Where-Object { @(Get-HookEventCommands -Config $expected -Event $_ -Tool $tool)[0] -in $commands })
        $result.Checked += $events.Count
        $path = Resolve-ManifestPath -Root $Root -Rel $rel
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { $result.Mismatches += "${rel}: file is missing, $($events.Count) recorded handler(s) not registered"; continue }
        try { $config = Read-HookConfig -Path $path -Tool $tool }
        catch { $result.Mismatches += "${rel}: invalid JSON, recorded handlers cannot be compared; fix it by hand first"; continue }
        foreach ($event in $events) {
            $command = @(Get-HookEventCommands -Config $expected -Event $event -Tool $tool)[0]
            $count = @(Get-HookEventCommands -Config $config -Event $event -Tool $tool | Where-Object { $_ -eq $command }).Count
            if ($count -eq 0) { $result.Mismatches += "${rel}: $event has no handler with the recorded command" }
            elseif ($count -gt 1) { $result.Mismatches += "${rel}: $event has the recorded command $count times" }
        }
    }
    return $result
}

function Invoke-HooksPhase {
    param(
        [string]$Root,
        [string]$SourceRoot,
        [string[]]$ActiveTools,
        [System.Collections.IDictionary]$Manifest
    )
    $selected = @(Resolve-HookConsent -ActiveTools $ActiveTools -Manifest $Manifest)
    if ($selected.Count -eq 0) { return }
    $sourceDir = Join-Path $SourceRoot 'plugins\1c-rules\hooks'
    foreach ($name in @('agent-guard.mjs', 'verification-gate.mjs', 'support-guard.mjs', 'dangerous-commands.json', 'code-check.mjs', 'edit-delta.mjs', 'code-rules.json', 'NOTICE.md', '.gitignore')) {
        $source = Join-Path $sourceDir $name
        if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw "Hook runtime is missing: $source" }
        foreach ($tool in $selected) {
            Invoke-PlaceArtifactFile -Root $Root -SourcePath $source -TargetRel ".ai-rules/hooks/$name" `
                -SourceFm @{} -SourceBody '' -FrontmatterOps @{} -Mode verbatim -Template '' `
                -Manifest $Manifest -ContentSource "plugins/1c-rules/hooks/$name" -OwnerTool $tool -Layouts @{}
        }
    }
    $hookState = [ordered]@{ enabled = $true; tools = $selected; configs = [ordered]@{} }
    if ($Manifest.Contains('hooks') -and $Manifest['hooks'].Contains('configs')) {
        foreach ($tool in @($Manifest['hooks']['configs'].Keys)) {
            if ($tool -notin $selected) { $hookState['configs'][$tool] = $Manifest['hooks']['configs'][$tool] }
        }
    }
    foreach ($tool in $selected) {
        $rel = Get-HookConfigRel $tool
        $path = Resolve-ManifestPath -Root $Root -Rel $rel
        $config = Read-HookConfig -Path $path -Tool $tool
        $command = Get-HookCommand -Root $Root -Tool $tool
        $oldCommands = @($command)
        if ($Manifest.Contains('hooks') -and $Manifest['hooks'].Contains('configs') -and $Manifest['hooks']['configs'].Contains($tool)) {
            $oldCommands += @($Manifest['hooks']['configs'][$tool]['commands'])
        }
        Remove-HookCommandsFromConfig -Config $config -Tool $tool -Commands $oldCommands
        Add-HookCommandsToConfig -Config $config -Tool $tool -Command $command
        Write-TextFile -Path $path -Content ((ConvertTo-Json $config -Depth 30) + "`n")
        $ownedCommands = if ($tool -eq 'cursor') {
            $script:CursorHookEvents | ForEach-Object { "$command --event $_" }
        } elseif ($tool -eq 'copilot') {
            $script:CopilotHookEvents | ForEach-Object { "$command --event $_" }
        } else { $command }
        $hookState['configs'][$tool] = [ordered]@{ path = $rel; commands = @($ownedCommands) }
        Write-Info "  Hooks enabled for ${tool}: completion gate, support warning; dangerous-command guard only with DANGEROUS_COMMANDS_HOOK=on in .dev.env."
    }
    $Manifest['hooks'] = $hookState
    if ($selected -contains 'codex') { Write-Info '  Codex: откройте /hooks и доверьте новые команды ai_rules_1c; это обязательная защита самого Codex.' }
    if ($selected -contains 'qwen') { Write-Info '  Qwen Code: хуки проекта работают после одобрения или доверия к папке проекта.' }
    if ($selected -contains 'gemini') { Write-Info '  Gemini CLI: хуки проекта из .gemini/settings.json работают в доверенной папке проекта.' }
    if ($selected -contains 'copilot') { Write-Info '  GitHub Copilot CLI: хуки читаются из .github/hooks/ai-rules-1c.json; у Copilot нет подтверждения из хука, поэтому команды с подтверждением запрещаются.' }
    if ($selected -contains 'cursor') { Write-Info '  Grok Build (бывший Cursor): хуки работают в приложении; CLI grok запускает их, только если в разделе [features] его config.toml включён cursor_hook_entries.' }
}

function Remove-HookState {
    param([string]$Root)
    $state = Join-Path $Root '.ai-rules\hooks\state'
    if (Test-Path -LiteralPath $state) { Remove-Item -LiteralPath $state -Recurse -Force -ErrorAction SilentlyContinue }
}

function Invoke-Init {
    param(
        [string]$Root,
        [string]$SourceRootRequested,
        [string[]]$RequestedTools
    )
    Write-Section 'Phase 1: Detection'
    $sourceRoot = Resolve-SourceRoot -Requested $SourceRootRequested
    Write-Info "Source: $sourceRoot"
    Write-Info "Project: $Root"

    $existing = Read-Manifest -Root $Root
    if ($existing -and -not $AssumeYes -and -not $NonInteractive) {
        Write-Warn 'Manifest already exists. init will reuse its ownership and userModified state.'
        if (-not (Read-YesNo 'Proceed with re-init?' $false)) { return }
    }

    $activeTools = Invoke-Detection -Root $Root -RequestedTools $RequestedTools
    # Re-init keeps every installed tool, like `add`: `init -Tools dsh` (what
    # `/rules1c deploy` passes) beside Cursor installs dsh next to it. Replacing
    # the list made the next update re-place dsh only and drop the Cursor copies
    # from the manifest, stale. A tool is dropped with `remove -Tool <id>`.
    if ($existing -and $existing.tools) {
        $installed = @(@($existing.tools) | Where-Object { $_ -in $script:SupportedTools })
        $kept = @($installed | Where-Object { $activeTools -notcontains $_ })
        if ($kept.Count -gt 0) {
            Write-Info ("Keeping installed tools: " + ($kept -join ', ') + " (to drop one: install.ps1 remove -Tool <id>)")
            $activeTools = @(@($installed) + @($activeTools) | Select-Object -Unique)
        }
    }
    Write-Info ("Active tools: " + ($activeTools -join ', '))

    $adapters = Load-Adapters -SourceRoot $sourceRoot -Tools $activeTools

    if (-not $existing) {
        Write-Section 'Migration: existing root instructions'
        Invoke-FirstInstallRuleMigration -Root $Root -SourceRoot $sourceRoot
    }

    Write-Section 'Phase 2-3: Scan foreign files + integrations'
    $foreign = Invoke-ScanForeign -Root $Root -ActiveTools $activeTools -Manifest $existing -Adapters $adapters
    $integrations = Invoke-ScanIntegrations -Root $Root
    foreach ($t in $foreign.Keys) {
        if ($foreign[$t].Count -gt 0) { Write-Info "  foreign[$t]: $($foreign[$t].Count) file(s)" }
    }
    if ($integrations.Contains('openspec')) { Write-Info "  integration: openspec ($($integrations.openspec.files.Count) files)" }

    Write-Section 'Phase 4: Plan'
    $planDirs = @()
    foreach ($t in $activeTools) {
        $primary = Get-AdapterPrimaryDir $adapters[$t]
        if (-not $primary) { $primary = ".$t" }
        $planDirs += "$t -> $primary/"
    }
    Write-Info ("Will write per-tool files into: " + ($planDirs -join ', '))
    if ($adapters.Values | Where-Object { $_.mcp.target }) {
        Write-Info "MCP servers will be added for tools with a project MCP config."
    }
    if (-not $AssumeYes -and -not $NonInteractive) {
        if (-not (Read-YesNo 'Proceed with installation?' $true)) { return }
    }

    $version = Get-SourceVersion -SourceRoot $sourceRoot
    if ($existing) {
        $manifest = $existing
        $manifest.protocol = $script:ProtocolVersion
        $manifest.source = $sourceRoot
        $manifest.version = $version
        $manifest.updatedAt = [datetime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
        $manifest.lastChannel = $script:LastChannel
        if (-not $manifest.files) { $manifest.files = [ordered]@{} }
        if (-not $manifest.mcpServers) { $manifest.mcpServers = @() }
        Remove-LegacyCodexArtifacts -Root $Root -Manifest $manifest
    }
    else {
        $manifest = New-Manifest -Source $sourceRoot -Version $version
    }
    $manifest.tools = @($activeTools)
    Set-ManifestToolVersions -Manifest $manifest -Tools $activeTools -Version $version
    $manifest.foreignFiles = $foreign
    $manifest.integrations = $integrations
    $existingPacks = if ($existing -and $existing.Contains('packs') -and $existing['packs']) { @($existing['packs']) } else { @() }
    $packsCatalog = Read-PacksCatalog -SourceRoot $sourceRoot
    $selectedPacks = Resolve-RequestedPacks -Catalog $packsCatalog -Requested $Packs -Existing $existingPacks -PromptIfInteractive
    if ($selectedPacks.Count -gt 0 -or $manifest.Contains('packs')) {
        $manifest['packs'] = @($selectedPacks)
    }

    Write-Section 'Phase 6: Place (copy + transform)'
    Invoke-PlacePhase -Root $Root -SourceRoot $sourceRoot -ActiveTools $activeTools -Adapters $adapters -Manifest $manifest

    Write-Section 'Phase 6b: OpenSpec scaffold'
    Invoke-OpenSpecScaffold -Root $Root -SourceRoot $sourceRoot -Manifest $manifest
    # Re-scan integrations now that openspec/ may have been created/extended
    # by scaffold; preserve the `scaffolded` flag set by the scaffold step.
    $rescanned = Invoke-ScanIntegrations -Root $Root
    if ($rescanned.Contains('openspec')) {
        $wasScaffolded = $false
        if ($manifest.integrations.Contains('openspec') -and $manifest.integrations['openspec'].Contains('scaffolded')) {
            $wasScaffolded = [bool]$manifest.integrations['openspec']['scaffolded']
        }
        $rescanned['openspec']['scaffolded'] = $wasScaffolded
    }
    $manifest.integrations = $rescanned

    Write-Section 'Phase 6c: OpenSpec artefacts (slash commands + skills)'
    Invoke-OpenSpecArtifacts -Root $Root -SourceRoot $sourceRoot -ActiveTools $activeTools -Manifest $manifest

    # .dev.env must be placed BEFORE the MCP phase because some MCP server
    # URLs in `content/mcp-servers.json` reference {INFOBASE_PUBLISH_URL} —
    # the installer substitutes that placeholder from the freshly-written
    # .dev.env when rendering per-tool MCP configs.
    Write-Section 'Phase 7: .dev.env (project parameters, single source of truth)'
    Place-DevEnv -Root $Root -SourceRoot $sourceRoot -Manifest $manifest
    Invoke-LegacyInfobaseSettingsMigration -Root $Root -Manifest $manifest
    Ensure-EdtUsageSetting -Root $Root -Manifest $manifest
    Ensure-CodeOwnerSetting -Root $Root -Manifest $manifest
    Ensure-SupportSettings -Root $Root -Manifest $manifest
    Ensure-OptInHookSettings -Root $Root -Manifest $manifest
    Invoke-HooksPhase -Root $Root -SourceRoot $sourceRoot -ActiveTools $activeTools -Manifest $manifest

    Write-Section 'Phase 7b: OpenSpec project.md (1C autodetect)'
    Invoke-OpenSpecProjectMd -Root $Root -Manifest $manifest

    Write-Section 'Phase 8: MCP'
    $extMcp = Resolve-ExternalMcpMode -ProjectRoot $Root
    if ($extMcp.Mode -eq 'external') {
        Write-Info '  Обнаружена внешняя установка MCP (install.manifest.json) — MCP-конфиги инструментов НЕ изменяются.'
    }
    else {
        Invoke-McpPhase -Root $Root -SourceRoot $sourceRoot -ActiveTools $activeTools -Adapters $adapters -Manifest $manifest
    }

    Write-Section 'Phase 8b: AGENTS.md'
    Update-AgentsMd -Root $Root -SourceRoot $sourceRoot -ActiveTools $activeTools -Adapters $adapters -Manifest $manifest

    Write-Section 'Phase 8c: Root templates (USER-RULES.md, memory.md, LLM-RULES.md)'
    Place-RootTemplates -Root $Root -SourceRoot $sourceRoot -Manifest $manifest

    # Runs AFTER Place-RootTemplates so the USER-RULES.md template is placed
    # first and the generated section is appended to it (not the other way
    # around, which would suppress the template).
    if ($extMcp.Mode -eq 'external') {
        Write-Section 'Phase 8d: External MCP (USER-RULES.md sync)'
        $extResult = Invoke-ExternalMcpPhase -ProjectRoot $Root -Detection $extMcp -Manifest $manifest -ActiveTools $activeTools -Adapters $adapters
        Write-Info "  MCP: external. Конфиги не тронуты. USER-RULES.md синхронизирован ($($extResult.GlobalCount) глобальных + $($extResult.ProjectCount) проектных серверов)."
    }

    Write-Section 'Phase 9: Manifest'
    Write-Manifest -Root $Root -Manifest $manifest
    Write-Info ".ai-rules.json written"

    Write-Section 'Phase 10: Verify'
    $verify = Invoke-Verify -Root $Root -Manifest $manifest
    if ($verify.Ok) { Write-Info "Verification OK: $($verify.Count) files checked" }
    else { Write-Warn "Verification found $($verify.Mismatches.Count) mismatch(es)"; $verify.Mismatches | ForEach-Object { Write-Warn "  $_" } }

    Write-Section 'Phase 10b: OpenCode agent frontmatter gate'
    Assert-OpenCodeAgentFrontmatter -Root $Root

    Write-Section 'Phase 10c: Agent tool vocabulary gate'
    Assert-AgentToolVocabulary -Root $Root

    Write-Section 'Phase 11: Report'
    Write-Info "Installation complete."
    Write-Info "  Version: $version (via $($script:LastChannel) channel)"
    Write-Info "  Tools: $($activeTools -join ', ')"
    Write-Info "  Files written: $($manifest.files.Count)"
    Write-Info "  MCP servers: $($manifest.mcpServers.Count)"
    if ($manifest.integrations -and $manifest.integrations.Contains('openspec')) {
        $os = $manifest.integrations['openspec']
        $scaffoldedTag = if ($os.Contains('scaffolded') -and $os['scaffolded']) { ' (scaffolded)' } else { '' }
        $bundleTag = if ($os.Contains('artifactsBundleVersion') -and $os['artifactsBundleVersion']) { " [artefacts v$($os['artifactsBundleVersion'])]" } else { '' }
        Write-Info "  OpenSpec$scaffoldedTag$bundleTag : $($os.files.Count) user file(s) in specs/changes"
    }

    Write-EconomyModeAnnouncement

    Write-RulesModelAnnouncement -Root $Root

    Write-RestartRecommendation -ActiveTools $activeTools -McpCount $manifest.mcpServers.Count
    Write-McpEffectivenessReminder -Root $Root -ExternalMcp $extMcp
    if (-not $existing -and $activeTools -notcontains 'dsh') { Write-DshRecommendation -Root $Root }
    Write-InstallToolsAnnouncement

    if (-not $existing -and $verify.Ok) {
        $sourceDumped = Invoke-InitialSourceDump -Root $Root -SourceRoot $sourceRoot -Manifest $manifest
        # A successful optional dump may have populated EXPORT_PATH only now.
        # Refresh the generated context after that step, keeping user edits.
        if ($sourceDumped) {
            Invoke-OpenSpecProjectMd -Root $Root -Manifest $manifest
            Write-Manifest -Root $Root -Manifest $manifest
        }
    }
}

# Feature announcement for the active-model adaptation layer. Shown on every
# init and once on the update that first places the /rulesmodel command.
# Reports the current AGENT_MODEL so an install that left it empty (older
# .dev.env, -NonInteractive) still tells the user how to switch it on.
function Write-RulesModelAnnouncement {
    param([string]$Root)

    $current = ''
    $rawModel = ''
    if ($Root) {
        $envPath = Join-Path $Root $script:DevEnvFileName
        if (Test-Path $envPath) {
            $keys = Read-DevEnvKeys -Path $envPath
            if ($keys.Contains($script:AgentModelKey)) {
                $rawModel = [string]$keys[$script:AgentModelKey]
                $current = Resolve-AgentModelSlug -Raw $rawModel
            }
        }
    }
    Write-Info ""
    Write-Info 'Профиль правил определяется по текущей модели. Если она неизвестна, действует AGENT_MODEL из .dev.env.'
    Write-Info 'Команда /rulesmodel <модель> задаёт это значение, /rulesmodel auto определяет модель, /rulesmodel off выключает профили.'
    Write-Info ('Профили: ' + (($script:AgentModelProfiles.Keys | ForEach-Object { "$_ (" + $script:AgentModelProfiles[$_] + ')' }) -join ', '))
    Write-Info 'Модель клиента, размер окна, тариф и обязательные проверки не меняются.'
    if ($current -eq 'off') {
        Write-Info "Сейчас: AGENT_MODEL=off — профили выключены, действует базовый (модель-нейтральный) свод правил. Включить — /rulesmodel reset."
    }
    elseif ($current) {
        Write-Info ("Сейчас: AGENT_MODEL=$current (" + [string]$script:AgentModelProfiles[$current] + "). Выключить — /rulesmodel off.")
    }
    elseif ($rawModel) {
        Write-Warn 'AGENT_MODEL не распознан, значение сохранено. Проверить профиль — /rulesmodel status.'
    }
    else {
        Write-Info "Сейчас: AGENT_MODEL не задан — агент сам применяет профиль своей модели, если он есть."
    }
}

# One-line feature announcement for the orchestrator economy mode. Shown on
# every init and once on the update that first places the /economymode command.
function Write-EconomyModeAnnouncement {
    Write-Info ""
    Write-Info "Режим экономии оркестратора: введите /economymode в чате AI-клиента — команда запишет"
    Write-Info "ORCHESTRATION=economy в .dev.env, и головной агент будет делегировать исполнение дешёвым"
    Write-Info "субагентам (модели — по ярусам из SUBAGENT_MODEL_*), оставляя себе решения и верификацию."
    Write-Info "Если модели ярусов не заданы, команда предложит выбрать их (профили по бенчу или свои слаги)."
    Write-Info "Действует на весь проект, включая новые чаты; выключение — /economymode off."
}

# Purchased / already-installed MCP bundle: the rules installer never issues
# a key. A non-empty SUPPORT_KEY (ships with the MCP distribution) or an
# external INSTALL.md-mode-3 tree is enough to skip the buy reminder.
function Test-McpBundleSignal {
    param(
        [string]$Root,
        $ExternalMcp = $null
    )
    if (-not $ExternalMcp) {
        $ExternalMcp = Resolve-ExternalMcpMode -ProjectRoot $Root
    }
    if ($ExternalMcp -and $ExternalMcp.Mode -eq 'external') { return $true }
    $envPath = Join-Path $Root $script:DevEnvFileName
    if (Test-Path $envPath) {
        $keys = Read-DevEnvKeys -Path $envPath
        if ($keys.Contains('SUPPORT_KEY') -and -not [string]::IsNullOrWhiteSpace([string]$keys['SUPPORT_KEY'])) {
            return $true
        }
    }
    return $false
}

# Shown on init / update when MCP is not installed and the installer has no
# key to hand out. Same wording as AGENT-INSTALL.md / /updaterules / /checkupdates.
function Write-McpEffectivenessReminder {
    param(
        [string]$Root,
        $ExternalMcp = $null
    )
    if (Test-McpBundleSignal -Root $Root -ExternalMcp $ExternalMcp) { return }
    Write-Info ""
    Write-Info "Правила работают наиболее эффективно с MCP-серверами для 1С: https://vibecoding1c.ru/mcp_server"
    Write-Info "Комплект уже куплен — после перезапуска клиента запустите /installtools или /installmcp."
    Write-Info "Нет комплекта — страница покупки по ссылке. Установщик правил ключ MCP не выдаёт."
}

# DSH (DeepSeek Harness) is the vendor's portable 1C build. /installdsh records
# the unpacked launcher folder in the user variable DSH_1C_HOME.
function Get-DshHomeCandidates {
    return @(
        @('User', 'Process') |
            ForEach-Object { [Environment]::GetEnvironmentVariable('DSH_1C_HOME', $_) } |
            Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    )
}

# A recorded folder that still holds a DSH launcher means the build is here.
function Test-DshSignal {
    foreach ($dir in @(Get-DshHomeCandidates)) {
        try {
            if ((Test-Path -LiteralPath $dir -PathType Container) -and
                @(Get-ChildItem -LiteralPath $dir -Filter 'DSH*' -File -ErrorAction Stop).Count -gt 0) {
                return $true
            }
        }
        catch { }
    }
    return $false
}

# /installmcp saves the personal-cabinet login to memory.md only with the user's
# consent; /installdsh reuses it. Only the entry title is checked, never the value.
function Test-CabinetLoginStored {
    param([string]$Root)
    $path = Join-Path $Root 'memory.md'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $false }
    return ((Read-TextFile $path) -match '(?m)^#+[^\r\n]*MCP Distribution[^\r\n]*vibecoding1c\.ru credentials')
}

# Shown once, after the first init. Same wording as AGENT-INSTALL.md → Recommend DSH.
# The PowerShell channel cannot run the download itself: it names /installdsh.
function Write-DshRecommendation {
    param([string]$Root)
    if (Test-DshSignal) { return }
    Write-Info ""
    Write-Info "Правила лучше всего работают в DSH (DeepSeek Harness) — специализированной сборке для 1С: https://vibecoding1c.ru/harnesses"
    if (Test-CabinetLoginStored -Root $Root) {
        Write-Info "Вход в личный кабинет уже задан — после перезапуска клиента /installdsh сразу скачает и распакует DSH."
    }
    else {
        Write-Info "Сборка уже куплена — после перезапуска клиента запустите /installdsh: команда войдёт в личный кабинет, скачает DSH и распакует (сборка portable, установка не нужна)."
    }
}

# Offer the single tool-installation entry point after a first install and
# whenever an update introduces one or more new standalone installers. The
# slash command performs detection and asks before making any tool changes.
function Write-InstallToolsAnnouncement {
    param([string[]]$NewInstallers = @())

    Write-Info ""
    if (@($NewInstallers).Count -gt 0) {
        Write-Info "Добавлены новые установщики инструментов: $(@($NewInstallers) -join ', ')."
    }
    Write-Info "После перезапуска AI-клиента запустите /installtools — команда сначала предложит установить приобретённый комплект 1С MCP и DSH, затем покажет Cognee, OpenViking, EDT-MCP, инструменты UI-автоматизации, rtk и Atlassian MCP (Jira/Confluence)."
    Write-Info "Каждый пункт устанавливается только после подтверждения; отдельные команды установки также доступны."
}

# Tell the user to restart their AI client so it re-reads the freshly written
# MCP config (and agent definitions). Most clients — OpenCode in particular —
# load these only at startup, so MCP servers and new agents do not appear in an
# already-running session until the client / CLI is restarted.
function Write-RestartRecommendation {
    param(
        [string[]]$ActiveTools,
        [int]$McpCount = 0
    )
    if ($McpCount -le 0) { return }
    Write-Info ""
    Write-Info "ВАЖНО: перезапустите AI-клиент (CLI / IDE), чтобы он перечитал MCP-конфигурацию и определения агентов."
    Write-Info "       MCP-серверы и новые субагенты подхватываются только при старте клиента — без перезапуска они не появятся в текущей сессии."
    if ($ActiveTools -contains 'opencode') {
        Write-Info "       OpenCode: полностью завершите и заново запустите сессию OpenCode (config читается при старте)."
    }
}

function Invoke-Verify {
    param(
        [string]$Root,
        [System.Collections.IDictionary]$Manifest
    )
    $mismatches = @()
    $count = 0
    foreach ($rel in $Manifest.files.Keys) {
        $abs = Resolve-ManifestPath -Root $Root -Rel $rel
        if (-not (Test-Path $abs)) { $mismatches += "missing: $rel"; continue }
        $count++
        $actual = Get-FileSha256 $abs
        $expected = $Manifest.files[$rel].installedHash
        if ($actual -ne $expected) { $mismatches += "hash diff: $rel" }
    }
    return @{ Ok = ($mismatches.Count -eq 0); Count = $count; Mismatches = $mismatches }
}

# OpenCode hard gate: agent markdown frontmatter must NOT contain a `tools`
# ARRAY. OpenCode (v1.1.1+) validates `tools` as object | undefined; a Cursor-
# style list like `tools: ["Read", "Write", …]` makes OpenCode reject the whole
# config and refuse to (re)start. The opencode adapter converts that list into
# a `permission` object via `frontmatter.toolsToPermission` — this check catches
# agent-channel installs that skipped the transform and copied content/agents
# verbatim into `.opencode/agent/`.
function Test-OpenCodeAgentFrontmatter {
    param([string]$Root)

    $dirs = @()
    foreach ($rel in @('.opencode/agent', '.opencode/agents')) {
        $abs = Join-Path $Root ($rel -replace '/', [IO.Path]::DirectorySeparatorChar)
        if (Test-Path $abs) { $dirs += @{ Abs = $abs; Rel = $rel } }
    }
    if ($dirs.Count -eq 0) {
        return @{ Ok = $true; Skipped = $true; Checked = 0; Violations = @() }
    }

    $violations = @()
    $checked = 0
    foreach ($d in $dirs) {
        Get-ChildItem -Path $d.Abs -Filter '*.md' -File -ErrorAction SilentlyContinue | ForEach-Object {
            $checked++
            $relFile = ($d.Rel + '/' + $_.Name)
            $text = Read-TextFile $_.FullName
            $parts = Split-FrontmatterAndBody $text
            $isArray = $false
            if ($parts.Frontmatter -and $parts.Frontmatter.Contains('tools')) {
                $toolsVal = $parts.Frontmatter['tools']
                if ($toolsVal -is [System.Array]) { $isArray = $true }
                elseif ($toolsVal -is [string] -and $toolsVal.Trim().StartsWith('[')) { $isArray = $true }
            }
            if (-not $isArray) {
                # Fallback: raw frontmatter text (parser miss / odd quoting).
                if ($text -match '(?ms)\A---\r?\n.*?^tools:\s*\[') { $isArray = $true }
            }
            if ($isArray) {
                $violations += "$relFile : frontmatter ``tools`` is an array — OpenCode requires a ``permission`` object (see adapters/opencode.yaml → toolsToPermission). A raw tools array prevents OpenCode from starting."
            }
        }
    }

    return @{
        Ok         = ($violations.Count -eq 0)
        Skipped    = $false
        Checked    = $checked
        Violations = $violations
    }
}

function Assert-OpenCodeAgentFrontmatter {
    param([string]$Root)

    $result = Test-OpenCodeAgentFrontmatter -Root $Root
    if ($result.Skipped) { return }
    if ($result.Ok) {
        Write-Info "OpenCode agent frontmatter OK: $($result.Checked) file(s) under .opencode/agent(s)/"
        return
    }

    Write-Err "OpenCode agent frontmatter INVALID — $($result.Violations.Count) file(s) still have a tools ARRAY:"
    $result.Violations | ForEach-Object { Write-Err "  $_" }
    Write-Err "Fix: re-run ``install.ps1 update -Source <clone> -AssumeYes -ForcePaths .opencode/agent/*`` (PowerShell channel applies toolsToPermission)."
    Write-Err "Do NOT copy content/agents/*.md into .opencode/agent/ verbatim — that breaks OpenCode."
    throw "OpenCode agent frontmatter gate failed ($($result.Violations.Count) file(s)). See errors above."
}

# Abstract tool vocabulary that only content/agents/*.md may use. Hosts match
# `tools` entries against their own tool registry, so any of these left in an
# installed agent file resolves to nothing.
$script:AbstractToolNames = @('Shell', 'MCP')

# Hard gate: installed agent markdown must NOT keep the abstract `tools`
# vocabulary. Claude Code / Kimi / Qwen read `tools` as a strict allowlist of
# their own tool names, so `Shell` and `MCP` match nothing and the subagent
# launches without shell and without a single MCP server (the
# 1c-metadata-manager toolchain and the 1c-explorer MCP-first chain both die
# there). Cursor does not document the field at all, so the abstract list is
# an undocumented key there and its read-only intent has to go through
# `readonly`. The adapters convert the list via `frontmatter.toolsToDenylist`
# / `toolsToFlag` — this check catches agent-channel installs that skipped the
# transform and copied content/agents verbatim.
function Test-AgentToolVocabulary {
    param([string]$Root)

    $dirs = @()
    foreach ($rel in @('.claude/agents', '.kimi-code/agents', '.qwen/agents', '.cursor/agents', '.commandcode/agents', '.zcode/agents', '.mimocode/agents', '.github/agents')) {
        $abs = Join-Path $Root ($rel -replace '/', [IO.Path]::DirectorySeparatorChar)
        if (Test-Path $abs) { $dirs += @{ Abs = $abs; Rel = $rel } }
    }
    if ($dirs.Count -eq 0) {
        return @{ Ok = $true; Skipped = $true; Checked = 0; Violations = @() }
    }

    $violations = @()
    $checked = 0
    foreach ($d in $dirs) {
        Get-ChildItem -Path $d.Abs -Filter '*.md' -File -ErrorAction SilentlyContinue | ForEach-Object {
            $checked++
            $relFile = ($d.Rel + '/' + $_.Name)
            $text = Read-TextFile $_.FullName
            $parts = Split-FrontmatterAndBody $text
            $found = @()
            foreach ($key in @('tools', 'disallowedTools')) {
                if (-not $parts.Frontmatter -or -not $parts.Frontmatter.Contains($key)) { continue }
                $val = $parts.Frontmatter[$key]
                $entries =
                    if ($val -is [System.Array]) { @($val | ForEach-Object { ([string]$_).Trim() }) }
                    else { @(([string]$val) -split ',' | ForEach-Object { $_.Trim(' ', '[', ']', '"', "'") }) }
                foreach ($e in $entries) {
                    if ($script:AbstractToolNames -contains $e -and -not ($found -contains $e)) { $found += $e }
                }
            }
            if ($found.Count -eq 0 -and $text -match '(?s)\A---\r?\n(.*?)\r?\n---') {
                # Fallback: raw frontmatter text (parser miss / odd quoting).
                # Scan the declaring line only: `MCP` and `Shell` are ordinary
                # words in a `description`, and the body is full of both.
                foreach ($fmLine in ($Matches[1] -split "`r?`n")) {
                    if ($fmLine -notmatch '^\s*(tools|disallowedTools)\s*:') { continue }
                    foreach ($abstract in $script:AbstractToolNames) {
                        if ($fmLine -match ('(?<![\w-])' + $abstract + '(?![\w-])') -and -not ($found -contains $abstract)) {
                            $found += $abstract
                        }
                    }
                }
            }
            if ($found.Count -gt 0) {
                $violations += "$relFile : frontmatter still uses the abstract tool name(s) $($found -join ', ') — no host understands them, and the ones that match tool names literally leave the subagent with no shell and no MCP server (see adapters/<tool>.yaml -> agents.frontmatter.toolsToDenylist / toolsToFlag)."
            }
        }
    }

    return @{
        Ok         = ($violations.Count -eq 0)
        Skipped    = $false
        Checked    = $checked
        Violations = $violations
    }
}

function Assert-AgentToolVocabulary {
    param([string]$Root)

    $result = Test-AgentToolVocabulary -Root $Root
    if ($result.Skipped) { return }
    if ($result.Ok) {
        Write-Info "Agent tool vocabulary OK: $($result.Checked) installed agent file(s)"
        return
    }

    Write-Err "Agent tool vocabulary INVALID — $($result.Violations.Count) file(s) kept an abstract tool name:"
    $result.Violations | ForEach-Object { Write-Err "  $_" }
    Write-Err "Fix: re-run ``install.ps1 update -Source <clone> -AssumeYes -ForcePaths .claude/agents/*`` (substitute the affected directory; the PowerShell channel applies the adapter transform)."
    Write-Err "Do NOT copy content/agents/*.md into a host agents directory verbatim, and do NOT just delete the tools line — that also drops the read-only guarantee."
    throw "Agent tool vocabulary gate failed ($($result.Violations.Count) file(s)). See errors above."
}

function Move-LegacyRules {
    # Takes the managed files out of a retired rules directory without losing
    # user edits, in every mode (interactive, -AssumeYes, -NonInteractive):
    #   clean copy (hash = installedHash)  -> deleted;
    #   modified copy, -NewDir given       -> moved there together with its
    #       manifest entry, flagged userModified (the place phase keeps it, the
    #       report lists it); if an edited or untracked file already sits at the
    #       new path, neither is overwritten - the legacy copy is saved beside
    #       it as `<name>.legacy`;
    #   modified copy, no -NewDir          -> left in place, no longer tracked;
    #   modified copy + -Force / -ForcePaths on the old or the new path -> deleted.
    param(
        [string]$Root,
        [System.Collections.IDictionary]$Manifest,
        [string]$LegacyDir,
        [string]$NewDir
    )
    $keys = @($Manifest.files.Keys | Where-Object { ([string]$_).StartsWith("$LegacyDir/", [StringComparison]::OrdinalIgnoreCase) })
    if ($keys.Count -eq 0) { return }
    $removed = 0
    $moved = @()
    $aside = @()
    $left = @()
    foreach ($k in $keys) {
        $entry = $Manifest.files[$k]
        $abs = Join-Path $Root $k
        $newKey = if ($NewDir) { $NewDir + $k.Substring($LegacyDir.Length) } else { '' }
        if (-not (Test-Path -LiteralPath $abs -PathType Leaf)) {
            [void]$Manifest.files.Remove($k)
            $removed++
            continue
        }
        $expected = if ($entry) { [string]$entry.installedHash } else { '' }
        # Without a recorded hash the file cannot be proven to be ours unchanged.
        $isClean = [bool]$expected -and ((Get-FileSha256 $abs) -eq $expected)
        $isForced = (Test-ForcePath $k) -or ($newKey -and (Test-ForcePath $newKey))
        if ($isClean -or $isForced) {
            Remove-Item -LiteralPath $abs -Force
            [void]$Manifest.files.Remove($k)
            $removed++
            continue
        }
        if (-not $newKey) {
            [void]$Manifest.files.Remove($k)
            $left += $k
            continue
        }
        $newAbs = Join-Path $Root $newKey
        $newParent = Split-Path -Parent $newAbs
        if (-not (Test-Path -LiteralPath $newParent)) { New-Item -ItemType Directory -Path $newParent -Force | Out-Null }
        $canMove = $true
        if (Test-Path -LiteralPath $newAbs) {
            $newEntry = if ($Manifest.files.Contains($newKey)) { $Manifest.files[$newKey] } else { $null }
            $newHash = Get-FileSha256 $newAbs
            # A shipped copy nobody edited, or the same content, gives way.
            $canMove = ($newHash -eq (Get-FileSha256 $abs)) -or
                ($newEntry -and -not $newEntry.userModified -and $newEntry.installedHash -eq $newHash)
        }
        if ($canMove) {
            Move-Item -LiteralPath $abs -Destination $newAbs -Force
            $entry['userModified'] = $true
            [void]$Manifest.files.Remove($k)
            $Manifest.files[$newKey] = $entry
            $moved += $newKey
        }
        else {
            $asideRel = "$newKey.legacy"
            for ($i = 2; Test-Path -LiteralPath (Join-Path $Root $asideRel); $i++) { $asideRel = "$newKey.legacy$i" }
            Move-Item -LiteralPath $abs -Destination (Join-Path $Root $asideRel)
            [void]$Manifest.files.Remove($k)
            $aside += $asideRel
        }
    }
    $legacyAbs = Join-Path $Root $LegacyDir
    if ((Test-Path -LiteralPath $legacyAbs) -and @(Get-ChildItem -LiteralPath $legacyAbs -File -Recurse -Force -ErrorAction SilentlyContinue).Count -eq 0) {
        Remove-Item -LiteralPath $legacyAbs -Recurse -Force -ErrorAction SilentlyContinue
    }
    if ($removed -gt 0) { Write-Info "Migrated: removed $removed unchanged managed entries from legacy $LegacyDir/" }
    if ($moved.Count -gt 0) {
        Write-Warn "Migrated: $($moved.Count) user-modified file(s) moved from $LegacyDir/ with your edits:"
        $moved | ForEach-Object { Write-Warn "  $_" }
    }
    if ($aside.Count -gt 0) {
        Write-Warn "$($aside.Count) user-modified file(s) of $LegacyDir/ saved beside a different file at the new path - merge them by hand:"
        $aside | ForEach-Object { Write-Warn "  $_" }
    }
    if ($left.Count -gt 0) {
        Write-Warn "$($left.Count) user-modified file(s) left in $LegacyDir/ (no longer read or managed) - carry your edits over and delete them:"
        $left | ForEach-Object { Write-Warn "  $_" }
    }
}

function Invoke-Update {
    param(
        [string]$Root,
        [string]$SourceRootRequested
    )
    $manifest = Read-Manifest -Root $Root
    if (-not $manifest) { throw 'No manifest found. Run init first.' }
    if ($manifest.protocol -and [version]$manifest.protocol -gt [version]$script:ProtocolVersion) {
        throw "Manifest protocol $($manifest.protocol) is newer than installer $($script:ProtocolVersion). Update installer first."
    }
    # Detect BEFORE placement whether /economymode was already installed, to
    # announce the feature exactly once — on the update that introduces it.
    $hadEconomyCommand = @($manifest.files.Keys | Where-Object { $_ -match 'economymode' }).Count -gt 0
    # Same for /rulesmodel (active-model adaptation).
    $hadRulesModelCommand = @($manifest.files.Keys | Where-Object { $_ -match 'rulesmodel' }).Count -gt 0
    # Remember which standalone tool installers existed before placement. This
    # makes future additions discoverable without showing /installtools after
    # every routine rules update.
    $knownToolInstallerNames = @(
        $manifest.files.Keys |
            ForEach-Object { [System.IO.Path]::GetFileName([string]$_) } |
            Where-Object { $_ -match '^install.*\.md$' } |
            Sort-Object -Unique
    )

    $sourceRoot = Resolve-SourceRoot -Requested $SourceRootRequested
    Write-Info "Source: $sourceRoot"

    $activeTools = @($manifest.tools)
    $adapters = Load-Adapters -SourceRoot $sourceRoot -Tools $activeTools

    # Every path managed before this run, legacy ones included: -ForcePaths
    # patterns are checked against it in the report.
    $keysBefore = @($manifest.files.Keys)

    Write-Section 'Migration: legacy .ai-rules/rules/ mirror'
    # No client reads this mirror, so a modified file stays where it is (there is
    # no single place to move it to with several active tools).
    Move-LegacyRules -Root $Root -Manifest $manifest -LegacyDir '.ai-rules/rules'
    $legacyParent = Join-Path $Root '.ai-rules'
    if ((Test-Path -LiteralPath $legacyParent) -and @(Get-ChildItem -LiteralPath $legacyParent -Force -ErrorAction SilentlyContinue).Count -eq 0) {
        Remove-Item -LiteralPath $legacyParent -Force -ErrorAction SilentlyContinue
    }

    # Claude Code (v2.0.64+) auto-loads every .md under .claude/rules/ without
    # `paths` frontmatter into context at session start, so the adapter now
    # installs on-demand rules under .claude/rules-1c/. OUR tracked files leave
    # the legacy directory: clean copies are deleted, modified ones move to the
    # new directory with their manifest entry. Files the user placed there
    # personally are never tracked in the manifest and are kept, and the
    # directory itself is removed only when it ends up empty.
    Write-Section 'Migration: legacy .claude/rules/ (auto-loaded by Claude Code)'
    Move-LegacyRules -Root $Root -Manifest $manifest -LegacyDir '.claude/rules' -NewDir '.claude/rules-1c'

    Write-Section 'Migration: Codex prompts and .codex/skills/ (now .agents/skills/)'
    Remove-LegacyCodexArtifacts -Root $Root -Manifest $manifest

    # Snapshot every path we currently track, before the per-update prune below
    # drops the non-userModified entries. Skill pruning consults this to avoid
    # deleting files the user added to a skill directory themselves.
    $script:PreviousFiles = @{}
    foreach ($k in $manifest.files.Keys) { $script:PreviousFiles[$k] = $manifest.files[$k] }

    Write-Section 'Detecting user-modified files'
    Unregister-OpenCodeConfigs -Manifest $manifest
    $dirty = @()
    foreach ($rel in @($manifest.files.Keys)) {
        $abs = Resolve-ManifestPath -Root $Root -Rel $rel
        if (-not (Test-Path $abs)) { continue }
        $actual = Get-FileSha256 $abs
        $expected = $manifest.files[$rel].installedHash
        if ($actual -ne $expected) { $dirty += $rel }
    }
    # Files force-updated this run ("take theirs"): never flagged userModified,
    # so the place/MCP/entry/skill phases overwrite them with the shipped copy.
    $script:ForcedThisRun = @($dirty | Where-Object { Test-ForcePath $_ })
    $script:KeptThisRun = @()
    if ($dirty.Count -gt 0) {
        Write-Warn "User-modified files detected: $($dirty.Count)"
        $dirty | ForEach-Object {
            $tag = if (Test-ForcePath $_) { '  (will be overwritten: -Force)' } else { '' }
            Write-Warn "  $_$tag"
        }
        # -Force / -ForcePaths is a non-interactive, deterministic decision: the
        # listed paths are overwritten regardless of the interactive prompt.
        # Any remaining drifted file falls back to the interactive/keep logic.
        $undecided = @($dirty | Where-Object { -not (Test-ForcePath $_) })
        if ($undecided.Count -gt 0 -and -not $NonInteractive -and -not $AssumeYes) {
            $choice = Read-Choice 'Resolution for remaining drifted files' @('keep', 'take', 'skip') 'keep'
            if ($choice -eq 'keep' -or $choice -eq 'skip') {
                # Keep mine: mark these as userModified so place/MCP/entry/skill skip them.
                foreach ($d in $undecided) { $manifest.files[$d]['userModified'] = $true }
            }
            elseif ($choice -eq 'take') {
                # Take theirs: also CLEAR the userModified flag set by previous
                # runs, otherwise files flagged earlier would silently stay at
                # their old version despite the explicit "take" answer.
                foreach ($d in $undecided) {
                    if ($manifest.files[$d].Contains('userModified')) {
                        [void]$manifest.files[$d].Remove('userModified')
                    }
                }
            }
        }
        elseif ($undecided.Count -gt 0) {
            # Non-interactive default: keep user edits.
            foreach ($d in $undecided) { $manifest.files[$d]['userModified'] = $true }
        }
        # A forced file may still carry the flag of an earlier run until it is
        # placed below; it is overwritten, so it is not "left at its version".
        $script:KeptThisRun = @($dirty | Where-Object {
                $manifest.files[$_] -and $manifest.files[$_].userModified -and -not (Test-ForcePath $_) })
    }

    # Rescan
    $foreign = Invoke-ScanForeign -Root $Root -ActiveTools $activeTools -Manifest $manifest -Adapters $adapters
    $integrations = Invoke-ScanIntegrations -Root $Root
    $manifest.foreignFiles = $foreign
    $manifest.integrations = $integrations

    # Re-place for all files (skipping userModified)
    # Approach: put places into manifest; for userModified, preserve entry but do not overwrite
    # AGENTS.md is placed by Update-AgentsMd, not by Invoke-PlacePhase, and its
    # refresh decision needs the previous installedHash from the manifest.
    # Dropping the clean entry here made Update-AgentsMd treat the existing
    # file as user-owned: it was never refreshed and got permanently flagged
    # userModified on every update. The OpenSpec bundle has the same rule:
    # Invoke-OpenSpecArtifacts leaves a file it finds on disk without an entry
    # to the user, so a dropped entry froze the bundle after the first update.
    # Adapter entry files (CLAUDE.md / QWEN.md / KODA.md) follow the same
    # contract: without its record an unchanged stub looks user-owned.
    $newFiles = [ordered]@{}
    foreach ($k in $manifest.files.Keys) {
        # Per-server MCP ownership must survive pruning so update can replace
        # our servers while preserving pre-existing user servers with any id.
        if ($manifest.files[$k].userModified -or $k -eq $script:AgentsMdFileName -or
            $manifest.files[$k].Contains('managedServers') -or
            ([string]$manifest.files[$k].source).StartsWith('content/openspec-bundle/') -or
            ([string]$manifest.files[$k].source).EndsWith('#entry')) { $newFiles[$k] = $manifest.files[$k] }
    }
    $manifest.files = $newFiles

    Write-Section 'Place (update)'
    Invoke-PlacePhase -Root $Root -SourceRoot $sourceRoot -ActiveTools $activeTools -Adapters $adapters -Manifest $manifest
    # Merge userModified preservations (they may have been overwritten by Place if source names collide; guard at place time is not implemented in v1)

    Write-Section 'OpenSpec scaffold (update)'
    Invoke-OpenSpecScaffold -Root $Root -SourceRoot $sourceRoot -Manifest $manifest
    $rescanned = Invoke-ScanIntegrations -Root $Root
    if ($rescanned.Contains('openspec')) {
        $wasScaffolded = $false
        if ($manifest.integrations.Contains('openspec') -and $manifest.integrations['openspec'].Contains('scaffolded')) {
            $wasScaffolded = [bool]$manifest.integrations['openspec']['scaffolded']
        }
        $rescanned['openspec']['scaffolded'] = $wasScaffolded
    }
    $manifest.integrations = $rescanned

    Write-Section 'OpenSpec artefacts (update)'
    Invoke-OpenSpecArtifacts -Root $Root -SourceRoot $sourceRoot -ActiveTools $activeTools -Manifest $manifest

    # .dev.env runs before MCP so that {INFOBASE_PUBLISH_URL} placeholders in
    # `content/mcp-servers.json` resolve against the actual project value
    # when MCP configs are re-rendered.
    Write-Section '.dev.env (update — placed only if missing)'
    Place-DevEnv -Root $Root -SourceRoot $sourceRoot -Manifest $manifest
    Invoke-LegacyInfobaseSettingsMigration -Root $Root -Manifest $manifest
    Ensure-EdtUsageSetting -Root $Root -Manifest $manifest
    Ensure-CodeOwnerSetting -Root $Root -Manifest $manifest
    Ensure-SupportSettings -Root $Root -Manifest $manifest
    Ensure-OptInHookSettings -Root $Root -Manifest $manifest
    Invoke-HooksPhase -Root $Root -SourceRoot $sourceRoot -ActiveTools $activeTools -Manifest $manifest

    Write-Section 'OpenSpec project.md (update / 1C autodetect)'
    Invoke-OpenSpecProjectMd -Root $Root -Manifest $manifest

    Write-Section 'MCP (update)'
    $extMcp = Resolve-ExternalMcpMode -ProjectRoot $Root
    if ($extMcp.Mode -eq 'external') {
        Write-Info '  Обнаружена внешняя установка MCP (install.manifest.json) — MCP-конфиги инструментов НЕ изменяются.'
    }
    else {
        Invoke-McpPhase -Root $Root -SourceRoot $sourceRoot -ActiveTools $activeTools -Adapters $adapters -Manifest $manifest
    }

    Write-Section 'AGENTS.md (update)'
    Update-AgentsMd -Root $Root -SourceRoot $sourceRoot -ActiveTools $activeTools -Adapters $adapters -Manifest $manifest

    Write-Section 'Root templates (update)'
    Place-RootTemplates -Root $Root -SourceRoot $sourceRoot -Manifest $manifest

    if ($extMcp.Mode -eq 'external') {
        Write-Section 'External MCP (USER-RULES.md sync)'
        $extResult = Invoke-ExternalMcpPhase -ProjectRoot $Root -Detection $extMcp -Manifest $manifest -ActiveTools $activeTools -Adapters $adapters
        Write-Info "  MCP: external. Конфиги не тронуты. USER-RULES.md синхронизирован ($($extResult.GlobalCount) глобальных + $($extResult.ProjectCount) проектных серверов)."
    }

    $manifest.updatedAt = [datetime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
    $manifest.lastChannel = $script:LastChannel
    $manifest.version = Get-SourceVersion -SourceRoot $sourceRoot
    Set-ManifestToolVersions -Manifest $manifest -Tools $activeTools -Version $manifest.version

    Write-Manifest -Root $Root -Manifest $manifest

    Write-Section 'OpenCode agent frontmatter gate'
    Assert-OpenCodeAgentFrontmatter -Root $Root

    Write-Section 'Agent tool vocabulary gate'
    Assert-AgentToolVocabulary -Root $Root

    Write-Section 'Report'
    Write-Info 'Update complete.'
    $forced = @($script:ForcedThisRun)
    $kept = @($script:KeptThisRun)
    if ($forced.Count -gt 0) {
        Write-Info "  Overwritten with shipped version (-Force): $($forced.Count) file(s)."
    }
    if ($kept.Count -gt 0) {
        Write-Warn "  $($kept.Count) file(s) were LEFT AT THEIR PREVIOUS VERSION because they are user-modified — they did NOT receive this update:"
        $kept | ForEach-Object { Write-Warn "    $_" }
        Write-Warn '  To pull the shipped version for these files, re-run `update -Force` (all of them) or `update -ForcePaths "<path>[,<path>...]"` (specific files, comma-separated, also through `powershell -File`). Your current edits to those files will be replaced.'
    }
    if ($script:ForcePaths) {
        $unmatched = Get-UnmatchedForcePaths -KnownPaths ($keysBefore + @($manifest.files.Keys))
        if ($unmatched.Count -gt 0) {
            Write-Warn "  -ForcePaths: $($unmatched.Count) pattern(s) matched no managed path, nothing was overwritten by them:"
            $unmatched | ForEach-Object { Write-Warn "    $_" }
        }
    }
    if (-not $hadEconomyCommand) { Write-EconomyModeAnnouncement }
    if (-not $hadRulesModelCommand) { Write-RulesModelAnnouncement -Root $Root }
    Write-RestartRecommendation -ActiveTools $activeTools -McpCount $manifest.mcpServers.Count
    Write-McpEffectivenessReminder -Root $Root -ExternalMcp $extMcp
    $currentToolInstallerNames = @(
        Get-ChildItem -LiteralPath (Join-Path $sourceRoot 'content\commands') -Filter 'install*.md' -File -ErrorAction SilentlyContinue |
            ForEach-Object { $_.Name } |
            Sort-Object -Unique
    )
    $newToolInstallerNames = @($currentToolInstallerNames | Where-Object { $_ -notin $knownToolInstallerNames })
    if ($newToolInstallerNames.Count -gt 0) {
        Write-InstallToolsAnnouncement -NewInstallers $newToolInstallerNames
    }
}

function Invoke-Add {
    param(
        [string]$Root,
        [string]$SourceRootRequested,
        [string]$NewTool
    )
    if (-not $NewTool) { throw '-Tool is required for add command' }
    if ($NewTool -notin $script:SupportedTools) { throw "Unknown tool: $NewTool" }

    $manifest = Read-Manifest -Root $Root
    if (-not $manifest) { throw 'No manifest found. Run init first.' }
    if ($manifest.tools -contains $NewTool) {
        Write-Warn "$NewTool already installed. Use 'update' to refresh."
        return
    }

    $sourceRoot = Resolve-SourceRoot -Requested $SourceRootRequested
    $activeTools = @($NewTool)
    $adapters = Load-Adapters -SourceRoot $sourceRoot -Tools $activeTools

    $foreign = Invoke-ScanForeign -Root $Root -ActiveTools $activeTools -Manifest $manifest -Adapters $adapters
    $integrations = $manifest.integrations
    if (-not $integrations) { $integrations = [ordered]@{} }

    Write-Section "Placing files for tool: $NewTool"
    Invoke-PlacePhase -Root $Root -SourceRoot $sourceRoot -ActiveTools $activeTools -Adapters $adapters -Manifest $manifest
    Invoke-OpenSpecArtifacts -Root $Root -SourceRoot $sourceRoot -ActiveTools $activeTools -Manifest $manifest

    # Place .dev.env BEFORE the MCP phase so {INFOBASE_PUBLISH_URL}
    # placeholders in `content/mcp-servers.json` substitute against the
    # actual project value when rendering the newly-added tool's MCP config.
    Place-DevEnv -Root $Root -SourceRoot $sourceRoot -Manifest $manifest
    Invoke-LegacyInfobaseSettingsMigration -Root $Root -Manifest $manifest
    Ensure-EdtUsageSetting -Root $Root -Manifest $manifest
    Ensure-CodeOwnerSetting -Root $Root -Manifest $manifest
    Ensure-SupportSettings -Root $Root -Manifest $manifest
    Ensure-OptInHookSettings -Root $Root -Manifest $manifest
    Invoke-HooksPhase -Root $Root -SourceRoot $sourceRoot -ActiveTools $activeTools -Manifest $manifest
    $extMcp = Resolve-ExternalMcpMode -ProjectRoot $Root
    if ($extMcp.Mode -eq 'external') {
        Write-Info '  Обнаружена внешняя установка MCP (install.manifest.json) — MCP-конфиг для нового инструмента НЕ создаётся.'
    }
    else {
        Invoke-McpPhase -Root $Root -SourceRoot $sourceRoot -ActiveTools $activeTools -Adapters $adapters -Manifest $manifest
    }

    # Merge foreign files for this tool into manifest
    foreach ($k in $foreign.Keys) { $manifest.foreignFiles[$k] = $foreign[$k] }

    # Update tools list
    $manifest.tools = @($manifest.tools) + $NewTool
    Set-ManifestToolVersions -Manifest $manifest -Tools @($NewTool) -Version (Get-SourceVersion -SourceRoot $sourceRoot)

    # Refresh AGENTS.md against the FULL active tool set so that the
    # canonical rules dir resolution sees existing tools too, not only the
    # newly added one.
    $allActive = @($manifest.tools)
    $allAdapters = Load-Adapters -SourceRoot $sourceRoot -Tools $allActive
    Update-AgentsMd -Root $Root -SourceRoot $sourceRoot -ActiveTools $allActive -Adapters $allAdapters -Manifest $manifest

    Place-RootTemplates -Root $Root -SourceRoot $sourceRoot -Manifest $manifest

    if ($extMcp.Mode -eq 'external') {
        $extResult = Invoke-ExternalMcpPhase -ProjectRoot $Root -Detection $extMcp -Manifest $manifest -ActiveTools $activeTools -Adapters $adapters
        Write-Info "  MCP: external. USER-RULES.md синхронизирован ($($extResult.GlobalCount) глобальных + $($extResult.ProjectCount) проектных серверов)."
    }

    $manifest.updatedAt = [datetime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
    Write-Manifest -Root $Root -Manifest $manifest

    Write-Section 'OpenCode agent frontmatter gate'
    Assert-OpenCodeAgentFrontmatter -Root $Root

    Write-Section 'Agent tool vocabulary gate'
    Assert-AgentToolVocabulary -Root $Root

    Write-Info "Added rules for $NewTool."
    Write-RestartRecommendation -ActiveTools $activeTools -McpCount $manifest.mcpServers.Count
}

# Strip ONLY the top-level merge key from a SHARED tool config that the
# installer deep-merged into (opencode.json / .kilo/kilo.json → `mcp`;
# `.qwen/settings.json` → `mcpServers`). Deleting the whole file on `remove`
# would destroy the user's own config (model, theme, instructions,
# skills.paths, permissions…). If after removing the key nothing meaningful
# is left (empty, or only a `$schema` marker the installer added), delete
# the now-pointless file.
function Remove-McpKeyFromConfig {
    param(
        [string]$Path,
        [string]$Key = 'mcp',
        [System.Collections.IDictionary]$Entry
    )
    if (-not (Test-Path $Path)) { return }
    if (-not $Key) { $Key = 'mcp' }
    try {
        $raw = Get-Content -Path $Path -Raw -ErrorAction Stop
        $obj = $raw | ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        # Not valid JSON — do not touch a file we cannot safely parse.
        return
    }
    if ($Entry -and $Entry.Contains('managedServers')) {
        $kept = ConvertTo-OrderedHashtable $obj
        $servers = Get-McpConfigMap -Config $kept -Key $Key
        if ($null -eq $servers) { return }
        foreach ($id in @($Entry['managedServers'])) {
            if ($servers.Contains($id)) { [void]$servers.Remove($id) }
        }
        # Prune empty containers, but preserve sibling settings at every level.
        $parts = @($Key -split '\.')
        for ($i = $parts.Count - 1; $i -ge 0; $i--) {
            $parent = $kept
            for ($j = 0; $j -lt $i; $j++) { $parent = $parent[$parts[$j]] }
            if ($parent[$parts[$i]].Count -gt 0) { break }
            [void]$parent.Remove($parts[$i])
        }
        if (@($kept.Keys | Where-Object { $_ -ne '$schema' }).Count -eq 0) {
            Remove-Item -LiteralPath $Path -Force
        }
        else { Write-TextFile -Path $Path -Content ((ConvertTo-Json $kept -Depth 20) + "`n") }
        return
    }
    $kept = [ordered]@{}
    foreach ($prop in $obj.PSObject.Properties) {
        if ($prop.Name -eq $Key) { continue }
        $kept[$prop.Name] = $prop.Value
    }
    $meaningful = @($kept.Keys | Where-Object { $_ -ne '$schema' })
    if ($meaningful.Count -eq 0) {
        Remove-Item -Force $Path -ErrorAction SilentlyContinue
        return
    }
    Write-TextFile -Path $Path -Content ((ConvertTo-Json $kept -Depth 20) + "`n")
}

function Get-MergedMcpKey {
    param($Entry)
    if ($Entry -is [System.Collections.IDictionary] -and $Entry.Contains('mergeKey') -and $Entry['mergeKey']) {
        return [string]$Entry['mergeKey']
    }
    return 'mcp'
}

# True when a manifest file entry marks a shared, deep-merged MCP config
# (see Invoke-McpPhase). Such files are stripped, not deleted, on removal.
function Test-MergedMcpEntry {
    param($Entry)
    return ($Entry -is [System.Collections.IDictionary] -and $Entry.Contains('merged') -and $Entry['merged'])
}

function Invoke-Remove {
    param(
        [string]$Root,
        [string]$ScopeTool
    )
    $manifest = Read-Manifest -Root $Root
    if (-not $manifest) { Write-Info 'No manifest; nothing to remove.'; return }
    Unregister-OpenCodeConfigs -Manifest $manifest

    if ($ScopeTool) {
        Remove-HookToolRegistration -Root $Root -Manifest $manifest -Tool $ScopeTool
        $leftover = ($manifest.Contains('toolVersions') -and $manifest['toolVersions'] -is [System.Collections.IDictionary] -and
            $manifest['toolVersions'].Contains($ScopeTool)) -or
            ($manifest.files -and @($manifest.files.Values | Where-Object {
                    $_ -is [System.Collections.IDictionary] -and $ScopeTool -in @(Merge-ManifestOwners -Entry $_ -OwnerTool '') }).Count -gt 0)
        if ($ScopeTool -notin $manifest.tools -and -not $leftover) { Write-Warn "$ScopeTool is not installed."; return }
        Write-Info "Removing rules for $ScopeTool only."
        $toolPrefixes = @(".$ScopeTool/")
        # Claude uses `.claude/` but also generates `CLAUDE.md` entry; Codex uses `.codex/` + `AGENTS.md` edits; handle per-tool cleanup:
        switch ($ScopeTool) {
            'claude-code'   { $toolPrefixes = @('.claude/', 'CLAUDE.md', '.mcp.json') }
            'command-code'  { $toolPrefixes = @('.commandcode/', '.mcp.json') }
            'codex'         { $toolPrefixes = @('.codex/', '.agents/skills/') }
            'opencode'      { $toolPrefixes = @('.opencode/', 'opencode.json') }
            'kilocode'      { $toolPrefixes = @('.kilo/', '.kilocode/') }
            'kimi'          { $toolPrefixes = @('.kimi-code/', '.kimi/') }
            'qwen'          { $toolPrefixes = @('.qwen/', 'QWEN.md') }
            'cline'         { $toolPrefixes = @('.cline/', '.clinerules/') }
            'zcode'         { $toolPrefixes = @('.zcode/') }
            'mimocode'      { $toolPrefixes = @('.mimocode/', 'mimocode.json') }
            'pi'            { $toolPrefixes = @('.pi/') }
            'copilot'       { $toolPrefixes = @('.github/rules-1c/', '.github/agents/', '.github/prompts/', '.github/skills/', '.github/copilot-instructions.md', '.vscode/mcp.json') }
            'windsurf'      { $toolPrefixes = @('.windsurf/') }
            'roocode'       { $toolPrefixes = @('.roo/') }
            'gemini'        { $toolPrefixes = @('.gemini/', 'GEMINI.md') }
            'kiro'          { $toolPrefixes = @('.kiro/') }
            'yandex'        { $toolPrefixes = @('.codeassistant/') }
            'cursor'        { $toolPrefixes = @('.cursor/') }
            'other'         { $toolPrefixes = @('.ai-agent/') }
        }
        $toRemove = @()
        foreach ($rel in @($manifest.files.Keys)) {
            $entry = $manifest.files[$rel]
            if ($entry -is [System.Collections.IDictionary] -and
                $ScopeTool -in @(Merge-ManifestOwners -Entry $entry -OwnerTool '')) {
                $toRemove += $rel
                continue
            }
            foreach ($p in $toolPrefixes) {
                if ($rel -eq $p -or $rel.StartsWith($p.TrimEnd('/') + '/')) {
                    $toRemove += $rel; break
                }
            }
        }
        $removedCount = 0
        foreach ($rel in $toRemove) {
            $entry = $manifest.files[$rel]
            # `owners`, or the legacy singular `ownerTool` of older manifests.
            $owners = if ($entry -is [System.Collections.IDictionary]) { @(Merge-ManifestOwners -Entry $entry -OwnerTool '') } else { @() }
            if ($owners.Count -gt 0) {
                if ($ScopeTool -notin $owners) {
                    # The path is under this tool's directory but belongs to a
                    # different active tool (for example OpenCode skills stored
                    # in the shared `.claude/skills/` directory).
                    continue
                }
                $remainingOwners = @($owners | Where-Object { $_ -ne $ScopeTool })
                if ($remainingOwners.Count -gt 0) {
                    $entry['owners'] = $remainingOwners
                    if ($entry.Contains('ownerTool')) { $entry.Remove('ownerTool') }
                    continue
                }
            }
            $abs = Resolve-ManifestPath -Root $Root -Rel $rel
            if (Test-MergedMcpEntry $entry) {
                # Shared config (opencode.json / .kilo/kilo.json /
                # `.qwen/settings.json`): strip the merge key only, never
                # delete the user's whole config.
                Remove-McpKeyFromConfig -Path $abs -Key (Get-MergedMcpKey $entry) -Entry $entry
            }
            elseif (Test-Path $abs) {
                Remove-Item -Force $abs -ErrorAction SilentlyContinue
            }
            $manifest.files.Remove($rel)
            $removedCount++
        }
        $manifest.tools = @($manifest.tools | Where-Object { $_ -ne $ScopeTool })
        if ($manifest.foreignFiles.Contains($ScopeTool)) { $manifest.foreignFiles.Remove($ScopeTool) }
        if ($manifest.Contains('toolVersions') -and $manifest['toolVersions'] -is [System.Collections.IDictionary] -and
            $manifest['toolVersions'].Contains($ScopeTool)) { $manifest['toolVersions'].Remove($ScopeTool) }
        # Rebuild AGENTS.md without this tool's contributions (we just strip block if no tools left)
        if ($manifest.tools.Count -eq 0) {
            # Delete AGENTS.md if no non-managed content
            $ap = Join-Path $Root $script:AgentsMdFileName
            if (Test-Path $ap) { Remove-Item -Force $ap; $manifest.files.Remove($script:AgentsMdFileName) }
            Remove-Item -Force (Join-Path $Root $script:ManifestFileName) -ErrorAction SilentlyContinue
            Remove-HookState -Root $Root
            Write-Info "All tools removed; manifest deleted."
            return
        }
        $manifest.updatedAt = [datetime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
        Write-Manifest -Root $Root -Manifest $manifest
        Write-Info "Removed $ScopeTool ($removedCount files; shared files still owned by other tools were kept)."
    }
    else {
        if ($manifest.Contains('hooks') -and $manifest['hooks'].Contains('configs')) {
            foreach ($tool in @($manifest['hooks']['configs'].Keys)) {
                Remove-HookToolRegistration -Root $Root -Manifest $manifest -Tool $tool
            }
        }
        Write-Info 'Removing all installed files.'
        $keptTemplates = @()
        foreach ($rel in @($manifest.files.Keys)) {
            $entry = $manifest.files[$rel]
            # Placed-once templates (USER-RULES.md, memory.md, LLM-RULES.md,
            # .dev.env) belong to the user/project — `remove` never deletes
            # them (AGENT-INSTALL.md → Update / add / remove).
            if ($entry -is [System.Collections.IDictionary] -and
                $entry.Contains('template') -and $entry['template']) {
                $keptTemplates += $rel
                continue
            }
            $abs = Resolve-ManifestPath -Root $Root -Rel $rel
            if (Test-MergedMcpEntry $entry) {
                # Shared config (opencode.json / .kilo/kilo.json /
                # `.qwen/settings.json`): strip the merge key only, never
                # delete the user's whole config.
                Remove-McpKeyFromConfig -Path $abs -Key (Get-MergedMcpKey $entry) -Entry $entry
            }
            elseif (Test-Path $abs) {
                Remove-Item -Force $abs -ErrorAction SilentlyContinue
            }
        }
        if ($keptTemplates.Count -gt 0) {
            Write-Info ("Kept (user/project files): " + (($keptTemplates | Sort-Object) -join ', '))
        }
        Remove-Item -Force (Join-Path $Root $script:ManifestFileName) -ErrorAction SilentlyContinue
        # Clean up empty per-tool directories. Tool id ≠ directory name for several
        # adapters (kilocode→.kilo, kimi→.kimi-code, command-code→.commandcode,
        # other→.ai-agent), so map explicitly instead of ".$t".
        $cleanupDirs = @('.ai-rules')
        foreach ($t in $manifest.tools) {
            switch ($t) {
                'other'        { $cleanupDirs += '.ai-agent' }
                'kilocode'     { $cleanupDirs += '.kilo'; $cleanupDirs += '.kilocode' }
                'kimi'         { $cleanupDirs += '.kimi-code'; $cleanupDirs += '.kimi' }
                'command-code' { $cleanupDirs += '.commandcode' }
                'claude-code'  { $cleanupDirs += '.claude' }
                'qwen'         { $cleanupDirs += '.qwen' }
                'cline'        { $cleanupDirs += '.cline'; $cleanupDirs += '.clinerules' }
                'pi'           { $cleanupDirs += '.pi' }
                'codex'        { $cleanupDirs += '.codex'; $cleanupDirs += '.agents/skills'; $cleanupDirs += '.agents' }
                default        { $cleanupDirs += ".$t" }
            }
        }
        foreach ($rel in $cleanupDirs) {
            $dir = Join-Path $Root $rel
            if (Test-Path $dir) {
                $remaining = Get-ChildItem -Recurse -Force $dir -ErrorAction SilentlyContinue |
                    Where-Object { -not $_.PSIsContainer }
                if (-not $remaining -or $remaining.Count -eq 0) {
                    Remove-Item -Force -Recurse $dir
                }
            }
        }
        Write-Info 'Removal complete.'
        Remove-HookState -Root $Root
    }
}

# doctor: copies the manifest still tracks for tools outside `tools`, tools
# whose copies were placed from another version than `version`, and a version
# that `/checkupdates` cannot compare. Returns the number of warnings.
function Test-ManifestAdapterConsistency {
    param(
        [string]$Root,
        [System.Collections.IDictionary]$Manifest
    )
    $warnings = 0
    $version = [string]$Manifest.version
    if ($version -notmatch '^[0-9a-f]{7,40}$') {
        Write-Warn "  Version '$version' is not a release sha: /checkupdates cannot compare it. Run update from a git clone or a release ZIP of the rules."
        $warnings++
    }
    $tools = @($Manifest.tools)
    $owned = [ordered]@{}
    foreach ($k in $Manifest.files.Keys) {
        $entry = $Manifest.files[$k]
        if (-not ($entry -is [System.Collections.IDictionary])) { continue }
        foreach ($o in @(Merge-ManifestOwners -Entry $entry -OwnerTool '')) {
            if (-not $owned.Contains($o)) { $owned[$o] = 0 }
            $owned[$o]++
        }
    }
    $toolVersions = [ordered]@{}
    if ($Manifest.Contains('toolVersions') -and $Manifest['toolVersions'] -is [System.Collections.IDictionary]) { $toolVersions = $Manifest['toolVersions'] }
    $orphans = @(@($owned.Keys) + @($toolVersions.Keys) | Where-Object { $_ -and $tools -notcontains $_ } | Select-Object -Unique)
    foreach ($t in $orphans) {
        $count = if ($owned.Contains($t)) { $owned[$t] } else { 0 }
        $from = if ($toolVersions.Contains($t)) { ", placed from $($toolVersions[$t])" } else { '' }
        Write-Warn "  $t is not in tools, but $count managed file(s) of it remain$from; update does not refresh them."
        Write-Warn "    Keep it: install.ps1 add -Tool $t   Drop it: install.ps1 remove -Tool $t"
        $warnings++
    }
    foreach ($t in $tools) {
        if ($toolVersions.Contains($t) -and [string]$toolVersions[$t] -ne $version) {
            Write-Warn "  $t copies were placed from $($toolVersions[$t]), the installed version is ${version}: run install.ps1 update."
            $warnings++
        }
    }
    # Copies of one source in several adapters: the same file inside a skill
    # (`source` names the skill folder) or the same rule/agent/command file.
    $groups = [ordered]@{}
    $unstamped = 0
    foreach ($k in $Manifest.files.Keys) {
        $entry = $Manifest.files[$k]
        if (-not ($entry -is [System.Collections.IDictionary]) -or -not $entry['source']) { continue }
        if (-not $entry.Contains('sourceHash')) {
            if ([string]$entry['source'] -match '^content/(rules|agents|commands|skills|packs)/') { $unstamped++ }
            continue
        }
        $src = ([string]$entry['source']).Replace('\', '/')
        $rel = ([string]$k).Replace('\', '/')
        $leaf = $src.Split('/')[-1]
        $at = $rel.IndexOf("/$leaf/")
        $groupKey = if ($at -ge 0 -and -not [IO.Path]::GetExtension($leaf)) { $src + '/' + $rel.Substring($at + $leaf.Length + 2) } else { $src }
        if (-not $groups.Contains($groupKey)) { $groups[$groupKey] = @() }
        $edited = if ($entry.userModified) { ', edited' } else { '' }
        $groups[$groupKey] += [pscustomobject]@{ Label = "$rel ($($entry['sourceHash'])$edited)"; Hash = [string]$entry['sourceHash'] }
    }
    $divergent = @($groups.Keys | Where-Object { @($groups[$_] | ForEach-Object { $_.Hash } | Select-Object -Unique).Count -gt 1 })
    if ($divergent.Count -gt 0) {
        Write-Warn "  Copies of $($divergent.Count) source file(s) differ between adapters (placed from different source versions or kept as edited); run install.ps1 update:"
        foreach ($g in @($divergent | Select-Object -First 10)) {
            Write-Warn "    ${g}: $(@($groups[$g] | ForEach-Object { $_.Label }) -join '; ')"
        }
        if ($divergent.Count -gt 10) { Write-Warn "    ... and $($divergent.Count - 10) more" }
        $warnings++
    }
    if ($unstamped -gt 0) {
        Write-Info "  $unstamped managed copy(ies) predate source stamps; the cross-adapter check covers them after the next update."
    }

    # Tool folders outside `tools`: untracked files there named after our
    # rules, agents, commands or skills are copies an old init + update dropped
    # from the manifest; they are no longer updated.
    $folders = @(Get-ToolDetectionSignals $Root | Where-Object { $tools -notcontains $_ -and $orphans -notcontains $_ })
    if ($folders.Count -gt 0) {
        $names = @{}
        foreach ($k in $Manifest.files.Keys) {
            $entry = $Manifest.files[$k]
            if (-not ($entry -is [System.Collections.IDictionary]) -or -not $entry['source']) { continue }
            $src = ([string]$entry['source']).Replace('\', '/')
            if ($src -notmatch '^content/(rules|agents|commands|skills|packs)/') { continue }
            $names[[IO.Path]::GetFileNameWithoutExtension($src.Split('/')[-1])] = $true
        }
        # Adapters from the recorded source, else from the folder of this
        # installer when that source is gone (a temp download, a moved clone).
        $folderAdapters = $null
        foreach ($candidate in @([string]$Manifest.source, [string]$PSScriptRoot)) {
            if (-not $candidate -or (Test-SourceIsUrl $candidate) -or
                -not (Test-Path -LiteralPath (Join-Path $candidate 'adapters') -PathType Container)) { continue }
            try { $folderAdapters = Load-Adapters -SourceRoot $candidate -Tools $folders; break } catch { $folderAdapters = $null }
        }
        foreach ($t in $folders) {
            $stale = 0
            $seen = @{}
            if ($folderAdapters -and $folderAdapters[$t]) {
                foreach ($d in @(Get-AdapterTargetDirs $folderAdapters[$t])) {
                    if ([IO.Path]::IsPathRooted($d)) { continue }
                    $abs = Join-Path $Root $d
                    if (-not (Test-Path -LiteralPath $abs -PathType Container)) { continue }
                    foreach ($f in @(Get-ChildItem -LiteralPath $abs -Recurse -File -ErrorAction SilentlyContinue)) {
                        $rel = (Get-InstallerRelativePath -BasePath $Root -ChildPath $f.FullName).Replace('\', '/')
                        if ($Manifest.files.Contains($rel) -or $seen.ContainsKey($rel)) { continue }
                        $seen[$rel] = $true
                        # Names are matched inside the adapter folder only, so
                        # `.cursor/skills/...` never matches a rule named `skills`.
                        $inDir = (Get-InstallerRelativePath -BasePath $abs -ChildPath $f.FullName).Replace('\', '/')
                        $own = @($inDir.Split('/') | Where-Object { $names.ContainsKey([IO.Path]::GetFileNameWithoutExtension($_)) })
                        if ($own.Count -gt 0) { $stale++ }
                    }
                }
            }
            if ($stale -gt 0) {
                Write-Warn "  $t is not in tools, but $stale untracked file(s) in its folders are named after rule copies; they are not managed or updated."
                Write-Warn "    Keep it: install.ps1 add -Tool $t   Drop it: delete those copies"
                $warnings++
            }
            else {
                Write-Info "  Folder of a tool outside tools: $t. Rule copies there, if any, are not managed or updated (install.ps1 add -Tool $t)."
            }
        }
    }
    return $warnings
}

function Invoke-Doctor {
    param([string]$Root)
    $manifest = Read-Manifest -Root $Root
    if (-not $manifest) { Write-Info 'No manifest found. Nothing installed.'; return }

    Write-Section 'Installed'
    Write-Info "Protocol: $($manifest.protocol)"
    Write-Info "Version: $($manifest.version) (installed $($manifest.installedAt), updated $($manifest.updatedAt))"
    Write-Info "Tools: $(($manifest.tools) -join ', ')"
    Write-Info "Files: $($manifest.files.Count)"
    Write-Info "MCP servers: $(($manifest.mcpServers) -join ', ')"

    Write-Section 'Release version and adapters'
    $doctorWarnings = Test-ManifestAdapterConsistency -Root $Root -Manifest $manifest
    if ($doctorWarnings -eq 0) { Write-Info 'OK — every managed copy belongs to an installed tool and the current version.' }

    Write-Section 'File integrity'
    $verify = Invoke-Verify -Root $Root -Manifest $manifest
    if ($verify.Ok) { Write-Info "All $($verify.Count) files match manifest." }
    else {
        Write-Warn "Mismatches: $($verify.Mismatches.Count)"
        $verify.Mismatches | ForEach-Object { Write-Warn "  $_" }
    }

    Write-Section 'Agent hooks'
    $hookCheck = Test-HookRegistration -Root $Root -Manifest $manifest
    if ($hookCheck.Checked -eq 0) { Write-Info 'SKIP — no hooks recorded in the manifest.' }
    elseif ($hookCheck.Mismatches.Count -eq 0) { Write-Info "OK — $($hookCheck.Checked) recorded handler(s) registered." }
    else {
        Write-Warn "Mismatches with the manifest: $($hookCheck.Mismatches.Count)"
        $hookCheck.Mismatches | ForEach-Object { Write-Warn "  $_" }
        Write-Warn '  install.ps1 update registers the recorded handlers again; an entry edited by hand stays next to them.'
    }

    Write-Section 'OpenCode agent frontmatter'
    $ocAgents = Test-OpenCodeAgentFrontmatter -Root $Root
    if ($ocAgents.Skipped) {
        Write-Info 'SKIP — no .opencode/agent(s)/ directory.'
    }
    elseif ($ocAgents.Ok) {
        Write-Info "OK — $($ocAgents.Checked) agent file(s); no tools arrays."
    }
    else {
        Write-Err "FAIL — $($ocAgents.Violations.Count) agent file(s) still have a tools ARRAY (OpenCode will not start):"
        $ocAgents.Violations | ForEach-Object { Write-Err "  $_" }
        Write-Err 'Repair: install.ps1 update -Source <clone> -AssumeYes -ForcePaths .opencode/agent/*'
    }

    Write-Section 'User-modified files'
    $userMod = @()
    foreach ($k in $manifest.files.Keys) {
        if ($manifest.files[$k].userModified) { $userMod += $k }
    }
    if ($userMod.Count -eq 0) { Write-Info 'None.' }
    else { $userMod | ForEach-Object { Write-Info "  $_" } }

    Write-Section 'Foreign files'
    foreach ($t in $manifest.foreignFiles.Keys) {
        $cnt = $manifest.foreignFiles[$t].Count
        if ($cnt -gt 0) { Write-Info "  ${t}: $cnt file(s)" }
    }

    Write-Section 'Integrations'
    if ($manifest.integrations -and $manifest.integrations.Count -gt 0) {
        foreach ($k in $manifest.integrations.Keys) {
            $i = $manifest.integrations[$k]
            if ($k -eq 'mcp' -and $i -and $i.Contains('mode')) {
                Write-Info "  mcp: mode=$($i['mode'])$(if ($i['mode'] -eq 'external') { " (manifest: $($i['manifestPath']); серверы: $(@($i['globalServerIds']).Count) глоб. + $(@($i['projectServerIds']).Count) проектн.)" })"
                continue
            }
            if ($i.detected) {
                $tag = if ($i.Contains('scaffolded') -and $i['scaffolded']) { ' [scaffolded]' } else { '' }
                $bundleTag = if ($i.Contains('artifactsBundleVersion') -and $i['artifactsBundleVersion']) { " [artefacts v$($i['artifactsBundleVersion'])]" } else { '' }
                Write-Info "  ${k}: detected ($($i.files.Count) files)$tag$bundleTag"
            }
        }
    }
    else {
        Write-Info '  (none)'
    }
}

function Invoke-Eject {
    param([string]$Root)
    $path = Join-Path $Root $script:ManifestFileName
    if (-not (Test-Path $path)) { Write-Info 'No manifest to eject.'; return }
    Remove-Item -Force $path
    Write-Info 'Manifest removed. Installed files are preserved; future installers will treat them as foreign.'
}

# ============================================================================
# SECTION 14: MAIN DISPATCH
# ============================================================================

$ErrorActionPreference = 'Stop'

if ($ProjectRoot) {
    if (-not (Test-Path $ProjectRoot)) {
        Write-Err "ProjectRoot does not exist: $ProjectRoot"
        exit 1
    }
    $projectRoot = (Resolve-Path $ProjectRoot).Path
}
else {
    $projectRoot = (Get-Location).Path
}

# Normalise -Tools argument: accept comma-separated single string (CLI convenience)
if ($Tools -and $Tools.Count -eq 1 -and $Tools[0].Contains(',')) {
    $Tools = @($Tools[0] -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}
if ($Packs -and $Packs.Count -eq 1 -and $Packs[0].Contains(',')) {
    $Packs = @($Packs[0] -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

try {
    if ($PSBoundParameters.ContainsKey('ForcePaths')) {
        $script:ForcePaths = Resolve-ForcePathList -Paths $ForcePaths -Root $projectRoot
        if ($Command -eq 'update' -and $Tool) {
            Write-Warn "Argument '$Tool' is ignored: -ForcePaths takes one comma-separated list (`"a,b`"), not a space-separated one."
        }
    }
    switch ($Command) {
        'init'   { Invoke-Init   -Root $projectRoot -SourceRootRequested $Source -RequestedTools $Tools }
        'update' { Invoke-Update -Root $projectRoot -SourceRootRequested $Source }
        'add'    { Invoke-Add    -Root $projectRoot -SourceRootRequested $Source -NewTool $Tool }
        'remove' { Invoke-Remove -Root $projectRoot -ScopeTool $Tool }
        'doctor' { Invoke-Doctor -Root $projectRoot }
        'eject'  { Invoke-Eject  -Root $projectRoot }
        'packs'  { Invoke-Packs  -Root $projectRoot -SourceRootRequested $Source -Action $Tool -RequestedPacks $Packs }
        default  { throw "Unknown command: $Command" }
    }
}
catch {
    Write-Err $_.Exception.Message
    if ($_.ScriptStackTrace) { Write-Host $_.ScriptStackTrace -ForegroundColor DarkGray }
    exit 1
}
