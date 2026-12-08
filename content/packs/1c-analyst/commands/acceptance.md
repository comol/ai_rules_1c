---
description: Build a manual functional acceptance checklist for a 1C change with roles, source data, steps and boundary cases.
argumentHint: "<case-id or path to the TZ>"
---

# /acceptance

Load skill `1c-analyst-acceptance` and prepare a manual functional acceptance checklist from the template `templates/acceptance-1c.md` in that skill's directory.

## Steps

1. Read `specs/<case>/tz.md` (or the specification given) and reconcile the visible captions of forms, buttons and roles with the 1C configuration.
2. Prepare the manual checklist in Russian: context, roles and preconditions, the table «№ / Сценарий / Шаг и действие / Ожидаемый результат / Отметка» (main path, boundary cases, refusals and rights), known limitations and a memo on the data to collect on a mismatch.
3. Use manual functional acceptance only — no automated test scenarios or test frameworks.
4. Save the result to `specs/<case>/acceptance.md` and in the reply (in Russian) show a short summary of the number of checks (main, boundary, rights/refusals).
