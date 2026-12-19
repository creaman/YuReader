#!/bin/sh
set -eu
# Exercise the pinned BabelDOC hooks without external network or credentials.
python -B - <<'PY'
import asyncio, hashlib, httpx, sys, tempfile
from pathlib import Path
sys.path.insert(0, "/reader/Components")
from resources import configure_assets, AssetDownloadError
from babeldoc.assets import assets

async def check():
    calls = []
    def reply(request):
        calls.append(request.url.host)
        return httpx.Response(200, content=b"correct" if request.url.host=="huggingface.co" else b"bad")
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)/"fonts"
        folder.mkdir()
        target = folder/"test.ttf"
        digest = hashlib.sha3_256(b"correct").hexdigest()
        async with httpx.AsyncClient(transport=httpx.MockTransport(reply)) as client:
            configure_assets(assets, ["modelscope","huggingface"])
            await assets.download_file(client, "", target, digest)
            await assets.download_file(client, "", target, digest)
            assert calls == ["www.modelscope.cn","huggingface.co"] and target.read_bytes()==b"correct"
            configure_assets(assets, ["modelscope"])
            try:
                await assets.download_file(client, "", target, "0"*64)
            except AssetDownloadError as exc:
                assert "test.ttf" in str(exc) and "校验失败" in str(exc)
            else:
                raise AssertionError("bad font accepted")
            assert calls[2:]==["www.modelscope.cn"]*2
            assert target.read_bytes()==b"correct" and list(folder.iterdir())==[target]
            # First response breaks after three bytes. Resume only a verified range.
            class Broken(httpx.AsyncByteStream):
                async def __aiter__(self):
                    yield b"cor"
                    raise httpx.ReadError("disconnected")
            offsets = []
            def resume(request):
                offsets.append(request.headers.get("Range"))
                if len(offsets) == 1:
                    return httpx.Response(200, stream=Broken())
                return httpx.Response(206, headers={"Content-Range":"bytes 3-6/7"}, content=b"rect")
            target.unlink()
            configure_assets(assets, ["modelscope","huggingface"])
            async with httpx.AsyncClient(transport=httpx.MockTransport(resume)) as second:
                await assets.download_file(second, "", target, digest)
                assert offsets == [None, "bytes=3-"] and target.read_bytes()==b"correct"
                assert list(folder.iterdir())==[target]
            print("PASS interrupted asset download resumes across sources")
    print("PASS asset fallback, cache, source isolation and atomic validation")
asyncio.run(check())
PY
mkdir -p /work /cache
python - <<'PY'
import pymupdf
pdf=pymupdf.open()
for topic in ("Introduction", "Methods", "Experiments", "Results", "Discussion"):
    page = pdf.new_page()
    page.insert_text((64,80),topic,fontsize=21)
    for i in range(6):
        page.insert_textbox((64,110+100*i,530,205+100*i),
            f"Experiment {i+1}. We measured the time needed to read each document. "
            "The treatment and control groups received the same number of pages. "
            "Each participant read the complete paper before answering the questions. "
            "We report the mean and the variation across ten independent runs.",fontsize=12)
pdf.save('/work/input.pdf')
PY
start_model() {
python -u - <<'PY' &
import json
from http.server import BaseHTTPRequestHandler,HTTPServer
class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        self.rfile.read(int(self.headers["Content-Length"]))
        data=json.dumps(dict(choices=[dict(index=0,message=dict(role="assistant",content="中文翻译测试"),finish_reason="stop")],usage=dict(prompt_tokens=10,completion_tokens=4,total_tokens=14))).encode()
        self.send_response(200)
        self.send_header("Content-Type","application/json")
        self.end_headers()
        self.wfile.write(data)
HTTPServer(("127.0.0.1",8123),Handler).serve_forever()
PY
model=$!
}
start_model
translate() {
    timeout 210 python -B - "$1" <<'PY'
import base64, os, subprocess, sys, urllib.request
args=[sys.executable,"-I","-B","-u","/reader/Components/resources.py","Translate","auto",
      "/reader/Resources/translate.py","/work/input.pdf","--openai",
      "--openai-base-url","http://127.0.0.1:8123/v1","--openai-model","test",
      "--lang-out","zh","--no-dual","--output","/work","--qps","10","--openai-timeout",sys.argv[1]]
with subprocess.Popen(args,stdin=subprocess.PIPE,stdout=subprocess.PIPE,env=dict(os.environ,YU_SCHEDULE="1")) as child:
    forwarded=0
    for line in child.stdout:
        if not line.startswith(b"YU_CHAT "):
            if line.startswith(b"READER "):print(line.decode().strip())
            continue
        data=base64.b64decode(line[8:])
        with urllib.request.urlopen("http://127.0.0.1:8123/v1/chat/completions",data,timeout=5) as res:
            child.stdin.write(b"200 "+base64.b64encode(res.read())+b"\n")
            child.stdin.flush()
            forwarded+=1
    assert child.wait()==0
    if sys.argv[1]=="2":assert not forwarded
    print("PASS scheduled requests",forwarded)
PY
}
translate 90
python - <<'PY'
import glob,pymupdf
pdf=pymupdf.open(glob.glob('/work/*mono.pdf')[0])
assert len(pdf)==5 and '中文' in pdf[0].get_text()
import json,hashlib
from pathlib import Path
mapping=json.load(open("/work/alignment.json"))
assert len(mapping["pages"])==len(pdf)
assert mapping["digest"]==hashlib.sha256(Path("/work/result.mono.pdf").read_bytes()).hexdigest()
print("PASS mock PDF translation and versioned paragraph map")
PY
mv /work/pages-5-5.pdf /tmp/interrupted-second.pdf
mv /work/result.mono.pdf /tmp/previous.pdf
first=$(stat -c '%i:%y' /work/pages-1-4.pdf)
translate 90 > /tmp/resume.log
grep '已恢复 · 80%' /tmp/resume.log
test -s /work/pages-5-5.pdf
test "$first" = "$(stat -c '%i:%y' /work/pages-1-4.pdf)"
echo "PASS resumed only missing batch"
mv /work/result.mono.pdf /tmp/first.pdf
kill "$model"
translate 2
python -B - <<'PY'
import pymupdf
with pymupdf.open('/tmp/first.pdf') as old, pymupdf.open('/work/result.mono.pdf') as new:
    assert len(old)==len(new)==5
    assert [page.get_text() for page in old]==[page.get_text() for page in new]
print('PASS checkpoint merge without model')
PY
start_model
# Use only the component's prepared assets. A second token cache would hide a path bug.
export HOME=/tmp/scan-home
mkdir -p "$HOME/.cache"
cp -R /cache/.cache/babeldoc "$HOME/.cache/"
python - <<'PY'
import json, pymupdf
from pathlib import Path
root = Path("/work")
with pymupdf.open(root/"input.pdf") as source, pymupdf.open() as image:
    page = source[0]
    scan = image.new_page(width=page.rect.width, height=page.rect.height)
    scan.insert_image(scan.rect, pixmap=page.get_pixmap(matrix=pymupdf.Matrix(2,2)))
    assert not scan.get_text()
    lines = []
    for block in page.get_text("dict")["blocks"]:
        for line in block.get("lines", []):
            x,y,r,b = line["bbox"]
            lines.append(dict(text="".join(s["text"] for s in line["spans"]),
                              rect=[x/page.rect.width,y/page.rect.height,
                                    (r-x)/page.rect.width,(b-y)/page.rect.height]))
    (root/"ocr-lines.json").write_text(json.dumps([lines]))
    image.save(root/"scan.pdf")
(root/"scan.pdf").replace(root/"input.pdf")
PY
translate 90
python - <<'PY'
import json,pymupdf
with pymupdf.open('/work/result.mono.pdf') as pdf:
    assert len(pdf)==1 and '中文' in pdf[0].get_text()
assert json.load(open('/work/alignment.json'))["scan"][0]["blocks"]
print("PASS image-only page, component token cache, translated text and scan mapping")
PY
kill "$model"
# Preserve superscripts and signs through font selection and PDF serialization.
python -B - <<'PY'
import sys, pymupdf, unicodedata
sys.path.insert(0,"/reader/Resources")
from translate import apply_math
with pymupdf.open() as doc:
    page=doc.new_page()
    value="测量值 1.4 × 10⁶，夹角 36°，v₀ = 280，二次项 mr²。"
    apply_math(page,page,[dict(box=[.1,.1,.8,.4],text=value)],[])
    doc.subset_fonts()
    with pymupdf.open(stream=doc.tobytes(),filetype="pdf") as saved:
        assert "".join(unicodedata.normalize("NFC",saved[0].get_text()).split())=="".join(value.split())
    before=page.get_text()
    apply_math(page,page,[dict(box=[.1,.1,.8,.4],text=value*100)],[])
    assert page.get_text()==before
print("PASS scan typography, scientific notation, degrees, subscripts and overflow fallback")
PY
# Exercise the image fallback independently of the online model.
python -B - <<'PY'
import sys,pymupdf
sys.path.insert(0,"/reader/Resources")
from translate import apply_math
with pymupdf.open() as doc:
    doc.new_page(width=400,height=400)
    doc.new_page(width=400,height=400)
    src,dst=doc[0],doc[1]
    src.draw_rect((60,65,220,90),color=None,fill=(0,0,0))
    for value in ("", "无空间"*200):
        protected=[]
        apply_math(src,dst,[dict(box=[.1,.1,.8,.3],text=value,formula=True)],protected)
        assert protected and dst.get_pixmap().pixel(100,80)==(0,0,0)
    apply_math(src,dst,[dict(box=[.1,.36,.8,.6],text="校正后的速度与距离",caption=True)],protected)
    assert "校正后的速度" in dst.get_text()
    assert dst.get_text("dict",flags=0)["blocks"][0]["lines"][0]["spans"][0]["size"]<=9.5
print("PASS original pixels after failed review or overflow and separate caption typography")
PY
python -B - <<'PY'
import sys,pymupdf
sys.path.insert(0,"/reader/Resources")
from translate import restore_scan_regions
with pymupdf.open() as doc:
    for i in range(3):
        doc.new_page(width=400,height=400)
    src=doc[0]
    src.draw_rect((140,190,200,216),color=None,fill=(0,0,0))
    for i,text in enumerate(("FIGURE 2","ordinary prose"),1):
        dst=doc[i]
        restore_scan_regions(src,dst,[dict(rect=[.35,.47,.15,.055],text=text)],[[.2,.2,.8,.5]],[])
        assert dst.get_pixmap().pixel(160,206)==((0,0,0) if i==1 else (255,255,255))
        assert dst.get_pixmap().pixel(160,214)==(255,255,255)
print("PASS complete figure label without covering adjacent prose")
PY
