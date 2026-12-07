# Third-party notices — `v8unpack-cf`

This skill bundles a standalone pure-Python `.efd` distribution unpacker adapted
from an MIT-licensed upstream repository. The notice below is reproduced as
required and travels with installed copies of the skill.

## RovioGrasmin/unpack-efd

- Upstream: <https://github.com/RovioGrasmin/unpack-efd>
- Release tag: `v1.1` (2026-11-22, `unpack_efd.py`, upstream SHA-256 `630335b91e0ad49f3aef84a0670da2005475c3d7417afc38608898109de8a518`)
- Licence: MIT

Bundled as `scripts/unpack_efd.py` with the following local hardening additions
in `ai_rules_1c` (preserving the exact CLI flags and `0`/`1`/`2`/`3` exit codes):

- explicit little-endian struct formats (`<I`, `<II`, `<Q`) and strict `utf-16-le` decoding;
- exact-length checks on reserved header/catalog bytes and `FILETIME` fields so truncated inputs always return exit code `2` (`FormatError`) instead of `struct.error`;
- bounded raw-deflate decompression cap (`MAX_TOTAL_SIZE + CATALOG_HEADROOM`) and `decompressor.eof` check against deflate bombs and mid-stream truncation;
- NUL-byte rejection and `os.path.commonpath` output-root containment check;
- non-crashing console encoding fallback (`errors="replace"`).

```text
MIT License

Copyright (c) 2026 Никита Шварев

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
