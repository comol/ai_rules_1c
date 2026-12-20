---
description: Two-pass review of BSL changes and data composition schema dataset queries.
alwaysApply: false
category: development
---

# Reviewing BSL and СКД dataset queries

When requirements are supplied, identify the expected outcome and any prohibited side effects before reading the diff. Do not infer requirements from the implementation. Use two passes on the same source revision.

1. **Auditor.** For each candidate, record the changed line or dataset field, the triggering input or report setting, and the observable consequence to check. In a BSL module, follow the affected caller and error path. In a report, inspect the dataset together with the affected settings variant.
2. **Critic.** Try to disprove each candidate against the surrounding code or schema. Look for a guard at the caller, a field mapping, an enforced parameter or an earlier aggregation. Keep findings with a demonstrated consequence, drop those contradicted by evidence, and put unresolved material risks in open questions with the specific check needed. Apply the existing severity and confidence policy. These passes share one validator budget.

## СКД query checklist

- Trace changed query aliases through dataset fields and data paths to selections, filters, grouping and resource expressions in the affected variant. Account for calculated fields and explicit mappings.
- Check parameters and optional query fragments with the relevant filter enabled and cleared. Identify which rows should survive each setting, including unmatched rows of an outer join.
- Check the row grain on each side of a join. Follow a single source row with two matching detail rows through grouping and totals to see whether a resource is counted twice.
- For a dereference through a composite reference, identify the possible types and which nested fields the variant actually uses. Verify an alleged slowdown against the effective query or a measurement before reporting it as observed.

For example, if a query column was renamed, follow the dataset field's source and public data path before flagging a broken saved selection. Record the variant and failing field when the chain breaks.

Source attribution and license: `content/skills/1c-platform-help/NOTICE.md`.
