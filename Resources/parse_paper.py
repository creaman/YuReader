"""MinerU 3.0 pipeline adapter. Keep the page index tied to the imported PDF."""
from pathlib import Path
import json
import os
import sys
import tempfile


def extract(rows, count):
    pages = [{"text": "", "figures": [], "ocr": []} for _ in range(count)]
    for row in rows:
        i = row.get("page_idx")
        if not isinstance(i, int) or not 0 <= i < count:
            continue
        page = pages[i]
        for field in ("text", "image_caption", "table_caption", "table_body", "image_footnote", "table_footnote", "list_items"):
            value = row.get(field)
            if value:
                page["text"] += (str(value) if not isinstance(value, list) else " ".join(map(str, value))) + "\n"
        box = row.get("bbox")
        if (not isinstance(box, list) or len(box) != 4 or
                not all(type(x) in (float, int) and 0 <= x <= 1000 for x in box)):
            continue
        x, y, right, bottom = box
        if right <= x or bottom <= y:
            continue
        if row.get("type") in ("image", "table"):
            page["figures"].append([v / 1000 for v in box])
        elif row.get("type") == "text" and isinstance(row.get("text"), str) and row["text"].strip():
            page["ocr"].append({"text": row["text"], "rect": [
                x / 1000, y / 1000, (right - x) / 1000, (bottom - y) / 1000]})
    if not any(p["text"].strip() or p["figures"] for p in pages):
        raise ValueError("No content")
    return pages


def run(source, count, output):
    os.environ.setdefault("MINERU_DEVICE_MODE", "cpu")
    print("READER 高级文档解析 · 检查模型并解析版面", flush=True)
    with tempfile.TemporaryDirectory() as directory:
        # Keep parsing in this worker so model selection and cache checks apply.
        from mineru.cli.common import do_parse
        do_parse(directory, ["paper"], [Path(source).read_bytes()], ["ch"],
                 backend="pipeline", f_draw_layout_bbox=False, f_draw_span_bbox=False,
                 f_dump_md=False, f_dump_middle_json=False, f_dump_model_output=False,
                 f_dump_orig_pdf=False, f_dump_content_list=True)
        result, = Path(directory).rglob("*_content_list.json")
        pages = extract(json.loads(result.read_text()), int(count))
        tmp = Path(output).with_suffix(".partial")
        tmp.write_text(json.dumps(pages, ensure_ascii=False))
        tmp.replace(output)


if __name__ == "__main__":
    try:
        run(*sys.argv[1:])
    except Exception as exc:
        print("READER 版面解析失败 · " + type(exc).__name__, flush=True)
        sys.exit(1)
