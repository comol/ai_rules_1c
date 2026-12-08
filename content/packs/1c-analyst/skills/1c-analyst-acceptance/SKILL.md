---
name: 1c-analyst-acceptance
description: "Builds a manual functional acceptance checklist for a 1C change: roles, source data, steps, boundary cases and limitations. Use when a change needs manual acceptance against the agreed TZ."
license: MIT
---

# 1c-analyst-acceptance — manual functional acceptance checklist for 1C

Produces a structured document for manual acceptance of a change by an analyst, a tester or a key user. Focuses on the visible behaviour of the system and on matching it against the agreed TZ. Write the checklist and the replies in Russian.

Split with the core command: `/analyst-doc` is the functional handoff after a delivered change; `/acceptance` and this skill produce the manual functional acceptance checklist.

## Scope limit

- The skill is **only for manual functional acceptance**.
- No automated test scenarios or test frameworks: automated, scripted-behaviour and unit testing of the 1C configuration is not applied, not mentioned as a tool and not generated.

## Workflow

1. Read the agreed TZ (`specs/<case>/tz.md`), the process description (`specs/<case>/process.md`) and, if a change has been delivered, the list of actual changes and limitations.
2. Reconcile the names of screens, forms, reports, buttons and access roles with the 1C metadata (via `GraphMetadataSearch` or the local XML/EDT tree).
3. Build the checklist from the template `templates/acceptance-1c.md` in this skill's directory, in Russian, in the terms the user sees on screen. Section and column names follow the template; where this skill names them differently, the template wins. It covers:
   - **Context and scope of acceptance:** which business task is solved, which screens/forms/reports are affected, what is outside the check, which deviations from the TZ exist (if known).
   - **Preconditions:** test infobase, required user roles (including the check of rights and access restrictions), source data and settings.
   - **Acceptance scenario table:** columns `№`, `Сценарий / роль`, `Шаг и действие пользователя`, `Ожидаемый результат`, `Отметка` (an empty column for manual marking `[ ] ОК / [ ] Ошибка`).
   - **Mandatory scenario coverage:**
     1. The main successful path (happy path) from entry to the final report/print form.
     2. Boundary cases (empty values, zero amounts, re-posting, cancelling posting, changing the period).
     3. Negative scenarios and refusals (insufficient access rights, a block by a business rule, invalid input — check that the user gets a clear message).
   - **Known limitations** and a separate list of **data to collect on a mismatch** (user and role, infobase, document number and date, report variant, filters set and period, error message text, screenshot).
4. Keep already performed preliminary checks (for example, the check of the metadata composition) separate from the steps the acceptor must go through manually.
5. Save the document to `specs/<case>/acceptance.md` (or the path the user names).
