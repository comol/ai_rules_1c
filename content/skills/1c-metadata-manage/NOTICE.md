# Third-party notices — `1c-metadata-manage`

This skill vendors tool scripts from a third-party project. The notice below is
reproduced as the licence requires; it applies to the vendored files listed here
and travels with every copy of this skill, including installed ones
(`<tool>/skills/1c-metadata-manage/NOTICE.md`).

## Nikolay-Shirokov/cc-1c-skills

- Upstream: <https://github.com/Nikolay-Shirokov/cc-1c-skills>
- Pinned commit: `29a3a9e46c6ecaa6d2d2baf4c00b8a7dc511a89e` (2026-11-26)
- PowerShell `skd-compile` script only: [`8c30363`](https://github.com/Nikolay-Shirokov/cc-1c-skills/commit/8c303630d5d08685e03a5b961bf137cae082ada3) (2026-11-29). Use this revision as the next merge base for this script.
- PowerShell `role-compile` and `role-edit` scripts only: [`44e9bbd`](https://github.com/Nikolay-Shirokov/cc-1c-skills/commit/44e9bbddda00dbb2e965a6a770221a50332c43cd) (2026-11-29). Use this revision as the next merge base for these two scripts.
- PowerShell `cfe-patch-method` and `subsystem-edit` scripts only: [`8656a98`](https://github.com/Nikolay-Shirokov/cc-1c-skills/commit/8656a9885c5d7739b69c8016a48664194ffeab5b) (2026-11-30). Use this revision as the next merge base for these two scripts.
- PowerShell `skd-edit` only: [`168f10a`](https://github.com/Nikolay-Shirokov/cc-1c-skills/commit/168f10af75647d7832998384e876196c007643b5) (2026-12-02). Use this revision as the next merge base for this script. `cfe-borrow` and both `meta-edit` runtimes, pinned here before, moved on to `5d65818` (below).
- PowerShell `cf-validate`, `epf-validate`, `form-validate`, `interface-validate`, `meta-validate`, `role-validate`, `skd-validate`, `subsystem-validate`, `add-template` and `xdto-validate`, plus Python `meta-validate`, only: [`8b65398`](https://github.com/Nikolay-Shirokov/cc-1c-skills/commit/8b65398b696658ea26d41dcf1cc21eaba75b42d8) (2026-12-05). Use this revision as the next merge base for these eleven files. Of the validators previously pinned here, `cfe-validate` moved to `5d65818` and `mxl-validate` to `444d6a8` (below).
- Upstream review at [`6083b02`](https://github.com/Nikolay-Shirokov/cc-1c-skills/commit/6083b0202bdebf5ffb88725451aedf83244c415f) (2026-12-08): no vendored file changed, the merge bases above stay (`docs/CHANGELOG.md` → `db-manage.md` → "Upstream review 2026-12-08").
- PowerShell `db-load-cf`, `db-load-git`, `db-load-xml` and `db-update` only: [`abc5c3d`](https://github.com/Nikolay-Shirokov/cc-1c-skills/commit/abc5c3dcb68b3b22554c7e837ce014f7b6528c0c) (2026-12-12). Use this revision as the next merge base for these four scripts. The local launcher, credentials and applicability policy remain in place (see `docs/CHANGELOG.md` → `db-manage.md`).
- Upstream review at [`17c3b52`](https://github.com/Nikolay-Shirokov/cc-1c-skills/commit/17c3b527ae630dcabe69444e243b88afac60f4a4) (2026-12-15): no vendored files changed. All merge bases above stay unchanged (see `docs/CHANGELOG.md` → `support-manage.md` → "Upstream review 2026-12-15").
- Database registry guide (`db-list` in `docs/db-manage.md`) only: [`84ea5e1`](https://github.com/Nikolay-Shirokov/cc-1c-skills/commit/84ea5e14e9dcd17ef433973321d1521d8ce525a9) (2026-12-15). Use this revision for the next comparison of the guide. All script merge bases stay unchanged (see `docs/CHANGELOG.md` → `db-manage.md`).
- PowerShell `cfe-borrow`, `cfe-validate`, `meta-edit` and `db-create`, plus Python `meta-edit`, only: [`5d65818`](https://github.com/Nikolay-Shirokov/cc-1c-skills/commit/5d658188f1e9eada2328d5a92f62cc0f18f19bbc) (2026-12-16). Use this revision as the next merge base for these five files. `db-create` still omits the deferred `secret://` resolver (see `docs/CHANGELOG.md` → `db-manage.md`, `cfe-manage.md`, `meta-manage.md`).
- Upstream review at [`69a6715`](https://github.com/Nikolay-Shirokov/cc-1c-skills/commit/69a6715f99f09f06aa7d29c17f184c806a408d79) (2026-12-20): only `web-test` changed. All merge bases stay unchanged (see `docs/CHANGELOG.md` → `web-manage.md` → "Upstream review 2026-12-20").
- PowerShell `cf-info`, `form-info`, `meta-info`, `mxl-info`, `role-info`, `skd-info`, `subsystem-info` and `xdto-info` only: [`5688a4f`](https://github.com/Nikolay-Shirokov/cc-1c-skills/commit/5688a4fdbd710f58b92a5848b78fec40cebc0a86) (2026-12-23). Use this revision as the next merge base for these eight files (see `docs/CHANGELOG.md` → `meta-manage.md` and the other seven `*-manage.md` sections).
- PowerShell `form-compile`, `form-edit` and `form-decompile`, plus Python `form-compile`, only: [`371a888`](https://github.com/Nikolay-Shirokov/cc-1c-skills/commit/371a888d30839cae443e2d758500a91263dca23c) (2026-12-24). Use this revision as the next merge base for these four files (see `docs/CHANGELOG.md` → `form-manage.md`).
- PowerShell `meta-remove`, `remove-form` and `remove-template`, plus Python `remove-form`, only: [`e4589dd`](https://github.com/Nikolay-Shirokov/cc-1c-skills/commit/e4589dd8eefc8fff2407535cf06c47d8b3c3e870) (2026-12-27). Use this revision as the next merge base for these four files (see `docs/CHANGELOG.md` → `meta-manage.md`, `form-manage.md`, `template-manage.md`).
- PowerShell `mxl-validate` only: [`444d6a8`](https://github.com/Nikolay-Shirokov/cc-1c-skills/commit/444d6a8f3379127c5f6436a78f0415d38107cc46) (2026-12-27). Use this revision as the next merge base for this script (see `docs/CHANGELOG.md` → `mxl-manage.md`). `mxl-compile` and `mxl-decompile`, pinned here before, moved on to `081855f` (below).
- PowerShell `mxl-compile` and `mxl-decompile` only: [`081855f`](https://github.com/Nikolay-Shirokov/cc-1c-skills/commit/081855f072c3d297df4cd2a894abf316997f1a01) (2026-12-28). Use this revision as the next merge base for these two scripts (see `docs/CHANGELOG.md` → `mxl-manage.md`).
- Licence: MIT

Vendored under `tools/`, with local modifications documented in each file's
header and in `docs/`:

**Five metadata Python entry points vendored from the pinned commit above.**
Each was taken from that immutable commit, not from a moving `HEAD`, and each
carries its downstream deltas in its own file header:

- `tools/1c-form-scaffold/scripts/remove-form.py` — Python runtime of
  `form-remove`. Downstream deltas: input validation (1C identifiers, no
  traversal / separators / UNC / symlinked targets), the `-DryRun` / `-Force`
  safety gate, path containment anchored at `-SrcDir` (a symlink or junction on
  any component of the chain is refused before the first mutation), a
  transactional mutation path whose quarantine is discarded only after every
  payload is verifiably back or the transaction has committed, and
  byte-preserving `ChildObjects` editing. Synced at `e4589dd` (v1.12): canonical
  form name, full file list and reference summary in the plan. Of the earlier
  upstream versions only the reference check of
  93d9511a was taken — full-reference matching
  (the old `Form.<Name>` tail match blanked other objects' and `CommonForm` slots)
  and a scan of the rest of the configuration — plus case-insensitive parameter
  names; cleaning foreign references is the separate `-CleanReferences` switch
  inside the same transaction, where upstream's `-Force` does it implicitly.
- `tools/1c-form-compile/scripts/form-compile.py` — Python runtime of
  `form-compile`, synced at `371a888` (v1.248). Downstream deltas: one event
  normalizer for all three DSL spellings (`events`, `on` + `handlers`, standalone
  `handlers`), an explicit non-zero refusal when two spellings are given at once
  or when a `handlers` key is absent from `on`. An event the element does not
  have is upstream's report: an error on an 8.3 form (the form is not written)
  and a warning on 8.5. `.dev.env` support guard, fail closed; from-object
  document choice forms get `ChoiceMode`, the document item preset writes
  `AutoTime` / `UsePostingMode` / `RepostOnWrite` (also when the preset file is
  absent) in Configurator order, `Description` is bound only when
  `DescriptionLength > 0`, and a missing `Configuration.xml` is reported instead
  of assuming 2.17. `null` inside an `events` object is an error (a convention
  name is a list; unbind is `form-edit` only). The handler suffixes (`OnEditEnd` →
  `ПриОкончанииРедактирования`, `Selection` → `Выбор`, `DragEnd` →
  `ОкончаниеПеретаскивания`) and the closed form-property enum sets are upstream's
  since the event catalog (052ee035) and the XSD enum normalization (7c1a3318).
- `tools/1c-form-scaffold/scripts/form-add.py` — Python runtime of `form-add`,
  the managed-form scaffolder. Downstream deltas: `.dev.env` support guard via
  `tools/_common/dev_env.py`, and XML escaping of the user-supplied `-FormName` /
  `-Synonym` in the generated descriptor (upstream interpolates them verbatim, so
  an ordinary `A & B` produced a descriptor no parser accepts); `-FormName` must be
  a 1C identifier. Synced at `4fc37e1` (v1.35); the information register's record
  form with main attribute `Запись` is upstream's now (`-Purpose Record`, the
  register's primary form).
- `tools/1c-meta-edit/scripts/meta-edit.py` — Python runtime of `meta-edit`,
  upstream base v1.77 (`4fc37e1`). Downstream deltas: `add-form` and
  `add-template` are refused before any mutation (exit 2) and redirected to
  `form-add` / `add-template`, in every key spelling the dispatcher itself
  accepts and across the whole definition; the auto-validator is resolved under
  the downstream directory names (`1c-meta-validate`, and for an external data
  processor or report the PowerShell `1c-epf-validate` script run through
  `pwsh` / Windows PowerShell), a missing validator or PowerShell host is a
  refusal raised *before* the edit is written, `-NoValidate` is the single
  explicit opt-out, and the validator's exit code propagates instead of being
  discarded; the support guard reads `.dev.env` `SUPPORT_GUARD` first and fails
  closed on an unreadable support state.
- `tools/1c-meta-validate/scripts/meta-validate.py` — Python runtime of
  `meta-validate`, synced at `8b65398` (v1.50). Downstream deltas, the same in
  both runtimes: checks 6a–6d — a `ChildObjects/Form` registration must be a
  scalar reference (6a), it must resolve to `Forms/<Name>.xml` on disk (6b), that
  descriptor must parse as XML (6c), and the name it declares must be the name
  that was registered (6d); required and exactly named GeneratedTypes (2);
  default-form roles (6f, on top of upstream check 20); `Description` / `Code`
  bindings (6g, 6h); case-insensitive name uniqueness shared by attributes,
  tabular sections, dimensions, resources, addressing attributes and accounting
  flags (8); information-register forbidden properties (12) and export-folder
  type names (16a). Format versions follow upstream check 24; the former local
  1e / 6e are retired.
- `tools/_common/dev_env.py` — not upstream code: the Python peer of the local
  `DevEnv.ps1`, so both runtimes read project parameters from `.dev.env`.

**Four local web ports**, derived from the existing vendored PowerShell
publication layout rather than copied from upstream Python:

- `tools/1c-web-ops/scripts/web-publish.py` — publication creation/update.
- `tools/1c-web-ops/scripts/web-info.py` — publication and process status.
- `tools/1c-web-ops/scripts/web-stop.py` — scoped managed-process shutdown.
- `tools/1c-web-ops/scripts/web-unpublish.py` — preview and guarded removal.
- `tools/1c-web-ops/scripts/web_common.py` — shared local implementation:
  standalone Apache, loopback binding, no downloads, path/ownership checks and
  rollback on failed publication updates; since 2026-11-01 it also publishes
  extension web services (`<ws publishExtensionsByDefault>`) and anchors a
  relative `-InfoBasePath` at the `.dev.env` root, as the PowerShell scripts do.
  Runtime differences are documented in `docs/web-manage.md`; offline checks are
  in `tools/tests/web-python-regression.py` (and, for the PowerShell scripts,
  `tools/tests/web-ops-regression.ps1`) in the ruleset source.

Other tool commands remain PowerShell-only. The upstream pin above is not to be advanced without re-running
`tools/tests/python-ports-regression.py` and re-recording the deltas here.

- the PowerShell tool scripts under `tools/` synced from the same upstream
  (per-tool versions and local changes: `docs/CHANGELOG.md`, section "Upstream
  sync 2026-11-27 (29a3a9e)"), including `tools/1c-cfe-manage/scripts/cfe-transfer.ps1`
  (`cfe-transfer` v1.61, adapted to `.dev.env` `SUPPORT_GUARD` / `NEW_OBJECT_POSITION`,
  fail-closed `ParentConfigurations.bin`, downstream `1c-*` sibling validator paths and
  cross-platform `pwsh`), `tools/1c-meta-decompile/scripts/meta-decompile.ps1`
  (`meta-decompile` v0.71) and `tools/1c-form-decompile/scripts/form-decompile.ps1`
  (`form-decompile` v0.162, synced at `371a888`), and the tools first vendored at `2e75b0f`:
  `tools/1c-role-edit/` (`role-edit`), `tools/1c-db-ops/scripts/db-cfe-admin.ps1`
  (`db-cfe-admin`) and `tools/1c-v8-xsd-fetch/` (`v8-xsd-fetch`). Copies of
  shared functions across these scripts are held together by
  `tools/tests/vendored-drift.ps1` in the ruleset source.
- local PowerShell-only deltas of 2026-11-08 (carrying extension changes onto a
  new vendor dump of format 2.21), each also described in the file's header:
  `tools/1c-meta-edit/scripts/meta-edit.ps1` — operation `import-attribute`
  (`-SourceFile`, native `<Attribute>` with its uuid, refusals before the write,
  byte-level no-op on a repeat, original bytes restored when the validator
  fails); `tools/1c-form-scaffold/scripts/form-add.ps1` — switch
  `-RegisterExisting` (registration of a ready form only);
  `tools/1c-form-edit/scripts/form-edit.ps1` and
  `tools/1c-form-compile/scripts/form-compile.ps1` — the `input` key
  `autoEditMode` (`<AutoEditMode>`, `Emit-Input` / `Emit-Element` changed in both
  copies, `AutoEditMode` added to their `InputField` child order). The Python
  runtimes `meta-edit.py`, `form-add.py` and `form-compile.py` do not have these
  deltas yet.
- local delta of 2026-11-16, also described in the file's header:
  `tools/1c-mxl-decompile/scripts/mxl-decompile.ps1` — without `-OutputPath`
  stdout carries only the JSON; the two statistics lines are printed only
  together with `-OutputPath` (upstream prints them with `Write-Host` after the
  JSON in both modes, and under `powershell.exe -File` they reach stdout).

Not part of this skill, listed for completeness: the ruleset source also
carries a port of upstream `hooks/support-guard.mjs` for Claude Code
(`plugins/1c-rules/hooks/`, not installed with the skill), with its own copy of
this notice in `plugins/1c-rules/hooks/NOTICE.md`.

### MIT licence text

```
MIT License

Copyright (c) 2025-2026 Nick Shirokov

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

### `1c-uuid-check`

`tools/1c-uuid-check/scripts/uuid-check.ps1` is a port of
`check_uuid_duplicates.py` from <https://github.com/Desko77/claude-code-skills-1c>
(MIT), adapted to the Configurator XML format. The MIT terms above apply to it
under that project's own copyright.
