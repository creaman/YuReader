"""Maintainer tool. Resolve pinned dependencies to binary wheels for macOS 14 ARM64."""
from concurrent.futures import ThreadPoolExecutor
import hashlib, json, time, urllib.request
from pathlib import Path
from pip._vendor.packaging import tags
from pip._vendor.packaging.utils import parse_wheel_filename

root = Path(__file__).parent
platforms = list(tags.mac_platforms((14, 0), "arm64"))
compatible = list(tags.cpython_tags((3,12), abis=["cp312"], platforms=platforms))
compatible.extend(tags.compatible_tags((3,12), interpreter="cp312", platforms=platforms))
priority = {t:i for i,t in enumerate(compatible)}

def resolve(pin):
    name, version = pin.split("==")
    for attempt in range(4):
        try:
            with urllib.request.urlopen(f"https://pypi.org/pypi/{name}/{version}/json", timeout=30) as f:
                release = json.load(f)
            break
        except OSError:
            if attempt == 3:
                print("Unavailable",pin,flush=True)
                return
            time.sleep(2**attempt)
    matches = []
    for w in release["urls"]:
        if w["packagetype"] != "bdist_wheel" or w["yanked"]:
            continue
        ts = parse_wheel_filename(w["filename"])[3]
        ranks = [priority[t] for t in ts if t in priority]
        if ranks:
            matches.append((min(ranks),w["filename"],w))
    if not matches:
        print("No compatible wheel",pin,flush=True)
        return
    w = min(matches)[2]
    assert w["url"].startswith("https://files.pythonhosted.org/packages/")
    return dict(name=name,file=w["filename"],url=w["url"],size=w["size"],sha256=w["digests"]["sha256"])

pins = {p.stem:p.read_text().splitlines() for p in sorted(root.glob("*.in"))}
all_pins = sorted(set().union(*pins.values()))
with ThreadPoolExecutor(8) as pool:
    results = dict(zip(all_pins,pool.map(resolve,all_pins)))
if not all(results.values()):
    raise SystemExit("Resolve missing packages before publishing")
for engine, names in pins.items():
    wheels = [results[name] for name in names]
    print(engine,len(wheels),sum(w["size"] for w in wheels))
    (root/(engine+".json")).write_text(json.dumps(wheels,indent=2)+"\n")
