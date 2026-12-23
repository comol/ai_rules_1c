# Vanessa Automation MCP — tools

Server id in Cursor: `user-VanessaAutomation`. Official table: https://pr-mex.github.io/vanessa-automation/dev/AI/

**Session start:** канон — user rule `ui-testing-tools` (все проекты). Вызвать `mcp_auth` (пустые аргументы) на `user-VanessaAutomation` до любого другого инструмента VA — особенно если discovery показывает `error` / `needsAuth`, после старта `1cv8c` / `Start-VanessaMcp.ps1` текущего репозитория, или если в схеме виден только `mcp_auth`. Порт `VA_MCP_PORT` (иначе `9876`) у `1cv8c` ещё не значит, что у Cursor есть сессия. Транспорт Cursor по умолчанию — stdio-мост в user `mcp.json` к `127.0.0.1` на этом порту; на `url` не переключать. Затем `GetDynamicTools` / `GetMcpTools` для **одного** `toolName` перед первым вызовом этого инструмента.

Если в **этой** сессии порт не слушает `1cv8c` — **один** `Start-VanessaMcp.ps1` текущего репозитория (тест-менеджер `/TESTMANAGER` + `runMcp`) **до** правок фичи. Таймаут `mcp_auth` на мёртвом порте — сначала старт, не fail-closed. После старта ждать `ready`: до **3** `mcp_auth` с паузой (~10 с), без нового запуска скрипта. Если после этого цикла namespace не `ready` — **не писать `.feature`**, не вызывать остальные VA-инструменты и не изобретать шаги. Дальше — пользователь **MCP: Restart**. Правка `.feature` без последующего `run_scenario` не считается сделанной. `1cv8c` не завершать.

## Session / editor

| Tool | Key args | Use |
|---|---|---|
| `mcp_auth` | `{}` | Authenticate / re-bind MCP after VA start or discovery failure |
| `get_VanessaAutomation_state` | — | Feature loaded? TestClient connected? |
| `get_environment_data` | — | Platform, VA version, VanessaExt, IB connection string |
| `get_editor_state` | — | Monaco tabs, cursor, errors |
| `open_feature_file` | `filePath` | Open before `check_syntax` / step run |
| `load_features` | `path` optional | Reload from disk after an edit |
| `check_syntax` | `filePath` | Unknown steps / Gherkin structure |
| `get_info_about_line_scenario` | line in open file | Details of one step |
| `infobase_info` | — | IB / configuration / extensions summary |

## Knowledge and steps

| Tool | Key args | Use |
|---|---|---|
| `get_data_from_knowledge_base` | `format` (`all` first in session; then `question_search` / `answers_search` / `one_question`) | Mandatory before writing scenarios |
| `frequently_used_steps` | `limit` | Prefer these phrasings |
| `search_for_steps_by_keywords` | `search_name`, `exclude_name`, `search_type`, `limit` | Find exact Gherkin; `\|` = OR |

## Test client

| Tool | Key args | Use |
|---|---|---|
| `connect_test_client` | `profileName` | Attach if disconnected |
| `close_test_client` | `profileName` optional | After tests that must drop the session |
| `manage_test_client_profiles` | `action` (`get_list` / `add` / `edit`), `name` for add/edit | Profile table |
| `get_extension_list` | — | CFE in TestClient (need `ДоработкаФорм`, `VAExtension`) |

`get_list` still requires schema `name` if the descriptor marks it required — pass a dummy only if the call rejects empty; prefer `get_list` with just `action` first.

## Windows and navigation

| Tool | Key args | Use |
|---|---|---|
| `get_window_list_testclient` | — | Internal 1C windows (not OS windows) |
| `window_management` | `action`: `activate` / `close` / `open_navigation`; `window_title` or `navigation_link` | Open `e1cib/list/...` or `e1cib/data/...?ref=` |
| `get_active_window_data` | `type`: `window_caption` / `navigation_link` / `form_name` / `form_caption` | Identify the active form |
| `manage_command_interface` | `action`: `get_section_panel` / `get_function_panel` / `click_section_panel` / `click_function_panel` / `close_function_panel` / `get_all` | Command interface; `command` for clicks |

## Form and data

| Tool | Key args | Use |
|---|---|---|
| `get_form_analysis` | `format`: `full` / `gherkin` / `elements` / `buttons` / `messages` | Tree + visibility; collapsed parent ⇒ child not clickable |
| `get_form_element_data` | `element_name` | One control |
| `manage_form_elements` | `action` + `element_name` / `value` / `table_name` | Clicks, input, tabs, groups |
| `execute_form_actions` | `actions_json` | Batch of the same actions |
| `get_object_attributes` | `data_mode`, optional `attribute_name` | Object form only, not lists |
| `get_table_data` | `object_type` (1 catalog …), `object_name` | Existing data + navigation links |
| `get_window_list_os` + `get_window_screenshot_os` | `window_title`, `color_mode` | Screenshot after a failed step |
| `user_actions_recording` | `action`: `start` / `stop` | Turbo Gherkin from a manual pass |
| `save_table_document_to_file` | `form_element_name`, `file_name`, `format` | Spreadsheet vs mxl etalon |

## Run

| Tool | Key args | Use |
|---|---|---|
| `run_scenario` | `filePath`, `mode` (`all` / `reloadAndRun` / `selected` / `fromCurrentStep` / `reloadAndRunFromLine`), `lineNumber` | Execute |
| `select_scenario` | scenario name | Then `mode=selected` |
| `select_step` | line | Then `fromCurrentStep` |
| `execute_feature_step` | line in open file | One step |
| `stop_scenario` | — | Abort a run |
| `get_test_results` | optional scenario id | Last run details |
| `manage_breakpoints` | `toggle` / `remove_all` / `list` | Debug |
| `manage_variables` | `get` / `set` / `delete` | Context variables |
| `voice_notification` | per schema | Optional; skip if noisy |

## Config snippet (Cursor)

```json
"VanessaAutomation": {
  "url": "http://localhost:9876/mcp"
}
```

Launch example (port must match):

```text
1cv8c.exe ENTERPRISE /TESTMANAGER /IBConnectionString "File=""<IB>"";" /Execute "<path>\vanessa-automation.epf" /C "runMcp;mcpPort=9876"
```
