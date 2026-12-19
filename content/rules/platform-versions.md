---
description: "1C:Enterprise 8.3 and 8.5 versions, XML dump formats 2.13-2.22, compatibility modes (CompatibilityMode, Extension, Interface), batch keys by version, 8.5.4 features. Load on version-sensitive work."
alwaysApply: false
category: development
---

# Platform Versions (8.3 / 8.5) and Compatibility Modes

Load when a task depends on platform version behavior (`PLATFORM_VERSION`, 8.3.x vs 8.5.x), XML dump format versions (`2.13`–`2.22`), or configuration / extension / interface compatibility modes, before using a capability that platform 8.5.4 added to extensions, and before passing version-dependent batch keys to `1cv8` or `ibcmd`.

## XML Dump Format Preservation (8.3.x and 8.5.x)

| Platform line | Typical XML dump format | Notable XML traits |
|---|---|---|
| 8.3.20–8.3.23 | `2.13`–`2.16` | Legacy mobile/property lists; `2.16` adds `DefaultReportAppearanceTemplate`, `DatabaseTablespacesUseMode` |
| 8.3.24–8.3.27 | `2.17`–`2.20` | Standard 8.3 baseline across `1c-metadata-manage` |
| 8.5.1.x | `2.21` | Adds `xmlns:pal` palette namespace and `TextToSpeech` |
| 8.5.4.x | `2.22` | 8.5.4 dump format |

- **Format-preservation invariant:** always edit a source tree in its **existing** `formatVersion` (detected from `Configuration.xml` or the root external object XML). Never silently upgrade or downgrade a dump between `2.17`–`2.22` without explicit user confirmation.
- **Base + extension:** a base configuration and its extension may legitimately sit on different minor dump formats within a compatible platform line; keep each tree's own `formatVersion`.
- **Single-tree consistency:** every stamped `Ext/*.xml` body inside one configuration dump must carry the same `formatVersion` as its `Configuration.xml` (mixed versions fail platform load).
- Do not confuse the XML dump format (`2.21` / `2.22`) with the runtime platform line (`8.5.1` / `8.5.4`) or with `CompatibilityMode`.

## Batch Configuration Commands by Version

Every key belongs to one executable. `1cv8.exe DESIGNER` takes `/Command <value> -key value`; the Designer agent and `ibcmd` take `--key=value`. Commands and flags of third-party wrappers (`dump-config --jobs`, `--format plain`, `unpack-cf`, `build-cf`, `load-cf`, `clean-cache`) are not platform syntax — never pass them to `1cv8` or `ibcmd`.

| Task | Executable and syntax | Platform | Boundary |
|---|---|---|---|
| Choose the dump layout | `1cv8 DESIGNER … /DumpConfigToFiles <dir> -Format Hierarchical` or `Plain`; the same key of `/LoadConfigFromFiles` | before 8.5.4 | 8.5.4 removed the key from both commands (and from the agent's commands) together with the flat format: omit it |
| Multi-threaded dump on the server | `1cv8 DESIGNER … /DumpConfigToFiles <dir> -Server -JobsCount <N>` | 8.3.21+ | Client-server infobase; `0` = automatic |
| Multi-threaded dump on the client | `1cv8 DESIGNER … /DumpConfigToFiles <dir> -JobsCount <N>`; agent: `config dump-config-to-files --threads` without `--server` | 8.5.4+ | Earlier platforms refuse `-JobsCount` without `-Server` |
| Multi-threaded load | `1cv8 DESIGNER … /LoadConfigFromFiles <dir> -JobsCount <N>`; `ibcmd infobase config import … --threads=<N>` | 8.5.1+ | Release notes only: the help shipped with 8.5.1.1522 does not list the Designer key. Check the target build's help first |
| `.cf` / `.cfe` → XML, no infobase | `ibcmd config export --file=<file> <empty dir>`, optionally `--threads=<N>` | 8.5.4+ | Earlier `ibcmd` needs an infobase for `config export` / `config import` |
| XML → `.cf` / `.cfe`, no infobase | `ibcmd config import <dir> --out=<file>`, optionally `--threads=<N>` | 8.5.4+ | As above |
| Checksum of a `.cf` / `.cfe` | `ibcmd config checksum <file>` | 8.5.4+ | For `.epf` / `.erf` see the crash report below |

- **Never mix a flat tree with 8.5.4.** 8.5.4.2072 was seen to ignore `-Format Plain`, write a hierarchical dump and exit `0`; a flat dump does not load there. Keep a flat project on a platform before 8.5.4, or convert the tree as a separate, confirmed change.
- **A newer dump does not load into an older platform:** 8.5.1 rejects `2.22` with «Неизвестная версия формата». Dumps `2.20` and `2.21` load into 8.5.4.
- **Single crash reports, not platform rules.** On Linux, build 8.5.4.2072, `/LoadCfg` of a `.cf` saved by that same build and `ibcmd config checksum` of an `.epf` / `.erf` ended with SIGSEGV. A `.cf` from 8.5.1 loaded there, and the same build loaded its own `.cf` on Windows 11. Do not refuse `/LoadCfg` on Linux or 8.5.4 in advance. If it crashes, transfer the configuration through XML; a `.dt` replaces the whole infobase with its data.
- **Run `ibcmd` with a timeout.** One Windows 11 run without a license waited silently instead of reporting it.

Sources: versions — 1C release notes (`V8Update.htm`, <https://dl04.1c.ru/content/Platform/8_5_4_2072/1cv8upd_8_5_4_2072.htm>) and the help shipped with 8.3.27.2130 and 8.5.1.1522. Runtime behaviour on 8.5.4.2072 and the positional order of the `ibcmd` arguments — the author's runs of [onec-ops v1.2.0](https://github.com/guesto/onec-ops/tree/v1.2.0) (MIT; `--threads` without an infobase on Linux only), not reproduced here. Confirm a key in the target build's help before an unattended run.

## Three Separate Compatibility Mode Families

Never conflate these three properties:

| Property | Scope | Interpretation |
|---|---|---|
| `CompatibilityMode` | Configuration runtime behavior, APIs, metadata and persisted behavior | `DontUse` → runtime platform line; `VersionX` → `X` |
| `ConfigurationExtensionCompatibilityMode` | Extension capabilities and extension-specific behavior | Normalize its own literal; code living in an extension does **not** make this property replace `CompatibilityMode` for general configuration behavior |
| `InterfaceCompatibilityMode` | Client UI / interface behavior | Interpret the exact enum literal from target-platform documentation; do not apply the `DontUse`/`VersionX` formula |

## Platform 8.5.4 Extension Capabilities

Platform 8.5.4 (build 8.5.4.2072, released 25.11.2026; 1C info release <https://1c.ru/news/info.jsp?id=35185>) added these extension capabilities; earlier versions do not offer them.

| Capability | What 8.5.4 allows |
|---|---|
| Extension objects in external reports and data processors | In Designer an external report or data processor can use extension objects: they are available in the query builder, in DCS and in dynamic lists |
| Common module with both `Глобальный` and `Серверный` | An extension can borrow such a module and create its own with both properties set |
| Soft application after an error | Three extension properties keep the extension in use when: a controlled-property check fails («Действие при проверке свойств расширением»); a form or template modification fails («Действие при ошибке изменения расширением конфигурации»); a borrowed object is missing from the base configuration («Действие при отсутствии объекта в конфигурации») |
| Disabling an extension from the command line | An extension can be disabled for one session through a startup command-line parameter |

- **Gate on the runtime.** Use a capability only when the target runtime is 8.5.4 or later (`PLATFORM_VERSION` or the confirmed environment) and the 8.5.4 documentation does not tie it to a newer `ConfigurationExtensionCompatibilityMode` than the extension declares. The release note does not state that boundary, so confirm it (step 3 below) before relying on the capability.
- **Soft application is a decision, not a fix.** A lenient action hides drift between the base configuration and the extension. Choose it deliberately, record it in the extension's checked-combination entry (`content/rules/extension-workspace.md → Checked compatibility`), and never set it to silence a failed applicability check.
- **No guessed names.** The release note names neither the command-line parameter nor the XML elements of the new properties. Take the exact parameter from the 8.5.4 documentation, and launch infobases only through the command procedures (`AGENTS.md → Skills and Subagents`). Take the XML element from a real 8.5.4 dump of the same object kind: format `2.22` is outside the range `1c-metadata-manage` has verified (`2.17`–`2.21`). Then run `verify_xml` and a Designer load check (`content/rules/designer-batch-checks.md`).
- **Evidence while the Help corpus lags.** When `1C-docs-mcp` has no 8.5.4 page for the capability, confirm it through `its_help` → `fetch_its` against the 8.5.4 documentation, or through the release notes (`V8Update.htm` in the 8.5.4 distribution, the 1C info release above). Cite the source on the `Docs:` line. If no source is reachable, keep the capability unverified and record the version gap under **Risks**.

## Decision Workflow and Stop Rules

1. Establish the **runtime platform line** (`.dev.env` `PLATFORM_VERSION` or confirmed target environment) and read the exact mode literal from configuration / extension metadata.
2. Normalize `CompatibilityMode` (`DontUse` → runtime line; `VersionX` → `X`) to the **effective compatibility version**.
3. Verify the exact feature boundary and enum literal validity via `1C-docs-mcp` (`docsearch` / `docinfo`) for the target platform version — never assume that platform `8.5.4` guarantees a literal named `Version8_5_4` or that a standard (`standards(...)`) proves platform runtime behavior (`mcp-policy.md → A.2`).
4. **Equivalence boundary:** `8.3.24 + DontUse` and `8.3.27 + Version8_3_24` (or `8.5.4 + Version8_3_24`, if supported) share only the documented **compatibility-controlled** behavior for that feature — never full runtime equivalence (fixes, performance, and non-gated features still differ).
5. When comparing environments or modes, present a compact matrix: `runtime platform | literal mode | effective version | feature result | evidence`.

**Stop rules:**
- Never give a hard version-sensitive verdict without runtime version, exact mode literal, owning metadata object, and doc-confirmed feature boundary.
- Never compare mode strings lexically (`"Version8_3_9" > "Version8_3_27"` is false lexically).
- Never invent future compatibility-mode enum values; if platform docs for the target version are unavailable, report the exact version gap under **Risks**.
