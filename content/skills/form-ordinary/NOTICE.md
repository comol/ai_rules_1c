# Third-party notices — `form-ordinary`

This skill is vendored from a third-party project. The notice below is
reproduced as the licence requires; it applies to every file of this directory
except this notice and travels with every copy of the skill, including installed
ones (`<tool>/skills/form-ordinary/NOTICE.md`).

## dreamadv81/form-ordinary

- Upstream: <https://github.com/dreamadv81/form-ordinary>
- Pinned commit: `a0f52949cb98217a9e6416ee2a007307b48af816` (2026-11-16,
  «перестановка страниц панели и формы»)
- Licence: MIT

Vendored: the upstream `form-ordinary/` directory, byte for byte from the pinned
commit (`git archive <commit> form-ordinary`). Not vendored: the upstream
`README.md` (installation for a bare Claude Code setup; the installer of this
ruleset places the skill), `.gitignore`, and `LICENSE` (its text is reproduced
below). Upstream does not publish its test suite (it runs on forms of real
configurations); `frm_json.py selftest` is the shipped self-check.

**Local changes — `SKILL.md` and companion `tools/` only:**

- in `SKILL.md`, the frontmatter `description` is replaced by a short English
  trigger description (the ruleset caps skill descriptions; upstream's Russian
  one is several times longer), and a section *Ruleset integration* is inserted
  after the frontmatter: scope against `1c-metadata-manage` and `v8unpack-cf`,
  runtime, companion tools, the support / repository gates and the evidence level;
- under `tools/`, two read-only ruleset companion scripts built on top of
  upstream `frm_codec` without editing upstream's modules:
  - `tools/bindings_lint.py` — data-binding and BSL event-handler linter
    (`BindingList` integrity, metadata UUID & tabular/list column resolution,
    `TableBox` value-type check, control-vs-type mismatch, unbound controls,
    and missing `form.bsl` handler procedures);
  - `tools/browser_preview.py` — standalone offline HTML browser preview with
    interactive element inspector, guides and `TabOrder` overlays, resize
    presets (`100%`, `+25%`, `+50%`, `min`, `max`), multi-page tab switching,
    integrated diagnostics, and `--before` visual diff.

Everything else — the rest of `SKILL.md`, `FORMAT.md`, `docs/`, `schema/`,
`frm_json.py`, `frm_codec/` — is upstream's and stays in Russian, as upstream
wrote it; do not translate or edit it here, so that a re-sync stays a clean copy.

**Platform pictures are not under the MIT licence.** The images in
`frm_codec/data/platform_pictures/` are taken from the 1C:Enterprise 8.3.27
platform; their rights belong to 1C (фирма «1С»), as upstream states.

### Re-sync

1. `git archive <new commit> form-ordinary | tar -x` into an empty directory.
2. Replace this directory's files with it, keeping `NOTICE.md` and `tools/`;
   re-apply the two `SKILL.md` changes above.
3. Verify companion `tools/` compatibility with private upstream `frm_codec`
   helpers that they call directly: `tools/bindings_lint.py` uses
   `metadata._object`, `br_facts._Names`, `ed_columns._column_base`,
   `dp._id_of`, `dp._type_guid`; `tools/browser_preview.py` uses
   `guides._all_guides`. Update those call sites if upstream renames or
   changes their signatures.
4. `py -3 -B content/skills/form-ordinary/frm_json.py selftest` must end with
   «Самопроверка пройдена»; run `py -3 tools/tests/form-ordinary-tools-regression.py`
   and `tools/validate-rules.ps1`.
5. Update the pinned commit here and in `References.md`.

### MIT License

```text
MIT License

Copyright (c) 2026 dreamadv81

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Additional references for `tools/`

### mussolene/1c_hbk_bsl

- Upstream: <https://github.com/mussolene/1c_hbk_bsl>
- Reference release: `v0.8.74` (2026-12-04, ordinary form visual preview)
- Licence: MIT

Concept reference for interactive visual ordinary-form preview in
`tools/browser_preview.py` (clean-room Python/HTML implementation over
`frm_codec.render`; no TypeScript code or binary assets copied).

```text
MIT License

Copyright (c) 2024 1C HBK BSL Contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

### Functional reviews (ideas only, no code copied)

- Infostart publication <https://infostart.ru/1c/tools/2838728/> and Habr digest
  <https://habr.com/ru/companies/infostart/articles/1115096/> — functional
  ideas for browser-based ordinary-form inspection (guides, tab-order overlay,
  resize presets, before/after visual diff) and data/event binding linting.
