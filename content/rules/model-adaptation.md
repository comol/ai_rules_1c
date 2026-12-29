---
description: Profile selection and limits for /rulesmodel, mismatches and profile edits
alwaysApply: false
category: workflow
---

# Active model adaptation

Load for `/rulesmodel`, a profile edit, mismatch or conflict. Ordinary tasks need only the selected profile.

## 1. What this layer is

Profiles tune initiative and communication for a specific model. Verification, tools and delivery requirements are shared.

Sources of the deltas: the Anthropic prompting best-practices set (`platform.claude.com/docs/en/build-with-claude/prompt-engineering/…`, including the per-model pages for Opus 5.6 / Sonnet 5.6 / Opus 5.0 / Sonnet 5 / Fable 5 / Fable 5.2, [Claude Opus 5.6 overview](https://platform.claude.com/docs/en/models/opus-5-6/overview), [Claude Sonnet 5.6 overview](https://platform.claude.com/docs/en/models/sonnet-5-6/overview), and [Effort](https://platform.claude.com/docs/en/build-with-claude/effort)), the Anthropic context-engineering guide for the Claude 5 generation (`claude.com/blog/the-new-rules-of-context-engineering-for-claude-5-generation-models`, July 2026 — lean context, judgement over hard style constraints, described interfaces over worked examples, progressive disclosure, code-form references), the OpenAI prompting guides for [GPT-6.3 Astra](https://developers.openai.com/api/docs/guides/latest-model?model=gpt-6.3-astra#prompting-best-practices) and [GPT-6.2](https://developers.openai.com/api/docs/guides/latest-model?model=gpt-6.2-astra#prompting-best-practices), [Rethinking skills and prompts for GPT-6 Astra](https://developers.openai.com/blog/rethinking-skills-and-prompts-for-gpt-6-astra), and for the shared DeepSeek / GLM / Qwen profile the vendor API guides (`api-docs.deepseek.com`, `docs.z.ai`, `alibabacloud.com/help/en/model-studio`) plus the per-model results of the 1C benchmark (`vibecoding1c.ru/bench`). Only the **model-specific** parts of those guides are allowed into profiles; everything a guide states for all models belongs to §5 below and is always in force.

## 2. Selecting the profile

The profile follows **the model you know you are running**. `AGENT_MODEL` in `.dev.env` is the fallback for an agent that cannot tell, and the project's off switch.

| Model you run | Slug | Profile file |
|---|---|---|
| Claude Opus 5.6 / Sonnet 5.6 (`claude-opus-5-6`, `claude-sonnet-5-6`) | `opus56` | `content/rules/model-opus56.md` |
| Claude Opus 5 (5.0) | `opus5` | `content/rules/model-opus5.md` |
| Claude Sonnet 5 (5.0) | `sonnet5` | `content/rules/model-sonnet5.md` |
| Claude Fable 5, 5.1, 5.2 (and Claude Mythos of the same versions) | `fable5` | `content/rules/model-fable5.md` |
| GPT-5.6 | `gpt56` | `content/rules/model-gpt56.md` |
| GPT-6.3 Astra (`gpt-6.3-astra`) | `gpt63` | `content/rules/model-gpt63.md` |
| GPT-6 (6.0), GPT-6.1, GPT-6.2 (Astra, Sol, Terra, Luna) | `gpt6` | `content/rules/model-gpt6.md` |
| DeepSeek V4 (V4, V4 Pro, V4.1 Flash), GLM 5 (5.1–5.4), Qwen 3.6–3.8 and Qwen4 — one shared profile | `deepseekglmqwen` | `content/rules/model-deepseekglmqwen.md` |
| any other model (including Claude Opus 5.5, Sonnet 5.5 and unlisted minors) | — | *no profile — the base ruleset applies as written* |

1. `AGENT_MODEL=off` disables the layer for every agent, including subagents.
2. If you know your model, use its row. If a configured profile does not apply, report the mismatch and suggest `/rulesmodel` without rewriting `.dev.env`. This includes a known unsupported model with a configured profile: use base rules and flag the mismatch.
3. Only a parent unable to identify its model uses the configured profile. Empty, missing or unrecognised values give that parent the base rules. Subagents rely on their own identity (`content/rules/subagent-core.md`). `SUBAGENT_MODEL_*` controls placement independently.
4. Read at most one profile before the first non-trivial task. Never ask at task time or borrow a neighbouring profile. Re-evaluate after an explicit configuration or model change. Stop applying the old profile before switching.

## 3. Accepted spellings (normalisation)

Match the full model and minor version for every vendor, including the tier where specified. For manual values and `/rulesmodel` use `content/commands/rulesmodel.md → Accepted spellings`. Store the dot-free slug. Unsupported or ambiguous input (including unlisted Claude minors such as Opus 5.5) has no match.

## 4. Precedence — what a profile may and may not change

A profile tunes **how much the agent does on its own initiative** and **how it communicates**. It never lowers the floor.

**A profile MAY:**

- shape response length, narration cadence, and the wording (not the presence) of the delivery report of `AGENTS.md → Development Procedure → 5`;
- shape how much upfront exploration and planning is proportionate before acting;
- shape the context the agent authors for others — subagent briefs, memory notes, handoffs, OpenSpec artefacts, `/evolve` entries: their structure, described interfaces vs. worked examples, the form of references;
- tune delegation eagerness within the bounds of `content/rules/subagents.md` (and `orchestrator-economy.md` when the mode is on);
- forbid **self-invented extra** verification — additional self-review passes, a verifier subagent, or repeated re-reading of your own diff that no rule asked for;
- recommend client-side settings (effort / reasoning effort, verbosity, thinking on/off) and give a prompt-level equivalent for clients where those settings are not exposed to you;
- recommend a level of an existing presentation switch (e.g. the `caveman` skill's level) with a one-line reason;
- emphasise a mechanism the base rules already own (project memory, `recall` / `remember`, handoff) when the model is documented to benefit from it.

**A profile MUST NOT** touch any of these, and any reading of a profile that seems to do so is a misreading:

- the hard gates **and the reads they mandate** — the load gate of `AGENTS.md → MCP Tool Calling` (`mcp-policy.md`, the router, the operation skill), `coding-standards.md` and `project-memory.md` before 1C work, `1c-metadata-manage` for metadata mutations and infobase-operation tooling (`AGENTS.md → Skills and Subagents`), MCP-first search (`content/rules/mcp-first-search.md`), the platform-capability check and `templatesearch` / `recall` obligations (`AGENTS.md → MCP Tool Calling → A`), and the memory gates (`AGENTS.md → Project memory`). "Lean context" in a profile trims optional reading, never a mandated one;
- the validator chain and its budget (`syntaxcheck_file → check_1c_code → review_1c_code`, `mcp-policy.md → B.1`) or the gates in `content/rules/verification-gates.md`. **Mandated validator calls are tool evidence, not self-verification** — a profile that damps "over-verification" damps only the extra passes the agent invents for itself;
- triage (`content/rules/verification-policy.md`), the `CONFUSION` obligation on material forks, the completeness / no-placeholders principle, the source-language policy, or the conditional evidence one-liners of `content/rules/verification-delivery.md`;
- the requirement to confirm destructive or hard-to-reverse actions.

**Precedence on conflict:** `USER-RULES.md` and `memory.md` → `LLM-RULES.md` → the active model profile → `AGENTS.md` and the other on-demand rules, for the behaviours the profile explicitly covers. Everything in the MUST NOT list is outside what a profile can cover, so it wins regardless of the order. If a profile and a base rule genuinely collide on a behaviour that is not in the MUST NOT list, follow the profile and note it in one line; if the collision touches the MUST NOT list, follow the base rule and report the profile text as a defect worth fixing upstream.

## 5. Model-agnostic prompting baseline (always in force)

These are the parts of both vendor guides that apply to **every** model. They are not repeated in profiles, are never overridden by a profile, and are already implemented by the base ruleset — the pointers show where:

- **Be explicit and specific; sequence steps when order matters.** State the desired output and its constraints (`AGENTS.md → Development Procedure → 1`, `4`).
- **Give the reason with the instruction.** A rule that carries its "why" is followed more accurately — this is why rules in this set state the consequence of violation, and why task briefs to subagents must carry intent, not only steps (`content/rules/subagents.md → Bounded sidecar task templates`).
- **Structure mixed content with tags.** Wrap distinct kinds of content (instructions vs. input vs. examples) in named tags in long briefs. Worked examples are a **per-model** lever, not part of this baseline: the latest guides of both vendors report that examples narrow the newest models' exploration and cost tokens, so each profile decides their place; an example remains the right tool to pin an exact output format.
- **Long context: data first, question last.** Put long inputs (module listings, XML dumps, logs) above the instruction, and ground answers in quoted fragments of what you read.
- **Say what to do, not what not to do.** Positive examples of the wanted shape beat prohibitions.
- **Parallel independent tool calls; never guess parameters.** Batch independent MCP / file calls, keep dependent calls sequential, and never invent an argument name or value (`mcp-policy.md → C.1`, `C.4`).
- **Investigate before answering.** Never speculate about code you have not opened; read the file the user named (`mcp-policy.md → A.3`, `content/rules/mcp-first-search.md`).
- **Define success criteria and verify against them.** Turn imperative tasks into verifiable goals (`AGENTS.md → Development Procedure → 4`).
- **Keep instructions non-contradictory.** Conflicting instructions degrade every model; resolve a conflict explicitly (`CONFUSION`, or the precedence chain above) instead of averaging the two readings.
- **User task vs on-demand skill process.** The user's current-task instruction outranks an on-demand skill's process guidance, except hard gates and the MUST NOT list. A skill must not turn an already authorized task into an approval loop.
- **Author skills with precise triggers and progressive disclosure.** When asked to create or maintain a skill, keep its description short and specific to the workflow that requires it. A multi-workflow root should route to supporting docs and scripts by task; avoid broad keyword triggers, competing activation demands and unrelated required reading. Existing mandatory tool routes remain explicit.
- **Describe outcomes and decision boundaries.** In task prompts and workflow guidance, state the result, constraints, completion checks and where to stop. Prescribe exact steps when correctness, tool contracts or safety depend on their order. Keep shared instructions usable by different models; put model-specific changes to initiative in the matching profile. Apply this during authorized rules maintenance, not as permission for unsolicited rewrites.
