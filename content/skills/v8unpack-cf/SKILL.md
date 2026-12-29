---
name: v8unpack-cf
description: "Unpack/rebuild 1C binaries (CF/CFE/EPF via v8unpack; inspect-only for .erf) and headless .efd archives. Deployable EPF/ERF use 1c-metadata-manage; Form.bin uses form-ordinary."
---

# v8unpack-cf — read and write 1C binary artifacts

This skill owns whole binaries and distribution archives. One ordinary form is not one of them:

| You have | Route | Section |
|---|---|---|
| One **ordinary form** — `.../Forms/<Форма>/Ext/Form.bin` or `form.frm` | skill `form-ordinary` (`content/skills/form-ordinary/SKILL.md`); MCP `unpack_ordinary_form` / `build_ordinary_form` only as its fallback | *Ordinary forms — `Form.bin`* |
| A **`.efd`** supply / update distribution archive (`1cv8.efd` → `.cf` / `.cfu`) | bundled `scripts/unpack_efd.py` (Python 3.8+ stdlib only, no `v8unpack` needed) | *Distribution archives — `.efd`* |
| An **external report (`.erf`)** or deployable **`.epf` / `.erf`** (especially a report loaded via `ВнешниеОтчеты.Подключить`) | skill `1c-metadata-manage` (`content/skills/1c-metadata-manage/docs/epf-manage.md`: `1c-epf-dump` / `1c-epf-build` / `1c-epf-validate`); `v8unpack -B` repacks are dead on arrival for reports — use `v8unpack -E` only to inspect/diagnose when no 1C platform is at hand | *Whole binaries — CF / CFE / EPF* |
| A whole **CF / CFE / EPF** binary without the 1C platform (or **`.erf`** for read-only inspection) | `v8unpack` CLI (`-E`; `-B` only within the limitations below, never for `.erf` or a current `.cf`) | *Whole binaries — CF / CFE / EPF* |

Use this skill when the 1C:Enterprise platform is not at hand. When the configuration
lives in an infobase, extract it through the platform instead — see the
`getconfigfiles` rule. With platform 8.5.4+ installed, `ibcmd` converts CF / CFE to XML and back without
an infobase — `content/rules/platform-versions.md → Batch Configuration Commands by Version`.

## Dependencies

- **`.efd` distribution unpacking:** Python 3.8+ standard library only (`scripts/unpack_efd.py`); no `pip`, `venv`, GUI, or `v8unpack` required.
- **CF / CFE / EPF unpacking (`v8unpack`):** `pip install "v8unpack>=1.2.6,<2"` (read-only `-E` on native `ExternalReport` `.erf` files requires `>=1.2.13`; `-B` stays unsuitable for `.erf`). Verify with
  `python -m v8unpack --help`.
- Both MCP servers declare `v8unpack` in their own requirements, so the ordinary-form fallback tools work in a
  built image. When it is missing they answer `status="error"`,
  `error_code="dependency_missing"` with the install line in `hint` — that is the
  answer, not a crash.

## Distribution archives — `.efd`

To inspect or extract a 1C distribution/update `.efd` into `.cf` / `.cfu` headlessly (e.g., on servers or CI without the GUI installer), use `scripts/unpack_efd.py` and read [efd-distributions.md](docs/efd-distributions.md) for flags (`--list`, `--sha256`, `--tmp`, `--no-mtime`), exit codes (`0`/`1`/`2`/`3`), temp-space requirements, and safety limits.

```bash
python3 skills/v8unpack-cf/scripts/unpack_efd.py --list "<file.efd>"
python3 skills/v8unpack-cf/scripts/unpack_efd.py "<file.efd>" "<output_dir>"
```

`unpack_efd.py` only extracts files; inspect an extracted `.cf` with `v8unpack -E` below or apply `.cf` / `.cfu` through the 1C platform (`1c-metadata-manage` / `content/rules/designer-batch-checks.md`).

## Ordinary forms — `Form.bin`

An ordinary form is the `form-ordinary` skill's (`content/skills/form-ordinary/SKILL.md`): a named format map, edit operations, validation, rendering and the `Form.bin` round trip, with no MCP server. Fall back to the MCP pair `unpack_ordinary_form` / `build_ordinary_form` only when that skill cannot run here (no Python ≥ 3.12, a failing `selftest`) and the task is a lossless container round trip; then read [ordinary-forms.md](docs/ordinary-forms.md) first — exact MCP contract, workspace, workflow and warnings. Never edit `Form.bin` directly or deflate its entries.

## Whole binaries — CF / CFE / EPF

Before whole-binary extraction, build, indexing or Python API use, read [whole-binaries.md](docs/whole-binaries.md). On Windows use `--processes 1` unless parallel processing is validated for the artifact. A rebuilt current-configuration `.cf` is not a loadable substitute for a platform-written file; the limitations below apply.

**Do not rebuild external reports (`.erf`) with `v8unpack -B`.** A `v8unpack`-repacked `.erf` fails in 1C under `ВнешниеОтчеты.Подключить` with `«Файл не обнаружен 'ВнешнийОтчет'»` (even if `ВнешниеОбработки.Подключить` opens the same file, or a report catalog opens an empty form): `v8unpack` 1.2.6 has no `ExternalReport` entry in `available_types`, and 1.2.13+ aliases `ExternalReport` to `ExternalDataProcessor` while hardcoding `ExternalDataProcessor.json` in `decode`/`encode` (renaming the root descriptor breaks `encode`). Use `v8unpack -E` on `.erf` only for read-only inspection/diagnosis when no platform is installed; build and edit deployable `.erf` / `.epf` artifacts through `1c-metadata-manage` (`content/skills/1c-metadata-manage/docs/epf-manage.md` — `1c-epf-dump` / `1c-epf-build`, plus `form-ordinary` `epf-copyinfo` if built with `ibcmd` and ordinary forms).

## Limitations

Of the CLI route:

- Object properties and form layout are stored in `header` / `raw` as raw arrays.
- Files larger than 1 MB (layouts, HTML) are stored as `.bin` without decoding.
- Encrypted modules are kept in binary form.
- With `--auto_include`, nested objects are sorted alphabetically.

Of ordinary forms specifically — measured on a real extraction (`1C-Gitter`
1.1.0.8, 170 form artifacts, v8unpack 1.2.6), not assumed:

- **`*.elem.json` is populated for managed forms and empty for ordinary ones.**
  23 of 23 managed forms (`Тип формы` = `1`) came back with a named `tree`;
  147 of 147 ordinary forms (`Тип формы` = `0`, element version `''` or `0-5-1`)
  came back empty, because neither version is in v8unpack's
  `FormCore.supported_form_versions` (`0-26`, `0-27`, `1`). So for the ordinary
  forms of a modern configuration the CLI route yields no named elements; read
  their layout from `Form.bin` with `form-ordinary` (`decode` names positions by
  its format map).
- **`v8unpack` 1.2.6 cannot write a container with compressed entries through
  `Container.build(nested=False)`** — it raises `struct.error`, because
  `Document.compress` returns no table-of-contents offset. Irrelevant for a
  `Form.bin`: its entries must be plain anyway (see [ordinary-form warnings](docs/ordinary-forms.md#warnings--read-before-the-first-call)), and the MCP codec
  writes them plain with verbatim (`nested=True`) container records. Relevant only
  if you drive the library directly for a whole CF / CFE / EPF.
- **A `.cf` rebuilt with `-B` from a current configuration is not the
  configuration** — see [whole-binary build](docs/whole-binaries.md#build--b). Observed metadata degradation on
  8.3.27; the platform is the only writer of a loadable configuration file.
- **External reports (`.erf`) cannot be reliably rebuilt with `-B`** — see
  [whole-binary build](docs/whole-binaries.md#build--b). `v8unpack` 1.2.6 lacks `ExternalReport` in `available_types`, and 1.2.13+ maps it onto `ExternalDataProcessor` with hardcoded `ExternalDataProcessor.json` in `decode`/`encode`; repacked `.erf` files fail `ВнешниеОтчеты.Подключить` with `«Файл не обнаружен 'ВнешнийОтчет'»` (or open with an empty form). Build `.erf` and deployable `.epf` via `1c-metadata-manage` (`1c-epf-dump` / `1c-epf-build`).
- A rebuilt binary's SHA-256 always differs from its source (write timestamps).
  Compare logical payload, not the container hash (see [ordinary-form warnings](docs/ordinary-forms.md#warnings--read-before-the-first-call)).

## Relationship to other rules

- `getconfigfiles` — extracts configuration objects from a running infobase through the
  platform. Prefer it when an infobase is available; use `v8unpack-cf` when you only have
  a binary artifact and no platform.
- `1c-metadata-manage` — platform-backed skill for metadata XML, **external reports (`.erf`) and deployable data processors (`.epf`)** (`content/skills/1c-metadata-manage/docs/epf-manage.md`: `1c-epf-dump`, `1c-erf-scaffold`, `1c-epf-build`, `1c-epf-validate`), and **managed** forms (`Ext/Form.xml`). Ordinary forms are `form-ordinary`'s, because there is no XML for it to edit.
- `form-ordinary` — ordinary forms (`Form.bin`, `form.frm`): reading, editing,
  generation, rendering, `pack` / `unpack`, and `epf-copyinfo` for an `.epf` / `.erf` built
  by `ibcmd`.
- `forms.md` — the router for managed-form work. It sends ordinary forms to
  `form-ordinary`.
- `mcp-1c-tools` — the MCP catalog. `unpack_ordinary_form` / `build_ordinary_form`
  are listed there under both `1c-code-metadata-mcp` and `1c-graph-metadata-mcp`;
  [ordinary-forms.md](docs/ordinary-forms.md) is the contract they share — the
  fallback route.

Third-party attributions and licences: [NOTICE.md](NOTICE.md).
