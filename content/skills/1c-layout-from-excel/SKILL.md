---
name: 1c-layout-from-excel
description: "Use when converting .xlsx to MXL (OfficeCLI, mxl-compile) or building multi-sheet XLSX via ТабличныйДокумент / ПакетОтображаемыхДокументов (no COM)."
---

# 1C Layout from Excel (via OfficeCLI)

Use sections 1–5 when a print form or report layout specification is supplied as an Excel file (`.xlsx`). Do **not** convert an `.xlsx` to a screenshot and fall back to `img-grid-analysis` by default — Excel already holds exact sheets, cells, merges, widths, borders, fonts, and number formats. Use section 6 when reading an input `.xlsx` or generating a single- or multi-sheet `.xlsx` from 1C BSL without `COMОбъект("Excel.Application")`.

## 1. Preflight OfficeCLI

Verify `officecli` without triggering background updates (`OFFICECLI_SKIP_UPDATE=1`):

1. Resolve `officecli` from `PATH` or `%LOCALAPPDATA%\OfficeCLI\officecli.exe` (Windows) / `~/.local/bin/officecli` (macOS/Linux).
2. Probe `officecli --version` with `OFFICECLI_SKIP_UPDATE=1`.
3. If `officecli` is not installed, ask the user whether to install it via `content/commands/install-officecli.md` (`/install-officecli`). Do not install silently and do not pretend an uninspected `.xlsx` was read.

## 2. Structural Inspection with OfficeCLI

Inspect the workbook structure layer-by-layer using JSON output:

```powershell
$env:OFFICECLI_SKIP_UPDATE = '1'
officecli get "template.xlsx" / --json
officecli get "template.xlsx" /Sheet1 --json
officecli get "template.xlsx" /Sheet1/A1:M60 --json
```

Extract and record before drafting MXL JSON DSL:

- sheet name and active print range;
- column count, relative column widths, row heights;
- merged cell spans (`col`, `span`, `rowspan`);
- fonts, alignments, wrap flags, borders, fill colors, number/date formats;
- static labels vs dynamic placeholders (`[Param]` / `{Param}` / demo values) and repeating row blocks (header, table header, table row, totals, footer).

When visual confirmation of a complex block is genuinely needed, render a bounded preview with `officecli view "template.xlsx" screenshot --range "Sheet1!A1:M40" -o preview.png`.

## 3. Honest Fidelity Boundary (What Transfers vs What Does Not)

Separate the visual scaffold from runtime 1C logic:

- **Transfers into `mxl-compile` JSON DSL:** grid, merges, column widths (`columnWidths` / `columnSets`), row heights, fonts, borders, fills, alignments, text wrap, number formats, static texts, parameters (`param`) and template strings (`template`).
- **Does NOT transfer automatically:** Excel formulas (must be replaced by BSL / DCS calculations), freeze panes, auto-filters, conditional formatting rules, embedded charts, and 1C named areas (`ПолучитьОбласть("Шапка")`, `"Строка"`, `"Итого"`).

Never claim that an imported or converted Excel sheet is a finished DCS (`СКД`) layout or a lossless Excel round-trip.

## 4. Build and Validate `Template.xml`

Route all metadata and XML mutations through `content/skills/1c-metadata-manage/SKILL.md` (`docs/mxl-manage.md` and `docs/template-manage.md`) — never hand-write `Template.xml`:

1. Register a new template object with `add-template` when it does not exist yet.
2. Author the compact MXL JSON DSL definition (named `areas` top-to-bottom: `Title` / `Header` / `TableHeader` / `Row` / `Total` / `Footer`, `styles`, `fonts`, `columnWidths`).
3. Compile via `mxl-compile` → validate via `mxl-validate` → inspect areas and parameters via `mxl-info -WithText`.
4. Verify XML via Gate 5 (`verify_xml` with `object_type="Макет"`) when MCP is exposed.

## 5. Tabular Output Data Contract (Before Writing Fill Code)

Visual fidelity does not prove data correctness. Before writing BSL fill code or DCS binding for the new layout, establish a concise **data contract** and confirm the underlying query/dataset (via `1c-data-mcp` Gate 3a on a dev/test base when available):

| Layout parameter / column | Source field / expression | Empty / NULL rule | Row key / cardinality | Control total |
|---|---|---|---|---|
| `<ParamName>` | `<QueryField / Calc>` | `<required / 0 / "">` | `<unique key, 1 or N>` | `<sum / count / n/a>` |

Check six invariants on the dataset: (1) all fields exist with expected types, (2) row count matches active filters/period, (3) NULLs and empty refs handled, (4) no unintended duplicates by business key, (5) aggregate totals match independent query sums (not just sample rows), (6) sample boundary rows inspected. If no dev/test IB is available, record data-contract runtime verification as unverified under **Risks**.

## 6. Reading and Writing Multi-Sheet XLSX in BSL (No `COMОбъект`)

Never instantiate `Новый COMОбъект("Excel.Application")` in 1C code — it requires Windows + installed Excel and violates `standards(name="dev-standards-architecture") §3`. Use native cross-platform `ТабличныйДокумент` and `ПакетОтображаемыхДокументов`.

### 6.1. Reading an Input `.xlsx` (Server)

- `ТабличныйДокумент.Прочитать(<ИмяФайла>, <СпособЧтенияЗначений>)` (`since 8.0`; `СпособЧтенияЗначенийТабличногоДокумента` `since 8.3.4`, default `Текст`) is available on server, thick client, and external connection (not thin/web client).
- Pass a **file path**, not a stream — stream reading accepts only `MXL`, `MXL7`, `ODS` (not `XLSX`).
- Read typed numbers/dates via `СпособЧтенияЗначенийТабличногоДокумента.Значение` and guard every cell with `Ячейка.СодержитЗначение` (`since 8.2`): `.Значение` is available only when `СодержитЗначение` is true; otherwise read `.Текст`.

```bsl
// Выполнять в серверном контексте
Функция ПрочитатьВходнойXLSX(ИмяФайла)

	ТабДок = Новый ТабличныйДокумент;
	ТабДок.Прочитать(ИмяФайла, СпособЧтенияЗначенийТабличногоДокумента.Значение);

	Строки = Новый Массив;
	Для НомерСтроки = 1 По ТабДок.ВысотаТаблицы Цикл
		СтрокаДанных = Новый Массив;
		Для НомерКолонки = 1 По ТабДок.ШиринаТаблицы Цикл
			Ячейка = ТабДок.Область(НомерСтроки, НомерКолонки);
			Если Ячейка.СодержитЗначение Тогда
				СтрокаДанных.Добавить(Ячейка.Значение);
			Иначе
				СтрокаДанных.Добавить(Ячейка.Текст);
			КонецЕсли;
		КонецЦикла;
		Строки.Добавить(СтрокаДанных);
	КонецЦикла;

	Возврат Строки;

КонецФункции
```

### 6.2. Writing Multi-Sheet `.xlsx` with Tabs and Cell Fill

- **Single sheet:** build a `ТабличныйДокумент` (from a compiled MXL template or via `Область(...)`) and save with `ТабДок.Записать(ИмяФайла, ТипФайлаТабличногоДокумента.XLSX)` (`Записать` `since 8.1`; `XLSX` `since 8.2`).
- **Fill & formatting:** set fill via `ОбластьЯчеек.ЦветФона = Новый Цвет(Красный, Зеленый, Синий)` (`ЦветФона` `since 8.2`, RGB constructor `since 8.0`), plus `.ЦветТекста`, `.Шрифт`, `.Формат`, and single-column width via `ТабДок.Область(, НомерКолонки, , НомерКолонки).ШиринаКолонки`. For typed numeric/date cells, set `Ячейка.СодержитЗначение = Истина` before assigning `Ячейка.Значение`.
- **Multi-sheet workbook with tabs (platform ≥ 8.3.12):**
  1. Put each `ТабличныйДокумент` into temp storage via `ПоместитьВоВременноеХранилище(Лист)` (or pass form `УникальныйИдентификатор` for automatic form-close cleanup).
  2. Add the address to `Пакет = Новый ПакетОтображаемыхДокументов` (`since 8.3.3`) via `Элемент = Пакет.Состав.Добавить(Адрес)` — `Добавить` expects a **temp-storage address string** (not a `ТабличныйДокумент`) and runs on server / thick client / external connection / mobile (not thin/web client).
  3. Set the Excel tab title via `Элемент.Наименование` (`since 8.3.12`): max **31 characters** (auto-truncated); `` : / \ ? * [ ] ` `` are replaced with `_`.
  4. Write via `Пакет.Записать(ИмяФайла, ТипФайлаПакетаОтображаемыхДокументов.XLSX)` (`since 8.3.12` — note the batch enum `ТипФайлаПакетаОтображаемыхДокументов.XLSX`, **not** `ТипФайлаТабличногоДокумента.XLSX`). On thick or mobile clients where `Состав.Добавить` is also available (≥ 8.3.18), use `Пакет.ЗаписатьАсинх(ИмяФайла, ТипФайлаПакетаОтображаемыхДокументов.XLSX)` (for thin/web clients, assemble and write on the server and deliver the resulting `.xlsx`).
  5. Delete non-form-bound addresses via `УдалитьИзВременногоХранилища(Адрес)` on both success and failure.

```bsl
// Выполнять в серверном контексте (платформа >= 8.3.12)
Процедура ЗаписатьМноголистовойXLSX(ИмяФайла, СуммаИтого)

	ЛистСводка = Новый ТабличныйДокумент;
	ЛистСводка.Область(1, 1).Текст = "Показатель";
	ЛистСводка.Область(1, 2).Текст = "Сумма";
	ОбластьШапки = ЛистСводка.Область(1, 1, 1, 2);
	ОбластьШапки.ЦветФона = Новый Цвет(217, 225, 242);
	ОбластьШапки.ЦветТекста = Новый Цвет(31, 78, 121);
	ЛистСводка.Область(, 1, , 1).ШиринаКолонки = 25;
	ЛистСводка.Область(, 2, , 2).ШиринаКолонки = 16;

	ЛистСводка.Область(2, 1).Текст = "Итого";
	ЯчейкаСуммы = ЛистСводка.Область(2, 2);
	ЯчейкаСуммы.СодержитЗначение = Истина;
	ЯчейкаСуммы.Значение = СуммаИтого;
	ЯчейкаСуммы.Формат = "ЧЦ=15; ЧДЦ=2";

	ЛистДетали = Новый ТабличныйДокумент;
	ЛистДетали.Область(1, 1).Текст = "Строка";
	ЛистДетали.Область(1, 1).ЦветФона = Новый Цвет(226, 239, 218);

	АдресаХранилища = Новый Массив;
	Пакет = Новый ПакетОтображаемыхДокументов;

	АдресСводки = ПоместитьВоВременноеХранилище(ЛистСводка);
	АдресаХранилища.Добавить(АдресСводки);
	ЭлементСводки = Пакет.Состав.Добавить(АдресСводки);
	ЭлементСводки.Наименование = "Сводка";

	АдресДеталей = ПоместитьВоВременноеХранилище(ЛистДетали);
	АдресаХранилища.Добавить(АдресДеталей);
	ЭлементДеталей = Пакет.Состав.Добавить(АдресДеталей);
	ЭлементДеталей.Наименование = "Детализация";

	Попытка
		Пакет.Записать(ИмяФайла, ТипФайлаПакетаОтображаемыхДокументов.XLSX);
	Исключение
		Для Каждого Адрес Из АдресаХранилища Цикл
			УдалитьИзВременногоХранилища(Адрес);
		КонецЦикла;
		ВызватьИсключение;
	КонецПопытки;

	Для Каждого Адрес Из АдресаХранилища Цикл
		УдалитьИзВременногоХранилища(Адрес);
	КонецЦикла;

КонецПроцедуры
```
