#!/usr/bin/env python3
"""Offline regression tests for form-ordinary companion tools:
  - content/skills/form-ordinary/tools/bindings_lint.py
  - content/skills/form-ordinary/tools/browser_preview.py

Runs with Python 3.12+ standard library only (no 1C platform or external forms required).
"""

from __future__ import annotations

import copy
import json
import pathlib
import re
import subprocess
import sys
import tempfile

REPO_ROOT = pathlib.Path(__file__).resolve().parents[2]
SKILL_ROOT = REPO_ROOT / "content" / "skills" / "form-ordinary"
TOOLS_DIR = SKILL_ROOT / "tools"
BINDINGS_LINT = TOOLS_DIR / "bindings_lint.py"
BROWSER_PREVIEW = TOOLS_DIR / "browser_preview.py"

sys.path.insert(0, str(SKILL_ROOT))
sys.path.insert(0, str(TOOLS_DIR))

import bindings_lint  # noqa: E402
import browser_preview  # noqa: E402
from frm_codec import blank, edit, typed  # noqa: E402
from frm_codec.edit import datapath as dp, names as N  # noqa: E402
from frm_codec.tree import parse, render as render_text  # noqa: E402

TYPE_ID_OBJ = "11111111-2222-3333-4444-555555555555"
TYPE_ID_REF = "11111111-2222-3333-4444-666666666666"
TYPE_ID_LIST = "11111111-2222-3333-4444-777777777777"
TYPE_ID_TS = "22222222-2222-3333-4444-555555555555"
ATTR_UUID_STR = "aaaaaaaa-1111-2222-3333-444444444444"
ATTR_UUID_BOOL = "bbbbbbbb-1111-2222-3333-444444444444"
ATTR_UUID_FOLDER = "cccccccc-1111-2222-3333-444444444444"
TS_UUID = "dddddddd-1111-2222-3333-444444444444"
TS_COL_UUID = "eeeeeeee-1111-2222-3333-444444444444"
MISSING_UUID = "ffffffff-9999-9999-9999-999999999999"


def _write_catalog_xml(root: pathlib.Path) -> pathlib.Path:
    cat_dir = root / "Catalogs"
    cat_dir.mkdir(parents=True, exist_ok=True)
    xml_path = cat_dir / "ТестТовары.xml"
    xml_path.write_text(
        f"""<?xml version="1.0" encoding="UTF-8"?>
<MetaDataObject xmlns="http://v8.1c.ru/8.3/MDClasses"
    xmlns:v8="http://v8.1c.ru/8.1/data/core"
    xmlns:xr="http://v8.1c.ru/8.3/xcf/readable"
    version="2.18">
  <Catalog uuid="00000000-1111-2222-3333-444444444444">
    <InternalInfo>
      <xr:GeneratedType name="CatalogObject.ТестТовары" category="Object">
        <xr:TypeId>{TYPE_ID_OBJ}</xr:TypeId>
        <xr:ValueId>11111111-2222-3333-4444-555555555556</xr:ValueId>
      </xr:GeneratedType>
      <xr:GeneratedType name="CatalogRef.ТестТовары" category="Ref">
        <xr:TypeId>{TYPE_ID_REF}</xr:TypeId>
        <xr:ValueId>11111111-2222-3333-4444-666666666667</xr:ValueId>
      </xr:GeneratedType>
      <xr:GeneratedType name="CatalogList.ТестТовары" category="List">
        <xr:TypeId>{TYPE_ID_LIST}</xr:TypeId>
        <xr:ValueId>11111111-2222-3333-4444-777777777778</xr:ValueId>
      </xr:GeneratedType>
    </InternalInfo>
    <Properties>
      <Name>ТестТовары</Name>
      <Synonym><v8:item><v8:lang>ru</v8:lang><v8:content>Тестовые товары</v8:content></v8:item></Synonym>
      <Hierarchical>true</Hierarchical>
      <HierarchyType>HierarchyFoldersAndItems</HierarchyType>
      <CodeLength>9</CodeLength>
      <DescriptionLength>50</DescriptionLength>
      <CodeType>String</CodeType>
      <CodeAllowedLength>Variable</CodeAllowedLength>
    </Properties>
    <ChildObjects>
      <Attribute uuid="{ATTR_UUID_STR}">
        <Properties>
          <Name>Артикул</Name>
          <Type><v8:Type>xs:string</v8:Type><v8:StringQualifiers><v8:Length>25</v8:Length><v8:AllowedLength>Variable</v8:AllowedLength></v8:StringQualifiers></Type>
          <Use>ForItem</Use>
        </Properties>
      </Attribute>
      <Attribute uuid="{ATTR_UUID_BOOL}">
        <Properties>
          <Name>Активен</Name>
          <Type><v8:Type>xs:boolean</v8:Type></Type>
          <Use>ForFolderAndItem</Use>
        </Properties>
      </Attribute>
      <Attribute uuid="{ATTR_UUID_FOLDER}">
        <Properties>
          <Name>КодГруппы</Name>
          <Type><v8:Type>xs:string</v8:Type><v8:StringQualifiers><v8:Length>10</v8:Length><v8:AllowedLength>Variable</v8:AllowedLength></v8:StringQualifiers></Type>
          <Use>ForFolder</Use>
        </Properties>
      </Attribute>
      <TabularSection uuid="{TS_UUID}">
        <InternalInfo>
          <xr:GeneratedType name="CatalogTabularSection.ТестТовары.Цены" category="TabularSection">
            <xr:TypeId>{TYPE_ID_TS}</xr:TypeId>
            <xr:ValueId>22222222-2222-3333-4444-555555555556</xr:ValueId>
          </xr:GeneratedType>
        </InternalInfo>
        <Properties>
          <Name>Цены</Name>
          <Use>ForItem</Use>
        </Properties>
        <ChildObjects>
          <Attribute uuid="{TS_COL_UUID}">
            <Properties>
              <Name>Сумма</Name>
              <Type><v8:Type>xs:decimal</v8:Type><v8:NumberQualifiers><v8:Digits>15</v8:Digits><v8:FractionDigits>2</v8:FractionDigits><v8:AllowedSign>Any</v8:AllowedSign></v8:NumberQualifiers></Type>
            </Properties>
          </Attribute>
        </ChildObjects>
      </TabularSection>
    </ChildObjects>
  </Catalog>
</MetaDataObject>
""",
        encoding="utf-8",
    )
    return xml_path


def _save_doc(doc: dict, frm_path: pathlib.Path, bsl_bytes: bytes | None = None) -> None:
    frm_path.parent.mkdir(parents=True, exist_ok=True)
    frm_path.write_text(render_text(typed.encode(doc)), encoding="utf-8")
    if bsl_bytes is not None:
        (frm_path.parent / "form.bsl").write_bytes(bsl_bytes)


def _run_cli(script: pathlib.Path, args: list[str]) -> subprocess.CompletedProcess:
    return subprocess.run(
        [sys.executable, "-X", "utf8", str(script), *args],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=60,
    )


def test_bindings_lint_clean_and_broken_cases(work: pathlib.Path) -> None:
    xml_path = _write_catalog_xml(work)
    form_dir = work / "Catalogs" / "ТестТовары" / "Forms" / "ФормаЭлемента" / "Ext"
    frm_path = form_dir / "form.frm"

    # Build a clean catalog.item form with bound controls and a valid BSL handler
    doc = typed.decode(parse(blank.build("catalog.item", type_id=TYPE_ID_OBJ).frm_bytes().decode("utf-8")))
    doc, bsl, _ = edit.apply(
        doc,
        [
            {"op": "add_element", "template": "TextBox", "name": "ПолеАртикул", "box": [100, 40, 200, 19]},
            {"op": "bind", "element": "ПолеАртикул", "data": "Объект.Артикул", "form_use": "item"},
            {"op": "add_element", "template": "CheckBox", "name": "ФлажокАктивен", "box": [100, 68, 120, 16]},
            {"op": "bind", "element": "ФлажокАктивен", "data": "Объект.Активен", "form_use": "item"},
            {"op": "set_event", "element": "ПолеАртикул", "event": "OnChange", "procedure": "ПолеАртикулПриИзменении"},
            {"op": "append_procedure", "name": "ПолеАртикулПриИзменении", "body": ["// ok"]},
        ],
        blank.MODULE_BYTES,
        config=str(work),
    )
    _save_doc(doc, frm_path, bsl)

    res = _run_cli(BINDINGS_LINT, [str(frm_path), "--form-use", "item", "--json"])
    assert res.returncode == 0, f"expected clean exit 0, got {res.returncode}: {res.stdout} {res.stderr}"
    data = json.loads(res.stdout)
    assert data["object"] == "Справочник.ТестТовары", data["object"]
    assert data["summary"]["errors"] == 0, data["findings"]
    assert data["summary"]["warnings"] == 0, data["findings"]
    paths = {b["name"]: b["path"] for b in data["bindings"]}
    assert paths["ПолеАртикул"] == "Объект.Артикул", paths
    assert paths["ФлажокАктивен"] == "Объект.Активен", paths

    # Now mutate a copy to trigger every diagnostic category:
    # 1) unbound TextBox, 2) CheckBox bound to String (type-mismatch), 3) missing handler in BSL,
    # 4) missing metadata UUID, 5) missing form attribute ID, 6) orphan element index, 7) duplicate element binding,
    # 8) wrong Use (ForFolder on item form), 9) disabled standard attr (Владелец = -5)
    broken_dir = work / "broken"
    broken_frm = broken_dir / "form.frm"
    bdoc = copy.deepcopy(doc)
    bdoc, bbsl, _ = edit.apply(
        bdoc,
        [
            {"op": "add_element", "template": "TextBox", "name": "БезДанных", "box": [100, 95, 160, 19]},
            {"op": "add_element", "template": "CheckBox", "name": "ФлажокНаСтроку", "box": [100, 120, 160, 16]},
            {"op": "bind", "element": "ФлажокНаСтроку", "data": "Объект.Артикул", "form_use": "item", "unverified": True},
            {"op": "add_element", "template": "TextBox", "name": "ПолеГруппы", "box": [100, 145, 160, 19]},
            {"op": "bind", "element": "ПолеГруппы", "data": "Объект.КодГруппы", "form_use": "folder"},
            {"op": "add_element", "template": "TextBox", "name": "БитыйРеквизит", "box": [100, 170, 160, 19]},
            {"op": "bind", "element": "БитыйРеквизит", "data": "Объект.Артикул", "form_use": "item"},
            {"op": "add_element", "template": "TextBox", "name": "НетВладельца", "box": [100, 195, 160, 19]},
            {"op": "bind", "element": "НетВладельца", "data": "Объект.Код", "form_use": "item"},
        ],
        bsl,
        config=str(work),
    )

    # Inject low-level broken binding entries directly into BindingList
    bind_items = bdoc["attributes"][N.BINDINGS]["items"]
    by_name_idx = {}
    for el in bdoc["form"]["container"][N.ELEMENTS][N.ITEMS]:
        nm = (el.get(N.NAME_BLOCK) or {}).get(N.NAME)
        if nm:
            by_name_idx[nm] = el[N.INDEX]

    for row in bind_items:
        if row[N.BIND_ELEMENT] == by_name_idx["БитыйРеквизит"]:
            row[N.BIND_PATH][N.PATH_STEPS][1][dp.STEP_GUID][dp.GUID] = MISSING_UUID
        elif row[N.BIND_ELEMENT] == by_name_idx["НетВладельца"]:
            row[N.BIND_PATH][N.PATH_STEPS][1][N.STEP_VALUE] = -5  # Владелец (not in catalog)

    # Duplicate binding for ПолеАртикул, dangling attribute ID, orphan element index
    dup_row = copy.deepcopy(next(r for r in bind_items if r[N.BIND_ELEMENT] == by_name_idx["ПолеАртикул"]))
    bind_items.append(dup_row)
    bad_attr_row = copy.deepcopy(dup_row)
    bad_attr_row[N.BIND_ELEMENT] = by_name_idx["ПолеГруппы"]
    bad_attr_row[N.BIND_PATH][N.PATH_STEPS] = [{N.STEP_VALUE: 99999}]
    bind_items.append(bad_attr_row)
    orphan_row = copy.deepcopy(dup_row)
    orphan_row[N.BIND_ELEMENT] = 88888
    bind_items.append(orphan_row)

    # Comment out handler procedure in BSL to trigger binding:missing-handler
    commented_bsl = bbsl.decode("utf-8-sig").replace("Процедура ПолеАртикулПриИзменении", "// Процедура ПолеАртикулПриИзменении")
    _save_doc(bdoc, broken_frm, ("\ufeff" + commented_bsl).encode("utf-8"))

    res2 = _run_cli(
        BINDINGS_LINT,
        [str(broken_frm), "--object-xml", str(xml_path), "--form-use", "item", "--json"],
    )
    assert res2.returncode == 2, f"expected exit 2 on broken form, got {res2.returncode}: {res2.stdout} {res2.stderr}"
    d2 = json.loads(res2.stdout)
    rules = {f["rule"] for f in d2["findings"]}
    expected_rules = {
        "binding:unbound-control",
        "binding:type-mismatch",
        "binding:wrong-form-use",
        "binding:missing-metadata-attr",
        "binding:missing-standard-attr",
        "binding:duplicate-element",
        "binding:missing-attribute",
        "binding:missing-element",
        "binding:missing-handler",
    }
    missing = expected_rules - rules
    assert not missing, f"missing expected rules {missing}; got {rules}"

    # Verify --strict promotes warnings-only form to exit 2
    warn_frm = work / "warn" / "form.frm"
    wdoc = copy.deepcopy(doc)
    wdoc, wbsl, _ = edit.apply(
        wdoc,
        [{"op": "add_element", "template": "TextBox", "name": "ПустоеПоле", "box": [100, 95, 140, 19]}],
        bsl,
    )
    _save_doc(wdoc, warn_frm, wbsl)
    r_ok = _run_cli(BINDINGS_LINT, [str(warn_frm), "--object-xml", str(xml_path)])
    assert r_ok.returncode == 0, f"warnings-only without --strict must exit 0, got {r_ok.returncode}"
    r_strict = _run_cli(BINDINGS_LINT, [str(warn_frm), "--object-xml", str(xml_path), "--strict"])
    assert r_strict.returncode == 2, f"warnings-only with --strict must exit 2, got {r_strict.returncode}"


def test_browser_preview_html_diff_and_xss_safety(work: pathlib.Path) -> None:
    xml_path = _write_catalog_xml(work)
    before_frm = work / "preview" / "before.frm"
    after_frm = work / "preview" / "after.frm"

    base_doc = typed.decode(parse(blank.build("catalog.item", type_id=TYPE_ID_OBJ).frm_bytes().decode("utf-8")))
    before_doc, b_bsl, _ = edit.apply(
        base_doc,
        [
            {"op": "set_form_title", "text": "Тест </script><img src=x onerror=alert(1)>"},
            {"op": "add_element", "template": "TextBox", "name": "ПолеАртикул", "box": [100, 40, 200, 19]},
            {"op": "bind", "element": "ПолеАртикул", "data": "Объект.Артикул", "form_use": "item"},
        ],
        blank.MODULE_BYTES,
        config=str(work),
    )
    _save_doc(before_doc, before_frm, b_bsl)

    after_doc, a_bsl, _ = edit.apply(
        copy.deepcopy(before_doc),
        [
            {"op": "move_element", "name": "ПолеАртикул", "box": [110, 44, 210, 19], "anchor": "keep"},
            {"op": "add_element", "template": "CheckBox", "name": "ФлажокНовый", "box": [110, 72, 130, 16]},
        ],
        b_bsl,
        config=str(work),
    )
    _save_doc(after_doc, after_frm, a_bsl)

    html_out = work / "preview" / "out.html"
    res = _run_cli(
        BROWSER_PREVIEW,
        [str(after_frm), "-o", str(html_out), "--before", str(before_frm), "--object-xml", str(xml_path)],
    )
    assert res.returncode == 0, f"browser_preview failed: {res.stdout} {res.stderr}"
    assert html_out.is_file(), "HTML file was not created"

    text = html_out.read_text(encoding="utf-8")
    assert "<!doctype html>" in text.lower()
    assert "<svg " in text
    assert "id=\"preview-data\"" in text
    # Self-contained offline check: no external script/stylesheet links
    assert not re.search(r"<(?:script|link)\b[^>]+https?://", text, re.I), "HTML preview must not load external URLs"

    # Extract embedded JSON and verify structure & XSS escaping
    m = re.search(r'<script id="preview-data" type="application/json">(.*?)</script>', text, re.S)
    assert m is not None, "preview-data JSON block not found"
    raw_json = m.group(1)
    assert "</script>" not in raw_json.lower(), "unescaped </script> leaked into JSON block"
    payload = json.loads(raw_json.replace("<\\/", "</"))

    assert len(payload["presets"]) >= 2, payload["presets"]
    assert payload["object"] == "Справочник.ТестТовары"
    assert payload["diff"] is not None
    assert payload["diff"]["summary"]["added"] >= 1, payload["diff"]["summary"]
    assert payload["diff"]["summary"]["moved"] >= 1, payload["diff"]["summary"]
    assert any(d["rule"] == "binding:unbound-control" for d in payload["diagnostics"]), payload["diagnostics"]
    assert len(payload["guides"]) > 0, "guides must be extracted"
    assert any(e["tab_order"] is not None for e in payload["elements"]), "tab order must be extracted"


def main() -> int:
    tests = [
        ("bindings_lint: clean, broken rules and --strict", test_bindings_lint_clean_and_broken_cases),
        ("browser_preview: standalone HTML, resize presets, diff and XSS safety", test_browser_preview_html_diff_and_xss_safety),
    ]
    failed = 0
    with tempfile.TemporaryDirectory(prefix="form-ordinary-tools-reg-") as tmp:
        root = pathlib.Path(tmp)
        for idx, (label, fn) in enumerate(tests, 1):
            w = root / f"case{idx:02d}"
            w.mkdir()
            try:
                fn(w)
                print(f"[PASS] {label}")
            except Exception as exc:  # noqa: BLE001
                failed += 1
                print(f"[FAIL] {label}: {type(exc).__name__}: {exc}")
    if failed:
        print(f"{len(tests) - failed}/{len(tests)} passed, {failed} failed.")
        return 1
    print(f"{len(tests)}/{len(tests)} passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
