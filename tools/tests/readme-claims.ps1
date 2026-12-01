#Requires -Version 5.1
<# Offline regressions for the README claim bindings in validate-rules.ps1. #>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$validator = Join-Path $repoRoot 'tools/validate-rules.ps1'
$tokens = $null
$parseErrors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($validator, [ref]$tokens, [ref]$parseErrors)
if ($parseErrors.Count) { throw ($parseErrors | Out-String) }
foreach ($name in @('Add-Problem', 'Test-ReadmeClaims')) {
    $fn = $ast.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name }, $true)
    if (-not $fn) { throw "Missing function: $name" }
    . ([scriptblock]::Create($fn.Extent.Text))
}

$fixtureRoot = Join-Path ([IO.Path]::GetTempPath()) ('readme-claims-tests-' + [guid]::NewGuid().ToString('N'))
$utf8 = New-Object System.Text.UTF8Encoding($false)
$script:Root = $fixtureRoot
$script:Errors = New-Object System.Collections.ArrayList
$script:Warnings = New-Object System.Collections.ArrayList

function Write-Fixture([string]$Relative, [string]$Text) {
    $path = Join-Path $fixtureRoot $Relative
    $parent = Split-Path -Parent $path
    [void](New-Item -ItemType Directory -Path $parent -Force)
    [System.IO.File]::WriteAllText($path, $Text, $utf8)
}
function Reset-Result { [void]$script:Errors.Clear() }
function Assert-Errors([int]$Expected, [string]$Contains, [string]$Case) {
    if ($script:Errors.Count -ne $Expected) { throw ($Case + ': expected ' + $Expected + ' errors, got ' + ($script:Errors -join ' | ')) }
    if ($Expected -gt 0 -and ($script:Errors -join "`n") -notmatch [regex]::Escape($Contains)) {
        throw ($Case + ': missing error text ' + $Contains + '; got ' + ($script:Errors -join ' | '))
    }
}

$validReadme = @'
Supported **2 adapters**: <!-- claim:adapter-list -->
- **Alpha** (`alpha`)
- **Beta** (`beta`)

```
|   +-- agents/    # 2 specialized subagents
```
<!-- claim:subagent-count -->
'@

try {
    Write-Fixture 'adapters/alpha.yaml' 'name: alpha'
    Write-Fixture 'adapters/beta.yaml' 'name: beta'
    Write-Fixture 'content/agents/alpha.md' 'alpha'
    Write-Fixture 'content/agents/beta.md' 'beta'
    Write-Fixture 'README.md' $validReadme

    Test-ReadmeClaims
    Assert-Errors 0 '' 'valid claims'

    Write-Fixture 'README.md' $validReadme.Replace('Supported **2 adapters**:', 'Supported **3 adapters**:')
    Reset-Result
    Test-ReadmeClaims
    Assert-Errors 1 'adapter count drift' 'stale adapter count'

    Write-Fixture 'README.md' $validReadme.Replace("- **Beta** (``beta``)", '')
    Reset-Result
    Test-ReadmeClaims
    Assert-Errors 1 'adapter list drift' 'missing adapter list item'

    Write-Fixture 'README.md' $validReadme.Replace('# 2 specialized subagents', '# 3 specialized subagents')
    Reset-Result
    Test-ReadmeClaims
    Assert-Errors 1 'subagent count drift' 'stale subagent count'

    Write-Fixture 'README.md' $validReadme.Replace('<!-- claim:subagent-count -->', '')
    Reset-Result
    Test-ReadmeClaims
    Assert-Errors 1 'subagent-count' 'missing claim marker'

    Write-Fixture 'README.md' ($validReadme + "`n<!-- claim:unknown -->")
    Reset-Result
    Test-ReadmeClaims
    Assert-Errors 1 'no mechanical binding' 'unknown claim marker'

    Write-Host 'OK: README counts, adapter list, required markers and unknown claims.'
}
finally {
    $resolved = [IO.Path]::GetFullPath($fixtureRoot)
    $tempPrefix = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
    if ($resolved.StartsWith($tempPrefix, [StringComparison]::OrdinalIgnoreCase) -and
        (Split-Path $resolved -Leaf) -match '^readme-claims-tests-[a-f0-9]{32}$') {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
    else { throw "Unsafe fixture cleanup refused: $resolved" }
}
