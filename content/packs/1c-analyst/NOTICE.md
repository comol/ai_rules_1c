# Уведомления о сторонних компонентах пакета `1c-analyst`

Пакет «Режим аналитика 1С» состоит из авторских материалов `ai_rules_1c` и открытых компонентов под лицензией MIT. Ниже перечислено, что взято, откуда и что изменено.

## Вендоренные навыки

| Навык | Источник | Версия | Правообладатель | Локальные изменения |
|---|---|---|---|---|
| `skills/diagram-design/` | https://github.com/cathrynlavery/diagram-design | 2.6 (`metadata.version` в `SKILL.md`) | Copyright (c) 2025 Cathryn Lavery | В `SKILL.md` сокращено поле `description` (лимит каталога навыков 200 символов). Остальные файлы без изменений. Копия лицензии — `skills/diagram-design/LICENSE`. |
| `skills/humanizer-ru/` | https://github.com/comol/Humanizer_RU | 0.3.0, коммит `19186272a14488843d6d9a02115ced557957ed59` | Copyright (c) 2026 comol | В `SKILL.md` сокращено поле `description` (добавлены термины 1С), удалён ключ `compatibility`. Остальные файлы без изменений. Копия лицензии — `skills/humanizer-ru/LICENSE`, авторы исходных навыков — `skills/humanizer-ru/THIRD_PARTY_NOTICES.md`. |

`Humanizer_RU` объединяет приёмы четырёх проектов под MIT:

- Copyright (c) 2026 Serge Shima — https://github.com/smixs/humanizer-ru
- Copyright (c) 2026 Vladimir — https://github.com/Vladimir-Human/humanizer-ru
- Copyright (c) 2026 Ilya Utov — https://github.com/ilyautov/humanizer-ru
- Copyright (c) 2026 Rodion Scryabin (beaverbeard) — https://github.com/beaverbeard/chukovsky

## Адаптированные приёмы

Код и тексты этих проектов не копировались; заимствованы структура и приём работы.

| Источник | Правообладатель | Что адаптировано |
|---|---|---|
| https://github.com/Romandredan/1c-analyst-bootstrap (MIT) | Copyright (c) 2026 Roman Danilov | Структура папки проекта аналитика (`CASES.md`, `raw/`, `wiki/`, `adr/`, `deliverables/`) в `skills/1c-analyst-interview/assets/project-template/` и команде `/analyst-init` |
| https://github.com/Romandredan/1c-analyst-workplace v0.3.1 (MIT) | Copyright (c) 2026 Roman Danilov | Разбор интервью на «Факты с цитатой / Гипотезы / Пробелы и вопросы / Риски» в `skills/1c-analyst-interview/` и разведение пакетов выдачи в `skills/1c-analyst-export/` |
| https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f | Andrej Karpathy | Идея слоёв `raw/` и `wiki/` (`index.md`, `log.md`) в шаблоне проекта |
| https://github.com/vandalsvq/edt1c-ai-template (`435dc3f3`, MIT) | Copyright (c) 2026 vandalsvq (Alex Aniskov) | Чек-лист согласованности блока метаданных (уникальность имён, целостность ссылок, статусы vs выгрузка, числовые ресурсы и источники полей движений) и порядок таблицы объектов/матрицы движений в `skills/1c-analyst-tz/` (код и утилита `metadata-block` не копировались) |

## Лицензия MIT

Текст ниже относится ко всем перечисленным MIT-компонентам с их строками об авторских правах:

- Copyright (c) 2025 Cathryn Lavery
- Copyright (c) 2026 comol
- Copyright (c) 2026 Serge Shima
- Copyright (c) 2026 Vladimir
- Copyright (c) 2026 Ilya Utov
- Copyright (c) 2026 Rodion Scryabin
- Copyright (c) 2026 Roman Danilov
- Copyright (c) 2026 vandalsvq (Alex Aniskov)

```text
MIT License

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
```
