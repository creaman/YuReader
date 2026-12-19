"""Asset selection for pinned MinerU and BabelDOC. Called before handling any paper."""
import hashlib
import json
import os
from pathlib import Path
import runpy
import sys


def configure_privacy():
    # Set these before any third-party imports, including component checks.
    os.environ.update(
        DO_NOT_TRACK="1",
        HF_HUB_DISABLE_TELEMETRY="1",
        GRADIO_ANALYTICS_ENABLED="False",
        YOLO_OFFLINE="True",
        YOLO_AUTOINSTALL="False",
    )


def status(text):
    print("READER " + text, flush=True)


def sources(mode):
    return {"china":["modelscope"],"global":["huggingface"],
            "auto":["modelscope","huggingface"]}[mode]


class ModelFiles:
    """Remember SDK-resolved pipeline paths, including individual OCR files."""
    def __init__(self, home, version):
        self.home = home.resolve()
        self.directory = self.home / ".cache" / "model-index" / version

    def record(self, source, relative):
        key = hashlib.sha256(relative.encode()).hexdigest()
        return self.directory / f"{source}-{key}.json"

    def lookup(self, source, relative):
        # Warmup requests directories, whereas the OCR backend requests their children.
        for parent in (Path(relative), *Path(relative).parents):
            if parent == Path("."):
                break
            try:
                entry = json.loads(self.record(source, str(parent)).read_text())
                root = self.home / entry["root"]
                files = entry["files"]
                if (not root.resolve().is_relative_to(self.home)
                        or not (root / relative).resolve().is_relative_to(self.home)
                        or not all(Path(path).is_relative_to(parent) for path in files)):
                    continue
                if parent != Path(relative) and relative not in files:
                    continue
                if files and all((root / path).resolve().is_relative_to(self.home)
                                 and size > 0 and (root / path).stat().st_size == size
                                 for path, size in files.items()):
                    return str(root)
            except (OSError, KeyError, ValueError, TypeError, AttributeError):
                continue
        return None

    def remember(self, source, relative, root):
        root = Path(root).resolve()
        target = root / relative
        paths = [target] if target.is_file() else target.rglob("*")
        files = {str(p.relative_to(root)): p.stat().st_size for p in paths if p.is_file()}
        if not files or any(size == 0 or path.endswith(".incomplete") for path, size in files.items()):
            raise FileNotFoundError("模型文件不完整 " + relative)
        self.directory.mkdir(parents=True, exist_ok=True)
        record = self.record(source, relative)
        tmp = record.with_suffix(f".{os.getpid()}.tmp")
        tmp.write_text(json.dumps({"root":str(root.relative_to(self.home)), "files":files}))
        tmp.replace(record)


def configure(engine, mode):
    preferred = sources(mode)
    os.environ["MINERU_MODEL_SOURCE"] = preferred[0]
    if engine == "MinerU":
        from mineru.utils import models_download_utils as utils
        original = utils.auto_download_and_get_model_root_path

        index = ModelFiles(Path.home(), Path(sys.prefix).name)

        def download(relative_path, repo_mode="pipeline"):
            if repo_mode != "pipeline":
                return original(relative_path, repo_mode=repo_mode)
            relative = str(relative_path).strip("/")
            for source in preferred:
                root = index.lookup(source, relative)
                if root:
                    return root
            for source in preferred:
                os.environ["MINERU_MODEL_SOURCE"] = source
                try:
                    root = original(relative, repo_mode=repo_mode)
                    index.remember(source, relative, root)
                    return root
                except Exception:
                    if source == preferred[-1]:
                        raise
                    status("魔搭不可用，切换 Hugging Face")
                finally:
                    os.environ["MINERU_MODEL_SOURCE"] = preferred[0]
        utils.auto_download_and_get_model_root_path = download
    else:
        from babeldoc.assets import assets
        configure_assets(assets, preferred)


def configure_assets(assets, preferred):
    import asyncio
    import httpx

    # Use the pinned wheel's hashes even if a remote metadata endpoint is down.
    async def select(client=None, exclude_upstream=None):
        for source in preferred:
            if source not in (exclude_upstream or ()):
                return source, assets.EMBEDDING_FONT_METADATA
        raise RuntimeError("没有可用的字体和版面模型源")

    async def transfer(client, address, path, digest):
        import re
        import fcntl
        # A second paper may warm the same cache concurrently. Never append to
        # a file held by another downloader. Locks are released on process exit.
        partial = path.with_name("." + path.name + "." + digest + ".part")
        with partial.open("a+b") as stream:
            while True:
                try:
                    fcntl.flock(stream, fcntl.LOCK_EX | fcntl.LOCK_NB)
                    break
                except BlockingIOError:
                    await asyncio.sleep(0.2)
            if assets.verify_file(path, digest):
                return
            if not partial.exists() or not os.path.samefile(partial, stream.fileno()):
                raise ValueError("缓存已更改")
            start = stream.seek(0, 2)
            if start and assets.verify_file(partial, digest):
                partial.replace(path)
                return
            headers = {"Accept-Encoding":"identity"}
            if start:
                headers["Range"] = f"bytes={start}-"
            async with client.stream("GET", address, follow_redirects=True, headers=headers,
                                     timeout=httpx.Timeout(45, connect=10)) as response:
                if response.url.scheme != "https":
                    raise ValueError("需要 HTTPS")
                if response.status_code == 416 and start:
                    partial.unlink()
                    raise ValueError("断点失效")
                response.raise_for_status()
                if response.status_code == 206:
                    span = re.fullmatch(r"bytes (\d+)-(\d+)/(\d+)", response.headers.get("Content-Range",""))
                    if not span or int(span[1]) != start or int(span[2])+1 != int(span[3]):
                        partial.unlink()
                        raise ValueError("断点范围错误")
                elif response.status_code == 200:
                    stream.seek(0)
                    stream.truncate()
                else:
                    raise ValueError("响应状态异常")
                async for chunk in response.aiter_bytes():
                    stream.write(chunk)
            stream.flush()
            if not assets.verify_file(partial, digest):
                partial.unlink()
                raise ValueError("校验失败")
            partial.replace(path)

    async def download(client, url, path, sha3_256):
        if client is None:
            async with httpx.AsyncClient() as session:
                return await download(session, url, path, sha3_256)
        if path.parent.name == "fonts":
            urls = {s: assets.FONT_URL_BY_UPSTREAM[s](path.name) for s in preferred}
        elif path.parent.name == "cmap":
            urls = {s: assets.CMAP_URL_BY_UPSTREAM[s](path.name) for s in preferred}
        else:
            urls = {s: assets.DOC_LAYOUT_ONNX_MODEL_URL[s] for s in preferred}
        # One client per warmup. Never share asyncio locks between worker loops.
        if not hasattr(client, "_yu_slots"):
            client._yu_slots = asyncio.Semaphore(4)
        async with client._yu_slots:
            if assets.verify_file(path, sha3_256):
                return
            for attempt in range(2):
                for source, address in urls.items():
                    try:
                        await transfer(client, address, path, sha3_256)
                        return
                    except (httpx.HTTPError, ValueError) as exc:
                        reason = ("HTTP " + str(exc.response.status_code) if isinstance(exc, httpx.HTTPStatusError)
                                  else str(exc) if isinstance(exc, ValueError) else type(exc).__name__)
                        detail = f"{path.name} · {source} · {reason}"
                if not attempt:
                    await asyncio.sleep(1)
            raise AssetDownloadError(detail)

    assets._get_fastest_upstream_for_font_internal = select
    assets.download_file = download


class AssetDownloadError(RuntimeError):
    pass


def warmup(engine):
    if engine == "Translate":
        from babeldoc.assets import assets
        status("准备字体和版面模型")
        assets.warmup()
    else:
        from mineru.utils.enum_class import ModelPath
        from mineru.utils.models_download_utils import auto_download_and_get_model_root_path
        assets = pipeline_assets(ModelPath)
        for i,relative in enumerate(assets,1):
            status(f"准备模型 {i}/{len(assets)} · {Path(relative).name}")
            root = auto_download_and_get_model_root_path(relative,repo_mode="pipeline")
            if not (Path(root)/relative).exists():
                raise RuntimeError("缺少模型 " + relative)


def pipeline_assets(paths):
    # Match the ch_lite OCR profile and the formula backend selected by MinerU.
    chinese = os.getenv("MINERU_FORMULA_CH_SUPPORT", "").lower() in ("true", "1", "yes")
    return (
        paths.pp_doclayout_v2,
        paths.pp_formulanet_plus_m if chinese else paths.unimernet_small,
        f"{paths.pytorch_paddle}/ch_PP-OCRv5_det_infer.pth",
        f"{paths.pytorch_paddle}/ch_PP-OCRv5_rec_infer.pth",
        paths.slanet_plus, paths.unet_structure,
        paths.paddle_table_cls, paths.paddle_orientation_classification,
    )


if __name__ == "__main__":
    configure_privacy()
    engine, mode, operation = sys.argv[1:4]
    try:
        if operation == "check":
            if engine == "Translate":
                status("检查 PDF 读写")
                import pymupdf
                status("加载翻译和排版引擎，首次检查可能需要几分钟")
                import pdf2zh_next.high_level, babeldoc.assets.assets
            else:
                status("加载图像处理库")
                import cv2
                status("加载 PyTorch，首次检查可能需要几分钟")
                import torch
                status("检查高级文档解析引擎")
                from mineru.cli.common import do_parse
            status("组件导入检查通过")
        else:
            configure(engine, mode)
            if operation == "models":
                warmup(engine)
            else:
                sys.argv = sys.argv[3:]
                runpy.run_path(operation, run_name="__main__")
    except Exception as exc:
        status("组件错误 · " + type(exc).__name__ + (" " + str(exc)[:120] if operation in ("check","models") else ""))
        sys.exit(1)
