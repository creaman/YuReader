"""Runs in a disposable copy of the private CPython runtime. No system installs."""
import concurrent.futures
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import ssl
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pip._vendor import certifi

MIRROR = "https://mirrors.tuna.tsinghua.edu.cn/pypi/web/"
TLS = ssl.create_default_context(cafile=certifi.where())


def status(text):
    print("READER " + text, flush=True)


def valid(path, item):
    if not path.is_file() or path.stat().st_size != item["size"]:
        return False
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest() == item["sha256"]


def fetch(url, partial, item):
    size = item["size"]
    start = partial.stat().st_size if partial.exists() else 0
    if start >= size:
        if valid(partial, item):
            return
        partial.unlink()
        start = 0
    headers = {"Range": f"bytes={start}-"} if start else {}
    request = urllib.request.Request(url, headers=headers)
    try:
        response = urllib.request.urlopen(request, context=TLS, timeout=25)
    except urllib.error.HTTPError as exc:
        if start and exc.code == 416:
            # A server that rejects Range should still get one full request.
            exc.close()
            partial.unlink()
            return fetch(url, partial, item)
        raise
    with response:
        if not response.url.startswith("https://"):
            raise ValueError("HTTPS required")
        if response.status == 206:
            span = re.fullmatch(r"bytes (\d+)-(\d+)/(\d+)", response.headers.get("Content-Range", ""))
            if not span or tuple(map(int, span.groups())) != (start, size - 1, size):
                raise ValueError("Invalid range")
            if start:
                status(f"断点续传 · {partial.stem} · 已下载 {start * 100 // size}%")
        elif response.status == 200:
            start = 0
        else:
            raise ValueError("Unexpected HTTP response")
        with partial.open("ab" if start else "wb") as out:
            while data := response.read(256*1024):
                if out.tell()+len(data) > size:
                    raise ValueError("Oversized file")
                out.write(data)
    if partial.stat().st_size < size:
        raise EOFError("Interrupted download")
    if not valid(partial, item):
        partial.unlink()
        raise ValueError("SHA-256 mismatch")


def wheel(item, cache, mode, offline):
    dest = cache / item["file"]
    if valid(dest, item):
        return dest
    part = dest.with_suffix(".part")
    if offline:
        src = Path(offline) / dest.name
        if not valid(src, item):
            raise ValueError("离线目录缺少有效文件 " + dest.name)
        shutil.copyfile(src, part)
    else:
        official = item["url"]
        mirror = MIRROR + urllib.parse.urlsplit(official).path.lstrip("/")
        sources = {"auto":[mirror,official], "china":[mirror], "global":[official]}[mode]
        for url in sources * 2:
            try:
                fetch(url, part, item)
                break
            except (OSError, EOFError, ValueError) as exc:
                reason = str(exc)[:110]
                time.sleep(0.3)
        else:
            raise RuntimeError(f"{dest.name} · {reason}")
    if not valid(part, item):
        raise ValueError("校验失败 " + dest.name)
    part.replace(dest)
    return dest


def install(manifest, mode, offline=""):
    items = json.loads(Path(manifest).read_text())
    cache = Path(os.environ["YUREADER_WHEELS"])
    cache.mkdir(mode=0o700, parents=True, exist_ok=True)
    total = sum(x["size"] for x in items)
    done = 0
    with concurrent.futures.ThreadPoolExecutor(5) as pool:
        jobs = {pool.submit(wheel, item, cache, mode, offline):item for item in items}
        try:
            for i, future in enumerate(concurrent.futures.as_completed(jobs),1):
                future.result()
                done += jobs[future]["size"]
                status(f"校验依赖 {i}/{len(items)} · {done*100//total}%")
        except Exception:
            for future in jobs:
                future.cancel()
            raise
    status("正在离线安装依赖")
    from pip._internal.cli.main import main
    req = Path(sys.prefix) / "locked.txt"
    req.write_text("".join((cache / x["file"]).as_uri()+" --hash=sha256:"+x["sha256"]+"\n" for x in items))
    rc = main(["--isolated","--disable-pip-version-check","install","--no-index","--no-deps",
               "--no-cache-dir","--no-compile","--require-hashes","-r",str(req)])
    if rc:
        raise RuntimeError("依赖安装失败，请检查磁盘空间或重试")
    req.unlink()


if __name__ == "__main__":
    try:
        install(*sys.argv[1:])
    except Exception as exc:
        status("安装失败 · " + str(exc)[:180])
        sys.exit(1)
