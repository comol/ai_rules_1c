---
description: Two-pass review of BSL changes and data composition schema dataset queries.
alwaysApply: false
category: development
---

# Reviewing BSL and СКД dataset queries

When requirements are supplied, identify the expected outcome and any prohibited side effects before reading the diff. Do not infer requirements from the implementation. Use two passes on the same source revision.

## Select standards by change

Select only the affected topics from `coding-standards.md`. Fetch each required standard once per revision following `help-corpus-retrieval.md`. For each topic keep a short review card with the source and section or card ID, the trigger, the check and the evidence that would disprove the finding.

| Trigger | Source | Check against the change |
|---|---|---|
| BSL naming or forbidden construct | `standards(name="dev-standards-code-style")` §2 | Locate the identifier or construct and check the applicable exception. |
| Public method documentation | `standards(name="dev-standards-code-style")` §5 | Compare documented inputs and results with caller expectations. |
| Transaction boundary or lock | `standards(name="locks-and-transactions")` | Trace ownership through the caller and the failure path. |
| Query text in either artifact | `query-design.md` | Check changed sources, fields and parameter bindings. |
| СКД data path, parameter, variant or dataset query | `standards(name="dcs-design")` | Trace the field to a consuming variant using the checklist below. |

Follow the index for other topics. For a mixed change use the union of relevant cards. Ignore unrelated code in the same report. Reuse retrieved sections across both passes. For a candidate defect the parent reuses the relevant `review-defect-catalog` card or looks it up by topic on 1C-docs-mcp (`standards(query=...)`). Check the Legitimate Form in the critic pass. Retrieve the named standard if the hit lacks context. Never infer a rule from a heading. Keep unavailable checks unverified.

## Review passes

1. **Auditor.** For each candidate, record the changed line or dataset field, the triggering input or report setting, and the observable consequence to check. In a BSL module, follow the affected caller and error path. In a report, inspect the dataset together with the affected settings variant.
2. **Critic.** Try to disprove each candidate against the surrounding code or schema. Look for a guard at the caller, a field mapping, an enforced parameter or an earlier aggregation. Keep findings with a demonstrated consequence, drop those contradicted by evidence, and put unresolved material risks in open questions with the specific check needed. Apply the existing severity and confidence policy. These passes share one validator budget.

## СКД query checklist

- Inspect the saved query text of **each affected query dataset**, including nested datasets. Decode XML escaping or read CDATA as text. Keep СКД directives and parameter references intact. Check syntax, aliases, fields and bindings in context. Locate an issue by schema, dataset and query fragment. Mark an unreadable or incomplete query unverified even if the XML or a sibling dataset passed.
- Separate the dataset source from the effective query for the variant. Follow `verification-gates.md` Gate 3a for changed queries. If a plain query parser cannot interpret a СКД construct, check it in the schema context or leave that portion unverified. Neither rejection by that parser nor success after stripping directives settles the original. Record which text and settings were actually checked.
- Trace changed query aliases through dataset fields and data paths to selections, filters, grouping and resource expressions in the affected variant. Account for calculated fields and explicit mappings.
- Check parameters and optional query fragments with the relevant filter enabled and cleared. Identify which rows should survive each setting, including unmatched rows of an outer join.
- Check the row grain on each side of a join. Follow a single source row with two matching detail rows through grouping and totals to see whether a resource is counted twice.
- For a dereference through a composite reference, identify the possible types and which nested fields the variant actually uses. Verify an alleged slowdown against the effective query or a measurement before reporting it as observed.

For example, if a query column was renamed, follow the dataset field's source and public data path before flagging a broken saved selection. Record the variant and failing field when the chain breaks.

Source attribution and license: `content/skills/1c-platform-help/NOTICE.md`.
