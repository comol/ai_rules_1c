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

    # DCS settings tables (edt1c-ai-template@435dc3f3): Filter, Order, Selection
    dcs_edt = folder / "dcs_edt/Form.form"
    dcs_edt.parent.mkdir(parents=True, exist_ok=True)
    dcs_edt.write_text("""<?xml version="1.0" encoding="UTF-8"?>
<form:Form xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:form="http://g5.1c.ru/v8/dt/form">
  <title><key>ru</key><value>Настройка СКД</value></title>
  <items xsi:type="form:Table">
    <name>Отбор</name><visible>true</visible><enabled>true</enabled>
    <dataPath xsi:type="form:DataPath"><segments>Компоновщик.Settings.Filter</segments></dataPath>
    <autoCommandBar><name>ОтборКоманднаяПанель</name><autoFill>true</autoFill></autoCommandBar>
  </items>
  <items xsi:type="form:Table">
    <name>Порядок</name><visible>true</visible><enabled>true</enabled>
    <dataPath xsi:type="form:DataPath"><segments>Компоновщик.Settings.Order</segments></dataPath>
    <autoCommandBar><name>ПорядокКоманднаяПанель</name><autoFill>true</autoFill></autoCommandBar>
  </items>
  <items xsi:type="form:Table">
    <name>Выбор</name><visible>true</visible><enabled>true</enabled>
    <dataPath xsi:type="form:DataPath"><segments>Компоновщик.Settings.Selection</segments></dataPath>
    <autoCommandBar><name>ВыборКоманднаяПанель</name><autoFill>true</autoFill></autoCommandBar>
  </items>
  <attributes>
    <name>Компоновщик</name><id>1</id>
    <valueType><types>DataCompositionSettingsComposer</types></valueType>
  </attributes>
</form:Form>""", encoding="utf-8")
    dcs_xml = folder / "dcs_designer/Ext/Form.xml"
    dcs_xml.parent.mkdir(parents=True, exist_ok=True)
    dcs_xml.write_text("""<?xml version="1.0" encoding="UTF-8"?>
<Form xmlns="http://v8.1c.ru/8.3/xcf/logform" xmlns:v8="http://v8.1c.ru/8.1/data/core"
      xmlns:dcsset="http://v8.1c.ru/8.1/data-composition-system/settings" version="2.20">
  <Title><v8:item><v8:lang>ru</v8:lang><v8:content>Настройка СКД</v8:content></v8:item></Title>
  <ChildItems>
    <Table name="Отбор" id="1">
      <DataPath>Компоновщик.Settings.Filter</DataPath>
      <AutoCommandBar name="ОтборКоманднаяПанель" id="2"/>
    </Table>
    <Table name="Порядок" id="3">
      <DataPath>Компоновщик.Settings.Order</DataPath>
      <AutoCommandBar name="ПорядокКоманднаяПанель" id="4"/>
    </Table>
    <Table name="Выбор" id="5">
      <DataPath>Компоновщик.Settings.Selection</DataPath>
      <AutoCommandBar name="ВыборКоманднаяПанель" id="6"/>
    </Table>
  </ChildItems>
  <Attributes>
    <Attribute name="Компоновщик" id="1">
      <Type><v8:Type>dcsset:DataCompositionSettingsComposer</v8:Type></Type>
    </Attribute>
  </Attributes>
</Form>""", encoding="utf-8")

    # Positive: Russian DCS paths + omitted empty default AutoCommandBar + empty items match EDT and Designer exports
    dcs_ru_mockup = folder / "dcs_ru.json"
    dcs_ru_mockup.write_text(json.dumps({
        "version": 1,
        "attributes": [{"name": "Компоновщик", "valueType": "DataCompositionSettingsComposer"}],
        "form": {
            "title": "Настройка СКД",
            "items": [
                {"type": "Table", "name": "Отбор", "dataPath": "Компоновщик.Настройки.Отбор", "items": []},
                {"type": "Table", "name": "Порядок", "dataPath": "Компоновщик.Настройки.Порядок"},
                {"type": "Table", "name": "Выбор", "dataPath": "Компоновщик.Настройки.Выбор", "items": []},
            ],
        },
    }, ensure_ascii=False), encoding="utf-8")
    assert "Изменений нет" in run(0, "compare", dcs_ru_mockup, dcs_edt)
    assert "Изменений нет" in run(0, "compare", dcs_ru_mockup, dcs_xml)

    # Positive: explicit DCS column paths are accepted cleanly
    from fmlib.attributes import Paths, dcs_kind
    from fmlib.model import check as check_model
    from fmlib.schema import SchemaValidator
    from fmlib import SCHEMA_PATH
    validator = SchemaValidator.from_file(SCHEMA_PATH)
    dcs_explicit = {
        "version": 1,
        "attributes": [{"name": "Компоновщик", "valueType": "DataCompositionSettingsComposer"}],
        "form": {
            "title": "СКД с колонками",
            "items": [{
                "type": "Table", "name": "Отбор", "dataPath": "Компоновщик.Settings.Filter",
                "items": [
                    {"type": "CheckBoxField", "name": "ОтборИспользование", "dataPath": "Компоновщик.Settings.Filter.Use"},
                    {"type": "InputField", "name": "ОтборПоле", "dataPath": "Компоновщик.Settings.Filter.LeftValue"},
                ],
            }],
        },
    }
    assert check_model(dcs_explicit, validator) == []
    assert dcs_kind("Компоновщик.Настройки.Отбор", dcs_explicit["attributes"]) == "Filter"

    # Negative 1: wrong DCS target (Filter vs Order) yields a real diff (exit 1)
    dcs_wrong_kind = folder / "dcs_wrong_kind.json"
    dcs_wrong_kind.write_text(json.dumps({
        "version": 1,
        "attributes": [{"name": "Компоновщик", "valueType": "DataCompositionSettingsComposer"}],
        "form": {
            "title": "Настройка СКД",
            "items": [
                {"type": "Table", "name": "Отбор", "dataPath": "Компоновщик.Settings.Order"},
                {"type": "Table", "name": "Порядок", "dataPath": "Компоновщик.Settings.Order"},
                {"type": "Table", "name": "Выбор", "dataPath": "Компоновщик.Settings.Selection"},
            ],
        },
    }, ensure_ascii=False), encoding="utf-8")
    diff_out = run(1, "compare", dcs_wrong_kind, dcs_edt)
    assert "Отбор" in diff_out

    # Negative 2: non-DCS attribute type (ValueTable), missing attribute or deeper path (.Use)
    # must NOT be treated as DCS tables: check_model reports table-no-columns and dcs_kind is None
    for bad_name, bad_attrs, bad_path in [
        ("wrong_type", [{"name": "Компоновщик", "valueType": "ValueTable"}], "Компоновщик.Settings.Filter"),
        ("missing_attr", [], "Компоновщик.Settings.Filter"),
        ("deep_path", [{"name": "Компоновщик", "valueType": "DataCompositionSettingsComposer"}], "Компоновщик.Settings.Filter.Use"),
    ]:
        bad_model = {
            "version": 1,
            "attributes": bad_attrs,
            "form": {
                "title": "Настройка СКД",
                "items": [{"type": "Table", "name": "Отбор", "dataPath": bad_path, "items": []}],
            },
        }
        assert dcs_kind(bad_path, bad_attrs) is None, bad_name
        codes = [issue.code for issue in check_model(bad_model, validator)]
        assert "table-no-columns" in codes, (bad_name, codes)
        bad_file = folder / f"dcs_{bad_name}.json"
        bad_file.write_text(json.dumps(bad_model, ensure_ascii=False), encoding="utf-8")
        # Compare also detects the mismatch (not treated as recognized DCS title/structure)
        run(1, "compare", bad_file, dcs_edt)

    # Negative 3: non-default AutoCommandBar (autoFill=false) is not ignored as empty default (exit 1)
    dcs_autofill_false = folder / "dcs_autofill_false.json"
    dcs_autofill_false.write_text(json.dumps({
        "version": 1,
        "attributes": [{"name": "Компоновщик", "valueType": "DataCompositionSettingsComposer"}],
        "form": {
            "title": "Настройка СКД",
            "items": [
                {
                    "type": "Table", "name": "Отбор", "dataPath": "Компоновщик.Settings.Filter",
                    "commandBar": {"type": "AutoCommandBar", "name": "ОтборКоманднаяПанель", "autoFill": False, "items": []},
                },
                {"type": "Table", "name": "Порядок", "dataPath": "Компоновщик.Settings.Order"},
                {"type": "Table", "name": "Выбор", "dataPath": "Компоновщик.Settings.Selection"},
            ],
        },
    }, ensure_ascii=False), encoding="utf-8")
    run(1, "compare", dcs_autofill_false, dcs_edt)
    print("OK  DCS tables (Filter/Order/Selection) EDT & Designer import, Russian/English reconcile, positive & error cases")


if __name__ == "__main__":
    sys.dont_write_bytecode = True
    with tempfile.TemporaryDirectory() as work:
        main(Path(work))
