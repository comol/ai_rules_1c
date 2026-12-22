---
name: form-ordinary
description: "Ordinary 1C forms (Form.bin, form.frm): read, edit, generate, lint, check bindings, render SVG/PNG/HTML preview. Managed Form.xml -> 1c-metadata-manage."
---

## Ruleset integration

Vendored verbatim from `dreamadv81/form-ordinary` at `a0f5294` (MIT; [NOTICE.md](NOTICE.md)). This section, the frontmatter description and the read-only companion scripts under `tools/` are the progressive split of bulky reference sections into `docs/workflow-reference.md`, `docs/commands-reference.md` and `docs/editing-reference.md` are the only local adaptations; everything below stays verbatim upstream text in Russian.

- **Scope.** This skill owns ordinary forms: `Forms/<Имя>/Ext/Form.bin` (sidecar `<FormType>Ordinary</FormType>`) and the `form.frm` / `form.bsl` / `info.txt` laid out beside it. Managed `Form.xml` → `content/skills/1c-metadata-manage/SKILL.md`; a whole CF / CFE / EPF → `content/skills/v8unpack-cf/SKILL.md`. The MCP pair `unpack_ordinary_form` / `build_ordinary_form` is only a fallback for a lossless container round trip when this skill cannot run (`content/skills/v8unpack-cf/docs/ordinary-forms.md`).
- **Runtime.** Python ≥ 3.12, standard library only. Call the entry point by path: `content/skills/form-ordinary/frm_json.py` — Windows `py -3 <path> …` (check `py -3 --version`; a bare `python` may be the Store alias), macOS / Linux `python3 <path> …`. On a new machine run `selftest` first; a failing selftest closes this route — report it, never hand-edit `Form.bin`. Put `ops.json`, renders, HTML previews and dossiers in a scratch directory, not in the skill directory.
- **Data-binding linter and browser preview (`tools/`).** Two read-only companion tools run directly on `Form.bin`, `form.frm` or a form directory (and auto-detect the owning object XML when inside a configuration export, or accept `--config` / `--root-xml` / `--object-xml`):
  - `py -3 content/skills/form-ordinary/tools/bindings_lint.py <form> [--config <dir> | --root-xml <xml> | --object-xml <xml>] [--form-use item|folder] [--bsl <form.bsl> | --no-bsl] [--show-all] [--json] [--strict]` — checks `BindingList` integrity, metadata attribute/tabular-section/list-column UUIDs, `TableBox` value-type consistency, control-vs-data type mismatches, unbound data controls, and missing `form.bsl` event handlers (exit `0` ok, `1` read/parse error, `2` binding errors).
  - `py -3 content/skills/form-ordinary/tools/browser_preview.py <form> -o <preview.html> [--before <old.frm>] [--config <dir> | --root-xml <xml> | --object-xml <xml>] [--sizes 100%,+25%,+50%,min,max] [--open]` — builds a standalone offline HTML preview with interactive element inspector (data bindings, columns, border anchors, resize behavior, events, diagnostics), guides and `TabOrder` overlays, window resize presets, multi-page panel tab switching, and optional before/after visual diff.
- **Gates still apply.** `decode`, `validate`, `lint`, `layout`, `render`, `brief`, `describe`, `tools/bindings_lint.py` and `tools/browser_preview.py` only read. Before `edit`, `generate`, `encode`, `add-field` or `pack` on a configuration object, check vendor support (`content/skills/1c-metadata-manage/docs/support-manage.md`) and the repository lock (`content/skills/1c-repository-manage/SKILL.md`): this tool checks neither. BSL written into `form.bsl` (`append_procedure`, `--bsl-out`, hand edits) is saved BSL — coding standards and the BSL validator chain apply.
- **Evidence.** A clean `edit` report (its own `validate` and re-parse), clean `tools/bindings_lint.py` output, and an inspected `--render` image or `tools/browser_preview.py` HTML preview are static evidence. Behavioural confirmation is loading the export into the infobase (`content/commands/update1cbase.md`) and opening the form in Designer and Enterprise; until then the form change is unconfirmed.

> **Досье формы с модулем:** `brief` → `code-task.md` и `docs/brief-code.md` → `brief --code-notes`; после сборки досье — два раздела `docs/brief.md`, «Порядок чтения» и «Обзор `brief.md`» (около 10 КБ вместе), остальное по нужде. Для этого остальной текст не нужен.

# form-ordinary

Навык работает с формами обычного приложения 1С 8.x — файлами `form.frm`, которые выгружает конфигуратор (выгрузка конфигурации или внешней обработки в файлы). Навык переводит файл в JSON и собирает его обратно байт в байт, **правит форму перечнем операций**, строит форму по описанию и рассчитывает раскладку элементов при заданном размере окна. Нужна только стандартная библиотека Python 3; команды запускаются из каталога навыка (`python3 frm_json.py …`).

Карта формата (`FORMAT.md`) описывает каждую позицию файла: имя поля, вид значения и смысл. По имени поля из карты свойство называют в `set_property` и `diff --meaning`. Позиция, у которой в карте нет имени, называется `u<индекс>` и переносится без изменений.

**Родитель** — панель или форма, на которой лежит элемент. **Корпус** — набор настоящих форм из конфигураций, по которому проверялись карта и операции.

## Быстрый маршрут по справочникам навыка

Открывайте только раздел, нужный для текущей операции (весь справочник целиком читать не нужно):

| Задача | Файл |
|---|---|
| С чего начать (новая форма vs правка существующей, правило «править только по просьбе», порядок работы) | [docs/workflow-reference.md](docs/workflow-reference.md) |
| Работа с `Form.bin`, визуальный предпросмотр, растяжение в предприятии, вывод реквизита и полный список команд `frm_json.py` | [docs/commands-reference.md](docs/commands-reference.md) |
| Разбор формы, операции и правила правки (`edit`), ядро кодека | [docs/editing-reference.md](docs/editing-reference.md) |

## Тема → файл

| тема | файл |
|---|---|
| Кодек: формат JSON, карта позиций, смысловой дифф, чего кодек не делает. | `docs/codec-format.md` |
| Кодек: как устроены блоки — кнопки, элементы, родитель и блок координат, данные, список выбора, меню, колонки, шрифт. | `docs/codec-blocks.md` |
| Модуль формы, реквизиты, описатель типа: `append_procedure`, `add_attribute`, `remove_attribute`, `bind`, `set_event`; набор «Выбор периода»: `add_period_choice`; сворачиваемая панель настроек: `add_collapsible_panel`. | `docs/edit-module-data.md` |
| Шрифт и кнопка-меню: `set_font`, `set_menu_mode`. | `docs/edit-font-menu.md` |
| Подменю и разделитель панели (`add_button` с `kind`, `parent`), место кнопки (`before`/`after`/`index`, `move_button`), нижняя панель формы, «Провести» и «Отмена проведения», стандартные действия по видам форм, картинка и сочетание клавиш кнопки: `set_button_picture`, `set_button_shortcut`. | `docs/edit-buttons.md` |
| Колонки: вложенный элемент (`set_column_control`, заведение и снятие), первая и последняя колонка, колонка списка значений, колонка таблицы формы списка. | `docs/edit-columns.md` |
| `set_property` — общая операция свойств по имени карты. | `docs/edit-setprop.md` |
| Свойства самой формы и перевёрнутые флаги (`"form": true`), размер формы и направляющие края (`normalize_guides`), обработчики событий формы, шрифт формы, «Сохраняемые значения». | `docs/edit-formprops.md` |
| Связь по типу (`set_type_link`), кнопки, элементы, колонки и страницы панели; что операции ведут сами; чего редактор не умеет. | `docs/edit-rules.md` |
| Привязки границ: `set_anchors`, `normalize_anchors`, `repair_anchors`, встречные записи, роли осей; формы, которые не растягиваются в предприятии. | `docs/anchors.md` |
| Страницы самой формы: `add_form_page`, `remove_form_page`; перестановка страниц панели и формы: `move_page`, `move_form_page`, место новой страницы (`before`/`after`/`index`). | `docs/form-pages.md` |
| Один дизайн формы: `set_view`, `design`. | `docs/design.md` |
| Раскладка при размере окна (`layout`, `relayout`), рендер (`render`) и его калибровка по снимкам. | `docs/layout.md` |
| Форма с нуля: `new`, `generate` без `--form`, `remove_attribute`; сквозной пример — обработка с парами, датой, флажком, переключателями, полем выбора, многострочным полем, таблицей, закладками и нижней панелью; входные форматы, о которые спотыкаются. | `docs/from-scratch.md` |
| Генерация формы по описанию (`generate`): блоки, поле выбора со списком, многострочное поле, переключатели, поле картинки, подвал под растянутой таблицей, «рядом» (ряд, блок справа, две области с разделителем), исходная форма, отказы, формы списков и обработок, чего генерация не делает. | `docs/generate.md` |
| Разбор формы для LLM: порядок чтения досье `brief`, вопросы дизайна, формат замечания с источником и важностью, отчёт человеку. | `docs/brief.md` |
| Разбор кода формы моделью до досье: порядок жизни формы, что искать в модуле, схема записей `code-notes.json`, что навык проверяет и что рисует. | `docs/brief-code.md` |
| Редкие случаи разбора кода: `Выполнить`, таймер, кнопки, созданные кодом, оформление строк, псевдонимы, свойства формы. Читать, только когда на раздел ссылается задание. | `docs/brief-code-rare.md` |
| Линтер ритма (`lint`): роды замечаний, показатели, диапазон большинства, исключения. | `docs/lint.md` |
| Описание по готовой форме (`describe`): блоки словаря `generate`, ключ `skipped`. | `docs/describe.md` |
| `Form.bin`: раскладка и сборка (`unpack`, `pack`), когда они выполняются, каталог с внешней сборкой, отказы. | `docs/formbin.md` |
| Внешняя обработка и отчёт `.epf`/`.erf`: таблица ссылок `copyinfo`, когда обработку, собранную `ibcmd`, надо дополнить (`epf-copyinfo`), что дописывается, отказы; форма внешней обработки или отчёта с привязками к реквизитам и табличным частям (`--root-xml`) от формы до сборки. | `docs/epf.md` |
