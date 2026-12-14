# Specs — source of truth

This folder contains the authoritative specifications describing how the
system currently behaves. It is owned jointly by humans and AI assistants.

## Conventions

- One sub-folder per capability/domain (e.g. `auth-login/`, `payments/`).
- Each capability folder contains exactly one `spec.md`.
- Requirements use the `### Requirement:` heading and Gherkin-style
  scenarios under `#### Scenario:`.
- For full-cycle changes, each affected requirement includes a **Definition
  of Done** criterion: verification method and expected outcome, with relevant
  negative/boundary scenarios. Keep it inside the requirement block so it
  travels with that requirement during sync/archive. Execution results and
  user waivers belong to the change's `tasks.md`, not the current-behaviour spec.
- Write that criterion as a `**Definition of Done**: …` line, with the colon
  after the closing `**`. OpenSpec reads `**Field**: …` lines as requirement
  metadata: they stay in the requirement on archive but do not count toward
  the 500-character requirement-text limit of `openspec validate --strict`.
  `**Definition of Done:** …` (colon inside the bold) counts as requirement
  text. Keep the normative statement itself within 500 characters; examples
  and edge cases go into scenarios.

## Minimal spec template

```markdown
# <capability> Specification

## Purpose
<one paragraph: why this capability exists>

## Requirements

### Requirement: <name>
<normative statement with MUST / SHALL / MAY>

**Definition of Done**: <verification method and expected result for the scenarios below>

#### Scenario: <name>
- GIVEN <precondition>
- WHEN <action>
- THEN <observable result and how it differs from the previous behaviour under the same conditions>
- AND <additional result>
```

## How specs are updated

You normally do **not** edit spec files in this folder by hand. The standard
flow is:

1. Open a change proposal in `../changes/<change-name>/`.
2. Place delta specs under `../changes/<change-name>/specs/<domain>/spec.md`
   using `## ADDED Requirements`, `## MODIFIED Requirements`, and
   `## REMOVED Requirements` sections.
3. Run `/opsx:archive` (or `openspec archive`) — the deltas are merged into
   the corresponding files in this folder automatically.

See the [parent `README.md`](../README.md) for the full workflow.
