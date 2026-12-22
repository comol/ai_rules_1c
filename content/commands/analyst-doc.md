---
description: Prepare a functional handoff for an analyst from a completed change and its acceptance criteria.
userOnly: true
argumentHint: "[task or change]"
---

# /analyst-doc

Use for a handoff to functional acceptance. Read the agreed requirements, then compare them with the delivered change and available verification evidence. Cover the user-visible behavior that actually shipped or identify the revision under review.

Write the handoff in Russian with the captions the user sees. Use this order:

1. Explain the business problem and the change in the user's workflow.
2. Name the affected screens, the relevant scope boundaries and any differences from the agreed requirements. For a changed form, refer to the agreed mockup when available.
3. Give the role, starting data and settings. Provide a table with «Действие», «Ожидаемый результат» and a blank «Отметка» column. Start with the normal path, then cover the relevant boundary or refusal.
4. Name known limitations and the information to collect if the result differs (for example, the report variant, filters and period).

Use the task's requested destination. When a file is requested without a filename, keep `analyst-doc.md` beside the change specification. Record completed checks separately from steps the recipient still needs to run.

Source attribution and license: `content/skills/1c-platform-help/NOTICE.md`.
