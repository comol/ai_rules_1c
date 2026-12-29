---
name: 1c-form-mockup
description: "On request, compare form mockups with EDT/XML or package HTML and PNG for a spec."
---

# Managed form acceptance

Use Python 3.9+ with the standard library. Run from this skill directory, passing absolute paths for the user’s inputs and output. Best used with DSH (`.dsh/skills/1c-form-mockup/`). Use only trusted local project exports. The importer can read sibling metadata and pictures to resolve types and captions.

When a specification includes a metadata block, check its field paths and types with `content/skills/1c-meta-info/SKILL.md`. Keep the approved form model as the comparison input. A metadata block alone describes neither layout nor element order.

## Compare a mockup

```text
python -X utf8 formmockup.py compare mockup.json Form.form
python -X utf8 formmockup.py compare mockup.json Ext/Form.xml
```

Use the approved version 1 JSON model. See [example](examples/spisok-zakazov.json) and [schema](schema/form-model.schema.json). Keep the form in its original export tree. Compare the specified properties, elements, order and nesting. Recognized DCS settings tables (`<Composer>.Settings.Filter`, `.Order`, `.Selection` or Russian `Настройки.Отбор`, `.Порядок`, `.Выбор` on a `DataCompositionSettingsComposer` attribute) do not require explicit `items` in the model, normalize Russian/English paths on compare and treat an empty default `AutoCommandBar` (`autoFill: true`) as matching an omitted bar. Report the exit code and the differences in Russian. Code `0` means no modeled differences, `1` lists differences and `2` indicates invalid input or an I/O error. Keep import warnings and refinements visible. Extra property detail, sample data, notes and marked generated elements can be excluded from differences. This is a structural check. Runtime behavior and visual acceptance still require their usual checks. Never rewrite the form or the approved model to clear a difference.

## Assemble a specification package

```text
python -X utf8 formmockup.py tz form.html main.png details.png -o specification --model mockup.json
```

Supply a self-contained HTML export, one or more PNGs in display order, and a new directory. The optional `--model` adds the JSON and an element table. Return the path to `tz.md` and the package directory. Keep distinct filenames and relative links. HTML is copied verbatim, without fetching resources or executing it. Review the package for sensitive data before sharing.
