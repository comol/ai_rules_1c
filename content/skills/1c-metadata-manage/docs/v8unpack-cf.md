# v8unpack — pointer to standalone skill

**Canonical source:** `content/skills/v8unpack-cf/SKILL.md` (or its installed copy under the active tool's skills directory).

This file is intentionally a thin pointer. Unpack / rebuild of CF, CFE, and EPF binaries and headless `.efd` → `.cf`/`.cfu` distribution unpacking without the 1C platform are owned by the standalone **`v8unpack-cf`** skill — commands, source layout, version checks, and limitations live there.

**When to use:** you only have a binary artifact or `.efd` distribution archive and no infobase / Designer / `ibcmd`. For platform-based extraction from a running infobase use the `getconfigfiles` rule instead. For external reports (`.erf`) and deployable external data processors (`.epf`) — especially `.erf` loaded via `ВнешниеОтчеты.Подключить` — use [epf-manage.md](epf-manage.md) (`1c-epf-dump` / `1c-epf-build`); `v8unpack -B` breaks `.erf` loading (`«Файл не обнаружен 'ВнешнийОтчет'»`) and should only be used as `-E` for read-only inspection when no platform is available.

**Dependencies:** Python 3.8+ stdlib only for `.efd` (`scripts/unpack_efd.py`); `pip install v8unpack` for CF / CFE / EPF (`python -m v8unpack --help`).
