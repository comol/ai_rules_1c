# Third-party notices — `1c-repository-manage`

The scripts of this skill are authored in `ai_rules_1c`, incorporating ideas and
platform-format learnings from MIT-licensed open-source projects. The notices
below are reproduced as required and travel with installed copies of the skill.

## vgtitov/bsl-ai-toolkit

- Upstream: <https://github.com/vgtitov/bsl-ai-toolkit>
- Reference release: `v2.10.0` (2026-12-03, `scripts/designer_sync.py` `repo history`)
- Licence: MIT

Used as design and rule reference for `tools/1c-repo-ops/scripts/repo-history-audit.ps1`
(and `-Operation history -Audit` / `-Operation audit` in `repo-ops.ps1`):
MXL cell extraction (`{"#","..."}`) for `/ConfigurationRepositoryReport`, empty
comment check, ticket-number regex check, deleted objects check, multi-author
consecutive edit collision check with mass-version exclusion, approved task list
comparison, and unrecognized-report failure guard. Extended locally for
`-ReportFormat txt` plain-text reports and standalone offline PowerShell execution.

```text
MIT License

Copyright (c) 2026 Вячеслав Титов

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

## Nikolay-Shirokov/cc-1c-skills

- Upstream: <https://github.com/Nikolay-Shirokov/cc-1c-skills>
- Reference commits: `478e7489`..`4a49eea4` (`db-repo`)
- Licence: MIT

Platform log-line patterns and verdict learnings in `tools/1c-repo-ops/scripts/repo-ops.ps1`
(not vendored — upstream `db-repo` includes bind/unbind/admin commands forbidden by
`SKILL.md` Safety invariants 5–6). See also `content/skills/1c-metadata-manage/NOTICE.md`.
