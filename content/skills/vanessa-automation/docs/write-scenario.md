# Writing VA scenarios (this repo)

Upstream: VA `InstructionsWriteScenario.md` (https://pr-mex.github.io/vanessa-automation/dev/AI/).

## Before the first `.feature` edit

**Сначала тест-менеджер этой сессии.** Если `9876` не слушает `1cv8c` — один `Start-VanessaMcp.ps1` (тонкий `/TESTMANAGER` + `runMcp`), затем до **3** `mcp_auth` с паузой (~10 с). Таймаут `mcp_auth` на мёртвом порте — не повод править фичу вслепую и не «уже fail-closed». Копирование шагов из рабочей фичи **не** отменяет этот подъём.

**Стоп без живого MCP.** Если после этого цикла в **этой** сессии `user-VanessaAutomation` не `ready` (timeout, `error`/`needsAuth`, в схеме только `mcp_auth`, `get_VanessaAutomation_state` не отвечает) — **не создавать и не править** `.feature`. Не угадывать шаги из памяти. Сказать пользователю поднять Vanessa MCP. Писать фичи «вслепую» жрёт токены и даёт непредсказуемый Gherkin.

1. `get_data_from_knowledge_base` `format=all` and apply it.
2. `frequently_used_steps` `limit=100`.
3. If TestClient is connected: `get_form_analysis` / `window_management` for the real form — do not invent button names.

## Feature shape

```gherkin
#language: ru
@tree
@smoke
Функционал: <short name>

Контекст:
	Дано Я запускаю сценарий открытия TestClient или подключаю уже существующий
	И я закрываю все окна клиентского приложения

Сценарий: Уникальное_имя_без_пробела_перед_номером
	Дано Я открываю навигационную ссылку "e1cib/list/Справочник.Имя"
	Тогда не появилось окно предупреждения системы
	И я нажимаю на кнопку с именем 'ФормаСоздать'
	И элемент формы с именем 'хк_Поле' присутствует на форме
	И я закрываю все окна клиентского приложения
```

- Double quotes around step parameters (`"<НавСсылка>"`). Table cells: no extra quotes and **no padding spaces** — VA substitutes the cell verbatim; trailing spaces break `e1cib/...` links.
- Scenario Outline: `Структура сценария:` **does not substitute** `<Параметр>` in steps on VA 1.2.043.28 (MCP-verified). Emit a separate `Сценарий:` per object with a hardcoded navigation link.
- Close all windows at the start of each scenario (Контекст and/or first step).
- Comment each requirement being checked (`// 1. Поле хк_URLСервиса видно на форме создания`).

## Restart-safe catalog data (CI)

**Очистка — только по тестовым данным, всегда с отбором.** База у прогона общая с людьми: `НаборЗаписей = РегистрыСведений.<…>.СоздатьНаборЗаписей(); НаборЗаписей.Записать();` без `Отбор` стирает **весь** регистр, то есть и ручные данные пользователя. Приводить к исходному состоянию один тестовый объект (по номеру/коду/наименованию), а не таблицу целиком; в комментарии шага писать, какой объект чистится.

Copy cleanup from a **working feature in this dump**, not from memory. Typical pattern: `ФормаНайти` → exact match → `пока в таблице … количество строк ">" 0`.

- One unique test name **per scenario** (`ВА_…`). CI may run a single scenario; do not open an object created by a previous scenario in the same file.
- `Если в таблице есть строка` deletes **one** duplicate. After a failed run there are several rows with the same name — use the while-loop.
- `я удаляю строку` on a row **already marked for deletion** often does not open `1С:Предприятие`. If the current row is marked — `я прерываю цикл`. Unmarked — `я меняю пометку удаления строки` and `Button0` (same as the deletion-mark smoke test).
- After cleanup, choose by name: last row of the search + `текущая строка не помечена на удаление`.
- Window title for a **list** is ListPresentation; for **create/item** it is ObjectPresentation (`Настройки интеграции` vs `Настройка интеграции (создание)`).
- Fill required attributes before `ФормаЗаписатьИЗакрыть`.
- «Кнопка не найдена» or «недоступный элемент»: first `unica_view` на узле формы. The click needs a Button element with that name. A form command with no button (`AutoCommandBar` without autofill) cannot be clicked. A table with `CommandBarLocation=None` hides buttons on its command bar. `close_function_panel` only after the button is already in the form. Privileged mode and granting roles do not create the button.
- If the scenario writes catalogs, run the feature a **second** time before declaring it CI-ready.

## Jenkins / CI (не путать с локальным MCP)

Зелёный прогон на пустой локальной базе не доказывает CI: там обычно весь каталог фич, другой пользователь TestClient, часто `ИскатьЭлементыФормыПоИмени=false`, отладка TestClient, регламентные задания файловой ИБ не отключены.

- Требование не про запись (видимость, доступность, ввод) — **не** `ФормаЗаписатьИЗакрыть` и не `я жду закрытия окна '… (создание)*'`. После проверки: `И я закрываю все окна клиентского приложения` (как в шаблоне фичи выше).
- Если запись нужна: канон из тестов VA — `'Имя (создание) *'` **с пробелом** перед `*`. Не копировать wait-close с уже записанного элемента (`Имя (Тип)*`) на форму создания.
- Если после `ЗаписатьИЗакрыть` активное окно всё ещё `… (создание) *` — объект не записался. Не увеличивать таймаут. Не клеить вслепую `Если появилось предупреждение` + `Button0` (это может подтвердить «сохранить» или чужой вопрос формы).
- Не `я перехожу к следующему реквизиту` после числа/флага, если Tab может попасть на флажок с вопросом «Записать?». Не заполнять многострочные поля, если они не входят в требование.
- Find: выбирать поле «Наименование», не служебные колонки вроде CompareType. Таблица с `Доступность=Нет` — не считать строки; выключенная кнопка — шаг «не доступен», не «отсутствует».
- Выпадающий список (перечисление, QuickChoice): шаг `выбираю точное значение` может пройти, а `стал равен` показать `<>`. Не вводить другое поле сразу после выбора (особенно наименование). Значение выбирать последним; фиксировать `я выбираю по строке`, затем `я активизирую поле с именем` уже заполненного поля, сразу проверять `стал равен`. Не Tab, если следующий реквизит открывает вопрос.
- `ВвестиТекст` / `в таблице … я ввожу текст` — не в колонку с `PasswordMode` и не в составной тип. На CI при `ИскатьЭлементыФормыПоИмени=false` шаг с именем колонки-представления часто попадает в одноимённое поле пароля. Такие ячейки не заполнять. Сценарий строить по фактическому OnChange (пустые значения часто не открывают вопрос). Не менять модуль формы только чтобы шаг стал зелёным.

## Allowed vs forbidden (VA writer + this repo)

**Use:** standard VA steps from `search_for_steps_by_keywords`; `Контекст:` only to attach TestClient in smoke features.

**Do not:** `Переменные:`; connect a library of steps; Gherkin `Попытка`; `я вызываю исключение` as a substitute for an assert; `Я открываю основную форму справочника/документа`.

## After writing

1. `check_syntax` `filePath` = full path under `features/`.
2. `open_feature_file` / `load_features`.
3. `run_scenario` `filePath` `mode=all` (or `reloadAndRunFromLine` after a one-line fix). Without a green run the change is not done.
4. Failure: OS screenshot via `get_window_list_os` → `get_window_screenshot_os`, plus `get_form_analysis`. Two failed fix attempts → stop and ask the user.

## Command interface (when nav link is not the requirement)

Working project pattern:

```gherkin
И В командном интерфейсе я выбираю "ИмяРаздела" "ИмяКоманды"
Тогда открылось окно "Заголовок"
```

Discover names with `manage_command_interface` `get_all` / `get_section_panel`.
