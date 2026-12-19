"""Bundled adapter. Each job has a private work directory retained across restarts."""
import asyncio
import os
from pathlib import Path
import re
import sys
import tempfile

BATCH = 4


def status(text):
    print("READER " + text, flush=True)


def valid(path, pages):
    import pymupdf
    try:
        with pymupdf.open(path) as doc:
            return not doc.is_repaired and doc.page_count == pages
    except Exception:
        return False


def clipped_prefixes(original, translated):
    """Find truncated leading words left by the layout engine beside Chinese prose."""
    def lines(blocks):
        for block in blocks:
            for line in block.get("lines", []):
                if line["dir"] == (1, 0) and line["spans"]:
                    yield line["spans"]

    def key(span):
        return span["font"], tuple(round(x, 1) for x in span["origin"])

    starts = {key(row[0]): row[0]["text"] for row in lines(original)}
    for row in lines(translated):
        prefix = row[0]["text"]
        if len(row) < 2 or not re.fullmatch(r"[A-Z]?[a-z]{3,6}", prefix):
            continue
        if not re.match(r"[一-鿿]{2}", row[1]["text"]):
            continue
        text = starts.get(key(row[0]), "")
        if re.match(prefix + r"[a-z]{3,}\s", text):
            yield row[0]


def clean_prefixes(original, page):
    """Remove only verified remnants. Leave links, annotations and form fields alone."""
    import pymupdf
    from collections import Counter

    if page.first_annot or page.first_widget or page.get_links():
        return
    fragments = list(clipped_prefixes(
        original.get_text("dict", flags=0)["blocks"],
        page.get_text("dict", flags=0)["blocks"]))
    if not fragments:
        return

    def remove(target):
        for fragment in fragments:
            x, y, right, bottom = fragment["bbox"]
            mid = (y + bottom) / 2
            target.add_redact_annot((x + 0.3, mid - 0.3, right - 0.3, mid + 0.3), fill=False)
        target.apply_redactions(images=0, graphics=0)

    def characters(target):
        return Counter(c for c in target.get_text() if not c.isspace())

    # Verify the text delta on an isolated copy before editing the merged output.
    expected = characters(page)
    for fragment in fragments:
        expected.subtract(fragment["text"])
    with pymupdf.open() as scratch:
        scratch.insert_pdf(page.parent, from_page=page.number, to_page=page.number)
        candidate = scratch[0]
        remove(candidate)
        if characters(candidate) == expected:
            remove(page)


def map_paragraphs(source, target):
    """Match native text blocks to final typeset regions, retaining both coordinate spaces."""
    import math
    def blocks(page):
        bounds=page.rect
        result=[]
        for x,y,r,b,text,_,kind in page.get_text("blocks"):
            if kind or len(text.strip())<5:continue
            box=[max(0,x/bounds.width),max(0,y/bounds.height),min(1,r/bounds.width),min(1,b/bounds.height)]
            if box[2]>box[0] and box[3]>box[1]:result.append((text.strip(),box))
        return result
    def score(a,b):
        x,y,r,t=a
        l,u,h,v=b
        dx=max(0,min(r,h)-max(x,l))/min(r-x,h-l)
        dy=max(0,min(t,v)-max(y,u))/min(t-y,v-u)
        if dx<.5 or dy<.3:return 0
        return dx*dy*.55+.45*math.exp(-25*(abs(x-l)+abs(y-u)))
    output=[]
    for a,b in zip(source,target):
        rows=[]
        translated=blocks(b)
        for text,box in blocks(a):
            # One source paragraph is often emitted as several adjacent Chinese lines.
            fragments=[]
            for fragment,rect in translated:
                center=(rect[1]+rect[3])/2
                overlap=max(0,min(box[2],rect[2])-max(box[0],rect[0]))
                if (box[1]-.002<=center<=box[3]+.002 and
                    abs(rect[0]-box[0])<.045 and
                    overlap>.7*(rect[2]-rect[0]) and rect[3]-rect[1] <= (box[3]-box[1])*1.4):
                    fragments.append((fragment,rect))
            if len(fragments)>1:
                fragments.sort(key=lambda item:item[1][1])
                union=[min(r[0] for _,r in fragments),min(r[1] for _,r in fragments),
                       max(r[2] for _,r in fragments),max(r[3] for _,r in fragments)]
                joined="\n".join(s for s,_ in fragments)
                if score(box,union)>=.65 and re.search('[一-龥]',joined):
                    rows.append(dict(original=text,translated=joined,source=box,target=union))
                    continue
            matches=sorted(((score(box,rect),i) for i,(_,rect) in enumerate(translated)),reverse=True)
            if not matches or matches[0][0]<.6:continue
            confidence,i=matches[0]
            if len(matches)>1 and confidence-matches[1][0]<.12:continue
            zh,rect=translated[i]
            if not re.search('[一-龥]',zh):continue
            rows.append(dict(original=text,translated=zh,source=box,target=rect))
        output.append(rows)
    return output


def save_map(root,source,tmp):
    import hashlib,json,pymupdf
    try:
        with pymupdf.open(tmp) as target:
            pages=map_paragraphs(source,target)
            scan=None
            sidecar=root/"ocr-lines.json"
            if sidecar.exists():
                scan=[]
                for lines,page in zip(json.loads(sidecar.read_text()),target):
                    blocks=[]
                    if lines:
                        for x,y,r,b,text,_,kind in page.get_text("blocks"):
                            if not kind and re.search('[一-龥]',text):
                                blocks.append(dict(text=text.strip(),rect=[x/page.rect.width,y/page.rect.height,
                                    (r-x)/page.rect.width,(b-y)/page.rect.height]))
                    scan.append(dict(lines=lines,blocks=blocks))
        file=root/"alignment.tmp"
        file.write_text(json.dumps(dict(digest=hashlib.sha256(tmp.read_bytes()).hexdigest(),pages=pages,scan=scan),ensure_ascii=False))
        file.replace(root/"alignment.json")
    except Exception:
        status("段落映射不可用，保留页码定位")


def scheduled_endpoint():
    """Expose the OpenAI chat endpoint to worker processes via a per-job token."""
    import base64
    import secrets
    import threading
    from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

    token = secrets.token_hex(32)
    exchange = threading.Lock()

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def do_POST(self):
            if self.path != "/v1/chat/completions" or not secrets.compare_digest(
                    self.headers.get("Authorization", ""), "Bearer " + token):
                self.send_error(403)
                return
            size = int(self.headers.get("Content-Length", "0"))
            if not 0 < size <= 8 * 1024 * 1024:
                self.send_error(413)
                return
            body = base64.b64encode(self.rfile.read(size)).decode("ascii")
            with exchange:
                print("\nYU_CHAT " + body, flush=True)
                reply = sys.stdin.readline().rstrip("\n")
            if " " not in reply:
                self.send_error(502)
                return
            code, payload = reply.split(" ", 1)
            data = base64.b64decode(payload)
            self.send_response(int(code))
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    sys.argv[sys.argv.index("--openai-base-url")+1] = f"http://127.0.0.1:{server.server_port}/v1"
    os.environ["PDF2ZH_OPENAI_API_KEY"] = token
    return server


class ScanFailure(RuntimeError):
    pass


class AssetFailure(RuntimeError):
    pass


def prepare_assets(assets):
    status("检查字体和版面模型")
    try:
        assets.warmup()
        print("YU_TRANSLATION_ASSETS_READY", flush=True)
    except Exception as exc:
        cause = exc.__cause__ or exc
        detail = str(cause) if type(cause).__name__ == "AssetDownloadError" else type(cause).__name__
        raise AssetFailure(f"翻译资源准备失败（{detail}）。请在「组件管理」中核对模型后重试。") from exc



def searchable_source(source, root):
    """Rebuild only pages recovered by OCR. Keep the original untouched."""
    import json
    import pymupdf
    sidecar = root / "ocr-lines.json"
    if not sidecar.exists():
        return source
    pages = json.loads(sidecar.read_text())
    if len(pages) != len(source):
        raise ScanFailure("扫描文字与文档页数不符")
    dest = pymupdf.open()
    for i, lines in enumerate(pages):
        if not lines:
            dest.insert_pdf(source, from_page=i, to_page=i)
            continue
        original = source[i]
        w, h = original.rect.width, original.rect.height
        page = dest.new_page(width=w, height=h)
        # Rasterize weak text to prevent a second, conflicting text layer.
        pix = original.get_pixmap(matrix=pymupdf.Matrix(2, 2), alpha=False)
        page.insert_image(page.rect, stream=pix.tobytes("jpg", jpg_quality=92))
        for line in lines:
            text = line["text"].strip()
            x, y, width, height = line["rect"]
            if not text or min(width,height) <= 0:
                continue
            font = "china-s" if any(ord(c)>255 for c in text) else "helv"
            length = pymupdf.get_text_length(text,fontname=font,fontsize=1)
            size = min(height*h*0.86, width*w/max(0.1,length))
            page.insert_text((x*w,(y+height*0.84)*h),text,fontsize=size,fontname=font,render_mode=3)
        if not page.get_text().strip():
            raise ScanFailure(f"第 {i+1} 页文字层无法生成，请检查扫描质量")
    if source.get_toc():
        dest.set_toc(source.get_toc())
    source.close()
    return dest


def numeric_regions(lines):
    """Find vertically repeated numeric columns, including unruled tables."""
    cells = sorted((line["rect"] for line in lines
                    if line["rect"][2] < .32 and re.search(r"\d", line["text"])),
                   key=lambda rect: rect[1])
    groups = []
    for x, y, w, h in cells:
        if not groups or y > groups[-1][-1][1] + 2.2 * groups[-1][-1][3]:
            groups.append([])
        groups[-1].append((x, y, w, h))
    for group in groups:
        if len(group) < 8:
            continue
        left = min(x for x, y, w, h in group)
        right = max(x+w for x, y, w, h in group)
        top = group[0][1]
        bottom = max(y+h for x, y, w, h in group)
        if bottom-top < .06 or right-left < .25:
            continue
        # Include column headings and row labels, stopping at surrounding prose.
        before, after = 0, 1
        for line in lines:
            x, y, w, h = line["rect"]
            if w > .32 and len(line["text"]) > 24:
                if y+h <= top:
                    before = max(before, y+h)
                elif y >= bottom:
                    after = min(after, y)
                elif x < right and x+w > left:
                    break
        else:
            yield (max(0, left-.14), max(before, top-.026),
                   min(1, right+.025), min(after, bottom+.004))


def expand_scan_text(page, lines, protected):
    """Reflow compressed Chinese prose only within the original OCR text column."""
    import pymupdf
    import unicodedata
    bounds = page.rect
    font = Path.home()/".cache/babeldoc/fonts/SourceHanSansCN-Regular.ttf"
    if not font.is_file() or page.first_annot or page.first_widget or page.get_links():
        return
    def normalized(value):
        return "".join(unicodedata.normalize("NFC", value).replace("‑", "-").split())

    blocks = page.get_text("dict", flags=0)["blocks"]
    groups = []
    for block in blocks:
        box = pymupdf.Rect(block["bbox"])
        spans = [s for line in block["lines"] for s in line["spans"]]
        text = "".join(s["text"] for s in spans)
        if (box.width < bounds.width*.55 or len(text) < 36
                or sum(len(s["text"]) for s in spans if s["size"] < 6) < .65*len(text)
                or not re.search("[一-龥]{3}", text)):
            continue
        if groups and box.y0-groups[-1][0].y1 < 5 and abs(box.x0-groups[-1][0].x0) < 65:
            groups[-1][0] |= box
            groups[-1][1] += text
        else:
            groups.append([box, text])
    for box, text in groups:
        if len(text) < 110:
            continue
        # Expand into a blank area only if the scan had prose there.
        limit = box.y1
        for x,y,w,h in sorted((line["rect"] for line in lines), key=lambda r:r[1]):
            if w > .42 and y*bounds.height <= limit+14 and abs(x*bounds.width-box.x0)<40:
                limit = max(limit, (y+h)*bounds.height)
        for block in blocks:
            other = pymupdf.Rect(block["bbox"])
            if other.y0 >= box.y1 and other.x0 < box.x1 and other.x1 > box.x0:
                limit = min(limit, other.y0-3)
        if limit < box.y1+32:
            continue
        area = pymupdf.Rect(box.x0, box.y0, box.x1, limit)
        if any(area.intersects(b) for b in protected):
            continue
        if any(area.intersects(b["bbox"]) and not box.contains(b["bbox"]) for b in blocks):
            continue
        text = unicodedata.normalize("NFC", text)
        for size in (10, 9, 8, 7):
            options = dict(fontfile=str(font), fontname="YuScan", fontsize=size, lineheight=1.35)
            with pymupdf.open() as trial:
                sheet = trial.new_page(width=bounds.width, height=bounds.height)
                if sheet.insert_textbox(area, text, **options) < 0:
                    continue
                if normalized(sheet.get_text()) != normalized(text):
                    continue
            page.add_redact_annot(box, fill=False)
            page.apply_redactions(images=0, graphics=0)
            page.draw_rect(area, color=None, fill=(1,1,1))
            page.insert_textbox(area, text, **options)
            break


def typeset_band(page, area, text, fonts, caption=False):
    """Measure actual glyph widths and keep superscripts in the searchable text."""
    import pymupdf
    import unicodedata

    def key(value):
        return "".join(unicodedata.normalize("NFC", value).replace("‑", "-").split())

    chars = []
    for c in text.replace("\n", " "):
        face = next((font for font in fonts if font.has_glyph(ord(c), fallback=False)), None)
        if face is None:
            return False
        chars.append((c, face, face.glyph_advance(ord(c))))
    erase = pymupdf.Rect(area)
    if caption:
        area = pymupdf.Rect(area.x0+2, area.y0+1.5, area.x1-2, area.y1)
    sizes = (9.5, 9, 8.5, 8, 7.5, 7) if caption else (11, 10.5, 10, 9.5, 9, 8.5, 8, 7.5, 7)
    for size in sizes:
        x, y = area.x0, area.y0 + size*1.1
        writer = pymupdf.TextWriter(page.rect)
        for index, (c, face, advance) in enumerate(chars):
            if c.isdigit() and (index == 0 or not chars[index-1][0].isdigit()):
                token = re.match(r"[0-9]+(?:[.][0-9]+)?(?: *[×·] *10[⁻⁰¹²³⁴⁵⁶⁷⁸⁹]+)?", text[index:])
                if token:
                    width = size*sum(item[2] for item in chars[index:index+len(token[0])])
                    if width <= area.width and x+width > area.x1:
                        x, y = area.x0, y+1.34*size
            # Keep a closing CJK mark with the preceding Han character.
            width = size*advance
            if ("一" <= c <= "龥" and index+1 < len(chars)
                    and chars[index+1][0] in "，。；：！？、）】」"):
                width += size*chars[index+1][2]
            if x + width > area.x1:
                x, y = area.x0, y + 1.34*size
            if y + size*.27 > area.y1:
                break
            writer.append((x,y), c, font=face, fontsize=size)
            x += size*advance
        else:
            with pymupdf.open() as trial:
                sample = trial.new_page(width=page.rect.width, height=page.rect.height)
                writer.write_text(sample)
                if key(sample.get_text()) != key(text):
                    continue
            page.add_redact_annot(erase, fill=False)
            page.apply_redactions(images=0, graphics=0)
            page.draw_rect(erase, color=None, fill=(1,1,1))
            writer.write_text(page)
            status(f"扫描正文 · 第 {page.number+1} 页 · {size} pt")
            return True
    return False


def apply_math(original, page, bands, protected):
    import pymupdf
    if not bands or page.first_annot or page.first_widget or page.get_links():
        return
    scale = pymupdf.Rect(0,0,1,1).torect(page.rect)
    folder = Path.home()/".cache/babeldoc/fonts"
    fonts = [pymupdf.Font(fontfile=str(folder/name)) for name in
             ("NotoSans-Regular.ttf", "SourceHanSansCN-Regular.ttf", "GoNotoKurrent-Regular.ttf")
             if (folder/name).is_file()]
    for band in bands:
        area = pymupdf.Rect(band["box"]) * scale
        if area.is_empty or not page.rect.contains(area):
            continue
        # A nearby table border can extend slightly into the adjacent paragraph.
        for box in protected:
            if area.intersects(box):
                if box.y0 < area.y0:
                    area.y0 = max(area.y0, box.y1)
                else:
                    area.y1 = min(area.y1, box.y0)
        if area.is_empty:
            continue
        caption = band.get("caption", False)
        if band["text"]:
            if typeset_band(page, area, band["text"], fonts, caption):
                protected.append(area)
                continue
            if not band.get("formula"):
                continue
            status(f"第 {page.number+1} 页公式排版空间不足，保留原文")
        if not area.is_empty:
            pix = original.get_pixmap(matrix=pymupdf.Matrix(3,3), clip=area, alpha=False)
            page.insert_image(area, pixmap=pix, keep_proportion=False)
            protected.append(area)


def restore_scan_regions(original, target, lines, figures, bands):
    import pymupdf
    protected = []
    # Restore the entire scanned figure number when the detector cuts it in half.
    clips = []
    for x, y, right, bottom in figures:
        for line in lines:
            l, t, w, h = line["rect"]
            if (t <= bottom < t + h and x <= l and l + w <= right
                    and re.fullmatch(r"(?:fig(?:ure)?\.?|图)\s*\d+\.?", line["text"].strip(), re.I)):
                bottom = min(1, t + h + .002)
        clips.append((x, y, right, bottom))
    for box in [*clips, *numeric_regions(lines)]:
        clip = pymupdf.Rect(box)
        clip = clip * pymupdf.Rect(0, 0, 1, 1).torect(target.rect)
        if clip.is_empty:
            continue
        # Use only the original scan image. Hidden OCR glyphs must not obscure digits.
        protected.append(clip)
        pix = original.get_pixmap(matrix=pymupdf.Matrix(3, 3), clip=clip, alpha=False)
        target.insert_image(clip, pixmap=pix, keep_proportion=False)
    apply_math(original, target, bands, protected)
    expand_scan_text(target, lines, protected)


async def translate():
    if not os.getenv("YU_SCHEDULE"):
        os.environ["PDF2ZH_OPENAI_API_KEY"] = sys.stdin.readline().strip()
    import pymupdf
    import babeldoc.assets.assets as assets
    from pdf2zh_next.config.main import ConfigManager
    from pdf2zh_next.high_level import do_translate_async_stream

    settings = ConfigManager().initialize_config()
    file, = settings.basic.input_files
    settings.basic.input_files = set()
    root = Path(file).parent
    original = pymupdf.open(file)
    source = searchable_source(original, root)
    recovered = []
    if source is not original:
        import json
        recovered = json.loads((root / "ocr-lines.json").read_text())
    total = source.page_count
    warmed = False
    chunks = []
    percent = 0
    for start in range(0, total, BATCH):
        end = min(total, start + BATCH)
        checkpoint = root / f"pages-{start+1}-{end}.pdf"
        chunks.append(checkpoint)
        if valid(checkpoint, end-start):
            percent = max(percent, end*100//total)
            status(f"已恢复 · {percent}% · {end}/{total} 页")
            continue
        if not warmed:
            prepare_assets(assets)
            warmed = True
        with tempfile.TemporaryDirectory(dir=root) as temp:
            part = Path(temp) / "part.pdf"
            with pymupdf.open() as doc:
                doc.insert_pdf(source, from_page=start, to_page=end-1)
                doc.save(part)
            # Rebuilt image pages already have an invisible text layer.
            scan_batch = bool(recovered) and all(recovered[start:end])
            for retry in ((True,) if scan_batch else (False, True)):
                try:
                    config = settings.model_copy(deep=True)
                    if retry:
                        config.pdf.auto_enable_ocr_workaround = False
                        config.pdf.ocr_workaround = True
                        config.pdf.skip_scanned_detection = True
                    config.translation.output = temp
                    previous = None
                    async for event in do_translate_async_stream(config, part):
                        kind = event["type"]
                        if kind == "finish":
                            output = Path(event["translate_result"].mono_pdf_path)
                            if not valid(output, end-start):
                                raise ValueError("Invalid translation batch")
                            output.replace(checkpoint)
                            break
                        if kind == "error":
                            raise RuntimeError(event.get("error", "translation error"))
                        if kind.startswith("progress_"):
                            stage = event["stage"].lower()
                            label = next((v for k, v in [
                                ("term","提取术语"), ("translat","模型翻译"), ("layout","分析版面"),
                                ("parse","解析页面"), ("paragraph","识别段落"), ("typeset","中文排版"),
                                ("font","嵌入字体"), ("pdf","处理 PDF")
                            ] if k in stage), "处理页面")
                            pct = max(0, min(100, event["overall_progress"]))
                            percent = max(percent, int((100*start + pct*(end-start))/total))
                            msg = f"{label} · {percent}% · 第 {start+1}–{end} 页"
                            if msg != previous:
                                status(msg)
                                previous = msg
                    else:
                        raise RuntimeError("Missing batch")
                    break
                except Exception as exc:
                    scanned = "scanned pdf" in str(exc).lower()
                    if retry and (scanned or "no paragraphs" in str(exc).lower()):
                        raise ScanFailure("扫描件未提取到可翻译段落，请检查文字层和扫描质量。") from exc
                    if not scanned or settings.pdf.ocr_workaround:
                        raise
                    status(f"检测到扫描件 · 第 {start+1}–{end} 页切换 OCR 兼容模式")
    status("正在校验译文")
    tmp = root / "merged.tmp.pdf"
    with pymupdf.open() as merged:
        for path in chunks:
            with pymupdf.open(path) as doc:
                merged.insert_pdf(doc)
        for original, page in zip(source, merged):
            clean_prefixes(original, page)
        if recovered:
            figures = root / "scan-figures.json"
            regions = json.loads(figures.read_text()) if figures.exists() else [[] for _ in recovered]
            math_file = root / "scan-math.json"
            bands = json.loads(math_file.read_text()) if math_file.exists() else [[] for _ in recovered]
            for i, lines in enumerate(recovered):
                if lines:
                    restore_scan_regions(source[i], merged[i], lines, regions[i], bands[i])
        if source.get_toc():
            merged.set_toc(source.get_toc())
        if recovered and any(bands):
            merged.subset_fonts()
        merged.save(tmp, garbage=4, deflate=True)
    save_map(root,source,tmp)
    tmp.replace(root / "result.mono.pdf")
    return 0


if __name__ == "__main__":
    server = scheduled_endpoint() if os.getenv("YU_SCHEDULE") else None
    try:
        sys.exit(asyncio.run(translate()))
    except Exception as exc:
        code = re.search(r"\b(401|403|404|429|5\d\d)\b", str(exc))
        if isinstance(exc, AssetFailure):
            print("YU_ERROR " + str(exc), flush=True)
            sys.exit(1)
        status(str(exc) if isinstance(exc, ScanFailure) else "失败 · " + type(exc).__name__ + (" HTTP " + code[1] if code else ""))
        sys.exit(1)
    finally:
        if server:
            server.shutdown()
            server.server_close()
