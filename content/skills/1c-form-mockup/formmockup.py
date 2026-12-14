"""Compare an exported managed form or package existing visual artifacts."""
from __future__ import annotations

import argparse
from pathlib import Path
import shutil
import sys
from urllib.parse import quote

from fmlib import DICTIONARY_PATH, SCHEMA_PATH
from fmlib.dictionary import load_dictionary
from fmlib.importer import ImportFailure, import_form
from fmlib.model import BLOCKING_CODES, ModelLoadError, check, load_model
from fmlib.reconcile import reconcile, report
from fmlib.schema import SchemaValidator, format_path
from fmlib.tables import elements_table


def validated(model, path):
    validator = SchemaValidator.from_file(SCHEMA_PATH)
    errors = [i for i in check(model, validator) if i.code in BLOCKING_CODES]
    if errors:
        raise ValueError(f"{path}\n" + "\n".join(
            f"{format_path(i.path)} — {i.message} [{i.code}]" for i in errors))
    return model


def compare(args):
    expected = validated(load_model(args.mockup), args.mockup)
    actual, details = import_form(args.form.resolve())
    if details.unknown or details.misplaced or details.skipped or details.missing:
        print("\n".join(details.lines()), file=sys.stderr)
    dictionary = load_dictionary(DICTIONARY_PATH)
    result = reconcile(expected, validated(actual, args.form), dictionary)
    for warning in result.diff.warnings:
        print(f"Сравнение: {warning}", file=sys.stderr)
    print(report(result, dictionary), end="")
    return 1 if result.changes else 0


def package(args):
    files = [args.html, *args.png]
    lines = ["# Макет формы", "", f"[Открыть HTML]({quote(args.html.name)})", ""]
    if args.html.suffix.lower() not in (".html", ".htm") or not args.html.stat().st_size:
        raise ValueError(f"Нужен непустой HTML-файл — {args.html}")
    for i, path in enumerate(args.png, 1):
        with path.open("rb") as image:
            if path.suffix.lower() != ".png" or image.read(8) != b"\x89PNG\r\n\x1a\n":
                raise ValueError(f"Ожидался снимок PNG — {path}")
        lines.extend([f"![Снимок {i}]({quote(path.name)})", ""])
    if args.model:
        model = validated(load_model(args.model), args.model)
        files.append(args.model)
        lines.extend([f"[Модель JSON]({quote(args.model.name)})", "", "## Элементы формы", "",
                      elements_table(model, load_dictionary(DICTIONARY_PATH))])
    if len({p.name.casefold() for p in files + [Path("tz.md")]}) != len(files) + 1:
        raise ValueError("Имена файлов в пакете должны быть уникальны")
    for path in files:
        if not path.is_file():
            raise ValueError(f"Нет файла — {path}")
    # Refuse existing destinations, including links to another directory.
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.mkdir()
    created = []
    try:
        for path in files:
            target = args.out / path.name
            with path.open("rb") as src, target.open("xb") as dst:
                created.append(target)
                shutil.copyfileobj(src, dst)
        index = args.out / "tz.md"
        with index.open("x", encoding="utf-8") as dst:
            created.append(index)
            dst.write("\n".join(lines))
    except OSError:
        for path in created:
            path.unlink(missing_ok=True)
        args.out.rmdir()
        raise
    print(args.out / "tz.md")
    return 0


def main():
    parser = argparse.ArgumentParser(description="Сверка формы и сборка пакета ТЗ")
    commands = parser.add_subparsers(required=True)
    diff = commands.add_parser("compare", help="сверить JSON-макет с формой")
    diff.add_argument("mockup", type=Path, help="модель JSON")
    diff.add_argument("form", type=Path, help="Form.form (EDT) или Form.xml (Конфигуратор)")
    diff.set_defaults(run=compare)
    tz = commands.add_parser("tz", help="собрать раздел ТЗ из HTML и PNG")
    tz.add_argument("html", type=Path)
    tz.add_argument("png", type=Path, nargs="+")
    tz.add_argument("-o", "--out", required=True, type=Path, help="новый каталог")
    tz.add_argument("--model", type=Path, help="добавить JSON и таблицу элементов")
    tz.set_defaults(run=package)
    args = parser.parse_args()
    try:
        return args.run(args)
    except (ImportFailure, ModelLoadError, OSError, ValueError) as error:
        print(f"Ошибка — {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
