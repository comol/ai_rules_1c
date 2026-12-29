# 1c-rules — набор правил и инструментов разработки на 1С для ИИ-агентов

## Выбор сценария по задаче

Короткий маршрут от задачи 1С к опубликованным правилам этого репозитория, подходящим [DSH](https://vibecoding1c.ru/harnesses) и [MCP](https://vibecoding1c.ru/mcp_server) и действующим курсам:

| Сценарий | Задача | Опубликованные правила и пакеты | DSH и MCP | Материалы курса |
|---|---|---|---|---|
| **Разработчик 1С** | Доработка BSL, запросов, управляемых и обычных форм, метаданных, расширений и UI-проверки | Базовый свод `AGENTS.md`, on-demand правила (`coding-standards`, `forms`, `query-design`, `mcp-first-search`), навыки [`1c-metadata-manage`](#1c-metadata-manage--управление-структурой-метаданных-1с), [`1c-impact`](#сопутствующие-скиллы), [`1c-platform-help`](#1c-ssl-mcp--библиотека-стандартных-подсистем-бсп), [`1c-form-design`](#дизайн-форм-1с-на-трёх-примерах) и [защитные хуки 1С](#защитные-хуки-1с) | Лучше всего в [DSH](https://vibecoding1c.ru/harnesses) с [комплектом MCP 1С](https://vibecoding1c.ru/mcp_server) (граф, индекс кода, синтаксис, справка, БСП, шаблоны, при необходимости QA MCP); для EDT — опциональный [`edt-mcp`](#edt-mcp--живое-рабочее-пространство-1cedt-опционально) | [Продвинутый вайбкодинг](https://vibecoding1c.ru/vibecourse); для команд — [Внедрение ИИ в командах](https://vibecoding1c.ru/aiteams) |
| **Аналитик 1С** | Разбор встреч, описание процессов, ЧТЗ/ТЗ, инструкции и чек-листы приёмки без правки кода | Подключаемый пакет `1c-analyst` ([«Режим аналитика 1С»](#режим-аналитика-1с): `analyst-contract`, команды `/analyst-init`…`/export-doc`, навыки `1c-analyst-*`) и [`/analyst-doc`](#передача-доработки-аналитику-analyst-doc) | Удобнее всего в [DSH](https://vibecoding1c.ru/harnesses) с [MCP графа метаданных](https://vibecoding1c.ru/mcp_server) для сверки конфигурации только чтением (или по локальной выгрузке XML/EDT); опционально [Atlassian MCP](#atlassian-mcp--jira-и-confluence-опционально) и `1c-analyst-sppr` при подключённом MCP СППР | [ИИ для аналитиков и РП](https://vibecoding1c.ru/analyst) |
| **Интегратор обменов** | Диагностика КД 2.0, EnterpriseData / КД 3.1, регистрации на узлах, очередей обработки и сверка результата | Подключаемый пакет [`data-exchange`](#пакет-обменов-1с-data-exchange) (`exchange-kd-patterns` и 4 правила по запросу, установка через [`/install-packs`](content/commands/install-packs.md)) и домен [`xdto-manage.md`](content/skills/1c-metadata-manage/docs/xdto-manage.md) в `1c-metadata-manage` | Рекомендуется [DSH](https://vibecoding1c.ru/harnesses) и [MCP 1С](https://vibecoding1c.ru/mcp_server) (граф, код и средства KD20 0.8.0 для КД2). Полная поддержка КД3 в MCP и плагине не заявлена | Практика работы с конфигурацией и агентами — [Продвинутый вайбкодинг](https://vibecoding1c.ru/vibecourse) (отдельного курса по обменам нет) |
| **Работа без VPN** | Разработка на 1С с DeepSeek V4, GLM 5 или Qwen 3.6+ / Qwen4 при недоступности зарубежных моделей | Общий профиль [`model-deepseekglmqwen.md`](content/rules/model-deepseekglmqwen.md) ([«Работа без VPN»](#работа-без-vpn-deepseek-glm-и-qwen)) — сохраняет все обязательные проверки 1С | Лучше всего в [DSH](https://vibecoding1c.ru/harnesses) (DeepSeek по умолчанию, без VPN) с локальными или серверными [MCP 1С](https://vibecoding1c.ru/mcp_server); в других адаптерах нужен совместимый endpoint провайдера | [Продвинутый вайбкодинг](https://vibecoding1c.ru/vibecourse), [Внедрение ИИ в командах](https://vibecoding1c.ru/aiteams); сравнение моделей — [бенчмарк](https://vibecoding1c.ru/bench) |

**Ограничения доступности:** правила `1c-rules` открыты на GitHub и раскладываются во все 20 адаптеров (на Linux и macOS инструменты платформы 1С ограничены, см. [`runtime-selection.md`](content/skills/1c-metadata-manage/docs/runtime-selection.md)). Сборка [DSH](https://vibecoding1c.ru/harnesses), [MCP-серверы 1С](https://vibecoding1c.ru/mcp_server) и курсы на [vibecoding1c.ru](https://vibecoding1c.ru/) — отдельные продукты со своими условиями доступа: сами MCP-серверы не входят в DSH и курсы, а без MCP правила работают через локальный fallback.

### Что дают только правила и что добавляют MCP 1С и DSH (на одном примере)

*Пример из [`movement-diagnostics.md`](content/skills/1c-impact/docs/movement-diagnostics.md) (объекты, код проведения и макеты СКД сверены по выгрузке `1С:ERP. Управление холдингом 3.3.2.106`, общая складская подсистема с УТ 11):* после проведения `Документ.РеализацияТоваровУслуг` на ордерном складе товар уменьшился в «Ведомости по товарам организаций», но ещё числится в «Ведомости по товарам на складах». Разгадка в том, что отчёты читают разные регистры: товар уже списан у организации (`ТоварыОрганизаций`), а со склада (`ТоварыНаСкладах`) его списывает `Документ.РасходныйОрдерНаТовары` только после перевода в статус «Отгружен» — пока ордер в статусе «К отгрузке», складской остаток не уменьшается.

| Уровень | Что меняется на этом примере | Граница уровня |
|---|---|---|
| **Только правила `1c-rules`** (любой из 20 адаптеров) | Агент по локальной выгрузке конфигурации находит условие ордерного списания в коде проведения и разные регистры в макетах СКД двух отчётов. | Фактические движения по регистрам и статус расходного ордера в базе разработчик проверяет сам. |
| **+ [комплект MCP-серверов 1С](https://vibecoding1c.ru/mcp_server)** | Агент в графе метаданных и на копии базы (`1c-data-mcp`, только чтение) сверяет фактические движения по регистрам и статус ордера, чтобы подтвердить причину или отсечь ошибку проведения. | Настройка AI-клиента, адаптера и доступа к модели без VPN остаётся на стороне клиента. |
| **+ [DSH (DeepSeek Harness)](https://vibecoding1c.ru/harnesses)** | Встроенные правила разворачиваются в проект командой `/rules1c deploy` и работают с отдельно приобретёнными MCP-серверами (DeepSeek доступен без VPN). | Комплект MCP-серверов и курсы приобретаются и подключаются отдельно по своим условиям доступа. |

Смежные материалы по теме: [Продвинутый вайбкодинг](https://vibecoding1c.ru/vibecourse), [Внедрение ИИ в командах](https://vibecoding1c.ru/aiteams), [бенчмарк моделей на задачах 1С](https://vibecoding1c.ru/bench).

## Концепт работы: Mode × Quality × Orchestration × UI

Четыре независимых выбора определяют **что делаем, насколько глубоко проверяем, кому поручаем работу и запускаем ли UI-тесты**. Обычные проверки результата входят в рабочий цикл; проверки в интерфейсе управляются отдельно.

### 1. Режим работы — Mode

Режим определяется запросом и риском задачи; его можно задать словами. Он описывает результат работы:

- **Документация** (`docs-fix`) — изменить текст и проверить структуру, ссылки и согласованность.
- **Спецификация** (`spec-authoring`) — подготовить требования, сценарии и план OpenSpec, подтвердить конкретные факты 1С. Реализация начинается отдельным этапом apply.
- **Аналитика** — исследовать вопрос, объяснить поведение, сравнить решения или подготовить рекомендации без изменения исходников. Это сценарий работы по запросу, отдельного значения в triage пока нет.
- **Быстрый фикс** (`quick-fix`) — одна небольшая локальная правка: короткий план → изменение → применимые проверки.
- **Полный цикл** (`full-cycle`) — требования и план → реализация → проверка результата → ревью → сверка Definition of Done.

Агент повышает быстрый фикс до полного цикла при существенном риске: например, затронуты проведение, транзакции, публичные контракты или права. Название режима не отменяет эти условия. Отдельной команды `/mode` сейчас нет; действующий выбор описан в [AGENTS.md](AGENTS.md#triage-quick-fix-vs-docs-fix-vs-spec-authoring-vs-full-cycle).

### 2. Уровень качества — Quality

Уровень задаёт глубину проверки кода через [`/sdlc lite|standard|full`](content/commands/sdlc.md) и `VERIFICATION_DEPTH`:

- **`lite`** — синтаксис для быстрого фикса; синтаксис и анализ кода для полного цикла.
- **`standard` — по умолчанию:** синтаксис и анализ для быстрого фикса; дополнительно MCP-ревью кода для полного цикла.
- **`full`** — вся цепочка статических валидаторов для изменённого BSL.

Это глубина проверок, не `effort` модели и не выбор режима работы. `full` и `full-cycle` — разные настройки. Риск переводит задачу в полный цикл с проверками выбранного уровня. Во всех профилях `FIX_MAX_RETRIES` задаёт число повторов после блокирующей ошибки. Проверки XML, влияния изменений, результата в ИБ и финальное ревью выполняются по своим условиям. При явном запросе ревью на любом уровне выполняется полная цепочка для изменённого BSL — синтаксис, анализ кода и MCP-ревью. Точная матрица — [verification-policy.md](content/rules/verification-policy.md).

`/sdlc status` показывает состояние; `/litemode on|off` — совместимые сокращения для `lite|standard`. Отдельной команды `/quality` сейчас нет. Ни одна из этих команд не меняет UI-политику.

### 3. Уровень оркестрации — Orchestration

- **`standard` — по умолчанию:** головной агент выполняет небольшие задачи сам, а крупные и независимые части делегирует по правилам.
- **`economy`** — головной агент сохраняет решения, спецификации и итоговую проверку, чаще передаёт исполнение субагентам. Самостоятельные правки документации и быстрые фиксы остаются у головного агента.

Управление: [`/economymode on|off|status`](content/commands/economymode.md); `on` задаёт `ORCHESTRATION=economy`, `off` возвращает `standard`. `/economymode models` настраивает ярусы `coding / analysis / light` через `SUBAGENT_MODEL_*`. Заданные модели применяются при делегировании в **обоих** режимах, если клиент поддерживает и фактически применяет этот выбор; сами настройки моделей не включают economy. При наследовании модели головного агента экономия стоимости не гарантирована. Изменение моделей требует обновить установленные определения субагентов, иногда — перезапустить клиент.

Оркестрация не меняет Quality, UI-политику или критерии готовности. Любой уровень качества сочетается с обоими режимами оркестрации.

### 4. UI-тесты — отдельный переключатель

[`/uitests`](content/commands/uitests.md) управляет `UI_TESTING`:

- **`/uitests essential` — по умолчанию:** после доработки и обновления dev/test-базы автоматически проверять в интерфейсе только важные новые и изменённые возможности задачи; остальное — по запросу.
- **`/uitests on`** (или `auto`) — автоматически выполнять все применимые UI-сценарии при готовой разрешённой dev/test-среде и инструментах.
- **`/uitests manual`** — выполнять UI-тесты только по явному запросу.
- **`/uitests off`** — отключить UI-тесты.
- **`/uitests visible` / `hidden`** — окно тест-клиента 1С при проверках через QA MCP (`MCP_QA_CLIENT_VISIBLE`): видимое по умолчанию или на скрытом рабочем столе; при ошибке или просьбе показать клиент перезапускается видимым.
- **`/uitests status`** — показать состояние и источник настройки.

Основной путь UI-проверок — **QA MCP** (подключение `1c-qa`, навык [`1c-qa-testing`](content/skills/1c-qa-testing/SKILL.md)): он управляет формами тонкого клиента через механизм тестирования платформы и читает их структуру, без скриншотов. Запуск тест-клиента, видимое или скрытое окно, скриншоты, agent-desktop и подтверждение данных через `1c-data-mcp` описаны в правиле [`qa-testclient`](content/rules/qa-testclient.md). Веб-клиент через браузер — запасной путь и путь для особенностей самого веб-клиента. `TOOL_QA=off` отключает QA MCP, не отключая UI-проверки вообще.

Переключение само по себе не запускает тесты или deploy. Значение сохраняется в существующем `.dev.env`; без файла действует для сессии. `/test-fix-loop` — отдельный явно запрашиваемый цикл «deploy → тест → исправление → повтор», даже при `auto`.

### Обычные тесты и проверка результата

**Если `1c-data-mcp` доступен и разрешён, модель выполняет целевые проверки, когда считает их необходимыми для подтверждения результата.** Она задаёт входные данные и ожидаемый результат, проверяет запрос, данные или функцию в dev/test ИБ и сравнивает фактическое с ожидаемым. Это проверки внутри рабочего цикла; `/uitests off`, `lite` и economy их не отключают. Обязательные условия [Gate 3a](content/rules/verification-gates.md) сохраняются; дополнительных прогонов «на всякий случай» не требуется.

Такие проверки по умолчанию не меняют данные. Сценарии с записью, проведением или другими побочными эффектами требуют отдельного разрешённого процесса на тестовой базе. Наличие MCP-подключения само по себе не разрешает эти операции.

Для сохраняемых автотестов есть навыки [`1c-business-tests`](content/skills/1c-business-tests/SKILL.md) и [`1c-ui-regression`](content/skills/1c-ui-regression/SKILL.md). **Модель сама решает, полезны ли они в текущей задаче**: создание тестового набора не обязательно после каждой правки. Навыки помогают создать, сопровождать и запускать тесты через проверенный фреймворк проекта; сам фреймворк, браузер или тестовое расширение в пакет не входят. Создание тестов не разрешает автоматически deploy или изменение данных; запуск UI сохраняет политику `/uitests`. Статические валидаторы и ревью дополняют фактические проверки. Если необходимое подтверждение недоступно, критерий остаётся непроверенным.

**Сравнение отчётов BSL LS и приёмка на проверенной версии (в том числе при работе в DSH):**
- **Сравнение отчётов BSL LS до и после правки** ([`1c-validate`](content/skills/1c-validate/SKILL.md), [`1c-syntax-checker-mcp.md`](content/skills/mcp-1c-tools/docs/1c-syntax-checker-mcp.md)): агент отделяет новые замечания от прежних и устранённых; сдвиг номеров строк новым замечанием не считается, а добавленный повтор обнаруживается. Сопоставимы только отчёты без фильтра `lines` и с одинаковым `min_severity`; неполные или несопоставимые отчёты помечаются как `сомнительный результат (Не проверено: причина)`.
- **Приёмка на проверенной версии** ([`1c-business-tests`](content/skills/1c-business-tests/SKILL.md), [`verification-gates.md`](content/rules/verification-gates.md), [`verification-delivery.md`](content/rules/verification-delivery.md)): каждый результат проверки связывается с требованием, исходными данными, периодом и версией проверенных файлов. Непроверенные требования получают статус «Не проверено», а после правки проверка повторяется. Изменения появляются в проекте после обновления правил (`/updaterules` или `install.ps1 update`; в DSH — после обновления встроенного комплекта правил).

**Пример:** быстрый фикс + `standard` + стандартная оркестрация + UI `off` — локальная правка, статические проверки и при необходимости проверка через `1c-data-mcp`. Полный цикл + `full` + economy + UI `auto` — план, делегированная реализация, проверки результата и интерфейса, финальное ревью и DoD.

Подробные схемы по режимам и сочетаниям — [WORKFLOWS.md](WORKFLOWS.md). Новые определения команд появляются в установленных проектах после обновления rules.

> **Если ты ИИ-агент** и тебе нужно установить или обновить правила в проекте, перейди к [`AGENT-INSTALL.md`](AGENT-INSTALL.md) и следуй инструкциям оттуда. Текущий файл — обзор для разработчика.

## Подключить marketplace

Каталог — этот репозиторий. Плагин не копирует `content/rules` в always-on правила хоста: PowerShell-обёртка вызывает `install.ps1`, а при отсутствии PowerShell агент применяет тот же протокол из `AGENT-INSTALL.md`.

**Grok Build (бывший Cursor)** — Dashboard → Plugins → import `https://github.com/comol/ai_rules_1c`, затем плагин `1c-rules`.

**Claude Code** (2.1.337 и новее) — одной командой:

```sh
claude plugin install 1c-rules --marketplace comol/ai_rules_1c
```

Команда сама добавит каталог `1c-rules` и поставит плагин; в выводе — `Successfully added marketplace: 1c-rules` и `Successfully installed plugin: 1c-rules@1c-rules (scope: user)`. Проверка: `claude plugin list` показывает `1c-rules@1c-rules` со статусом `enabled`. В версиях без флага `--marketplace` — две команды: `claude plugin marketplace add comol/ai_rules_1c`, затем `claude plugin install 1c-rules@1c-rules`.

**GitHub Copilot CLI** (1.0.121 и новее) — каталог тот же, Copilot CLI читает `.claude-plugin/marketplace.json`:

```sh
copilot plugin marketplace add comol/ai_rules_1c && copilot plugin install 1c-rules@1c-rules
```

В выводе — `Marketplace "1c-rules" added successfully.` и `Plugin "1c-rules" installed successfully. Installed 2 skills.` Проверка: `copilot plugin list` показывает `1c-rules@1c-rules (v1.0.0)`. Затем в папке 1С-проекта попросите Copilot поставить правила 1С: навык `install` плагина запустит `install.ps1` с `-Tools copilot`. Copilot CLI читает `.github/copilot-instructions.md`, `.github/agents/` и `.github/skills/`.

Закреплённая версия из ZIP с проверкой SHA-256 (свой каталог, например корпоративный): в `.github/plugin/marketplace.json` укажите источник `archive`.

```json
{ "name": "1c-rules", "source": { "source": "archive", "url": "https://<ваш-сервер>/1c-rules-plugin.zip", "sha256": "<64 hex-символа>" } }
```

Хэш архива — `Get-FileHash 1c-rules-plugin.zip -Algorithm SHA256` (или `sha256sum`). Если архив изменился, установка отменяется: `Failed to fetch archive plugin: SHA-256 mismatch (expected …, got …)`. Файлы плагина (содержимое `plugins/1c-rules`) должны лежать в корне архива: поле `path` не применяется, и ZIP всего репозитория с GitHub ставится как пустой плагин. У git-источника `"source": "url"` поле `sha256` не проверяется — для него закрепляйте коммит полем `sha`.

**Codex**

```sh
codex plugin marketplace add comol/ai_rules_1c --ref main
codex plugin add 1c-rules@1c-rules
```

В приложении Codex: Plugins → Add More → `https://github.com/comol/ai_rules_1c.git`.

После подключения попросите Codex установить `1c-rules` в открытый 1С-проект (навык `install`). Общий `SessionStart` hook предназначен для Claude Code, в Codex его нет, поэтому добавление плагина само по себе файлы проекта не меняет. Зато для Codex 0.175+ плагин объявляет [защитные хуки 1С](#защитные-хуки-1с) в `hooks/codex-hooks.json`; Codex попросит доверить их в `/hooks`.

В Codex обновление разделено на две разные операции:
- **обновить правила внутри проекта** — навык `update` (или попросите Codex обновить правила / запустите `install.ps1 update`);
- **получить исправления самого плагина и его хуков из Git-каталога** (когда каталог подключён через `codex plugin marketplace add comol/ai_rules_1c --ref main`, не из локальной папки) — выполните в терминале:

```sh
codex plugin marketplace upgrade 1c-rules
```

**OpenCode**

Для **OpenCode 2** (проверено на OpenCode CLI 2.5.1):

```sh
opencode plugin add "github:comol/ai_rules_1c#main::path:plugins/1c-rules"
```

Для прежних версий OpenCode с подкомандой `plugin marketplace`:

```sh
opencode plugin marketplace add comol/ai_rules_1c
opencode plugin marketplace install 1c-rules
```

Если ни одной из этих команд нет, подключите локальный клон в `opencode.json`: `{ "plugin": ["<clone>/plugins/1c-rules"] }`. Для работы с 1С правила лучше всего использовать в [DSH (DeepSeek Harness)](https://vibecoding1c.ru/harnesses).

**Kilo CLI** — тот же каталог, что у Claude Code / OpenCode. В **Kilo Code (VS Code)** своего `marketplace add` нет: Kilo CLI или `install.ps1 init -Tools kilocode` из корня проекта.

В Cursor, Claude Code и OpenCode после подключения на 1С-проекте плагин запускает `ensure`, если доступен PowerShell. В Codex установка выполняется по запросу через навык `install`. Обновление — через навык `update` или `install.ps1 update`.

`1c-rules` — это переносимый набор правил, ролей субагентов, on-demand инструкций и интеграций для разработки в `1С:Предприятие 8` (BSL) с помощью ИИ-агентов. Содержимое раскладывается в проект единым установщиком и адаптируется под формат каждого инструмента.

## Под какие ИИ-агенты адаптированы правила

**Основная целевая среда для этого набора правил — [DSH (DeepSeek Harness)](https://vibecoding1c.ru/harnesses)**, специализированная сборка для 1С (`/installdsh`). Для переносимости в другие IDE и CLI-агенты правила и команды собираются под конкретный инструмент адаптерами из `adapters/*.yaml`. Поддерживаются **20 адаптеров**: <!-- claim:adapter-list -->

- **DeepSeek Harness** (`dsh`) читает `AGENTS.md` из корня проекта и навыки из `.dsh/skills/`. Правила, роли и сценарии находятся в `.dsh/rules-1c/`, `.dsh/agents-1c/` и `.dsh/commands-1c/`. В сборке для 1С их разворачивает команда `/rules1c deploy`.
- **Grok Build, бывший Cursor** (`cursor`; `.cursor/rules/`, `.cursor/agents/`, `.cursor/commands/`, `.cursor/skills/`; после переименования 30.11.2026 приложение читает `.cursor/` как раньше. CLI `grok` запускает хуки из `.cursor/hooks.json`, только если в разделе `[features]` его `config.toml` включён `cursor_hook_entries`)
- **Claude Code** (`claude-code`; `.claude/rules-1c/`, `.claude/agents/`, `.claude/commands/`). С версии 2.1.340 режим accept edits спрашивает подтверждение перед каждым `mv`. Запуск без человека в этом режиме (`claude -p`, фоновая или плановая задача) остановится на первом переносе файла, например когда `/opsx:archive` переносит папку изменения OpenSpec в архив. Для таких запусков добавьте правило `"Bash(mv *)"` в `permissions.allow` файла `.claude/settings.local.json` проекта. В интерактивной сессии достаточно подтвердить перенос.
- **OpenAI Codex** (`codex`; `.codex/rules/`, `.codex/agents/`, `.codex/config.toml`; навыки и команды — навыками в `.agents/skills/`, команда вызывается как `$checkmcp`; `update` убирает прежние `~/.codex/prompts/` и `.codex/skills/`, кроме изменённых вами; рядом с Kimi Code, Pi и Command Code, которые тоже читают `.agents/skills/`, навыки и команды ставятся туда один раз для всех)
- **OpenCode** (`opencode`; `.opencode/command/`)
- **Kilo Code** (`kilocode`; `.kilo/rules-1c/` for on-demand rules referenced by `AGENTS.md`, `.kilo/commands/`, `.kilo/agents/`, `.kilo/skills/`)
- **Kimi Code CLI** (`kimi`; `.kimi-code/rules-1c/`, `.kimi-code/agents/`, `.kimi-code/skills/`, `.kimi-code/mcp.json`; slash-команды доступны через Skills/Plugins Kimi)
- **Qwen Code** (`qwen`; `.qwen/rules-1c/`, `.qwen/agents/`, `.qwen/commands/`, `.qwen/skills/`; MCP в `.qwen/settings.json` под `mcpServers` с `httpUrl`; entry stub `QWEN.md` → `AGENTS.md`)
- **Command Code** (`command-code`; `.commandcode/rules-1c/`, `.commandcode/agents/`, `.commandcode/commands/`, `.commandcode/skills/`; MCP в корневом `.mcp.json`, общий с Claude Code)
- **Cline** (`cline`; `.cline/rules-1c/`, `.cline/agents/`, `.cline/skills/`; MCP только глобальный — установщик проектный MCP не пишет; **не** кладёт on-demand правила в `.clinerules/`, чтобы не раздувать контекст)
- **ZCode** (`zcode`; `.zcode/rules-1c/`, `.zcode/agents/`, `.zcode/commands/`, `.zcode/skills/`; MCP — `.zcode/config.json`, ключ `mcp.servers`; проверено по исходникам ZCode v3.14.3)
- **MiMo Code** (`mimocode`; `.mimocode/rules-1c/`, `.mimocode/agents/`, `.mimocode/commands/`, `.mimocode/skills/`; MCP — корневой `mimocode.json`, ключ `mcp`)
- **Pi** (`pi`; `.pi/rules-1c/`, `.pi/prompts/` для команд, `.pi/skills/`; без субагентов и без MCP — у Pi нет встроенного MCP)
- **GitHub Copilot** (`copilot`; `.github/rules-1c/`, `.github/agents/*.agent.md`, `.github/prompts/*.prompt.md`, `.github/skills/`, entry stub `.github/copilot-instructions.md`, MCP в `.vscode/mcp.json` под `servers`)
- **Windsurf** (`windsurf`; `.windsurf/rules-1c/`, `.windsurf/workflows/`, `.windsurf/skills/`; MCP глобальный; команды длиннее лимита workflow в 12 000 символов ставятся короткой обёрткой, полный текст — в `.windsurf/commands-1c/`)
- **Roo Code** (`roocode`; `.roo/rules-1c/`, `.roo/commands/`, `.roo/skills/`, MCP в `.roo/mcp.json` под `mcpServers`)
- **Gemini CLI** (`gemini`; `.gemini/rules-1c/`, `.gemini/skills/`, entry stub `GEMINI.md`, MCP в `.gemini/settings.json` под `mcpServers` с `httpUrl`)
- **Kiro** (`kiro`; `.kiro/rules-1c/`, `.kiro/skills/`, MCP в `.kiro/settings/mcp.json` под `mcpServers`)
- **Yandex Code Assistant** (`yandex`; `.codeassistant/rules-1c/`, `.codeassistant/skills/`)
- **Прочее (`other`, универсальный fallback)** (`.ai-agent/rules/`, `.ai-agent/agents/`, `.ai-agent/commands/`, `.ai-agent/skills/`, `.ai-agent/mcp.json`) — для любого ИИ-клиента, которого нет в списке выше (Aider, Continue, Cody и т.п.). Ничего не автодетектится — выбирается вручную при установке. На диск пишутся максимально портабельные правила: `AGENTS.md` в корне (де-факто стандарт для современных агентов), а on-demand-правила и описания субагентов — по нейтральным путям под `.ai-agent/` с минимальной frontmatter (`description` + `alwaysApply`).

**Подключаемые доменные пакеты (`content/packs/`):** опциональные наборы для узких задач (`zup-hr` — ЗУП 3.1, `data-exchange` — [обмены 1С: КД 2.0/3.1, EnterpriseData, очереди и сверка](#пакет-обменов-1с-data-exchange), `1c-compatible` — аудит «1С:Совместимо» и словарь терминов, `meeting-to-tasks` — разбор встреч в задачи и OpenSpec, `1c-analyst` — [режим аналитика 1С](#режим-аналитика-1с)). По умолчанию не ставятся; выбираются при установке (`install.ps1 init -Packs zup-hr,data-exchange`) или позже отдельной командой [`/install-packs`](content/commands/install-packs.md) (`install.ps1 packs list|add|remove`).

Один и тот же исходный набор правил из `content/` раскладывается во все активные инструменты одновременно, поэтому `AGENTS.md`, on-demand правила и описания субагентов остаются согласованными независимо от того, в каком клиенте вы работаете.

Например, установка для пяти клиентов (из каталога целевого проекта):

```powershell
& C:\path\to\ai_rules_1c\install.ps1 init -Tools zcode,mimocode,cline,command-code,kimi -NonInteractive
```

Адаптер `kimi` рассчитан на новый [Kimi Code](https://moonshotai.github.io/kimi-code/en/), использующий `.kimi-code/`. Его формат субагентов игнорирует `model`, поэтому модели по ярусам для него не назначаются. В [Command Code](https://commandcode.ai/docs/agents) адаптер явно задаёт `tools: "*"` и ограничения для ролей только на чтение: отсутствие `tools` означает отсутствие инструментов. Для ZCode и MiMo Code установщик сохраняет прочие настройки и сторонние MCP-серверы, включая совпавшие имена; при удалении убирает только свои серверы. `mimocode.jsonc`, если он есть, продолжает переопределять `mimocode.json` по правилам клиента.

### Работа без VPN: DeepSeek, GLM и Qwen

Если Claude и GPT недоступны (нужен VPN или зарубежная оплата), правила работают с DeepSeek V4, GLM 5 и Qwen 3.6+ / Qwen4. Для этих моделей есть общий профиль [`model-deepseekglmqwen.md`](content/rules/model-deepseekglmqwen.md). С ним модель сначала получает подтверждение из MCP (справка платформы, метаданные, шаблоны) и только потом пишет код, не выдаёт проверку без вызова валидатора, держит контекст компактным и отвечает по-русски. Обязательные проверки профиль не ослабляет.

Как включить:

1. **Лучше всего — в [DSH (DeepSeek Harness)](https://vibecoding1c.ru/harnesses).** DeepSeek в нём модель по умолчанию. Купленную сборку скачивает команда [`/installdsh`](content/commands/installdsh.md), правила в проект разворачивает `/rules1c deploy` в самой сборке.
2. В другом клиенте (OpenCode, Kilo Code, Qwen Code, Cline, Claude Code через совместимый endpoint провайдера) подключите модель и поставьте правила установщиком: `install.ps1 init -Tools opencode` и т. п.
3. Агент применяет профиль сам, если знает свою модель. Задать явно: `/rulesmodel deepseek` (или `glm`, `qwen`, `дипсик`, `квен` — команда нормализует название), пункт `[6] DeepSeek / GLM / Qwen` в установщике или строка `AGENT_MODEL=deepseekglmqwen` в `.dev.env`.
4. Режим рассуждений и температура задаются в клиенте. Рекомендации по каждой модели — раздел 6 профиля.

## Защитные хуки 1С

Хук — команда, которую агент сам запускает до и после своих действий. В `1c-rules` эту работу делает один скрипт `agent-guard` (нужен Node.js 18+):

- перед командой он останавливает опасные для 1С действия (список ниже), если эта защита включена настройкой, а при правке объекта на поддержке поставщика предупреждает (`SUPPORT_GUARD` в `.dev.env`: `warn` по умолчанию, `deny` или `off`);
- после правки `.bsl` и `.xml` запоминает изменённые файлы;
- когда агент собирается закончить, требует успешную проверку синтаксиса или XML для текущего содержимого этих файлов. Продолжить работу он попросит не больше `FIX_MAX_RETRIES` раз (по умолчанию 3), после этого агент сообщает, что файлы не проверены.

В Claude Code проверка перед «готово» учитывает и `.bsl`/`.xml`, которые команда дописала уже после ухода в фон. Пока такая фоновая команда (сервер, `tail -f`) работает, ручная правка `.bsl` или `.xml` между запросами тоже потребует проверки; если после пустого ответа команды нажать `Esc`, а она продолжит писать, записи до следующего завершения хода не учитываются. Остальные агенты, настройки и установка хуков не изменились.

Лучше всего правила работают в [DSH](https://vibecoding1c.ru/harnesses): у сборки свой `agent-guard`, и он берёт тот же реестр опасных команд. В других агентах хуки подключаются так:

| Агент | Что защищают хуки | Где включаются |
|---|---|---|
| DSH | свой `agent-guard` сборки, общий реестр опасных команд | в сборке |
| Claude Code | проверка перед «готово»; опасные команды — если защита включена | плагин `1c-rules` (`hooks/hooks.json`) или `install.ps1 -InstallHooks` → `.claude/settings.json` |
| Codex 0.175+ | то же | плагин (`hooks/codex-hooks.json`) или `-InstallHooks` → `.codex/hooks.json`; новые хуки нужно доверить в `/hooks` |
| Grok Build, бывший Cursor | то же | плагин (`hooks/cursor-hooks.json`) или `-InstallHooks` → `.cursor/hooks.json`; CLI `grok` запускает их только с `cursor_hook_entries` в разделе `[features]` своего `config.toml` |
| Gemini CLI | то же | `-InstallHooks` → `.gemini/settings.json`; работают в доверенной папке проекта |
| Qwen Code | то же | `-InstallHooks` → `.qwen/settings.json`; работают после одобрения хуков или доверия к папке проекта |
| GitHub Copilot CLI | то же | `-InstallHooks` → `.github/hooks/ai-rules-1c.json` |
| OpenCode, Kilo Code | только опасные команды, если защита включена: события остановки нет, поэтому проверки перед «готово» нет | плагин `1c-rules` (`tool.execute.before` в `plugin.mjs`) |
| Kimi Code CLI | не подключено: хуки задаются только в пользовательском `~/.kimi-code/config.toml` | — |
| Kiro, Cline, Windsurf (Devin Desktop) | не подключено: механизм хуков есть, но формат или работа в Windows не подтверждены | — |
| Roo Code, Command Code, ZCode, MiMo Code, Pi, Yandex Code Assistant | нет: механизма хуков нет или он не подтверждён | — |

Установщик ставит хуки только с явного согласия: флаг `-InstallHooks`, `-DangerousCommandsHook` или `-DiffCheckHook` либо ответ «да» на его вопрос. Запуск с `-NonInteractive` без этих флагов хуки не ставит. Пример:

```powershell
& C:\path\to\ai_rules_1c\install.ps1 init -Tools claude-code,gemini,copilot -InstallHooks
```

**Подсказки после правки BSL (`DIFF_CHECK_HOOK`) по умолчанию выключены.** При включении (`-DiffCheckHook` в `install.ps1` или `DIFF_CHECK_HOOK=on` в `.dev.env` при установленных хуках) хук даёт необязательные подсказки о тире, вложенных вызовах и именах после правки BSL.

**Защита от опасных команд по умолчанию выключена.** Без неё хуки только проверяют BSL/XML перед «готово» и предупреждают об объектах на поддержке. Включить защиту можно двумя способами:

- флаг установщика `-DangerousCommandsHook`: он записывает `DANGEROUS_COMMANDS_HOOK=on` в `.dev.env` и ставит хуки, как `-InstallHooks`;
- строка `DANGEROUS_COMMANDS_HOOK=on` в `.dev.env`, добавленная вручную. Так защита включается и в хуках плагина.

Защиту включает только значение `on`: если значение пустое, другое или ключа нет, защита выключена. Обновление правил её не включает: у тех, кто ставил хуки раньше, после обновления защита выключится, пока её не включат этой настройкой.

```powershell
& C:\path\to\ai_rules_1c\install.ps1 update -DangerousCommandsHook
```

Хуки плагина действуют только в проекте с установленными правилами, то есть там, где есть `.ai-rules.json`. Если установщик уже подключил хуки проекта для того же агента, хуки плагина молчат, и проверка не срабатывает дважды. Проверить состояние записанных в манифесте хуков относительно файлов настроек инструментов (например, `.claude/settings.json` для Claude Code) можно командой `install.ps1 doctor` — раздел **«Agent hooks»** показывает `OK — N recorded handler(s) registered.`, `SKIP — no hooks recorded in the manifest.` или предупреждения (обработчика нет, команда изменена, запись повторяется, файла нет, JSON битый; `timeout` и `matcher` не сверяются, чужие хуки не упоминаются, файлы не правятся). Вернуть записанные хуки можно командой `install.ps1 update` (изменённая вручную запись останется рядом).

**Опасные команды** (полный список с причинами — [`plugins/1c-rules/hooks/dangerous-commands.json`](plugins/1c-rules/hooks/dangerous-commands.json)).

Когда защита включена, запрещены:

- удаление или перезапись файлов `.1CD`, `.cf`, `.cfe`, `.cfu`, `.dt`, в том числе перенаправлением вывода и копированием поверх;
- `/RestoreIB`, `/EraseData`, `ibcmd infobase restore|clear|drop`, удаление базы из кластера через `rac infobase drop`;
- отвязка от хранилища (`/ConfigurationRepositoryUnbindCfg`), принудительное снятие захватов (`/ConfigurationRepositoryUnLock -force`), снятие с поддержки (`/ManageCfgSupport -disableSupport`);
- рекурсивное и массовое удаление: `rm -rf`, `Remove-Item -Recurse`, `del /s`, `rmdir /s`, удаление по маске (`*`, `*.bsl`, `*.xml`) — так легко стереть выгрузку конфигурации;
- остановка процессов 1С по имени (`1cv8`, `rphost`, `rmngr`, `ragent`, `ras`, `ibsrv`): она завершает чужие сеансы, останавливать можно только процесс с известным PID, запущенный той же командой;
- `git reset --hard`, `git push --force`, `git clean -f`, `git checkout .` и `git restore .`.

Там же требуют подтверждения, если база не тестовая: прямой запуск `1cv8` в режиме `DESIGNER` или `ENTERPRISE`, `ibcmd infobase` и `ibcmd session`, изменение базы и завершение сеансов через `rac`. Обычный путь для таких операций — команды правил и `db-ops`/`web-ops`. С `INFOBASE_ROLE=test` в `.dev.env` подтверждение не нужно, с `INFOBASE_ROLE=prod` эти команды запрещены. Спросить пользователя из хука умеют только Claude Code и Grok Build. Остальные агенты такую команду запрещают и объясняют причину; проверенную команду пользователь может выполнить сам.

## Как попросить агента поставить правила

Установка спроектирована как протокол, который выполняет сам ИИ-агент. Откройте проект в любимом ИИ-агенте (DSH / Cursor / Claude Code / Codex / OpenCode / Kilo Code / Kimi / Qwen / Command Code / Cline / Pi) и отправьте сообщение:

> Установи правила из `https://github.com/comol/ai_rules_1c` по `AGENT-INSTALL.md`.

Всё. Остальное — клонирование репозитория, определение активных инструментов, миграция существующих `AGENTS.md` / `CLAUDE.md`, запросы перед разрушительными действиями — описано в [`AGENT-INSTALL.md`](AGENT-INSTALL.md), который агент прочитает сам.

Через marketplace — команды в начале файла, раздел *Подключить marketplace*.

Если при первой установке в `.dev.env` уже указана информационная база, а исходников 1С в проекте ещё нет, установщик предложит выгрузить их. Можно выбрать «Пропустить»: правила останутся установленными, а выгрузку позже можно запустить командой `/loadfrom1cbase full`. В режиме PowerShell без диалога выгрузка автоматически пропускается; при установке через агента он предложит выбор в чате.

Если при первой установке выбран другой клиент и сборка DSH не обнаружена, агент один раз напомнит о DSH (DeepSeek Harness). Это специализированная сборка для 1С, в которой правила работают лучше всего: [vibecoding1c.ru/harnesses](https://vibecoding1c.ru/harnesses). Если сборка уже куплена, скажите об этом агенту или выполните [`/installdsh`](content/commands/installdsh.md). Команда войдёт в личный кабинет, найдёт архив для вашей системы, скачает и распакует его. Сборка portable: устанавливать её и получать права администратора не нужно. Если вход в кабинет уже сохранён командой `/installmcp`, DSH можно поставить сразу. Ссылок на скачивание в правилах нет, команда каждый раз берёт их в кабинете. Путь к распакованной сборке запоминается в переменной `DSH_1C_HOME`, и после этого напоминание не показывается.

Для регулярного обновления файлов, которые индексирует MCP, выполните [`/installfilesupdatescript`](content/commands/installfilesupdatescript.md). Команда создаёт скрипт выгрузки из базы, указанной в `.dev.env`, и устанавливает его в планировщик Windows: по умолчанию каждые 30 минут, пока текущий пользователь вошёл в систему. Например, `/installfilesupdatescript 60` задаёт часовой интервал. Каталог выгрузки определяется по подключённому источнику MCP и должен быть отделён от редактируемых исходников; журнал и скрипт хранятся в `.1c-files-update/`. Поддерживается Designer XML для основной конфигурации или `EXTENSION_NAME`; legacy-отчёт метаданных и дерево EDT требуют отдельной настройки источника MCP.

### Fallback: PowerShell-установщик

Если агент не справляется (ограниченная среда, нет FS-доступа, нужен детерминированный CI-запуск) — тот же протокол реализован как PowerShell-скрипт `install.ps1`:

```powershell
git clone https://github.com/comol/ai_rules_1c.git $env:TEMP\1c-rules
& $env:TEMP\1c-rules\install.ps1 init -Source $env:TEMP\1c-rules
```

Для DeepSeek Harness введите `dsh` в списке инструментов или передайте `-Tools dsh` при запуске `init`. Если в проекте уже есть каталог `.dsh/`, установщик распознает его автоматически.

На Linux и macOS тот же скрипт работает под PowerShell 7:

```bash
git clone https://github.com/comol/ai_rules_1c.git /tmp/1c-rules
pwsh -NoProfile -File /tmp/1c-rules/install.ps1 init -Source /tmp/1c-rules -ProjectRoot /path/to/1c-project -Tools cursor,codex -NonInteractive
```

Это относится к раскладке правил. Инструменты платформы 1С на Linux ограничены — см. `content/skills/1c-metadata-manage/docs/runtime-selection.md`.

Существующий MCP-конфиг проекта установщик не заменяет: в JSON добавляет только недостающие подключения, ваши серверы, адреса, заголовки и настройки остаются; `.codex/config.toml`, созданный не установщиком, и нечитаемый JSON не трогает вовсе.

Имя локальной папки произвольное: в примерах используется `1c-rules`, но установленный или рабочий каталог может называться иначе.

Параметр `-Source` также принимает URL напрямую — в этом случае установщик сам делает shallow-clone в кэш под `$env:TEMP` (ключ кэша — хэш URL) и переиспользует его при повторных запусках; требует `git` в `PATH`:

```powershell
.\install.ps1 init -Source https://github.com/comol/ai_rules_1c
```

Команды: `init` / `update` / `add <tool>` / `remove [<tool>]` / `doctor` (включая раздел «Agent hooks» для сверки записанных хуков) / `eject`. Команды `init`, `add` и `update` больше не печатают служебную таблицу `Checked / Ok / Skipped / Violations`. Для платформы 1С 8.5.4+ скрипты `db-dump-xml`, `db-load-xml` и `db-load-git` не передают удалённый ключ `-Format` и отклоняют `-Format Plain` до запуска (сводная таблица пакетных команд Конфигуратора и `ibcmd` по версиям — в `content/rules/platform-versions.md`).

При первом `init` установщик предлагает задать запасной профиль правил (`AGENT_MODEL`) — он применяется, только если агент не может определить свою модель сам. GPT-6.3 Astra — пункт `[9]` меню или `-AgentModel gpt63`, GPT-6, 6.1 и 6.2 — пункт `[5]` (`gpt6`). Установщик распознаёт суффикс даты снимка как через дефисы (`YYYY-MM-DD`), так и через точки (`YYYY.MM.DD`), например `-AgentModel gpt-6.3-astra-2026.12.12` запишет `AGENT_MODEL=gpt63` в новый `.dev.env` (действующие настройки не перезаписываются). С `-NonInteractive` без `-AgentModel` значение остаётся пустым. `update` сохраняет существующий `.dev.env`.

### Совместимость с мультипроектной установкой MCP (INSTALL.md, режим 3)

Если MCP-серверы уже установлены дистрибутивом MCP по его `INSTALL.md` в мультипроектном режиме (каталог `GLOBAL_ROOT`, `projects.registry.json`, динамические порты по проектам), установщик правил это **автоматически обнаруживает** (переменная окружения `BASESAI_MCP_GLOBAL_ROOT` либо `MCP_GLOBAL_ROOT` в `.dev.env` + файл `install.manifest.json`) и **не трогает** `mcp.json` — ни проектный, ни глобальный. Вместо этого он записывает в `USER-RULES.md` секцию `mcp:install_forme` с фактическими серверами, url и портами из артефактов установки. Правильный порядок: **сначала MCP по `INSTALL.md`, затем правила** — повторные `init` / `update` правил рабочую MCP-схему не ломают. Принудительное поведение — флаг `-McpMode auto|managed|external` (по умолчанию `auto`). Подробности — в `AGENT-INSTALL.md → External MCP installation`.

## Варианты SDLC-цикла

Четыре настройки и команды описаны в начале README. Наглядные схемы режимов, сочетания Quality с economymode и границы ответственности — [WORKFLOWS.md](WORKFLOWS.md). Канонические условия выбора режима и проверок — [AGENTS.md](AGENTS.md#triage-quick-fix-vs-docs-fix-vs-spec-authoring-vs-full-cycle) и [verification-policy.md](content/rules/verification-policy.md).

## Что внутри

- **Корневой свод правил** — `AGENTS.md`: исходный always-on контекст для ИИ-агента: принципы и процедура разработки с триажем задач, жёсткий гейт загрузки `mcp-policy.md` с пронумерованным индексом MCP-обязательств, гейты метаданных / ИБ / хранилища, маршрутизация on-demand правил. Подробности живут в on-demand правилах: файл входит в каждый запрос и в старт каждого субагента, поэтому его размер ограничен валидатором. В этом репозитории он хранится в корне для удобного просмотра и поддерживается как читаемый документ без обязательных плейсхолдеров путей.
- **Пользовательские правила** — `USER-RULES.md`: пустой по умолчанию файл для команды/проекта. Установщик его не перезаписывает.
- **Память проекта** — `memory.md`: строгий долговременный слой для глобальных критичных правил проекта. Для остальных заметок запись идёт в подключённый Cognee, при его отсутствии — в OpenViking, затем в память templates MCP. Поиск охватывает все подключённые инструменты памяти, включая templates MCP. Маршрутизация и обработка сбоев описаны в `content/rules/project-memory.md`; `memory.md` — не общий блокнот.
- **Самоулучшаемые правила** — `LLM-RULES.md`: слой правил поведения агента, накопленных из наблюдаемого «трения» (корректировки пользователя, избыточные шаги, конфликтующие правила). Пишется **только** командой `/evolve` с поштучным одобрением пользователя; агент в обычных задачах лишь фиксирует сигналы (`remember` с префиксом `rule-friction:`) и рекомендует запустить `/evolve`. Приоритет при конфликте: выше `AGENTS.md` и on-demand правил, ниже `USER-RULES.md` и `memory.md`. Установщик не перезаписывает.
- **Адаптация под модель** — агент выбирает один профиль по своей модели. Если определить модель нельзя, он берёт `AGENT_MODEL` из `.dev.env`. Для известной модели без профиля действуют базовые правила. Сменить запасной профиль — `/rulesmodel <модель>` (название можно писать как угодно, команда нормализует; `auto` — определить текущую модель). `/rulesmodel status` показывает сохранённое значение и фактический профиль, `/rulesmodel off` выключает профили для всего проекта, `/rulesmodel reset` очищает настройку. Проверки 1С, модель клиента, окно контекста и тариф не меняются.
- **Параметры проекта** — `.dev.env` (шаблон — [`.dev.env.example`](.dev.env.example), канонические правила — [`dev-standards-env.md`](content/rules/dev-standards-env.md), [`dev-standards-env-process.md`](content/rules/dev-standards-env-process.md) и [`tool-policy.md`](content/rules/tool-policy.md)): единый источник правды для правил, команд и субагентов. Ключи сгруппированы в 6 разделов:
  1. **Генерация кода** — `PREFIX`, `COMPANY`, `DEVELOPER`, `PLATFORM_VERSION`, `COMMENT_OPEN` / `COMMENT_CLOSE`, `NEW_OBJECTS_IN`.
  2. **ИБ, развёртывание, EDT, хранилище и UI** — `PLATFORM_PATH`, `INFOBASE_KIND`, `INFOBASE_PATH`, `INFOBASE_ROLE` (`dev|test|prod`), `IB_USER`/`IB_PASSWORD`, `EXTENSION_NAME` / `EXTENSION_NAMES`, `EXPORT_PATH`, `EXTENSIONS_PATH`, `DT_SNAPSHOT_PATH`, `RELEASE_PATH`, `LOG_PATH`, `RESULT_PATH`, `INFOBASE_PUBLISH_URL`, `UI_TESTING` (`essential` по умолчанию / `auto` / `manual` / `off`), `MCP_QA_CLIENT_VISIBLE` (видимое по умолчанию), `USE_EDT` (спрашивается только при создании `.dev.env`), `IBCMD_CONFIG`, `PLATFORM_ARGS`/`IBCMD_ARGS`, `SUPPORT_GUARD` (`deny` по умолчанию), `SUPPORT_GUARD_HOOK`, `DANGEROUS_COMMANDS_HOOK`, `DIFF_CHECK_HOOK` (`off` по умолчанию — подсказки после правки BSL о тире, вложенных вызовах и именах при установленных хуках), `NEW_OBJECT_POSITION` (`end` по умолчанию), `V8_XSD_PATH`, `REPOSITORY_*`.
  3. **Модели и оркестрация** — `AGENT_MODEL` (fallback, если агент не знает свою модель; `off` выключает профили; переключает `/rulesmodel`), `SUBAGENT_MODEL_CODING` / `_ANALYSIS` / `_LIGHT` (профиль по бенчу <https://vibecoding1c.ru/bench>; без явного `SUBAGENT_MODEL_ANALYSIS` ревьюеры `1c-code-reviewer`/`1c-arch-reviewer` отключены), `ORCHESTRATION` (`standard` по умолчанию / `economy`, `/economymode`).
  4. **Процесс разработки** — `CODE_OWNER` (`user` по умолчанию / `agent`, спрашивается при установке и обновлении, если ключа нет), `QUICKFIX_MAX_LINES` (40), `FIX_MAX_RETRIES=3` (число повторов после исправления ошибки, от 1 до 10), `DEBUG_FAST_PATH` (`standard`), `VERIFICATION_DEPTH` (`standard` по умолчанию / `lite` / `full`, `/sdlc`), `CAVEMAN` (`auto` по умолчанию / `on` / `off`, `/caveman`), `METADATA_PREVIEW` (`auto` по умолчанию — только пересборка с `-Force` / `on` / `off`, `/previewmode`).
  5. **Канал поддержки** — `SUPPORT_KEY`, `SUPPORT_EMAIL`, `SUPPORT_API_URL` (дописываются пустыми, не спрашиваются на установке; используются в `/support` и `/supportstatus`). Пустой `SUPPORT_API_URL` означает сервис поддержки на французском сервере: `http://fr.1cvibecoding.ru:18082`. Оставляйте поле пустым, если в проекте нет DSH или его сборка точно от 25.12.2026 или новее. DSH читает эту же настройку, и в более старых сборках пустое поле ведёт на отключённый сервер. Если сборка старая или неизвестна и обращения из DSH не отправляются, укажите HTTPS-вход `https://tickets.fr.1cvibecoding.ru:9444`: его принимает любая сборка DSH. `http://fr.1cvibecoding.ru:18082` в поле не вписывайте, DSH его пока отклоняет. Заданный адрес используется как есть.
  6. **Политика инструментов** — `TOOL_*` (`auto` по умолчанию / `off` / `required` для каждого MCP/CLI-провайдера).
  Установщик создаёт `.dev.env` на `init`, автодетектирует `PLATFORM_VERSION`, `PLATFORM_PATH` и `PREFIX`, в `-NonInteractive` записывает значения по умолчанию: `USE_EDT` по дереву проекта (`true`, если есть проект EDT и нет выгрузки Конфигуратора, иначе `false`), `CODE_OWNER=user`.
- **Проверка избыточной сложности** — [`/ponytail-review`](content/commands/ponytail-review.md): адаптированная команда Ponytail, которая предлагает обоснованные упрощения без изменения файлов. Без аргументов проверяет текущий Git diff; `/ponytail-review <путь>` — выбранный файл или каталог. Сохраняет проектные правила поиска и проверок, дополняет обычное ревью корректности.
- **Передача доработки аналитику** — [`/analyst-doc`](content/commands/analyst-doc.md): готовит функциональную передачу на приёмку по завершённому изменению (бизнес-задача, затронутые экраны со ссылкой на макет, таблица шагов приёмки с пустой колонкой «Отметка», ограничения и данные для диагностики расхождений). В DSH команда ставится в `.dsh/commands-1c/analyst-doc.md`. Подробнее — в разделе [«Проектирование форм, ревью и передача аналитику»](#проектирование-форм-ревью-и-передача-аналитику).
- **Установщик** — `install.ps1`: PowerShell-инсталлятор (команды `init` / `update` / `add` / `remove` / `doctor` / `eject`).
- **Спецификация установщика** — `AGENT-INSTALL.md`: что пишется/обновляется на диске, как происходит миграция и что принадлежит установщику.

## Структура репозитория

```
.
├── AGENTS.md                # шаблон основного свода правил (always-on контекст после установки)
├── AGENT-INSTALL.md         # инструкция установки для ИИ-агентов
├── USER-RULES.md            # пользовательские правила (не трогается установщиком)
├── memory.md                # память проекта
├── LLM-RULES.md             # самоулучшаемые правила агента (пишет только /evolve, с одобрения пользователя)
├── install.ps1              # PowerShell-установщик
├── .cursor-plugin/          # git-каталог Cursor (marketplace.json)
├── .claude-plugin/          # git-каталог Claude Code / OpenCode / Kilo CLI
├── .agents/plugins/         # git-каталог Codex (читает и OpenCode)
├── plugins/1c-rules/        # тонкий marketplace-плагин: skills/hooks + вызов install.ps1
├── .dev.env.example         # шаблон параметров проекта
├── adapters/                # адаптеры под инструменты (dsh, cursor, claude-code, codex, opencode, kilocode, kimi, qwen, command-code, cline, zcode, mimocode, pi, other)
├── content/
│   ├── rules/               # on-demand правила, подключаемые по задаче
│   ├── agents/              # описания 14 специализированных субагентов
│   ├── commands/            # слэш-команды (analyst-doc, doctor, deploy-and-test, initproject, restore-testbase, test-fix-loop, build-release, economymode, sdlc, litemode, uitests, previewmode, caveman, rulesmodel, evolve, ponytail-review, resume, getconfigfiles, loadfrom1cbase, update1cbase, checkmcp, setupmcp, installtools, installmcp, installdsh, installfilesupdatescript, install-packs, install-cognee, install-openviking, install-edt-mcp, install-atlassian-mcp, updatemcp, updaterules, checkupdates, support, supportstatus, check-uuid, install-agent-browser, install-agent-desktop, install-rtk, install-officecli)
│   ├── skills/              # SKILL-пакеты (1c-metadata-manage, mermaid-diagrams и др.)
│   ├── openspec-bundle/     # снапшот вывода `openspec init` для каждого инструмента
│   └── mcp-servers.json     # каталог MCP-серверов экосистемы 1С
├── openspec/                # OpenSpec-воркспейс (specs/, changes/, project.md)
└── tools/                   # вспомогательные скрипты (refresh-openspec-bundle.ps1)
```
<!-- claim:subagent-count -->

## Что появится в проекте после установки

Независимо от канала установки (агент или `install.ps1`) на диске будет:

- `AGENTS.md`, `USER-RULES.md`, `memory.md`, `LLM-RULES.md` — **в корне проекта**. Это требование инструментов: DSH, Cursor, Claude Code, Codex, OpenCode, Kilo, Kimi, Qwen, Command Code, Cline и Pi читают `AGENTS.md` именно из корня; перенос в `.cursor/`/`.claude/` отключит загрузку. Для Qwen дополнительно пишется stub `QWEN.md` → `AGENTS.md`.
- директории активных инструментов (`.dsh/`, `.cursor/`, `.claude/`, `.codex/`, `.opencode/`, `.kilo/`, `.kimi-code/`, `.qwen/`, `.commandcode/`, `.cline/`, `.zcode/`, `.mimocode/`, `.pi/`, `.ai-agent/`) — для каждого детектированного. On-demand правила лежат в каталоге `rules` / `rules-1c` адаптера, не дублируются в отдельный «общий» каталог. Особенности MCP: Kilo — `.kilo/kilo.json` (`mcp`); Qwen — merge `mcpServers` в `.qwen/settings.json` (`httpUrl`); Command Code / Claude Code — общий `.mcp.json`; для DSH, Cline и Pi установщик пропускает запись проектного MCP.
- `openspec/` — OpenSpec-воркспейс (если ещё не было).
- `.ai-rules.json` — манифест с перечнем размещённых файлов (`files`), активных инструментов (`tools`), выбранным каноническим каталогом on-demand правил и версией (`version`). Команда [`/doctor`](content/commands/doctor.md) проверяет `tools` и наличие всех путей из `files`; для DSH (`dsh`) проверяются четыре каталога в `.dsh/` (`rules-1c`, `agents-1c`, `commands-1c`, `skills`), а если установлен только DSH, `.ai-agent/` и проектный файл MCP не требуются.

`AGENTS.md` ссылается на on-demand правила по пути одного канонического каталога (приоритет `cursor → claude-code → kilocode → kimi → qwen → command-code → cline → zcode → mimocode → opencode → codex → pi → copilot → windsurf → roocode → gemini → kiro → yandex → dsh → other`; `other` становится каноном только когда выбран без «реального» инструмента). При установке только под один инструмент в проекте появится ровно одна тулзовая директория плюс `AGENTS.md`/`USER-RULES.md`/`memory.md`/`LLM-RULES.md` в корне — без дополнительных общих папок.

Если активен ровно один инструмент, агент-установщик не задаёт уточняющих вопросов. PowerShell-fallback дополнительно поддерживает флаги `-Tools cursor,claude-code`, `-NonInteractive`, `-AssumeYes`, `-AgentModel gpt63` (запасной профиль, только при первом `init`). Полный протокол и описание манифеста — в [`AGENT-INSTALL.md`](AGENT-INSTALL.md).

## Свод on-demand правил (`content/rules/`)

Подгружаются ИИ-агентом по задаче, когда сценарий совпадает с описанием правила. Входные точки перечислены в `AGENTS.md → Additional rules`; компаньонов и доменные стандарты подключают роутеры (`forms.md`, `coding-standards.md`), профили моделей — `AGENTS.md → Active model adaptation`. Список ниже — обзор по группам.

- `coding-standards.md` — краткий индекс стандартов кода и ссылок на детальные правила.
- `dev-standards-env.md` — параметры `.dev.env`: классы и правило «когда спрашивать», генерация кода, операции с ИБ, `INFOBASE_ROLE`, хранилище, UI-тесты, EDT.
- `dev-standards-env-process.md` — процессные ключи `.dev.env`: модели субагентов, `AGENT_MODEL`, оркестрация, бюджет quick-fix, глубина проверки, `CAVEMAN`, предпросмотр метаданных, канал поддержки.
- `dev-standards-code-style.md` — стиль BSL, метрики качества, запрещённые конструкции, документация API, типографика, комментарии и внутреннее ревью.
- `dev-standards-change-markers.md` — маркеры изменения типового кода, нейминг метаданных и выбор типа объекта.
- `dev-standards-architecture.md` — архитектурные паттерны, расширения, стандарты платформы, code smells.
- `module-structure.md` — канонические шаблоны регионов для общих модулей, модулей объектов и менеджеров, модулей форм; директивы препроцессора; обязательные регионы.
- `forms.md` — единая точка входа для задач по управляемым формам; выбирает нужные companion-правила для проектирования раскладки и макета (`forms-add.md → Interface mode and mockups`), `Form.xml`, `Form.Module.bsl`, событий, async, reserved names и XML-валидации.
- `form-patterns.md` — паттерны раскладки управляемых форм: архетипы (документ / обработка / список / элемент справочника / мастер), нейминг (`ГруппаШапка`, `Отбор[Поле]` + `Использование`), принципы layout и advanced ERP-паттерны.
- `forms-add.md` — генерация и доработка форм, включая выбор режима интерфейса («Такси» и «Версия 8.5»), макет для спецификации и приёмки (`Interface mode and mockups`), а также правила представления (программная модификация типовых форм, размещение элементов, проверка заполнения, команды формы).
- `form-module.md` — работа с модулем формы: подключение обработчиков событий в `Form.xml` со сверкой имён событий и свойств по выгруженному `Form.xml` того же типа элемента и целевой версии (если доступна только справка платформы, написание XML отмечается как непроверенное), зарезервированные имена свойств (запрет на локальные переменные `ПараметрыВыбора`, `СвязиПараметровВыбора`, `СписокВыбора`, `ПараметрыОтбора`, `ОтборСтрок`), данные формы.
- `async-methods.md` — практическое руководство по `Асинх` / `Ждать` / `Обещание` (платформа 8.3.18+) с типичными паттернами и ловушками (тихая потеря исключений без `Ждать`, `Асинх` в обработчиках событий формы, HTTP-async).
- `extension-patterns.md` — паттерны расширений (CFE): типы перехватчиков, правила `ПродолжитьВызов`, маркеры `#Вставка` / `#Удаление`, ограничения заимствованных объектов, антипаттерны.
- `dcs-design.md` — правила проектирования отчётов на СКД: выбор типа наборов данных, вычисляемые поля vs ресурсы, параметры и пользовательские настройки, варианты, программный override компоновки, взаимодействие с RLS, чек-лист производительности.
- `dcs-advanced-composition.md` — продвинутая программная компоновка СКД: двухпроходная предобработка (фильтрация детальных записей ДО свёртки — скрытие строк/колонок кросс-таба с нулевым итогом, рантайм-подмена набора данных в скомпилированном макете) и прямое выполнение запроса компоновки вместо движка СКД для тяжёлых по памяти отчётов. Подгружать, только когда штатного override из `dcs-design.md §5` не хватает.
- `bsp-access-rights.md` — программная работа с профилями групп доступа БСП: `Роли.Роль` — ссылка на `ИдентификаторыОбъектовМетаданных`, а не строка (иначе роли молча теряются при записи); роли расширений живут в отдельном справочнике; шаблон создания/обновления профиля, назначение профиля пользователю, API проверки прав, ролей и RLS, антипаттерны (`ОбменДанными.Загрузка`, правка поставляемого профиля).
- `registers-design.md` — проектирование регистров (сведений, накопления, бухгалтерии, расчёта): измерения и ресурсы, периодичность, индексирование, подчинение регистратору, остатки vs обороты, проведение и перепроведение.
- `query-design.md` — единая точка входа для работы с запросами; выбирает companions (`dev-standards-architecture.md §3`, skill `query-writing` / `query-optimization`, `anti-patterns`). При изменении существующего запроса фиксирует ключ строки и допустимую область правок, а затем сравнивает результат до и после на тех же данных и параметрах — ключи, дубли, старые и новые значения, итоги и крайние случаи совпадений.
- `metadata-xml-workarounds.md` — типовые ошибки при ручной генерации метаданных XML (отсутствие `LineNumber` в табличных частях, опечатка `PagesGroupExtInfo`, обязательный `Page.enabled`, уникальность UUID).
- `tooling-playbooks.md` — пошаговые MCP-плейбуки под типовые задачи (написание кода, ревью, архитектура, исправление ошибок, оптимизация, рефакторинг — включая методику безопасного рефакторинга и обязательный impact-анализ, метаданные XML, формы, интеграции, документация, сравнение версий платформы).
- `mcp-first-search.md` — дисциплина MCP-first поиска по исходникам 1С: карта «rg или MCP» (разбор вызовов, перехватов расширений и структуры объектов — через MCP; текст, подсчёты и список изменённых файлов — через `rg` и `git diff` по корню базы и каждому расширению), цепочка приоритетов (граф → code-metadata → нативные инструменты) и обязательная заметка «что было испробовано» перед fallback на `Grep` / `Glob` / поиск файлов по маске / чтение модулей целиком. Поиск различает буквальный текст (`-F`) и регулярное выражение, проверяет охват расширений, полноту выдачи и причины пустого результата. Для выборочного чтения в широком текстовом поиске агент может сначала показать пути (`-l`) или счётчики строк (`-c`), затем нужные строки; когда нужны все совпадения, сохранён прямой поиск (`-n`), с учётом того, что счётчики строк и число вхождений могут различаться. Приоритет MCP и пользовательские настройки прежние — ограниченный приоритет, а не запрет: без подключённых MCP-серверов, после промаха настроенного запроса или при устаревшем индексе нативные поиск и чтение применяются сразу (одна строка обоснования).
- `edt-workflow.md` — EDT-ветка свода: включается флагом `USE_EDT=true` в `.dev.env`. Определение формата исходников (выгрузка XML Конфигуратора vs EDT-формат `src/**/*.mdo`) до любых действий с метаданными; правка метаданных в EDT-дереве только через EDT-MCP / интерфейс EDT / подтверждённый цикл export→XML→import (правка `*.mdo` руками запрещена); синхронизация «модель EDT ↔ диск» (`resync_to_disk`); маршрутизация между MCP-комплектом 1С и EDT-MCP; валидация средствами EDT вместо `verify_xml` для MDO; один владелец обновления ИБ (`update_database` EDT **или** `/update1cbase`, включая точечное обновление одного расширения); снимки форм, git и связка «ветка ↔ ИБ»; согласие на деструктивные операции не отключать. При `USE_EDT=false` правило не применяется и EDT не предлагается.
- `ui-testing-tools.md` — порядок путей UI-проверок: QA MCP (`1c-qa`) в тонком клиенте → веб-клиент (`agent-browser`, затем встроенный browser MCP) → `agent-desktop` только для окон вне клиента; перед веб-тестами обязательный preflight с запросом `/install-agent-browser`, если его нет; запрет самодельного screenshotter/OCR. Результат UI-проверки относится к версии, фактически применённой в тестовой ИБ с учётом расширений; при неизвестной или иной версии сценарий остаётся непроверенным.
- `qa-testclient.md` — тест-клиент 1С для QA MCP: сценарии с agent-desktop и без него, запуск и остановка скриптом `qa-testclient.ps1`, видимое или скрытое окно и когда оно становится видимым, режим наблюдения, скриншоты ключевых состояний, ловушка лицензии разработчика, подтверждение данных через `1c-data-mcp`.
- `web-client-driving.md` — поведение веб-клиента 1С под любым драйвером (слой над `ui-testing-tools.md`): что искать в a11y-снимке (модальные окна, подтверждения, ошибки, незаполненные обязательные, информационная строка отчёта), одинарный клик выделяет — открывает двойной, раскрытие узлов дерева, скоупинг действий к нужной таблице на форме с несколькими, заполнение полей (ввод по умолчанию, вставка как fallback, `Shift+F4`, составные типы, чекбокс отбора СКД), навигация по пути метаданных `Shift+F11`, чтение табличного документа и расшифровка, закрытие форм с проверкой, дисциплина против циклов (максимум 2 попытки, смена метода вместо повтора).
- `model-adaptation.md` описывает выбор профиля и обязательные ограничения. Профили подключаются по одному; `AGENT_MODEL=off` сохраняет приоритет. При конфликте сохранённого профиля с известной моделью (включая неподдерживаемую) агент сообщает о расхождении и предлагает `/rulesmodel`, не переписывая `.dev.env`. Для Claude доступны `model-opus56.md` (Opus 5.6 и Sonnet 5.6, пункт `[10]` меню установщика), `model-opus5.md` (Opus 5.0), `model-sonnet5.md` (Sonnet 5.0) и `model-fable5.md` (Fable / Mythos 5–5.2), для GPT-5.6 — `model-gpt56.md`; неподдерживаемые модели и минорные версии (например, Opus 5.5, Sonnet 5.5) используют базовые правила. У DeepSeek V4, GLM 5 и Qwen 3.6+ общий `model-deepseekglmqwen.md` ([как включить](#работа-без-vpn-deepseek-glm-и-qwen)).
- Для **GPT-6.3 Astra** есть отдельный [профиль `gpt63`](content/rules/model-gpt63.md) по [руководству OpenAI](https://developers.openai.com/api/docs/guides/latest-model?model=gpt-6.3-astra#prompting-best-practices). Он помогает проверять спорные выводы, менять подход при препятствии, сообщать о важных изменениях и учитывать адресата. Задать запасной профиль можно командой `/rulesmodel gpt-6.3-astra`, при первой установке — пунктом `[9]` или без вопросов через `.\install.ps1 init -ProjectRoot C:\Work\MyProject -Tools dsh -NonInteractive -AgentModel gpt63`. Обновление сохраняет `AGENT_MODEL`.
- GPT-6 (включая явное `GPT-6.0`), 6.1 и 6.2 (Astra, Sol, Terra, Luna) используют [`gpt6`](content/rules/model-gpt6.md) по [рекомендациям OpenAI](https://developers.openai.com/api/docs/guides/latest-model?model=gpt-6.2-astra#prompting-best-practices). Примеры — `/rulesmodel gpt-6.0`, `/rulesmodel astra6`, `/rulesmodel gpt-6.1-terra` и `/rulesmodel gpt-6.2-sol`. Указывайте версию, имя `Astra` без номера неоднозначно.
- `subagents.md` / `subagent-pipeline.md` — каталог субагентов и формализованный pipeline для делегированных full-cycle задач (без делегирования full-cycle выполняется головным агентом напрямую — «стандартный путь»).
- `subagent-core.md` — общие обязательства любого субагента (CONFUSION, MCP-first, гейты метаданных/ИБ/хранилища, цепочка валидаторов, формат Handoff); субагент читает его вместо полного каталога.
- `orchestrator-economy.md` — режим экономии оркестратора: включается командой `/economymode` (пишет `ORCHESTRATION=economy` в `.dev.env`, действует на весь проект, включая новые чаты; выключение — `/economymode off`); головной агент делегирует исполнение дешёвым субагентам, оставляя себе решения, спеки и верификацию. Выбор моделей не меняется — модели берутся из `SUBAGENT_MODEL_*` по ярусу субагента; если они не заданы, команда при включении предложит выбрать (профили по бенчу или свои слаги; сменить позже — `/economymode models`).
- `config-sync-contract.md` — контракт синхронизации файлов конфигурации с ИБ: направления, режимы выгрузки и загрузки, частичная загрузка, порядок «выгрузка → правка → загрузка → проверки → обновление БД».
- `getconfigfiles.md` — выгрузка выбранных объектов метаданных из информационной базы в репозиторий.
- `integrations-add.md` — правила для интеграций (HTTP-сервисы, REST, очереди).
- `sdd-integrations.md` — OpenSpec: маршрутизатор по фазам, канонические источники, Definition of Done, владельцы артефактов.
- `sdd-propose.md` — фаза propose: DoD в артефактах, подтверждение фактов 1С через MCP, вопросы до начала реализации.
- `sdd-apply.md` — фаза apply: выполнение до закрытия DoD, зафиксированные решения, один раунд вопросов на старте.
- `support-feedback.md` — канал поддержки: команды [`/support`](content/commands/support.md) (сообщить о проблеме в MCP-сервере или в правиле; в примерах используется `1C-docs-mcp` как в `/checkmcp`, для правил компонентом служит имя файла, а `version` из `.ai-rules.json` передаётся в `context.rules_version`), `/supportstatus` (статус своих обращений и ответы оператора) и `/checkupdates` (проверка обновлений образов MCP и набора правил, только чтение; проактивно примерно раз в месяц). Если MCP не подключены и в `.dev.env` нет `SUPPORT_KEY`, установка / обновление / `/checkupdates` напоминают, что правила эффективнее всего работают с MCP-серверами [vibecoding1c.ru/mcp_server](https://vibecoding1c.ru/mcp_server). Обращение уходит по HTTPS на сервис поддержки и получает статус «новый»; оператор переводит его в «закрыт» и может приложить ответ. Отправка возможна, только когда в `.dev.env` заполнены **оба** параметра `SUPPORT_KEY` (приходит с дистрибутивом MCP) и `SUPPORT_EMAIL`. Правило задаёт порог доказанности, при котором модель сама предлагает завести обращение (дефект в поставке, проверен на фактах, воспроизводится, не лечится на месте), обязательное одобрение человека перед отправкой, лимит на частоту предложений, разграничение с `/evolve` (локальная поправка поведения против дефекта продукта), учёт тегов образов и гигиену данных (ключи, ПДн и длинные листинги в обращение не попадают).
- `logging-strategy.md` — позитивная стратегия логирования: когда писать в `ЖурналРегистрации`, уровни, нейминг событий, структура `Данные`, запрет на секреты / PII, ротация.
- `locks-and-transactions.md` — управляемые блокировки, границы транзакций, фиксированный порядок блокировок, предотвращение взаимных блокировок, режимы блокировок, диагностика через техжурнал.
- `anti-patterns.md` — каталог 1С анти-паттернов и рубрика код-ревью.
- `review-bsl-dcs.md` — двухпроходное ревью («Аудитор» → «Критик») изменений BSL и запросов наборов данных СКД: трассировка псевдонимов через пути к данным, проверка отборов и необязательных фрагментов, гранулярность соединений и разыменование составных ссылок.
- `systematic-debugging.md` — методика отладки: 4 фазы и быстрый путь для очевидных первопричин (`DEBUG_FAST_PATH`).
- `verification-policy.md` — уровни глубины, quick-fix, promotion triggers и quick-fix gate.
- `verification-gates.md` — синтаксис, логика, стиль, impact-анализ и XML-валидация.
- `verification-delivery.md` — reproduction, соответствие плану, опциональные review/UI-тесты и итоговый отчёт.
- `project-memory.md` — отдельный вход для памяти: приоритет записи Cognee → OpenViking → templates MCP, область поиска по сложности задачи, гейты recall-first и correction-capture, строка `Memory:` и локальный fallback. Обычная работа с памятью загружает только это правило и `tool-policy.md`, без общей MCP-политики 1С и скилла шаблонов.
- `tool-policy.md` — общие значения `TOOL_*=auto/off/required` и проверка фактической доступности инструментов; правила работы с конкретной операцией остаются у её владельца.
- `platform-solutions.md` — типичные ловушки платформы и проверенные шаблоны решений (включая фоновые задания из внешней обработки через БСП).
- `platform-versions.md` — версии платформы 8.3 / 8.5, сохранение `formatVersion` (`2.13`–`2.22`) без молчаливой конвертации, нормализация `CompatibilityMode` / `ConfigurationExtensionCompatibilityMode` / `InterfaceCompatibilityMode`.
- `git-safety.md` — безопасность Git (запрет AI-атрибуции, секретов, деструктивных команд без подтверждения), эталонный `.gitattributes` для 1С (EOL) и протокол ренормализации после импорта из хранилища.
- `data-separation.md` — аудит разделения данных (SaaS / `ОбщиеРеквизиты`-разделители), защита от межтенантных утечек в фоновых заданиях, временном хранилище и обменах.
- `rls-performant-bsp.md` — подключение объектов и расширений к производительному RLS БСП (`ТаблицыЗначенийДоступа`) и диагностика падений списков.
- `log-analysis.md` — разбор ЖР и ТЖ (`TLOCK`, `TDEADLOCK`, `DBMSSQL`, `EXCP`): таймлайн, связывание с кодом, отделение первопричины от каскада откатов, потоковый рецепт разбора `rphost_*.log` (граф ожиданий `WaitConnections → t:connectID`, топ контекстов и SQL-шаблонов, проверки `planSQLText` и шаблоны `logcfg.xml`).
- `localization.md` — локализация 1С (`НСтр`, `СтрШаблон`, `DefaultLanguage` / `LanguageCode` / `LocaleCode`, сохранение переводов в метаданных, `ДЛФ`).
- `edt-pitfalls.md` — боевые грабли 1C:EDT (безопасные режимы `write_module_source`, монополия на ИБ, ошибки `zip:///`, большие конфигурации, кеш `rphost`, маршрутизация фасадного плагина `ai-edt`).

## Специализированные субагенты (`content/agents/`)

Четырнадцать ролей под конкретные задачи: `1c-explorer`, `1c-analytic`, `1c-planner`, `1c-architect`, `1c-arch-reviewer`, `1c-developer`, `1c-metadata-manager`, `1c-refactoring`, `1c-performance-optimizer`, `1c-error-fixer`, `1c-tester`, `1c-code-reviewer`, `1c-cold-reader`, `1c-doc-writer`. Когда какой использовать — описано в `content/rules/subagents.md` (точка входа из `AGENTS.md → Skills and Subagents`).

Ревьюеры `1c-code-reviewer`, `1c-cold-reader` и `1c-arch-reviewer` отключены, пока модель не задана явно в `SUBAGENT_MODEL_ANALYSIS` или пользователем для конкретного запуска. Наследование модели клиента и подстановка `SUBAGENT_MODEL_CODING` их не включают. При отключённом ревьюере запрошенное пользователем ревью выполняет головной агент; MCP-проверка `review_1c_code` сохраняется. Когда клиент поддерживает ограничение инструментов субагента, `1c-code-reviewer` получает только чтение и поиск (иначе нужна сессия только для чтения либо разбор без инструментов). Подробности — `content/rules/subagents.md → Reviewer model gate` и [`content/agents/code-reviewer.md`](content/agents/code-reviewer.md).

## SKILL-пакеты (`content/skills/`)

Скиллы — это самодостаточные подключаемые модули с собственной документацией и (опционально) скриптами/инструментами. Активный инструмент подхватывает их из своего `skills/`-каталога. В поставке:

### `1c-metadata-manage` — управление структурой метаданных 1С

Главный скилл для работы с метаданными конфигурации: создание, редактирование, валидация, удаление объектов, форм, отчётов, макетов, ролей, расширений, баз. Скилл — диспетчер: по ключевым словам задачи он направляет агента в нужный домен и при сложных мутирующих сценариях делегирует работу субагенту `1c-metadata-manager`. Все XML-операции выполняются через скрипты в `tools/`, которые корректно обрабатывают BOM, кодировки, UUID, порядок `ChildObjects` и кросс-ссылки — то, что легко сломать ручной правкой.

Покрываемые домены:

- **Объекты метаданных** (`meta-manage.md`) — справочники, документы, регистры (сведений, накопления, бухгалтерии, расчёта), перечисления, константы, общие модули, реквизиты, табличные части, замена `Sequence.Documents` (`set-documents`) и `FunctionalOptionsParameter.Use` (`set-use`); удаление с `-Force` при входящих ссылках отклоняется для десяти защищённых видов метаданных с учётом ссылок `pal:` и ссылок по UUID.
- **Целостность UUID** (`uuid-check.md`) — поиск объектов с одинаковым идентификатором в XML-выгрузке (атрибуты `uuid`, элементы `xr:TypeId` / `xr:ValueId`), с опциональной перегенерацией. Запускать после массовой генерации метаданных, ручной правки XML и слияния веток; слэш-команда `/check-uuid`.
- **Управляемые формы** (`form-manage.md`) — создание, редактирование, анализ, валидация `Form.xml`, элементов, команд, событий.
- **Схемы компоновки данных, СКД** (`skd-manage.md`) — отчёты, наборы данных, запросы СКД.
- **Табличные документы, MXL** (`mxl-manage.md`) — макеты, печатные формы, декомпиляция MXL.
- **Роли и права** (`role-manage.md`) — права, RLS, разграничение доступа.
- **Внешние обработки и отчёты** (`epf-manage.md`) — каркас, сборка, дамп EPF/ERF (с обязательной сверкой конфигурации, версии и выгрузки).
- **Конфигурации и расширения** (`cf-manage.md`, `cfe-manage.md`) — создание, диффы, патчи, обновление исходников из бинарного `.cfe`, регистрация в БСП (`bsp-manage.md`).
- **Состояние поддержки** (`support-manage.md`) — типовые «на замке», снятие с поддержки, включение возможности изменения. Мутирующие скрипты скилла сами отказываются править заблокированный объект поставщика и ведут сюда либо в расширение.
- **Пакеты XDTO** (`xdto-manage.md`) — анализ пакета и типов, сборка из XSD, выгрузка схемы, точечная правка, валидация. Для обменов, интеграций и веб-сервисов.
- **Базы данных** (`db-manage.md`) — реестр, создание, запуск, загрузка/выгрузка ИБ, изолированные снимки в `.build/` (`db-fetch`), DT-бэкапы.
- **Подсистемы и командный интерфейс** (`subsystem-manage.md`, `interface-manage.md`).
- **Макеты и шаблоны, справка** (`template-manage.md`, `mxl-render.md`, `help-manage.md` — при правке существующего макета сохраняется точное имя `ПФ_MXL_` / `PF_MXL_`); паттерны БСП — в стандарте `dev-standards-architecture` (§4) и в `mcp-1c-tools/docs/1c-ssl-mcp.md`.
- **Запросы** — написание новых (`query-writing.md`) и оптимизация (`query-optimization.md`).
- **Веб-публикация** (`web-manage.md`) — публикация/снятие, статус, smoke-тесты для Apache/IIS. Для четырёх Apache-операций есть Python-варианты: publish, info, stop, unpublish. Они используют отдельно установленный совместимый Apache и веб-расширение 1С, работают с локальной публикацией и управляют только собственным подтверждённым процессом.
- **Распаковка бинарников без платформы 1С** — домен в таблице диспетчера указывает на standalone-скилл **`v8unpack-cf`** (skill-local `docs/v8unpack-cf.md` — тонкий pointer); извлечение и сборка CF/CFE/EPF через Python-утилиту `v8unpack` и headless-распаковка поставок/обновлений `.efd` → `.cf`/`.cfu` на чистом Python 3 stdlib (`scripts/unpack_efd.py`).

#### Реестр операций: что скилл умеет менять

Мутации метаданных не «пишутся агентом в XML», а выполняются закрытым набором типизированных операций. Ниже — то, что реально объявлено в скриптах, а не список намерений.

| Что считаем | Сколько |
|---|---|
| Инструментов (каталоги `tools/1c-*`) | **38** |
| Скриптов PowerShell / точек входа Python | **71** / **6** |
| Типизированных операций `-Operation` | **111** |
| Видов метаданных в логической адресации | **48** (99 псевдонимов: русские и английские имена) |
| Доменных документов `docs/*.md` | **24** |
| Регрессионных сценариев приёмки | **37** (PowerShell) + **53** (паритет PowerShell ↔ Python) |

Распределение типизированных операций по инструментам: `meta-edit` — 47 (реквизиты, табличные части, измерения, ресурсы, значения перечислений, формы, макеты, команды, владельцы, движения, предопределённые элементы), `skd-edit` — 34 (наборы данных, поля, параметры, настройки, варианты), `xdto-edit` — 11, `cf-edit` — 8, `interface-edit` — 6, `subsystem-edit` — 5.

Каждая операция валидируется до записи, а после записи `meta-edit` сам запускает `meta-validate` — отключить это можно только явным `-NoValidate`. Мутирующие инструменты отказываются править объект типовой конфигурации «на замке» и ведут в расширение (`support-manage.md`). По умолчанию инструменты пишут сразу, а `_common/Invoke-1CEdit.ps1 -Preview` (unified diff и откат) включается только в рискованных кейсах — режим `METADATA_PREVIEW=auto`, команда `/previewmode`, разовый показ `/previewmode once` ([`docs/edit-preview.md`](content/skills/1c-metadata-manage/docs/edit-preview.md)).

### Сопутствующие скиллы

- **[`1c-form-design`](content/skills/1c-form-design/SKILL.md)** помогает расположить поля управляемой формы в порядке ввода, выделить итоги в варианте отчёта СКД и проверить, как печатная форма MXL разбивается на страницы. [Примеры и команда установки в DSH](#дизайн-форм-1с-на-трёх-примерах).
- **[`1c-form-mockup`](content/skills/1c-form-mockup/SKILL.md)** (лучше всего работает в DSH, доступен и в других адаптерах) сверяет согласованный JSON-макет с `Form.form` или `Ext/Form.xml` (коды выхода: `0` — нет расхождений по модели, `1` — есть расхождения, `2` — неверный вход или ошибка ввода-вывода; это структурная проверка, она не заменяет проверку поведения в ИБ и визуальную приёмку) и собирает пакет `tz` (`tz.md`) из готового автономного HTML и снимков PNG (при `--model` добавляет JSON и таблицу элементов).
- **`1c-repository-manage`** — работа с хранилищем конфигурации 1С: отчёт о состоянии, история версий и её аудит (`-Operation history -Audit` / офлайн `-Operation audit -ReportFile` / `repo-history-audit.ps1`: пустые комментарии, коммиты без номера задачи, удаления объектов, правки одного объекта разными авторами подряд, сверка с одобренным списком задач; идея из `vgtitov/bsl-ai-toolkit v2.10.0`, MIT), сравнение, захват / получение (включая фоновое полное получение `-FullConfig -ConfirmFullUpdate` и проверку `-Operation job-status -JobDir`) / помещение / отмена захвата точных списков объектов (при `-Force -ConfirmDiscardChanges` с отдельным `/UpdateDBCfg`, если не указан `-SkipDbUpdate`), выгрузка версии в CF/CFE. Активируется явным признаком `REPOSITORY_PATH` в `.dev.env` и распространяет на весь процесс разработки дисциплину «захват до правки, помещение после проверки» и git-чекпоинты до/после операций хранилища без коммита отменяемых правок (`docs/repo-sdlc.md`). Пока режим хранилища включён, **отключать конфигурацию от хранилища запрещено** (`/ConfigurationRepositoryUnbindCfg` и любой эквивалент) — отказ корректный исход, обход через опустошение `REPOSITORY_PATH` тоже запрещён. Все операции — через PowerShell-скрипт `repo-ops.ps1`, который сам строит XML списка объектов, читает кодировки `/Out`, ловит ошибки за нулевым кодом возврата и требует двойного подтверждения для `-force`; ad-hoc строки `/ConfigurationRepository*` — дефект.
- **`mcp-1c-tools`** — роутер MCP-серверов экосистемы 1С: таблица «потребность → скилл операции» и fallback-цепочка (`graph → code-metadata → нативные Grep / Glob / Read` после ограниченного промаха). Каталог серверов вынесен в `docs/server-catalog.md` и нужен только для незнакомого сервера или дополнительной интеграции. Работа только с памятью использует прямой вход `project-memory.md`.
- **Скиллы операций** (по одному на типовую операцию, каждый с точными именами аргументов своих инструментов, примерами вызовов в JSON и `allowed-tools`): **`1c-code-search`** — поиск BSL-кода, структуры модуля, членов контекста; **`1c-meta-info`** — факты об объекте метаданных (паспорт, реквизиты, колонки табличных частей, поиск по категории и описанию); **`1c-impact`** — использования, цепочки вызовов, подписки на события (`get_event_subscriptions`), влияние изменений и слои расширений (включая перехваты и `&ИзменениеИКонтроль` с отдельной пометкой непроверенных данных, `docs/extension-impact.md`) с проверкой полноты выдачи, охвата расширений и причин пустого результата. Для ERP, ЗУП и УТ дополнительно описана пошаговая диагностика ошибок в движениях регистров (`docs/movement-diagnostics.md`: пять звеньев цепочки, разделение фактов и гипотез, проверка альтернатив и остановка при нехватке данных); **`1c-form-inspect`** — чтение форм, артефактов, XSD и спецификаций форматов; **`1c-validate`** — цепочка валидаторов `syntaxcheck_file → check_1c_code → review_1c_code` и `verify_xml` в бюджете политики (в `verification-policy.md` результаты OneScript и проверки в 1С разделены); **`1c-platform-help`** — справка платформы, проверка платформенной возможности, выбор публичного API БСП по версии и контексту исполнения, стандарты, ИТС; **`1c-templates-memory`** — шаблоны как база и память проекта; **`1c-live-ib`** — запросы и фрагменты в живой ИБ, последняя ошибка журнала. Как сервер отвечает — так агент действует: таблица «ответ сервера → действие» и выбор проекта по `project_id` — в `content/rules/mcp-policy.md`.
- **`caveman`** — стиль общения: краткие рабочие ответы на русском, без лишнего объяснения. По умолчанию (`.dev.env` `CAVEMAN=auto`) включён на задачах разработки (реализация, отладка, деплой) и выключен на ревью / анализе / аудите / документации, где результатом является читаемый текст; `CAVEMAN=on` включает его на всех задачах; `CAVEMAN=off` отключает автоактивацию полностью. Явные команды `/caveman` работают в любом режиме.
- **`1c-layout-from-excel`** — перенос печатного шаблона из `.xlsx` в макет MXL (`Template.xml`) через структурный разбор `OfficeCLI` (`/install-officecli`) и `mxl-compile` (`1c-metadata-manage`), с фиксацией границ переноса и data-contract проверкой данных, а также BSL-паттерн чтения и записи многолистовых `.xlsx` через `ТабличныйДокумент` и `ПакетОтображаемыхДокументов` вместо `COMОбъект("Excel.Application")`.
- **`img-grid-analysis`** — наложение пронумерованной сетки на изображение для определения пропорций колонок. Используется при генерации MXL-макетов из скриншотов или сканов печатных форм; даёт коэффициенты ширины колонок для JSON-DSL компилятора.
- **`mermaid-diagrams`** — практическое руководство по диаграммам Mermaid, совместимым с большинством рендереров (плюс ASCII-сайдкары для просмотра в чистом Markdown).
- **`powershell-windows`** — правила скриптинга в Windows PowerShell 5.1 и 7 (разделители команд, `-LiteralPath` для пробелов, кириллицы и `[ ]`, запись UTF-8 без BOM через `[IO.File]::WriteAllText`, `$OutputEncoding`, сложные/JSON аргументы нативных утилит, границы `$ErrorActionPreference = 'Stop'`, замены `curl`/`timeout`/`&&`, Docker, HTTP, JSON). Подгружается, когда правила выполняют shell-команды на Windows.
- **`md-to-docx`** — конвертация Markdown в Word-документ (`.docx`) c сохранением заголовков, таблиц, списков, кода, ссылок и инлайн-изображений. Требует Node.js и пакет `docx`.
- **`prompt-enhancer`** — превращение короткой неструктурированной заметки или ТЗ в подробную императивную постановку с пронумерованными шагами анализа, явными граничными случаями и фиксированным форматом вывода. Сохраняет термины и не добавляет новых требований.
- **`transcribe`** — транскрибация аудио и видео через Gemini 2.5 Flash API: дословная расшифровка с таймкодами, опциональное саммари, режим `--analyze-ui` для разбора экранного интерфейса со скриншотами. Требует Python, ffmpeg и `GEMINI_API_KEY`.
- **`handoff`** — сжимает текущий разговор в самодостаточный handoff-документ для следующей сессии (новый чат, другая машина, другой ИИ-клиент). Не дублирует durable-артефакты (`openspec/`, `memory.md`, коммиты, заметки в `1c-templates-mcp`), а ссылается на них. Дефолтный путь — `handoffs/handoff-<timestamp>.md` в корне проекта. [`/resume [путь или тема]`](content/commands/resume.md) выбирает актуальную передачу контекста, сверяет рабочую копию и продолжает разрешённую задачу с незавершённого шага. Адаптировано из `mattpocock/skills`.
- **`1c-qa-testing`** — проверка функционала в тонком клиенте через QA MCP (`qa_*` / `ui_*`): сеанс, цикл «прочитать окно → действие → изменения → проверка», поведение платформы 8.3.27, неизвестный исход, журнал проверки и вердикты по шагам. Основной путь UI-проверок, когда сервер подключён; скрипт `scripts/qa-testclient.ps1` запускает, снимает и закрывает тест-клиент.
- **`1c-ui-regression`** — сохраняемые UI-тесты с проверками результата и отчётом, запускаемые без агента через проверенный runner проекта. Модель выбирает навык по полезности повторного прогона; политика `UI_TESTING` сохраняется.
- **`1c-business-tests`** — сохраняемые тесты расчётов, запросов и бизнес-логики: ожидаемые результаты, тестовые данные, запуск и очистка через разрешённый процесс. Необязательный навык на усмотрение модели; дополняет целевые проверки Gate 3a.
- **`1c-change-package`** — изменение, которое вносит или проверяет человек, а не агент: пакет ручного внесения для Конфигуратора (пары «Найти» / «Заменить целиком на», таблицы реквизитов и элементов формы, проверка после внесения, откат) или ревью-дифф с таблицей «Сейчас / Предлагается». Для объектов на замке, бинарных форм, чужой блокировки в хранилище и доступа только через MCP. Идея из `AzeevAN/mcp-1c` (Apache-2.0).
- **`v8unpack-cf`** — распаковка и сборка бинарных файлов 1С (CF / CFE / EPF) в человекочитаемые исходники (JSON + BSL) через Python-утилиту `v8unpack` **без платформы 1С**, а также headless-распаковка поставок/обновлений `.efd` → `.cf`/`.cfu` через встроенный `scripts/unpack_efd.py` на чистом Python 3 stdlib (по MIT `RovioGrasmin/unpack-efd` v1.1, см. `NOTICE.md`). Используется, когда на руках только бинарник или дистрибутив `.efd`, а инфобазы / Конфигуратора / `ibcmd` нет; для выгрузки из работающей инфобазы через платформу — правило `getconfigfiles`. Для `.efd` достаточно Python 3.8+ stdlib; для CF/CFE/EPF требуется пакет `v8unpack`. Отдельная обычная форма — навык `form-ordinary`.
- **`form-ordinary`** — обычные (неуправляемые) формы 1С 8.x: `Form.bin` и `form.frm` из выгрузки. Перевод формы в JSON и обратно байт в байт по карте формата, проверка, правка списком операций (кнопки, элементы, колонки, страницы, обработчики, реквизиты, любое свойство по имени), создание формы по описанию, расчёт раскладки и отрисовка в SVG/PNG «до | после», линтер оформления, досье формы для разбора, сборка `Form.bin` без конфигуратора и `epf-copyinfo` для обработки, собранной `ibcmd`, а также локальные сопутствующие утилиты `tools/bindings_lint.py` (линтер привязок элементов и колонок к данным и обработчиков в `form.bsl`) и `tools/browser_preview.py` (интерактивный автономный HTML-предпросмотр в браузере с инспектором, направляющими, порядком обхода, пресетами растяжения и сравнением «До | После»). Справочные таблицы вынесены в `content/skills/form-ordinary/docs/` (`workflow-reference.md`, `commands-reference.md`, `editing-reference.md`). Взят из [dreamadv81/form-ordinary](https://github.com/dreamadv81/form-ordinary) (MIT, закреплённый коммит, см. `content/skills/form-ordinary/NOTICE.md`). Нужен Python 3.12+, сторонние пакеты не нужны; MCP-пара `unpack_ordinary_form` / `build_ordinary_form` осталась запасным путём.

## MCP-серверы экосистемы 1С

Если серверы уже установлены, запустите [`/setupmcp`](content/commands/setupmcp.md) в новом репозитории. Команда запросит адреса MCP и имеющейся памяти (Cognee, OpenViking или templates MCP), настроит подключения текущего клиента для этого проекта и проверит область индексов и памяти. Существующие серверы переустанавливать не нужно. Для первой установки — `/installmcp`, для проверки подключений — `/checkmcp`.

Обычный вариант — локальные MCP. Для коллективной разработки дополнительно можно выбрать общий сервер Debian/Ubuntu с Docker Engine и Compose: локальные Docker Desktop и WSL на компьютерах разработчиков не требуются. Установка предлагает DNS/IP сервера вместо `127.0.0.1`; агент сам проверяет свободные порты **на сервере**, выбирает их для новых сервисов и сохраняет в параметрах запуска и подключениях клиентов. Готовые подключения и последующие обновления сохраняют выбранные адреса и порты. Общие правила размещения — [`mcp-deployment`](content/rules/mcp-deployment.md).

Правила рассчитаны на работу совместно с пакетом MCP-серверов от [vibecoding1c.ru/mcp_server](https://vibecoding1c.ru/mcp_server) (Docker-контейнеры с HTTP-подключением). Все серверы опциональны: правила содержат graceful fallback, если конкретный MCP не поднят. Каталог идентификаторов и примерных локальных адресов — в `content/mcp-servers.json`; фактические адреса берутся из настроенных подключений. Маршрутизация — роутер `mcp-1c-tools` (`content/skills/mcp-1c-tools/SKILL.md`), точные аргументы и примеры вызовов — скиллы операций `1c-*` (см. выше), редкие режимы — `docs/<server>.md`; плейбуки под типовые задачи — в `content/rules/tooling-playbooks.md`.

### `1c-graph-metadata-mcp` — граф метаданных (Neo4j/Cypher)

Основной инструмент для **глубокого анализа** конфигурации. Метаданные индексируются как граф связей, что даёт многоуровневый impact-анализ и понимание архитектуры в терминах бизнес-сущностей.

- `get_object_dossier` — полное «досье» объекта одним вызовом: реквизиты, табличные части, измерения/ресурсы, формы, подписки, роли, зависимости (USED_IN, движения регистров), модули с сигнатурами процедур, бизнес-описание.
- `trace_impact` — рекурсивный impact-анализ глубиной 1–10 по `USED_IN` / `DO_MOVEMENTS_IN` / `CALLS`. «Если изменю X — что ещё затронет?» Используется перед рефакторингом.
- `trace_call_chain` — рекурсивный обход графа вызовов BSL (callees / callers, глубина 1–10), с дизамбигуацией одноимённых процедур по объекту-владельцу.
- `search_code` — поиск по коду конфигурации: `fulltext` (Lucene), `semantic` (по смыслу), `hybrid`. Уровни детализации L0–L3 (от полного кода процедуры до минимальных карточек) для управления токенами.
- `search_metadata` — JSON-шаблоны Cypher-запросов (детерминированные) или NL → Cypher: списки атрибутов, объектов категории, форм, значений перечислений, измерений и т.д.
- `search_metadata_by_description` — Lucene-fulltext + опционально вектор по `Синоним` / `Комментарий` / `Описание` / `Справка`.
- `business_search` / `answer_metadata_question` — семантический поиск по бизнес-описаниям и Q&A на естественном языке.
- `find_objects_using_object` / `find_usages_of_object` / `find_register_movement_docs` / `resolve_qualified_name` / `find_by_guid` / `compare_base_and_extension` — точечные обходы графа.

### `1c-code-metadata-mcp` — поиск кода/метаданных, формы, XSD

Базовый «индекс» конфигурации (используется как fallback к графовому MCP).

- **Метаданные**: `metadatasearch` (FTS/семантика, режим `names_only` для компактных списков), `get_metadata_details` (полная структура объекта по имени).
- **Код**: `codesearch` (гибридный поиск), `search_function` (структурный FTS-индекс по процедурам/функциям с экзакт+fuzzy), `get_module_structure` (содержимое модуля), `get_method_call_hierarchy` (плоский call-граф), `graph_dependencies` (плоские зависимости forward/reverse), `bsl_scope_members` (доступные методы/свойства/события для BSL-контекста).
- **Формы**: `search_forms` (поиск форм по элементам, реквизитам, командам), `inspect_form_layout` (полное дерево формы — иерархия элементов, привязки, обработчики).
- **XSD и валидация**: `get_xsd_schema` (XSD под `Справочник`, `Документ`, `РегистрСведений` и пр., в т.ч. подобъекты `Форма` / `СКД` / `Макет`) и `verify_xml` (валидация XML-строки против XSD).
- **Справка**: `helpsearch` (поиск по HTML-справке).
- **Администрирование**: `reindex`, `stats`.

### `1c-syntax-checker-mcp` — синтаксис BSL

Проверка кода через BSL Language Server. По умолчанию используется `syntaxcheck_file` — проверка **сохранённого файла по пути** (при необходимости с фильтром по строкам): она стоит пути вместо целого тела модуля и не требует читать модуль в контекст. `syntaxcheck` с текстом кода остаётся для случаев, когда файловый инструмент не подключён (нужен смонтированный каталог исходников) или у кода ещё нет файла — только что сгенерированный фрагмент.

Оба инструмента делят один лимит на модуль. После первой блокирующей ошибки можно исправить код и повторить проверку до `FIX_MAX_RETRIES` раз. Если последняя проверка по-прежнему находит блокирующую ошибку, модуль не прошёл проверку. Замечания по стилю сами по себе повторов не запускают.

Три межмодульные проверки (`UnresolvedMethodCall`, `UnresolvedField`, `QueryToMissingMetadata`) по умолчанию выключены: одиночный модуль не видит остальную конфигурацию. В образе есть **необязательный** режим полной проверки (`FULLINDEX=true` при смонтированном каталоге исходников): контейнер индексирует конфигурацию и дополнительно отвечает на эти три из индекса — но только в `syntaxcheck_file`. Без индекса сервер работает штатно: это обычная конфигурация, а не ущербная — просто трёх межмодульных проверок не будет. Индексация реальной конфигурации идёт часами, и всё это время контейнер отвечает на вызовы, так что ждать её не нужно. Состояние индекса приходит в каждом ответе как `provenance.index` (`absent` / `building` / `ready` / `failed`), и правила требуют читать его прежде, чем считать чистый отчёт доказательством разрешимости межмодульных ссылок.

### `1c-templates-mcp` — шаблоны и долговременная память проекта

- `templatesearch` — гибридный поиск (вектор + fulltext) по библиотеке из 2000+ шаблонов и архитектурных паттернов 1С. Вызывается **до** написания кода.
- `remember` — сохранение проектного факта/корректировки/нетривиального решения в векторную память (одна самодостаточная заметка на запись, на английском, с сохранением оригинальных имён объектов/модулей 1С).
- `recall` — векторный поиск по сохранённым заметкам. Используется в начале нетривиальной задачи с ключевыми терминами (имя объекта, подсистема, текст ошибки).

Поиск в этой памяти выполняется и при подключённых Cognee / OpenViking. Новые заметки записываются сюда, когда оба основных провайдера недоступны для записи. Маршрутизация — `content/rules/project-memory.md`.

### Cognee и OpenViking — память агента (опционально)

Установка доступна через `/installtools`, отдельно — `/install-cognee` и `/install-openviking`. Среди разрешённых провайдеров записи получает Cognee, затем OpenViking, затем templates MCP. Полный цикл ищет по всем доступным хранилищам, quick-fix — сначала по первому доступному для чтения. Одной успешной записи достаточно; при отсутствии записи заметка временно сохраняется в `memory.md`.

Если ни один MCP внешней памяти не настроен, агент один раз за сессию напоминает об установке и рекомендует Cognee через `/install-cognee`. Напоминание учитывает `TOOL_*=off`, не запускает установку и не прерывает независимую работу. Сбой уже настроенного сервера обрабатывается как проблема подключения.

В [`.dev.env`](.dev.env.example) для памяти, MCP 1С, EDT и браузеров добавлены настройки `TOOL_*`: `auto` — использовать доступный инструмент с предусмотренным fallback; `off` — не использовать и не предлагать установку; `required` — отсутствие нужной возможности блокирует зависимый этап. Например, `TOOL_COGNEE=off` исключает Cognee, а `TOOL_SYNTAX=required` требует доступного синтаксического валидатора. Флаг задаёт политику агента, а не техническую блокировку MCP: наличие инструментов в сессии, права и актуальность контекста проверяются отдельно. Пропущенные проверки не становятся успешными. При обновлении установщик добавляет отсутствующие ключи со значением `auto`, сохраняя прежние настройки. Полный перечень — [Tool policy](content/rules/tool-policy.md).

Инструкции: [Cognee](content/commands/install-cognee.md), [OpenViking](content/commands/install-openviking.md); инструменты и параметры — `content/skills/mcp-1c-tools/docs/memory-providers.md`.

### Atlassian MCP — Jira и Confluence (опционально)

Команда [`/install-atlassian-mcp`](content/commands/install-atlassian-mcp.md) настраивает [mcp-atlassian](https://github.com/sooperset/mcp-atlassian) для Jira, Confluence или обоих сервисов. Доступна также пунктом 9 в `/installtools`. Поддерживаются Cloud и Server/Data Center; по умолчанию используется `uvx`, при выборе пользователя — Docker.

Токены хранятся в отдельном локальном `.env` вне репозитория. Новое подключение по умолчанию работает только на чтение; операции записи включаются по запросу. Команда сохраняет остальные MCP-подключения и проверяет доступ чтением данных после перезапуска клиента.

### `1c-ssl-mcp` — Библиотека Стандартных Подсистем (БСП)

`ssl_search` — поиск стандартных функций БСП по точному имени и по смыслу. Перед написанием новой служебной процедуры агент проверяет, нет ли готовой в БСП, чтобы не дублировать типовые механизмы.

В [`content/skills/1c-platform-help/SKILL.md`](content/skills/1c-platform-help/SKILL.md) (раздел `Choosing a БСП subsystem`) также приведены семь примеров выбора подсистем БСП 3.1.11 с границами применения и списком обязательных проверок в релизе проекта: `Анкетирование`, `ЗаметкиПользователя`, `НапоминанияПользователя`, `ТекущиеДела`, `ИнформацияПриЗапуске`, `НастройкиПрограммы` и `НастройкаПорядкаЭлементов` (рекомендуется использовать с [DSH](https://vibecoding1c.ru/harnesses)).

Правила выбора публичного метода БСП описаны в `content/skills/1c-platform-help/SKILL.md → Reading the answers` (атрибуция — [`NOTICE.md`](content/skills/1c-platform-help/NOTICE.md)):

- **Версия БСП и место исполнения.** Агент определяет версию БСП в проекте и контекст исполнения (тонкий клиент, сервер, фоновое задание и т.д.). Квалифицированное имя и сигнатуру сверяют именно с этой версией библиотеки; семантически похожий метод из выдачи `ssl_search` — только ориентир, а не подтверждение.
- **Доступность и публичный контракт.** Агент читает раздел **Доступность** в карточке метода и описание программного интерфейса. Если контракт неясен, проверяет свойства модуля, объявление метода и места его вызова в том же релизе БСП.
- **Прямой вызов и обработчик БСП.** Прямой вызов предлагают только тогда, когда публичный контракт прямо указывает прикладной код как вызывающую сторону. Экспортный метод в области `ПрограммныйИнтерфейс` может быть обработчиком (callback), который вызывает сама БСП: тогда агент объясняет, какой обработчик реализовать в прикладном коде и какие данные он отдаёт библиотеке. Методы из `СлужебныйПрограммныйИнтерфейс` — внутренние для БСП и для прикладного кода не предназначены.
- **Устаревшие методы и `ВызовСервера`.** Агент проверяет полный путь областей и пометку об устаревании в объявлении: внутри публичной области встречается `УстаревшиеПроцедурыИФункции`. Для нового кода замену, указанную библиотекой, сначала проверяют на совместимость с версией БСП и контекстом исполнения проекта. Для модуля `ВызовСервера` разделяют клиент, который инициирует вызов, и сервер, на котором выполняется тело метода.
- **Пробелы в подтверждении.** Если публичный контракт, вызывающая сторона, версия или доступность остаются неясными, агент прямо перечисляет, что ещё нужно уточнить.

### `1C-docs-mcp` — справка платформы 1С, стандарты разработки и спецификации форматов

Поиск по официальной справке **конкретной версии** платформы — критично, потому что сигнатуры и поведение меняются между версиями. Плюс две коллекции, которые читаются целиком и поэтому имеют собственные инструменты.

- `docinfo` — точечный поиск по известному имени объекта/метода (`ТаблицаЗначений`, `Массив.Найти`, `Запрос`).
- `docsearch` — гибридный (вектор + BM25) поиск по описанию, когда точное имя неизвестно.
- `standards` — **детальные стандарты разработки этого набора правил** (коллекция `1c-standards`): `standards(name="anti-patterns")` вернёт правило целиком, `standards(query="…")` ищет по стандартам, `standards()` отдаёт каталог.
- `formatspec` — спецификации файловых форматов конфигурации (формы, роли, СКД, MXL, расширения) — тем же способом.

#### Куда уехали детальные стандарты

Четырнадцать правил в `content/rules/` (`anti-patterns`, `dev-standards-architecture`, `dev-standards-code-style`, `platform-solutions`, `locks-and-transactions`, `systematic-debugging` и др.) хранят только заголовки; их нормативный текст лежит в коллекции `1c-standards` и **достаётся инструментом `standards`**. Заголовки сохранены целиком, поэтому все ссылки вида `<файл>.md §N → "Раздел"` продолжают резолвиться.

Практика:

- Коллекция **входит в образ** `comol/1c_help_mcp` — отдельно монтировать или индексировать её не нужно. Если в схеме сессии нет инструмента `standards`, образ устарел: обновите его (`/checkmcp`).
- Тела стандартов **редактируются в репозитории MCP-сервера** (`data/corpora/1c-standards/content/standards/<имя>.md`), а не здесь: в этом репозитории от каждого стандарта остался только роутер с деревом заголовков. Совпадение деревьев проверяет `tools\validate-rules.ps1 -StandardsDir <путь>`.
- Обращаться к стандартам через `docsearch` / `docinfo` **нельзя** — они видят только справку платформы; параметра `corpus` нет ни у одного инструмента сервера.
- Сервер необязательный. Если он не поднят, агент один раз сообщает об этом, работает по тем правилам, что остались встроенными, и пишет строку в раздел **Риски** итогового отчёта. Жёсткие гейты проверки (`verification-gates.md`) при этом работают по своим собственным правилам деградации.
- Контракт получения целиком — `content/rules/help-corpus-retrieval.md`.

Кроме проверки сигнатур, сервер закрывает **проверку платформенных механизмов**: перед самописной реализацией специализированной возможности (криптография, СЛАУ и численные методы, анализ данных, система взаимодействия и боты, шина/очереди сообщений, полнотекстовый поиск, регулярные выражения и т.п.) агент обязан спросить справку — есть ли готовый механизм в платформе (`docsearch` по описанию → `docinfo` по найденным именам, плюс `ssl_search` для БСП). Память модели не считается доказательством отсутствия механизма (канон — `AGENTS.md → MCP Tool Calling → A.7`).

### `1c-code-check-mcp` — 1С:Напарник и ИТС

Доступ к коммерческому сервису 1С:Напарник в роли субагента + поиск по ИТС.

- **Анализ кода**: `check_1c_code` (синтаксис, логика, производительность), `review_1c_code` (стиль, стандарты ИТС, нейминг, структура), `rewrite_1c_code` / `modify_1c_code` (переписывание/целевые правки), `ask_1c_ai` (свободный диалог с сохранением контекста).
- **Документация и база знаний**: `search_1c_documentation` (документация под конкретную версию платформы), `its_help` → `fetch_its` (поиск по ИТС-стандартам с обязательным дочитыванием полной статьи), `diff_1c_documentation_versions` (диффы между версиями платформы), `config_help` (документация по конкретным конфигурациям — ERP, БП, ЗУП, УТ).

Для каждого из валидаторов `check_1c_code` и `review_1c_code` действует тот же лимит `FIX_MAX_RETRIES` после первого неуспешного вызова. Output AI-инструментов всегда перепроверяется через `syntaxcheck` + `check_1c_code` + `review_1c_code` перед сдачей кода.

### `edt-mcp` — живое рабочее пространство 1C:EDT (опционально)

Не входит в комплект MCP выше и ставится **внутрь самой EDT**: плагин [DitriXNew/EDT-MCP](https://github.com/DitriXNew/EDT-MCP), команда установки — `/install-edt-mcp` (или пункт EDT-MCP в `/installtools`). Появляется только в проектах, которые ведутся в EDT (`USE_EDT=true` в `.dev.env`), при запущенной EDT с открытым рабочим пространством.

- **Что даёт**: текущее состояние проверок EDT (`revalidate_objects`, `get_project_errors`, `get_problem_summary`, `apply_quick_fix`), точные ссылки и переходы (`find_references`, `go_to_definition`, `get_content_assist`), работа с метаданными и модулями в EDT-формате (`create_metadata`, `modify_metadata`, `write_module_source`, `adopt_metadata_object`), снимки форм, обновление ИБ (`update_database`), отладка и профилирование, git с привязкой «ветка ↔ ИБ».
- **Чего не заменяет**: индексный поиск, impact-анализ, справку платформы, БСП, ИТС, шаблоны, память проекта и BSL-валидаторы — это по-прежнему комплект MCP выше.
- Правила работы — `content/rules/edt-workflow.md`, каталог инструментов и маршрутизация — `content/skills/mcp-1c-tools/docs/edt-mcp.md` (актуализировано под `EDT-MCP 2.33.0`: адресация `fqn + moduleType`, блочный `write_module_source` с `expectedHash`, `launch`, `import_existing_project`, `Allowed roots`, `stdio`, 6 ресурсов `skill://`, фильтры `get_tool_guide`, `get_form_screenshot` без JVM-флага в Windows EDT 2027.1). Деструктивные операции (`delete_metadata`, `rename_metadata_object`, `delete_project`, `delete_infobase`, `update_database`, смена типа через `modify_metadata`) по умолчанию требуют подтверждения — правила запрещают отключать это за пользователя.
- Совместимость на Windows (см. [`content/commands/install-edt-mcp.md`](content/commands/install-edt-mcp.md)): плагин `2.30.1` прошёл `/check-edt` в EDT `2026.2.2+21`; в `2026.1.3+25` установка через `p2` вернула код `13`. При этом импорт со сборкой, проверка и экспорт через `1cedtcli` работают в обеих версиях EDT.

## OfficeCLI — работа с офисными документами (опционально)

[OfficeCLI](https://github.com/iOfficeAI/OfficeCLI) создаёт, читает и редактирует `.docx`, `.xlsx` и `.pptx` без Microsoft Office. Установка для Windows, macOS и Linux — через [`/install-officecli`](content/commands/install-officecli.md) или пункт **10** в `/installtools`. Команда `/install-officecli status` только проверяет наличие и версию. Нативный установщик также добавляет навык OfficeCLI для обнаруженных AI-клиентов; подключение MCP для работы через CLI не требуется.

## Проектирование форм, ревью и передача аналитику

### Дизайн форм 1С на трёх примерах

Навык `1c-form-design` лучше всего использовать с DSH. Он помогает проверить, с какого поля начинается ввод документа, какие значения попадают в итог отчёта и как читается таблица при переходе на следующий лист.

**Установка в новом проекте.** Откройте проект в сборке DSH для 1С и введите `/rules1c deploy`.

**Управляемая форма — ввод приходной накладной.** Раньше при создании документа курсор попадал в поле «Дата», где уже стояла дата с временем 0:00:00. После правки можно сразу вводить контрагента. Дата без времени стоит рядом с номером.

| До | После |
| --- | --- |
| ![При открытии накладной выделена дата с временем](docs/images/1c-form-design/form-before.png) | ![Курсор в поле «Контрагент», номер и дата в одной строке](docs/images/1c-form-design/form-after.png) |

**Отчёт СКД — премии сотрудников.** За февраль 2014 года отчёт показывал в строке «Итого» сразу три значения — 61 месяц стажа, 15 % премии и сумму премии. После правки в этой строке осталась только сумма премий за месяц — 13 800,00.

| До | После |
| --- | --- |
| ![В нижней строке стоят стаж, процент и сумма премии](docs/images/1c-form-design/report-before.png) | ![В нижней строке заполнена только сумма премии — 13 800,00](docs/images/1c-form-design/report-after.png) |

**Печатная форма MXL — вторая страница накладной.** В накладной на 30 строк второй лист начинался с позиции 29. Чтобы отличить цену от суммы, приходилось возвращаться на первый лист. После правки названия колонок повторяются. Ниже — фрагменты второй страницы двух PDF, сохранённых из 1С для одной накладной.

| До | После |
| --- | --- |
| ![Второй лист начинается с товара в строке 29](docs/images/1c-form-design/print-before.png) | ![Над строкой 29 повторяются заголовки, включая «Цена, руб.» и «Сумма, руб.»](docs/images/1c-form-design/print-after.png) |

### Два прохода ревью BSL и запросов СКД

При ревью кода BSL и запросов наборов данных СКД правила задают два прохода за одну проверку ([`content/rules/review-bsl-dcs.md`](content/rules/review-bsl-dcs.md), подключается из [`tooling-playbooks.md`](content/rules/tooling-playbooks.md) и [`code-reviewer.md`](content/agents/code-reviewer.md); атрибуция — [`NOTICE.md`](content/skills/1c-platform-help/NOTICE.md)). Оба прохода выполняет текущий ревьюер — головной агент или `1c-code-reviewer` (если ревьюер включён по `content/rules/subagents.md → Reviewer model gate`; при делегировании в промпт ревьюера передаются доступные требования задачи). Если требования переданы, ревьюер фиксирует ожидаемый результат и запрещённые эффекты до чтения diff и не выводит требования из реализации; неподтверждённые риски и нужные проверки выносятся отдельно. Оба прохода работают по одной ревизии исходников и делят общий бюджет валидаторов:

1. **Аудитор** — для каждого кандидата в замечания фиксирует изменённую строку или поле набора данных, входные данные или настройку отчёта, которые запускают проблему, и проверяемое последствие. В модуле BSL проходит по затронутым вызывающим процедурам и веткам ошибок; в отчёте СКД разбирает набор данных вместе с затронутым вариантом настроек.
2. **Критик** — пытается опровергнуть каждого кандидата по окружающему коду или схеме: ищет защитную проверку у вызывающей стороны, явное сопоставление полей, обязательный параметр или предварительную свёртку. В итог попадают только замечания с доказанным последствием; опровергнутые снимают, а неподтверждённые существенные риски выносят в открытые вопросы с указанием конкретной проверки. Действующие правила серьёзности и уверенности сохраняются.

Для запросов наборов данных СКД дополнительно действует чек-лист:

- **Псевдонимы и пути к данным.** Изменённые псевдонимы колонок запроса прослеживают через поля набора данных и пути к данным до выбранных полей, отборов, группировок и выражений ресурсов затронутого варианта (с учётом вычисляемых полей и явных сопоставлений). Например, если переименовали колонку запроса, агент сначала проверяет источник поля набора и его публичный путь к данным — и только при разрыве цепочки фиксирует сломанный вариант и поле.
- **Параметры и необязательные фрагменты.** Параметры и необязательные фрагменты запроса проверяют при включённом и при очищенном отборе — определяют, какие строки должны остаться в обоих состояниях, включая несовпавшие строки внешнего соединения.
- **Гранулярность соединений.** Проверяют детализацию строк по обеим сторонам соединения: прослеживают одну исходную строку с двумя совпавшими детальными строками через группировки и итоги, чтобы ресурс не задвоился.
- **Разыменование составных ссылок.** Определяют возможные типы составной ссылки и какие вложенные поля реально использует вариант. Предполагаемое замедление не выдают за подтверждённый дефект, пока его не подтвердят фактическим запросом или замером.

### Макеты управляемых форм: «Такси» и «Версия 8.5»

При проектировании управляемой формы или подготовке ТЗ агент опирается на `content/rules/forms-add.md → Interface mode and mockups` (маршрутизация из [`forms.md`](content/rules/forms.md) и [`analytic.md`](content/agents/analytic.md); атрибуция — [`NOTICE.md`](content/skills/1c-platform-help/NOTICE.md)).

Целевой клиент и режим интерфейса определяют по настройкам проекта и аналогичной управляемой форме: платформа 8.5 может работать и с интерфейсом «Такси». Если на переходный период конфигурация поддерживает оба режима — «Такси» и «Версию 8.5», — оба явно фиксируют в спецификации и проверяют одно и то же действие пользователя в каждом режиме. Свойства, зависящие от версии платформы и режимов совместимости, сверяют по [`platform-versions.md`](content/rules/platform-versions.md).

Различия раскладки по режимам:

- **«Такси»** — сохраняют стандартный порядок команд для этого вида формы; частые действия оставляют видимыми при целевой ширине, а строковые действия размещают в командной панели таблицы.
- **«Версия 8.5»** — группируют команды по назначению и переиспользуют стандартные команды; на форме документа завершающие действия вроде «Записать и закрыть» выносят в нижнюю командную панель, а общие действия формы вроде «Перечитать» оставляют в верхней ([методические рекомендации 1С по интерфейсу 8.5](https://its.1c.ru/db/content/metod8dev/src/developers/platform/metod/i8106028.htm)).

**Как задать макет в спецификации.** На схеме показывают группы полей, таблицу и командные панели с их видимыми заголовками; для существующей формы берут текущую раскладку и помечают изменения (например, `[+]`). Рядом со схемой дают список затронутых элементов: заголовок, расположение, действие пользователя и ожидаемый результат.

Пример макета для доработки формы документа при поддержке обоих режимов:

```text
Режимы интерфейса: «Такси», «Версия 8.5» (переходный период)

[Такси]
Верхняя командная панель: [Провести и закрыть] [Записать] [Провести] [Перечитать] ...
Шапка: [Номер] [Дата] | [Контрагент] | [+] [Приоритет обработки]
Таблица «Товары» — командная панель: [Добавить] [Подобрать] [+] [Заполнить цены по соглашению]
Таблица «Товары»: Номенклатура | Количество | Цена | Сумма

[Версия 8.5]
Верхняя командная панель: [Перечитать] [Ещё]
Шапка: [Номер] [Дата] | [Контрагент] | [+] [Приоритет обработки]
Таблица «Товары» — командная панель: [Добавить] [Подобрать] [+] [Заполнить цены по соглашению]
Таблица «Товары»: Номенклатура | Количество | Цена | Сумма
Нижняя командная панель: [Записать и закрыть] [Провести] [Записать]
```

| Элемент | Расположение | Действие пользователя | Ожидаемый результат |
|---|---|---|---|
| Поле «Приоритет обработки» `[+]` | Группа шапки | Выбрать значение и записать документ | Значение сохраняется в документе и отображается при повторном открытии |
| Кнопка «Заполнить цены по соглашению» `[+]` | Командная панель таблицы «Товары» | Нажать кнопку при заполненном контрагенте | Цены в строках таблицы заполняются по действующему соглашению; при пустом контрагенте форма выводит предупреждение |
| Команды записи и «Перечитать» | «Такси»: верхняя панель; «Версия 8.5»: «Перечитать» вверху, «Записать и закрыть» внизу | Выполнить запись и перечитывание формы в обоих режимах | Доступны стандартные команды без дублей, данные сохраняются и перечитываются одинаково |

**Как использовать макет в приёмке.** Согласованный макет служит эталоном: реализованную форму сверяют с ним в каждом поддерживаемом режиме («Такси» и/или «Версия 8.5») — проверяют расположение групп и командных панелей и выполняют те же действия пользователя. Фактические наблюдения при запуске в ИБ записывают отдельно от планового макета. При передаче доработки аналитику через `/analyst-doc` в описании изменённой формы ссылаются на этот согласованный макет.

### Передача доработки аналитику: `/analyst-doc`

Команда [`/analyst-doc [задача или изменение]`](content/commands/analyst-doc.md) готовит функциональную передачу (handoff) аналитику для приёмки завершённой доработки (атрибуция — [`NOTICE.md`](content/skills/1c-platform-help/NOTICE.md)). Агент читает согласованные требования и сверяет их с поставленным изменением и результатами проверок. В документ попадает только пользовательское поведение, которое реально вошло в поставку (или в указанную ревизию на проверке).

Документ пишется на русском языке с заголовками интерфейса, которые видит пользователь, в фиксированном порядке:

1. **Бизнес-задача и изменение процесса** — какую задачу решает доработка и что изменилось в работе пользователя.
2. **Область изменений и расхождения** — затронутые экраны, границы изменений и отклонения от согласованных требований; для изменённой формы указывают ссылку на согласованный макет.
3. **Сценарий приёмки** — роль, исходные данные, настройки и таблица с колонками «Действие», «Ожидаемый результат» и пустой колонкой «Отметка» (сначала основной сценарий, затем значимые граничные случаи или отказ).
4. **Ограничения и диагностика** — известные ограничения и перечень данных, которые нужно собрать, если фактический результат разойдётся с ожидаемым (например, вариант отчёта, отборы и период).

Агент сохраняет документ по пути, указанному в задаче; если запрошен файл без имени — кладёт `analyst-doc.md` рядом со спецификацией изменения. Уже выполненные проверки отделяют от шагов, которые предстоит пройти принимающему.

**Установка в проект и DSH.** Команда входит в каталог `content/commands/` и раскладывается установщиком при `init` / `update` под каждый активный инструмент. Для **DSH** (`adapters/dsh.yaml`) проверена установка в `.dsh/commands-1c/analyst-doc.md` — в тот же каталог, куда попадают остальные сценарии команд DSH.

## Режим аналитика 1С

Пакет `1c-analyst` нужен аналитику и консультанту 1С, которые пишут документы, а не код. Агент разбирает встречу, описывает процесс, готовит ТЗ, инструкцию и чек-лист приёмки. Каждый объект, реквизит и право он сверяет с реальной конфигурацией, а в тексте отделяет факты от предположений и открытых вопросов. Код BSL и метаданные в этом режиме не правятся: выгрузка 1С для аналитика только для чтения.

| Команда | Что делает |
|---|---|
| `/analyst-init` | создаёт папку проекта аналитика: `CASES.md`, `raw/`, `wiki/`, `adr/`, `specs/`, `deliverables/` |
| `/interview` | разбирает транскрипт, протокол или письма: факты с цитатами, гипотезы, пробелы, вопросы заказчику, риски |
| `/process` | описывает процесс «как есть» и «как будет», связывает шаги с ролями и объектами 1С, рисует схему Mermaid или HTML/SVG |
| `/tz` | готовит ЧТЗ, ТЗ или PRD со сверкой метаданных, прав и СКД и 2–3 вариантами решения |
| `/manual` | пишет инструкцию пользователя или регламент по реальным формам, кнопкам и ролям |
| `/acceptance` | составляет ручной чек-лист функциональной приёмки |
| `/humanize` | убирает из русского текста канцелярит и машинные штампы, не трогая факты и термины 1С |
| `/export-doc` | собирает пакет для заказчика: `.docx`, самодостаточный HTML со схемами или черновик Confluence после подтверждения |

Установка: `install.ps1 packs add -Packs 1c-analyst` или команда [`/install-packs`](content/commands/install-packs.md). Правила роли лежат в `analyst-contract`, навыки — `1c-analyst-*`. Для работы с 1С:СППР есть навык `1c-analyst-sppr` (только чтение, нужен подключённый MCP СППР). Для сверки метаданных нужен граф метаданных или локальная выгрузка XML/EDT.

Удобнее всего работать в [DSH](https://vibecoding1c.ru/harnesses): граф метаданных, память проекта, Jira и Confluence и маскировка персональных данных там уже настроены.

В пакет входят сторонние навыки под MIT: [`diagram-design`](https://github.com/cathrynlavery/diagram-design) (HTML/SVG-схемы) и [`humanizer-ru`](https://github.com/comol/Humanizer_RU) (редактура русского текста). Структура папки проекта и разбор интервью опираются на приёмы [Romandredan/1c-analyst-bootstrap](https://github.com/Romandredan/1c-analyst-bootstrap) и [Romandredan/1c-analyst-workplace](https://github.com/Romandredan/1c-analyst-workplace). Авторство и лицензии — в [`content/packs/1c-analyst/NOTICE.md`](content/packs/1c-analyst/NOTICE.md).

## Пакет обменов 1С (`data-exchange`)

Необязательный подключаемый пакет `data-exchange` помогает диагностировать и разбирать обмены 1С по фактам. Входная точка — [`exchange-kd-patterns.md`](content/packs/data-exchange/rules/exchange-kd-patterns.md): она разделяет регистрацию изменений на узле, правила КД 2.0, формат EnterpriseData и работу менеджера КД 3.1 (перегенерация относится к собственному менеджеру, а доработка типового идёт через расширение конфигурации). По конкретной жалобе подключаются четыре узких правила из [`content/packs/data-exchange/rules/`](content/packs/data-exchange/rules):

- [`exchange-kd2-trace.md`](content/packs/data-exchange/rules/exchange-kd2-trace.md) — прослеживает пропавшее значение в КД 2.0 от выгрузки до записи с различением XML-обработчиков и модулей обработок плана обмена (`<ПланОбмена>_Выгрузка` / `<ПланОбмена>_Загрузка`, проверено на БСП 3.1.12.381).
- [`exchange-ed-trace.md`](content/packs/data-exchange/rules/exchange-ed-trace.md) — разделяет отправку и получение EnterpriseData, проверку версий XDTO и выбор модуля менеджера КД 3.1.
- [`exchange-registration-trace.md`](content/packs/data-exchange/rules/exchange-registration-trace.md) — отличает сбой регистрации изменений на узле плана обмена от ошибки загрузки.
- [`exchange-delivery-reconcile.md`](content/packs/data-exchange/rules/exchange-delivery-reconcile.md) — разделяет доставку сообщения, прикладную очередь обработки и факт записи в 1С (отличает повторную доставку от попытки воркера, отдельного сообщения и дубля записи; не путает очередь обработки с `ПланОбмена`, а прикладные BSL-правила вроде RDV-MI — с XML КД2), а при расхождениях после обмена или обрыве загрузки выполняет сверку только чтением по ключам, дублям, моменту выборки, сопоставимым полям с учётом преобразований и заполнения по умолчанию и строгим правилам контрольных сумм.

При нехватке данных агент запрашивает конкретный обезличенный фрагмент обмена. Границы пакета — диагностика по фактам и средствам KD20 0.8.0; разработка правил ограничена КД2, полная поддержка КД3 в MCP и плагине не заявлена.

Установка: `install.ps1 packs add -Packs data-exchange` или команда [`/install-packs`](content/commands/install-packs.md) (самостоятельная установка правил проверена для DSH и Cursor). Правила лучше всего использовать с [DSH](https://vibecoding1c.ru/harnesses).

## Сценарии гейтов: правило утверждает только то, что проверяет

Жёсткие гейты `AGENTS.md` зарегистрированы в `tools/tests/gate-scenarios.json` вместе с приёмочными сценариями, которые их проверяют: задача по-русски, ожидаемая цепочка MCP-вызовов с аргументами, запрещённые вызовы, порядок «MCP раньше нативного инструмента», класс ответа (`ok` / `refused`) и критерий оценки. `tools/validate-rules.ps1` проверяет реестр против `AGENTS.md` и корпуса: заголовок гейта должен существовать в `AGENTS.md`, у каждого гейта должен быть хотя бы один сценарий, каждый сценарий должен ссылаться на известный гейт, а каждый инструмент из цепочки должен быть описан в каком-нибудь скилле. Гейт без сценария — ошибка валидации: либо добавляется сценарий, либо гейт снимается.

Правка правила, которая меняет поведение агента, начинается со сценария, а не с текста. Сначала записывается сценарий, воспроизводящий нежелательное поведение, и прогоняется на текущем своде — он должен упасть; потом правится правило, и тот же сценарий прогоняется снова. Если правка касается гейта, сценарий добавляется в корпус; если нет — тот же приём проводится в отдельной чистой сессии, а провал до правки записывается в `tools/rules-rationale.md`. Сценарий, который проходит и до правки, ничего не доказывает: либо правило уже работает, либо сценарий не воспроизводит проблему. Приём взят из `writing-skills` в [obra/superpowers](https://github.com/obra/superpowers); в проектах ту же роль играет строка `Check` в записях `/evolve`.

`tools/render-gate-evals.ps1` превращает корпус в самодостаточный eval-плагин Claude Code (по умолчанию в `tools/tests/evals`). `claude plugin eval` запускает каждый кейс в пустой песочнице, где не загружаются ни `CLAUDE.md` / `AGENTS.md`, ни `.mcp.json` проекта. Поэтому рендерер ставит свод правил через `install.ps1` в `workspace/`, копирует его в песочницу скриптом `scaffold.sh`, передаёт `AGENTS.md` через `append_system_prompt` и объявляет MCP-серверы в самом плагине: их инструменты называются `mcp__plugin_gates_<сервер>__<инструмент>`. Установленные агенты, skills и команды свода тоже становятся компонентами плагина, иначе прогон их не увидит. Граф, индекс кода, синтаксис, Напарник и память заменены агентными заглушками из `tools/tests/eval-mocks/` — сохранённый `tools/list` настоящего сервера плюс инструкция, изображающая типовую УТ 11.5. Это делает прогон повторяемым и не пишет в настоящую память проекта. Исходники для сценариев правки кода лежат в `tools/tests/eval-fixtures/`: `common/` попадает в каждый кейс, `<ID сценария>/` накладывается поверх для одного кейса; все заглушки описывают одну и ту же конфигурацию (ERP 2.5 с этими модулями) через `tools/tests/eval-mocks/_world.md`, поэтому граф, индекс кода и файлы не противоречат друг другу. Справка платформы и БСП идут в живые серверы. Провайдеры памяти из `opt_in_servers` доступны только кейсам, которые их называют. Поле сценария `mocks` сужает инструменты сервера (`tools`), превращает вызов в отказ (`errors`) или в фиксированный ответ (`answers`); `env` записывает в `.dev.env` значения из условия задачи; `fixtures` добавляет наборы файлов из `tools/tests/eval-fixtures/sets/`. Команда запуска печатается после рендера: `claude plugin eval tools/tests/evals --eval-dir cases --scaffold --allow-real-servers --trust-plugin --allow-tools Write Edit "mcp__plugin_gates_1C-docs-mcp__*" "mcp__plugin_gates_1c-ssl-mcp__*"`. На Windows песочницы для shell нет, поэтому набор не выдаёт Bash / PowerShell, и сценарии, которым нужен shell, честнее гонять под WSL2. Корпус — единственный источник правды; сгенерированные кейсы не редактируются вручную. Сценарий может задать `max_turns`, шаг цепочки — `max` (сколько раз вызов допустим); LLM-судья оценивает финальный ответ, а какие инструменты вызывались и в каком порядке, проверяют структурные грейдеры; проверка `before_native_search` принимает ответ одного MCP и проверяет порядок, когда агент также использует `Read`, `Grep` или `Glob` для поиска по исходникам. Чтение правил и `.dev.env` разрешено до поиска. Поле `order` требует оба вызова в заданном порядке. Ограничения стенда: фикстуры — частичная выгрузка без XML метаданных, поэтому сценарии мутации метаданных упираются в отсутствие файлов; встроенного браузера и shell в прогоне нет; оценка LLM-судьи — ориентир, спорные случаи сверяются по трассе (`--keep-temp`). CI рендерит корпус на каждом push и проверяет порядок поиска в S001–S003 на тестовых трассах; сами кейсы гоняются вручную перед релизом (полный прогон 46 кейсов — около $20).

Перед выпуском свода запустите `tools/validate-rules.ps1 -Release -StandardsDir <каталог тел стандартов>` и сохраните вывод вместе с результатами релизных проверок. Путь можно задать через `ONEC_STANDARDS_DIR`. Релизный режим сверяет заголовки всех стандартов и выводит Git-ревизию корпуса. При отсутствии корпуса или локальных изменениях его файлов проверка завершается ошибкой.

`tools/validate-rules.ps1` сверяет маркированные `claim:` утверждения README с файлами репозитория: число и список адаптеров — с `adapters/*.yaml`, число субагентов — с `content/agents/*.md`. Маркер без машинной привязки, расхождение числа или списка останавливают CI; немаркированный текст не проверяется.

`tools/validate-rules.ps1` также держит бюджеты загрузки: `AGENTS.md` — не больше 11 КиБ, одно правило — не больше 40 КиБ, быстрый фикс BSL с известной процедурой — до 60 КиБ, с поиском процедуры через MCP — до 80 КиБ, типовой набор full-cycle задачи на BSL — до 124 КиБ, стартовый контекст субагента (`AGENTS.md` + `subagent-core.md` + его промпт) — не больше 28 КиБ. Описания во frontmatter тоже попадают в каждую сессию (хосты перечисляют skills и агентов, Cursor — ещё и правила), поэтому они ограничены: skill — 300 байт, агент и правило — 250 байт. Описание правила или skill говорит, когда его загружать, и перечисляет темы; пересказ процедуры или самого правила туда не пишется — модель выполняет пересказ вместо тела. Рост любого из бюджетов — осознанное решение, а не дрейф. Служебные команды (установка, обновление, переключатели режимов, а также `analyst-doc`, `ponytail-review` и `sdlc`; команда `resume` оставлена доступной модели) помечены `userOnly: true`: в Claude Code адаптер превращает это в `disable-model-invocation`, их описания не занимают контекст модели, и вызываются они только вручную через `/`. Наблюдения, из которых выросли отдельные правила, лежат в `tools/rules-rationale.md` и в контекст агента не попадают.

## OpenSpec

Установщик безусловно разворачивает OpenSpec-воркспейс (`openspec/`) с режимом «не перезаписывать существующее». Слэш-команды `/opsx:propose`, `/opsx:apply`, `/opsx:archive`, `/opsx:explore`, `/opsx:sync`, `/opsx:update` разворачиваются автоматически для каждого активного инструмента из набора `cursor`, `claude-code`, `codex`, `opencode`, `kilocode` (бандлы — в `content/openspec-bundle/<tool>/`). Особенность Claude Code: на пяти командах `opsx/*` (`apply`, `archive`, `explore`, `propose`, `update`) стоит `disable-model-invocation: true` — их запускает только пользователь; `/opsx:sync` и навыки `openspec-*` остаются доступны модели, поэтому `/opsx:archive` с выбором «Sync now» вызывает `/opsx:sync` сам. Особенность Codex: его бандл содержит только SKILL-пакеты OpenSpec (`.agents/skills/openspec-*`), без слэш-команд — workflow вызывается через скиллы напрямую. Для `kimi`, `qwen`, `command-code`, `cline`, `zcode`, `mimocode`, `pi`, `dsh` и `other` тулз-специфичного OpenSpec-бандла нет — работайте напрямую с `openspec/specs/` и `openspec/changes/` (или через установленные OpenSpec skills, где они есть). Подробности — в [`openspec/README.md`](openspec/README.md).

## Ссылки

- [vibecoding1c.ru](https://vibecoding1c.ru/) — портал по вайбкодингу для 1С: курсы, бенчмарк моделей, статьи, продукты для разработки 1С с ИИ.
- [vibecoding1c.ru/mcp_server](https://vibecoding1c.ru/mcp_server) — пакет MCP-серверов для 1С, под который заточены правила и плейбуки этого репозитория.
- [vibecoding1c.ru/harnesses](https://vibecoding1c.ru/harnesses) — сборки DSH и Pi для 1С; в DSH правила работают лучше всего.
- [Telegram-канал «IT Does Matter»](https://t.me/comol_it_does_matter) — обсуждение вайбкодинга для 1С, MCP, ИИ-агентов, практик и обновлений.

## Лицензия

Никакой лицензии, берите и используйте как хотите
