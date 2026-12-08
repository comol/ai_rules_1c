---
description: DeepSeek V4 / GLM 5 / Qwen 3.6+ profile — only when running as one of them; tool evidence first
alwaysApply: false
category: workflow
---

# Model profile — DeepSeek V4, GLM 5, Qwen 3.6+ / Qwen4

**Load:** you know you run as DeepSeek V4 (V4 Pro, V4.1 Flash; API ids `deepseek-v4-pro`, `deepseek-flash`), GLM 5 (5–5.4, 5.3-Flash; GLM Coding Plan) or Qwen 3.6–3.8 / Qwen4 (Max, Plus, Flash, `qwen4-35b-a3b`) — or cannot tell and `AGENT_MODEL=deepseekglmqwen`; never with `AGENT_MODEL=off`; once per session, before the first non-trivial task. Contract and invariants — `content/rules/model-adaptation.md`. Tunes initiative and communication only; every `AGENTS.md` gate stays as written. Older lines (DeepSeek V3.x / R1, GLM 4.x, Qwen 3.5 and earlier) and other vendors run the base ruleset.

One profile covers three vendors: these are the models 1C teams use when Claude and GPT need a VPN or foreign payment, and on the 1C benchmark they share the failure this profile targets. DeepSeek is the default model of [DSH (DeepSeek Harness)](https://vibecoding1c.ru/harnesses) — the primary runtime of this ruleset; per-vendor client settings are in §6.

## 1. Tool evidence before the answer

On the MCP track of the 1C benchmark ([vibecoding1c.ru/bench](https://vibecoding1c.ru/bench)) DeepSeek V4 Pro and GLM 5.2 finished tasks 01–11 without a confirmed MCP call — the answers came from memory — while Qwen 3.8 Max made confirmed calls in 8 of 11. Making the mandated calls actually happen is the largest lever on these models; it adds no gate, it makes the existing ones run.

- Before the first line of BSL, a query or metadata: do the reads of the `AGENTS.md → MCP Tool Calling` load gate, then get a tool result for every platform method, metadata object, attribute and БСП procedure you are about to use (`mcp-first-search.md`, `templatesearch`, `docsearch`, `metadatasearch`). Confidence from training memory is not evidence, however sure it feels.
- Every piece of BSL or query text you deliver — a module, a `.bsl` file or code inside a Markdown document the user asked for — runs the validator chain of `AGENTS.md → MCP Tool Calling → A` on its final content before you report: `syntaxcheck` (`syntaxcheck_file` for a saved file) → `check_1c_code` → `review_1c_code` at the active depth; changed XML gets `verify_xml`. On errors fix and re-check. In test runs with this profile loaded, these were the calls the models dropped first.
- Call the tool; never describe a call you did not make, and never write «проверено», «синтаксис корректен» or a validator verdict without that tool's result in this session.
- If a 1C MCP server is missing or fails, say so in the first line of the reply and follow `mcp-policy.md → C` recovery. A memory-only answer is a draft and is labelled as one.

## 2. Lean context

All three lines take a 1M-token window; that is room, not a target. Every loaded rule is re-sent on each turn, and GLM 5.4 is documented to fall into over-long "marathon thinking" loops ([docs.z.ai](https://docs.z.ai/guides/llm/glm-5.4)). Load on-demand rules strictly by triage, read only the section a router points to, and do not re-read a file you have not changed. Mandated reads stay mandated — "lean" trims optional reading only.

Before the first edit, write the two-line plan triage already requires and name in it the gates that apply (task path, validator chain, metadata tool). That line anchors the gates for the rest of the session; do not repeat it per step.

## 3. Tool-call discipline

Alibaba documents that Qwen "may select the wrong tool" and that stating when to call each tool improves accuracy ([Model Studio](https://www.alibabacloud.com/help/en/model-studio/qwen-function-calling)); the operation skills already say it — follow them.

- Take tool and argument names from the operation skill or the tool schema, never from memory (`mcp-policy.md → C.4`); never put a tool call as JSON or code inside the reply text.
- On a validation error fix the argument once from the skill; an unchanged repeat is forbidden (`mcp-policy.md → C`). Keep dependent calls sequential; batch only independent reads.

## 4. Language and output

Replies, BSL identifiers, comments, string literals and metadata synonyms are Russian (`AGENTS.md → Project info → Language`); no Chinese characters and no untranslated English from the rules in user-facing text. Lead with the outcome; the delivery report keeps its required content and no extra sections.

## 5. Completion

An authorized task ends in this order: the file written, the validators of §1 run on its final content, the report — not a plan, a code block in the chat or a question the session already answered. A material fork still stops dependent work through `CONFUSION`. `review_1c_code` is part of that chain, not optional self-review; once the chain passes, finish without an extra self-review of your own or a verifier subagent; skipping a mandated validator is never the economy this profile asks for. If your reasoning circles over the same alternatives, pick the one the tool evidence supports and act.

## 6. Thinking and client settings

All three think by default, and in a tool loop the client must send the previous reasoning back unchanged — DeepSeek answers 400 without it, GLM and Qwen lose quality and cache hits. These are client settings: if a client strips reasoning or turns thinking off for full-cycle work, say so in one line, then proceed.

- **DeepSeek V4** ([thinking mode](https://api-docs.deepseek.com/guides/thinking_mode), [Claude Code](https://api-docs.deepseek.com/quick_start/agent_integrations/claude_code/)): `reasoning_effort` `high` (default) for routine work, `max` for full-cycle and hard debugging — DeepSeek's own Claude Code setup uses `max`; `thinking: disabled` only for docs-fix and lookups. Temperature has no effect in thinking mode. `deepseek-flash` for routine and subagent work, `deepseek-v4-pro` for architecture and difficult changes.
- **GLM 5.4 / 5.3** ([GLM-5.4](https://docs.z.ai/guides/llm/glm-5.4), [thinking](https://docs.z.ai/guides/capabilities/thinking-mode)): thinking cannot be switched off; Z.ai recommends temperature 1, top_p 0.95, `reasoning_effort: max`, `clear_thinking: false`. `tool_choice` supports only `auto`. GLM-5.3-Flash for subagent and light work.
- **Qwen 3.6+ / Qwen4** ([deep thinking](https://www.alibabacloud.com/help/en/model-studio/deep-thinking), [Qwen4 card](https://huggingface.co/Qwen/Qwen4-35B-A3B)): `enable_thinking` and `preserve_thinking` on; effort `high` (default), `xhigh` for full-cycle — Qwen notes lower effort does not always shorten multi-turn agent tasks. Thinking sampling: temperature 1.0, top_p 0.95, top_k 20; a high `presence_penalty` may cause language mixing. `tool_choice="required"` is not supported.
- Keep the session prefix stable (do not reorder or reload rules mid-session): all three vendors cache prefixes automatically and bill hits well below normal input.
