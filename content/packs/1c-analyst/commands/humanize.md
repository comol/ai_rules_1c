---
description: Clean a Russian 1C document of bureaucratese and AI clichés with Humanizer_RU without distorting facts or 1C terms.
argumentHint: "<path to a file or text> [--genre spec|doc|letter|article|post] [--audit]"
---

# /humanize

Load skill `humanizer-ru` and edit the given document under the fact lock, keeping 1C terms intact. The text stays in Russian; reply in Russian.

## Genre presets for a 1C analyst

If the genre is not given explicitly, choose it by document type:

- **ТЗ, ЧТЗ, PRD, specification, regulation with strict requirements** → `--genre spec` (neutral business language is acceptable; remove fillers, clichés and broken meaning).
- **User instruction, guide, memo, help page** → `--genre doc` (lists and repeated verbs such as «откройте/нажмите» are normal; remove bureaucratese, empty openings and passive voice without an actor).
- **Letter to the customer, cover message, list of questions** → `--genre letter` (keep the polite business register; remove padding and vague promises).
- **Review, article or note for the team** → `--genre article`.

## Steps

1. Determine the file (or text from the chat), the genre (`spec` / `doc` / `letter`) and the mode (`careful` by default, or `audit` with the `--audit` flag).
2. If a Python linter is available in the environment (`humanizer-ru` or `python -m humanizer_ru`), run it before editing (`lint <file> --genre <genre>`).
3. Audit against `references/patterns.md` and check terms against `references/terms-it-1c.md` in the `humanizer-ru` skill directory (do not "translate" 1C object names or terms such as «проведение документа», «СКД», «RLS»).
4. In edit mode, make only objective corrections and keep all numbers, object names, dates and links (the fact lock). Move matters of taste to the «На решение автора» section.
5. Run the linter again on the final text and make sure there are no `error`-level findings and the final score is ≥ 85/100 (for `spec` and `doc`).
