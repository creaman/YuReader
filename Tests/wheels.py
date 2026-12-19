"""Fetch real ARM wheels in a disposable container, check dependencies without executing them."""
import sys, json, zipfile, email, tempfile
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor
from pip._vendor.packaging.requirements import Requirement
from pip._vendor.packaging.utils import canonicalize_name as norm
sys.path.insert(0,"/reader/Components")
import install
env = dict(sys_platform="darwin",platform_machine="arm64",platform_system="Darwin",
           python_version="3.12",python_full_version="3.12.16",extra="")
with tempfile.TemporaryDirectory() as folder:
    cache = Path(folder)
    for engine in ["Translate","MinerU"]:
        items = json.loads(Path("/reader/Components/"+engine+".json").read_text())
        with ThreadPoolExecutor(6) as pool:
            paths = list(pool.map(lambda w:install.wheel(w,cache,"auto",""),items))
        available = {}
        for path in paths:
            with zipfile.ZipFile(path) as z:
                data = email.message_from_bytes(z.read(next(n for n in z.namelist() if n.endswith(".dist-info/METADATA"))))
                available[norm(data["Name"])] = data
        problems = []
        for name, info in available.items():
            for raw in info.get_all("Requires-Dist",[]):
                dep = Requirement(raw)
                if dep.marker and not dep.marker.evaluate(dict(env,extra="pipeline" if name=="mineru" else "")):
                    continue
                found = available.get(norm(dep.name))
                if not found or not dep.specifier.contains(found["Version"],prereleases=True):
                    problems.append((name,raw))
        print(engine,len(paths),"dependency issues",problems,flush=True)
        assert not problems
