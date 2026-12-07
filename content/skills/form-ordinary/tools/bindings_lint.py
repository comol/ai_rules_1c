#!/usr/bin/env python3
"""Линтер привязок элементов к данным и обработчикам для обычных форм 1С.

Расширение навыка `form-ordinary` (ai_rules_1c) поверх вендоренного движка
`frm_codec` (dreamadv81/form-ordinary, MIT; см. `NOTICE.md`).
Не изменяет исходные файлы формы.

Проверяет:
  - целостность таблицы привязок (`BindingList`: несуществующий элемент,
    дубликат привязки одного элемента, пустой путь, несуществующий ID реквизита формы);
  - разрешение путей по метаданным (`--config`, `--root-xml`, `--object-xml` или
    автопоиск XML родительского объекта в выгрузке): отсутствующие реквизиты/ТЧ,
    отключённые стандартные реквизиты, несоответствие `Use` (`--form-use`),
    колонки табличных частей и форм списка с битым GUID или без данных;
  - согласованность типа значения `TableBox` с привязанными данными (`tabletype`);
  - явные несовместимости вида элемента и типа данных (`CheckBox` не на Булево,
    `TableBox` на скаляр, `TextBox` на ТЧ/ТаблицуЗначений);
  - элементы ввода/таблицы без привязки к данным (с учётом групп переключателей);
  - обработчики событий формы, элементов, колонок и кнопок панелей против `form.bsl`.

Коды возврата:
  0 — проверка выполнена, ошибок нет (при `--strict` — нет и предупреждений);
  1 — ошибка аргументов, чтения формы, метаданных или структуры документа;
  2 — найдены ошибки привязок (или предупреждения при `--strict`).
"""

from __future__ import annotations

import argparse
import json
import pathlib
import sys

_SKILL_ROOT = pathlib.Path(__file__).resolve().parent.parent
if str(_SKILL_ROOT) not in sys.path:
    sys.path.insert(0, str(_SKILL_ROOT))

from frm_codec import (  # noqa: E402
    formbin,
    formsource,
    layout,
    metadata,
    schema,
    structure as structure_mod,
    tabletype,
    typed,
)
from frm_codec.brief import (  # noqa: E402
    codefacts,
    content as br_content,
    facts as br_facts,
    purpose as br_purpose,
)
from frm_codec.edit import columns as ed_columns, datapath as dp, names as N  # noqa: E402

_EXPECT_DATA = frozenset({"TextBox", "CheckBox", "RadioButton", "ComboBox", "TableBox"})
_SCALAR_KINDS = frozenset({"S", "N", "B", "D"})
_TABLE_PLATFORM_GUIDS = frozenset(
    g
    for name, g in schema.GUID_NAMES.get("AttributeType", {}).items()
    if name in ("ValueTable", "ValueTree", "ValueList")
)
_STD_ID_TO_NAMES = {
    -2: ("Код", "Номер"),
    -3: ("Наименование", "Дата"),
    -4: ("Родитель",),
    -5: ("Владелец",),
}
_DIR_TO_KIND = {sub: kind for kind, (sub, _tag, _ru, _en) in metadata.KINDS.items()}


def _is_int(value) -> bool:
    return isinstance(value, int) and not isinstance(value, bool)


def _auto_object_xml(form_path: pathlib.Path) -> tuple[pathlib.Path | None, str | None]:
    """Если форма лежит в `<выгрузка>/<Catalogs|Documents|DataProcessors|Reports>/<Имя>/Forms/<Форма>/Ext/...`,
    возвращает путь к `<выгрузка>/<Подкаталог>/<Имя>.xml` и его вид (`catalog`/`document`/`processing`/`report`)."""
    parts = form_path.resolve().parts
    for idx in range(len(parts) - 3, -1, -1):
        sub = parts[idx]
        if sub in _DIR_TO_KIND and idx + 2 < len(parts) and parts[idx + 2] == "Forms":
            obj_name = parts[idx + 1]
            candidate = pathlib.Path(*parts[: idx + 1]) / f"{obj_name}.xml"
            if candidate.is_file():
                return candidate, _DIR_TO_KIND[sub]
    return None, None


def _load_single_object_config(xml_path: pathlib.Path, kind: str | None = None) -> metadata.Config:
    """Читает один XML объекта метаданных (или внешний объект) в `metadata.Config` без обхода всей выгрузки."""
    xml_path = xml_path.resolve()
    if not xml_path.is_file():
        raise metadata.MetadataError(f"файл метаданных не найден: {xml_path}")
    if kind is None:
        parent_dir = xml_path.parent.name
        kind = _DIR_TO_KIND.get(parent_dir)
    if kind is not None:
        obj = metadata._object(xml_path, kind)
        ru = metadata.KINDS[kind][2]
        return metadata.Config(str(xml_path.parent.parent), {f"{ru}.{obj.name}": obj}, has_dump=True)
    ext = metadata.external_root(xml_path).obj
    return metadata.Config(str(xml_path.parent), {ext.full_name: ext}, has_dump=False)


def _load_metadata(
    form_path: pathlib.Path,
    config_dir: str | None = None,
    root_xml: str | None = None,
    object_xml: str | None = None,
    auto_object_xml: bool = True,
) -> tuple[metadata.Config | None, list[str]]:
    notes: list[str] = []
    if object_xml:
        return _load_single_object_config(pathlib.Path(object_xml)), notes
    if config_dir or root_xml:
        return metadata.load_for(config_dir, root_xml), notes
    if auto_object_xml:
        cand, kind = _auto_object_xml(form_path)
        if cand is not None:
            try:
                cfg = _load_single_object_config(cand, kind)
                notes.append(f"метаданные объекта загружены автоматически: {cand.name}")
                return cfg, notes
            except metadata.MetadataError as exc:
                notes.append(f"метаданные рядом ({cand.name}) не загружены: {exc}")
    return None, notes


def _attr_type_summary(row: dict | None) -> tuple[str, set[str], set[str]]:
    """Возвращает `(читаемая строка типа, множество букв PatternType S/N/B/D/#, множество GUID)`."""
    if not isinstance(row, dict):
        return "", set(), set()
    pattern = row.get(N.ATTR_PATTERN)
    types = pattern.get(N.PATTERN_TYPES) if isinstance(pattern, dict) else None
    if not isinstance(types, list) or not types:
        return "Произвольный", set(), set()
    kinds: set[str] = set()
    guids: set[str] = set()
    labels: list[str] = []
    guid_to_platform = {g: n for n, g in schema.GUID_NAMES.get("AttributeType", {}).items()}
    kind_ru = {"S": "Строка", "N": "Число", "B": "Булево", "D": "Дата"}
    for t in types:
        if not isinstance(t, dict):
            continue
        k = t.get(N.PATTERN_KIND)
        if not isinstance(k, str):
            continue
        kinds.add(k)
        if k == "#":
            g = schema.type_guid(t.get(dp.TYPE_GUID))
            if g:
                guids.add(g)
                labels.append(guid_to_platform.get(g, f"Тип({g[:8]}…)"))
            else:
                labels.append("Ссылка")
        else:
            labels.append(kind_ru.get(k, k))
    return ", ".join(dict.fromkeys(labels)) or "Произвольный", kinds, guids


def _meta_attr_type_kinds(attr: metadata.Attr) -> tuple[str, set[str]]:
    """Читаемый тип реквизита метаданных и множество примитивных букв (`S`/`N`/`B`/`D`/`#`)."""
    kinds: set[str] = set()
    labels: list[str] = []
    for t in attr.types:
        if t == "xs:string":
            kinds.add("S")
            labels.append(f"Строка({attr.string_length})" if attr.string_length is not None else "Строка")
        elif t == "xs:decimal":
            kinds.add("N")
            labels.append("Число")
        elif t == "xs:boolean":
            kinds.add("B")
            labels.append("Булево")
        elif t == "xs:dateTime":
            kinds.add("D")
            labels.append("Дата")
        else:
            kinds.add("#")
            labels.append(t.split(":", 1)[-1])
    for ts in attr.type_sets:
        kinds.add("#")
        labels.append(ts.split(":", 1)[-1])
    return (", ".join(labels) if labels else "Произвольный"), kinds


def _column_info(
    table_item,
    ts: metadata.Table | None,
    list_obj: metadata.MdObject | None = None,
) -> tuple[list[dict], list[dict]]:
    """Разбирает колонки `TableBox` и возвращает `(список колонок, замечания по колонкам)`."""
    cols_out: list[dict] = []
    issues: list[dict] = []
    block = ed_columns.columns_of(table_item.node)
    items = (block or {}).get(ed_columns.COLUMN_ITEMS) or []
    ts_by_uuid = {a.uuid: a for a in ts.attributes} if ts is not None else {}
    list_by_uuid = {a.uuid: a for a in list_obj.attributes} if list_obj is not None else {}

    for col in items:
        if not isinstance(col, dict):
            continue
        col_kind = col.get(N.COLUMN_TYPE)
        base = ed_columns._column_base(col)
        head = base.get(N.COLUMN_HEAD) if isinstance(base, dict) else None
        if not isinstance(head, dict):
            continue
        col_name = head.get(N.COLUMN_NAME) or ""
        is_vl = ed_columns.is_value_list_column(col)

        data_str = ""
        resolved_status = "ok"
        if is_vl:
            data_str = "Значение (СписокЗначений)"
        elif isinstance(base, dict):
            body = col.get(N.COLUMN_BODY) if isinstance(col.get(N.COLUMN_BODY), dict) else {}
            raw_str_data = body.get(N.COLUMN_DATA)
            raw_str_check = body.get(N.COLUMN_CHECK_DATA)
            raw_paths = [
                ("Данные", base.get(dp.COLUMN_PATH)),
                ("ДанныеФлажка", base.get(N.COLUMN_CHECK_PATH)),
                ("ДанныеКартинки", base.get(N.COLUMN_PICTURE_PATH)),
            ]
            if ts is not None:
                found_any = False
                parts: list[str] = []
                for slot_label, pval in raw_paths:
                    if not isinstance(pval, list) or not pval or pval == dp.NO_DATA:
                        continue
                    found_any = True
                    if pval == [dp.ROW_NUMBER_ID]:
                        parts.append(f"{slot_label}={dp.ROW_NUMBER}")
                    elif len(pval) >= 2 and pval[0] == 0 and isinstance(pval[1], dict) and isinstance(pval[1].get(dp.GUID), str):
                        g = pval[1][dp.GUID]
                        attr = ts_by_uuid.get(g)
                        if attr is not None:
                            parts.append(f"{slot_label}={attr.name}")
                        else:
                            parts.append(f"{slot_label}=<неизвестный GUID {g}>")
                            resolved_status = "error"
                            issues.append(
                                {
                                    "rule": "binding:missing-column-attr",
                                    "severity": "error",
                                    "element": f"{table_item.qualified()}/{col_name}",
                                    "element_index": table_item.index,
                                    "path": f"Объект.{ts.name}.<{g}>",
                                    "message": (
                                        f"колонка «{col_name}» табличного поля «{table_item.name}» ({slot_label}) "
                                        f"ссылается на GUID {g}, которого нет в табличной части «{ts.name}»"
                                    ),
                                }
                            )
                    else:
                        parts.append(f"{slot_label}={pval}")
                if not found_any:
                    if isinstance(raw_str_data, str) and raw_str_data:
                        parts.append(f"Данные={raw_str_data}")
                    elif isinstance(raw_str_check, str) and raw_str_check:
                        parts.append(f"ДанныеФлажка={raw_str_check}")
                    else:
                        resolved_status = "warning"
                        issues.append(
                            {
                                "rule": "binding:unbound-column",
                                "severity": "warning",
                                "element": f"{table_item.qualified()}/{col_name}",
                                "element_index": table_item.index,
                                "path": "",
                                "message": (
                                    f"колонка «{col_name}» табличного поля «{table_item.name}» "
                                    f"(табличная часть «{ts.name}») не привязана к данным"
                                ),
                            }
                        )
                data_str = "; ".join(parts)
            elif list_obj is not None:
                parts = []
                for slot_label, pval in raw_paths:
                    if not isinstance(pval, list) or not pval or pval == dp.NO_DATA:
                        continue
                    if len(pval) >= 2 and pval[0] == 0 and isinstance(pval[1], dict) and isinstance(pval[1].get(dp.GUID), str):
                        g = pval[1][dp.GUID]
                        attr = list_by_uuid.get(g)
                        if attr is not None:
                            parts.append(f"{slot_label}={attr.name}")
                        else:
                            parts.append(f"{slot_label}=<неизвестный GUID {g}>")
                            resolved_status = "error"
                            issues.append(
                                {
                                    "rule": "binding:missing-column-attr",
                                    "severity": "error",
                                    "element": f"{table_item.qualified()}/{col_name}",
                                    "element_index": table_item.index,
                                    "path": f"{list_obj.full_name}.<{g}>",
                                    "message": (
                                        f"колонка «{col_name}» таблицы списка «{table_item.name}» ({slot_label}) "
                                        f"ссылается на GUID {g}, которого нет в реквизитах «{list_obj.full_name}»"
                                    ),
                                }
                            )
                    elif len(pval) == 1 and _is_int(pval[0]) and pval[0] < 0:
                        std_cands = _STD_ID_TO_NAMES.get(pval[0])
                        if std_cands:
                            matched = next((s for s in std_cands if s in list_obj.standard), std_cands[0])
                            parts.append(f"{slot_label}={matched}")
                if not parts:
                    if isinstance(raw_str_data, str) and raw_str_data:
                        parts.append(raw_str_data)
                    if isinstance(raw_str_check, str) and raw_str_check:
                        parts.append(f"Флажок:{raw_str_check}")
                data_str = "; ".join(parts)
            else:
                parts = []
                if isinstance(raw_str_data, str) and raw_str_data:
                    parts.append(raw_str_data)
                if isinstance(raw_str_check, str) and raw_str_check:
                    parts.append(f"Флажок:{raw_str_check}")
                if not parts:
                    for slot_label, pval in raw_paths:
                        if isinstance(pval, list) and pval and pval != dp.NO_DATA:
                            if pval == [dp.ROW_NUMBER_ID]:
                                parts.append(dp.ROW_NUMBER)
                            elif len(pval) >= 2 and pval[0] == 0 and isinstance(pval[1], dict) and pval[1].get(dp.GUID):
                                parts.append(f"GUID:{pval[1][dp.GUID][:8]}…")
                data_str = "; ".join(parts)

        cols_out.append(
            {
                "name": col_name,
                "kind": str(col_kind or ""),
                "data": data_str,
                "status": resolved_status,
            }
        )
    return cols_out, issues


def _read_form_module(path: pathlib.Path, bsl_path: str | None) -> str | None:
    """Читает BSL-модуль обычной формы: `--bsl`, файл `form.bsl`/`Module.bsl` рядом или поток модуля из `Form.bin`."""
    if bsl_path:
        return pathlib.Path(bsl_path).read_bytes().decode("utf-8-sig", errors="replace")
    form_dir = path if path.is_dir() else path.parent
    for fname in ("form.bsl", "Module.bsl", "module.bsl"):
        cand = form_dir / fname
        if cand.is_file():
            return cand.read_bytes().decode("utf-8-sig", errors="replace")
    container = path if (path.is_file() and path.name.lower() == formbin.BIN_NAME.lower()) else formsource.bin_in(form_dir)
    if container is not None and container.is_file():
        sections = formbin.unpack(container.read_bytes())
        if formbin.SECTION_MODULE in sections:
            return sections[formbin.SECTION_MODULE].decode("utf-8-sig", errors="replace")
    return None


def analyze_form(
    form_path: str | pathlib.Path,
    config_dir: str | None = None,
    root_xml: str | None = None,
    object_xml: str | None = None,
    form_use: str | None = None,
    bsl_path: str | None = None,
    no_bsl: bool = False,
    auto_object_xml: bool = True,
) -> dict:
    """Анализирует привязки данных и обработчиков обычной формы и возвращает словарь отчёта."""
    path = pathlib.Path(form_path)
    doc = typed.decode(formsource.read_form_node(path))
    form = layout.read(doc)
    rec = structure_mod.recognize(doc)
    names = br_facts._Names(form, rec)

    config, meta_notes = _load_metadata(
        path,
        config_dir=config_dir,
        root_xml=root_xml,
        object_xml=object_xml,
        auto_object_xml=auto_object_xml,
    )

    findings: list[dict] = []
    notes: list[str] = list(meta_notes)

    attributes = doc.get("attributes") if isinstance(doc, dict) else None
    if not isinstance(attributes, dict):
        raise ValueError("у формы не разобран блок реквизитов (`attributes`)")

    head = attributes.get(N.ATTR_HEAD) if isinstance(attributes.get(N.ATTR_HEAD), dict) else {}
    main_id = head.get(dp.MAIN_ATTRIBUTE_ID)
    if not _is_int(main_id):
        main_id = None

    attr_list_block = attributes.get(N.ATTR_LIST)
    attr_rows = attr_list_block.get("items") if isinstance(attr_list_block, dict) else []
    if not isinstance(attr_rows, list):
        attr_rows = []
    attrs_by_id: dict[int, dict] = {}
    for row in attr_rows:
        if isinstance(row, dict):
            aid = dp._id_of(row)
            if _is_int(aid):
                attrs_by_id[aid] = row

    meta_obj: metadata.MdObject | None = None
    meta_category: str | None = None
    main_row = attrs_by_id.get(main_id) if main_id is not None else None
    if config is not None and main_row is not None:
        main_guid = dp._type_guid(main_row)
        hit = config.object_by_type_id(main_guid) if main_guid else None
        if hit is not None:
            meta_obj, meta_category = hit[0], hit[1]
        else:
            notes.append(
                f"основной реквизит формы (GUID {main_guid or '—'}) не найден в загруженных метаданных"
            )

    bind_block = attributes.get(N.BINDINGS)
    raw_bindings = bind_block.get("items") if isinstance(bind_block, dict) else []
    if not isinstance(raw_bindings, list):
        raw_bindings = []

    items_by_index = {item.index: item for item in form.items.values()}
    bound_by_index: dict[int, list[dict]] = {}
    seen_elements: dict[int, int] = {}

    for row_idx, row in enumerate(raw_bindings):
        if not isinstance(row, dict):
            findings.append(
                {
                    "rule": "binding:empty-path",
                    "severity": "error",
                    "element": f"BindingList[{row_idx}]",
                    "element_index": None,
                    "path": "",
                    "message": f"строка #{row_idx} таблицы привязок не является записью",
                }
            )
            continue
        el_idx = row.get(N.BIND_ELEMENT)
        item = items_by_index.get(el_idx) if _is_int(el_idx) else None
        el_label = item.qualified() if item is not None else f"<индекс {el_idx}>"

        if item is None:
            findings.append(
                {
                    "rule": "binding:missing-element",
                    "severity": "error",
                    "element": el_label,
                    "element_index": el_idx if _is_int(el_idx) else None,
                    "path": "",
                    "message": f"привязка #{row_idx} указывает на несуществующий индекс элемента {el_idx}",
                }
            )
        else:
            seen_elements[el_idx] = seen_elements.get(el_idx, 0) + 1
            if seen_elements[el_idx] == 2:
                findings.append(
                    {
                        "rule": "binding:duplicate-element",
                        "severity": "error",
                        "element": el_label,
                        "element_index": el_idx,
                        "path": "",
                        "message": f"у элемента «{el_label}» (индекс {el_idx}) больше одной записи в таблице привязок",
                    }
                )

        path_block = row.get(N.BIND_PATH)
        steps = path_block.get(N.PATH_STEPS) if isinstance(path_block, dict) else None
        if not isinstance(steps, list) or not steps or not all(isinstance(s, dict) for s in steps):
            findings.append(
                {
                    "rule": "binding:empty-path",
                    "severity": "error",
                    "element": el_label,
                    "element_index": el_idx if _is_int(el_idx) else None,
                    "path": "",
                    "message": f"у элемента «{el_label}» пустой или некорректный путь данных в таблице привязок",
                }
            )
            continue

        if item is not None and el_idx not in bound_by_index:
            bound_by_index[el_idx] = steps

        first_id = steps[0].get(N.STEP_VALUE)
        if not _is_int(first_id) or first_id not in attrs_by_id:
            findings.append(
                {
                    "rule": "binding:missing-attribute",
                    "severity": "error",
                    "element": el_label,
                    "element_index": el_idx if _is_int(el_idx) else None,
                    "path": f"attr#{first_id}",
                    "message": f"элемент «{el_label}» привязан к несуществующему реквизиту формы (ID {first_id})",
                }
            )

    radio_secondary: set[int] = set()
    for group in br_content.radio_groups(form):
        for r_item in group[1:]:
            radio_secondary.add(r_item.index)

    bindings_table: list[dict] = []
    meta_attrs_by_uuid = {a.uuid: a for a in meta_obj.attributes} if meta_obj is not None else {}
    meta_tables_by_uuid = {t.uuid: t for t in meta_obj.tables} if meta_obj is not None else {}
    allowed_use = None
    if form_use and meta_obj is not None and meta_obj.kind == "catalog":
        allowed_use = ("ForItem", "ForFolderAndItem") if form_use == "item" else ("ForFolder", "ForFolderAndItem")

    for holder in form.holders.values():
        for item in holder.children:
            el_label = item.qualified()
            steps = bound_by_index.get(item.index)
            if steps is None:
                status = "ok"
                if item.type in _EXPECT_DATA and item.index not in radio_secondary:
                    status = "warning"
                    findings.append(
                        {
                            "rule": "binding:unbound-control",
                            "severity": "warning",
                            "element": el_label,
                            "element_index": item.index,
                            "path": "",
                            "message": f"элемент «{el_label}» ({item.type}) не привязан к данным",
                        }
                    )
                cols_info, _ = _column_info(item, None) if item.type == "TableBox" else ([], [])
                bindings_table.append(
                    {
                        "element": el_label,
                        "name": item.name,
                        "index": item.index,
                        "type": item.type,
                        "holder": holder.name,
                        "page": item.page,
                        "bound": False,
                        "path": "",
                        "data_type": "",
                        "status": status,
                        "columns": cols_info,
                    }
                )
                continue

            first_id = steps[0].get(N.STEP_VALUE)
            first_row = attrs_by_id.get(first_id)
            first_name = (first_row.get(N.ATTR_NAME) if isinstance(first_row, dict) else None) or f"Реквизит#{first_id}"
            human_path = first_name
            data_type_label = ""
            resolved_kinds: set[str] = set()
            resolved_guids: set[str] = set()
            target_ts: metadata.Table | None = None
            entry_status = "ok"

            if len(steps) == 1:
                data_type_label, resolved_kinds, resolved_guids = _attr_type_summary(first_row)
                if first_id == main_id and meta_obj is not None:
                    human_path = f"{first_name} ({meta_obj.full_name}, {meta_category})"
            elif len(steps) == 2 and first_id == main_id:
                second_val = steps[1].get(N.STEP_VALUE)
                second_guid_block = steps[1].get(dp.STEP_GUID)
                second_guid = second_guid_block.get(dp.GUID) if isinstance(second_guid_block, dict) else None

                if _is_int(second_val) and second_val < 0:
                    std_candidates = _STD_ID_TO_NAMES.get(second_val, (f"Стандартный({second_val})",))
                    if meta_obj is not None:
                        matched_std = next((s for s in std_candidates if s in meta_obj.standard), None)
                        if matched_std is not None:
                            human_path = f"{dp.OBJECT_WORD}.{matched_std}"
                            if matched_std == "Дата":
                                data_type_label, resolved_kinds = "Дата", {"D"}
                            elif matched_std in ("Родитель", "Владелец"):
                                data_type_label, resolved_kinds = "Ссылка", {"#"}
                            else:
                                data_type_label, resolved_kinds = "Стандартный реквизит", {"S", "N"}
                        else:
                            human_path = f"{dp.OBJECT_WORD}.{std_candidates[0]}"
                            entry_status = "error"
                            findings.append(
                                {
                                    "rule": "binding:missing-standard-attr",
                                    "severity": "error",
                                    "element": el_label,
                                    "element_index": item.index,
                                    "path": human_path,
                                    "message": (
                                        f"элемент «{el_label}» привязан к стандартному реквизиту «{'/'.join(std_candidates)}», "
                                        f"которого нет у объекта «{meta_obj.full_name}»"
                                    ),
                                }
                            )
                    else:
                        human_path = f"{dp.OBJECT_WORD}.{'/'.join(std_candidates)}"
                elif second_val == 0 and isinstance(second_guid, str):
                    if meta_obj is not None and meta_category and meta_category.lower() == "object":
                        if second_guid in meta_attrs_by_uuid:
                            ma = meta_attrs_by_uuid[second_guid]
                            human_path = f"{dp.OBJECT_WORD}.{ma.name}"
                            data_type_label, resolved_kinds = _meta_attr_type_kinds(ma)
                            if allowed_use and ma.use and ma.use not in allowed_use:
                                entry_status = "warning"
                                findings.append(
                                    {
                                        "rule": "binding:wrong-form-use",
                                        "severity": "warning",
                                        "element": el_label,
                                        "element_index": item.index,
                                        "path": human_path,
                                        "message": (
                                            f"элемент «{el_label}» привязан к реквизиту «{ma.name}» с Use={ma.use}, "
                                            f"недопустимому для формы режима {form_use}"
                                        ),
                                    }
                                )
                        elif second_guid in meta_tables_by_uuid:
                            ts = meta_tables_by_uuid[second_guid]
                            target_ts = ts
                            human_path = f"{dp.OBJECT_WORD}.{ts.name}"
                            data_type_label = "ТабличнаяЧасть"
                            if allowed_use and ts.use and ts.use not in allowed_use:
                                entry_status = "warning"
                                findings.append(
                                    {
                                        "rule": "binding:wrong-form-use",
                                        "severity": "warning",
                                        "element": el_label,
                                        "element_index": item.index,
                                        "path": human_path,
                                        "message": (
                                            f"элемент «{el_label}» привязан к табличной части «{ts.name}» с Use={ts.use}, "
                                            f"недопустимой для формы режима {form_use}"
                                        ),
                                    }
                                )
                        else:
                            human_path = f"{dp.OBJECT_WORD}.<{second_guid}>"
                            entry_status = "error"
                            findings.append(
                                {
                                    "rule": "binding:missing-metadata-attr",
                                    "severity": "error",
                                    "element": el_label,
                                    "element_index": item.index,
                                    "path": human_path,
                                    "message": (
                                        f"элемент «{el_label}» ссылается на GUID {second_guid}, "
                                        f"отсутствующий среди реквизитов и табличных частей «{meta_obj.full_name}»"
                                    ),
                                }
                            )
                    else:
                        human_path = f"{dp.OBJECT_WORD}.GUID:{second_guid[:8]}…"
                else:
                    human_path = f"{first_name} → шаг({second_val})"
            else:
                human_path = f"{first_name} (+{len(steps) - 1} зв.)"

            if item.type == "CheckBox" and resolved_kinds and resolved_kinds != {"B"} and "B" not in resolved_kinds:
                if entry_status == "ok":
                    entry_status = "warning"
                findings.append(
                    {
                        "rule": "binding:type-mismatch",
                        "severity": "warning",
                        "element": el_label,
                        "element_index": item.index,
                        "path": human_path,
                        "message": f"флажок «{el_label}» привязан к данным типа «{data_type_label}» вместо Булево",
                    }
                )
            elif item.type == "TableBox" and resolved_kinds and resolved_kinds.issubset(_SCALAR_KINDS):
                if entry_status == "ok":
                    entry_status = "warning"
                findings.append(
                    {
                        "rule": "binding:type-mismatch",
                        "severity": "warning",
                        "element": el_label,
                        "element_index": item.index,
                        "path": human_path,
                        "message": f"табличное поле «{el_label}» привязано к скалярным данным типа «{data_type_label}»",
                    }
                )
            elif item.type == "TextBox" and (target_ts is not None or (resolved_guids and resolved_guids.issubset(_TABLE_PLATFORM_GUIDS))):
                if entry_status == "ok":
                    entry_status = "warning"
                findings.append(
                    {
                        "rule": "binding:type-mismatch",
                        "severity": "warning",
                        "element": el_label,
                        "element_index": item.index,
                        "path": human_path,
                        "message": f"поле ввода «{el_label}» привязано к табличным данным «{human_path}» ({data_type_label})",
                    }
                )

            cols_info: list[dict] = []
            if item.type == "TableBox":
                list_meta = (
                    meta_obj
                    if (
                        meta_obj is not None
                        and meta_category
                        and meta_category.lower() == "list"
                        and len(steps) == 1
                        and first_id == main_id
                    )
                    else None
                )
                cols_info, col_issues = _column_info(item, target_ts, list_obj=list_meta)
                for ci in col_issues:
                    findings.append(ci)
                    if ci["severity"] == "error":
                        entry_status = "error"
                    elif entry_status == "ok":
                        entry_status = "warning"

            bindings_table.append(
                {
                    "element": el_label,
                    "name": item.name,
                    "index": item.index,
                    "type": item.type,
                    "holder": holder.name,
                    "page": item.page,
                    "bound": True,
                    "path": human_path,
                    "data_type": data_type_label,
                    "status": entry_status,
                    "columns": cols_info,
                }
            )

    tt_findings = tabletype.findings(doc, config=config)
    idx_by_name = {item.name: item.index for item in form.items.values()}
    for tf in tt_findings:
        rule_id = "binding:table-type-zero" if tf.rule == "zero" else "binding:table-type-mismatch"
        findings.append(
            {
                "rule": rule_id,
                "severity": "error",
                "element": tf.element,
                "element_index": idx_by_name.get(tf.element),
                "path": "",
                "message": tf.text,
            }
        )
        for row in bindings_table:
            if row["name"] == tf.element:
                row["status"] = "error"

    form_handlers = br_purpose.handlers(doc, form, names)
    module_text = None if no_bsl else _read_form_module(path, bsl_path)

    if module_text is not None:
        procs = {p["name"].casefold() for p in br_purpose.parse_module(module_text)}
        for h in form_handlers:
            h["found"] = bool(h.get("procedure")) and h["procedure"].casefold() in procs
        missing_h = codefacts.missing_handlers(form_handlers, module_text)
        for m in missing_h:
            el_ref = m["element"] or "Форма"
            extra = f" (закомментирована на строке {m['line']})" if m.get("commented") else ""
            findings.append(
                {
                    "rule": "binding:missing-handler",
                    "severity": "error",
                    "element": el_ref,
                    "element_index": idx_by_name.get(el_ref.split("/")[0]) if m["element"] else None,
                    "path": m["procedure"],
                    "message": f"обработчик события «{m['event']}» у «{el_ref}» вызывает отсутствующую процедуру «{m['procedure']}»{extra}",
                }
            )
    else:
        for h in form_handlers:
            h["found"] = None
        if not no_bsl and form_handlers:
            notes.append("модуль формы (form.bsl) не найден — существование процедур обработчиков не проверено")

    errors_count = sum(1 for f in findings if f["severity"] == "error")
    warnings_count = sum(1 for f in findings if f["severity"] == "warning")
    bound_count = sum(1 for b in bindings_table if b["bound"])

    return {
        "form": str(path),
        "size": [form.width, form.height],
        "object": meta_obj.full_name if meta_obj is not None else None,
        "object_category": meta_category,
        "module_checked": module_text is not None,
        "summary": {
            "elements": len(bindings_table),
            "bound": bound_count,
            "handlers": len(form_handlers),
            "errors": errors_count,
            "warnings": warnings_count,
        },
        "notes": notes,
        "findings": findings,
        "bindings": bindings_table,
        "handlers": form_handlers,
    }


def _print_text_report(report: dict, show_all: bool = False) -> None:
    s = report["summary"]
    print("=== Проверка привязок обычной формы 1С ===")
    print(f"Форма: {report['form']} ({report['size'][0]}x{report['size'][1]})")
    if report["object"]:
        print(f"Объект метаданных: {report['object']} ({report['object_category']})")
    print(
        f"Элементов: {s['elements']}, привязано к данным: {s['bound']}, "
        f"обработчиков: {s['handlers']} (модуль: {'проверен' if report['module_checked'] else 'не проверялся'})"
    )
    for note in report["notes"]:
        print(f"Справка: {note}")

    if not report["findings"]:
        print("Замечаний по привязкам нет.")
    else:
        print(f"\nЗамечания ({len(report['findings'])}: ошибок {s['errors']}, предупреждений {s['warnings']}):")
        for f in report["findings"]:
            tag = "ОШИБКА" if f["severity"] == "error" else "ПРЕДУПР"
            print(f"  [{tag}] [{f['rule']}] {f['message']}")

    if show_all:
        print("\nПривязки элементов:")
        for b in report["bindings"]:
            if not b["bound"] and b["type"] not in _EXPECT_DATA:
                continue
            p_str = b["path"] if b["bound"] else "— (не привязан)"
            t_str = f" [{b['data_type']}]" if b["data_type"] else ""
            print(f"  {b['element']} ({b['type']}): {p_str}{t_str} -> {b['status']}")
            for col in b["columns"]:
                print(f"      колонка {col['name']}: {col['data'] or '—'} -> {col['status']}")


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(
        description="Проверка привязок элементов к данным и обработчикам в обычной форме 1С (form.frm / Form.bin)"
    )
    ap.add_argument("form", help="Путь к form.frm, Form.bin или каталогу формы")
    ap.add_argument("--config", help="Каталог XML-выгрузки конфигурации")
    ap.add_argument("--root-xml", help="Корневой XML внешней обработки или отчёта")
    ap.add_argument("--object-xml", help="Одиночный XML объекта метаданных (например, Catalogs/Товары.xml)")
    ap.add_argument("--form-use", choices=("item", "folder"), help="Назначение формы справочника с группами")
    ap.add_argument("--bsl", help="Явный путь к модулю формы (form.bsl)")
    ap.add_argument("--no-bsl", action="store_true", help="Не проверять обработчики по модулю формы")
    ap.add_argument("--no-auto-object", action="store_true", help="Не подгружать XML родительского объекта автоматически")
    ap.add_argument("--show-all", action="store_true", help="Показать таблицу привязок всех элементов данных")
    ap.add_argument("--json", action="store_true", dest="as_json", help="Вывести результат в JSON")
    ap.add_argument("--strict", action="store_true", help="Считать предупреждения ошибкой (код возврата 2)")
    args = ap.parse_args(argv)

    try:
        report = analyze_form(
            args.form,
            config_dir=args.config,
            root_xml=args.root_xml,
            object_xml=args.object_xml,
            form_use=args.form_use,
            bsl_path=args.bsl,
            no_bsl=args.no_bsl,
            auto_object_xml=not args.no_auto_object,
        )
    except Exception as exc:  # noqa: BLE001
        print(f"Ошибка: {exc}", file=sys.stderr)
        return 1

    if args.as_json:
        print(json.dumps(report, ensure_ascii=False, indent=2))
    else:
        _print_text_report(report, show_all=args.show_all)

    if report["summary"]["errors"] > 0:
        return 2
    if args.strict and report["summary"]["warnings"] > 0:
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
