# 1c-metadata-manage — sync history of the vendored scripts

The PowerShell tools under `tools/` are vendored from [Nikolay-Shirokov/cc-1c-skills](https://github.com/Nikolay-Shirokov/cc-1c-skills) (MIT). This file holds the per-document sync notes that used to close each `docs/*.md` (what each upstream sync changed, what was cross-checked and what stays deliberately local). It is maintainer history — nothing loads it during a task; the operational description of every tool lives in the domain doc named by each heading.

## bsp-manage.md

### Upstream sync `2026-07-30`

Re-checked against upstream `epf-bsp-init` / `epf-bsp-add-command` at the `2026-07-30` sync: **no drift** — kinds, default command types, the `СведенияОВнешнейОбработке` skeleton, `Назначение` / `Модификатор` sections, `НСтр` literals for additional commands, and every handler template (`ВыполнитьКоманду` branches, `Печать` with `УправлениеПечатью.СведенияОПечатнойФорме`) still match Sections 1–2 below. Nothing to port; both skills remain no-script upstream.

### Earlier Additions (upstream `w-2026-05-17`)

The upstream `cc-1c-skills` skills `epf-bsp-init` and `epf-bsp-add-command` are no-script (the agent does the work directly via Read / Edit / Glob / Grep). Their content is already covered by Sections 1–2 of this document, in English. Cross-checked against upstream `w-2026-05-17`:

- Kind mapping (six kinds: `ДополнительнаяОбработка`, `ДополнительныйОтчет`, `ЗаполнениеОбъекта`, `Отчет`, `ПечатнаяФорма`, `СозданиеСвязанныхОбъектов`) — aligned.
- Default command type per kind — aligned.
- Free-form command types (open form, client method, server method, form filling, safe-mode script) — aligned.
- `СведенияОВнешнейОбработке` skeleton, `Назначение` section for assignable kinds, `Модификатор` for `ПечатнаяФорма` — aligned.
- Server handlers (`ВыполнитьКоманду` for `ЗаполнениеОбъекта` / `СозданиеСвязанныхОбъектов` / global processors, `Печать` for `ПечатнаяФорма`) — aligned.

No script files were brought into `tools/` — the operations are pure module-text edits performed by the agent, which is how upstream ships them as well.

## cf-manage.md

### Upstream sync 2026-12-24 (5688a4f)

[`69a6715...5688a4f`](https://github.com/Nikolay-Shirokov/cc-1c-skills/compare/69a6715f99f0...5688a4fdbd71): `cf-info` v1.12 → **v1.13** (merge base `29a3a9e`). Unified two-line paging footer (`Format-PagingCommand` / `Get-PagingFooter`), `-Limit 0` (unlimited), negative `-Offset` clamped to `0`, and `[INFO]` when `-Offset` exceeds total lines without duplicating the last line. Full combined note under `meta-manage.md`.

### Local fix `2026-11-25` — nested validator runs pass `-ExecutionPolicy Bypass`

`cf-edit` v1.37 → **v1.38**: its sibling `cf-validate` was started with `-NoProfile -File` only. The child inherits a policy only through `PSExecutionPolicyPreference`, which `-ExecutionPolicy` sets; a parent started without it (pwsh 7, whose RemoteSigned default runs the parent) leaves it unset, the child Windows PowerShell 5.1 applies its own policy, and on a machine where that is Restricted the auto-validation failed with "running scripts is disabled on this system" although the edit itself ran. The nested launch now passes `-ExecutionPolicy Bypass`. Pinned by a static case in `tools/tests/metadata-tools-regression.ps1` (no nested `-NoProfile … -File` launch in `tools/**/*.ps1` without the flag).

### Upstream sync 2026-11-17 (4fc37e1)

`cf-edit` v1.33 → **v1.37**, `cf-info` v1.10 → **v1.12**, `cf-init` v1.17 → **v1.18**. `cf-validate` did not change. `cf-edit-reference.md` is retargeted to the same pin.

- **`cf-init` formats 2.13 and 2.16** (993ab972): 8.3.20 maps to 2.13 and 8.3.23 to 2.16. The mobile-capability list is the one measured for that format (2.13 is shorter than 2.17; 2.16 adds `DefaultReportAppearanceTemplate` and `DatabaseTablespacesUseMode`). 2.14 and 2.15 were not measured and use the 2.13 list. Outside 2.17–2.21 the scaffold is still emitted with a warning (`$formatVerifiedMin` / `$formatVerifiedMax` stay 2.17 and 2.21).
- **Home page `OneColumn`** (172450ce): one `<Column>`, not a left column beside an empty right one. `right` on that template is refused. `cf-info` reports the same shape.
- **Boolean flags** in `cf-edit` go through `ConvertTo-DslBool` / `Get-DslBool`: `true` / `да` / `истина` / `1` and `false` / `нет` / `ложь` / `0` (also numeric 1 and 0); anything else is exit 1. The same reader is copied into the compilers named under form, meta, mxl, role, skd and subsystem. `autoEditMode` is not this reader.

Local deltas kept: `.dev.env` `SUPPORT_GUARD` fail-closed and `NEW_OBJECT_POSITION`.

### Upstream sync `2026-11-01` (`2e75b0f`)

`cf-edit` v1.12 → **v1.33**, `cf-info` v1.4 → **v1.10**, `cf-init` v1.3 → **v1.17**, `cf-validate` v1.4 → **v1.14**; `tools/1c-cf-manage/cf-edit-reference.md` refreshed.

- **`cf-edit sort-childObjects`** (new): sorts `ChildObjects` by name inside a kind (1C tree order: case-insensitive, `_` < digits < letters, Latin before Cyrillic, ё = е). Empty value — all kinds except `CommonAttribute`, `Subsystem`, `CommandGroup`, `Language`, plus canonical order of the kind groups; a kind named explicitly is always sorted. Only values are swapped, indentation stays.
- `cf-edit`: `Bot` sits after `DefinedType`, `PaletteColor` added to the kind order; a new kind group is inserted at its canonical place, not at the end of the block; operation values are case-insensitive; one-line JSON input errors; ISO dates stay strings on pwsh 7.5+; the save inherits the source's BOM / EOL / final newline.
- `cf-init`: `-FormatVersion` (tested range 2.17–2.21, 2.18 / 2.19 accepted, outside = warning, non-numeric = error); 2.21 writes `TextToSpeech` and the `xmlns:pal` header; `CompatibilityMode DontUse` warns (the platform stores it as `Version8_3_8`); empty elements are self-closing.
- `cf-validate`: **check 10** — every stamped `Ext/*.xml` body must carry the `Configuration.xml` version (the platform refuses mixed formats); check 1 warns outside 2.17–2.21 instead of rejecting 2.18 / 2.19; check 5 knows `Bot` / `PaletteColor`; enum values follow the platform (`MainClientApplicationWindowMode`: `Workplace`, `FullscreenWorkplace`, `EmbeddedWorkplace`; no `Fullscreen`).
- All four: `[CmdletBinding(PositionalBinding=$false)]`, `ProviderPath` for UNC paths.

Local deltas re-applied: `.dev.env` `SUPPORT_GUARD` first, fail-closed on an unreadable `ParentConfigurations.bin`, stderr notice when the guard itself fails; `.dev.env` `NEW_OBJECT_POSITION` first inside upstream's own `Get-NewObjectPosition` (upstream adopted the same `end|byName` design, so our separate copies of it, of `Compare-MetadataNames` and of `Test-OrderSensitiveType` were dropped); sibling `cf-validate` from the same `scripts` dir, its exit (or absence) is the exit code; the compact-tag pass also skips `<?…?>`. `sort-childObjects` is the only operation that reorders existing entries; default insertion still follows `NEW_OBJECT_POSITION`. Pinned by a new regression case.

### Local fix `2026-10-19` — `add-childObject` follows `NEW_OBJECT_POSITION`

`cf-edit` v1.11 → **v1.12** (support ticket 4e6f4e67, item 4): `add-childObject` always inserted a new entry by name inside its kind group (culture-aware `-gt`), whatever `NEW_OBJECT_POSITION` said. It now resolves the setting as `meta-compile` does — `end` (default) after the last object of the kind, as Configurator; `byName` with the 1C-tree comparator; order-sensitive kinds never sorted. Pinned by `tools/tests/metadata-tools-regression.ps1`.

### Local fix `2026-11-25` — nested scripts run under `pwsh` on Linux / macOS

`cf-edit`, `interface-edit`, `subsystem-compile`, `subsystem-edit`, `xdto-edit`, `meta-edit`, `role-edit` started their sibling validator with the literal `powershell.exe`, which does not exist outside Windows. Under PowerShell Core on another OS they now start the running `pwsh`; on Windows nothing changes. `dump-validate` built the directory of a nested subsystem with a trailing dot, which only Windows tolerates. From PR #38 by mavlenkov (Linux: 95 passed, 2 Windows-only cases skipped). The tools stay unsupported on Linux otherwise (`runtime-selection.md`).

### Local fix `2026-10-01` — sibling validators are found

The auto-validation of `cf-edit`, `interface-edit`, `subsystem-compile` and `subsystem-edit` looked for the validator at upstream's `..\..\<validator>\scripts\` path, which does not exist in this layout, so it was skipped silently; `xdto-edit` looked for `xdto-decompile` / `xdto-compile` / `xdto-validate` the same way and refused every structural operation. All five now take the sibling script from their own `scripts` directory.

### Upstream sync `2026-07-30`

Scripts refreshed from [Nikolay-Shirokov/cc-1c-skills](https://github.com/Nikolay-Shirokov/cc-1c-skills): `cf-edit` v1.4 → **v1.11**, `cf-info` v1.2 → **v1.4**, `cf-init` v1.2 → **v1.3**, `cf-validate` v1.3 → **v1.4**.

- **`cf-edit` now enforces the vendor support gate** — it refuses to edit a configuration whose "possibility of modification" is off, and points at `support-edit`. See [support-manage.md](support-manage.md).
- **`cf-info` reports the support state** of the configuration (read from `Ext/ParentConfigurations.bin`) — whether it is on vendor support and whether modification is allowed.

### Earlier Additions (upstream `w-2026-05-17`)

The PowerShell scripts under `tools/1c-cf-manage/scripts/` were refreshed from [Nikolay-Shirokov/cc-1c-skills](https://github.com/Nikolay-Shirokov/cc-1c-skills). Highlights:

#### `cf-init`

- Generates a default panel layout aligned with stock ERP/БП ≥ 8.3.24: open windows on top, sections on the left. Without this layout the web client renders sections as icons only — `web-test` could not see them. Modern interface mode + 8.2-style backward compatibility is the default.

#### `cf-edit` — new operations

- **`set-panels`** — configure the configuration panels via JSON. Aliases by name (`sections`, `open`, `favorites`, `history`, `functions`), panel stacking via `{group: [...]}`, multiple panels side-by-side. Russian aliases (`Открытых`, `Разделов`, `Избранного`, `История`, `Функций`) are accepted and silently mapped to canonical English aliases.
- **`set-home-page`** — rewrite the home page: one or two columns, list of forms with height / visibility / role overrides.
- **`add-childObject`** — now requires the object file to exist on disk; otherwise the script fails with a hint to call `/meta-compile`, `/role-compile`, `/subsystem-compile` first. Previously `Configuration.xml` could end up referencing a missing file and the platform would silently refuse to load. The legacy mode (root XML lost while files survive) is preserved for the rare rollback scenario.

#### `cf-info`

- Configuration overview shows the panel layout (panel stacks within one side and side-by-side panels). With `-Section home-page` — full home page contents with layout and role overrides.

#### `cf-validate`

- Cross-references `Form` references in the home page and in default-form properties of configuration objects — broken links are now caught at validation time, not at load time.
- Platform 8.5 support — new compatibility-mode and interface-mode values plus the new XML header format. (Same upgrade in `cfe-validate`, `epf-validate`, `skd-validate`.)

## cfe-manage.md

### Local fix `2026-12-25` — guard against orphan interceptor modules and document base-config audit chain

- `cfe-patch-method.ps1` (v2.17): before creating or editing a module in generation mode, checks that the target object descriptor (`<TypeDir>/<Name>.xml`) and, for form modules, the form descriptor (`Forms/<Form>.xml`) exist in the extension; refuses with exit `1` and a `cfe-borrow.ps1` hint instead of writing an orphan `.bsl`.
- `docs/cfe-manage.md` §3: documented the read-only audit combination against a base configuration (`cfe-diff` + `cfe-borrow -Check -ConfigPath` + `cfe-patch-method -Check -ConfigPath` + `cfe-validate -ConfigPath`).

### Upstream sync 2026-12-16 (5d65818)

[`84ea5e1...5d65818`](https://github.com/Nikolay-Shirokov/cc-1c-skills/compare/84ea5e14e9dc...5d658188f1e9): `cfe-borrow` v1.69 → **v1.70**, `cfe-validate` v1.41 → **v1.43** (merge bases `168f10a` and `8b65398`; upstream did not touch either file in between).

- **Own objects are not borrowed ones** (4e08ea66). `cfe-borrow` splits the old `Test-ObjectBorrowed` into `Test-ObjectExists` (any element of the extension) and `Test-ObjectAdopted`. An explicit request for an object, subobject, form or constant that a `Native` element occupies fails before any write (`Fail-OwnObjectConflict`); an automatic dependency borrow of an object shell or a constant prints `[WARN]` and skips the own object; an automatic `CommonPicture`, `Enum` or `StyleItem` borrow skips an existing file silently. Subobject, form, parent, nested-subsystem and actualize lookups go by `Adopted`; names compare case-insensitively with Ё = Е; XML comments are skipped. `cfe-validate` no longer checks a `Native` subobject of a borrowed object as borrowed, and check 18 reports an own top-level object named like a source object.
- **Borrowed type extension** (3877219f). Check 18 verifies `MultiState` / `xr:ExtendedProperty` / `xr:ExtendValue` consistency, an empty or duplicated `ExtendValue`, and source types repeated in it (the `cfg:` prefix is normalized); an `ExtendedProperty` with only `CheckValue` / `NotifyValue` is accepted. The writer side is `meta-edit type+=` (see `meta-manage.md`).
- **Local deltas kept.** One conflict only: the referenced-style loop keeps the local `@(...)` snapshot and the platform-style skip and takes upstream's `Test-ObjectExists`. Every documented Configurator-shape deviation, `.dev.env` `NEW_OBJECT_POSITION`, Russian subobject kinds, missing-export failures and both local `cfe-validate` form checks stay. Python `cfe-borrow` / `cfe-validate`, upstream fixtures and test cases are not vendored.
- **Verified.** Local `cfe-borrow-regression.ps1` 23/23 and `vendored-drift.ps1` clean. All seven new or changed upstream `cfe-borrow` / `cfe-validate` cases pass on the merged scripts. The full upstream `cfe-borrow` and `cfe-validate` suites fail the same 56 and 12 cases before and after the merge; these are the documented local deviations.

### Local fix `2026-12-14` — extension compatibility and UUID mapping

`cfe-validate.ps1 -ConfigPath` (check 18) compares explicit `Version…` modes numerically. An extension mode above the base configuration's `CompatibilityMode` is an error. With `KeepMappingToExtendedConfigurationObjectsByIDs=false`, a different UUID for a same-name object or subobject raises a warning and property checks continue. Missing objects still fail validation. Keep this local change on the next upstream sync.

### Local feature `2026-12-07` — update/import extension sources from binary `.cfe` (`cfe-update-from-bin`)

Added clean-room local tool `tools/1c-cfe-manage/scripts/cfe-update-from-bin.ps1` (v1.0) to update existing extension XML sources (or import into a new directory) directly from a binary `.cfe` file without touching any working infobase:

- Unpacks `.cfe` via an isolated temporary file infobase in `%TEMP%` using sibling `1c-db-ops` scripts (`db-create` → `db-load-cf -NoApplyCheck` → `db-dump-xml`, supporting both `1cv8` and `ibcmd`), verified byte-for-byte identical to an infobase dump on 1C 8.3.27.2130.
- Enforces extension identity checks (`ObjectBelonging=Adopted` + `ConfigurationExtensionPurpose`, refuses overwriting a main configuration, checks `<Name>` and root `<Configuration uuid>` match unless `-Force`).
- Performs a SHA-256 diff (`-DryRun`, `-Json`), updates only changed files, deletes stale 1C metadata files/empty dirs (in `Plain` format strictly `<MetadataKind>.<Name>.*` / `Configuration.*`) while preserving non-1C files (`.git/`, `.gitignore`, `README*`, `notes.txt`, `report.html`, `docs/`), rolls back on failure with `WindowsFs.ps1` lock diagnostics, and runs optional post-update `cfe-validate.ps1`. Verified on 1C 8.3.27.2130 for both update and fresh import into an empty directory (with and without `-Extension`).

### Upstream sync 2026-12-03 (168f10a)

`cfe-borrow` v1.67 → **v1.69**, `cfe-validate` v1.37 → **v1.39**.

- **Borrowed predefined items** (bc2b8c5): borrowed catalogs inherit `CodeLength` / `CodeType` / `CodeAllowedLength`, and charts of characteristic types inherit `CodeLength` / `CodeAllowedLength`. `meta-edit add-predefined` supplies the corresponding object state and item markers (see `meta-manage.md`). New `cfe-validate` check 21 verifies that state, the explicit code properties and `ExtensionState` on items; `Test-ObjectAdopted` now also works without default roles.
- **Canonical property order** (168f10a): a repeated `-BorrowMainAttribute` pass inserts missing properties at their source-order positions instead of after `ExtendedConfigurationObject`; a second form of the same object no longer moves `Hierarchical` / `DescriptionLength`. Check 21 matches `Predefined` case-insensitively and points missing code properties to `meta-edit modify-property`.

Local deltas kept: every documented `cfe-borrow` Configurator-shape deviation, `.dev.env` `NEW_OBJECT_POSITION`, Russian subobject kinds and missing-export failures; both local `cfe-validate` form checks. Python `cfe-borrow` / `cfe-validate`, the upstream fixture tree, test-runner changes and `docs/1c-extension-spec.md` are not vendored. The four test-only commits in the range are therefore not shipped.

Verified on the merged files: upstream `catalog`, both new `cfe-validate` cases and `meta-edit/add-predefined-adopted` in both runtimes pass; local `cfe-borrow-regression.ps1` 19/19, `metadata-tools-regression.ps1 -Filter meta-edit*` 14/14 and `python-ports-regression.py --filter meta-edit*` 9/9.

### Upstream sync 2026-12-01 (8656a98, three PowerShell scripts)

`cfe-borrow` v1.63 → **v1.67**, `cfe-patch-method` v2.16 → **v2.17**, and `subsystem-edit` receives upstream v1.31 (downstream **v1.32**, because that number was already used by the local validator-launch fix).

- **Nested subsystems** (161f007, 1b56d16, ac5a3df): `cfe-borrow -Object Subsystem.A.Subsystem.B` (or the one-level shorthand `Subsystem.A.B`) borrows the chain at any depth, registers every parent and writes an empty `<Content/>` plus the `CommandInterface` / `Extended` property state from format 2.19. Re-borrow is idempotent. `-Check` / `-Actualize` discover nested adopted subsystems, follow source renames by UUID in parent-first batch order, update parent registrations and full path references in extension XML, and repair old subsystem shells. A duplicate source link or a move between parents is refused.
- **File EOL** (161f007): `Build-PropertyStateXml` in both `cfe-borrow` and `cfe-patch-method` joins lines with the target file's EOL instead of `Environment.NewLine`.
- **Single regex replacement** (8656a98): form rename and subsystem canon migration use an instance `Regex.Replace(..., count=1)`; the static overload's fourth argument is `RegexOptions`, not a replacement count.
- **`subsystem-edit`** (76a6c6e): `add-content` creates a missing `<Content>` as the last `Properties` child; `remove-content` without `<Content>` warns for every absent item and does not fail.

Local deltas kept: all documented `cfe-borrow` Configurator-shape deviations, `.dev.env` `NEW_OBJECT_POSITION`, Russian subobject kinds and missing-export failures; the `.dev.env` `SUPPORT_GUARD`, sibling-validator path / refusal / exit propagation and `-ExecutionPolicy Bypass` in `subsystem-edit`. Python changes and the upstream fixture tree are not vendored: this distribution has no Python ports of these three tools.

Verified on the merged files: local `cfe-borrow-regression.ps1` 19/19, subsystem cases of `metadata-tools-regression.ps1` 2/2, `vendored-drift.ps1` 80 families / 581 copies with no undeclared drift or order violations; upstream PowerShell cases against the merged scripts: nested subsystems 9/9 (including the related `cfe-validate` case), `subsystem-edit/add-content-no-content` 1/1 and `cfe-patch-method/module-created-flag` 1/1.

### Local fix `2026-11-29` — nested validator runs pass `-ExecutionPolicy Bypass`

`cfe-transfer` v1.61 → **v1.62**: the four staged-validator launches (package, template and the two object/form validator calls) now carry `-ExecutionPolicy Bypass`, like the other tools since the `2026-11-25` fix under cf-manage.md. `cfe-transfer` was vendored after that fix, so the static case of `tools/tests/metadata-tools-regression.ps1` failed on it. The run examples of `cfe-transfer`, `hygiene-check`, `form-decompile`, `meta-decompile` and `mxl-render`, also added after it, carry the flag too.

### Upstream sync 2026-11-27 (29a3a9e)

`cfe-diff` v1.8 → **v2.2**, `cfe-patch-method` v2.14 → **v2.16**, new **`cfe-transfer` v1.61**; `cfe-borrow` v1.63 comment-only refresh; `cfe-init` and `cfe-validate` unchanged.

- **`cfe-transfer` v1.61** (574fb730, 29a3a9e4): dedicated check-and-transfer tool split out of `cfe-diff` Mode B. `-Mode check` compares extension changes against the main configuration (multiple extensions / folder supported, `-Name`, `-Expand`, `-IncludeDefaultRoles`, `-Limit`/`-Offset`, `-OutFile`). `-Mode transfer` transfers remaining `&ИзменениеИКонтроль` / `&Перед` / `&После` / `&Вместо` interceptors, own methods, form edits, borrowed-object metadata/predefined items, and own extension objects (modules, commands, enums, constants, defined types, catalogs, documents, registers, processors, reports, subscriptions, scheduled jobs, roles, etc.), staging and validating each written form/object/template/XDTO before committing, honouring temporary markers (`// Временно:`, `// Не переносить:`) and `.v8-project.json` `devPrefix` / `cfeTransfer` rules, and warning when stored data is not migrated.
- **`cfe-diff` v2.2**: focused solely on what the extension changes (`-ExtensionPath`, `-Name`, `-Expand`, `-Limit`/`-Offset`, `-OutFile`; no `-ConfigPath`/`-Mode`). Shows own methods and subobjects per file, borrowed-form diffs vs `BaseForm` (`+`, `~`, `>`), subsystem composition, and collapsed unchanged borrowed objects.
- **`cfe-patch-method` v2.16**: case-sensitive line comparison during resync (`-ceq`/`-cne`), in-place absorbed replacements no longer flagged as conflicts, parenthesized `Or`/`Или` in effective preprocessor conditions, stricter `#If`/`#Else`/`#EndIf` matching.

Local deltas applied to `cfe-transfer`: `.dev.env` `SUPPORT_GUARD` and `NEW_OBJECT_POSITION` take precedence over `.v8-project.json`, `Get-SupportInfo` fails closed on unreadable `Ext/ParentConfigurations.bin`, sibling validators resolve under the downstream `1c-*` directories (`1c-form-validate`, `1c-meta-validate`, `1c-role-validate`, `1c-subsystem-manage`, `1c-xdto-manage`, `1c-mxl-validate`, `1c-skd-validate`) and launch `pwsh` on non-Windows hosts.

### Upstream sync 2026-11-17 (4fc37e1)

`cfe-borrow` v1.59 → **v1.63**, `cfe-validate` v1.34 → **v1.37**. `cfe-diff`, `cfe-init` and `cfe-patch-method` did not change. `-Actualize` here refreshes borrowed properties; it is not `cfe-patch-method -Actualize`.

- **Re-borrow updates in place** (7639c65a and the review fixes through fc7637cf): repeating `-Object`, or `-Actualize` with an empty `-Object`, writes declared properties and `ExtendedConfigurationObject` on the same uuid. Properties the extension does not declare are not added. A different uuid is reported and not rebound. A zero link is a missing link, not a recreate. Enum values and subconto kinds are included. `Autofill` of a borrowed form's command bar follows the source.
- **`-Check`** compares and writes nothing. `-Check` and `-Actualize` cannot be combined with each other or with `-Module` / `-BorrowMainAttribute`.
- **`cfe-validate`**: declared properties of a borrowed object and their control mode; `Type` in `Extended` mode is compared as controlled; a duplicate link is reported once; numbering without a numerator.

Local deltas kept: a missing style or type export still fails the call before the act report; `FieldSelectionBackColor`, `ReportGroup1BackColor` and `ReportGroup2BackColor` stay platform styles; no empty `Module.bsl` and no check-11 warning for a borrowed form; `RenderOnly` does not borrow styles. The 2026-11-06 column and `cfg:AnyIBRef` behaviour below is unchanged.

### Local fix 2026-11-06 — a borrowed form follows Configurator on columns, ref types and missing source files

`cfe-borrow` v1.58 → **v1.59**, `cfe-validate` v1.33 → **v1.34** (support ticket 9a17951b). In `-BorrowMainAttribute Form` a tabular section keeps only the columns a form path names, including `CurrentData`; a section named without a column is still borrowed whole. A composite type made only of references is written as `cfg:AnyIBRef` and those objects are not borrowed. `<FunctionalOptions>` are dropped from `AdditionalColumns` columns. A style file or a type's object missing from the export fails the call and is listed; the reference stays. A form borrowed without `-BorrowMainAttribute` warns that the data paths were removed. Check 12 treats `FieldSelectionBackColor`, `ReportGroup1BackColor` and `ReportGroup2BackColor` as platform styles. Pinned by `tools/tests/cfe-borrow-regression.ps1`.

### Upstream sync 2026-11-01 (2e75b0f)

Versions: `cfe-borrow` v1.12 → **v1.58**, `cfe-validate` v1.5 → **v1.33**, `cfe-patch-method` v2.5 → **v2.14**, `cfe-diff` v1.0 → **v1.8**, `cfe-init` v1.2 → **v1.13**. `cfe-diff`, `cfe-init` and `cfe-patch-method` had no local delta and were taken as is; `cfe-borrow` was rebuilt on upstream HEAD with the local deltas re-applied; `cfe-validate` is upstream HEAD plus its two local hunks. No sibling calls, Designer launches or `.v8-project.json` reads besides `newObjectPosition` (now `.dev.env` first). Every script got `[CmdletBinding(PositionalBinding=$false)]`.

Behaviour that changes for the agent:

- **Shells load** (8925bd58, 902b643a): `<ChildObjects/>` for data processors, reports, document journals, HTTP / web services, subsystems and the other container kinds; full generated-type sets (`Characteristic` of a chart of characteristic types, chart-of-accounts and calculation-type sets, `Manager` of sequences, filter criteria, settings storages, integration services, WS references).
- **Re-borrow never rewrites** an already borrowed object (8fe727e3); `-Module ObjectModule,ManagerModule,…|None` creates empty modules with their `PropertyState` mark (format 2.19+); merges insert only into the object's own `ChildObjects` (b5662a38). The form `PropertyState` (`Form` / `Extended`) is now written from 2.19 only — the platform drops it below.
- **`-BorrowMainAttribute` is generalized** (d3ea8262, e570ee84, 3fafa099, 83bb5b6f, a424e9cd, c9272cf7, c0e20f75, ecd6010c, 53ee51a3): the source main attribute is copied whole (`Объект`, `Список`, `Запись`, … with `UseAlways` / `Columns`), attributes come from the object in its type, the dynamic-list query text counts as a reference, deep paths borrow each target object with its sub-attribute, standard-field properties are carried, `NumberPeriodicity` is not (otherwise `/UpdateDBCfg` fails), list fields get `~` when the list does not resolve in the extension. The value is now required (03161e1c).
- **Common forms** are borrowed with their content (fdd3bfa4); `cfe-patch-method` accepts `CommonForm.X` (11307082), `cfe-diff` sees its interceptors (d070d65c).
- **Subobjects without a form** (a67314ec): `Type.Name.<Kind>.<Name>` for `Attribute`, `TabularSection` (no columns), `Dimension`, `Resource`, `AddressingAttribute`, `AccountingFlag`, and `TabularSection.T.Attribute.A`. The whole batch is resolved before anything is written; a refusal names the missing child (`Attribute 'X' not found in Document.Y. Extension not changed`).
- **Form body**: element pictures are copied as files (65106509), the `<Form>` / `BaseForm` tag carries the extension's version (53c1d59e), properties naming a form attribute are dropped, conditional appearance is copied.
- **`cfe-validate`**: 13 → 19 checks — GeneratedType completeness and own objects / subobjects the platform will not add (9, 10), `AdditionalColumns` without a section (12), data paths of every extension form against the extension's objects (14), default roles with rights on borrowed objects (15), module / `PropertyState` agreement (16), format-version agreement (17), comparison with the source configuration via the new `-ConfigPath` (18), references to objects missing from the extension (19). A borrowed element without `ExtendedConfigurationObject` is now one summarized warning.
- **`cfe-patch-method -Check`**: the platform's comparison rule (case and inter-token whitespace count, blank lines and indentation do not), parameter-count drift, marker lines with trailing comments, English BSL (533dd0de, d4832ce3, 1b2c9388, 9b1bf22e). **`cfe-diff`** knows `HTTPService`, `WebService`, `XDTOPackage`, `Style`, `WSReference`, `Bot` (a0a91a4e). **`cfe-init`** takes the default language (name, UUID, `LanguageCode`) from the base configuration (39d3a8f4).

Local deltas re-applied: `<RegisterRecords/>` on a borrowed document; no empty `Module.bsl` for a borrowed form (object or common) and no check-11 warning for it; check 12 reports a missing `CommonPicture` / non-platform `StyleItem` as an ERROR; `-BorrowMainAttribute Only`; an unknown `style:` reference is stripped (now also scanned in the `AutoCommandBar` and form properties); Russian kind segments (`Реквизит`, `ТабличнаяЧасть`, …); `NEW_OBJECT_POSITION` from `.dev.env` (cfe-borrow now honours it in the extension's `ChildObjects`, default `end` as before). The `BaseForm` multi-line rule (10-01), the link encoder (10-28) and `Detect-FormatVersion` (10-18) equal upstream now.

Deliberate deviations from upstream, each checked on 8.3.27.2130 by loading into a throwaway file infobase (`/LoadConfigFromFiles -Extension`, `/UpdateDBCfg`, `/CheckCanApplyConfigurationExtensions`, then `/DumpConfigToFiles` and a diff):

- **Element `CommandSet`** (ticket 2b392369, against 0737a795 / fdd3bfa4): kept with its `ExcludedCommand` list while the element keeps its `DataPath` — the round-trip dump keeps it. The 10-19 rule "always keep" was narrowed: in a skeleton form the table loses its binding, and the platform rejects its `Add` / `Copy` («Неверное имя команды элемента формы»), so an unbound element's set is dropped whole, as upstream does.
- **`<Type>` layout**: borrowed attributes and columns keep the source line layout — byte-equal to the round-trip dump; upstream writes `<Type>` on one line.
- **`Only`**: the copied main attribute loses `UseAlways` / `Columns` (they name attributes `Only` does not borrow); a main-attribute object other than the owner is borrowed as a shell.

Tests: `tools/tests/cfe-borrow-regression.ps1` 13 → 18 cases (re-borrow and `-Module`, merge into the own `ChildObjects`, data-processor and chart-of-characteristic-types shells, `.dev.env` `byName`; the CommandSet case now covers both bound and unbound tables). Fixture updates: the extension shell `Catalog.Zeta` got its full generated-type set (the new check 9 flagged it), the base form's table is bound to `Объект.Tovary` (a table without `DataPath` cannot exclude `Add` / `Copy`), `DataProcessor.Obrabotka` and `ChartOfCharacteristicTypes.VidySvoystv` were added. Two assertions follow upstream text: the subobject refusal message and the multi-line main-attribute `<Type>`.

### Local fix `2026-10-28` — choice-parameter and type-link paths

`cfe-borrow` v1.11 → **v1.12** (GitHub issue 33, platform 8.3.27): a borrowed form kept readable `ChoiceParameterLinks` / `TypeLink` paths (`Объект.<Attribute>`, `Items.<Table>.CurrentData.<Field>`). The platform rejects the load with «Неверный путь к полю» when that attribute is not borrowed. The link encoder from upstream `cfe-borrow` is now applied to both the form and `BaseForm`. A borrowed attribute stays readable (`All`, or `Form` when the form references it). Anything else is written as the source form's link code: `<source main id>/0:<uuid>`, a standard-field code, or the source main-attribute id alone when the main attribute is borrowed but the target is not. The extension's own main-attribute id `1000001` is not used. A path that cannot be coded is removed, with a warning. The rest of the local borrow behaviour is unchanged. Pinned by `tools/tests/cfe-borrow-regression.ps1`.

### Local fix `2026-10-19` — an element `CommandSet` keeps its `ExcludedCommand` list

`cfe-borrow` v1.10 → **v1.11** (support ticket 2b392369, an addition to 4e6f4e67): `Borrow-Form` removed every `ExcludedCommand` inside `ChildItems`, so an element whose base form excludes standard commands (a tabular-section table without `Add` / `Copy`) got an empty `<CommandSet></CommandSet>` in the form and in `BaseForm`. Configurator keeps the element's `CommandSet` with its `ExcludedCommand` list in both parts and drops an empty one on load, so the check dump after a partial load differed from the source directory. The element `CommandSet` is now copied as is. Pinned by `tools/tests/cfe-borrow-regression.ps1`.

### Local fix `2026-10-18` — borrowing follows Configurator 2.20

`cfe-borrow` v1.9 → **v1.10**, `cfe-validate` v1.4 → **v1.5** (support ticket 4e6f4e67):

- A borrowed form's `Forms/<Form>.xml` gets the `InternalInfo` `PropertyState` (`Form` / `Extended`) instead of an empty `<InternalInfo/>`.
- `CommandSet` no longer ends the form-property copy: it, its `ExcludedCommand` list and every property after it up to `AutoCommandBar` reach the form and `BaseForm`.
- One attribute (`Type.Name.Attribute.A`) or one tabular-section column (`Type.Name.TabularSection.T.Attribute.A`) can be borrowed: source uuid, source `<Type>`, type objects as shells, no cascade. `-BorrowMainAttribute Only` adds the form attribute `Объект` without the cascade and strips the data paths in both parts.
- A new extension `ChildObjects` entry is appended to the end of its type group instead of being sorted by name. `cf-edit` / `meta-compile` keep the by-name order (APK:1108) for the main configuration.
- No empty `Ext/Form/Module.bsl` for a borrowed form; an existing module is kept.
- A borrowed `Document` gets an empty `<RegisterRecords/>`.
- `cfe-validate` check 12 reports an unborrowed `CommonPicture` or a `StyleItem` outside the platform style list as an error (the form will not load with `Configuration.xml`); check 11 no longer warns about a borrowed form without `Module.bsl`. `cfe-borrow` borrows a referenced style item when the source file exists, and strips a `style:` reference that is neither borrowed nor a platform style item.
- `Detect-FormatVersion` takes the string length after reading. A short UTF-8 `Configuration.xml` with Cyrillic no longer throws on `Substring` (file length is bytes).

Pinned by `tools/tests/cfe-borrow-regression.ps1`.

### Local fix `2026-10-01` — `BaseForm` keeps multi-line texts

`cfe-borrow` shifted every line of the borrowed `AutoCommandBar` / `ChildItems` one tab deeper for `BaseForm`, including the continuation line of a multi-line `v8:content`, so the copy of the base form no longer matched the configuration (support ticket bc42b89c). Only line breaks between two tags are indentation now; the texts keep their bytes.

### Recent Additions (upstream sync `2026-07-30`)

The PowerShell scripts under `tools/1c-cfe-manage/scripts/` were refreshed from [Nikolay-Shirokov/cc-1c-skills](https://github.com/Nikolay-Shirokov/cc-1c-skills). Highlights of this sync (previous base: late May 2026):

#### `cfe-patch-method` — v1.1 → v2.5, the biggest change in this group

- **Source-aware generation**: the original method is read from the source configuration (`-ConfigPath`, auto-detectable via `.dev.env` `EXPORT_PATH`), so the interceptor gets the real signature, context directive and — for `ModificationAndControl` — the full original body. `ModulePath` may now be a path to the source `.bsl` instead of a logical name.
- **`Instead` (`&Вместо`)** interceptor type with a `ПродолжитьВызов(...)` scaffold; works for functions too.
- **Drift control** — `-Check` / `-Actualize` over controlled (`&ИзменениеИКонтроль`) methods, extension-wide or narrowed to a module / method. Re-applies your `#Вставка` / `#Удаление` edits onto a changed vendor original, reports what moved, what conflicted and what the vendor has already adopted. Conflicts land in a merge workspace with anchored `conflict.md` files instead of being lost. **Run `-Check` after every vendor update** — the platform never reports this drift itself.
- Repeated interception of an already patched method is skipped instead of duplicated.

Full description in section 4 above.

#### `cfe-borrow` — borrowing forms now matches Configurator output

- The borrowed form gets the **complete `ChildItems` tree** (not the previously empty skeleton). Loadable into the target base without manual XML fixes for complex ERP forms.
- **Dependencies are auto-borrowed**: shared pictures, style elements, enums, and enum values used by the borrowed form. No more cascade of "object not found" errors after the first load.
- `DataPath`, `Events`, `TitleDataPath`, `TypeLink`, `CommandName` are stripped from the borrowed form (these caused "invalid data path" / "event not loaded" errors on real ERP forms, also for command-bar buttons).
- Form-level properties (`AutoTitle`, `WindowOpeningMode`, …) are preserved both in the main section and in `BaseForm`.
- **`-BorrowMainAttribute`** (`Form` or `All`) — borrows the form's main attribute (`Object`) and transitively all its attributes, tabular sections, and dependent types. Closes the manual-collection workflow when adding an attribute to a borrowed form.

#### `cfe-validate`

- New checks for borrowed-form structure, their dependencies (shared pictures, style elements, enums), and the extension's own subobjects (attributes, tabular sections, enum values, forms).
- False positives removed: `DataPath` / `TitleDataPath` inside `BaseForm` are correct (Configurator emits them); the extension's own subobjects (own attributes, own enum values) are no longer validated as borrowed.

#### `cfe-init`

- Interface mode and compatibility mode are inherited from the base configuration (resolved via `-ConfigPath`). The extension matches the base's behaviour by default.

#### Vendor support

An extension is the **default answer** when a typical object on vendor support needs a change: support state stays untouched and vendor updates keep flowing. The mutating tools of this skill now enforce that — they refuse to edit a locked object directly and point here. See [support-manage.md](support-manage.md).

## db-manage.md

### Local fix `2026-12-29` — session unlock code (`-UnlockCode` / `IB_UNLOCK_CODE`) and redaction

- **All `1c-db-ops` `db-*.ps1`, `db-fetch.ps1`, `epf-build.ps1`, `epf-dump.ps1`, `stub-db-create.ps1`, `install-files-update.ps1`** (and `1c-repository-manage` `repo-ops.ps1`; COM-19326): added `-UnlockCode` and matching-infobase `.dev.env` `IB_UNLOCK_CODE` lookup via `tools/_common/DevEnv.ps1` (`Find-1CDevEnvForInfoBase`, `Split-1CUnlockCodeFromArgs`, `Resolve-1CUnlockCode`, `Protect-1CSecretText`), aligned with DSH priority (`-UnlockCode` > matching `.dev.env` `IB_UNLOCK_CODE` > single `/UC` in `-AdditionalV8Arguments` / `PLATFORM_ARGS`) and strict two-base isolation. Eliminated false refusal of a single valid `/UC` in `-AdditionalV8Arguments` / `PLATFORM_ARGS` while rejecting missing `/UC` values, duplicate `/UC` in extra arguments, and source conflicts with a `-UnlockCode` hint and no raw argument echo. `/UC` is emitted once only to `1cv8.exe` processes opening an existing target infobase (never `ibcmd`, `CREATEINFOBASE`, temp stub bases, or `epf-build` source-check stubs), preserves spaces and doubled 1C quotes (`""`), and is masked across command previews, `/Out` logs, platform output, errors and JSON metadata.

### Local fix `2026-12-29` — staged binary output and `db-cfe-admin create` / actual applied status

- **`db-dump-cf` v1.26 → v1.27, `db-dump-dt` v1.25 → v1.26** (and `epf-build` v1.32 → **v1.33** below; COM-17775): binary output (CF, CFE, DT, EPF, ERF) is now written to a fresh staging file beside `-OutputFile` (`New-StagedOutput`) and published atomically (`Publish-StagedOutput`, same-volume `File.Replace` / `File.Move` with `WindowsFs.ps1` lock retry/diagnostics) only after exit 0 (plus `/DumpResult` 0 on `1cv8`) and a verified non-empty file (`Get-StagedOutputError`). An exit-0 run that produces no file or a 0-byte file exits 1 and never accepts a stale pre-existing file; failures leave the last known-good file untouched (on partial `File.Replace` failure such as Win32 1177, `_prev.bak` is restored to `-OutputFile`, or if restore fails the staging directory is preserved and its backup path is printed); rebuilding identical content succeeds. All three helpers are registered in `tools/tests/vendored-drift.registry.json`.
- **`db-cfe-admin` v1.11 → v1.12** (COM-13419): added `-Command create` (`ibcmd infobase config extension create`, optional `-NamePrefix`, `-Purpose`, `-DryRun`, file infobase only) with strict pre-check (leaves an already existing extension untouched and reports «уже существует») and post-check re-read (refuses exit 0 if the extension is absent after `create`, reports «применение не проверялось» without claiming apply state); added actual apply verification (`-Command check -Checks applied` and `-Command list -CheckApplied`) comparing loaded editable extension vs applied database extension (`ibcmd config save` vs `--db`, or `1cv8 /DumpCfg` vs `/DumpDBCfg`, recognizing language-independent `ConfigCAS/0{40}` for never-applied extensions without broad false-positive error words and never trusting exit code 0 alone) to distinguish «загружено, но не применено» from «применено»; `delete` now also checks `/DumpResult` errors.

### Local fix `2026-12-19` — `-Format` on platform 8.5.4+

`db-dump-xml` v1.32 → **v1.33**, `db-load-xml` v1.47 → **v1.48**, `db-load-git` v1.45 → **v1.46**. Platform 8.5.4 removed `-format` from `/DumpConfigToFiles` and `/LoadConfigFromFiles` together with the flat format ([1C release notes](https://dl04.1c.ru/content/Platform/8_5_4_2072/1cv8upd_8_5_4_2072.htm)). The [onec-ops](https://github.com/guesto/onec-ops/blob/v1.2.0/docs/v0.12.1.md) author saw 8.5.4.2072 ignore `-Format Plain` and write a hierarchical dump with exit code 0. The three scripts now read the build from the platform path: on 8.5.4+ they do not pass the key and refuse `Plain` before any launch. Earlier builds, and a path without a build number, keep the previous command line. `epf-dump` is unchanged: the release notes do not list `/DumpExternalDataProcessorOrReportToFiles`. Checked with a fake platform only; 8.5.4 is not installed here.

### Upstream sync 2026-12-16 (5d65818) — `db-create` under `ibcmd`

[`84ea5e1...5d65818`](https://github.com/Nikolay-Shirokov/cc-1c-skills/compare/84ea5e14e9dc...5d658188f1e9): `db-create` v1.25 → **v1.28** (upstream numbering; the deferred `secret://` resolver of upstream v1.26 is still not taken, see "Upstream review 2026-12-08" below).

- Creating from a `.cf` through `ibcmd` passes `--load … --apply --force`, so the configuration is applied without a confirmation prompt (22d1903c). A `.dt` restore is unchanged.
- `-AddToList` / `-ListName` are `1cv8`-only: under `ibcmd` they print `[WARN]` and the base is still created (4698330a). `-ListName` alone implies `-AddToList` (5d658188). The guide table in `db-manage.md` says so.
- Local deltas kept: `.dev.env` precedence, argument validation, masking, `CreateDirectory` temp dir. Upstream `db-create` cases (32) pass on the merged script; local `db-tools-regression.ps1` 34/34.

### Upstream sync 2026-12-15 (84ea5e1) — database details

[`17c3b52...84ea5e1`](https://github.com/Nikolay-Shirokov/cc-1c-skills/compare/17c3b527ae63...84ea5e14e9dc) changes only the `db-list` guide. Part 1 now masks non-empty database and repository passwords with `***` when showing details, including repositories of extensions. The server example omits the optional password.

The `secret://` resolver remains deferred (see "Upstream review 2026-12-08" below). Local launchers treat these strings as literal passwords, so the same masking applies. The registry format, `.dev.env` precedence and script merge bases stay unchanged.

### Upstream sync 2026-12-13 (abc5c3d) — extension updates

Reviewed all five commits in [`6083b02...abc5c3d`](https://github.com/Nikolay-Shirokov/cc-1c-skills/compare/6083b0202bde...abc5c3dcb68b). The next merge base is `abc5c3dcb68b3b22554c7e837ce014f7b6528c0c` for the following four PowerShell scripts only. The other pins in `NOTICE.md` stay unchanged.

- `db-load-xml` v1.47 and `db-load-git` v1.45 keep the extension name on `-UpdateDB`. Designer updates extensions in separate runs. `ibcmd config apply` receives `--extension`. XML full loads validate the source set before loading all extensions. `ibcmd` imports each one by name. A Git import can run the requested applicability check even without an update.
- `db-update` v1.37 enumerates installed extensions for `-AllExtensions` on both engines and updates each by name. An empty list ends the run. Explicit and additional arguments cannot supply competing scopes.
- `db-load-cf` v1.34 and the three scripts above distinguish a successful update from a clean applicability check. A strict check failure sets the final exit code after the remaining updates. An update failure stops the run.
- **Local deltas retained.** `.dev.env`, repository credentials, redaction, direct platform arguments, `/DumpResult` for every Designer launch, silent rejection handling, `-Dynamic` aliases and `-SessionTerminate` stay in place. `-ApplyCheck` remains opt-in and fails on refusal. `/update1cbase` keeps its separate gate before the update. The deferred credential resolver and `secureCommandLine` remain excluded. This distribution uses only the PowerShell ports of these commands.
- **Regression coverage.** `tools/tests/db-tools-regression.ps1` exercises both launchers with a fake platform. `tools/tests/vendored-drift.ps1` now compares `Invoke-UpdateRun` in both loaders.

### Upstream review 2026-12-08 (6083b02) — nothing taken

Reviewed [`8b65398...6083b02`](https://github.com/Nikolay-Shirokov/cc-1c-skills/compare/8b65398b6966...6083b0202bde) (28 commits). No vendored file changed. The merge base of the `db-*`, `epf-*` and `web-publish` PowerShell scripts stays `4fc37e1`.

- **Deferred until a product decision: `secret://` password references** (a493a61, d638c36, d60c58f, 2a81a19, 6083b02; upstream `db-cfe-admin` v1.16, `db-dump-cf` v1.31, `db-load-git` v1.44, `db-update` v1.36, `epf-build` v1.37, `web-publish` v1.21). Upstream copies a resolver of about 510 lines into every launcher. It resolves `secret://env/NAME` and provider commands that the user registers in `%APPDATA%\cc-1c-skills\secrets.json` (or the file named by `CC_1C_SKILLS_SECRETS_CONFIG`). It applies to the infobase password (`-Password`) and to the repository password (a parameter or a `.v8-project.json` record), and a reference in a user name is refused. In this ruleset the credentials live in `.dev.env` (`IB_PASSWORD`, `REPOSITORY_PASSWORD`). `/update1cbase`, MCP servers and DSH pass them to the platform by themselves. If only the vendored scripts resolved references, those other paths would send a reference to the platform as a literal password. Take the resolver only together with a change of the credentials model across the ruleset and DSH. The resolver is self-contained and has one or two call sites per script, so deferring it does not make the later merge harder.
- **Not applicable: the ANSI `/@`-file encoding fix** (6083b02). It changes `secureCommandLine`, which this distribution does not ship: the launchers pass direct arguments (see `skd-manage.md` → "Upstream sync 2026-11-30").
- **Not vendored:**
  - `web-test`: parallel `--session`, the OS-clipboard lock, `WEB_TEST_USER` / `WEB_TEST_PASSWORD` and `secret://`;
  - `db-repo`: repository work belongs to `1c-repository-manage`;
  - the Python ports of `db-*`, `epf-*` and `web-publish`;
  - the `webTest` record in the `db-list` docs, upstream tests and docs.

### Local feature `2026-12-07` — isolated infobase snapshot in `.build/` (`db-fetch`)

Added clean-room local tool `tools/1c-db-ops/scripts/db-fetch.ps1` (v1.0) to dump a read-only infobase snapshot into an isolated `.build/snapshots/...` directory without modifying working sources or Git status (for safe diffing and DSH AI-Merge `/merge1c`):

- Delegates export to sibling `db-dump-xml.ps1` (`1cv8` and `ibcmd`, file and server infobases, explicit flags or `.dev.env` fallback; never silently pulls `EXTENSION_NAME` for main fetches).
- Stages full/partial dumps in `.build/.staging-<id>` and swaps atomically into `.build/snapshots/cf` (or `cfe/<Extension>`, `cfe-all`, or `<SnapshotName>/...`) via `WindowsFs.ps1`, with optional `-Incremental` (`-Mode Changes`) refresh when a snapshot `ConfigDumpInfo.xml` exists; post-swap `.old-*` cleanup failures degrade to a warning without discarding published metadata.
- Refuses any overlap with working source directories (`EXPORT_PATH`, `EXTENSIONS_PATH`, `configSrc`), file infobase, `.git`, or symlinks; auto-creates `.build/.gitignore` (`*`); writes metadata sidecars (`.build/snapshot-meta.json` and `<target>.meta.json`) outside the XML dump tree and supports `-Json` output.

### Local fix `2026-12-07` — spaced / bracketed file-IB paths and Windows lock diagnostics

Hardening across `1c-db-ops` (`db-create`, `db-load-xml`, `db-dump-xml`, `db-update`, `db-dump-cf`, `db-load-cf`, `db-dump-dt`, `db-load-dt`, `db-load-git`, `db-cfe-admin`, `db-run`, `install-files-update`) and the shared helper `tools/_common/WindowsFs.ps1`:

- **Path & quoting hardening:** `ConvertTo-CleanPath` strips multiple trailing separators (`while`), unwraps bare `File="..."` / `File=...;` wrappers for `-InfoBasePath` / `INFOBASE_PATH` / `-TempBasePath` (refusing compound connection strings), and rejects quotes in server/ref/URL values. `Invoke-PlatformProcess` formats `ibcmd` arguments with Windows CRT `CommandLineToArgvW` backslash-and-quote escaping. `db-load-dt` doubles quotes inside `/UC` and redacts `-UnlockCode`; `db-run` resolves relative `-Execute`.
- **Wildcard-safe filesystem ops (`[brackets]`):** switched `Test-Path`, `Get-Content`, `Get-ChildItem`, `Remove-Item`, `Push-Location` to `-LiteralPath` and `New-Item -ItemType Directory` to `[System.IO.Directory]::CreateDirectory(...)` across the `db-*` / `epf-*` / `web-publish` families so infobase and source paths containing `[...]` with spaces and Cyrillic no longer trigger false missing-IB / missing-output failures.
- **Windows lock diagnostics (`WindowsFs.ps1`):** added bounded retries on Win32 lock codes (`5`, `32`, `33`, `145`) and Restart Manager (`rstrtmgr.dll`) + `Win32_Process` locking-process diagnostics (naming operation, path(s), Win32 error, locking process + PID, and next steps) for directory/file copy/move/remove (`db-dump-xml` `Copy-TreeOver`, `install-files-update`), plus lock-holder hints on failed platform runs.

### Local fix `2026-11-25` — `db-update -SessionTerminate`

`db-update` v1.31, local: the script could not end open sessions. `-AdditionalV8Arguments '-SessionTerminate','force'` lands at the end of the command line, after `/Out` and `/DumpResult`, where the platform ignores it, so the update failed with the exclusive-lock error whenever any session was open. New `-SessionTerminate disable|prompt|force`: for `1cv8` it is emitted right after `/UpdateDBCfg` and its `-Dynamic…` option (`/UpdateDBCfg -Dynamic+ -SessionTerminate force`, the form `/update1cbase` uses), for `ibcmd` as `--session-terminate=<mode>` (the `config apply` key `/deploy-and-test` uses). Both spellings are also in the owned-key lists, so passing them through the additional-argument parameters is refused with a hint to the new parameter. `/update1cbase` Step 3b still runs Designer directly and is unchanged. Pinned by `tools/tests/db-tools-regression.ps1` (the fake platform records the command line).

### Upstream sync 2026-11-17 (4fc37e1)

`db-cfe-admin` v1.8 → **v1.11**, `db-create` v1.21 → **v1.25**, `db-dump-cf` v1.23 → **v1.26**, `db-dump-dt` v1.22 → **v1.25**, `db-dump-xml` v1.29 → **v1.32**, `db-load-cf` v1.25 → **v1.28**, `db-load-dt` v1.23 → **v1.26**, `db-load-git` v1.36 → **v1.39**, `db-load-xml` v1.38 → **v1.41**, `db-run` v1.16 → **v1.18**, `db-update` v1.28 → **v1.31**. `install-files-update.ps1` was not touched. No `db-*.py` is vendored, so the POSIX half of the quoting fix is not in this tree. `db-repo` was not vendored.

- **A quote inside a free value is doubled** (49401038, ea3a0c4c): `/N`, `/P`, repository user and password, and a comment line. 1C reads `""` inside a quoted value; a lone quote truncates the rest and the process still exits 0 (upstream measured on 8.3.20 / 8.3.24 / 8.3.27). A backslash is not an escape.
- **An extra argument that contains a space is quoted** (`ConvertTo-QuotedIfNeeded`, ade8ba78) on every 1cv8 launch in the family. `v8args` / `ibcmdargs` stay one string.
- **Secret redaction is longest-first** and covers the raw value and the doubled-quote form. `-Unique` is not used: it folds case and can drop a longer secret.

Local deltas kept: `/DumpResult` on the Designer batch launches; the apply-check user and password are still passed when `$StrictLog -or $ApplyCheck`.

### Upstream sync 2026-11-01 (2e75b0f)

Scripts under `tools/1c-db-ops/scripts/` refreshed from upstream `2e75b0f`: `db-create` v1.10 → **v1.21**, `db-dump-cf` v1.12 → **v1.23**, `db-dump-dt` v1.11 → **v1.22**, `db-dump-xml` v1.14 → **v1.29**, `db-load-cf` v1.13 → **v1.25**, `db-load-dt` v1.12 → **v1.23**, `db-load-git` v1.18 → **v1.36**, `db-load-xml` v1.19 → **v1.38**, `db-run` v1.7 → **v1.16**, `db-update` v1.14 → **v1.28**; new **`db-cfe-admin` v1.8** (section 11). `install-files-update.ps1` is our own tool and was not touched.

Behaviour changes:

- **No false exit 0** (eb1796ef): a top-level `trap { …; exit 1 }` — an unhandled error inside `try/finally` used to end the script with code 0 and no platform run (reproduced on PS 5.1).
- **No hang on 8.5** (ff894f29, 1c04962b, 3d54652b): the platform is started by a small C# `PlatformProcess` with an explicit inherited-handle list, so `crashpad_handler` cannot hold the caller's pipe; `Process.Start` fallback when `Add-Type` is blocked.
- **Load mode from the list** (989f4c55): `db-load-xml -Files` / `-ListFile` without `-Mode` is a partial load on 1cv8 too (it was `Full` and replaced the whole configuration). `db-dump-xml -Objects` / new `-ObjectsFile` always means `Partial`; `Changes` is `-update` without `-force` (f98e7e9e), a first dump into an empty directory is `Full`, a dump without `ConfigDumpInfo.xml` is refused.
- **`-AllExtensions` with a file list is refused** (647c633a) in `db-load-xml` / `db-load-git`.
- **Silent rejections** (a024b7da): `Find-SilentRejections` (8 patterns, incl. «Для работы с конфигурацией необходима версия платформы не меньше») in `db-load-xml`, `db-load-git`, `db-update`; `db-load-git` reports deletions it cannot apply (80618f0b).
- **Smuggled batch commands** (59438282): `V8BatchKeys` refuse `/CheckConfig`, `/DeleteCfg`, … in `PLATFORM_ARGS` / `-AdditionalV8Arguments`; `/ConfigurationRepositoryP` is a secret key in every copy.
- **Repository credentials** (478e7489, 19d62afb): `db-load-xml`, `db-load-git`, `db-dump-xml`, `db-update`, `db-cfe-admin` pass `/ConfigurationRepositoryF/N/P`; three repository hints in the loaders.
- **Relative paths** (8d9e6c46, c4429ba9, 593b58b0): only absolute paths reach the platform. `[CmdletBinding(PositionalBinding=$false)]` and `ProviderPath` everywhere.

Local deltas re-applied (one variant of every shared function across the family, `db-*` / `epf-*` / `stub-db-create` / `db-cfe-admin`):

- `.dev.env` first in `Get-ProjectExtraArgs`, `Find-ProjectV8Path` (order: `-V8Path` → `PLATFORM_PATH` → record `v8path` → root `v8path` → auto-detect) and the install-dir → `bin\1cv8.exe` substitution; the `.dev.env` directory is also a project root for relative infobase paths. New: `REPOSITORY_PATH` / `REPOSITORY_USER` / `REPOSITORY_PASSWORD` before the registry record (main configuration only; an extension repository stays registry-only). Passing them to an unbound infobase is harmless (8.3.27.2130).
- `/DumpResult` on every Designer launch, now through one shared `Get-DumpResultError`, including the new launches: the applicability check, `db-cfe-admin`.
- `db-update -Dynamic`: upstream's `on/off/yes/no/+/-` plus our `auto/disable`. Log failure lines raise the exit code (not only with `-StrictLog`): the 8 upstream patterns plus «Ошибка [при] обновлени… конфигурации базы данных».
- Repository hints point at `1c-repository-manage` and `.dev.env` instead of upstream `/db-repo` / `.v8-project.json`.

Deliberate deviations from upstream:

- **Extension applicability check is opt-in** (`-ApplyCheck`; `.v8-project.json` `extensionApplyCheck: true` as fallback): `/update1cbase` Step 2c is the gate, so `db-load-*` / `db-update` do not add a second Designer pass by default. With `-ApplyCheck` a refusal exits 1.
- **`db-cfe-admin`**: `-Extension` alias of `-Name`; `delete` / `set-properties` need `-Force`, `-DryRun` prints the plan, neither → exit 2. `/DeleteCfg -Extension ""` deleting the first extension was reproduced on 8.3.27.2130 and added to `designer-batch-checks.md → Never run these switches`.
- Not ported: upstream `db-repo` (our `1c-repository-manage` owns repository operations), the Python ports of `db-*`, CRLF-only fixes.

Pinned by `tools/tests/db-tools-regression.ps1` (fake `1cv8.exe`, no platform). Live on throwaway file bases in `%TEMP%`: 8.3.27.2130 — `db-create`, full and partial `db-load-xml`, `db-update`, `db-dump-xml` (`Changes`, `-Objects`), `db-load-git`, `db-cfe-admin list / check / delete`; 8.5.1.1522 — `db-create` + `db-dump-cf` through a pipe return at once (the hang itself did not reproduce: a `crashpad_handler` was already resident).

### Local fix `2026-10-20` — `-Dynamic` takes `auto` / `disable`

`db-update` v1.13 → **v1.14** (support ticket 7557c7cf): through `powershell.exe -File` a lone `-Dynamic "-"` never reaches the script — Windows PowerShell 5.1 exits with a non-zero code and no output, so the agent saw a silent failure instead of `/UpdateDBCfg -Dynamic-`. `-Dynamic` now also accepts `auto` and `disable` (the ibcmd spellings), mapped to `+` / `-`; `+` / `-` keep working in-process, and `-Dynamic:-` works through `-File` as well. Checked on a throwaway 8.3.27.2130 file base: `-File … -Dynamic disable` → `-Dynamic-`, `auto` → `-Dynamic+`, both exit 0.

### Recent Additions (upstream sync `2026-07-30`)

The PowerShell scripts under `tools/1c-db-ops/scripts/` were refreshed from [Nikolay-Shirokov/cc-1c-skills](https://github.com/Nikolay-Shirokov/cc-1c-skills). Highlights of this sync (previous base: late May 2026):

- **`db-dump-dt` / `db-load-dt`** — new: full infobase snapshot (configuration + data). See sections 9 and 10.
- **All `db-*` / `epf-*`** — `-AdditionalV8Arguments` / `-AdditionalIbcmdArguments` with per-engine validation and secret masking (see *Common Parameters*); project-wide defaults via `v8args` / `ibcmdargs` in `.v8-project.json`.
- **Platform resolution** — unified across the scripts: explicit `-V8Path` → project config → auto-detect the newest `C:\Program Files\1cv8\*\bin\1cv8.exe`. Locally patched so the project config is read from **`.dev.env`** (`PLATFORM_PATH`, `PLATFORM_ARGS`, `IBCMD_ARGS`, `SUPPORT_GUARD`) before upstream's `.v8-project.json`, and so a **version install directory** — the shape `PLATFORM_PATH` uses — resolves via `bin\1cv8.exe`.
- **`db-load-xml`** — strict log parsing. Catches "Неверное свойство объекта метаданных", "Неизвестное имя типа" and similar messages that the platform writes to the log despite a formal "success" exit. Previously a partial silent metadata loss was reported as a green run.
- **`db-load-xml` / `db-load-git`** — `-UpdateDB` flag combines load + database update in a single Configurator launch (was two separate calls).
- **`db-load-git`** — picks up changes to HTML help (`ru.html` and similar) via partial load even without the accompanying `Help.xml` in the commit. Previously such edits were silently dropped and the help text in the base stayed stale. Fixed search for changed files when sources live in a nested folder of the repo (`src/cf` etc.); path normalisation for the configuration directory is corrected.
- **db-list** — already fully described in Part 1 of this doc (registry of `.v8-project.json`). It is a no-script skill in upstream — the agent reads / writes the JSON directly. No script files were added under `tools/`.

## epf-manage.md

### Local fix `2026-12-29` — staged output for EPF/ERF builds

`epf-build` v1.32 → **v1.33** (COM-17775): uses the same staged-output helpers as `db-dump-cf` / `db-dump-dt` (`New-StagedOutput`, `Get-StagedOutputError`, `Publish-StagedOutput`). Both `.epf` and `.erf` builds on `1cv8` and `ibcmd` write to a fresh staging file beside `-OutputFile`, reject exit 0 with missing or 0-byte output instead of accepting a stale file, preserve the last known-good artifact on any failure, and succeed when rebuilding identical content.

### Local fix `2026-12-18` — common pictures and the stub format version

`stub-db-create` (header stays v1.23; upstream v1.24 has neither change):

- **Common pictures named by forms.** A command or item picture `<xr:Ref>CommonPicture.<Name></xr:Ref>` is resolved by name while `Form.xml` is read — by the configuration loader for the check copy (`-EmbedSourceFile`) and by the external loader for the build itself. The stub had no common pictures, so a correct form failed with «Исключение XDTO произошло при чтении файла …Form.xml» (with the default checks the build stopped at «платформа не приняла исходники при подготовке проверки»; without `-InfoBasePath` the build failed too). The scan now collects those names and the stub gets an empty `CommonPicture` of each name.
- **Stub format = source format.** The stub took `min(source version, 2.17)`; the check copy keeps the source version, so 2.18+ sources produced a mixed-version configuration. The stub now takes the source version (2.13–2.16 as before, 2.18+ no longer capped); `2.17` only when no version can be read. Compatibility mode is unchanged (`Version8_3_24` from 2.17 up).

Measured with `epf-build` default checks, no infobase, a form with a `CommonPicture` command picture and a `CatalogRef` attribute: 2.20 on 8.3.27.2130 failed before the fix with the XDTO exception and builds after it; 2.16 and 2.17 on 8.3.27.2130 and 2.21 on 8.5.1.1522 build as well.

### Upstream review 2026-12-08 (6083b02) — nothing taken

`epf-build` and `epf-dump` changed upstream only by the `secret://` password references and the `/@`-file encoding fix; neither is taken, see `db-manage.md` → "Upstream review 2026-12-08". `stub-db-create`, `epf-validate`, `epf-init` and `erf-init` did not change.

### Local fix `2026-12-07` — spaced / bracketed paths and stub launch quoting

`epf-build`, `stub-db-create` and `epf-dump` inherit the `ConvertTo-CleanPath`, `Invoke-PlatformProcess`, `-LiteralPath` / `Directory::CreateDirectory`, server/ref quote guard, and `WindowsFs.ps1` lock-hint fixes described under `db-manage.md`; `epf-init` and `erf-init` also switched to `-LiteralPath` / `Directory::CreateDirectory` for bracketed `-SrcDir` paths. In addition:

- `epf-build` `New-StubBase` now launches `stub-db-create.ps1` via `-EncodedCommand` instead of string-interpolating `-Command "$stubCmd"`, preserving double quotes inside `-AdditionalV8Arguments` and paths with spaces, Cyrillic, `[brackets]` or `$` characters.
- `stub-db-create` resolves relative `-SourceDir`, `-TempBasePath`, `-EmbedSourceFile` and `-ConfigSrc` against the PowerShell working directory and uses `/F "$TempBasePath"` consistently.

### Upstream sync 2026-11-17 (4fc37e1)

`epf-build` v1.26 → **v1.32**, `stub-db-create` v1.17 → **v1.23**, `epf-dump` v1.22 → **v1.25**. `epf-validate`, `epf-init` and `erf-init` did not change. Quoting and longest-first redaction are the same as in `db-manage.md` above. `/DumpResult` stays.

- **Manual-query dynamic lists** (55322a2b, 224a2171, f7ab4d12): the check copy rewrites `<ManualQuery>` to a constant query over that list's own fields (`Convert-ManualQueryLists` in `stub-db-create`). The note that such a form cannot be built without an infobase is printed after the platform log, and only when that log reports a bad main table or a bad data path of that list.
- **Stub attributes follow form paths** (96ad3867): a form `DataPath` and a dynamic-list `MainTable` add the named catalog, document, chart of accounts, chart of characteristic types, chart of calculation types, exchange plan, business process, task or register to the stub, with the attributes the path names. Common-module doubles are still only the modules the processor code names (name and context flags, empty body). Those modules' own dependencies are not pulled.
- `stub-db-create` cleans `-EmbedSourceFile` the same way as its other path parameters (f2385e9a).

### Upstream sync 2026-11-01 (2e75b0f)

`epf-build` v1.12 → **v1.26**, `stub-db-create` v1.7 → **v1.17**, `epf-dump` v1.11 → **v1.22**, `epf-validate` v1.2 → **v1.12**, `epf-init` v1.1 → **v1.9**, `erf-init` v1.1 → **v1.9**.

- **Source check before the build** (448f05ed, 06bdee3e, 63634466, e2c7f385): the processor is embedded into a stub configuration and `/CheckConfig` runs first; `-Checks`, `-Context`, `-ConfigSrc`. On by default as upstream; ~11 s against ~4–5 s with `-Checks off` for a minimal processor on 8.3.27.2130.
- **`stub-db-create`** (beaa75c7, 614206bc): format version and compatibility mode come from the sources; logs live in the unique stub directory.
- **`epf-validate`** (5d1b5cdf, fbcf65e1): `Command` in `ChildObjects` and `Ext/ManagerModule.bsl` are errors; check 11 — format version of stamped bodies.
- **`epf-init` / `erf-init`** (974ca3aa, 3ef9e76f): synonym XML-escaped; `-FormatVersion`.
- `trap`, `PlatformProcess` and the stub launched with `Start-Process -PassThru` + `WaitForExit` instead of `-Wait` (8.5 hang), as in the `db-manage.md` entry above.

Local deltas re-applied: `.dev.env` first (as in `db-*`); `/DumpResult` on the build, the `/CheckConfig` pre-check and the stub's `/LoadConfigFromFiles` / `/UpdateDBCfg`; the stub runs under `pwsh` on PowerShell Core; the 2026-10-07 common-forms delta (`epf-validate` check 5, `stub-db-create` stubs — now stamped with the stub format version, `erf-init -BspForms`) — checked with the pre-check on: an `erf-init -BspForms` report builds on 8.3.27.2130. Deviation: common modules for the pre-check come from `.dev.env` `EXPORT_PATH` before the registry `configSrc`, and the printed check command line is masked.

### Local fix `2026-10-07` — common forms in external reports

External reports and data processors may name configuration common forms in `DefaultForm` / `DefaultSettingsForm` / `DefaultVariantForm` (БСП reports: `CommonForm.ФормаОтчета`). Checked on 8.3.27.2130: such an ERF builds in an infobase that has the form, and the reference survives a dump in another infobase with a same-named form (it is stored by name); without the form the build fails with «Неизвестный объект метаданных».

- `epf-validate` check 5 accepts `CommonForm.<Name>` in `DefaultForm` instead of warning about an unexpected prefix.
- `stub-db-create` creates an empty managed common form for every `CommonForm.<Name>` named by those properties, so a build without an explicit infobase passes.
- `erf-init` gained `-BspForms`: the three main forms are the БСП common forms.

### Upstream sync `2026-07-30`

Scripts refreshed from [Nikolay-Shirokov/cc-1c-skills](https://github.com/Nikolay-Shirokov/cc-1c-skills): `epf-build` v1.0 → **v1.12**, `epf-dump` v1.0 → **v1.11**, `stub-db-create` v1.0 → **v1.7**, `erf-init` → **v1.1** (full ERF scaffold — the local copy was a truncated variant).

- **Build / dump via `ibcmd`** — full EPF *and* ERF assembly and disassembly without launching the Designer, when the platform path points at `ibcmd`.
- **`-AdditionalV8Arguments` / `-AdditionalIbcmdArguments`** with per-engine validation and secret masking — same contract as the `db-*` tools ([db-manage.md](db-manage.md)).
- Platform resolution unified with the `db-*` tools (explicit path → `.dev.env` → `.v8-project.json` → auto-detect), locally patched to accept the version install directory shape used by `.dev.env` `PLATFORM_PATH`.
- Autonomous external objects (EPF/ERF) are explicitly exempt from the vendor support gate — they are never part of a configuration on support.

### Earlier Additions (upstream `w-2026-05-17`)

The PowerShell script `tools/1c-epf-validate/scripts/epf-validate.ps1` was refreshed from [Nikolay-Shirokov/cc-1c-skills](https://github.com/Nikolay-Shirokov/cc-1c-skills). Highlights:

- **Format version auto-detection** from the nearest `Configuration.xml` (8.3.27+, 8.5).
- **Platform 8.5** support across `epf-validate` and `erf-validate` (new compatibility-mode and interface-mode values, new XML header format).
- **Universal validator improvements** — one-liner output by default (`-Detailed` for the full per-check trace); accepts both an XML file and a folder path as the primary argument; universal `-Path` parameter alongside legacy `-ObjectPath`.
- The same script handles `erf-validate` — upstream `erf-validate` is a thin pass-through to `epf-validate.ps1`, the script auto-detects `ExternalReport` vs `ExternalDataProcessor` from the root XML element. No separate `erf-validate.ps1` is shipped.

## form-manage.md

### Upstream sync 2026-12-27 (e4589dd)

[`371a888...e4589dd`](https://github.com/Nikolay-Shirokov/cc-1c-skills/compare/371a888d3083...e4589dd8eefc): `form-remove` v1.11 → **v1.12**, both runtimes (`remove-form.ps1`, `remove-form.py`). Combined note for the three removal tools; `meta-remove` and `remove-template` have their own sections below.

- **Form name in its canonical case**: on Windows `-FormName listform` found `ListForm.xml`, but the reference scan is case-sensitive and reported no foreign references, so the removal went on and left them broken. The name is now read from the form's own metadata (accepted only when it differs in case). `remove-form.py` finds the registration in `ChildObjects` in any case, as PowerShell does.
- **The plan lists every file** of the form directory, says when no other file references the form and reminds that BSL calls are not scanned.
- Messages shared with upstream are in English.

Kept local: `-DryRun` / `-Force` gate with exit 2, `-CleanReferences` as a separate switch (upstream's `-Force` cleans implicitly), name validation, link refusal and the quarantine transaction. Not needed here: upstream's directory-prefix fix (the local scan already compared with a trailing separator) and the "unresolved" warning (a reference that cannot be cleared stops the run before the first write).

### Upstream sync 2026-12-24 (371a888)

[`5688a4f...371a888`](https://github.com/Nikolay-Shirokov/cc-1c-skills/compare/5688a4fdbd71...371a888d3083): `form-compile` v1.244 → **v1.248** (PowerShell and Python), `form-edit` v1.60 → **v1.64**, `form-decompile` v0.160 → **v0.162** (merge base `29a3a9e`; the four files did not change upstream between `4fc37e1` and `5688a4f`). All local deltas of these files are kept.

- **Broken XML fixed** (73f9c133): a shorthand array `commandBar` / `contextMenu` with two or more buttons wrote a blank `DisplayImportance=" "`, and the platform refused the form. The attribute is now read from an object only (PowerShell; the Python runtime was not affected).
- **`displayImportance` no longer lost** (fd22292d): on an empty companion panel, on `extendedTooltip` (alone or next to a multilingual text) and on the standard table additions. The value is normalized (`high` → `High`). `form-decompile` reads it back in the same places, plus `UserVisible` of `ExtendedTooltip`.
- **`extendedTooltip`** (976c7608, 371a888d): own-content keys such as `userVisible` no longer end up as a language code in `<v8:lang>`; `formatted` is honoured next to language keys.
- **`form-edit`**: `autoCmdBar` accepts `displayImportance`; an empty string or `null` removes the attribute.
- `form-dsl-spec.md`: an explicit `commandBar` takes priority over the dynamic-list `tableAutofill` heuristic (describes the existing behaviour).

Not taken: Python `form-edit` and `form-decompile` (this ruleset ships only the PowerShell runtime of both).

### Upstream sync 2026-12-24 (5688a4f)

[`69a6715...5688a4f`](https://github.com/Nikolay-Shirokov/cc-1c-skills/compare/69a6715f99f0...5688a4fdbd71): `form-info` v1.16 → **v1.17** (merge base `29a3a9e`). Unified two-line paging footer (`Format-PagingCommand` / `Get-PagingFooter`), `-Limit 0` (unlimited), negative `-Offset` clamped to `0`; hints are no longer counted inside the paginated slice and are printed after the page and footer. Full combined note under `meta-manage.md`.

### Local fix `2026-12-07` — Windows directory-lock retry and diagnostics in `remove-form`

`remove-form.ps1` (via `tools/_common/WindowsFs.ps1`) and `remove-form.py` (via stdlib `ctypes` `rstrtmgr.dll`) now retry transient Windows lock errors (`Win32` 5 / 32 / 33 / 145) during quarantine rename/replace/remove/rollback and, when a directory or file remains locked, preserve transaction rollback while reporting the operation, path(s), Win32 code, locking process + PID (Restart Manager), and recovery instructions. Same retry/diagnostics added to `meta-remove.ps1` and `remove-template.ps1`.

### Upstream sync 2026-11-27 (29a3a9e)

`form-info` v1.15 → **v1.16**, `form-validate` v1.41 → **v1.42**; newly vendored **`form-decompile` v0.160** (`tools/1c-form-decompile/scripts/form-decompile.ps1`, PowerShell-only, for drafting new forms by analogy with `_todo` markers). `form-compile`, `form-edit`, `form-add` and `remove-form` did not change.

- **`form-info` v1.16** (e37fbe51): prints a hint pointing at `cfe-diff` to see the extension's own edits vs `BaseForm` on a borrowed form.
- **`form-validate` v1.42** (31561fa7): new `-ContextFormPath` and `-ModulePath` parameters so staged copies (e.g. from `cfe-transfer`) validate against the real dump anchor, owner descriptor and form module; local checks 28 and 29 updated to use the same context/module paths.

### Upstream sync 2026-11-17 (4fc37e1)

`form-compile` v1.224 → **v1.244** (PowerShell and Python), `form-edit` v1.46 → **v1.60**, `form-validate` v1.39 → **v1.41**, `form-add` v1.34 → **v1.35** (both runtimes), `form-info` v1.14 → **v1.15**. `remove-form` v1.11 did not change upstream, so both copies still match this pin. `form-decompile` and the layout notes `references/events.md` / `layout-patterns.md` were not vendored; the compilers do not read them. `form-dsl-spec.md` and `presets/erp-standard.json` were re-merged.

- **Events** (b7b3df3d, b3827c3b, 86424c91, 2994ac5b, f846b991): an `events` object names the handler; a list is the conventional name. `null` or `""` inside the object is an error (unbind stays `form-edit`). An event this element does not have is an error on 8.3 (format rank at or below the closed catalog, the form is not written) and a warning on 8.5, with an edit-distance hint, one summary before the write. `<Events>` follow platform order. Form owners include an exchange plan, a chart of accounts and a chart of calculation types. This supersedes the 2026-11-01 note that an unknown event was only a warning upstream and always exit 1 here.
- **Still exit 1, local:** `events` together with `on` or `handlers`; a `handlers` key that `on` does not name. A standalone `handlers` map (no `events`, no `on`) is compiled.
- **Document item properties** are `autoTime=CurrentOrLast`, `usePostingMode=Auto`, `repostOnWrite=true`, written last in Configurator order, including the hardcoded fallback when the preset file is absent. `autoTitle` is written only when a form title is set. `presets/erp-standard.json` matches that and does not set `autoTitle: false`.
- **`-FromObject`**: layout by field role; rates, manual adjustment, the document total and the account-setting attribute are left out; a comment that stands alone is a block; a catalog item form opens as a window; list columns keep order and width; a crowded form gets a size hint. A boolean parameter of conditional appearance is `xs:boolean`.
- **`form-add`** tells the caller to fill the empty form with `form-compile`. **`form-info`** prints string length and `fixed`, and a number as `decimal(digits,fraction)` or `decimal(digits,fraction,nonneg)`; a number with no qualifiers is `decimal(0,0)`, which is what the platform reads, not a bare `decimal` (that would mean 10,0).
- **`form-validate`**: check 12 matches case and quotes and stops; the findings header is printed without `-Detailed`. The local export-folder type check stays.
- **`form-edit`**: remove or replace a handler; the conventional name is a list of events. Type synonyms match `form-compile`.
- **Booleans** go through `Get-DslBool` (the `cf-manage.md` contract). `autoEditMode` stays a strict JSON boolean and PowerShell only (the 2026-11-08 fix below).

### Local fix `2026-11-08` — registering a ready form, `autoEditMode`

Support request: extension changes carried onto a new vendor dump (format 2.21, 8.5.1) where the custom form already exists in the previous version.

- **`form-add -RegisterExisting`** (PowerShell only): the descriptor `Forms/<Name>.xml`, `Ext/Form.xml` and `Ext/Form/Module.bsl` must all exist; the form is added to the owner's `ChildObjects` and nothing else is written — no form file, no uuid, no `Default*Form` slot, even an empty one. Refused (exit 1, nothing written): a missing file, a path outside the owner's `Forms` or through a symlink / junction, a descriptor that is not `MetaDataObject/Form`, whose `Properties/Name` differs from `-FormName`, or whose uuid is invalid or already used by the owner or another of its forms, a `Form.xml` that is not a managed form. `-SetDefault` / `-Synonym` / `-Purpose` with it are exit 2. Already registered — exit 0 without a write. A descriptor or `Form.xml` in another format than the owner is a `[WARN]`. Ordinary creation over an existing descriptor is refused as before.
- **`autoEditMode`** for `input` in `form-edit` (add and `set`) and in `form-compile.ps1`: `<AutoEditMode>true|false</AutoEditMode>`. The property exists only in the 2.21 logform XSD (`Field`, `xs:boolean`, no default, after `CellMark` and before the `InputField` part that starts with `Width`), so it is added to the `InputField` child order of both emitters between `FooterPicture` and `Width`; `form-validate`'s copy of the order is not changed (its check 16 skips the tag). A non-boolean value and a form of format < 2.21 are refused (exit 1, nothing written); `null` in `set` removes the tag. Before, the key was reported as «unknown key … ignored». `form-compile.py` does not know the key yet.

Verified with a synthetic 2.21 test set under Windows PowerShell 5.1 (registration, repeat, missing file, name mismatch, traversal, conflicting switches, ordinary creation; `autoEditMode` true / false on add, `set` true → false → `null`, non-boolean, 2.20 form, `form-compile`), `meta-validate` / `form-validate` on every result; no case in `tools/tests` yet.

### Upstream sync `2026-11-01` (`2e75b0f`)

Scripts refreshed from [Nikolay-Shirokov/cc-1c-skills](https://github.com/Nikolay-Shirokov/cc-1c-skills) `2e75b0f`: `form-compile` v1.176 → **v1.224** (both runtimes), `form-edit` v1.6 → **v1.46**, `form-validate` v1.10 → **v1.39**, `form-info` v1.5 → **v1.14**, `form-add` v1.12 → **v1.34** (both runtimes), `remove-form` v1.4 → **v1.11** (both runtimes, reference check only). `tools/1c-form-compile/form-dsl-spec.md` is re-merged with upstream `docs/form-dsl-spec.md`. The scripts read no new data files: the event catalog, handler-stub templates, enum sets and child-tag orders are embedded; `presets/erp-standard.json` is unchanged upstream and keeps the local posting properties.

Behaviour changes to expect:

- **Handler stubs in `Module.bsl`** — `form-compile` and `form-edit` append an empty procedure (catalog directive and parameters, BSP region) for every bound handler the module lacks; no switch. `content/rules/form-module.md` and `forms.md` tell the agent to expect it.
- **Event catalog** from vendor configurations replaces the hand lists: per-element handler suffixes (`Selection` → `Выбор`, `OnEditEnd` → `ПриОкончанииРедактирования`, `DragEnd` → `ОкончаниеПеретаскивания` — the local suffix fixes are upstream's now), `[WARN]` for an event of another element, an 8.5-only event or a dynamic-list-only event.
- **Enum values by XSD** (7c1a3318, 14f1126b, afd863a4, 24429b46): case fixed silently, synonyms mapped (button `TextPicture` ↔ command `PictureAndText`, `single` → `SingleRow`), unknown value refused, platform defaults not written; button / command children in platform order (bd0081c2); `Enum.X.EnumValue.Y` design-time values fixed and checked (6b00da9a, 9181692f, check 26); no `RowPictureDataPath = <List>.DefaultPicture` on a dynamic list with an explicit `keyType` and no `mainTable` — «Неверный путь к данным» (0bba1719).
- **Usual group without `showTitle`** hides its title unless `title` / `titleDataPath` is set (af28bbb8, 36ae6195, 5f9490b2); `form-compile.py` no longer breaks on Python < 3.12 (5f9490b2), reads DSL keys case-insensitively (57b0f95b), refuses a cp1251 JSON file instead of mangling it (229e66b9) and registers the form in the object's top-level `ChildObjects`, not a tabular section's (11602f8b).
- **`form-edit` 1.46** — move / set / remove / rename of elements, attributes, commands, parameters and columns, form title / properties / events / excluded commands / conditional appearance / command interface; elements by the `form-compile` emitters; extension handler names with prefix and call type (cd1cf252).
- **`form-add`** — purpose table per kind: `Folder`, `FolderChoice`, `RecordSet`, `Save`, `Load`, `Custom`, document journals (`List` → `DefaultForm`, no more `cfg:.Журнал`), accumulation / accounting / calculation registers, external-source tables (45353afc, 53fc16d2, fb211a61); empty `-Purpose` = the kind's primary form. An information register has no `Object` purpose any more — use `Record` (the main attribute is `Запись`, which was the local fix).
- **`form-info -Handlers`** (7d776798) — handler line ranges in `Module.bsl`.
- **`form-validate`** — upstream checks 13, 15–27 and the reworked version check 14: the form must match its descriptor `Forms/<Name>.xml` and the `<BaseForm version>` stamp (c943acef, b20276fa); a mismatch with the rest of the dump is only a warning. A command without `Action` and an `AutoCommandBar` id ≠ −1 are warnings now (e1d5d1f9, af00aa47).

Local deltas re-applied: `.dev.env` `SUPPORT_GUARD` and fail-closed guard in every form script; `-FromObject` guard target `Ext/Form.xml`; from-object `ChoiceMode` on the document choice form, document item preset `AutoTime` / `UsePostingMode` / `RepostOnWrite` in Configurator order, `Description` only when `DescriptionLength > 0`, `[WARN]` on a missing `Configuration.xml`; the one event normalizer (standalone `handlers`, refusal on two spellings and on a `handlers` key absent from `on`) in both `form-compile` runtimes; injection-safe registration lookup; processing instructions protected by the compact-tag pass in `form-compile`, `form-edit`, `form-add` (upstream protects CDATA and comments only); `form-edit` refusal of a `DynamicList` without `mainTable` / `query`; `form-add` `-FormName` identifier check and XML escaping; `remove-form` hardening unchanged.

`form-validate` numbering, merged: upstream numbers stay; local checks get numbers after upstream's last — **12b → 28** (owner of a default form), **14 → 29** (`РеквизитФормыВЗначение` context). Local **13** is merged into upstream **22**: a missing handler is now an **error** (upstream severity), duplicate declaration (error), missing / wrong directive and arity (warnings) are kept. Local **15** (`Representation`) is covered by upstream **15** and dropped; local **1** (version against `Configuration.xml`) is replaced by upstream **14**. `export folder name` stays inside 12, the DynamicList-without-source error stays among the unnumbered checks.

Deliberate deviations from upstream:

- **Unknown events**: an event name that no element has in the catalog is refused (exit 1, no file) in `form-compile` — upstream warns. Catalog-known events of other elements, 8.5-only and dynamic-list-only events keep upstream's `[WARN]`. `form-edit` keeps upstream's warning.
- **`remove-form`**: only 93d9511a is taken (full-reference match — the old `Form.<Name>` tail match blanked `DocumentJournal.J.Form.<Name>` and `CommonForm.<Name>` slots — and the configuration-wide scan). Upstream's `-Force` also cleans the foreign references; here `-Force` stays the deletion gate after `-DryRun`, foreign references block it with exit 2, and the new `-CleanReferences` switch clears them inside the same quarantine transaction (backups of every touched file, link-free path chain checked). Without `Configuration.xml` the object's own directory is scanned and a `[WARN]` says so. Upstream's delete-first order and its implicit cleaning are not taken.
- `form-add` / `form-compile` / `form-edit` keep upstream's XmlWriter save but with the processing-instruction branch of the local compact-tag fix.

`tools/tests/python-ports-regression.py` gained cases for enum spelling and button / command order, journal and record-set forms, and the foreign-reference block / clean (both runtimes each); `metadata-tools-regression.ps1` for the `form-edit` DynamicList refusal and the new check numbers. Verified live on 8.3.27.2130: a dump built with `cf-init` / `meta-compile` / `form-add` / `form-compile -FromObject` / `form-edit` loaded into a throwaway file infobase with `/LoadConfigFromFiles` + `/UpdateDBCfg`; the dumped-back choice and list forms were identical to the generated ones.

### Local fix `2026-10-14` — input-field events and pass-through keys

`form-compile` refused the input-field events `Tuning` (Регулирование), `Opening` and `StartListChoice`, which vendor forms use (ZUP dump: 333, 195 and 2 input fields; support ticket 0225a24c, ERP 2.5 `Документ.НачислениеЗарплаты.ФормаДокумента`). They are allowed for `input` in the PowerShell and Python compilers and in `form-edit`, with the handler suffixes `Регулирование` / `НачалоВыбораИзСписка`. The pass-through scalars of `genericScalars` (`markNegatives`, `threeState`, `choiceListHeight` and 30 more) were written to `Form.xml` yet reported as «unknown key … ignored»; they now count as known keys. `form-compile-dsl.md` lists the `input` and `picField` events separately, as the compiler checks them.

### Local fix `2026-10-01` — button and command order, command `Representation`

`form-edit` wrote a button's `CommandName` before its `Representation`, a command's `Action` before its `Picture` and a command's picture-and-text `Representation` as `PictureAndText`; the platform refused such a borrowed form with «Исключение XDTO произошло при чтении файла» (support ticket bc42b89c, 8.3.27.2170). Button children now follow the platform order (`Type`, `Visible`, `Representation`, `DefaultButton`, `Enabled`, `CommandName`, `Picture`, `Title`, `LocationInCommandBar`) and command children `Title`, `Shortcut`, `Picture`, `Action`, `Representation`, taken from every `Form.xml` of the ZUP dump; a command's `PictureAndText` is written as `TextPicture` (and a button's `TextPicture` as `PictureAndText`). `form-validate` check 15 reports a `Representation` outside the element's own enumeration. `form-compile` still writes a command's `Action` before `Shortcut` / `Picture` and a button's `Representation` after `CommandName` — not changed here.

### Local fix `2026-09-25` — vendor-shaped defaults, closed enum values, Form.xml against Module.bsl

Rules taken from the static checks of [AzeevAN/mcp-1c](https://github.com/AzeevAN/mcp-1c) (Apache-2.0; rules re-implemented, no code copied) and calibrated on the ERP (8.3.27) and ZUP Designer dumps so that vendor forms raise no errors.

- **`form-compile` v1.176** (both runtimes): the from-object document choice form sets `ChoiceMode` on its list table like the catalog one; the `document.item` preset (hard-coded default and `presets/erp-standard.json`) writes `AutoTime=CurrentOrLast`, `UsePostingMode=Auto`, `RepostOnWrite=true` in Configurator order; `Description` is bound only when `DescriptionLength > 0`. `windowOpeningMode` / `autoTime` / `usePostingMode` accept only the platform enum values — `form-dsl-spec.md` listed `Modeless`, `Current`, `Postings`, `Movements`, which do not exist. A missing `Configuration.xml` is a `[WARN]` naming the assumed 2.17 instead of a silent guess.
- **`form-add` v1.12** (both runtimes): `-FormName` must be a 1C identifier (exit 2 before any path or XPath is built from it); the object form of an information register names its `RecordManager` main attribute `Запись`, as the Configurator does.
- **`form-validate` v1.10**: version equal to `Configuration.xml` (check 1); `cfg:Catalogs.X` is an error (12); owner type of the main attribute in default object / record forms and no zero-length `Description` / `Code` binding (12b); handlers against `Module.bsl` (13 — duplicate declaration is an error, the rest are warnings because ERP ships them); `РеквизитФормыВЗначение` / `ЗначениеВРеквизитФормы` only in `&НаСервере` (14).

### Local fix `2026-09-14` — compact XML across the reported writers

`form-edit.ps1` normalizes empty tags to Configurator's `<Tag/>` spelling and retains the input EOL. The same save-time behavior covers `form-add`, `remove-form`, parent registration by `form-compile`, `cf-edit`, object registration/merge by `cfe-borrow`, `subsystem-edit`, parent registration by `subsystem-compile`, `interface-edit`, `add-template` and `add-help`. `skd-edit` already normalized tags; its normalization now protects CDATA, comments and processing instructions. No shared runtime dependency was added.

Focused regressions exercise each reported writer on temporary fixtures. Command-add checks compare unrelated form text byte-for-byte for LF and CRLF; template checks cover absolute/relative XML paths and the existing name/EPF lookup. The remove-form quarantine and rollback remain intact.

### Local fix `2026-09-10` — DynamicList settings in `form-edit`

`form-edit` v1.5 wrote a `DynamicList` attribute as Type only. The platform then opened the form with «не задан ни текст запроса, ни основная таблица». `form-edit` v1.6 requires `settings.mainTable` or `settings.query` and emits `<Settings xsi:type="DynamicList">` (`ManualQuery`, `DynamicDataRead`, optional `QueryText`, `MainTable`). `form-validate` v1.9 reports the same gap on an existing form. Full DCS list settings remain `form-compile`.

### Python runtime for `form-remove` (`2026-09-04`)

`remove-form.py` is vendored from the same upstream repository, pinned at commit `ecd289fe11733028d87b55284ea9fb5feff8f513` — the state the PowerShell family below was synced from, so both runtimes are the same tool generation. It exists so a Linux / macOS install is not left with a script it cannot run.

The upstream port needed the same local hardening the PowerShell script carries, and one ordering fix on top: upstream rejects `-DryRun` as an unknown argument, deletes without `-Force`, and deletes the form files **before** parsing the root XML, so a parse failure leaves a half-removed tree. The vendored copy follows the shipped contract instead — parse → plan → gate → atomic root-XML write → delete. Both runtimes are pinned against each other by `tools/tests/python-ports-regression.py`.

The safety hardening is applied to **both** runtimes, so a Windows user is not left with the weaker tool: identifier validation, path containment and the transactional mutation path live in `remove-form.ps1` as well.

The Python port keeps upstream's round-trip style preservation (BOM, EOL, `encoding` case, `<Tag/>`). Since the local 2026-09-14 fix, `remove-form.ps1` also keeps the input EOL and compact empty tags when it stages the parent XML; the quarantine and rollback sequence is unchanged. The `ChildObjects` indentation is identical in both.

Licence: the vendored upstream code is MIT; the full notice ships with the skill as [`NOTICE.md`](../NOTICE.md) and is installed alongside it.

### Upstream sync `2026-07-30`

Scripts refreshed from [Nikolay-Shirokov/cc-1c-skills](https://github.com/Nikolay-Shirokov/cc-1c-skills): `form-compile` v1.23 → **v1.175**, `form-add` v1.5 → **v1.11**, `form-edit` v1.0 → **v1.5**, `form-info` v1.3 → **v1.5**, `form-validate` v1.6 → **v1.8**, `form-remove` → **v1.4**.

- **`form-compile` is the big one** — 150+ upstream releases since the previous base. The DSL grew well past what [form-compile-dsl.md](form-compile-dsl.md) describes: dynamic-list settings (filters, order, conditional appearance, groupings, calculated fields, typed parameter values), forgiving platform types (`StandardPeriod`, `StandardBeginningDate`, `UUID`), roles by GUID for borrowed / extension forms, `SettingsStorage`. **The complete grammar is vendored as [`form-dsl-spec.md`](../tools/1c-form-compile/form-dsl-spec.md)** — read it when a key is missing from the local reference.
- **Support gate** — `form-compile`, `form-edit`, `form-add` refuse to touch a form of a locked object of a typical configuration. See [support-manage.md](support-manage.md).
- **`form-add`** — `DocumentJournal` support.
- **`form-validate`** — dangling-binding checks; paired with the `cfe-borrow` re-borrow idempotency fix.
- **`form-info`** — prints the object's support state.
- **`form-remove`** — clears **every** `Default*Form` slot pointing at the removed form (previously only the generic `DefaultForm`, which left a dangling reference to a deleted form). Local `-DryRun` / `-Force` safety gate is preserved on top.

### Earlier Additions (upstream `w-2026-05-17`)

In addition to the form-compile / form-info / form-add / form-edit / form-remove changes already documented in sections 2–5, **`form-validate`** got the following improvements (script `tools/1c-form-validate/scripts/form-validate.ps1`):

- Stops false-flagging real ERP and БП forms — `Items.<Table>.CurrentData.<Field>` and `~<DynamicList>.<Field>` paths are now correctly resolved through the table's data attribute. Missing table → error; third segment ≠ `CurrentData` → warning.
- Opaque platform paths (`"10"`, `"1000003"`, `"N/M: "`) are skipped without an error. Previously Check 5 reported "attribute not found" on these.
- New attribute-type check in `data`: error on intentionally invalid types, warning on unrecognised ones. Context is honoured — `ExternalDataProcessorObject` / `ExternalReportObject` are valid only inside an external data processor / report; in regular configuration object forms it is an error with a hint to use the inner object type.
- Platform 8.5 support — new compatibility / interface mode values and the new XML header format.
- Brief output by default; full per-check trace via `-Detailed`. The `-Path` parameter accepts both a `Form.xml` file and a `Forms/<Name>` folder (auto-resolves to `Forms/<Name>/Ext/Form.xml`).

### What's New in `form-compile` (vs the previous local snapshot)

- **`-FromObject` mode** — produces a typical form from object metadata; purpose (`Object`/`List`/`Choice`/`Folder`/`Record`) is inferred from `OutputPath`. Document list forms get the standard `Number` and `Date` columns automatically; ChartOfAccounts pulls accounting flags / sub-account kinds correctly.
- **New element types** — `radio` (RadioButtonField with `radioButtonType`: `Auto` / `RadioButtons` / `Tumbler`, `choiceList`); `autoCmdBar` (fills the form's main AutoCommandBar id=-1); `columnGroup` (column grouping inside table `columns` — `horizontal` / `vertical` / `inCell`, nestable).
- **New input keys** — `textEdit: false` (disable free text editing on reference fields), `maxWidth` / `maxHeight` (hard caps, usually with `autoMaxWidth: false`).
- **New group key** — `collapsed: true` for `"group": "collapsible"` (group starts collapsed).
- **Multilingual strings** — any title / presentation may be `{ "ru": "...", "en": "..." }`.
- **Auto-titles** — attributes, commands, pages, popups and decorations without explicit `title` get a humanised title from the name (`НомерСчёта` → "Номер счёта").
- **Format version** — auto-detected from the nearest `Configuration.xml` (8.3.27+, 8.5).
- **Presets** — `tools/1c-form-compile/presets/erp-standard.json` is shipped; project-level override at `<projectRoot>/presets/skills/form/<name>.json`.
- **Defaults aligned with real ERP/БП forms** — multi-line inputs are not auto-width-bounded by default; checkbox title is on the right; `autoTitle` is suppressed when `title` is set; objects with editable state save the input state (`Esc → confirm`).

## help-manage.md

### Upstream sync `2026-11-01` (`2e75b0f`)

`help-add` v1.9 → **v1.26**.

- `Help.xml` takes the **owner's format version**: the object descriptor first (EPF / ERF root included, trailing slash in `-ObjectName` handled), then `Configuration.xml`; it used to be 2.17 for every EPF / ERF.
- `-Lang` is validated before any write: letters, digits, `-`, `_` only, Windows device names refused — `-Lang ../../x` no longer writes outside `Ext/Help`.
- An existing `Help/<lang>.html` is kept when `Help.xml` is missing (it used to be overwritten by the skeleton with exit 0); paired `<meta>` / `<link>` in the page.

Local: `.dev.env` `SUPPORT_GUARD` first with fail-closed parsing; `<?…?>` skipped by the compact-tag pass; `[CmdletBinding(PositionalBinding=$false)]` added (upstream left this tool without it). The doc's `-ProcessorName` call was wrong — the parameter is `-ObjectName`. Regression cases: EPF stamped 2.20, refused `-Lang` traversal / device name.

### Upstream sync `2026-07-30`

Script refreshed from [Nikolay-Shirokov/cc-1c-skills](https://github.com/Nikolay-Shirokov/cc-1c-skills): `help-add` v1.4 → **v1.9**. It now enforces the vendor support gate — adding help to a locked object of a typical configuration is refused with a pointer to `support-edit` ([support-manage.md](support-manage.md)).

## interface-manage.md


### Local fix `2026-11-25` — nested validator run passes `-ExecutionPolicy Bypass`

`interface-edit` v1.26 → **v1.27**: the sibling `interface-validate` launch now carries `-ExecutionPolicy Bypass`, as `cf-edit` (see cf-manage.md).
### Upstream sync `2026-11-01` (`2e75b0f`)

`interface-edit` v1.8 → **v1.26**, `interface-validate` v1.1 → **v1.7**.

- `interface-validate` **check 14**: the file's format version equals its owner's (subsystem descriptor or `Configuration.xml`) — ERROR; differs only from the rest of the dump — WARN. `-Detailed`; a `-MaxErrors` stop is reported.
- `interface-edit`: operation values case-insensitive, more Russian kind names, `Detect-FormatVersion` measures characters (a short Cyrillic `Configuration.xml` no longer throws), the save inherits BOM / EOL.

Local deltas re-applied: `.dev.env` `SUPPORT_GUARD` first with fail-closed parsing; sibling `interface-validate`, its exit is the exit code; `<?…?>` skipped by the compact-tag pass.

### Upstream sync `2026-07-30`

Scripts refreshed from [Nikolay-Shirokov/cc-1c-skills](https://github.com/Nikolay-Shirokov/cc-1c-skills): `interface-edit` v1.3 → **v1.8**, `interface-validate` → **v1.1**. `interface-edit` now enforces the vendor support gate — it refuses to edit the command interface of a locked typical configuration ([support-manage.md](support-manage.md)).

### Earlier Additions (upstream `w-2026-05-17`)

The PowerShell scripts under `tools/1c-interface-manage/scripts/` were refreshed from [Nikolay-Shirokov/cc-1c-skills](https://github.com/Nikolay-Shirokov/cc-1c-skills). Highlights:

- **`interface-edit`** — operations `place` / `order` accept the value as an object (not only as a string). Command names in `hide` / `show` / `place` / `order` are normalised: `Catalogs.X` and `Справочник.X` map to canonical `Catalog.X`.
- **`interface-validate`** — universal validator improvements (one-liner output by default, `-Detailed`, folder path auto-resolution) — see `role-manage.md` → "Recent Additions".

## meta-manage.md

### Upstream sync 2026-12-27 (e4589dd)

[`371a888...e4589dd`](https://github.com/Nikolay-Shirokov/cc-1c-skills/compare/371a888d3083...e4589dd8eefc): `meta-remove` local v1.18 → **v1.19** (upstream v1.15 → v1.16).

- **Plan before any change**: every file of the object, the registration, the subsystems (file and name, nested ones included) and the form slots.
- **The whole reference list**, not the first 20, each marked `[clearable]` (form slot, `-Force` empties it) or `[unresolved]` (type, BSL, other; stays broken). After `-Force` the references left broken are listed again.
- **`-DryRun` with references** prints the plan and what `-Force` would do and exits **0**; it used to stop with exit 1 before showing the rest. A referenced protected kind still exits 1. The dry run no longer prints `[OK] Removed …` for things it did not do.
- Subsystems are collected once for the plan and cleaned from that list through the shared `Save-XmlPreservingStyle` (the inlined copy of it is gone).
- **Local fix**: `-ConfigDir` with a trailing `\` or `/` shifted every relative path by one character. `Configuration.xml` and `Subsystems` were no longer recognized, so subsystem membership was reported as a reference and blocked the removal. The separator is now trimmed in `meta-remove` and in the shared `MetadataReferences.ps1`, which `meta-rename` uses too.

Kept local: the shared reference engine `MetadataReferences.ps1`, protected kinds that `-Force` cannot override, the four-part reference of an external-source table in subsystems, `WindowsFs.ps1`, support guard. Not taken: the new demand for the user's confirmation before `-Force` (script messages and the SKILL.md section; the same for `remove-form` and `remove-template`), `disable-model-invocation` (one shared skill here), Python `meta-remove` (only the PowerShell runtime is shipped).

### Upstream sync 2026-12-24 (5688a4f) — unified `*-info` paging footer and limits

[`69a6715...5688a4f`](https://github.com/Nikolay-Shirokov/cc-1c-skills/compare/69a6715f99f0...5688a4fdbd71): eight PowerShell info scripts updated from merge base `29a3a9e` (unchanged between `29a3a9e` and `69a6715`; zero local code deltas prior to sync): `cf-info` v1.12 → **v1.13**, `form-info` v1.16 → **v1.17**, `meta-info` v1.17 → **v1.18**, `mxl-info` v1.7 → **v1.9**, `role-info` v1.7 → **v1.8**, `skd-info` v1.15 → **v1.17**, `subsystem-info` v1.7 → **v1.8**, `xdto-info` v1.3 → **v1.5**.

- **Unified two-line paging footer** (1188da99, b6ef9198, a2d4c838, 36fe312e, e548018a): replaces old truncation strings with `[TRUNCATED] Showing lines X-Y of N (M more).` + `NEXT PAGE (lines ...): /<skill> ...`. `Format-PagingCommand` preserves zero values, quotes values with spaces, leading `-`, backslashes or shell metacharacters using single quotes (escaping `'` as `''`), and keeps the caller's original path. `-Limit 0` disables truncation across all eight scripts; negative `-Offset` is clamped to `0`.
- **Tool-specific fixes**: `cf-info` prints `[INFO]` on out-of-range `-Offset` without duplicating the last line; `form-info` prints hints after the page and footer instead of counting them in line totals; `mxl-info` writes `[WARN]` to stderr when `-Limit` / `-Offset` / `-MaxParams` are explicitly passed with `-Format json` (86f03f39, d9a74960); `skd-info` applies pagination to `-OutFile` too, while `-Raw` outputs the full query and writes `[WARN]` to stderr if `-Limit` / `-Offset` are explicitly passed (e548018a, d9a74960); `xdto-info` switches all modes (package list, package overview, type properties, `used-by`) and `-OutFile` to unified line-based pagination (2a8fc92c).
- **Drift registry and not-vendored items**: `Format-PagingCommand` and `Get-PagingFooter` (authority `1c-meta-info/scripts/meta-info.ps1`) are registered in `tools/tests/vendored-drift.registry.json`. Python `*-info.py` ports and upstream test fixtures are not vendored.

### Upstream sync 2026-12-16 (5d65818) — `type+=` for borrowed types

[`84ea5e1...5d65818`](https://github.com/Nikolay-Shirokov/cc-1c-skills/compare/84ea5e14e9dc...5d658188f1e9): `meta-edit` upstream v1.78 → v1.79, downstream v1.80 → **v1.81** (PowerShell and Python; v1.80 was already assigned locally). Merge base `168f10a`; upstream did not touch either runtime in between.

- **`type+=` / `"type+"`** (3877219f) for borrowed attributes, tabular-section attributes and object `Type`: lists only the new types, writes `MultiState` + `xr:ExtendedProperty` + `xr:ExtendValue` (an own element gets a plain `Type`), skips types already added, needs source format 2.19+. `type=` on a borrowed element fails with a hint; an unborrowed reference type gets a `cfe-borrow` hint. Documented in `meta-manage.md`, `tools/1c-meta-edit/child-operations.md`, `json-dsl.md` and `properties-reference.md`.
- **Local deltas kept**: `add-form` / `add-template` refusal, the auto-validation gate under downstream directory names, `.dev.env` `SUPPORT_GUARD`, `-ExecutionPolicy Bypass` hints, `import-attribute`, `Sequence.Documents` / `FunctionalOptionsParameter.Use`. The only conflicts were the version lines.
- **Verified**: the three new upstream `meta-edit` cases pass in both runtimes; the full upstream `meta-edit` suite fails the same three cases before and after the merge; local `metadata-tools-regression.ps1 -Filter meta-edit*` 15/15 and `python-ports-regression.py --filter meta-edit*` 9/9.

### Local changes `2026-12-14` — protected removals and reference lists

- `meta-remove` v1.18 checks subsystem content for ten protected kinds and refuses referenced objects even with `-Force`. The shared scanner handles `pal:` and UUID-only XML values. The existing configuration property scan covers `DefaultStyle`.
- `meta-edit` v1.80 and `meta-validate` v1.51 (PowerShell and Python) support `Sequence.Documents` and `FunctionalOptionsParameter.Use`. The compiler already emits both lists. Keep the scalar `Use` of other kinds separate.

### Local feature `2026-12-07` — `meta-copy`, `meta-rename` and shared `MetadataReferences.ps1`

Two new local PowerShell tools (`tools/1c-meta-copy/scripts/meta-copy.ps1` v1.0, `tools/1c-meta-rename/scripts/meta-rename.ps1` v1.0) plus a shared reference-matching/rewriting library (`tools/_common/MetadataReferences.ps1`), written clean-room without copying external code:

- **Shared reference engine (`tools/_common/MetadataReferences.ps1`) + `meta-remove` v1.16 → v1.17:** extracts the case-insensitive boundary-checked BSL/XML reference scanner, full derived-type matrix, `Configuration.xml` `<Properties>` inspection and XML/BSL rewrite helpers (covering both XML text/CDATA nodes and qualified attribute values such as `<Command name="...">`, `<xr:Value name="Role.X">`, and `table="..."`) into `_common/MetadataReferences.ps1`. `meta-remove.ps1` dot-sources this module instead of maintaining an inline copy (and inherits 7 additional root metadata kinds from the shared map: `DocumentNumerator`, `CommonCommand`, `CommandGroup`, `Style`, `Bot`, `PaletteColor`, `IntegrationService`), and `meta-rename.ps1` / `meta-copy.ps1` reuse the exact same pattern tables and scanner with zero duplication.
- **`meta-copy` v1.0:** clones a metadata object (catalog, document, etc.) together with its directory — managed forms (`Ext/Form.xml` + `Module.bsl`), ordinary forms (`Ext/Form.bin`), templates (`SpreadsheetDocument`, `DataCompositionSchema`, `BinaryData`, `TextDocument`, `HTMLDocument`), `Ext/Predefined.xml`, `Ext/CommandInterface.xml`, commands, help and BSL modules. Regenerates every `uuid`, `xr:TypeId`, `xr:ValueId`, `xr:ObjectId` (never touching `xr:ClassId`) and `Predefined.xml` `Item/@id`, verifies zero UUID collisions against the source and intra-copy, updates `GeneratedType` names and self-references (including attribute-based refs, with `-KeepSelfReferences` opt-out for BSL/template bodies), registers the clone in `Configuration.xml` respecting `NEW_OBJECT_POSITION` (leaving `ConfigDumpInfo.xml` for the platform to regenerate on full load/dump), rolls back on mid-copy failure, enforces `SUPPORT_GUARD` and auto-runs `meta-validate`.
- **`meta-rename` v1.0:** renames a root metadata object preserving 100% of its UUIDs (asserted before and after across main XML, forms, templates and predefined data). Uses `WindowsFs.ps1` lock-aware moves (with safe two-step case-only rename and rollback on directory move failure), wraps post-move reference-update stages in explicit partial-state error diagnostics, updates own XML (`Name`, `GeneratedType`, self-refs) and subfiles, updates `Configuration.xml` `<ChildObjects>` in place and `<Properties>` slots, `Subsystems/**/*.xml` (including `Subsystems/*/Ext/CommandInterface.xml` `<Command name="...">`), `Roles/*/Ext/Rights.xml`, root `Ext/CommandInterface.xml`, `Ext/HomePageWorkArea.xml`, `ConfigDumpInfo.xml`, and all external XML (text + attribute refs) and BSL references (skipping BSL `//` comments, XML descriptive tags, and structural attributes), enforces `SUPPORT_GUARD` and auto-runs `meta-validate`.

Pinned by `meta-copy:` and `meta-rename:` regression cases in `tools/tests/metadata-tools-regression.ps1`, `vendored-drift.ps1`, and verified end-to-end by loading the copied and renamed configuration (including `Subsystems/*/Ext/CommandInterface.xml` and `Ext/HomePageWorkArea.xml`) into a real 1C 8.3.27.2130 infobase (`/LoadConfigFromFiles` + `/UpdateDBCfg` + `/CheckConfig` + `/DumpConfigToFiles`).

### Local fix `2026-12-07` — `meta-remove` complete reference check

`meta-remove` v1.15 → **v1.16** (local): closes three reference-check gaps that could leave broken references in a dump after deleting an object:

- **Case-insensitive BSL & XML matching with identifier boundaries** — replaces case-sensitive `.Contains()` checks with a fast case-insensitive `$objName` prefilter followed by case-insensitive boundary-checked regexes covering Russian/English plural managers (including `ПараметрыСеанса`, `ХранилищаНастроек`, `БиблиотекаКартинок`, etc.), singular query/metadata forms (`Справочник.X`, `Catalog.X`), Russian/English derived type names, `CommonModule` calls (`Name.<Method>`), and global string-literal lookups (`ПолучитьОбщийМакет`, `РольДоступна`, `ПолучитьФункциональнуюОпцию`). Also fixes own-directory exclusion to use a trailing path separator so deleting `Catalog.Foo` no longer skips `Catalogs/FooBar/*`, and restricts `CommonForm.<Name>` form-slot matching to `$objType -eq "CommonForm"`.
- **All derived XML types** — expands `$typeRefNames` to the full 1C `GeneratedType` matrix (`*Manager`, `*List`, `*Selection`, `*Record`, `*RecordSet`, `*RecordKey`, `*RecordManager`, `*TabularSection`, `*TabularSectionRow`, `Characteristic`, `BusinessProcessRoutePointRef`, `ConstantValueManager`/`ConstantValueKey`, `AccountingRegisterExtDimensions`, `RecalculationsManager`/`Recalculation*`, `DisplacingCalculationTypes*`/`BaseCalculationTypes*`/`LeadingCalculationTypes*`, `Sequence*`, `FilterCriterion*`, `SettingsStorageManager`, `WSReferenceManager`, `ExternalDataSource*`/`ExternalDataSourceTable*`).
- **Root `Configuration.xml` `<Properties>` assignments** — in addition to form slots (still cleared on `-Force`), inspects all non-descriptive `<Configuration>/<Properties>` elements (`DefaultRoles`, `StandaloneConfigurationRestrictionRoles`, `DefaultLanguage`, `CommonSettingsStorage`, `ReportsUserSettingsStorage`, `ReportsVariantsStorage`, `FormDataSettingsStorage`, `DynamicListsUserSettingsStorage`, `URLExternalDataStorage`, `DefaultReportAppearanceTemplate`, `AdditionalFullTextSearchDictionaries`, `DefaultStyle`, `DefaultInterface`, etc.) without double-reporting form slots or triggering on `<Comment>`/`<Synonym>`/`<Name>`.

Pinned by `meta-remove:` regression cases in `tools/tests/metadata-tools-regression.ps1`.

### Upstream sync 2026-12-06 (8b65398)

`meta-validate` v1.49 (local) → **v1.50** (PowerShell and Python), plus all ten other PowerShell validators (`cf-validate` v1.14 → **v1.16**, `cfe-validate` v1.39 → **v1.41**, `epf-validate` v1.12 → **v1.14**, `form-validate` v1.42 → **v1.45**, `interface-validate` v1.7 → **v1.9**, `mxl-validate` v1.12 → **v1.15**, `role-validate` v1.10 → **v1.12**, `skd-validate` v1.9 → **v1.11**, `subsystem-validate` v1.8 → **v1.10**, `xdto-validate` v1.7 → **v1.10**) and `add-template` v1.30 → **v1.31** (see also `mxl-manage.md` and `template-manage.md`).

- **Cross-validator foreign-root diagnostics** (9c5141a, 4b97a05, 30b7d13, 2568ec1): new shared inline family `Get-ForeignValidatorHint` / `foreign_validator_hint` (authority: `meta-validate`, registered in `tools/tests/vendored-drift.registry.json`). Passing a foreign XML file fails immediately with `1. Wrong validator: this is <family> — use /<skill> "<path>"`, closing false greens in `cf-validate` on extension roots and `mxl-validate` on arbitrary XML. Early errors in `meta-validate` include the offending file path.
- **`meta-validate` partial roots and batch output** (9c5141a, 30b7d13): `Configuration`, `Subsystem` and `XDTOPackage` move into `partialValidatorTypes` — basic structural checks (root, uuid, Name, enum properties, check 26) still run and exit 0 when valid, with a `[WARN]` pointing to `cf-validate` / `cfe-validate` / `subsystem-validate` / `xdto-validate`. Removing `Configuration` from `structuralOnlyTypes` supersedes the local `2026-12-04` workaround and keeps `Configuration` out of check 17 `knownRoots`. Batch mode counts partial runs separately (`partial (wrong validator)`) and appends an 8-character SHA-1 hash of each input path to `-OutFile` so same-leaf objects do not overwrite each other.

Local deltas kept: all `meta-validate` checks (6a–6d, 2, 6f, 6g, 6h, 8, 12, 16a) in both runtimes; `cfe-validate` checks 11 & 12; `epf-validate` `CommonForm.*` check 5; `form-validate` checks 12, 22, 28, 29; `mxl-validate` B2 descriptor redirect; `skd-validate` `.dev.env` `V8_XSD_PATH`; `add-template` `.dev.env` `SUPPORT_GUARD`, XML-path `-ObjectName` and `PositionalBinding=$false`. The eleven non-vendored Python ports, upstream test fixtures, `check-validator-routing.mjs` and test-runner commits (`83efe32`, `b9b0092`, `23f1948`, `8b65398`) are not shipped directly; routing-map parity and regression cases are pinned in `tools/tests/`.

### Local fix `2026-12-04` — root `Configuration.xml` is accepted

`meta-validate` v1.48 → **v1.49** (PowerShell and Python): the root `Configuration` type receives the existing structural-only checks (root, uuid, Name, format and enum properties) instead of `Unrecognized metadata type`. This is deliberately not a second full configuration validator: `cf-validate` and `dump-validate` still own composition and reference integrity. Both runtimes are pinned against the existing `config-dump` fixture: a valid root passes and an invalid configuration `Name` still fails.

### Upstream sync 2026-12-03 (168f10a)

`meta-edit` upstream v1.77 → v1.78, downstream v1.78 → **v1.79** (PowerShell and Python; the downstream number advances because v1.78 was already assigned locally). For an adopted catalog or chart of characteristic types, `add-predefined` now requires format 2.19+, writes `PropertyState Predefined=Extended` and marks new items `ExtensionState=Native`. It deliberately leaves the code properties unchanged; fresh `cfe-borrow` shells inherit them. All local refusals, the validator contract, `import-attribute` and the `.dev.env` support guard are preserved.

### Upstream sync 2026-11-27 (29a3a9e)

`meta-validate` v1.47 → **v1.48** (PowerShell and Python): adds `PaletteColor` to `structuralOnlyTypes` so 8.5 palette colors pass basic structural validation instead of failing as unrecognized. All local checks (6a–6d, 2, 6f, 6g, 6h, 8, 12, 16a) kept. Newly vendored **`meta-decompile` v0.71** (`tools/1c-meta-decompile/scripts/meta-decompile.ps1`, PowerShell-only, for drafting new objects by analogy). `meta-compile`, `meta-edit`, `meta-info` and `meta-remove` did not change.

### Local fix `2026-11-25` — nested runs pass `-ExecutionPolicy Bypass`

`meta-edit` v1.77 → **v1.78** (both runtimes) and `meta-compile` v1.132 → **v1.133**: the nested `meta-validate` launch of `meta-edit.ps1` and the batch child of `meta-compile.ps1` now pass `-ExecutionPolicy Bypass`; the `form-add` / `add-template` hints that `meta-edit.ps1` and `meta-edit.py` print carry it too, so an agent copying a hint does not hit the policy error. `/doctor` (`content/commands/doctor.md`) got the flag in its `validate-rules.ps1` command.

### Local feature `2026-11-25` — ScheduledJob `schedule` writes `Ext/Schedule.xml`

`meta-compile` v1.131 → **v1.132**, local: only the object properties of a `ScheduledJob` were written, so no tool could set a schedule and agents copied `Ext/Schedule.xml` from a neighbouring job. The new key `schedule` (all sub-keys optional: `beginTime` / `endTime` / `completionTime`, `beginDate` / `endDate`, `daysRepeatPeriod`, `weeksPeriod`, `repeatPeriodInDay`, `repeatPause`, `completionInterval`, `dayInMonth`, `weekDayInMonth`, `weekDays`, `months`) writes `ScheduledJobs/<Name>/Ext/Schedule.xml` in the Designer shape (UTF-8 BOM, tabs, CRLF, `version` = detected format). No key, no file. An unknown sub-key or an out-of-range value is refused before anything is written; `schedule` on another object type is refused. `ent:DetailedDailySchedules` is out of scope. Pinned by `tools/tests/metadata-tools-regression.ps1`; verified by loading the result into a file infobase on 8.3.24 and dumping it back.

### Local feature `2026-11-25` — `modules: false`

`meta-compile` v1.130 → **v1.131**, local: it always wrote empty `Ext/ObjectModule.bsl`, `ManagerModule.bsl`, `ValueManagerModule.bsl` and `RecordSetModule.bsl` stubs for the types that have them, so a report on a DCS with no code needed the files deleted by hand. The top-level definition key `modules: false` (default `true`) skips them and creates no `Ext/` directory just for them. `Module.bsl` of CommonModule / HTTPService / WebService and `CommandModule.bsl` of CommonCommand are not affected, existing files are never deleted. A non-boolean value is refused before anything is written. Pinned by `tools/tests/metadata-tools-regression.ps1`.

### Upstream sync 2026-11-17 (4fc37e1)

`meta-compile` v1.126 → **v1.130**, `meta-edit` v1.73 → **v1.77** (both runtimes), `meta-validate` v1.45 → **v1.47** (both runtimes), `meta-info` v1.16 → **v1.17**. `meta-remove` did not change. `meta-decompile` is not vendored.

- **`meta-edit` types** (292fbfbf): `ValueStorage` / `ХранилищеЗначения` is `v8:ValueStorage`. `xs:base64Binary` is `BinaryData` (`ДвоичныеДанные`), not storage.
- **`meta-validate` check 26** (a123b039, 65b3114b): an unlimited `String` on a dimension, a data separator, or a property whose `Indexing` is not `DontIndex`. Load can pass and `/UpdateDBCfg` then fails. ERROR. Objects without those deep rules are skipped.
- **Primitive types** share `Parse-PrimitiveType` (9721c8b0). Stored-attribute defaults stay the compiler's own arguments; the SKD unlimited default is under `skd-manage.md`. Boolean flags use `Get-DslBool`.
- **`meta-info`**: a string is `Строка(length)` or `Строка(length,fixed)`; a number is `Число(digits,fraction)` or `Число(digits,fraction,nonneg)`. Missing qualifiers are printed as what the platform reads (string length 0, number 0,0), not as a bare `Строка` / `Число`.

Local deltas kept: `meta-compile` refuses an existing object unless `-Force`; `import-attribute` (2026-11-08, below) is still PowerShell only; `add-form` / `add-template` are still refused.

### Local fix `2026-11-08` — `meta-edit import-attribute`

Support request: an attribute of the previous version has to move onto a new vendor dump (format 2.21, 8.5.1) with its uuid; `add-attribute` gives a new uuid, which stays correct for a new attribute. `meta-edit.ps1 -Operation import-attribute -SourceFile <previous object XML> -Value <Name>` (batch with `;;`) copies the source's native `<Attribute>` element as it is, uuid and every property included, after the last attribute of the target. Refused with exit 1 and nothing written: source and target are not the same object (kind and name; the object uuid is not compared), the same file, a source attribute that is missing or has an invalid uuid, a target attribute of that name with other content, the name taken by another child, the uuid already used anywhere in the target file (attribute `uuid`, `xr:TypeId` / `xr:ValueId`), a namespace prefix the attribute uses that the target root declares differently. A target attribute identical to the source (up to line endings) is skipped; when nothing is left to import the file is not written and the run exits 0. The save path is the usual one (BOM, target EOL, compact tags), the support guard and the `meta-validate` gate apply; if `meta-validate` fails after the write, the target's original bytes are written back and its exit code is returned. There is no configuration-wide uuid check in `meta-edit` — run `uuid-check` on the dump. `meta-edit.py` does not have the operation yet.

Verified with a synthetic 2.21 test set under Windows PowerShell 5.1 (import, repeat, batch, other catalog, document of the same name, same file, invalid uuid, conflicting attribute, uuid collision, missing attribute, failed validator, `-SourceFile` misuse), `meta-validate` on every result; no case in `tools/tests` yet.

### Upstream sync `2026-11-01` (`2e75b0f`)

Scripts refreshed from [Nikolay-Shirokov/cc-1c-skills](https://github.com/Nikolay-Shirokov/cc-1c-skills) `2e75b0f`: `meta-compile` v1.69 → **v1.126**, `meta-edit` v1.24 → **v1.73** (`meta-edit.py` to the same commit), `meta-validate` v1.13 → **v1.45** (both runtimes), `meta-info` v1.4 → **v1.16**, `meta-remove` v1.5 → **v1.15**. `meta-dsl-spec.md` and the `meta-edit` references (`json-dsl.md`, `child-operations.md`, `properties-reference.md`) follow upstream HEAD. External data sources (compile / edit / info / remove / validate) and format 2.21 (8.5) come with HEAD; every script has `[CmdletBinding(PositionalBinding=$false)]`.

- **`meta-compile`** — XML the platform refused is no longer written: a `Constant` without `valueType` is `String(10)` (was `<v8:Type>Constant</v8:Type>`, which failed the whole load); `numberLength: 0` drops `Number` from the default `InputByString`; an unknown bare type name is refused with the valid forms instead of reaching the XML verbatim, DBMS spellings (`varchar(n)`, `numeric(p,s)`, `integer`, `timestamp`, `bytea`, …) are translated and `BinaryData` is its own type; `WebService` writes `XDTOPackages` as a list plus `DescriptorFileName`, multilingual service synonyms are language items, `HTTPService` accepts `ReuseSessions=Use`; lower-case kinds, `"Документ.Имя"`, `None` periodicity, `FillChecking=ShowWarning`, dimension `TypeReductionMode` and ISO dates on pwsh 7.5+ are handled; the labels `meta-info` prints are accepted as input; `Detect-FormatVersion` measures characters.
- **`meta-edit`** — a failed operation is exit 1 with nothing written (was `[WARN]` and exit 0: a missing element, `add-registerRecord` on a borrowed document); `modify-property` normalizes enum values, matches keys case-insensitively, writes empty multilingual properties as XML and handles `CodeLength` / `NumberLength` `0`; removing forms / templates is refused; external-source fields, tables and functions; `meta-edit.py` compares DSL keys case-insensitively.
- **`meta-validate`** — false ERRORs removed: empty `<Type/>`, IntegrationService / Bot, subscription sources as `v8:TypeSet`, `xr:Item` journal content, `TypeReductionMode` (a 2.18 property, was declared 2.20 — an error on nearly every 8.3.25 / 8.3.26 object). New checks 7b (standard-attribute and `LineNumber` names), 15 (commands), 20 (default / choice form references), 21 (external-source tables), 22 (type-name grammar), 23 (type sets), 24 (format versions), 25 (multilingual strings); tested format range 2.17–2.21.
- **`meta-info`** — standard-attributes block (owner, code, number, value type), type sets shown as types, clean command names, external data sources.
- **`meta-remove`** — `Configuration.xml` is scanned for references (configuration-level form slots are listed, cleared only with `-Force`); external-source tables removed as `ExternalDataSource.<Source>.Table.<Table>`; one pass over the configuration instead of two.

Local deltas re-applied: `.dev.env` first for `SUPPORT_GUARD` (fail-closed on an unreadable support state) and `NEW_OBJECT_POSITION` in every guard / registration copy (`.v8-project.json` stays the fallback; upstream now uses the same `end` / `byName` design and byte-preserving registration); `meta-compile` exit 3 for an unregistered object and batch runs in the same PowerShell edition; `meta-edit` (both runtimes) refuses `add-form` / `add-template` before any write, resolves its validator under `1c-meta-validate`, refuses before the write when it is missing, keeps `-NoValidate` as the only opt-out and propagates the validator's exit code; upstream's new EPF / ERF auto-validation (`372510bb`) is mapped to `1c-epf-validate` with the same refusal (Python runs the PowerShell script, refuses without a host); `meta-validate` keeps 6a–6d, 2, 6f, 6g, 6h, 8, 12, 16a.

Deliberate deviations:
- **No silent overwrite** — `meta-compile` on an object whose XML exists exits 1 before writing unless `-Force` is passed. Upstream only warns (`123d6e32`); a recompile gives the object a new uuid and breaks the link to the infobase object.
- **Versions** — the local 1e / 6e (every file carries the `Configuration.xml` version, ERROR) are replaced by upstream check 24, measured on 8.3.27 (`a9086180`, `f421ce3d`): a body out of step with its descriptor is an ERROR, a descriptor out of step with the dump a WARN.
- **No double reports** — 6f keeps only the form-role rule (resolution is check 20, which also accepts foreign and common forms the old 6f rejected); upstream's cross-kind name block is folded into the local 8, which also covers addressing attributes and accounting flags; check 22 skips types 16a already reported.

Verified: a configuration of seven objects built by `meta-compile` (catalog with DBMS-typed attributes, `Constant` without `valueType`, enum, document with `numberLength: 0`, periodic information register, HTTP service with `ReuseSessions=Use`, common module) loads with `/UpdateDBCfg` into a fresh file infobase on 8.3.27.2130, and both `meta-validate` runtimes accept every object.

### Local fix `2026-09-25` — versions, generated types, default forms, name clashes

`meta-validate` v1.13, both runtimes with identical messages: object, form descriptor and `Form.xml` versions equal `Configuration.xml` (1e, 6e); every GeneratedType category is required and named exactly (2); `Default*Form` / `Auxiliary*Form` resolve to a declared form of the right role (6f); no `Description` / `Code` binding when the length is 0 (6g) and a warning when the default object form hides a mandatory `Description` nobody assigns (6h); case-insensitive name uniqueness shared by attributes, tabular sections, dimensions and resources (8); `Periodicity` and `DefaultRecordSetForm` forbidden in an information register (12); `cfg:Catalogs.X` is an error (16a). Over all 10 965 ERP objects none of the new error checks fires; 6h warns on 6 attached-file / exchange catalogs.

### Local fix `2026-09-13` — refuse false-success template additions

Both `meta-edit` runtimes refuse `add-template` before any write, including aliases and mixed JSON. The error points to the existing PowerShell template scaffold and requires an explicit template type. No partial registration is presented as a completed template.

### Upstream sync `2026-07-30`

Scripts refreshed from [Nikolay-Shirokov/cc-1c-skills](https://github.com/Nikolay-Shirokov/cc-1c-skills): `meta-compile` v1.12 → **v1.68**, `meta-edit` v1.6 → **v1.23**, `meta-validate` v1.3 → **v1.12**, `meta-info` v1.2 → **v1.4**, `meta-remove` v1.1 → **v1.5**.

- **Support gate** — `meta-edit` / `meta-compile` refuse to touch an object of a typical configuration that is locked ("на замке"); `meta-remove` refuses to delete an object still on support. See [support-manage.md](support-manage.md).
- **`meta-compile`** — many more object types authorable from the DSL (`CommonPicture`, `CommonTemplate`, `SessionParameter`, `CommonCommand`, `CommandGroup`, `CommonAttribute`, `FunctionalOptionsParameter`, `WSReference`), format 2.20 properties (platform 8.3.27), command-group validation, better auto-synonym derivation. Full grammar: [`meta-dsl-spec.md`](../tools/1c-meta-compile/meta-dsl-spec.md).
- **`meta-edit`** — structural attribute properties are now editable point-wise: `Format` / `EditFormat` / `ToolTip` / `ChoiceForm`, `MinValue` / `MaxValue`, `LinkByType` / `ChoiceParameterLinks`, `ChoiceParameters`, `FillValue`; list properties `DataLockFields` / `RegisteredDocuments`; `add-predefined` for predefined items; create-if-missing for properties with a type guard.
- **`meta-validate`** — checks that referenced types exist, validates object commands (group + parameter rule), version-dependent properties and the `LineNumberLength` range, `MDObjectRef` reference shape, and rejects reserved attribute names in a type-aware way.
- **`meta-info`** — prints the object's support state and the type presentation for reference objects.

### Earlier Additions (upstream `w-2026-05-17`)

The PowerShell scripts under `tools/1c-meta-{compile,edit,info,remove,validate}/scripts/` were refreshed from [Nikolay-Shirokov/cc-1c-skills](https://github.com/Nikolay-Shirokov/cc-1c-skills). Highlights:

#### `meta-compile` — new properties and stricter type rules

- **Catalog properties** are now driven by JSON (no more hard-coded values): `limitLevelCount`, `levelCount`, `foldersOnTop`, `subordinationUse`, `codeSeries`, `quickChoice`, `choiceMode`. Hand-edit of XML is no longer required for non-default settings.
- **`owners`** — array of catalog owners with shorthand syntax.
- **`multiLine: true`** (or flag `| multiline`) on an attribute marks it as multiline.
- **`choiceHistoryOnInput`** on attributes — controls history-based auto-completion when entering a reference value.
- **Default for `quickChoice`** aligned with real configurations: catalogs / chart-of-characteristic-types / chart-of-accounts / chart-of-calculation-types / exchange plans default to `false`; enums default to `true` (≈95% / ≈99% match across real configs).
- **Manager modules** are now created alongside the object module for **reports and data processors** — required for reports that override `НастроитьВариантыОтчета`. Constants get manager and value-manager modules; enums get a manager module.
- **Empty `Ext/` folders** no longer created for constants, enums and document journals — they previously caused the platform to wipe extension modules on load.
- **Register-attribute properties** are filtered by register kind: AccumulationRegister / AccountingRegister / CalculationRegister attributes no longer get attribute-only properties the platform silently dropped. InformationRegister keeps the full set.
- **System enum values** in properties (`RegisterType`, `WriteMode`, `Periodicity`, …≈20 more) now accept synonyms and are case-insensitive — typical model errors like `Balances` → `Balance` or Russian variants no longer break the build.
- **Strict validation of enum values**: an unknown value for a known property gives a clear error instead of leaking into XML.
- **Format version** auto-detected from the nearest `Configuration.xml` (8.3.27+, 8.5).

#### `meta-edit`

- Same synonym dictionary and case-insensitivity for system enum values, applied in `modify-attribute` / `modify-property` and when parsing `fillChecking` / `indexing`.

#### `meta-validate`

- Empty register check (no dimensions, no resources, no attributes — platform refuses to load).
- Document-movements pointing to a non-existent register are reported.

#### `meta-remove`

- Returns exit code 1 when the object is not found (was silently 0).

## mxl-manage.md

### Local fix `2026-12-28` — `Columns` named areas with `beginColumn=-1` in `mxl-render` and `mxl-info`

- `mxl-render` v1.3 → **v1.4** (local tool, not vendored): normalizes the platform sentinel `beginColumn=-1` on `Columns` areas (when `endColumn >= 0`) to `0` at load time so `-Area`, `Rows|Columns` intersections, column header numbers, and top column-area label bands treat `0-N` identically to `1-N` (while keeping unbounded `-1..-1` areas untouched).
- `mxl-info` (v1.9, local delta on top of `5688a4f`): displays `Columns` areas with `beginColumn=-1` and `endColumn >= 0` as 0-based `cols 0-<endColumn>` (instead of `cols -1-<endColumn>`) and sorts them at column `0` instead of `-1`, preserving the format of ordinary `Columns`, `Rows`, and `Rectangle` areas and keeping raw XML `beginCol: -1` in `-Format json` (cross-checked with 1-based `mxl-decompile` `0-N` notation).
- Pinned by new regression cases in `tools/tests/metadata-tools-regression.ps1`.

### Upstream sync 2026-12-28 (081855f)

[`444d6a8...081855f`](https://github.com/Nikolay-Shirokov/cc-1c-skills/compare/444d6a8f3379...081855f072c3) includes `3d003b7` and `081855f`. The next merge base for `mxl-compile` and `mxl-decompile` is `081855f`; `mxl-validate` did not change and stays at `444d6a8`.

- `mxl-decompile` v1.33 → **v1.34** and `mxl-compile` v1.65 → **v1.67** (previous base `444d6a8`) preserve the platform sentinel `beginColumn=-1` on `Columns` named areas during decompile → compile round-trip (`cols: "0-N"` with `N >= 1`). The compiler determines `Columns` / `Rows` / `Rectangle` from the axes declared (`HasRows` / `HasCols`) rather than coordinate sign alone, normalizes `0-N` to `1-N` when `rows` are also present, and rejects standalone `"0"` / `"0-0"` as a reversed range. As upstream notes, the `0-N` sentinel is a round-trip detail and is not added to the DSL instructions.
- Local behaviour retained in both scripts: support checks before directory creation, A4 width targets of 820 and 1196, print settings after named items, control validation, single-group wrapping (`@()`), JSON-only stdout without `-OutputPath`, and statistics only with `-OutputPath`.
- Added round-trip and negative range cases to `tools/tests/metadata-tools-regression.ps1`. Python MXL ports are not shipped in this skill.

### Upstream sync 2026-12-28 (444d6a8)

[`e4589dd...444d6a8`](https://github.com/Nikolay-Shirokov/cc-1c-skills/compare/e4589dd8eefc...444d6a8f3379) includes `5508b94` and its review fixes. The next merge base for these three PowerShell scripts is `444d6a8`.

- `mxl-compile` v1.64 → **v1.65** and `mxl-decompile` v1.32 → **v1.33** (previous base `29a3a9e`) preserve whole-row and whole-column merges, their exceptions and ranges with no starting cell. The compiler deduplicates exception indices, orders the records and omits zero width on ordinary merges. An exception with its own column layout stays separate in JSON.
- `mxl-validate` v1.15 → **v1.16** (previous base `8b65398`) checks row bounds and layout IDs on both kinds of unmerge records. Check 9 also handles empty heights and short unknown layout IDs.
- Local behaviour retained: support checks before directory creation, A4 width targets of 820 and 1196, print settings after named items, control validation, single groups, JSON-only stdout and descriptor redirection. The decompiler counts all merge kinds only in the file-output summary. The validator now resolves a bare file name relative to the current directory when looking up the layout.
- Updated the local DSL reference and added round-trip and invalid-row cases to `tools/tests/metadata-tools-regression.ps1`. This skill ships only the PowerShell tools for MXL.

### Local fix `2026-12-25` — EDT `Template.mxlx`, template directory resolution, and `-Area` filter in `mxl-info`

`mxl-info.ps1` (v1.9):
- Resolves a template directory passed to `-TemplatePath` (`Ext/Template.xml`, else `Template.mxlx`) and falls back to `Template.mxlx` for `-ProcessorName`/`-TemplateName`; uses `-LiteralPath`.
- Derives the template name from the parent of `Ext` for Designer `Ext/Template.xml`, and from the direct parent directory for EDT `Template.mxlx` (previously printed `Templates` on EDT paths).
- Prints `Поддержка: не определена (EDT)` for `.mxlx` at the call site instead of calling `Get-SupportStatusForPath` (which inspects only Designer `Ext/ParentConfigurations.bin` and misreported EDT templates as unsupported).
- Adds optional `-Area` (alias `-AreaName`) to filter `Named areas`, `Parameters by area`, `Text content`, and JSON `areas[]` to a single named area or named drawing (exit `1` listing available names when missing; forwarded in paging commands without modifying `Format-PagingCommand`).

### Local fix `2026-12-24` — `mxl-render` v1.3: column/rectangle/intersection area cropping, EDT `Template.mxlx`, `-MaxWidth`, binary `.mxl` guard

`mxl-render` v1.2 → **v1.3** (local tool of this ruleset, not vendored):

- **Named-area cropping:** `-Area` previously cropped only rows (so `Rectangle` kept full layout width, `Columns` drew the whole layout unchanged, and `Rows|Columns` intersections failed). It now crops columns for `Columns` and `Rectangle`, supports `Rows|Columns` intersections (matching `mxl-info` / `GetArea`), clips cross-boundary merges and text cleanly, updates column header numbers to the visible slice and prints `Columns drawn:`. Unknown names still exit `1` without writing a PNG, print `(none)` when no areas exist and distinguish `NamedItemDrawing` from cell areas.
- **EDT `Template.mxlx` and binary `.mxl`:** resolves EDT template directories (`Templates/<Name>` → `Template.mxlx`), EDT `.mdo` descriptors (`<Name>.mdo` → sibling `Template.mxlx`) and name-based lookup, derives `<Owner>.<Template>` (or `<Template>` for `CommonTemplates`) instead of `Templates` / `CommonTemplates`, and refuses binary `.mxl` (`MOXCEL`) with a clear error before XML parsing.
- **Width cap:** new `-MaxWidth` parameter (default `15000`, min `200`) draws a wider canvas (gutters included) at the largest scale that fits and prints a `Scale:` line; a layout that does not fit at `0.02` is refused with exit `1` and no PNG. `-MaxHeight` no longer lets the canvas run up to 4 px over the limit, and a limit that fits no visible row is refused the same way, naming the height it needs, instead of saving a picture of the margins. So is a slice whose rows are all hidden.
- **Cut merges and drawings:** text of a vertical merge and the outline of a drawing keep their place in the layout when `-Area` or `-MaxHeight` cuts them (before, the text was refitted to the visible part and a drawing that began above the slice or ended below it was skipped). A drawing that ends past the last column is drawn too.
- Pinned by new Windows regression cases in `tools/tests/metadata-tools-regression.ps1`.

### Upstream sync 2026-12-24 (5688a4f)

[`69a6715...5688a4f`](https://github.com/Nikolay-Shirokov/cc-1c-skills/compare/69a6715f99f0...5688a4fdbd71): `mxl-info` v1.7 → **v1.9** (merge base `29a3a9e`). Unified two-line paging footer (`Format-PagingCommand` / `Get-PagingFooter`), `-Limit 0` (unlimited), negative `-Offset` clamped to `0`; with `-Format json`, full JSON is always emitted and explicitly passed `-Limit`, `-Offset` or `-MaxParams` print `[WARN]` to stderr listing the ignored options. Full combined note under `meta-manage.md`.

### Upstream sync 2026-12-06 (8b65398)

`mxl-validate` v1.12 → **v1.15** (4b97a05, e78cbab, 30b7d13, 2568ec1, with `Get-ForeignValidatorHint` from 9c5141a).

- **Root guard**: requires `<document xmlns="http://v8.1c.ru/8.2/data/spreadsheet">` or an empty legacy `<SpreadsheetDocument xmlns="http://v8.1c.ru/spreadsheet/document"/>` scaffold. Non-empty legacy `<SpreadsheetDocument>` is rejected; foreign 1C XML roots report the matching validator (`Wrong validator: ...`) instead of passing silently.
- **Empty platform document**: accepts a platform-exported `<document>` with `height=0` and only an empty row placeholder at index 0 (`<row><empty>true</empty></row>`).

Local delta kept: B2 descriptor redirect (`Templates/<Name>.xml` → `Templates/<Name>/Ext/Template.xml` when the layout exists).

### Local fix `2026-11-26` — the width unit measured on the platform; `mxl-compile` page targets 820 / 1196

A column-width unit of `Template.xml` is 1/8 of `ШиринаКолонки` (`10` is written as `80`) = 7/8 px at 96 dpi = 0.2315 mm. Measured on 1C 8.3.27 through COM automation on an empty file infobase: the layout read by `СериализаторXDTO` (root renamed `SpreadsheetDocument`, `languageSettings` dropped), `КоличествоСтраниц()` at 100 % on `Microsoft Print to PDF`, the left margin widened until the sheet splits. Six ZUP layouts: 0.2313–0.2335 mm per unit; their page count on A4 portrait with 10 mm margins matched the width for all six. `mxl-compile`'s `"page"` targets were 540 / 780 — about the A4 print width in points, not in width units — so a layout compiled to A4 portrait came out about 125 mm wide, two thirds of the sheet. They are now **820 / 1196** (190 / 277 mm), and `defaultWidth` is rounded down so the total stays within the target; compiled test layouts measured 189.0 mm (817 units) and 274.7 mm (1 187 units), one page wide. `mxl-render` v1.2 reports millimetres and draws at the measured scale (it took 1 px = 0.26 mm before, 14 % too wide).

### Local fix `2026-11-26` — `mxl-validate` with the descriptor path checks the layout

The descriptor branch (B2: `Templates/<Name>.xml` → `Templates/<Name>/Ext/Template.xml`) ran only when the given path did not exist. A descriptor always exists, so `mxl-validate` checked the descriptor itself and printed `Validation OK: Template.<Owner> (5 checks)`. The branch now redirects any existing `.xml` that is not `Template.xml` when its `Ext/Template.xml` is there. Checked on ZUP's `ВедомостьУплатыАДВ_11.ПФ_MXL_ФормаАДВ_11`: the descriptor, the directory, `…/Template.xml` without `Ext` and `Ext/Template.xml` now give the same `Validation OK: Template.ПФ_MXL_ФормаАДВ_11 (6 checks)`; the `mxl*` cases of `tools/tests/metadata-tools-regression.ps1` pass (7/7).

### Upstream sync 2026-11-17 (4fc37e1)

`mxl-compile` v1.61 → **v1.64**, `mxl-validate` v1.11 → **v1.12**. `mxl-decompile` and `mxl-info` did not change.

- Boolean flags in `mxl-compile` use `Get-DslBool` (the `cf-manage.md` contract).
- `mxl-validate` prints the findings header without `-Detailed` (d51ceb85), the same way `form-validate` does.

Local delta kept: `.dev.env` `SUPPORT_GUARD` fail-closed in `mxl-compile`.

### Local fix `2026-11-16` — `mxl-decompile` stdout is the JSON alone

Support ticket 6451045a: without `-OutputPath` the script wrote the JSON with `Write-Output` and then two statistics lines (`Areas: …`, `Fonts: …`) with `Write-Host`. Under `powershell.exe -File` host output goes to the same stdout, so a caller parsing stdout failed (`json.loads`: «Extra data: line 2 column 6»). The statistics lines are now printed only together with `-OutputPath`, after `[OK] Decompiled: …`, as before; without it stdout is the JSON and nothing else. The JSON, the `-OutputPath` file and the `-OutputPath` console output are unchanged. The pinned upstream (`2e75b0f`, v1.32) prints the statistics in both modes.

Verified under Windows PowerShell 5.1 (`powershell.exe -NoProfile -File`) on a compiled two-column layout: stdout without `-OutputPath` parses as one JSON document, the `-OutputPath` file is byte-identical to the one written before the fix; no case in `tools/tests` yet.

### Upstream sync 2026-11-01 (2e75b0f)

Scripts refreshed from [Nikolay-Shirokov/cc-1c-skills](https://github.com/Nikolay-Shirokov/cc-1c-skills) `2e75b0f`, compiler and decompiler together (they share the DSL): `mxl-compile` v1.4 → **v1.61**, `mxl-decompile` v1.0 → **v1.32**, `mxl-info` v1.2 → **v1.7**, `mxl-validate` v1.1 → **v1.11**. The DSL is now described in our own reference [`mxl-dsl-spec.md`](../tools/1c-mxl-compile/mxl-dsl-spec.md) (English, written from upstream's `docs/mxl-dsl-spec.md` and `mxl-compile/reference/*.md`; upstream's test snapshots are not vendored); [mxl-manage.md](mxl-manage.md) was rewritten around it.

- **Fixes:** `parameter`, `detailParameter`, area / drawing names and `faceName` are XML-escaped (9b202555, upstream #121 — `Discount <> 0` gave an unloadable layout); `mxl-decompile` writes to an absolute `-OutputPath` (ccbbecbc — it was glued onto the cwd); `mxl-compile` creates the destination directory (4833c3b7); a cell without `col` is laid out instead of becoming column −1 (f33436ad); texts in every template language, not only `ru` (fc792bfe); fractional font sizes are kept (f6a478c8); a cell with only a drill-down parameter is kept (66bb2856).
- **New DSL:** column layouts (`columnSets`, area `columnSet`) and named areas bound to them (`namedAreas`, b32bb589); `columnStyles`; row format; every format property in styles; multilingual text and `textLanguages`; input-field cells — `valueType`, `controlType` (the key was `control` upstream for a while, renamed after our pin, so it never existed here), `value`; cell notes; row / column groups; header, footer and `printSettings`; the picture palette and drawings; font references. `mxl-validate` gained checks 13 (input-field cells) and 14 (groups) and reports malformed XML with its location; `mxl-info` too.
- **Format:** the version is taken from the target `Configuration.xml` / external-object root (2.17 outside a configuration); 2.21 adds `xmlns:pal` (5c3449d6).
- **Behaviour changes:** an unknown enum value, line style, `printSettings` key, `controlType` or drawing type is now exit 1 instead of being dropped (v1.4 silently ignored e.g. `valign: "bottom"`, which is now honoured); enum values are case-insensitive; the old spellings `align`, `valign`, `wrap`, `border` as a side list and `borderWidth` are synonyms; a format gets a font only from a style's `font` key (`fonts.default` is no longer applied to every format); unstyled cells reference no format. The decompiler emits canonical keys and positional cells.
- **Round trip:** upstream rebuilds 7 of 10 platform-made layouts of its control set byte-for-byte; the other three differ only in stale column widths left in cell formats. With our scripts, 13 of upstream's 14 Configurator-saved round-trip fixtures rebuild byte-for-byte (the 14th, a vendor print form, loses only palette leftovers: stale widths / heights in cell formats, a zero-height row format). Merges not bound to a cell, chart contents and the print area are still lost.
- **Local deltas kept:** `.dev.env` `SUPPORT_GUARD` first and fail-closed on an unreadable `ParentConfigurations.bin` in `mxl-compile` (the one merge conflict — kept beside upstream's `ProviderPath` / `GetFullPath` lookup).
- **Local deviations, new:** `mxl-compile` runs the support guard *before* creating the destination directory (upstream created it first, so a refusal left an empty directory); writes `printSettings` after the named items, where 8.3.27 and 8.5.1 put it (upstream wrote it before `<merge>`; its only platform fixture had neither merges nor named items); refuses a control kind such as `"checkbox"` in the base64 `control` key (it went into the XML as garbage settings). `mxl-decompile`: a layout with exactly one row group (and no column groups) threw "A hash table can only be added to another hash table" — the PowerShell port unrolled the single-group array; fixed at the call site.
- **Verified** on throwaway file infobases: a compiled layout with header / footer, print settings, input-field cells, a note, a row group, a bound column layout, a picture and escaped `<` / `&` builds into an EPF and dumps back on 8.3.27 and 8.5.1; the platform's dump decompiles and recompiles byte-for-byte (8.5.1 into a 2.21 tree, with `xmlns:pal`). Pinned by `tools/tests/metadata-tools-regression.ps1` (eight MXL cases).

### Upstream sync `2026-07-30`

Scripts refreshed from [Nikolay-Shirokov/cc-1c-skills](https://github.com/Nikolay-Shirokov/cc-1c-skills): `mxl-compile` v1.1 → **v1.4**, `mxl-info` v1.0 → **v1.2**; `mxl-decompile` / `mxl-validate` unchanged. `mxl-compile` enforces the vendor support gate ([support-manage.md](support-manage.md)); `mxl-info` prints the support state of the layout's owner.

### Earlier Additions (upstream `w-2026-05-17`)

The PowerShell script `tools/1c-mxl-validate/scripts/mxl-validate.ps1` was refreshed from [Nikolay-Shirokov/cc-1c-skills](https://github.com/Nikolay-Shirokov/cc-1c-skills). Highlights:

- **Universal validator improvements** — one-liner output by default (`-Detailed` for the full per-check trace); accepts both `Template.xml` and a folder path; universal `-Path` parameter alongside legacy `-TemplatePath`.

The compile/decompile/info scripts (`mxl-compile`, `mxl-decompile`, `mxl-info`) were not refreshed — no significant upstream changes for them in this period.

## role-manage.md

### Upstream sync 2026-12-24 (5688a4f)

[`69a6715...5688a4f`](https://github.com/Nikolay-Shirokov/cc-1c-skills/compare/69a6715f99f0...5688a4fdbd71): `role-info` v1.7 → **v1.8** (merge base `29a3a9e`). Unified two-line paging footer (`Format-PagingCommand` / `Get-PagingFooter`) and negative `-Offset` clamped to `0`. Full combined note under `meta-manage.md`.

### Upstream sync 2026-11-30 (44e9bbd, two PowerShell scripts)

`role-compile` v1.51 and the downstream `role-edit` v1.13 receive upstream fixes `8d776833` and `44e9bbd`; the upstream version lines themselves did not change.

- **Object paths translate only type positions** (`Type.Name[.Type.Name...]`). An object or attribute whose name is also a Russian type alias, such as `Документ`, `Обработка` or `ТабличнаяЧасть`, stays a name instead of becoming `Document` / `DataProcessor`. Previously `role-edit` could silently skip the intended node and `role-compile` wrote it under the wrong name.
- **Aliases are case-insensitive and canonicalized.** Russian aliases and canonical English type / right names map to the canonical English spelling, so `catalog`, `attribute` and `read` are written as `Catalog`, `Attribute` and `Read`. The PowerShell hashtable already supplied case-insensitive lookup; the added English-value maps supply canonical output.
- Local deltas kept: `.dev.env` `SUPPORT_GUARD` and `NEW_OBJECT_POSITION`, the existing-role `-Force` gate, the downstream validator path / refusal / exit propagation and the processing-instruction-safe compact-tag pass. The two `Translate-*` copies are added to `tools/tests/vendored-drift.registry.json`.
- Not vendored: the Python changes, because this distribution ships no Python port of these two tools; the upstream fixture tree is represented by a focused real-tool case in `tools/tests/metadata-tools-regression.ps1`. The sync base advances for these two PowerShell scripts only.

### Local fix `2026-11-25` — nested validator run passes `-ExecutionPolicy Bypass`

`role-edit` v1.12 → **v1.13**: the sibling `role-validate` launch now carries `-ExecutionPolicy Bypass` (see cf-manage.md).
### Upstream sync 2026-11-17 (4fc37e1)

`role-compile` v1.49 → **v1.51**, `role-edit` v1.11 → **v1.12**. `role-info` and `role-validate` did not change. No Python port of these two is vendored.

- `role-compile` boolean flags use `Get-DslBool` (the `cf-manage.md` contract).
- `role-edit.ps1` moved only its version line. The upstream fix in this range was an undeclared name in the Python port, which this tree does not carry.

### Upstream sync 2026-11-01 (2e75b0f)

Scripts refreshed from [Nikolay-Shirokov/cc-1c-skills](https://github.com/Nikolay-Shirokov/cc-1c-skills): `role-compile` v1.8 → **v1.49**, `role-info` v1.2 → **v1.7**, `role-validate` v1.1 → **v1.10**; new tool **`role-edit` v1.11** (`tools/1c-role-edit/scripts/`).

- **`role-edit`** edits an existing role in place (rights with cascade, deny, RLS rows by field list, templates, flags, synonym / comment, `@file` values, `-DefinitionFile` batches); the UUID and the other entries are kept. The `SKILL.md → Hard rule` exception for hand-editing `Rights.xml` is withdrawn; `metadata-xml-workarounds.md` follows.
- **Services:** `HTTPService.X: Use` (and `WebService` / `IntegrationService`) is expanded to one entry per URL-template method / operation / channel from the service metadata; a right on the service root is an error in `role-validate` (the routes answered 403). The old docs taught the root form.
- **Warnings became errors:** a type without rights (`Enum`, `CommonModule`, …), an unknown type or right, an impossible nested kind — `role-compile` refuses before writing (all reasons at once, exit 1), `role-validate` exits 1. A rights block on an enum made the configuration hang on load.
- **Platform shape:** rights closure (`Edit` → `Read`, `Update`, `View`, …), the platform order of `<right>` and `<object>` nodes, values equal to the role default not stored from format 2.19.
- `role-compile`: RLS condition and template body from `@file`; format version from `Configuration.xml` measured in characters (fae22435).
- `role-validate`: `PositionalBinding=$false` — a second positional argument no longer binds to `-OutFile` and overwrites e.g. `Roles/X.xml` with the report (83d63fac); the `Rights.xml` version must equal `Roles/<Name>.xml` (error), a role version different from the dump is a warning; `-MaxErrors` really stops; messages in English.
- Docs: the compile section named `-RolePath` — the parameter is `-JsonPath`. Rights tables replaced with upstream's; `dsl-reference.md` re-vendored from `2e75b0f`.

Local deltas re-applied: support guard from `.dev.env` `SUPPORT_GUARD`, fail-closed on an unreadable support state, stderr notice on other guard errors (`role-compile`, `role-edit`); `role-compile` registration position from `.dev.env` `NEW_OBJECT_POSITION` (as `cf-edit`). Deviations in `role-edit`: the sibling validator is `..\..\1c-role-validate\scripts\role-validate.ps1`, its absence is refused before the edit (upstream skipped it silently) and its exit code is the run's result (upstream ignored it); the compact-tag pass keeps processing instructions verbatim, as in `skd-edit` / `cf-edit`. The rights tables of `role-edit` and `role-compile` are identical. No Python port is shipped.

Platform check (8.3.27.2130, throwaway file infobase): a role made by `role-compile` and changed by `role-edit` (`add-rights` on two reports, `deny-rights` on an attribute) keeps its UUID, passes `role-validate`, loads with `/UpdateDBCfg` and dumps back byte-identical; `role-compile` refuses `Enum.X: Read` with exit 1.

Local gate (same sync): `role-compile` refuses an existing `Roles/<Name>.xml` unless `-Force` (exit 1, nothing written) — a recompile gives the role a new uuid, as `meta-compile` does for objects; existing roles are changed with `role-edit`. Upstream overwrites. Regression case: refusal without `-Force`, replacement with it.

### Local fix `2026-10-14` — `role-validate` parameters, rights-only edits

The validate section described `-MetadataPath`, which `role-validate.ps1` does not have (the call failed with a PowerShell parameter error; support ticket d3372592): the metadata file is located from the `Rights.xml` path. The section now lists the real parameters (`-RightsPath` / `-Path`, `-OutFile`, `-Detailed`, `-MaxErrors`). The manual fallback for rights-only edits of an existing role contradicted `SKILL.md → Hard rule`; it is now one of its documented exceptions, because no tool edits a role in place.

### Upstream sync `2026-07-30`

Scripts refreshed from [Nikolay-Shirokov/cc-1c-skills](https://github.com/Nikolay-Shirokov/cc-1c-skills): `role-compile` v1.5 → **v1.8**, `role-info` v1.0 → **v1.2**, `role-validate` → **v1.1**. `role-compile` enforces the vendor support gate ([support-manage.md](support-manage.md)); `role-info` prints the support state.

### Earlier Additions (upstream `w-2026-05-17`)

The PowerShell scripts under `tools/1c-role-{compile,info,validate}/scripts/` were refreshed from [Nikolay-Shirokov/cc-1c-skills](https://github.com/Nikolay-Shirokov/cc-1c-skills). Highlights:

- **`role-compile`** — `OutputDir` now accepts the source root of the configuration; `Roles/` is created automatically. Legacy behaviour (path already ending in `Roles`) is preserved. The DSL key `rights` is accepted as a synonym of `objects`.
- **`role-validate`** — auto-discovers metadata from the path to `Rights.xml`; `-MetadataPath` is no longer required, metadata-driven checks always run when the file is present.
- **All 10 validators** (`role-validate`, `meta-validate`, `epf-validate`, `skd-validate`, `cf-validate`, `cfe-validate`, `form-validate`, `mxl-validate`, `subsystem-validate`, `interface-validate`) now emit a single one-liner by default; the full per-check trace is available via `-Detailed`. Each accepts a folder path as the primary file argument and resolves to the canonical XML file (e.g. `Roles/MyRole` → `Roles/MyRole/Ext/Rights.xml`). The universal `-Path` parameter is supported in addition to the legacy named parameters (`-RolePath`, `-FormPath`, `-TemplatePath`, `-ObjectPath`, …).

## skd-manage.md

### Upstream sync 2026-12-24 (5688a4f)

[`69a6715...5688a4f`](https://github.com/Nikolay-Shirokov/cc-1c-skills/compare/69a6715f99f0...5688a4fdbd71): `skd-info` v1.15 → **v1.17** (merge base `29a3a9e`). Unified two-line paging footer (`Format-PagingCommand` / `Get-PagingFooter`), `-Limit 0` (unlimited), negative `-Offset` clamped to `0`; `-OutFile` now follows pagination and includes the footer (pass `-Limit 0` or `-Raw` for full output); `-Raw` prints the full query and writes `[WARN]` to stderr if `-Limit` or `-Offset` is explicitly passed. Full combined note under `meta-manage.md`.

### Upstream sync 2026-12-03 (168f10a)

`skd-edit` v1.52 → **v1.53** (1a1ff57): `add-filter` warns and skips a full duplicate in the same variant filter, including every duplicate inside a batch. Effective `use=true` and `viewMode=Normal` defaults are compared semantically; field names and design-time references ignore case, presentations and generated `userSettingID` values do not prevent deduplication. Unknown or nested item structures are not treated as duplicates. The local support guard and processing-instruction-safe compact-tag pass are preserved. The Python port is not vendored. Both new upstream PowerShell cases (`add-filter-dedup-batch`, `add-filter-idempotent-user`) pass on the merged script.

### Upstream sync 2026-11-30 (8c30363, two PowerShell scripts)

- `skd-compile` v1.146 → **v1.149**. Variant `additionalProperties` keys are checked before writing the template. The compiler accepts letters, decimal digits and `.-_:` in keys, escapes text values, formats numbers independently of locale, and rejects arrays and objects. [NMTOKEN fixes](https://github.com/Nikolay-Shirokov/cc-1c-skills/compare/d748ea4...8c30363)
- The compiler and the updated editor (`skd-edit` v1.51 → **v1.52**) emit field roles and parameters in XSD order. The compiler also fixes data set links, handles field order expressions separately from roles, and warns about `itemsViewMode` on tables and charts. The editor inserts new children in schema order when updating an existing template. [Ordering fixes](https://github.com/Nikolay-Shirokov/cc-1c-skills/compare/fc2df5b...d748ea4)
- Both scripts keep the local `.dev.env` support guard. The editor also keeps its handling of XML processing instructions. The sync base advances for these two scripts only. The upstream [Windows encoding fix](https://github.com/Nikolay-Shirokov/cc-1c-skills/commit/4a2c51f8f5ebc9a7bc085c2d776f72766e43592d) and [directory ACL fix](https://github.com/Nikolay-Shirokov/cc-1c-skills/commit/fc2df5ba617c665d126e5cd210985df4662f5d29) apply to Python launchers for `db-*` and `epf-*`. This distribution ships PowerShell launchers for those commands and uses direct arguments.

### Upstream sync 2026-11-17 (4fc37e1)

`skd-compile` v1.141 → **v1.146**, `skd-edit` v1.50 → **v1.51**, `skd-decompile` v0.108 → **v0.109**, `skd-info` v1.14 → **v1.15**. `skd-validate` did not change. No SKD Python port is vendored; the Python emitter fix in this range is not in this tree.

- **Booleans** in `skd-compile` use `Get-DslBool` (the `cf-manage.md` contract) instead of a tree walk.
- **`skd-edit` primitive types** go through the shared `Parse-PrimitiveType`. A bare SKD field type is unlimited: `decimal` is 0,0 and `string` is length 0, matching `skd-compile`. It used to treat a bare `decimal` as 10,2. `decimal(0,F)` and `string(0,fixed)` are refused (the platform would silently drop the fraction or the fixed length). Synonyms (`Число`, `Строка`, `Дата`, …) and spaces inside the parentheses are accepted.
- **`skd-decompile`**: a number 0,0 with no sign comes back as bare `decimal`, so it round-trips to that unlimited default.
- **`skd-info`**: a date type follows `DateFractions` — `Date`, `Time`, or `DateTime` when the qualifier is absent.

### Upstream sync 2026-11-01 (2e75b0f)

Scripts refreshed from [Nikolay-Shirokov/cc-1c-skills](https://github.com/Nikolay-Shirokov/cc-1c-skills): `skd-compile` v1.109 → **v1.141**, `skd-edit` v1.30 → **v1.50**, `skd-decompile` v0.91 → **v0.108**, `skd-info` v1.8 → **v1.14**, `skd-validate` v1.2 → **v1.9**; new tool `v8-xsd-fetch` **v1.2** (`tools/1c-v8-xsd-fetch/`, PowerShell only, with `templates/README.md`). Full DSL spec re-vendored.

- **XSD element order** (#101): calculated field `valueType` last, `useRestriction` flags in field/condition/group/order, `dataParameters` right after `filter`, grouping `filter` before `order` / `selection`, booleans as `true` / `false`. Before, the platform refused such a schema through XDTO ("Нарушен порядок следования значений свойств").
- **`skd-edit` inserts at the XSD position** (#119): `modify-filter` / `modify-dataParameter` no longer append `use` / `value` after `userSettingID` (an XDTO load error); `modify-dataParameter` removes every old list value, not only the first.
- **Value lists in `dataParameters`**: one `<dcscor:value>` per item instead of one glued `"A B C"` string; numbers take the schema parameter's type instead of `xs:string`; comma-separated shorthand lists in `skd-compile` and `skd-edit`.
- **Default variant** (#115): without `settingsVariants` the variant "Основной" now selects the declared fields with detail records — it used to produce an empty report; `[INFO]` / `[WARN]` hints name what was built or what is missing. `skd-decompile` keeps that variant.
- **`useRestriction` object form** of a data-set field is emitted (was ignored silently). `skd-info -Mode variant` prints `DataParams` again (`dcscor:item`). Decompile → compile keeps `autoFillFields` / `useQueryGroupIfPossible` (new DSL key) and the data-set `source`.
- **`skd-validate` checks against the platform XSD** when schemas are present, with fix hints (`must come before <X>`, `duplicate`, `not allowed in <P>`); without schemas the summary says `XSD not checked: <reason>` instead of a bare OK. Boolean values are checked without schemas; a lower-case root is a warning.
- Every script carries `[CmdletBinding(PositionalBinding=$false)]`.

Local deltas re-applied: the `.dev.env` `SUPPORT_GUARD` support guard (fail-closed on an unreadable support state) in `skd-compile` / `skd-edit` — the only conflict was `Get-EditMode`, resolved as our `.dev.env` block plus upstream's `ProviderPath` lookup; `skd-edit`'s compact-tag pass keeps skipping processing instructions as well as CDATA and comments (upstream's 4c64b97c guards only the latter two).

New local deltas:
- **`V8_XSD_PATH`** in `.dev.env` (relative to the `.dev.env` directory) is the schema directory of both `skd-validate` and `v8-xsd-fetch`; without it — `.v8-project.json` `xsdPath`, then `.v8-xsd` next to `.dev.env`. The "XSD not checked" note names the directory it looked in.
- **`v8-xsd-fetch` resolves the ref to a commit SHA** (`commits/<ref>`, media type `.sha`) before listing `git/trees/<commit>`; raw URLs and `source.json` carry that commit. Upstream took `sha` of `git/trees/<ref>`, documented as the tree SHA: today the API echoes the commit SHA there, so it works, but `raw.githubusercontent.com` answers 404 for a real tree SHA (checked 2026-11-01). A truncated tree listing is refused. `User-Agent` is set before every request — .NET Framework `WebClient` drops it after a request, and the API answers 403 without it.
- **`v8-xsd-fetch` writes `.gitignore` (`*`)** into the schema directory: the schemas are 1C-Soft property and are never committed.

Platform check (8.3.27.2130, throwaway file infobase): two reports built by `skd-compile` (calculated field with type and format, value lists of numbers and enum references in `dataParameters`, default variant) and edited by `skd-edit` (`modify-filter`, `modify-dataParameter`) pass `skd-validate` against the fetched 2.20 XSD, load with `/LoadConfigFromFiles` + `/UpdateDBCfg`, and dump back identical except a generated `dNp1` prefix.

### Upstream sync `2026-07-30`

Scripts refreshed from [Nikolay-Shirokov/cc-1c-skills](https://github.com/Nikolay-Shirokov/cc-1c-skills): `skd-compile` v1.104 → **v1.109**, `skd-edit` v1.24 → **v1.30**, `skd-info` v1.5 → **v1.8**, `skd-decompile` v0.90 → **v0.91**, `skd-validate` → **v1.2**.

- **Support gate** — `skd-compile` / `skd-edit` refuse to modify a schema of a locked typical configuration ([support-manage.md](support-manage.md)).
- **`skd-edit`** — parameter value lists in shorthand (paired with `skd-compile`).
- **`skd-info`** — `-Raw` flag for lossless round-trip extraction of the query text; prints the support state.
- Full DSL grammar vendored as [`skd-dsl-spec.md`](../tools/1c-skd-compile/skd-dsl-spec.md).

### Earlier Additions (upstream sync `w-2026-05-31`)

The PowerShell scripts under `tools/1c-skd-{compile,edit,info,validate}/scripts/` were refreshed again from [Nikolay-Shirokov/cc-1c-skills](https://github.com/Nikolay-Shirokov/cc-1c-skills) (`skd-compile` → v1.104, `skd-edit` → v1.24, `skd-info` → v1.5, `skd-validate` → v1.2), and the new `1c-skd-decompile` tool (draft, v0.90 — see section 5) was added. Highlights from the prior `w-2026-05-17` batch still apply:

#### `skd-edit` — new operations and flags

- `set-field-role` — replace a field role in one line with flag tokens (`@balance`, `@dimension`, `@account`, `@period`, `@required`, `@autoOrder`, `@ignoreNullValues`) and kv params (`balanceGroupName`, `balanceType`, `accountTypeExpression`, …). Closes the "temporarily disable role to debug" pattern.
- `modify-structure` — change groupings by name while preserving selection, order, filters, and conditional appearance.
- `clear-conditionalAppearance` — drop conditional appearance for a field.
- `add-drilldown` — wire detail processing to DCS resources across all named templates.
- `rename-parameter` — atomically rename a parameter and update `&Name` references in other parameters and in all variants.
- `reorder-parameters` — partial list (named ones go first in the given order, the rest keep relative order).
- `modify-parameter` — `use`, `denyIncompleteValues`, `availableValues` (single shot replaces the full list).
- `patch-query` `@once` flag — fail when the substring is missing or appears more than once. Multiline replacements are now correct; empty replacement (`old =>`) deletes the substring.
- `add-total` shortcut: `Func`, `Func(expr)`, or just a field name (non-aggregate functions become an identity expression).
- `set-structure`: comma in shorthand for several fields on one level; quotes in `@name=` are stripped on write; reference parameter types serialise with the right `xsi:type`; batch with `;;` is trimmed.
- `add-selection` accepts `@group=Name` and nested `Folder(...)`.
- `modify-filter` / `modify-dataParameter` preserve `Use=false` when the `@off` / `@on` flag is omitted (no longer silently flipped).
- `conditionalAppearance` — `OrGroup`, `DesignTimeValue`, `Format`. `#noFilter` / `#noOrder` / `#noGroup` flags now also work in `add-calculated-field`.

#### `skd-compile` — DSL upgrades

- `@autoDates` emits the canonical БСП pattern (`НачалоПериода` / `КонецПериода`, two date pickers, `useRestriction`). Shortcut requires the period filled (`use=Always` + `denyIncompleteValues=true`).
- Composite reference types: `"type": ["CatalogRef.A", "CatalogRef.B"]`.
- Multilingual titles / presentations: `{ "ru": "...", "en": "..." }`.
- Horizontal cell merge in templates via `>` (mirror of `|` for vertical) — two-level headers without hand-editing XML.
- Parameters: shorthand `[Title]`, array `availableValues`, `denyIncompleteValues`, flag `@hidden` (auto-`useRestriction`), `@valueList` / `valueListAllowed`, `dataParameters: "auto"` (preserves defaults across all parameter kinds).
- Templates: `drilldown` via `DetailsAreaTemplateParameter`, `groupHeaderTemplate`, `groupName`.
- Structure: `"GroupName[Field] > details"` for named groupings; object form `{ "items": [...] }`; `useRestriction` as an object `{ field: true }`.
- Reference values (chart of accounts, catalog, enum, document) in filters and conditional appearance auto-receive predefined presentations. `Format` parameter as multilingual string. `OrGroup` in conditional appearance via `or`.
- `Folder(Title: f1, f2)` in selection — for `SelectedItemFolder` with nested fields.
- Standard period parameter always serialised in canonical form — no diff after first re-save in Configurator.
- External SQL files via `"@path/to/file.sql"`.
- Compact area templates DSL: `rows`, `widths`, `style` with built-in presets (`header` / `data` / `subheader` / `total`), vertical merging, parameters in cells.
- Project-level user style preset at `<projectRoot>/presets/skills/skd/skd-styles.json` (auto-discovered by `skd-compile`).
- `dataSetLinks` accepts both DSL keys (`sourceExpr`, `destExpr`, `source`, `dest`) and XML keys (`sourceExpression`, `destinationExpression`, ...).
- `--from-object`-like discovery: pass a path to a report or processor folder to `skd-info`, the script finds the embedded DCS template by itself; if multiple — it lists them.
- 8.5 platform support across `cf-validate`, `cfe-validate`, `epf-validate`, `skd-validate`.

#### `skd-info`

- Field detail view (`-Mode fields -Name <Field>`) prints kv role parameters (`balanceGroupName`, `balanceType`, `accountTypeExpression`, …) on the Role line.
- Section `query` of `-Mode full` prints external dataset names when no queries exist (no more anonymous "(no query datasets)").

## subsystem-manage.md

### Upstream sync 2026-12-24 (5688a4f)

[`69a6715...5688a4f`](https://github.com/Nikolay-Shirokov/cc-1c-skills/compare/69a6715f99f0...5688a4fdbd71): `subsystem-info` v1.7 → **v1.8** (merge base `29a3a9e`). Unified two-line paging footer (`Format-PagingCommand` / `Get-PagingFooter`) and negative `-Offset` clamped to `0`. Full combined note under `meta-manage.md`.

### Upstream sync 2026-12-01 (76a6c6e)

`subsystem-edit` upstream v1.30 → v1.31, downstream v1.31 → **v1.32** (the downstream number advances because v1.31 was already assigned locally). `add-content` creates a missing `<Content>` as the last `Properties` child; `remove-content` without `<Content>` warns for every requested item and exits successfully. The `.dev.env` support guard and the sibling-validator contract stay local. The Python port is not vendored. The full combined sync note is under `cfe-manage.md`.

### Local fix `2026-11-25` — nested validator runs pass `-ExecutionPolicy Bypass`

`subsystem-compile` v1.39 → **v1.40** and `subsystem-edit` v1.30 → **v1.31**: the sibling `subsystem-validate` launch now carries `-ExecutionPolicy Bypass` (see cf-manage.md).
### Upstream sync 2026-11-17 (4fc37e1)

`subsystem-compile` v1.37 → **v1.39**, `subsystem-edit` v1.29 → **v1.30**. `subsystem-info` and `subsystem-validate` did not change. The Python port of `subsystem-edit` is not vendored.

- `subsystem-compile` boolean flags use `Get-DslBool` (the `cf-manage.md` contract).
- `subsystem-edit` `set-property`: clearing `Comment`, `Picture` or another property sets `IsEmpty` instead of `InnerXml = ""`. A picture ref is XML-escaped.

Local deltas kept: `.dev.env` `SUPPORT_GUARD` fail-closed; the sibling `subsystem-validate` exit is the exit code.

### Upstream sync `2026-11-01` (`2e75b0f`)

`subsystem-compile` v1.9 → **v1.37**, `subsystem-edit` v1.7 → **v1.29**, `subsystem-info` v1.2 → **v1.7**, `subsystem-validate` v1.2 → **v1.8**.

- `subsystem-validate` **check 14**: stamped bodies (`Ext/CommandInterface.xml`, `Ext/Help.xml`) in the descriptor's version — ERROR; descriptor differs from the dump — WARN.
- `subsystem-compile` registers in the parent by raw-text insertion (the parent stays byte-identical except one line) and puts a new kind group at its canonical place; child stubs and the descriptor follow the configuration's format version (2.21 `xmlns:pal`); `Detect-FormatVersion` measures characters.
- Both: quotes in text are no longer escaped, missing kinds restored, operation values case-insensitive.

Local deltas re-applied: `.dev.env` `SUPPORT_GUARD` first with fail-closed parsing; sibling `subsystem-validate`, its exit is the exit code. Dropped as superseded: our DOM compact-XML save in `subsystem-compile` (upstream's raw-text insertion is stricter); `subsystem-edit` keeps the `<?…?>` branch of the compact-tag pass.

### Upstream sync `2026-07-30`

Scripts refreshed from [Nikolay-Shirokov/cc-1c-skills](https://github.com/Nikolay-Shirokov/cc-1c-skills): `subsystem-compile` v1.5 → **v1.9**, `subsystem-edit` v1.2 → **v1.7**, `subsystem-info` v1.0 → **v1.2**, `subsystem-validate` → **v1.2**.

- **Support gate** — `subsystem-compile` / `subsystem-edit` refuse to modify subsystems of a locked typical configuration; see [support-manage.md](support-manage.md).
- **`subsystem-info`** — prints the support state of the subsystem.

### Earlier Additions (upstream `w-2026-05-17`)

The PowerShell scripts under `tools/1c-subsystem-manage/scripts/` were refreshed from [Nikolay-Shirokov/cc-1c-skills](https://github.com/Nikolay-Shirokov/cc-1c-skills). Highlights:

- **`subsystem-compile` / `subsystem-edit`** — content of a subsystem accepts Russian and plural prefixes (`Справочник`, `Справочники`, `Catalogs`) and normalises them to the canonical `Catalog`. `subsystem-validate` flags surviving plural forms as an error.
- **Stub-files for child subsystems** are created automatically when the parent declares a child. Previously the `<Subsystems>` reference existed but the file did not — the platform silently ignored it, and stricter loaders started failing.
- Subsystem `objects` accepts `content` as a synonym (and vice versa).
- Validators got the universal improvements described in `role-manage.md` → "Recent Additions" (one-liner output by default, `-Detailed`, folder path auto-resolution).

## support-manage.md

### Upstream review 2026-12-15 (17c3b52) — OpenCode hooks

[`abc5c3d...17c3b52`](https://github.com/Nikolay-Shirokov/cc-1c-skills/compare/abc5c3dcb68b...17c3b527ae63) adds an optional OpenCode plugin for `support-guard` and `skill-suggester`. The plugin and its installer (`scripts/switch.py opencode --hooks`) are outside the scope of this skill. The vendored scripts and the upstream `hooks/support-guard.mjs` used by our Claude Code port are unchanged.

### Upstream sync `2026-11-01` (`2e75b0f`)

`support-edit` v1.0 → **v1.3** (positional binding off; no behaviour change).

- `xdto-compile` / `xdto-edit` replaced their trimmed guard ("`ParentConfigurations.bin` exists → deny") with the shared per-object one: a configuration with modification on and nothing on support (header `{6,0,0,…}`, e.g. ERP) is allowed, as `meta-compile` allows it; a read-only one is still refused, now with the `support-edit` steps.
- The shared guard resolves `configSrc` from the `.v8-project.json` directory (fallback path only).

Local: `.dev.env` `SUPPORT_GUARD` wins in every copy, fail-closed on an unreadable bin. Regression case: `xdto-compile` on a K=0 configuration and on a locked one.

Local fix (same sync): the fail-closed branch also caught a `ParentConfigurations.bin` of 32 bytes or less — the empty container a configuration keeps once vendor support was removed completely (upstream spec: ~16 bytes; the `*-info` tools already reported it as "removed") — and refused every edit of such a configuration. All 19 PowerShell copies of `Assert-EditAllowed`, the three Python copies and the Claude Code hook now treat it as "nothing on support"; an unparseable larger file stays fail-closed. Pinned by `metadata-tools-regression.ps1` (meta-edit on both shapes) and the hook parity test.

## template-manage.md

### Upstream sync 2026-12-27 (e4589dd)

[`371a888...e4589dd`](https://github.com/Nikolay-Shirokov/cc-1c-skills/compare/371a888d3083...e4589dd8eefc): `template-remove` (`remove-template.ps1`) v1.9 → **v1.10**.

- **References from other files** (`Report.X.Template.Y` as an element value) are searched under the configuration root and listed as `[unresolved]`. `-Force` works as before: it removes the template, and the listed references are not modified and stay broken.
- The template name is taken from its metadata when the argument differs in case; the plan lists every file and the cleared `MainDataCompositionSchema`.
- Without `Configuration.xml` above `-SrcDir` the object's own directory is scanned (local, as in `remove-form`; upstream scans nothing).
- **Local fix**: a cleared `MainDataCompositionSchema` is written as `<MainDataCompositionSchema/>`, not as an open and close pair.

Not taken: Python `template-remove` (only the PowerShell runtime is shipped).

### Upstream sync 2026-12-06 (8b65398)

`template-add` (`add-template.ps1`) v1.30 → **v1.31** (2f11b11): an empty `SpreadsheetDocument` template is now written as the canonical self-closing `<document xmlns="http://v8.1c.ru/8.2/data/spreadsheet"/>` (matching what 8.3.24 and 8.5.1 export) instead of legacy `<SpreadsheetDocument .../>`. Local deltas kept: `.dev.env` `SUPPORT_GUARD` fail-closed, object XML paths in `-ObjectName` and `PositionalBinding=$false`.

### Upstream sync `2026-11-01` (`2e75b0f`)

`template-add` v1.10 → **v1.30**, `template-remove` v1.3 → **v1.9**.

- **HTML templates use the platform layout**: descriptor `Ext/Template.xml` (`<Help>` with `<Page>` entries) plus `Ext/Template/<lang>.html`. The old single `Ext/Template.html` is silently ignored by the platform (the template loads empty). Verified live on 8.3.27.2130: two pages survive `/LoadConfigFromFiles` + `/DumpConfigToFiles` with their text.
- **`-Lang`**: a repeated call adds a page in another language (the metadata and existing pages are never rewritten); a legacy `Ext/Template.html` is migrated to `Template/ru.html` with a warning, an ambiguous tree is refused; the code is validated before any write.
- Format version from the owner (EPF / ERF root first), 2.21 `xmlns:pal`; `<Template>` is inserted at the owner kind's canonical place; `Detect-FormatVersion` measures characters; an empty SpreadsheetDocument is a self-closing root.
- `template-remove`: an emptied `ChildObjects` becomes `<ChildObjects/>`; compact tags and EOL are kept.

Local deltas re-applied: `-ObjectName` as an absolute / relative object XML path (Local fix `2026-09-13`); `.dev.env` `SUPPORT_GUARD` first with fail-closed parsing; `template-remove` preflight parse, atomic root-XML write via a temp file, `-DryRun` / `-Force` (the missing-`-Force` refusal now really exits `2` — `Write-Error` under `Stop` used to end it with `1`); `<?…?>` skipped by the compact-tag pass; `[CmdletBinding(PositionalBinding=$false)]` added to both (upstream left them without it). Regression cases: HTML layout + second language, refused `-Lang`, removal gates.

### Local fix `2026-09-13` — object XML paths

`add-template.ps1 -ObjectName` accepts absolute and relative object XML paths and places the template beside the resolved object. Name-only configuration lookup and the EPF `ProcessorName` alias remain supported.

### Upstream sync `2026-07-30`

Scripts refreshed from [Nikolay-Shirokov/cc-1c-skills](https://github.com/Nikolay-Shirokov/cc-1c-skills): `template-add` v1.5 → **v1.10**, `template-remove` → **v1.3**. `template-add` enforces the vendor support gate — it refuses to add a template to a locked object of a typical configuration ([support-manage.md](support-manage.md)). `template-remove` keeps the local hardening (preflight parse, atomic root-XML write, `-DryRun` / `-Force`).

## uuid-check.md

### Local fix `2026-12-31` — namespace declarations on generated IDs

`uuid-check.ps1` v1.1 counts `TypeId` and `ValueId` when their start tags declare the namespace locally. The scanner skips comments, CDATA and processing instructions so that examples there cannot trigger `-Fix`. Keep this XML-specific change in the local port. The [Desko77 source](https://github.com/Desko77/claude-code-skills-1c/blob/dd98f3df55177e99fa78bf5e128edba18b0ac4c9/commands/check_uuid_duplicates.py) scans EDT attributes in `.mdo` files.

## web-manage.md

### Upstream review 2026-12-20 (69a6715) — HTML presentations in `web-test`

The three commits in [`5d65818...69a6715`](https://github.com/Nikolay-Shirokov/cc-1c-skills/compare/5d658188f1e9...69a6715f99f0) add the `deck` command to `web-test` for offline HTML presentations. This skill does not ship `web-test`, so no files were imported. The merge bases in `NOTICE.md` stay unchanged.

### Upstream review 2026-12-08 (6083b02) — nothing taken

`web-publish` v1.17 → v1.21 upstream is not taken: the `secret://` resolver waits for the decision recorded under `db-manage.md` → "Upstream review 2026-12-08". Upstream's new `ConvertTo-VrdValue` (a quote doubled, then XML-escaped) is not needed: the local `ConvertTo-VrdIbPart` already XML-escapes the `default.vrd` values and refuses a quote, the same as the Python port.

### Upstream sync 2026-11-01 (2e75b0f)

Scripts refreshed from [Nikolay-Shirokov/cc-1c-skills](https://github.com/Nikolay-Shirokov/cc-1c-skills): `web-publish` v1.4 → **v1.17**, `web-info` v1.0 → **v1.7**, `web-stop` v1.0 → **v1.4**, `web-unpublish` v1.0 → **v1.4**. The Python ports stay ours; only `web_common.py` changed.

- **Extension SOAP services are published** (1eeea204): `publishExtensionsByDefault="true"` is now on `<ws>` too, in both runtimes; without it an extension's web service answered 500. The `<httpServices>` flag of the 2026-10-01 local fix stays.
- **Republish right after `web-stop` works** (9ae792a9): the port check counts listening sockets only, so `TIME_WAIT` leftovers (owner PID 0) no longer read as "port busy by Idle".
- **The bind address survives a republish** (933414f2, 68a2a11a): every `Listen` address of the managed block is kept, only the port changes; URLs follow the first address; stock `Listen` lines are commented whole. A PowerShell publication over a Python-made config no longer opens Apache on all interfaces.
- **`web-info`** (fbf4d4f9, 88535a75, b8cbb011, 0d4933f1, 933414f2): OData is detected by `<standardOdata enable>`, `+ext` marks extension services, `Listen 127.0.0.1:port` parses as host + port, a TCP probe says whether the port answers, the log section shows only `error` and above (without `AH02538`) and names the log file.
- **`-InfoBasePath` normalization** (8d9e6c46): quotes, whitespace and trailing separators are forgiven, `C:x` and inner quotes refused, a relative path is anchored at the project root; `ProviderPath` for UNC working directories (d7a66b63); `PositionalBinding=$false` in all four scripts (0a0322fa).
- Local deltas re-applied: `.dev.env` `PLATFORM_PATH` first, install dir or `bin\` accepted (the per-database `v8path` of `.v8-project.json` comes after it); `<httpServices publishExtensionsByDefault>`; the `web-unpublish` `-DryRun` / `-Force` gate; the working-directory default `-ApachePath`, now also in `web-info` and `web-stop` (upstream's four-levels-up default pointed inside the skills directory in our layout).
- New local fixes: `web-publish` XML-escapes `Usr` / `Pwd` / `File` / `Srvr` / `Ref` in `default.vrd` (a password with `&` produced an invalid descriptor) and refuses a quote or line break, as the Python port; the relative-path anchor is the `.dev.env` directory, not `.v8-project.json`; the `PidFile` / `ErrorLog` lines of the managed block survive a rewrite; `-AppName` is validated with the Python rule in `web-publish` and `web-unpublish` (no path segment reaches the recursive delete; `-All` and `-AppName` are exclusive); `web-info` masks `Pwd` and reads the effective `ErrorLog` (the managed block's, else the last directive); `web-stop` hints name our scripts. Python: a relative `-InfoBasePath` is anchored like `.dev.env` values, `C:x` refused.
- Tests: `tools/tests/web-ops-regression.ps1` (new, PowerShell scripts end to end with a fake `httpd.exe`); `web-python-regression.py` pins the `<ws>` flag and the path anchor. Verified live on 8.3.27 (x86) with a Win32 Apache 2.4.69: Python publish on loopback → PowerShell republish over it (bind address, `PidFile`, `ErrorLog` kept; the 1C module answered with the escaped VRD) → `web-info` → `web-stop` → immediate republish → `web-unpublish -DryRun` / `-Force`.

### Local fix `2026-10-01` — extension HTTP services are published

`web-publish` (both runtimes) writes `publishExtensionsByDefault="true"` on `httpServices` in `default.vrd`, as the platform's own publication does; without it the HTTP services of the infobase's extensions were not published.

### Upstream sync `2026-07-30`

Scripts refreshed from [Nikolay-Shirokov/cc-1c-skills](https://github.com/Nikolay-Shirokov/cc-1c-skills): `web-publish` v1.2 → **v1.4**; `web-info` / `web-stop` unchanged; `web-unpublish` keeps the local `-DryRun` / `-Force` safety gate.

- **OData is enabled correctly in `default.vrd`** — via the `<standardOdata enable="true"/>` child element instead of the old `enableStandardOdata` attribute, which the platform ignored. Publications that need the standard OData interface actually get it now.
- Platform path resolution follows the `db-*` chain (explicit → `.dev.env` → `.v8-project.json` → auto-detect), locally patched to also accept the version install directory shape used by `.dev.env` `PLATFORM_PATH` (resolves `bin\` for `wsap24.dll`).

## xdto-manage.md

### Upstream sync 2026-12-24 (5688a4f)

[`69a6715...5688a4f`](https://github.com/Nikolay-Shirokov/cc-1c-skills/compare/69a6715f99f0...5688a4fdbd71): `xdto-info` v1.3 → **v1.5** (merge base `29a3a9e`). Switched all modes (package list, package overview, type properties, `used-by`) and `-OutFile` to unified line-based pagination with `Format-PagingCommand` / `Get-PagingFooter`, `-Limit 0` (unlimited), negative `-Offset` clamped to `0`, and `[INFO]` when `-Offset` exceeds total lines. Full combined note under `meta-manage.md`.

### Local fix `2026-12-07` — Windows directory-lock diagnostics in `xdto-edit rename`

`xdto-edit` `Rename-Package` now renames the package directory first through `Move-1CPathWithLockDiag` (`tools/_common/WindowsFs.ps1`) and rolls back the directory move if renaming the root XML fails, reporting the locking process and PID instead of leaving a half-renamed package or an opaque access error.

### Upstream sync `2026-11-01` (`2e75b0f`)

`xdto-compile` v1.1 → **v1.18**, `xdto-edit` v1.0 → **v1.9**, `xdto-decompile` v1.0 → **v1.3**, `xdto-info` v1.0 → **v1.3**, `xdto-validate` v1.1 → **v1.7**.

- `xdto-compile` stamps the package with the `Configuration.xml` format version (was hard-coded 2.17), 2.21 `xmlns:pal`; registration in `Configuration.xml` follows the kind order and `NEW_OBJECT_POSITION`.
- `xdto-compile` / `xdto-edit` use the shared support guard (see `support-manage.md`).
- `xdto-validate`: English messages; a `-MaxErrors` stop is reported.

Local deltas re-applied: `.dev.env` `SUPPORT_GUARD` and `NEW_OBJECT_POSITION` first; `xdto-edit` takes `xdto-decompile` / `xdto-compile` / `xdto-validate` from its own `scripts` dir. Deviation: a missing `xdto-validate` or its non-zero exit is now the exit code of `xdto-edit` (upstream prints `[SKIP]` / ignores the result and exits 0), like the other editing tools.
