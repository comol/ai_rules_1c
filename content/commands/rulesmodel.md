---
description: Show the active rules profile or set AGENT_MODEL in .dev.env. Does not switch the client model.
userOnly: true
argumentHint: "[opus56|opus5|sonnet5|fable5|gpt56|gpt6|gpt63|deepseekglmqwen|<model name>|auto|status|off|reset]"
---

# /rulesmodel — adapt the rules to the active model

Load `content/rules/model-adaptation.md` first. This command edits only `AGENT_MODEL`, the parent’s fallback and project-wide off switch. Leave the client model, context window, plan, effort and `SUBAGENT_MODEL_*` unchanged. For subagent tiers see `/economymode models`.

## Argument parsing

- Empty or `auto` — use your known model’s slug. If you know it has no profile, follow `reset`. If you cannot identify it, keep the existing setting and report the effective profile.
- `status` — report only.
- `off` / `none` / `generic` / `выключить` — disable all profiles.
- `reset` / `clear` / `сброс` — clear the value and resume selection by model identity.
- For other input use the table. On unsupported or ambiguous input keep the file unchanged and ask for a supported choice only in this explicit configuration flow. Never offer a neighbour as a match.

Match the entire name case-insensitively. Ignore provider prefixes (including Bedrock Claude IDs with `global.anthropic.` / regional `us.`/`eu.`/`apac.anthropic.` before `claude-`), separators and client decorations (`#xhigh`, `-high-fast`, `-thinking`, dated snapshots including `YYYYMMDD`). Keep the minor version and tier for every vendor. A bare `astra` / `астра`, `sol`, `terra`, `luna`, `fable`, `mythos` or number is ambiguous. GPT-6.3 alone denotes Astra; other 6.3 tiers, later GPT versions and unlisted Claude minors (such as Opus 5.5 or Sonnet 5.5) have no match. Bare DeepSeek, GLM and Qwen select the current shared line. Older generations remain unsupported.

### Accepted spellings

| Slug | Recognised as |
|---|---|
| `opus56` | `opus56`, `opus 5.6`, `opus-5.6`, `claude-opus-5-6`, `Claude Opus 5.6`, `anthropic/claude-opus-5-6`, `global.anthropic.claude-opus-5-6`, `клод опус 5.6`, `опус 5.6`, `sonnet 5.6`, `sonnet-5.6`, `claude-sonnet-5-6`, `Claude Sonnet 5.6`, `anthropic/claude-sonnet-5-6`, `global.anthropic.claude-sonnet-5-6`, `клод соннет 5.6`, `соннет 5.6`, `сонет 5.6` |
| `opus5` | `opus5`, `opus 5`, `opus-5`, `claude-opus-5`, `claude opus 5`, `Claude Opus 5.0`, `клод опус 5`, `опус 5` (5.0 only; not 5.5 or 5.6) |
| `sonnet5` | `sonnet5`, `sonnet 5`, `claude-sonnet-5`, `Claude Sonnet 5.0`, `сонет 5`, `соннет 5` (5.0 only; not 5.5 or 5.6) |
| `fable5` | `fable5`, `fable 5`, `claude-fable-5`, `Claude Fable 5`, `fable 5.1`, `claude-fable-5-1`, `fable 5.2`, `claude-fable-5-2`, `mythos5`, `claude-mythos-5`, `claude-mythos-5-1`, `claude-mythos-5-2`, `фейбл 5`, `фейбл 5.2`, `фабл 5`, `мифос 5` |
| `gpt56` | `gpt56`, `gpt5.6`, `gpt-5.6`, `GPT 5.6`, `openai gpt-5.6`, `gpt-5.6-sol`, `gpt-5.6-terra`, `gpt-5.6-luna`, `гпт 5.6`, `гпт-5.6` |
| `gpt63` | `gpt63`, `GPT-6.3 Astra`, `gpt-6.3-astra`, `openai/gpt-6.3-astra`, `гпт 6.3 астра`, `астра 6.3`, `gpt-6.3` |
| `gpt6` | GPT-6 (including 6.0), 6.1 and 6.2 with optional Astra, Sol, Terra or Luna, e.g. `gpt6`, `gpt-6-astra`, `astra6`, `gpt-6.1-terra`, `openai/gpt-6.2-sol`, `гпт 6.2`, `астра 6` |
| `deepseekglmqwen` | `deepseekglmqwen`, `deepseek`, `deepseek-v4`, `deepseek-v4-pro`, `deepseek-v4-flash`, `deepseek-v4.1-flash`, `deepseek-flash`, `deepseek/deepseek-v4-pro`, `glm`, `glm-5`, `glm-5.1`, `glm-5.2`, `glm-5.3`, `glm-5.4`, `zai-coding-plan/glm-5.4`, `z-ai/glm-latest`, `qwen`, `qwen3.6-plus`, `qwen3.7-max`, `qwen3.8-max`, `qwen3.8-flash`, `qwen4`, `qwen4-max`, `alibaba/qwen4-max`, `дипсик`, `дипсик v4`, `глм 5`, `квен`, `квен 4` |

## Setting the profile (`auto`, a slug, or a free-form name)

1. In `.dev.env` replace only the value of `AGENT_MODEL` or append the missing key. Persist the canonical slug. Without the file, avoid creating a partial configuration. Apply the choice for this session only and mention `install.ps1 init` for persistence.
2. Resolve the **effective** profile per `model-adaptation.md §2`. A requested slug for a teammate may differ from your known model. Load only the effective `content/rules/model-<slug>.md` if it changed. Unsupported known models keep the base rules.
3. Confirm in Russian which value was saved, which profile applies and why, its main effects and how to disable it. Mandatory checks remain. No reinstall or restart is needed.

## status

Report the stored value, active profile or base rules, selection reason and any mismatch. Mention behaviour and effort recommendations only if the active profile supplies them. Show subagent tiers separately for orientation. Do not edit anything.

## off

Write `AGENT_MODEL=off` and stop applying any profile immediately. Confirm in Russian. Use `/rulesmodel reset` to resume automatic selection.

## reset

Clear `AGENT_MODEL=` in place if present. Keep the key and its comment. Confirm which profile, if any, now applies. Neither `off` nor `reset` creates a partial `.dev.env`.

## Constraints (always)

The limits and common baseline in `model-adaptation.md §4` and `§5` apply to every selection.
