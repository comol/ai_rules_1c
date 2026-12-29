#Requires -Version 5.1
# Exercise the installer's own registry, resolver and picker without starting a client.
$ErrorActionPreference = 'Stop'
$repo = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$text = [IO.File]::ReadAllText((Join-Path $repo 'install.ps1'))
$start = $text.IndexOf('$script:AgentModelProfiles =')
$end = $text.IndexOf('function Resolve-AgentModelTier')
if ($start -lt 0 -or $end -le $start) { throw 'Missing parent model section' }
. ([scriptblock]::Create($text.Substring($start, $end - $start)))

function Write-Info { param($Message) }
function Write-Warn { param($Message) }
function Read-Required { param($Prompt, $DefaultValue) $script:answers.Dequeue() }

$cases = [ordered]@{
    'openai/gpt-6.3-astra-high-fast' = 'gpt63'
    'GPT 6.3 Astra' = 'gpt63'
    'gpt-6.3-astra-2026-12-12' = 'gpt63'
    'gpt-6.3-astra-2026.12.12' = 'gpt63'
    'openai/gpt-6.3-astra-2026.12.12#xhigh' = 'gpt63'
    'gpt-6.3' = 'gpt63'
    'openai/gpt63' = 'gpt63'
    'astra 6.3' = 'gpt63'
    'GPT-6.0' = 'gpt6'
    'openai/gpt-6.0-astra#xhigh' = 'gpt6'
    'astra 6.0' = 'gpt6'
    'gpt-6.0-luna' = 'gpt6'
    'gpt-60-astra' = ''
    'gpt-6.00-astra' = ''
    'gpt-6.0.1' = ''
    'gpt-6-astra' = 'gpt6'
    'astra6' = 'gpt6'
    'gpt-6.1-terra' = 'gpt6'
    'openai/gpt-6.2-sol' = 'gpt6'
    'gpt-6.2-astra#xhigh' = 'gpt6'
    'gpt-5.6-luna' = 'gpt56'
    'anthropic/claude-opus-5#xhigh' = 'opus5'
    'Claude Opus 5.0' = 'opus5'
    'claude-opus-5-6' = 'opus56'
    'anthropic/claude-opus-5-6-max' = 'opus56'
    'Claude Opus 5.6' = 'opus56'
    'claude-opus-5-6-20261221' = 'opus56'
    'global.anthropic.claude-opus-5-6' = 'opus56'
    'anthropic.claude-opus-5-6' = 'opus56'
    'eu.anthropic.claude-opus-5-6' = 'opus56'
    'claude-sonnet-5-6' = 'opus56'
    'anthropic/claude-sonnet-5-6' = 'opus56'
    'Claude Sonnet 5.6' = 'opus56'
    'sonnet 5.6' = 'opus56'
    'sonnet-5.6' = 'opus56'
    'claude-sonnet-5-6-20261221' = 'opus56'
    'claude-sonnet-5-6#high' = 'opus56'
    'global.anthropic.claude-sonnet-5-6' = 'opus56'
    'anthropic.claude-sonnet-5-6' = 'opus56'
    'us.anthropic.claude-sonnet-5-6' = 'opus56'
    'apac.anthropic.claude-sonnet-5-6' = 'opus56'
    ([regex]::Unescape('\u0441\u043e\u043d\u043d\u0435\u0442 5.6')) = 'opus56'
    ([regex]::Unescape('\u0441\u043e\u043d\u0435\u0442 5.6')) = 'opus56'
    ([regex]::Unescape('\u043a\u043b\u043e\u0434 \u0441\u043e\u043d\u043d\u0435\u0442 5.6')) = 'opus56'
    'claude-opus-5-20260701' = 'opus5'
    'claude-opus-5-5-high' = ''
    'claude-opus-5-7' = ''
    'opus-56' = ''
    'claude-sonnet-5' = 'sonnet5'
    'claude-sonnet-5-5' = ''
    'claude-sonnet-5-7' = ''
    'sonnet-56' = ''
    'sonnet56' = ''
    'other.anthropic.claude-sonnet-5-6' = ''
    'global.openai.gpt-6.3-astra' = ''
    'global.anthropic.gpt-6.3-astra' = ''
    'us.anthropic.qwen' = ''
    'global.anthropic.openai-gpt-6.3-astra' = ''
    'anthropic.gpt-6.3-astra' = ''
    'anthropic.qwen' = ''
    'eu.anthropic.glm-5' = ''
    'apac.anthropic.deepseek-v4' = ''
    'global.anthropic.opus-5-6' = ''
    'global.anthropic.claude-opus-5-5' = ''
    'global.anthropic.claude-sonnet-5-5' = ''
    'claude-mythos-5-2' = 'fable5'
    'fable' = ''
    'mythos' = ''
    'DeepSeek' = 'deepseekglmqwen'
    'deepseek/deepseek-v4-pro' = 'deepseekglmqwen'
    'DeepSeek V4.1 Flash' = 'deepseekglmqwen'
    'deepseek-v41-flash-1017-max' = 'deepseekglmqwen'
    'deepseek-flash' = 'deepseekglmqwen'
    'glm' = 'deepseekglmqwen'
    'zai-coding-plan/glm-5.3-flash' = 'deepseekglmqwen'
    'z-ai/glm-5.4' = 'deepseekglmqwen'
    'z-ai/glm-latest' = 'deepseekglmqwen'
    'qwen' = 'deepseekglmqwen'
    'qwen3.6-plus' = 'deepseekglmqwen'
    'qwen3.8-flash' = 'deepseekglmqwen'
    'alibaba/qwen4-max' = 'deepseekglmqwen'
    'qwen4-35b-a3b' = 'deepseekglmqwen'
    'OFF' = 'off'
    'astra' = ''
    'gpt-6.3-sol' = ''
    'gpt-6.30-astra' = ''
    'gpt-6.4-astra' = ''
    'gpt-6.4-astra-2026.12.12' = ''
    'gpt-6.3-astra-2026.12-12' = ''
    'gpt-7-astra' = ''
    'gpt-63-astra' = ''
    'openai/gpt-62-sol' = ''
    'gpt-56' = ''
    'astra 63' = ''
    'other-gpt-6.3-astra' = ''
    'deepseek-v3' = ''
    'deepseek-v5' = ''
    'other-deepseek-v4' = ''
    'deepseek-v4-pro-other' = ''
    'glm-4.6' = ''
    'glm-5.5' = ''
    'glm-6' = ''
    'other-glm-5' = ''
    'z-ai/glm-54' = ''
    'qwen3.5' = ''
    'qwen3.9-max' = ''
    'qwen-36-plus' = ''
    'other-qwen4' = ''
    'qwen4b' = ''
    'alibaba/qwen4-other' = ''
    'unknown' = ''
}
foreach ($key in $cases.Keys) {
    if ((Resolve-AgentModelSlug $key) -cne $cases[$key]) { throw "Unexpected profile for $key" }
}

$NonInteractive = $false
foreach ($choice in @('1','2','3','4','5','6','7','8','9','10')) {
    $script:answers = [Collections.Queue]::new([object[]]@($choice, 'gpt-6.3-astra'))
    $expected = @('opus5','sonnet5','fable5','gpt56','gpt6','deepseekglmqwen','','gpt63','gpt63','opus56')[[int]$choice - 1]
    if ((Read-AgentModelChoice) -cne $expected) { throw "Unexpected menu choice $choice" }
}
$script:answers = [Collections.Queue]::new([object[]]@('8', 'glm-6'))
if ((Read-AgentModelChoice) -cne '') { throw 'Unsupported menu input must leave the fallback empty' }
$NonInteractive = $true
if ((Read-AgentModelChoice) -cne '') { throw 'Silent default must be empty' }

foreach ($slug in $script:AgentModelProfiles.Keys) {
    if ((Resolve-AgentModelSlug $slug) -cne $slug) { throw "Invalid slug $slug" }
    $profile = [IO.File]::ReadAllText((Join-Path $repo "content/rules/model-$slug.md"))
    if ($profile -notmatch '(?m)^alwaysApply: false\r?$') { throw "Unexpected always-on profile $slug" }
}
Write-Host "OK: $($cases.Count) aliases, menu, silent default, $($script:AgentModelProfiles.Count) on-demand profiles"
