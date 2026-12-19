import tarfile
from pathlib import Path
import sys
sys.path.insert(0,"/reader/Resources")
from parse_paper import extract, run
import json, tempfile, types
pages = extract([{"page_idx":1,"type":"table","bbox":[10,20,500,800],"table_body":"测试"}],2)
assert pages[1]["text"]=="测试\n" and pages[1]["figures"]==[[.01,.02,.5,.8]]
print("PASS MinerU page and table coordinates")
rows = [dict(page_idx=0, type="text", text="Example", bbox=box)
        for box in ([10,20,500,800], [-1,0,40,60], [0,None,40,60], [30,0,1,60])]
assert extract(rows, 1)[0]["ocr"] == [{"text":"Example","rect":[.01,.02,.49,.78]}]
assert not pages[1]["ocr"]
print("PASS one OCR block per valid MinerU text region, excluding tables and invalid boxes")
def mock_parse(directory, names, documents, languages, **options):
    assert options["backend"] == "pipeline" and options["f_dump_content_list"]
    assert names == ["paper"] and documents == [b"sample"] and languages == ["ch"]
    (Path(directory)/"paper_content_list.json").write_text(json.dumps([dict(page_idx=0,type="text",text="示例")]))
sys.modules["mineru.cli.common"] = types.SimpleNamespace(do_parse=mock_parse)
with tempfile.TemporaryDirectory() as folder:
    target = Path(folder)/"parsed.json"
    source = Path(folder)/"example.pdf"
    source.write_bytes(b"sample")
    run(source,1,target)
    assert json.loads(target.read_text())[0]["text"].strip()=="示例"
print("PASS MinerU in-process pipeline adapter")
import hashlib, plistlib
source=plistlib.loads(Path("/reader/Info.plist").read_bytes())
version=source["CFBundleShortVersionString"]
root=Path("/reader/build") / version / "YuReader.app/Contents"
plist=plistlib.loads((root/"Info.plist").read_bytes())
res=root/"Resources"
assert plist["CFBundleShortVersionString"]==version
assert plist["CFBundleVersion"]==source["CFBundleVersion"]
assert plist["CFBundleIdentifier"]=="com.xueqiusoft.yureader"
assert plist["CFBundleName"]==plist["CFBundleExecutable"]=="YuReader"
assert (root/"MacOS"/plist["CFBundleExecutable"]).is_file()
executable = (root/"MacOS"/plist["CFBundleExecutable"]).read_bytes()
assert b"https://dashscope.aliyuncs.com/compatible-mode/v1" in executable
assert b".cn-beijing." + b"maas.aliyuncs.com" not in executable
print("PASS public Bailian endpoint in application binary")
icon = res / plist["CFBundleIconFile"]
assert icon.read_bytes()[:4] == b"icns" and icon.stat().st_size > 1024
assert not list(root.rglob("*.iconset"))
assert not any(p.name in {"Tools","Tests","Assets","Dockerfile","GenerateIcon.swift","runtime.sh"} for p in root.rglob("*"))
for asset in ("reader.html", "help.html", "translate.py", "parse_paper.py"):
    assert (res/asset).read_bytes()==(Path("/reader/Resources")/asset).read_bytes(), asset
for asset in ("install.py", "resources.py"):
    assert (res/asset).read_bytes()==(Path("/reader/Components")/asset).read_bytes(), asset
print("PASS bundled reader, translation and parser adapters, component scripts and icon")
assert (res/"LICENSE.txt").read_bytes() == Path("/reader/LICENSE").read_bytes()
notices=(res/"ThirdParty.txt").read_text()
inventory=Path("/reader/Resources/Dependencies.tsv").read_text()
assert inventory in notices and "python3.12/LICENSE.txt" in notices and "Artifex" in notices
active=None
packages={}
for row in inventory.splitlines():
    cells=row.split("\t")
    if len(cells)==2:
        active,digest=cells
        assert digest==plist[active+"Lock"] and active not in packages
        packages[active]=[]
    else:
        name,version,license_name,link=cells
        assert license_name and link==f"https://pypi.org/project/{name}/{version}/"
        packages[active].append(name)
for engine in ("Translate","MinerU"):
    pins = Path("/reader/Components", engine+".in").read_text().splitlines()
    assert [pin.split("==")[0] for pin in pins] == packages[engine]
    assert packages[engine]==[item["name"] for item in json.loads((res/(engine+".json")).read_bytes())]
print("PASS bundled notices, lock digests and complete dependency inventory")
for locale,name in (("zh-Hans","YuReader"),("en","YuReader")):
    strings=(res/(locale+".lproj")/"InfoPlist.strings").read_text()
    assert f'"CFBundleDisplayName" = "{name}";' in strings
print("PASS YuReader identity, localized names and icon")
for name in ("Translate","MinerU"):
    assert not (res/(name+".tgz")).exists()
    spec=(res/(name+".json")).read_bytes()
    assert hashlib.sha256(spec).hexdigest()==plist[name+"Lock"]
    entries=json.loads(spec)
    assert len(entries)==len(set(w["name"] for w in entries))
    assert all(w["size"]>0 and len(w["sha256"])==64 and w["url"].startswith("https://files.pythonhosted.org/") for w in entries)
    print("PASS locked",name,len(entries))
runtime=res/"Runtime.tgz"
digest=next(line.split("=",1)[1] for line in Path("/reader/Tools/runtime.sh").read_text().splitlines() if line.startswith("digest="))
assert hashlib.sha256(runtime.read_bytes()).hexdigest()==digest
assert hashlib.sha256(Path("/reader/build/engines/Runtime.tgz").read_bytes()).hexdigest()==digest
with tarfile.open(runtime,"r|gz") as archive:
    found=set()
    for item in archive:
        path=item.name
        assert ".." not in Path(path).parts and Path(path).parts[0]=="python"
        if path=="python/bin/python3.12":
            assert item.isfile() and item.mode & 0o111
            assert archive.extractfile(item).read(8).hex()=="cffaedfe0c000001"
            found.add("interpreter")
        if path.endswith("/pip/_vendor/certifi/cacert.pem"):
            found.add("certificates")
        assert "/pdf2zh_next/" not in path and "/mineru/" not in path
    assert found=={"interpreter","certificates"}
print("PASS archive SHA-256, executable ARM64 runtime, certificates and lightweight bundle")

def check_translation_endpoint():
    import base64, contextlib, io, os, urllib.request, urllib.error
    from unittest.mock import patch
    from translate import scheduled_endpoint
    payload=b'{"messages":[]}'
    argv=["translate.py","--openai-base-url","https://example.org"]
    with patch.object(sys, "argv", argv),patch.dict(os.environ),patch.object(sys,"stdin",io.StringIO("200 e30=\n")):
        server=scheduled_endpoint()
        try:
            url=argv[-1]+"/chat/completions"
            try:
                urllib.request.urlopen(url,payload,timeout=3)
                raise AssertionError("missing authorization")
            except urllib.error.HTTPError as e:
                assert e.code==403
            token=os.environ["PDF2ZH_OPENAI_API_KEY"]
            request=urllib.request.Request(url,payload,{"Authorization":"Bearer "+token})
            with contextlib.redirect_stdout(io.StringIO()) as log:
                assert urllib.request.urlopen(request,timeout=3).read()==b'{}'
            assert log.getvalue().strip()=="YU_CHAT "+base64.b64encode(payload).decode()
        finally:
            server.shutdown()
            server.server_close()
    print("PASS translation endpoint authorization and request forwarding")
check_translation_endpoint()


def check_asset_failure():
    from translate import AssetFailure, prepare_assets
    from unittest.mock import Mock

    assets = Mock()
    assets.warmup.side_effect = RuntimeError("private upstream details")
    try:
        prepare_assets(assets)
    except AssetFailure as error:
        assert "组件管理" in str(error) and "private" not in str(error)
    else:
        raise AssertionError("failed warmup was ignored")
    assets.warmup.side_effect = None
    prepare_assets(assets)
    assert assets.warmup.call_count == 2
    print("PASS actionable translation warmup errors and recovery")


check_asset_failure()


def check_clipped_prefixes():
    from translate import clipped_prefixes

    def line(word, x=50, font="Book", suffix=""):
        spans = [{"text": word, "font": font, "origin": (x, 100)}]
        if suffix:
            spans.append({"text": suffix})
        return [{"lines": [{"dir": (1, 0), "spans": spans}]}]

    source = line("Learning a representation")
    assert len(list(clipped_prefixes(source, line("Lear", suffix="学习表征")))) == 1
    for target in (line("Lear", x=53, suffix="学习表征"), line("Lear", font="Mono", suffix="学习表征"),
                   line("Lear", suffix="ning"), line("Adam", suffix="一阶矩"),
                   line("Learning", suffix="学习表征"), line("L", suffix="变量")):
        assert not list(clipped_prefixes(source, target))
    print("PASS restricted prefix cleanup preserves words, symbols and different positions")


check_clipped_prefixes()
