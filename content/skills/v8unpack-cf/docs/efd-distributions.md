# Distribution archives — `.efd` → `.cf` / `.cfu`

1C configuration supplies and updates are distributed as `.efd` containers (`1cv8.efd` inside vendor setup packages). The official installer requires a GUI (GTK/X on Linux, desktop session on Windows) and `v8unpack` handles `.cf` / `.cfe` / `.epf` rather than `.efd`.

`scripts/unpack_efd.py` unpacks `.efd` archives headlessly on **Python 3.8+ standard library only** — no `pip`, no `venv`, no `v8unpack`, no network, no subprocesses. Adapted from `RovioGrasmin/unpack-efd` v1.1 (MIT; see [NOTICE.md](../NOTICE.md)).

## Commands

Run from the active tool's skills directory (`skills/v8unpack-cf/...`; in the `1c-rules` source repo prepend `content/`):

```bash
# Inspect supply metadata and file listing without writing files
python3 skills/v8unpack-cf/scripts/unpack_efd.py --list "<path/to/1cv8.efd>"

# Extract .cf / .cfu and accompanying files to a target directory
python3 skills/v8unpack-cf/scripts/unpack_efd.py "<path/to/1cv8.efd>" "<output_dir>"

# Verify input SHA-256 before unpacking and place the temp buffer on a large volume
python3 skills/v8unpack-cf/scripts/unpack_efd.py --sha256 "<hex>" --tmp "<scratch_dir>" "<path/to/1cv8.efd>" "<output_dir>"
```

On Windows, use `python` (or the explicit Python 3 interpreter path) per `powershell-windows`.

## Options

| Flag | Purpose |
|---|---|
| `--list` | Print supply name, vendor, language, total size, and relative file paths without extracting |
| `--sha256 HEX` | Verify input `.efd` SHA-256 before reading (optional `sha256:` prefix); mismatch exits `2` |
| `--tmp DIR` | Directory for the streaming uncompressed temp buffer (defaults to system `TMPDIR` / `%TEMP%`) |
| `--no-mtime` | Keep current timestamps instead of restoring Windows `FILETIME` mtimes |
| `--version` | Print script version |

## Exit codes

| Code | Meaning |
|---|---|
| `0` | Unpacked or listed cleanly |
| `1` | I/O error or missing file / `--tmp` directory |
| `2` | Invalid `.efd` container (bad `header != 1`, broken raw-deflate stream, truncated entry, unsafe path, or `--sha256` mismatch) |
| `3` | Safety limit exceeded (string length > 4096 chars, supplies > 64, entries > 100 000, total/uncompressed size > 64 GiB) |

## Next steps after extraction

`unpack_efd.py` **only extracts** files from the distribution container; it does not modify any infobase.

- To inspect extracted `.cf` sources without the 1C platform, chain into `v8unpack -E` ([whole-binaries.md](whole-binaries.md)).
- To load a full configuration `.cf` into an infobase through the platform, use `1c-metadata-manage` (`db-load-cf.ps1` / `content/skills/1c-metadata-manage/docs/db-manage.md`).
- To apply a vendor update `.cfu`, use the platform Designer batch flow (`/UpdateCfg <file.cfu> /UpdateDBCfg`, following `content/rules/designer-batch-checks.md`).

## Constraints and pitfalls

- **Temp disk space:** the `.efd` raw-deflate stream is decompressed sequentially into a temporary file of full uncompressed size (often several GB for major configurations). Pass `--tmp DIR` pointing to a drive with sufficient free space.
- **Format scope:** supports `.efd` container version `header == 1` with `uint32` file sizes (up to 4 GiB per entry). If `header != 1`, verify the input is actually an `.efd` and not already a `.cf` / `.cfu`.
- **Zip-slip & deflate-bomb protection:** container paths containing `..`, `.`, empty segments, NUL bytes, drive letters, or absolute prefixes are refused with exit `2`; oversized streams stop with exit `3`.
- **No digital-signature verification:** use `--sha256` against the vendor checksum when integrity of the archive matters.
