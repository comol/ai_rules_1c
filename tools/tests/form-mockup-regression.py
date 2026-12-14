"""Offline CLI checks. Pass the upstream v1.12.0 checkout to also test its EDT and Designer exports."""
from pathlib import Path
import base64
import json
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
SKILL = ROOT / "content/skills/1c-form-mockup"
FORMS = ROOT / "tools/tests/fixtures/epf-with-form/Obrabotka/Forms"


def run(code, *args):
    result = subprocess.run([sys.executable, "-B", "-X", "utf8", SKILL / "formmockup.py", *args],
                            encoding="utf-8", capture_output=True)
    assert result.returncode == code, (args, result.returncode, result.stdout, result.stderr)
    return result.stdout


def check_form(mockup, form, title):
    sys.path.insert(0, str(SKILL))
    from fmlib.importer import import_form
    model, _ = import_form(form)
    assert model["form"]["title"] == title
    mockup.write_text(json.dumps(model), encoding="utf-8")
    assert "Изменений нет" in run(0, "compare", mockup, form)
    model["form"]["title"] = "Заголовок по ТЗ"
    mockup.write_text(json.dumps(model), encoding="utf-8")
    report = run(1, "compare", mockup, form)
    assert title in report and "Заголовок по ТЗ" in report
    print(f"OK  {form.name} ({title}) 0/1")


def main(folder):
    mockup = folder / "mockup.json"
    first = FORMS / "MainForm/Ext/Form.xml"
    second = FORMS / "AuxForm/Ext/Form.xml"
    check_form(mockup, first, "Main form")
    model = json.loads(mockup.read_text(encoding="utf-8"))
    model["form"]["title"] = "Main form"
    mockup.write_text(json.dumps(model), encoding="utf-8")
    assert "Aux form" in run(1, "compare", mockup, second)
    mockup.write_text("{}", encoding="utf-8")
    run(2, "compare", mockup, first)
    model = SKILL / "examples/spisok-zakazov.json"
    run(2, "compare", model, mockup)
    if len(sys.argv) > 1:
        catalog = Path(sys.argv[1]).resolve() / "tools/form-mockup/tests/fixtures/import"
        check_form(mockup, catalog / "edt/Catalogs/_ДемоДоговоры/Forms/ФормаЭлемента/Form.form", "Договор")
        check_form(mockup, catalog / "designer/Catalogs/Партнеры/Forms/ФормаЭлемента/Ext/Form.xml", "Партнер")
    html, image, out = folder / "form.html", folder / "main (1).png", folder / "ТЗ"
    html.write_bytes(b"<html><body>Sample</body></html>")
    image.write_bytes(base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
    run(0, "tz", html, image, "-o", out, "--model", model)
    run(2, "tz", html, image, "-o", out)
    for path in [html, image, model]:
        assert (out / path.name).read_bytes() == path.read_bytes()
    section = (out / "tz.md").read_text(encoding="utf-8")
    assert "main%20%281%29.png" in section and "form.html" in section and "ОтборКонтрагент" in section
    run(2, "tz", html, image, image, "-o", folder / "duplicate")
    image.write_bytes(b"bad")
    run(2, "tz", html, image, "-o", folder / "invalid")
    assert not (folder / "invalid").exists()
    print("OK  tz, linked assets, table, collisions, invalid files")


if __name__ == "__main__":
    sys.dont_write_bytecode = True
    with tempfile.TemporaryDirectory() as work:
        main(Path(work))
