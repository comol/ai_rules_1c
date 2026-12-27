---
name: 1c-platform-help
description: "Verify 1C platform syntax/capabilities, routed standards, format specs, ITS and БСП APIs via MCP. Skip prose-only edits."
argument-hint: "<name | capability description> [version]"
allowed-tools: mcp__1C-docs-mcp__docsearch, mcp__1C-docs-mcp__docinfo, mcp__1C-docs-mcp__standards, mcp__1C-docs-mcp__formatspec, mcp__1c-ssl-mcp__ssl_search, mcp__1c-code-check-mcp__its_help, mcp__1c-code-check-mcp__fetch_its, mcp__1c-code-check-mcp__search_1c_documentation, mcp__1c-code-check-mcp__config_help, mcp__1c-code-metadata-mcp__helpsearch
---

# 1c-platform-help — platform, БСП, standards, ITS

Conditional knowledge: call when the task depends on versioned platform behaviour, a reusable БСП API or standards compliance; never for prose cleanup. Model memory is not evidence of a platform feature's absence.

## Tools and exact arguments

| Need | Call | Arguments |
|---|---|---|
| Known type / method | `docinfo` | `name` (`"ТаблицаЗначений"`, `"Массив.Найти"`), optional `doc_type`, `scope`, `detail_level="compact"` |
| Feature by description | `docsearch` | `query` (Russian description of the capability), `top_k`, `scope="syntax" \| "docs" \| "all"` |
| Routed project standard | `standards` | `name="<rule stem>"` (`anti-patterns`, `dev-standards-architecture`); `query=` searches the collection; no args = catalogue — never `docsearch` for a standard |
| On-disk XML format | `formatspec` | `name=` / `query=` |
| БСП reusable API | `ssl_search` | `query` (exact symbol or Russian description), `limit=5`, `detail="compact"`; fetch one hit with `doc_id`, `detail="full"` |
| ITS standard | `its_help` → `fetch_its` | `query` → `id` for **every** document relied on; read on with `offset` = `page.next_offset` while `page.has_more` |
| Version-specific docs | `search_1c_documentation` | `query`, `version="v8.3.25"`; changes between versions — `diff_1c_documentation_versions` |
| Typical-configuration docs | `config_help` | `query` |
| Project help articles | `helpsearch` (code) | `query`, `limit` |

There is no `corpus` argument on the docs server; `scope` never reaches `standards` / `formatspec`.

## Calls

```json
{"tool": "docinfo", "args": {"name": "ХранилищеЗначения", "detail_level": "compact"}}
{"tool": "docsearch", "args": {"query": "решение системы линейных уравнений", "scope": "all", "top_k": 5}}
{"tool": "standards", "args": {"name": "locks-and-transactions"}}
{"tool": "ssl_search", "args": {"query": "ОбщегоНазначения.ЗначениеРеквизитаОбъекта", "detail": "compact"}}
{"tool": "its_help", "args": {"query": "длительные операции"}}
{"tool": "fetch_its", "args": {"id": "<id from its_help>"}}
```

## Platform-capability check (hard gate, `mcp-policy.md → A.7`)

Before a custom implementation in a specialized domain (cryptography, СЛАУ, data analysis, collaboration system / bots, integration bus / queues, full-text search, regex, archives, geo, background work): `docsearch` by capability, 1–2 reformulations → `docinfo` for every exact name found → `ssl_search` where a БСП solution is plausible. Found and usable → build on it, custom code for glue only. Partial fit → `CONFUSION`. Rejecting a found mechanism needs doc-confirmed incompatibility, stated in the answer.

## Choosing a БСП subsystem

Use the task and the project's installed subsystems together. These БСП 3.1.11 examples guide lookup even when the user says «стандартные подсистемы». A matching word alone never selects a subsystem. Confirm the feature and its prerequisites in the project's release before proposing changes.

| User goal | Start with | What to verify | Skip this route for |
|---|---|---|---|
| Assign a survey to external respondents | `Анкетирование` | Trace the assignment to the external user. Check that each respondent sees only their own surveys. | Drafting interview questions |
| Keep a private note on a document | `ЗаметкиПользователя` | Check the subject type, feature option and standard command. Test visibility as two ordinary users. | Shared document comments |
| Set a personal reminder at a fixed time or relative to a document date | `НапоминанияПользователя` | For a moving deadline, check the link to the date field and reschedule the document to test it. | Calculating a time offset only |
| Open pending orders from a home page counter | `ТекущиеДела` | Find the registered provider and compare the count with the linked list under the same user's rights. | A count in a report |
| Show a dated HTML notice at sign-in | `ИнформацияПриЗапуске` | Check the start file at the archive root, display period, mode and priority. | An application startup handler |
| Expose a setting on a standard administration panel | `НастройкиПрограммы` | Trace the panel callback and check option and role visibility. | Personal form preferences |
| Let users move catalog items up and down within a group | `НастройкаПорядкаЭлементов` | Check the object type, order field and list commands. Reopen the group to verify persistence. | Sorting query results |
| Print a signatory's full name in the dative case | `СклонениеПредставленийОбъектов` | Check gender and a saved correction for an irregular surname in the printed result. | Joining surname and initials |
| Let a user edit a bonus formula with a list of available fields | `КонструкторФормул` | Trace the collection address into the asynchronous editor. Confirm a change, then cancel another edit and check that the saved formula stays intact. | Evaluating a fixed arithmetic expression |
| Reprint an invoice with the issuing organization's ИНН and КПП on the invoice date | `Организации` | Compare the details before and after a change in the organization's history. | Checking the format of a counterparty's ИНН |
| Include an extra register in a document's movements report | `ОтчетОДвиженияхДокумента` | Check how the report matches a nonstandard document field. Compare two documents to catch unrelated rows. | Changing how posting writes movements |
| Track missing invoice details as a recurring accounting issue | `КонтрольВеденияУчета` | Check the qualified issue identifier. Run the check twice for the same invoice and verify which issue it updates. | Marking a required form field |
| Mark receipt of the signed original of a delivery note | `УчетОригиналовПервичныхДокументов` | Compare a posted document with an unposted one. Verify refusal for the latter and an unchanged receipt status. | Attaching a scanned file |
| Retrieve a supplier's price list over HTTPS on the server | `ПолучениеФайловИзИнтернета` | Trace the downloaded file to its consumer. Verify temporary storage cleanup after use and on processing failure. | Opening a local file picker |

For another БСП release, including 3.1.12, verify the route and contract against that release before reusing a 3.1.11 example.

## Reading the answers

For a БСП integration, establish the project's library version and execution context (thin client, server, background job, etc.). Match the qualified name and signature in that version of the library. A semantic neighbour is only a lead. Read the matching card's **Доступность** and public interface documentation. When the contract is unclear, inspect the module properties, declaration and call sites in the same release.

Recommend a direct call only when the public contract identifies application code as a caller of the exported method. An export in `ПрограммныйИнтерфейс` can also be a callback invoked by БСП. In that case, tell the application developer which handler to implement and what it supplies to the library. Methods in `СлужебныйПрограммныйИнтерфейс` are internal to БСП.

Check the full region path and the declaration's deprecation note. A public region can contain `УстаревшиеПроцедурыИФункции`. For new code, verify the replacement named by the library against the project's version and execution context before recommending it. For a `ВызовСервера` module, distinguish the initiating client from the server executing the body. If the public contract, caller, version or availability is unclear, state what still needs confirmation. Attribution: [NOTICE](NOTICE.md).

`outcome: "not_found"` on the docs server and `not_found` on SSL are finished answers, not retries; `ambiguous_name` on SSL returns candidates — refine by signature. Documents are paged (`next_cursor`), a first page is not the whole standard. Typed answers map to actions by code — `content/rules/mcp-policy.md → C. Server answers → actions`.

Details: `content/skills/mcp-1c-tools/docs/1C-docs-mcp.md`, `content/skills/mcp-1c-tools/docs/1c-ssl-mcp.md`, `content/skills/mcp-1c-tools/docs/1c-code-check-mcp.md → Documentation & knowledge base`, `content/rules/help-corpus-retrieval.md`.
