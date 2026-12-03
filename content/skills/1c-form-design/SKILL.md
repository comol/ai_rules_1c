---
name: 1c-form-design
description: "Design or review the visible layout of a 1C managed form, a DCS (СКД) report variant or an MXL print form. Use for field order, captions, table widths, totals and pagination."
---

# Design a 1C form, report or print layout

Start with the task a person must finish. For example, a clerk enters a delivery note from a supplier's invoice, a buyer compares balances by warehouse, or a recipient checks and signs a printed delivery note. Pick the matching section below.

For a new layout, inspect the closest example in the same subsystem. For a revision, walk through the existing layout first. Identify the exact field, column or page where the user has to backtrack, guess a unit or recover a clipped value. In a review, report that finding and the smallest correction. When asked to edit, make the correction and repeat the same walkthrough with the same data.

## Managed form

- Confirm the target client and interface mode («Такси» or «Версия 8.5») from the project. Use the subsystem's form as a reference at its usual window size. If both modes are supported, check the same form in each, especially the header height, command placement and room for rows. [1C interface design standard 722](https://its.1c.ru/db/v8std/content/722/hdoc) · [1C guide to layout in version 8.5](https://its.1c.ru/db/pubnewui85/content/192/hdoc)
- Read the existing tree and bindings via `content/skills/1c-form-inspect/SKILL.md`. Follow `content/rules/forms.md` for the applicable archetype and structural rules. Put each choice before the field that depends on it, for example «Контрагент» before «Договор». Group fields that a person fills or checks together. Give a group a visible caption only when it identifies its contents.
- In a document with a tabular section, walk from the required header fields to entering a complete row. Order the editable columns as the user works. For goods this might be «Номенклатура», «Количество», «Цена», then the calculated «Сумма». Keep row commands with their table and totals close enough to compare with the rows.
- Use the terms on the source document and adjacent forms. Check that the label still identifies its field after resizing. Give descriptions room to grow, leave numbers enough space for sign, decimals and separators, and keep comparable values aligned. Try two similar long item names and a realistic high amount. Inspect keyboard focus and tab order through the same row.

### Customer approval output

For a managed-form revision that needs customer approval, provide a table covering every affected page, group, field and command:

| Location (page / group) | Before | After | Reason |
|---|---|---|---|
| «Основное» / «Поставка» | «Склад» follows «Комментарий» | «Склад» precedes «Комментарий» and is grouped with «Дата отгрузки» | Delivery fields are completed together |

Name the source of the current layout and list open questions about data or behavior separately; do not hide them in visual choices. When a rendering environment is already available, optionally add paired screenshots of each affected page, using the same data and window size for «before» and «after»; inspect both images and note approximations. Do not install a renderer or add a dependency solely for this output: without an existing environment, the table and a focused XML diff are sufficient. Screenshots supplement the table but do not replace the client checks below.

## DCS report (СКД)

- Name the question answered by the default variant. For «Сколько товара осталось на каждом складе?» show the warehouse grouping, item and balance with its unit. Put the period or date and the filters that change the answer where the reader can find them. Open a fresh default variant before testing saved user settings.
- Select only the visible columns needed to answer that question. Keep stable business captions, display order and number precision. Make row labels, subtotals and the grand total distinguishable when the group is expanded or collapsed. Use conditional appearance only for an actionable condition and give it a readable cue beyond color.
- Preserve field paths, selection, resource expressions and existing user variants outside the requested change. Sum only commensurate quantities. For a presentation-only edit, run the same period and filters before and after. Compare a detail row and its subtotal with known values, and inspect an empty selection so the reader can identify the applied filters. For variant and resource semantics retrieve `standards(name="dcs-design")`. [1C data composition system](https://v8.1c.ru/platforma/sistema-komponovki-dannykh/)

## MXL print form

- Start from the approved sample, paper size, orientation and required wording. If the sample is an Excel workbook, use `content/skills/1c-layout-from-excel/SKILL.md`. Identify the fixed header, repeatable row, totals and signature areas that the existing fill procedure uses. Keep their names and parameters when changing presentation.
- Allocate width first to the longest meaningful description. Align amounts on the right with a consistent format and identify the unit or currency in the heading. Wrap names that must print in full. Keep merges in headings or signature blocks where needed so each detail row can grow independently.
- Preview the **filled** document on the intended paper, including page two. Check repeated column headings, the rightmost digit, wrapped rows at the page break, and whether a total or signature ends up alone on the last sheet. Adjust the offending widths or breaks first. The existing MXL renderer can sketch a template. Use platform print preview or its PDF output to confirm actual pagination. [1C spreadsheet document](https://v8.1c.ru/platforma/tablichnyy-dokument/)

## Before delivery

Choose the checks for the artifact in scope. For metadata changes use `content/skills/1c-metadata-manage/SKILL.md` and its form, SKD or MXL validator.

- [ ] **Form:** enter a representative row in the supported window size. Record where focus goes, whether the user can identify the selected item, read the amount and reach the next action.
- [ ] **Report:** open the intended variant with representative filters. Read the period, units and a group total from the result, reconcile the total and inspect the empty selection.
- [ ] **Print:** preview a short document and one that crosses a page boundary with a long description. Check column headings on the continuation, totals and signatures on the final page.
- [ ] Record one concrete before/after observation with a screenshot, a focused XML diff or a print preview. XML can establish binding and column order. State which checks of clipping, keyboard traversal or page breaks you performed in the client or print preview and identify any that remain unverified.
