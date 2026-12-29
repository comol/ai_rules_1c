#Requires -Version 5.1
<#
.SYNOPSIS
    Verifies proof-of-result requirements (observed effect, final-state basis,
    and verification boundaries) on both quick-fix and full-cycle delivery rules,
    checking positive examples, false "ready" claims without observed result,
    and zero growth of mandatory AGENTS.md context.
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$RepoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$Utf8 = New-Object Text.UTF8Encoding $false

function Assert-True($Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

function Assert-ProofContract([string]$Text, [string]$Label) {
    $tokReady = [regex]::Unescape('\u0433\u043e\u0442\u043e\u0432\u043e')
    $tokFixed = [regex]::Unescape('\u0438\u0441\u043f\u0440\u0430\u0432\u043b\u0435\u043d\u043e')
    Assert-True ($Text.Contains($tokReady) -and $Text.Contains($tokFixed)) "$Label missing explicit rejection of bare prose ready/fixed claims"
    Assert-True ($Text -match '(?i)never\s+(?:prove|bare)') "$Label missing negation rejecting prose-only claims"
    Assert-True ($Text -match '(?i)observed\s+effect') "$Label missing observed effect requirement"
    Assert-True ($Text -match '(?i)expected\s+vs\s+actual\s*/\s*before\s+vs\s+after') "$Label missing before/after or expected-vs-actual requirement"
    Assert-True ($Text -match '(?i)\*\*basis\*\*') "$Label missing basis requirement"
    Assert-True ($Text -match '(?i)final\s+(?:saved|artifact)\s+state') "$Label missing final-state binding"
    Assert-True ($Text -match '(?i)\*{0,2}what\s+was\s+\*{0,2}not\*{0,2}\s+checked\*{0,2}') "$Label missing verification boundaries (what was not checked)"
}

function Evaluate-DeliveryReport([string]$Report, [string]$PolicyText, [string]$DeliveryText) {
    # Evaluates a sample delivery against the rule requirements (observed effect, basis, boundaries).
    Assert-ProofContract $PolicyText 'verification-policy Quick-fix gate'
    Assert-ProofContract $DeliveryText 'verification-delivery Delivery summary'
    $hasEffect = ($Report -match '(?i)(before|expected|до|ожидалось).*?(after|actual|после|получено)') -or
                 ($Report -match '(?i)runtime\s+behaviour\s+unverified|на\s+базе\s+не\s+проверено')
    $hasBasis  = ($Report -match '(?i)(syntaxcheck_file|check_1c_code|vcexecute|CheckModules|command|коммит|commit|SHA|exit\s+0|clean)')
    $hasBounds = ($Report -match '(?i)(not\s+checked|не\s+проверял|unverified|границ|без\s+проверки)')
    return ($hasEffect -and $hasBasis -and $hasBounds)
}

$policyPath   = Join-Path $RepoRoot 'content/rules/verification-policy.md'
$deliveryPath = Join-Path $RepoRoot 'content/rules/verification-delivery.md'
$agentsPath   = Join-Path $RepoRoot 'AGENTS.md'

$policyText   = [IO.File]::ReadAllText($policyPath, $Utf8)
$deliveryText = [IO.File]::ReadAllText($deliveryPath, $Utf8)
$agentsLf     = [IO.File]::ReadAllText($agentsPath, $Utf8) -replace "`r`n", "`n"
$agentsBytes  = $Utf8.GetByteCount($agentsLf)

# Extract Quick-fix gate section and Delivery summary section specifically
$qfIdx = $policyText.IndexOf('## Quick-fix gate')
Assert-True ($qfIdx -ge 0) 'Quick-fix gate section not found'
$qfSection = $policyText.Substring($qfIdx)

$dsIdx = $deliveryText.IndexOf('## Delivery summary')
Assert-True ($dsIdx -ge 0) 'Delivery summary section not found'
$dsSection = $deliveryText.Substring($dsIdx)

Assert-ProofContract $qfSection 'Quick-fix gate'
Assert-ProofContract $dsSection 'Delivery summary'
Write-Host 'OK  both Quick-fix gate and Delivery summary enforce observed effect, basis, and boundaries'

# Positive example: observed before/after, concrete final-state basis, explicit boundary
$positiveReport = @"
Changed: fixed discount sign in CommonModules/РасчетСкидок/Ext/Module.bsl.
Observed effect: before 200 RUB - 10% returned 220 RUB; after fix returns 180 RUB (expected 180 RUB).
Basis: syntaxcheck_file clean, check_1c_code clean, vcexecutecode on final saved state (commit abc1234, clean).
Not checked: interactive UI form and RLS for non-admin roles.
"@
Assert-True (Evaluate-DeliveryReport $positiveReport $qfSection $dsSection) 'Positive delivery example should pass'

# Negative example 1: false "ready" without observed result, basis or boundaries
$falseReadyBare = 'Готово, всё исправлено.'
Assert-True (-not (Evaluate-DeliveryReport $falseReadyBare $qfSection $dsSection)) 'Bare false-ready claim must fail'

# Negative example 2: static syntax pass claiming done without observed effect or unchecked boundaries
$falseReadyStaticOnly = 'Исправлено. syntaxcheck_file clean.'
Assert-True (-not (Evaluate-DeliveryReport $falseReadyStaticOnly $qfSection $dsSection)) 'Static-only claim without observed effect/boundaries must fail'
Write-Host 'OK  positive example accepted; false-ready and static-only claims rejected'

# In-memory mutation guards on both rules
foreach ($pair in @(
    @{ Name = 'Quick-fix gate'; Text = $qfSection },
    @{ Name = 'Delivery summary'; Text = $dsSection }
)) {
    foreach ($mut in @(
        @{ Desc = 'drop observed effect'; Val = ($pair.Text -replace '(?i)observed\s+effect', 'summary') },
        @{ Desc = 'drop basis';           Val = ($pair.Text -replace '(?i)\*\*basis\*\*', '**note**') },
        @{ Desc = 'drop boundaries';      Val = ($pair.Text -replace '(?i)\*{0,2}what\s+was\s+\*{0,2}not\*{0,2}\s+checked\*{0,2}', 'extra notes') },
        @{ Desc = 'drop prose rejection'; Val = ($pair.Text -replace '(?i)never\s+(?:prove|bare)', 'may show') }
    )) {
        $caught = $false
        try { Assert-ProofContract $mut.Val "$($pair.Name): $($mut.Desc)" } catch { $caught = $true }
        Assert-True $caught "Mutation not caught on $($pair.Name): $($mut.Desc)"
    }
}
Write-Host 'OK  8/8 in-memory rule mutations caught'

# Always-on mandatory AGENTS.md budget must not grow (baseline 10851 bytes, ceiling 11264)
Assert-True ($agentsBytes -le 10851) "AGENTS.md grew to $agentsBytes bytes (expected <= 10851)"
Write-Host "OK  AGENTS.md unchanged at $agentsBytes bytes (ceiling 11264)"
