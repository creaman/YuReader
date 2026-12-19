import json
import os
import hashlib
from io import BytesIO
from pathlib import Path
from tempfile import TemporaryDirectory
import sys
from unittest.mock import patch
sys.path.insert(0,"/reader/Components")
import install, resources

with patch.dict(os.environ, {"GRADIO_ANALYTICS_ENABLED": "True", "YOLO_AUTOINSTALL": "True"}):
    resources.configure_privacy()
    assert os.environ["DO_NOT_TRACK"] == os.environ["HF_HUB_DISABLE_TELEMETRY"] == "1"
    assert os.environ["GRADIO_ANALYTICS_ENABLED"] == os.environ["YOLO_AUTOINSTALL"] == "False"
    assert os.environ["YOLO_OFFLINE"] == "True"
    assert "HF_HUB_OFFLINE" not in os.environ
    assert resources.sources("auto") == ["modelscope", "huggingface"]
    print("PASS opt out of worker analytics, DNS probing and auto-install, explicit model sources remain available")


class Reply(BytesIO):
    url = "https://example.test/wheel"
    def __init__(self, data, start=0):
        super().__init__(data)
        self.status = 206 if start else 200
        self.headers = {"Content-Range":f"bytes {start}-{start+len(data)-1}/{start+len(data)}"}

item = dict(file="test.whl",sha256=hashlib.sha256(b"123456").hexdigest(),size=6,url="https://files.pythonhosted.org/packages/test.whl")
with TemporaryDirectory() as tmp:
    root=Path(tmp)
    part=root/"test.part"
    part.write_bytes(b"123")
    with patch("urllib.request.urlopen",side_effect=[OSError(),Reply(b"456",3)]) as req:
        dest=install.wheel(item,root,"auto","")
        assert req.call_args_list[0].args[0].host=="mirrors.tuna.tsinghua.edu.cn"
        assert req.call_args_list[1].args[0].get_header("Range")=="bytes=3-"
        assert dest.read_bytes()==b"123456"
    with patch("urllib.request.urlopen") as req:
        assert install.wheel(item,root,"auto","")==dest
        req.assert_not_called()
    dest.unlink()
    with patch("urllib.request.urlopen",return_value=Reply(b"000000")):
        try: install.fetch(item["url"],part,item)
        except ValueError: pass
        else: raise AssertionError("corrupt wheel accepted")
        assert not part.exists()
    part.write_bytes(b"12")
    with patch("urllib.request.urlopen",return_value=Reply(b"123456")):
        install.fetch(item["url"],part,item)
        assert install.valid(part,item)
    part.write_bytes(b"12")
    invalid=Reply(b"3456",2)
    invalid.headers["Content-Range"]="bytes 2-5/12"
    with patch("urllib.request.urlopen",return_value=invalid):
        try: install.fetch(item["url"],part,item)
        except ValueError: pass
        else: raise AssertionError("inconsistent range total accepted")
        assert part.read_bytes()==b"12"
    rejected=install.urllib.error.HTTPError(item["url"],416,"Range rejected",{},None)
    with patch("urllib.request.urlopen",side_effect=[rejected,Reply(b"123456")]) as req:
        install.fetch(item["url"],part,item)
        assert req.call_count==2 and req.call_args.args[0].get_header("Range") is None
        assert install.valid(part,item)
    print("PASS mismatched range rejected, HTTP 416 fallback and digest validation")
    offline=root/"offline"
    offline.mkdir()
    (offline/item["file"]).write_bytes(b"aaaaaa")
    try: install.wheel(item,root,"auto",str(offline))
    except ValueError: pass
    else: raise AssertionError("invalid offline file")
    (offline/item["file"]).write_bytes(b"123456")
    assert install.valid(install.wheel(item,root,"auto",str(offline)),item)
    manifest=root/"test.json"
    manifest.write_text(json.dumps([item]))
    wheels=root/"Caches"/"com.xueqiusoft.yureader"/"Wheels"/"Translate"
    with patch.dict(os.environ, {"YUREADER_WHEELS":str(wheels)}), patch("pip._internal.cli.main.main",return_value=0) as pip, patch.object(sys,"prefix",tmp):
        install.install(manifest,"auto",str(offline))
        pip.assert_called_once()
    assert install.valid(wheels/item["file"],item) and not (root/"locked.txt").exists()
    print("PASS isolated component download cache and offline install paths")
assert resources.sources("auto")==["modelscope","huggingface"]
assert resources.sources("china")==["modelscope"]
print("PASS source order, retry, cached wheels, range resume, full response restart, hashes, offline import")

with TemporaryDirectory() as tmp:
    home = Path(tmp).resolve()
    root = home / "models"
    group = root / "ocr"
    group.mkdir(parents=True)
    weights = group / "english.pt"
    weights.write_bytes(b"model")
    index = resources.ModelFiles(home, "test-version")
    index.remember("modelscope", "ocr", root)
    assert index.lookup("modelscope", "ocr") == str(root)
    assert index.lookup("modelscope", "ocr/english.pt") == str(root)
    assert index.lookup("modelscope", "ocr/missing.pt") is None
    assert index.lookup("huggingface", "ocr") is None
    assert resources.ModelFiles(home, "another").lookup("modelscope", "ocr") is None
    weights.write_bytes(b"truncated")
    assert index.lookup("modelscope", "ocr") is None
    weights.unlink()
    assert index.lookup("modelscope", "ocr") is None
    index.record("modelscope", "ocr").write_text("{")
    assert index.lookup("modelscope", "ocr") is None
    (group / "english.pt.incomplete").write_bytes(b"part")
    try:
        index.remember("modelscope", "ocr", root)
    except FileNotFoundError:
        pass
    else:
        raise AssertionError("partial weight indexed")
    print("PASS model reuse, OCR children, missing files, source and version isolation")

from types import SimpleNamespace
paths = SimpleNamespace(**{name:name for name in (
    "pp_doclayout_v2 unimernet_small pp_formulanet_plus_m pytorch_paddle "
    "slanet_plus unet_structure paddle_table_cls paddle_orientation_classification"
).split()})
for mode,formula in [("false","unimernet_small"),("true","pp_formulanet_plus_m")]:
    with patch.dict(os.environ, {"MINERU_FORMULA_CH_SUPPORT":mode}):
        expected = resources.pipeline_assets(paths)
        assert len(set(expected)) == 8 and expected[1] == formula
        assert expected[2:4] == ("pytorch_paddle/ch_PP-OCRv5_det_infer.pth",
                                 "pytorch_paddle/ch_PP-OCRv5_rec_infer.pth")
print("PASS exact CPU model paths")
