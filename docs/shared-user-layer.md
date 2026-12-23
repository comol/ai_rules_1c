# Единый пользовательский слой `~/.agents`

Этот документ описывает необязательную ручную схему для пользователей, которые запускают несколько агентов через BB / DSH / Grok Build / Codex / Claude Code / Cursor / OpenCode и хотят один источник правды для пользовательских навыков, правил, команд и ролей. Штатный установщик `1c-rules` остаётся **проектным**; он ничего не пишет в домашний профиль и не управляет этим слоем.

## Раскладка

| Путь | Роль |
|---|---|
| `~/.agents/skills/` | канон пользовательских навыков (каталоги с `SKILL.md`) |
| `~/.agents/rules/` | канон on-demand правил (совместимый с Cursor `.mdc`) |
| `~/.agents/commands/` | канон команд |
| `~/.agents/agents/` | канон ролей субагентов |
| `~/.agents/AGENTS.md` | канон глобальных always-on инструкций |
| `~/.agents/sources/` | исходники для wrapper-навыков вне корня `skills/` |

## Точки входа харнесов

- BB: `~/.bb/skills/<name>` — junction на `~/.agents/skills/<name>`; `~/.bb/AGENTS.md` — hardlink на `~/.agents/AGENTS.md`.
- Cursor / Grok Build: `~/.cursor/skills/<name>` — junction на канон; `~/.cursor/{rules,commands,agents}` — junction-каталоги на `~/.agents/*`.
- Claude Code: `~/.claude/skills/<name>` — junction; `~/.claude/CLAUDE.md` — hardlink на `~/.agents/AGENTS.md`.
- OpenCode: `~/.config/opencode/skills/<name>` — junction.
- Grok CLI и DSH читают `~/.agents/skills` как native skill root; дублирующие `~/.grok/skills` и `~/.cursor/skills-cursor` не нужны.
- Codex читает `~/.codex/AGENTS.md` (hardlink на канон) и платформенные `~/.codex/skills/.system`.

## Windows PowerShell 7 (пример)

```powershell
New-Item -ItemType Junction -Path "$env:USERPROFILE\.cursor\skills\my-skill" -Target "$env:USERPROFILE\.agents\skills\my-skill"
New-Item -ItemType HardLink -Path "$env:USERPROFILE\.bb\AGENTS.md" -Target "$env:USERPROFILE\.agents\AGENTS.md"
```

## Обслуживание

1. Новые и изменённые пользовательские навыки, правила, команды, роли и always-on блоки вносить только в `~/.agents`.
2. Не создавать вторые копии в каталогах харнесов: там уже ссылки на канон.
3. Отключите старый периодический sync из Cursor, иначе он перезапишет или удалит ссылки; проектные `.bb/skills` остаются проектным слоем.
4. Для hardlink-файлов (`AGENTS.md`, `CLAUDE.md`) используйте правку на месте: атомарная замена разрывает связь. Проверка: `(Get-Item <path>).LinkType -eq 'HardLink'` и одинаковый SHA-256 у всех копий.
5. После миграции сверьте числа навыков в каноне и харнессах, существование всех junction-целей и работу CLI (`codex --version`, `grok --version`, `dsh --version`).
