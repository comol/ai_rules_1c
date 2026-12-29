# Form mockup comparison

Based on [edt1c-ai-template by vandalsvq](https://github.com/vandalsvq/edt1c-ai-template/tree/435dc3f3/tools/form-mockup),
synced through commit `435dc3f3` (2026-12-28; initial vendoring: v1.12.0,
`c933118ffd2a87a5b2ac0d213b94c11f1b068329`). The `fmlib` (`attributes`,
`importer`, `model`, `pictures`, `reconcile` updated to `435dc3f3` for DCS
settings tables `Filter` / `Order` / `Selection` and custom `DynamicList`
handling; `metadata.py` kept self-contained without the external `tools/mdolib/`
split), `schema` and `examples` files are an unmodified subset. The local CLI
adapts `compare` and packages existing HTML and PNG exports without running a
browser.

MIT License

Copyright (c) 2026 vandalsvq (Alex Aniskov)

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
