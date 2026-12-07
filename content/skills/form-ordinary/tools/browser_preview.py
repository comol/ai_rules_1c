#!/usr/bin/env python3
"""Интерактивный браузерный предпросмотр (HTML) обычной формы 1С.

Расширение навыка `form-ordinary` (ai_rules_1c) поверх вендоренного движка
`frm_codec` (dreamadv81/form-ordinary, MIT; см. `NOTICE.md`).
Идея интерактивного превью и проверки растяжения вдохновлена обзорами
инструментов обычных форм и `mussolene/1c_hbk_bsl v0.8.74` (MIT).

Собирает один автономный HTML-файл (без внешних библиотек и сети):
  - точная SVG-отрисовка обычной формы (`frm_codec.render`) при проектном
    размере (`100%`) и пресетах растяжения (`+25%`, `+50%`, `min`, `max`);
  - слои поверх формы: интерактивный инспектор (клик по элементу),
    направляющие (`Guides`), порядок обхода (`TabOrder`), подсветка замечаний;
  - правая панель с вкладками «Инспектор», «Элементы» (поиск/фильтры) и
    «Замечания» (`bindings_lint` + `lint` + `anchors-check`);
  - режим сравнения «До / После» при передаче `--before <старая форма>`;
  - переключение страниц многостраничных панелей (при наличии).
"""

from __future__ import annotations

import argparse
import html
import json
import pathlib
import sys
import webbrowser

_TOOLS_DIR = pathlib.Path(__file__).resolve().parent
_SKILL_ROOT = _TOOLS_DIR.parent
for _p in (str(_SKILL_ROOT), str(_TOOLS_DIR)):
    if _p not in sys.path:
        sys.path.insert(0, _p)

import bindings_lint  # noqa: E402
from frm_codec import (  # noqa: E402
    formsource,
    guides as guides_mod,
    layout,
    lint as lint_mod,
    render as render_mod,
    repair as repair_mod,
    typed,
)
from frm_codec.edit import names as N  # noqa: E402

_BORDER_NAMES = ("Верх", "Низ", "Лево", "Право")
_SIDE_NAMES = {0: "верх", 1: "низ", 2: "лево", 3: "право", 4: "центр X", 5: "центр Y"}
_NOT_FOCUSED = frozenset({"Label", "GroupBox", "PictureBox", "Splitter", "CommandBar", "Panel", "ProgressBar"})
_MAX_PAGES_PER_PANEL = 12


def _parse_sizes(spec: str | None, form) -> list[dict]:
    """Строит перечень пресетов размеров окна `(id, label, w, h)` без дублей."""
    dw, dh = form.width, form.height
    coef = layout.coefficients(form)
    (min_w, max_w), (min_h, max_h), _lims = layout.form_range(form, coef)

    def _clamp_wh(w: int, h: int) -> tuple[int, int]:
        if min_w is not None:
            w = max(w, int(min_w))
        if max_w is not None:
            w = min(w, int(max_w))
        if min_h is not None:
            h = max(h, int(min_h))
        if max_h is not None:
            h = min(h, int(max_h))
        return max(120, int(w)), max(80, int(h))

    tokens = [t.strip() for t in (spec or "100%,+25%,+50%,min,max").split(",") if t.strip()]
    presets: list[dict] = []
    seen_wh: set[tuple[int, int]] = set()

    for tok in tokens:
        low = tok.lower()
        if low in ("100%", "design", "default"):
            w, h, label = dw, dh, f"100% ({dw}×{dh})"
        elif low == "min":
            mw = int(min_w) if min_w is not None else max(120, round(dw * 0.75))
            mh = int(min_h) if min_h is not None else max(80, round(dh * 0.75))
            w, h = _clamp_wh(mw, mh)
            label = f"min ({w}×{h})"
        elif low == "max":
            xw = int(max_w) if max_w is not None else round(dw * 1.75)
            xh = int(max_h) if max_h is not None else round(dh * 1.6)
            w, h = _clamp_wh(xw, xh)
            label = f"max ({w}×{h})"
        elif low.startswith("+") and low.endswith("%"):
            pct = float(low[1:-1])
            w, h = _clamp_wh(round(dw * (1.0 + pct / 100.0)), round(dh * (1.0 + pct / 100.0)))
            label = f"{tok} ({w}×{h})"
        elif "x" in low:
            pw, ph = low.split("x", 1)
            w, h = max(120, int(pw)), max(80, int(ph))
            label = f"{w}×{h}"
        else:
            raise ValueError(f"неизвестный формат размера «{tok}» (ожидается 100%, +25%, min, max или ШxВ)")

        if (w, h) in seen_wh and low != "100%":
            continue
        seen_wh.add((w, h))
        presets.append({"id": f"s{len(presets)}", "token": tok, "label": label, "w": w, "h": h})

    if not presets:
        presets.append({"id": "s0", "token": "100%", "label": f"100% ({dw}×{dh})", "w": dw, "h": dh})
    return presets


def _rule_str(rule, form) -> str:
    if rule is None:
        return "—"
    if rule.obj == 0:
        target = "Форма"
    elif rule.obj in form.items:
        target = form.items[rule.obj].name or f"#{rule.obj}"
    else:
        target = f"#{rule.obj}"
    side = _SIDE_NAMES.get(rule.side, str(rule.side))
    sign = "+" if rule.off >= 0 else ""
    return f"{target}.{side} {sign}{rule.off}"


def _extract_guides(doc, dw: int, dh: int) -> list[dict]:
    out: list[dict] = []
    for idx, g in guides_mod._all_guides(doc):
        if not isinstance(g, dict):
            continue
        coord = g.get(N.GUIDE_COORD)
        if not isinstance(coord, int) or isinstance(coord, bool):
            continue
        orient = g.get("u2")
        order = g.get(N.GUIDE_ORDER)
        page = g.get(N.GUIDE_PAGE, 0)
        offset = g.get("u7", 0)
        axis = "v" if orient == 1 else "h"
        kind = {1: "левая", 2: "верхняя", 3: "правая", 4: "нижняя"}.get(order, "внутр.")
        out.append(
            {
                "id": idx,
                "axis": axis,
                "coord": coord,
                "order": order,
                "kind": kind,
                "page": page if isinstance(page, int) else 0,
                "offset": offset if isinstance(offset, int) else 0,
                "design_w": dw,
                "design_h": dh,
            }
        )
    return out


def _collect_tab_order(form) -> dict[int, int]:
    """Сопоставляет `item.index -> порядковый номер обхода (1..N)` для видимых фокусируемых элементов."""
    rows: list[tuple[int, int, int, int]] = []
    for item in form.items.values():
        if not item.visible or item.type in _NOT_FOCUSED:
            continue
        coords = item.coords if isinstance(item.coords, dict) else {}
        tab = coords.get(N.TAB_ORDER)
        if isinstance(tab, int) and not isinstance(tab, bool):
            rows.append((item.holder, item.page, tab, item.index))
    rows.sort()
    return {idx: pos for pos, (_h, _p, _t, idx) in enumerate(rows, 1)}


def _is_enabled(node) -> bool:
    level = [node]
    while level:
        nxt = []
        for block in level:
            if not isinstance(block, dict):
                continue
            for key, value in block.items():
                if key == N.ELEMENTS:
                    continue
                if key == "enabled" and isinstance(value, bool):
                    return value
                if isinstance(value, dict):
                    nxt.append(value)
        level = nxt
    return True


def _detect_panels(form, doc) -> list[dict]:
    """Многостраничные панели верхнего уровня для переключения страниц в превью."""
    panels: list[dict] = []
    for item in form.items.values():
        if item.type != "Panel" or item.holder != 0 or not item.visible:
            continue
        page_names = render_mod.page_names_of(form, item.index)
        if len(page_names) <= 1:
            continue
        pages = []
        for p_idx, pname in enumerate(page_names[:_MAX_PAGES_PER_PANEL]):
            pages.append({"index": p_idx, "name": pname or f"Страница {p_idx + 1}"})
        panels.append({"index": item.index, "name": item.name or f"Панель#{item.index}", "pages": pages})
    return panels


def _collect_diagnostics(doc, form, bindings_report: dict, config=None) -> list[dict]:
    diags: list[dict] = []
    name_to_idx: dict[str, int] = {}
    for item in form.items.values():
        name_to_idx[item.qualified()] = item.index
        if item.name and item.name not in name_to_idx:
            name_to_idx[item.name] = item.index

    # 1. Замечания bindings_lint
    for f in bindings_report.get("findings", []):
        diags.append(
            {
                "source": "bindings",
                "rule": f["rule"],
                "severity": f["severity"],
                "element": f.get("element") or "",
                "element_index": f.get("element_index"),
                "message": f["message"],
            }
        )

    # 2. Замечания lint
    try:
        lint_res = lint_mod.lint(doc, config=config)
        for rem in lint_res.remarks:
            el_idx = None
            where = rem.where or ""
            if where in name_to_idx:
                el_idx = name_to_idx[where]
            else:
                for nm, idx in name_to_idx.items():
                    if nm and f"«{nm}»" in rem.text:
                        el_idx = idx
                        break
            diags.append(
                {
                    "source": "lint",
                    "rule": rem.rule,
                    "severity": "warning",
                    "element": where,
                    "element_index": el_idx,
                    "message": rem.text,
                }
            )
    except Exception as exc:  # noqa: BLE001
        diags.append(
            {
                "source": "lint",
                "rule": "lint:skipped",
                "severity": "info",
                "element": "",
                "element_index": None,
                "message": f"линтер ритма не выполнен: {exc}",
            }
        )

    # 3. Замечания anchors-check (repair.diagnose)
    try:
        diag = repair_mod.diagnose(doc)
        for af in diag.findings:
            culprit = af.culprits[0] if af.culprits else ""
            el_idx = name_to_idx.get(culprit)
            if el_idx is None and culprit:
                el_idx = name_to_idx.get(culprit.split("/")[-1])
            diags.append(
                {
                    "source": "anchors",
                    "rule": f"anchors:{af.kind}",
                    "severity": "error" if af.kind in ("cycle", "no_stretch") else "warning",
                    "element": culprit,
                    "element_index": el_idx,
                    "message": af.words,
                }
            )
    except Exception as exc:  # noqa: BLE001
        diags.append(
            {
                "source": "anchors",
                "rule": "anchors:skipped",
                "severity": "info",
                "element": "",
                "element_index": None,
                "message": f"диагностика привязок не выполнена: {exc}",
            }
        )
    return diags


def _item_wh_box(item) -> list[int]:
    x1, y1, x2, y2 = item.box
    return [x1, y1, x2 - x1, y2 - y1]


def _build_diff(before_doc, after_doc) -> dict:
    """Сравнивает «до» и «после» по индексам элементов, возвращая SVG «до» и карту изменений."""
    b_form = layout.read(before_doc)
    a_form = layout.read(after_doc)
    b_ren = render_mod.render(before_doc)
    a_ren = render_mod.render(after_doc)

    b_boxes = {it.index: box for it, box in b_ren.items}
    a_boxes = {it.index: box for it, box in a_ren.items}
    b_items = dict(b_form.items)
    a_items = dict(a_form.items)

    added, moved, renamed, removed = [], [], [], []
    status_by_after: dict[int, str] = {}
    status_by_before: dict[int, str] = {}

    for idx, it in a_items.items():
        if idx not in b_items:
            added.append({"index": idx, "name": it.qualified(), "type": it.type, "box": list(a_boxes[idx]) if idx in a_boxes else _item_wh_box(it)})
            status_by_after[idx] = "added"
        else:
            old = b_items[idx]
            if old.name != it.name:
                renamed.append({"index": idx, "before": old.name, "after": it.name, "type": it.type})
                status_by_after[idx] = "renamed"
                status_by_before[idx] = "renamed"
            if b_boxes.get(idx) != a_boxes.get(idx):
                moved.append(
                    {
                        "index": idx,
                        "name": it.qualified(),
                        "type": it.type,
                        "before_box": list(b_boxes[idx]) if idx in b_boxes else _item_wh_box(old),
                        "after_box": list(a_boxes[idx]) if idx in a_boxes else _item_wh_box(it),
                    }
                )
                status_by_after[idx] = "moved"
                status_by_before[idx] = "moved"

    for idx, old in b_items.items():
        if idx not in a_items:
            removed.append({"index": idx, "name": old.qualified(), "type": old.type, "box": list(b_boxes[idx]) if idx in b_boxes else _item_wh_box(old)})
            status_by_before[idx] = "removed"

    return {
        "before_size": [b_form.width, b_form.height],
        "before_svg": b_ren.svg,
        "before_boxes": {str(k): list(v) for k, v in b_boxes.items()},
        "status_after": {str(k): v for k, v in status_by_after.items()},
        "status_before": {str(k): v for k, v in status_by_before.items()},
        "summary": {
            "added": len(added),
            "moved": len(moved),
            "renamed": len(renamed),
            "removed": len(removed),
        },
        "added": added,
        "moved": moved,
        "renamed": renamed,
        "removed": removed,
    }


def build_preview_data(
    form_path: str | pathlib.Path,
    before_path: str | pathlib.Path | None = None,
    config_dir: str | None = None,
    root_xml: str | None = None,
    object_xml: str | None = None,
    form_use: str | None = None,
    bsl_path: str | None = None,
    no_bsl: bool = False,
    sizes_spec: str | None = None,
    auto_object_xml: bool = True,
) -> dict:
    """Готовит полную модель данных для интерактивного HTML-превью."""
    path = pathlib.Path(form_path)
    doc = typed.decode(formsource.read_form_node(path))
    form = layout.read(doc)
    coef = layout.coefficients(form)

    config, _meta_notes = bindings_lint._load_metadata(
        path,
        config_dir=config_dir,
        root_xml=root_xml,
        object_xml=object_xml,
        auto_object_xml=auto_object_xml,
    )
    b_report = bindings_lint.analyze_form(
        path,
        config_dir=config_dir,
        root_xml=root_xml,
        object_xml=object_xml,
        form_use=form_use,
        bsl_path=bsl_path,
        no_bsl=no_bsl,
        auto_object_xml=auto_object_xml,
    )
    diagnostics = _collect_diagnostics(doc, form, b_report, config=config)

    bind_by_idx = {b["index"]: b for b in b_report["bindings"]}
    handlers_by_el: dict[str, list[dict]] = {}
    form_level_handlers: list[dict] = []
    for h in b_report["handlers"]:
        if h["owner"] == "form" or not h.get("element"):
            form_level_handlers.append(h)
        else:
            key = h["element"].split("/")[0]
            handlers_by_el.setdefault(key, []).append(h)

    tab_orders = _collect_tab_order(form)
    presets = _parse_sizes(sizes_spec, form)

    # Рендерим пресеты размеров (если нестандартный размер падает из-за цикла привязок — пропускаем с пометкой)
    views: dict[str, dict] = {}
    ok_presets: list[dict] = []
    for pr in presets:
        try:
            ren = render_mod.render(doc, width=pr["w"], height=pr["h"])
        except Exception as exc:  # noqa: BLE001
            if pr is presets[0] or pr["token"].lower() in ("100%", "design", "default"):
                raise
            b_report["notes"].append(f"пресет {pr['label']} пропущен: {exc}")
            continue
        boxes = {str(it.index): list(box) for it, box in ren.items}
        views[pr["id"]] = {
            "id": pr["id"],
            "label": pr["label"],
            "w": pr["w"],
            "h": pr["h"],
            "svg": ren.svg,
            "boxes": boxes,
            "notes": list(ren.notes),
        }
        ok_presets.append(pr)
    presets = ok_presets

    # Многостраничные панели: рендер вкладок при проектном размере
    panels = _detect_panels(form, doc)
    page_views: dict[str, dict] = {}
    for pnl in panels:
        for pg in pnl["pages"]:
            key = f"p{pnl['index']}_{pg['index']}"
            ren = render_mod.render(doc, width=form.width, height=form.height, shown={pnl["index"]: pg["index"]})
            page_views[key] = {
                "panel": pnl["index"],
                "page": pg["index"],
                "w": form.width,
                "h": form.height,
                "svg": ren.svg,
                "boxes": {str(it.index): list(box) for it, box in ren.items},
            }

    # Карточки элементов для инспектора
    elements: list[dict] = []
    for holder in form.holders.values():
        for item in holder.children:
            c = coef.get(item.index, (0.0, 0.0, 0.0, 0.0))
            h_code = layout.horizontal_behaviour(c[2], c[3])
            v_code = layout.vertical_behaviour(c[0], c[1])
            h_words = layout.behaviour_words(h_code, 0)
            v_words = layout.behaviour_words(v_code, 1)

            anchor_rows = []
            for b_idx, (r1, r2) in enumerate(item.rules):
                txt = _rule_str(r1, form)
                if r2 is not None:
                    txt += f" | {_rule_str(r2, form)}"
                anchor_rows.append({"border": _BORDER_NAMES[b_idx], "rule": txt})

            b_info = bind_by_idx.get(item.index) or {}
            el_handlers = handlers_by_el.get(item.qualified(), []) or handlers_by_el.get(item.name, [])
            x1, y1, x2, y2 = item.box
            elements.append(
                {
                    "index": item.index,
                    "name": item.name,
                    "qualified": item.qualified(),
                    "type": item.type,
                    "holder": holder.name,
                    "holder_id": item.holder,
                    "page": item.page,
                    "visible": bool(item.visible),
                    "enabled": _is_enabled(item.node),
                    "design_box": [x1, y1, x2 - x1, y2 - y1],
                    "tab_order": tab_orders.get(item.index),
                    "h_behavior": h_words,
                    "v_behavior": v_words,
                    "anchors": anchor_rows,
                    "binding": {
                        "bound": bool(b_info.get("bound")),
                        "path": b_info.get("path", ""),
                        "data_type": b_info.get("data_type", ""),
                        "status": b_info.get("status", "ok"),
                        "columns": b_info.get("columns", []),
                    },
                    "handlers": [
                        {
                            "event": h["event"],
                            "procedure": h["procedure"],
                            "element": h.get("element") or "",
                            "found": h.get("found"),
                        }
                        for h in el_handlers
                    ],
                }
            )

    diff_data = None
    if before_path:
        b_doc = typed.decode(formsource.read_form_node(pathlib.Path(before_path)))
        diff_data = _build_diff(b_doc, doc)

    return {
        "title": path.parent.parent.name if path.name.lower() in ("form.bin", "form.frm") and path.parent.name.lower() == "ext" else path.name,
        "form_path": str(path),
        "object": b_report["object"],
        "object_category": b_report["object_category"],
        "design_size": [form.width, form.height],
        "presets": presets,
        "views": views,
        "panels": panels,
        "page_views": page_views,
        "guides": _extract_guides(doc, form.width, form.height),
        "elements": elements,
        "form_handlers": form_level_handlers,
        "diagnostics": diagnostics,
        "notes": b_report["notes"],
        "summary": {
            **b_report["summary"],
            "diag_errors": sum(1 for d in diagnostics if d["severity"] == "error"),
            "diag_warnings": sum(1 for d in diagnostics if d["severity"] == "warning"),
            "diag_total": len(diagnostics),
        },
        "diff": diff_data,
    }


_HTML_TEMPLATE = """<!doctype html>
<html lang="ru">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>__PAGE_TITLE__ — предпросмотр обычной формы 1С</title>
<style>
  :root {
    --bg: #f3f4f6;
    --panel: #ffffff;
    --border: #d1d5db;
    --text: #1f2937;
    --muted: #6b7280;
    --accent: #2563eb;
    --err: #dc2626;
    --warn: #d97706;
    --ok: #16a34a;
  }
  * { box-sizing: border-box; }
  body {
    margin: 0; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Arial, sans-serif;
    font-size: 13px; color: var(--text); background: var(--bg);
    display: flex; flex-direction: column; height: 100vh; overflow: hidden;
  }
  header {
    background: var(--panel); border-bottom: 1px solid var(--border);
    padding: 8px 14px; display: flex; flex-wrap: wrap; align-items: center; gap: 10px;
  }
  .title-block { margin-right: auto; }
  .title-block h1 { margin: 0; font-size: 15px; font-weight: 600; }
  .title-block .sub { font-size: 11px; color: var(--muted); }
  .toolbar {
    background: #fafafa; border-bottom: 1px solid var(--border);
    padding: 6px 14px; display: flex; flex-wrap: wrap; align-items: center; gap: 12px;
  }
  .grp { display: flex; align-items: center; gap: 4px; }
  .grp-label { font-size: 11px; color: var(--muted); margin-right: 4px; }
  button.btn {
    border: 1px solid var(--border); background: #fff; color: var(--text);
    padding: 3px 8px; border-radius: 4px; cursor: pointer; font-size: 12px;
  }
  button.btn:hover { background: #eff6ff; border-color: #93c5fd; }
  button.btn.active { background: var(--accent); color: #fff; border-color: var(--accent); }
  label.chk { display: inline-flex; align-items: center; gap: 4px; cursor: pointer; font-size: 12px; user-select: none; }
  select { border: 1px solid var(--border); border-radius: 4px; padding: 2px 6px; font-size: 12px; background: #fff; }
  .main { display: flex; flex: 1; min-height: 0; }
  .stage {
    flex: 1; overflow: auto; padding: 20px; display: flex; align-items: flex-start;
    justify-content: flex-start; gap: 20px; background: #e5e7eb;
  }
  .canvas-card {
    background: #fff; border: 1px solid #9ca3af; box-shadow: 0 4px 14px rgba(0,0,0,0.12);
    border-radius: 4px; overflow: hidden; flex: 0 0 auto;
  }
  .canvas-bar {
    background: linear-gradient(180deg, #e0ecff, #c7dcff); color: #1e3a8a;
    padding: 4px 10px; font-size: 12px; font-weight: 600; border-bottom: 1px solid #93c5fd;
    display: flex; justify-content: space-between; gap: 12px;
  }
  .canvas-wrap { position: relative; transform-origin: top left; }
  .canvas-wrap svg.form-svg { display: block; }
  .overlay-svg { position: absolute; top: 0; left: 0; pointer-events: none; }
  .overlay-svg .hit { pointer-events: all; cursor: pointer; fill: transparent; stroke: transparent; }
  .overlay-svg .hit:hover { fill: rgba(37, 99, 235, 0.12); stroke: #2563eb; stroke-width: 1.5; }
  .overlay-svg .hit.selected { fill: rgba(37, 99, 235, 0.18); stroke: #1d4ed8; stroke-width: 2; }
  .sidebar {
    width: 380px; min-width: 300px; max-width: 48vw; background: var(--panel);
    border-left: 1px solid var(--border); display: flex; flex-direction: column; min-height: 0;
  }
  .tabs { display: flex; border-bottom: 1px solid var(--border); background: #f9fafb; }
  .tab {
    flex: 1; padding: 8px 6px; text-align: center; cursor: pointer; font-weight: 600; font-size: 12px;
    border-bottom: 2px solid transparent; color: var(--muted);
  }
  .tab.active { color: var(--accent); border-bottom-color: var(--accent); background: #fff; }
  .tab-body { flex: 1; overflow: auto; padding: 12px; }
  .badge {
    display: inline-block; padding: 1px 6px; border-radius: 10px; font-size: 11px; font-weight: 600;
  }
  .b-err { background: #fee2e2; color: #991b1b; }
  .b-warn { background: #fef3c7; color: #92400e; }
  .b-ok { background: #dcfce7; color: #166534; }
  .b-info { background: #e0f2fe; color: #075985; }
  .kv { width: 100%; border-collapse: collapse; margin: 6px 0 12px; font-size: 12px; }
  .kv th, .kv td { border-bottom: 1px solid #f3f4f6; padding: 4px 6px; text-align: left; vertical-align: top; }
  .kv th { color: var(--muted); font-weight: 500; width: 38%; }
  .sec-h { font-size: 12px; font-weight: 700; margin: 12px 0 6px; color: #374151; text-transform: uppercase; letter-spacing: 0.03em; }
  .list-item {
    border: 1px solid var(--border); border-radius: 4px; padding: 6px 8px; margin-bottom: 6px;
    cursor: pointer; background: #fff;
  }
  .list-item:hover { border-color: var(--accent); background: #f8fafc; }
  .list-item.selected { border-color: var(--accent); background: #eff6ff; }
  .list-item .meta { font-size: 11px; color: var(--muted); margin-top: 2px; }
  .search-box { width: 100%; padding: 6px 8px; border: 1px solid var(--border); border-radius: 4px; margin-bottom: 8px; font-size: 12px; }
  .tooltip {
    position: fixed; pointer-events: none; z-index: 9999; background: rgba(17,24,39,0.92); color: #fff;
    padding: 4px 8px; border-radius: 4px; font-size: 11px; display: none; max-width: 320px;
  }
  .empty { color: var(--muted); font-style: italic; padding: 8px 0; }
  .legend { display: flex; flex-wrap: wrap; gap: 8px; font-size: 11px; color: var(--muted); }
  .dot { display: inline-block; width: 9px; height: 9px; border-radius: 2px; margin-right: 3px; vertical-align: middle; }
</style>
</head>
<body>
<header>
  <div class="title-block">
    <h1 id="hdr-title"></h1>
    <div class="sub" id="hdr-sub"></div>
  </div>
  <div id="hdr-badges"></div>
</header>
<div class="toolbar">
  <div class="grp" id="size-group"><span class="grp-label">Окно:</span></div>
  <div class="grp">
    <span class="grp-label">Масштаб:</span>
    <select id="zoom-sel">
      <option value="0.75">75%</option>
      <option value="1" selected>100%</option>
      <option value="1.25">125%</option>
      <option value="1.5">150%</option>
    </select>
  </div>
  <div class="grp" id="panel-group" style="display:none"><span class="grp-label">Вкладка:</span></div>
  <div class="grp" id="diff-group" style="display:none"><span class="grp-label">Сравнение:</span></div>
  <div class="grp">
    <label class="chk"><input type="checkbox" id="chk-inspect" checked> Инспектор</label>
    <label class="chk"><input type="checkbox" id="chk-guides"> Направляющие</label>
    <label class="chk"><input type="checkbox" id="chk-tab"> Порядок обхода</label>
    <label class="chk"><input type="checkbox" id="chk-issues" checked> Проблемы</label>
  </div>
</div>
<div class="main">
  <div class="stage" id="stage"></div>
  <aside class="sidebar">
    <div class="tabs">
      <div class="tab active" data-tab="inspector">Инспектор</div>
      <div class="tab" data-tab="elements">Элементы</div>
      <div class="tab" data-tab="diagnostics" id="tab-diag">Замечания</div>
    </div>
    <div class="tab-body" id="tab-body"></div>
  </aside>
</div>
<div class="tooltip" id="tooltip"></div>
<script id="preview-data" type="application/json">__JSON_DATA__</script>
<script>
(function() {
  const DATA = JSON.parse(document.getElementById('preview-data').textContent);
  const elByIdx = new Map(DATA.elements.map(e => [String(e.index), e]));
  const diagsByIdx = new Map();
  for (const d of DATA.diagnostics) {
    if (d.element_index !== null && d.element_index !== undefined) {
      const k = String(d.element_index);
      if (!diagsByIdx.has(k)) diagsByIdx.set(k, []);
      diagsByIdx.get(k).push(d);
    }
  }

  let state = {
    presetId: DATA.presets[0].id,
    pageKey: null,
    diffMode: DATA.diff ? 'side' : 'after',
    zoom: 1,
    selectedIdx: null,
    activeTab: 'inspector',
    search: '',
    onlyIssues: false,
    onlyUnbound: false,
  };

  function esc(s) {
    return String(s == null ? '' : s)
      .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
  }

  // Header
  document.getElementById('hdr-title').textContent = DATA.title + (DATA.object ? ' — ' + DATA.object : '');
  document.getElementById('hdr-sub').textContent =
    DATA.form_path + ' · проектный размер ' + DATA.design_size[0] + '×' + DATA.design_size[1] +
    ' · элементов: ' + DATA.summary.elements + ', привязано: ' + DATA.summary.bound;
  const badges = [];
  if (DATA.summary.diag_errors > 0) badges.push('<span class="badge b-err">Ошибок: ' + DATA.summary.diag_errors + '</span>');
  if (DATA.summary.diag_warnings > 0) badges.push('<span class="badge b-warn">Предупреждений: ' + DATA.summary.diag_warnings + '</span>');
  if (DATA.summary.diag_errors === 0 && DATA.summary.diag_warnings === 0) badges.push('<span class="badge b-ok">Ошибок нет</span>');
  if (DATA.diff) {
    const ds = DATA.diff.summary;
    badges.push('<span class="badge b-info">Diff: +' + ds.added + ' ~' + ds.moved + ' -' + ds.removed + '</span>');
  }
  document.getElementById('hdr-badges').innerHTML = badges.join(' ');
  document.getElementById('tab-diag').textContent = 'Замечания (' + DATA.diagnostics.length + ')';

  // Size preset buttons
  const sizeGroup = document.getElementById('size-group');
  for (const pr of DATA.presets) {
    const b = document.createElement('button');
    b.className = 'btn' + (pr.id === state.presetId ? ' active' : '');
    b.textContent = pr.label;
    b.dataset.preset = pr.id;
    b.onclick = () => {
      state.presetId = pr.id;
      state.pageKey = null;
      syncToolbar();
      renderStage();
    };
    sizeGroup.appendChild(b);
  }

  // Panel page selector
  if (DATA.panels && DATA.panels.length > 0) {
    const pg = document.getElementById('panel-group');
    pg.style.display = 'flex';
    const sel = document.createElement('select');
    sel.id = 'page-sel';
    const opt0 = document.createElement('option');
    opt0.value = '';
    opt0.textContent = 'По умолчанию';
    sel.appendChild(opt0);
    for (const pnl of DATA.panels) {
      for (const p of pnl.pages) {
        const opt = document.createElement('option');
        opt.value = 'p' + pnl.index + '_' + p.index;
        opt.textContent = pnl.name + ': ' + p.name;
        sel.appendChild(opt);
      }
    }
    sel.onchange = () => {
      state.pageKey = sel.value || null;
      if (state.pageKey) state.presetId = DATA.presets[0].id;
      syncToolbar();
      renderStage();
    };
    pg.appendChild(sel);
  }

  // Diff mode selector
  if (DATA.diff) {
    const dg = document.getElementById('diff-group');
    dg.style.display = 'flex';
    for (const [mode, lbl] of [['side', 'До | После'], ['after', 'После'], ['before', 'До']]) {
      const b = document.createElement('button');
      b.className = 'btn' + (mode === state.diffMode ? ' active' : '');
      b.textContent = lbl;
      b.dataset.diff = mode;
      b.onclick = () => { state.diffMode = mode; syncToolbar(); renderStage(); };
      dg.appendChild(b);
    }
  }

  document.getElementById('zoom-sel').onchange = (e) => {
    state.zoom = parseFloat(e.target.value) || 1;
    renderStage();
  };
  for (const id of ['chk-inspect', 'chk-guides', 'chk-tab', 'chk-issues']) {
    document.getElementById(id).onchange = () => renderStage();
  }

  document.querySelectorAll('.tab').forEach(t => {
    t.onclick = () => {
      state.activeTab = t.dataset.tab;
      document.querySelectorAll('.tab').forEach(x => x.classList.toggle('active', x.dataset.tab === state.activeTab));
      renderSidebar();
    };
  });

  function syncToolbar() {
    sizeGroup.querySelectorAll('button.btn').forEach(b => {
      b.classList.toggle('active', !state.pageKey && b.dataset.preset === state.presetId);
    });
    const ps = document.getElementById('page-sel');
    if (ps) ps.value = state.pageKey || '';
    const dg = document.getElementById('diff-group');
    dg.querySelectorAll('button.btn').forEach(b => {
      b.classList.toggle('active', b.dataset.diff === state.diffMode);
    });
  }

  function currentView() {
    if (state.pageKey && DATA.page_views[state.pageKey]) return DATA.page_views[state.pageKey];
    return DATA.views[state.presetId];
  }

  function buildOverlaySvg(w, h, boxes, isBefore) {
    const showInspect = document.getElementById('chk-inspect').checked;
    const showGuides = document.getElementById('chk-guides').checked;
    const showTab = document.getElementById('chk-tab').checked;
    const showIssues = document.getElementById('chk-issues').checked;

    const parts = ['<svg class="overlay-svg" xmlns="http://www.w3.org/2000/svg" width="' + w + '" height="' + h + '" viewBox="0 0 ' + w + ' ' + h + '">'];

    // Guides
    if (showGuides && !isBefore) {
      for (const g of DATA.guides) {
        if (g.page !== 0) continue;
        let c = g.coord;
        if (g.axis === 'v' && g.order === 3) c = w - g.offset;
        if (g.axis === 'h' && g.order === 4) c = h - g.offset;
        if (g.axis === 'v') {
          parts.push('<line x1="' + c + '" y1="0" x2="' + c + '" y2="' + h + '" stroke="#0ea5e9" stroke-width="1" stroke-dasharray="4,3"/>');
          parts.push('<text x="' + (c + 2) + '" y="11" font-size="9" fill="#0369a1">x=' + c + '</text>');
        } else {
          parts.push('<line x1="0" y1="' + c + '" x2="' + w + '" y2="' + c + '" stroke="#0ea5e9" stroke-width="1" stroke-dasharray="4,3"/>');
          parts.push('<text x="2" y="' + (c - 2) + '" font-size="9" fill="#0369a1">y=' + c + '</text>');
        }
      }
    }

    // Diff outlines
    if (DATA.diff) {
      const map = isBefore ? DATA.diff.status_before : DATA.diff.status_after;
      const colors = { added: '#16a34a', moved: '#ea580c', removed: '#dc2626', renamed: '#2563eb' };
      for (const [idx, kind] of Object.entries(map)) {
        const b = boxes[idx];
        if (!b) continue;
        const col = colors[kind] || '#6b7280';
        const dash = (isBefore && kind === 'moved') ? ' stroke-dasharray="4,2"' : '';
        parts.push('<rect x="' + b[0] + '" y="' + b[1] + '" width="' + b[2] + '" height="' + b[3] + '" fill="none" stroke="' + col + '" stroke-width="2"' + dash + '/>');
      }
    }

    // Issue highlights
    if (showIssues && !isBefore) {
      for (const [idx, ds] of diagsByIdx.entries()) {
        const b = boxes[idx];
        if (!b) continue;
        const hasErr = ds.some(d => d.severity === 'error');
        const col = hasErr ? '#dc2626' : '#d97706';
        parts.push('<rect x="' + b[0] + '" y="' + b[1] + '" width="' + b[2] + '" height="' + b[3] + '" fill="none" stroke="' + col + '" stroke-width="2" stroke-dasharray="5,2"/>');
      }
    }

    // TabOrder badges
    if (showTab && !isBefore) {
      for (const el of DATA.elements) {
        if (!el.tab_order) continue;
        const b = boxes[String(el.index)];
        if (!b) continue;
        const tx = Math.max(0, b[0]);
        const ty = Math.max(0, b[1]);
        parts.push('<rect x="' + tx + '" y="' + ty + '" width="18" height="13" rx="2" fill="#1d4ed8" fill-opacity="0.88"/>');
        parts.push('<text x="' + (tx + 9) + '" y="' + (ty + 10) + '" text-anchor="middle" font-size="9" font-weight="700" fill="#fff">' + el.tab_order + '</text>');
      }
    }

    // Interactive hitboxes (leaf controls drawn last so nested items win clicks over panels)
    if (showInspect && !isBefore) {
      const entries = Object.entries(boxes).sort((a, b) => {
        const ea = elByIdx.get(a[0]), eb = elByIdx.get(b[0]);
        const pa = (ea && (ea.type === 'Panel' || ea.type === 'GroupBox')) ? 0 : 1;
        const pb = (eb && (eb.type === 'Panel' || eb.type === 'GroupBox')) ? 0 : 1;
        if (pa !== pb) return pa - pb;
        return (b[1][2] * b[1][3]) - (a[1][2] * a[1][3]);
      });
      for (const [idx, b] of entries) {
        const cls = 'hit' + (state.selectedIdx === idx ? ' selected' : '');
        parts.push('<rect class="' + cls + '" data-idx="' + idx + '" x="' + b[0] + '" y="' + b[1] + '" width="' + Math.max(4, b[2]) + '" height="' + Math.max(4, b[3]) + '"/>');
      }
    }

    parts.push('</svg>');
    return parts.join('');
  }

  function makeCanvasCard(title, w, h, svgHtml, boxes, isBefore) {
    const card = document.createElement('div');
    card.className = 'canvas-card';
    const bar = document.createElement('div');
    bar.className = 'canvas-bar';
    bar.innerHTML = '<span>' + esc(title) + '</span><span>' + w + '×' + h + ' px</span>';
    card.appendChild(bar);

    const outer = document.createElement('div');
    outer.style.width = Math.ceil(w * state.zoom) + 'px';
    outer.style.height = Math.ceil(h * state.zoom) + 'px';
    outer.style.overflow = 'hidden';

    const wrap = document.createElement('div');
    wrap.className = 'canvas-wrap';
    wrap.style.width = w + 'px';
    wrap.style.height = h + 'px';
    wrap.style.transform = 'scale(' + state.zoom + ')';
    wrap.innerHTML = svgHtml.replace('<svg ', '<svg class="form-svg" ') + buildOverlaySvg(w, h, boxes, isBefore);

    if (!isBefore) {
      const tip = document.getElementById('tooltip');
      wrap.querySelectorAll('.hit').forEach(r => {
        const idx = r.dataset.idx;
        const el = elByIdx.get(idx);
        r.onmouseenter = (ev) => {
          if (!el) return;
          const btxt = el.binding.bound ? (' · Данные: ' + el.binding.path) : '';
          tip.textContent = el.qualified + ' (' + el.type + ')' + btxt;
          tip.style.display = 'block';
          tip.style.left = (ev.clientX + 12) + 'px';
          tip.style.top = (ev.clientY + 12) + 'px';
        };
        r.onmousemove = (ev) => {
          tip.style.left = (ev.clientX + 12) + 'px';
          tip.style.top = (ev.clientY + 12) + 'px';
        };
        r.onmouseleave = () => { tip.style.display = 'none'; };
        r.onclick = () => {
          state.selectedIdx = idx;
          state.activeTab = 'inspector';
          document.querySelectorAll('.tab').forEach(x => x.classList.toggle('active', x.dataset.tab === 'inspector'));
          renderStage();
          renderSidebar();
        };
      });
    }

    outer.appendChild(wrap);
    card.appendChild(outer);
    return card;
  }

  function renderStage() {
    const stage = document.getElementById('stage');
    stage.innerHTML = '';
    const v = currentView();
    if (DATA.diff && (state.diffMode === 'before' || state.diffMode === 'side')) {
      stage.appendChild(makeCanvasCard('До правки', DATA.diff.before_size[0], DATA.diff.before_size[1], DATA.diff.before_svg, DATA.diff.before_boxes, true));
    }
    if (!DATA.diff || state.diffMode === 'after' || state.diffMode === 'side') {
      const lbl = DATA.diff ? 'После правки' : (DATA.title || 'Обычная форма');
      stage.appendChild(makeCanvasCard(lbl, v.w, v.h, v.svg, v.boxes, false));
    }
  }

  function selectElement(idx) {
    state.selectedIdx = String(idx);
    state.activeTab = 'inspector';
    document.querySelectorAll('.tab').forEach(x => x.classList.toggle('active', x.dataset.tab === 'inspector'));
    renderStage();
    renderSidebar();
  }

  function renderInspector(body) {
    if (!state.selectedIdx || !elByIdx.has(state.selectedIdx)) {
      let htmlOut = '<div class="empty">Нажмите на элемент на форме или выберите его во вкладке «Элементы».</div>';
      htmlOut += '<div class="sec-h">Свойства формы</div><table class="kv">';
      htmlOut += '<tr><th>Проектный размер</th><td>' + DATA.design_size[0] + '×' + DATA.design_size[1] + ' px</td></tr>';
      htmlOut += '<tr><th>Объект</th><td>' + esc(DATA.object || '—') + (DATA.object_category ? ' (' + esc(DATA.object_category) + ')' : '') + '</td></tr>';
      htmlOut += '<tr><th>Элементов</th><td>' + DATA.summary.elements + ' (с данными: ' + DATA.summary.bound + ')</td></tr>';
      htmlOut += '<tr><th>Обработчиков</th><td>' + DATA.summary.handlers + '</td></tr></table>';
      if (DATA.form_handlers.length > 0) {
        htmlOut += '<div class="sec-h">События формы</div><table class="kv">';
        for (const h of DATA.form_handlers) {
          const st = h.found === true ? '<span class="badge b-ok">OK</span>' : (h.found === false ? '<span class="badge b-err">нет в BSL</span>' : '');
          htmlOut += '<tr><th>' + esc(h.event) + '</th><td>' + esc(h.procedure) + ' ' + st + '</td></tr>';
        }
        htmlOut += '</table>';
      }
      if (DATA.notes.length > 0) {
        htmlOut += '<div class="sec-h">Справка</div>';
        for (const n of DATA.notes) htmlOut += '<div style="font-size:12px;color:#4b5563;margin-bottom:4px;">• ' + esc(n) + '</div>';
      }
      if (DATA.diff) {
        htmlOut += '<div class="sec-h">Легенда Diff</div><div class="legend">';
        htmlOut += '<span><i class="dot" style="background:#16a34a"></i>новый (' + DATA.diff.summary.added + ')</span>';
        htmlOut += '<span><i class="dot" style="background:#ea580c"></i>сдвинут/размер (' + DATA.diff.summary.moved + ')</span>';
        htmlOut += '<span><i class="dot" style="background:#dc2626"></i>удалён (' + DATA.diff.summary.removed + ')</span>';
        htmlOut += '<span><i class="dot" style="background:#2563eb"></i>переименован (' + DATA.diff.summary.renamed + ')</span></div>';
      }
      body.innerHTML = htmlOut;
      return;
    }

    const el = elByIdx.get(state.selectedIdx);
    const v = currentView();
    const curBox = v.boxes[state.selectedIdx];
    const elDiags = diagsByIdx.get(state.selectedIdx) || [];

    let out = '<div style="display:flex;justify-content:space-between;align-items:center;gap:8px;">';
    out += '<div><strong>' + esc(el.qualified) + '</strong> <span class="badge b-info">' + esc(el.type) + '</span></div>';
    out += '<button class="btn" id="btn-clear-sel">Сбросить</button></div>';

    out += '<table class="kv">';
    out += '<tr><th>Индекс</th><td>' + el.index + '</td></tr>';
    out += '<tr><th>Родитель / стр.</th><td>' + esc(el.holder || 'Форма') + ' / стр. ' + el.page + '</td></tr>';
    out += '<tr><th>Проектный box</th><td>' + el.design_box.join(', ') + ' (x, y, w, h)</td></tr>';
    if (curBox) out += '<tr><th>Текущий box</th><td>' + curBox.join(', ') + ' (x, y, w, h)</td></tr>';
    out += '<tr><th>Видим / доступен</th><td>' + (el.visible ? 'да' : 'нет') + ' / ' + (el.enabled ? 'да' : 'нет') + '</td></tr>';
    out += '<tr><th>Порядок обхода</th><td>' + (el.tab_order != null ? el.tab_order : '—') + '</td></tr>';
    out += '</table>';

    out += '<div class="sec-h">Привязка к данным</div>';
    if (el.binding.bound) {
      const bCls = el.binding.status === 'error' ? 'b-err' : (el.binding.status === 'warning' ? 'b-warn' : 'b-ok');
      out += '<table class="kv"><tr><th>Путь</th><td>' + esc(el.binding.path) + ' <span class="badge ' + bCls + '">' + esc(el.binding.status) + '</span></td></tr>';
      if (el.binding.data_type) out += '<tr><th>Тип данных</th><td>' + esc(el.binding.data_type) + '</td></tr>';
      out += '</table>';
    } else {
      out += '<div class="empty">Не привязан к данным</div>';
    }
    if (el.binding.columns && el.binding.columns.length > 0) {
      out += '<div class="sec-h">Колонки таблицы (' + el.binding.columns.length + ')</div><table class="kv">';
      for (const c of el.binding.columns) {
        const cCls = c.status === 'error' ? 'b-err' : (c.status === 'warning' ? 'b-warn' : 'b-ok');
        out += '<tr><th>' + esc(c.name) + '</th><td>' + esc(c.data || '—') + ' <span class="badge ' + cCls + '">' + esc(c.status) + '</span></td></tr>';
      }
      out += '</table>';
    }

    out += '<div class="sec-h">Привязки границ и растяжение</div><table class="kv">';
    out += '<tr><th>По ширине</th><td>' + esc(el.h_behavior) + '</td></tr>';
    out += '<tr><th>По высоте</th><td>' + esc(el.v_behavior) + '</td></tr>';
    for (const a of el.anchors) {
      out += '<tr><th>' + esc(a.border) + '</th><td>' + esc(a.rule) + '</td></tr>';
    }
    out += '</table>';

    if (el.handlers && el.handlers.length > 0) {
      out += '<div class="sec-h">События (' + el.handlers.length + ')</div><table class="kv">';
      for (const h of el.handlers) {
        const st = h.found === true ? '<span class="badge b-ok">OK</span>' : (h.found === false ? '<span class="badge b-err">нет в BSL</span>' : '');
        out += '<tr><th>' + esc(h.event) + '</th><td>' + esc(h.procedure) + ' ' + st + '</td></tr>';
      }
      out += '</table>';
    }

    if (elDiags.length > 0) {
      out += '<div class="sec-h">Замечания (' + elDiags.length + ')</div>';
      for (const d of elDiags) {
        const cls = d.severity === 'error' ? 'b-err' : (d.severity === 'warning' ? 'b-warn' : 'b-info');
        out += '<div class="list-item"><span class="badge ' + cls + '">' + esc(d.rule) + '</span> ' + esc(d.message) + '</div>';
      }
    }

    body.innerHTML = out;
    const btnClear = document.getElementById('btn-clear-sel');
    if (btnClear) btnClear.onclick = () => { state.selectedIdx = null; renderStage(); renderSidebar(); };
  }

  function renderElements(body) {
    body.innerHTML = '';
    const inp = document.createElement('input');
    inp.className = 'search-box';
    inp.placeholder = 'Поиск по имени, типу или данным…';
    inp.value = state.search;
    inp.oninput = () => { state.search = inp.value; renderList(); };
    body.appendChild(inp);

    const flt = document.createElement('div');
    flt.style.marginBottom = '8px';
    flt.style.display = 'flex';
    flt.style.gap = '10px';
    flt.innerHTML =
      '<label class="chk"><input type="checkbox" id="flt-iss"' + (state.onlyIssues ? ' checked' : '') + '> с проблемами</label>' +
      '<label class="chk"><input type="checkbox" id="flt-unb"' + (state.onlyUnbound ? ' checked' : '') + '> без данных</label>';
    body.appendChild(flt);
    flt.querySelector('#flt-iss').onchange = (e) => { state.onlyIssues = e.target.checked; renderList(); };
    flt.querySelector('#flt-unb').onchange = (e) => { state.onlyUnbound = e.target.checked; renderList(); };

    const container = document.createElement('div');
    body.appendChild(container);

    function renderList() {
      container.innerHTML = '';
      const q = state.search.trim().toLowerCase();
      let shown = 0;
      for (const el of DATA.elements) {
        const ds = diagsByIdx.get(String(el.index)) || [];
        if (state.onlyIssues && ds.length === 0) continue;
        if (state.onlyUnbound && el.binding.bound) continue;
        if (q) {
          const hay = (el.qualified + ' ' + el.type + ' ' + (el.binding.path || '')).toLowerCase();
          if (!hay.includes(q)) continue;
        }
        shown++;
        const card = document.createElement('div');
        card.className = 'list-item' + (state.selectedIdx === String(el.index) ? ' selected' : '');
        const bdg = ds.length > 0
          ? ' <span class="badge ' + (ds.some(d => d.severity === 'error') ? 'b-err' : 'b-warn') + '">' + ds.length + '</span>'
          : '';
        card.innerHTML =
          '<div><strong>' + esc(el.qualified) + '</strong> <span style="color:#6b7280">(' + esc(el.type) + ')</span>' + bdg + '</div>' +
          '<div class="meta">' + (el.binding.bound ? 'Данные: ' + esc(el.binding.path) : 'без привязки к данным') + '</div>';
        card.onclick = () => selectElement(el.index);
        container.appendChild(card);
      }
      if (shown === 0) container.innerHTML = '<div class="empty">Ничего не найдено</div>';
    }
    renderList();
  }

  function renderDiagnostics(body) {
    body.innerHTML = '';
    if (DATA.diagnostics.length === 0) {
      body.innerHTML = '<div class="empty">Замечаний нет.</div>';
      return;
    }
    for (const d of DATA.diagnostics) {
      const card = document.createElement('div');
      card.className = 'list-item';
      const cls = d.severity === 'error' ? 'b-err' : (d.severity === 'warning' ? 'b-warn' : 'b-info');
      card.innerHTML =
        '<div><span class="badge ' + cls + '">' + esc(d.source + ' · ' + d.rule) + '</span></div>' +
        '<div style="margin-top:4px;">' + esc(d.message) + '</div>' +
        (d.element ? '<div class="meta">Элемент: ' + esc(d.element) + '</div>' : '');
      if (d.element_index !== null && d.element_index !== undefined && elByIdx.has(String(d.element_index))) {
        card.onclick = () => selectElement(d.element_index);
      }
      body.appendChild(card);
    }
  }

  function renderSidebar() {
    const body = document.getElementById('tab-body');
    if (state.activeTab === 'inspector') renderInspector(body);
    else if (state.activeTab === 'elements') renderElements(body);
    else renderDiagnostics(body);
  }

  renderStage();
  renderSidebar();
})();
</script>
</body>
</html>
"""


def render_html(data: dict) -> str:
    """Подставляет данные в автономный HTML-шаблон с безопасным экранированием JSON и заголовка."""
    safe_json = json.dumps(data, ensure_ascii=False).replace("</", "<\\/")
    title = html.escape(data.get("title") or "Обычная форма")
    return _HTML_TEMPLATE.replace("__PAGE_TITLE__", title).replace("__JSON_DATA__", safe_json)


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(
        description="Генерация интерактивного браузерного предпросмотра (HTML) обычной формы 1С"
    )
    ap.add_argument("form", help="Путь к form.frm, Form.bin или каталогу формы")
    ap.add_argument("-o", "--out", required=True, help="Путь к выходному HTML-файлу")
    ap.add_argument("--before", help="Исходная форма для режима сравнения «До | После»")
    ap.add_argument("--config", help="Каталог XML-выгрузки конфигурации")
    ap.add_argument("--root-xml", help="Корневой XML внешней обработки или отчёта")
    ap.add_argument("--object-xml", help="Одиночный XML объекта метаданных")
    ap.add_argument("--form-use", choices=("item", "folder"), help="Назначение формы справочника с группами")
    ap.add_argument("--bsl", help="Явный путь к модулю формы (form.bsl)")
    ap.add_argument("--no-bsl", action="store_true", help="Не проверять обработчики по модулю формы")
    ap.add_argument("--no-auto-object", action="store_true", help="Не подгружать XML родительского объекта автоматически")
    ap.add_argument("--sizes", default="100%,+25%,+50%,min,max", help="Пресеты размеров окна через запятую")
    ap.add_argument("--open", action="store_true", dest="open_browser", help="Открыть HTML в браузере после генерации")
    args = ap.parse_args(argv)

    try:
        data = build_preview_data(
            args.form,
            before_path=args.before,
            config_dir=args.config,
            root_xml=args.root_xml,
            object_xml=args.object_xml,
            form_use=args.form_use,
            bsl_path=args.bsl,
            no_bsl=args.no_bsl,
            sizes_spec=args.sizes,
            auto_object_xml=not args.no_auto_object,
        )
        out_path = pathlib.Path(args.out).resolve()
        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_text(render_html(data), encoding="utf-8")
    except Exception as exc:  # noqa: BLE001
        print(f"Ошибка: {exc}", file=sys.stderr)
        return 1

    s = data["summary"]
    print(
        f"Превью записано: {out_path} "
        f"(размер {data['design_size'][0]}x{data['design_size'][1]}, "
        f"пресетов: {len(data['presets'])}, элементов: {s['elements']}, замечаний: {s['diag_total']})"
    )
    if args.open_browser:
        webbrowser.open(out_path.as_uri())
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
