---
name: vanessa-automation
description: >-
  Writes, debugs and runs Vanessa Automation Gherkin scenario tests via MCP
  VanessaAutomation (http://localhost:9876/mcp). Use when the user mentions
  Vanessa, VA, feature-файлы, сценарные тесты, Turbo Gherkin, TestClient,
  открытие форм, or asks to make VA tests work.
---

# Vanessa Automation — scenario tests

**Design** of tests (YaXUnit vs VA, фикстуры) → Unica skill `test-authoring`. This skill is **live** Gherkin / TestClient via Vanessa MCP.

Canon: https://pr-mex.github.io/vanessa-automation/dev/AI/

MCP в любой конфигурации: `user-VanessaAutomation`. Канон сессии — user rule `ui-testing-tools` (все проекты). По умолчанию это stdio-мост в user `mcp.json`; на `url` не переключать. Мост ходит на `http://127.0.0.1:<port>/mcp`. Порт — `VA_MCP_PORT` текущего репозитория, иначе `9876`. Слушает `1cv8c`. `1cv8` и `1cv8c` не завершать. Считать доступным, только когда инструменты есть в живой схеме.

**Fail-closed (не жечь токены).** Писать, править и прогонять `.feature` **только** при живом MCP: namespace `ready`, в схеме есть инструменты кроме `mcp_auth`, `get_VanessaAutomation_state` отвечает.

**Тест-менеджер в этой сессии.** Общий скрипт `%LOCALAPPDATA%\va-mcp\Start-VanessaMcp.ps1 -RepoRoot <корень текущего репозитория>` поднимает тонкий клиент `/TESTMANAGER` только этой базы из её `.dev.env`. Копии `tools/va/Start-VanessaMcp.ps1` в проекте нет и не требуется. Чужие окна скрипт не перебирает. Если эта сессия пишет или прогоняет сценарии либо вызывает инструменты Vanessa, а порт не слушает `1cv8c` — **один** запуск этого скрипта, затем ждать `ready`: до **3** `mcp_auth` с паузой (~10 с), без второго запуска. Открытие окна, переподключение MCP и проверка «жив ли Vanessa» скрипт не вызывают. Таймаут `mcp_auth` при мёртвом порте во время такой работы — не fail-closed: сначала старт. Fail-closed прошлого чата / compaction **не** отменяет старт. Копирование шагов из рабочей фичи **не** отменяет ни тест-менеджер, ни прогон. Stdio-мост сеанс 1С не запускает: открытие окна, переподключение MCP и проверка доступности `Start-VanessaMcp.ps1` не вызывают. Агент вызывает общий скрипт с `-RepoRoot` текущего репозитория, и только когда эта сессия пишет или прогоняет сценарии либо вызывает инструменты Vanessa, а порт ещё не слушает `1cv8c`. Выход моста с «порт не слушает» — не повод писать путь машины в git и не повод стартовать 1С ради проверки. После замены процесса тест-менеджера вызовы могут вернуть HTTP 422 «is not JSON», пока `mcp_auth` пишет успех: мост держит старую сессию. Завершить только процесс моста (в командной строке `VaMcpStdioProxy`), не `1cv8` и не `1cv8c`. Следующий вызов поднимает мост заново, затем `mcp_auth`.

**Fail-closed** только после исчерпания этого цикла в **этой** сессии: не сочинять Gherkin из памяти/диффа/Unica, не `check_syntax`/`run_scenario` вхолостую, не крутить `Start-VanessaMcp.ps1` повторно, не Unica `test` `va`. Сказать пользователю поднять Vanessa / **MCP: Restart**.

**Проверка обязательна.** После правки `.feature`: `open_feature_file` → `load_features` → `check_syntax` → `run_scenario` изменённых сценариев. Правка без зелёного прогона не сделана.

## When to load companions

| File | Load when |
|---|---|
| [docs/mcp-tools.md](docs/mcp-tools.md) | First MCP call in the session, or switching tools |
| [docs/write-scenario.md](docs/write-scenario.md) | Writing or fixing a `.feature` |

## Hard sequence (do not skip)

0. **`mcp_auth` на `user-VanessaAutomation`** — почти всегда первым шагом сессии VA. Обязательно, если `GetDynamicTools` / discovery показывает `namespaceStatus` `error` / `needsAuth`, после `Start-VanessaMcp.ps1`, или если в схеме виден только `mcp_auth`. Вызов: `CallDynamicTool` namespace `user-VanessaAutomation`, toolName `mcp_auth`, arguments `{}`. Без этого остальные инструменты VA недоступны, даже когда порт `9876` уже слушает `1cv8c`. Не ждать «MCP: Restart» от пользователя, пока не попробовали `mcp_auth`.
1. `GetDynamicTools` / `GetMcpTools` на `user-VanessaAutomation` для **одного** `toolName`, который сейчас вызываете (не весь namespace).
2. `get_data_from_knowledge_base` with `format=all` (или `short_info` → точечный поиск) — first VA action of the session after auth. Read the result; apply it.
3. `get_VanessaAutomation_state` — is TestClient connected? Which profile?
4. `search_for_steps_by_keywords` for every step you are not copying from a working project feature. Do not invent Gherkin. Cleanup / unique `ВА_` names / self-contained scenarios / Jenkins wait-close / dropdown commit / no `ВвестиТекст` on PasswordMode — [docs/write-scenario.md](docs/write-scenario.md) «Restart-safe» и «Jenkins / CI»; in PSSL also skill `pssl-library` и `.cursor/rules/vanessa-jenkins.mdc`.
   Для «сценарий не должен зависеть от прошлого прогона» есть готовый шаг `И я выполняю код встроенного языка на сервере без контекста`: им приводят данные базы к исходному состоянию **до** проверок (например, чистят записи регистра по тестовому объекту), а не надеются, что предыдущий прогон завершился.
5. After editing a `.feature`: `open_feature_file` → `load_features` (VA caches the editor buffer) → `check_syntax` → `run_scenario` of the changed scenarios. `run_scenario` принимает **абсолютный** путь к файлу: с относительным инструмент файл не находит. Do not stop after the file save.
6. On a failed step whose text is «кнопка не найдена» or «недоступный элемент управления»: first `unica_view` на узле формы (ветви элементов и команд). A `commands` entry is not a button. Need a Button element, its parent, and `commandBarLocation`. Table `CommandBarLocation=None` hides that table's command bar. `AutoCommandBar` without autofill and without a button element cannot be clicked. Function panel, screenshots, `УстановитьПривилегированныйРежим`, and role grants come only after the button exists in the form. `ПравоДоступа` inside privileged mode does not prove the session right. Calling privileged mode off before on raises «привилегированный режим не был установлен» and is not a product defect.
   If the button is in the form and the message says the function panel blocks the UI: `manage_command_interface` `action=close_function_panel`, then the same step. A foreign section's panel covers the form; open the object's own section before retrying the scenario.
   Other failures: `get_window_list_testclient` → `get_form_analysis` / `get_form_element_data` → fix the failing line → `run_scenario` `mode=reloadAndRunFromLine` (do not restart the whole feature for a renamed button).

If this session is writing or running scenarios, or calling Vanessa tools, and the port is down (его не слушает `1cv8c`): **один** запуск `%LOCALAPPDATA%\va-mcp\Start-VanessaMcp.ps1 -RepoRoot <корень>` (тест-менеджер, `runMcp`), **до** правок `.feature`. Открытие окна и проверка доступности MCP скрипт не вызывают. Затем ждать `ready`: до **3** `mcp_auth` с паузой (~10 с), без нового запуска. Если после этого цикла namespace всё ещё `error` / timeout — **не писать фичи**, попросить **MCP: Restart**. Не подменять прогон копированием шагов из другой фичи.

## Opening object forms

Do **not** use `Я открываю основную форму справочника/документа` — it navigates `e1cib/data/...` **without** `?ref=` and fails with «Не удалось перейти по навигационной ссылке».

Examples below use PSSL DemoSSL names (`_ДемоНоменклатура`, `хк_…`). In other dumps inspect that dump's forms and substitute its object / field names.

Verified working (no spaces after the link in `Примеры` cells):

```gherkin
Дано Я открываю навигационную ссылку "e1cib/list/Справочник._ДемоНоменклатура"
Тогда не появилось окно предупреждения системы
И я нажимаю на кнопку с именем 'ФормаСоздать'
И элемент формы с именем 'хк_URLСервиса' присутствует на форме
И я закрываю все окна клиентского приложения
```

Documents: `e1cib/list/Документ.<Имя>`. Subordinate catalogs need an owner — omit them from smoke create-from-list.

Inspect UI with MCP before writing Gherkin: `window_management` `open_navigation` → `get_form_analysis` → then encode the same clicks as **hardcoded** steps (one `Сценарий:` per object). Do not use `Структура сценария` — `<Параметр>` is not substituted in VA 1.2.043.28.

## TestClient

- Profile in the live DemoSSL session: `Этот клиент`. Connect only if `get_VanessaAutomation_state` says it is disconnected: `connect_test_client` with `profileName`.
- Do not spawn a second client unless the test requires another user.
- Project features keep a `Контекст:` that attaches TestClient. VA multi-agent writer template forbids `Контекст` for *new* business scenarios — keep it here for smoke attach.

## Do not

- Invent step text. Search first.
- Edit `.feature` while this session has not started TestManager (`Start-VanessaMcp.ps1`) and `mcp_auth` is not `ready`.
- Treat a prior-chat fail-closed, an `mcp_auth` timeout on a dead port, or copied steps from a working feature as a reason to skip TestManager or `run_scenario`.
- Finish a `.feature` change without a green `run_scenario` in this session.
- Use `Попытка` in Gherkin, a `Переменные:` section, or `я вызываю исключение` as flow control.
- Drive the 1C TestClient through `agent-browser` / web MCP while VA MCP is connected.
- Open `e1cib/data/<type>.<name>` without a real `?ref=` from `get_table_data`.
