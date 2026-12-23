---
name: 1c-delivery-audit
description: "Use when auditing a 1C delivery against its passport using client-base and vendor-delivery dumps."
argument-hint: "<passport.md> <client-base dump> <vendor-delivery dump>"
---

# 1c-delivery-audit — passport against the actual delivery

The deliverable is an evidence report, not a source edit. Best used with DSH: its file tools are sufficient; no new MCP server or infobase change is needed.

Inputs:

- the passport as free-form text or a readable text/Markdown file;
- the client base as a full hierarchical Designer XML dump;
- the vendor delivery as the same kind of dump.

Both dumps are required for statements about addition, removal or before/after. With the delivery alone, existence can be confirmed but «added» stays `не проверено`. Never substitute an indexed or infobase configuration from another contour for the files the user supplied.

## CF inputs and the platform gate

Prefer already unpacked XML dumps. A `.cf` is not read as a ZIP and this skill does not substitute `v8unpack` for the requested platform route.

Only when the user explicitly asks to run the 1C platform:

1. Read `content/skills/1c-metadata-manage/docs/db-manage.md` and use its existing `db-*` tools, never an ad-hoc `1cv8.exe` command.
2. Create a disposable infobase under `%TEMP%` with `db-create -UseTemplate <delivery.cf>`; do the same for a CF client base when needed. Never load a delivery into the client's real infobase.
3. Export each disposable infobase with `db-dump-xml -Mode Full -ConfigDir <new directory under %TEMP%>`. This is the `/DumpConfigToFiles` route. Do not run `db-update`, apply the configuration to another base or test behaviour unless separately requested.
4. Check the tool exit code and the presence of `Configuration.xml`; a failed or partial dump is not audit evidence. Remove only the temporary directories created for this run.

Without that explicit request, ask for XML dumps or permission to run the platform. Continue with any supplied dumps and list every delivery-dependent check as `не проверено — CF не распакован, запуск платформы не запрошен`. Do not create work directories under `C:\Work`; temporary files belong in `%TEMP%`.

## Procedure

### 1. Fix the inputs and split the passport

- Resolve the three inputs, read them in their current state and record the dump roots. Confirm that each dump has a readable root `Configuration.xml`.
- Read the passport with line numbers. Split it into atomic claims: object, attribute and its type, procedure and its signature, property value, promised absence of other changes. Preserve the original wording and passport line for every claim.
- Do not invent omitted qualifiers. If the text is too ambiguous to identify an object or expected property, mark that claim `не проверено` and name the ambiguity.

### 2. Build the actual diff

Use relative-path inventories and hashes to find candidate added, removed and changed files. A text diff is a discovery aid, not the verdict: parse XML and read BSL declarations for the actual comparison.

Compare at least:

- `Configuration.xml`: root UUID, `Properties/Name`, `Version` and `ChildObjects` composition;
- every top-level object: kind, name, UUID and properties; added and removed objects;
- object children: attributes, tabular sections and their columns, dimensions, resources and other declared child objects — name, UUID, type and relevant qualifiers such as string length, date composition and number precision;
- every module: path, routine declarations and bodies changed between the dumps. Read complete declaration headers, including multi-line signatures; recognize Russian and English `Процедура` / `Функция` / `Procedure` / `Function`, `Асинх` / `Async`, `Экспорт` / `Export`. A declaration-shaped comment or string is not a method.

For each reported method record its declaration line and, when the body changed, the relevant body range. For an XML item record the line where its named element starts and the lines proving the compared properties. Keep paths relative to the owning dump and use `/` in the report.

Run read-only validators when available: `1c-meta-validate` on `Configuration.xml` and changed object descriptors, then `cf-validate` and `dump-validate` for a complete dump (`content/skills/1c-metadata-manage/docs/meta-manage.md`, `content/skills/1c-metadata-manage/docs/cf-manage.md`). Validator failure or absence goes to `Не удалось проверить`; it never turns a structural mismatch into a match.

### 3. Match every passport claim

For each atomic claim, locate the exact object and property/method in the delivery, then compare it with the client base:

- `совпало` — every stated fact is proved. For «added», the item exists in the delivery with the stated properties and is absent from the client base; for «changed», both states agree with the claim.
- `не совпало` — positive evidence contradicts the claim: the item is absent, already present unchanged, or has a different stated type/signature/value. Quote the observed fact.
- `не проверено` — evidence is missing, unreadable or ambiguous. Partial evidence may be stated, but it does not promote the row to `совпало`.

A same-named object is not enough when the passport specifies an attribute, type, qualifier, export modifier or parameters. One matching claim never proves the passport's «других изменений нет» clause.

### 4. Search independently for undeclared changes

Compare every discovered difference with the mapped passport claims. Report each unmapped difference even when the passport has no explicit «no other changes» sentence. Always make focused passes over:

- added, removed or changed exported procedures/functions and their signatures;
- roles, `Roles/<Name>/Ext/Rights.xml`, rights and row-level restrictions;
- scheduled jobs, their properties, handlers and `Ext/Schedule.xml`;
- HTTP services, URL templates, methods and service modules;
- event subscriptions, sources and handlers;
- configuration name and root UUID, plus object and child-object UUID changes.

Then list other unmapped object, attribute, module and file differences found by the inventory. Do not call a formatting-only text difference a functional change. Do not hide a difference merely because it looks harmless or consistent with the passport's intent.

### 5. Delimit what was not proved

Always consider and, when applicable, list:

- runtime behaviour and business data — static dumps do not prove them;
- whether the supplied client dump matches the live client base;
- packaging, signatures, platform version and anything outside the supplied dumps;
- unreadable, encrypted, binary, missing or unparsed artifacts;
- checks whose tools were unavailable or failed.

An unchecked category is not an empty category. Never write «незаявленных изменений нет» unless the comparison actually covered the complete supplied dumps and all required passes succeeded; otherwise write `не обнаружено в проверенной части` and name the uncovered part.

## Report contract

Answer in Russian in exactly this order:

```text
# Сверка паспорта доработок с поставкой

Источники: паспорт <path>; база клиента <path>; поставка <path>.
Итог: <N> совпало, <N> не совпало, <N> не проверено; незаявленных изменений: <N>.

## Пункты паспорта
| Пункт паспорта | Объект | Доказательство | Статус | Комментарий |
|---|---|---|---|---|
| <atomic claim + passport line> | <kind.name / member> | <delivery/file:line; base/file:line when relevant> | совпало / не совпало / не проверено | <observed fact or reason> |

## Незаявленные изменения
| Категория | Объект / изменение | Доказательство |
|---|---|---|
| <category> | <precise fact> | <delivery/file:line; base/file:line or absence evidence> |

## Не удалось проверить
- <check> — <reason and what evidence is missing>.
```

If a block has no rows, say `В проверенной части не обнаружено` and still keep the coverage caveat in `Не удалось проверить`. Do not fill cells with guesses, generic «всё в порядке» or an unlinked conclusion. The final summary follows from the rows, never the other way around.
