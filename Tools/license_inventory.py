"""Read wheel metadata without installing or importing packages. Run in Docker."""
import hashlib
import json
import sys
import zipfile
from email.parser import BytesParser
from email.policy import default
from pathlib import Path
from pip._vendor.packaging.requirements import Requirement
from pip._vendor.packaging.utils import canonicalize_name
from pip._vendor.packaging.version import Version

root = Path(__file__).resolve().parent.parent
cache = Path(sys.argv[1])


def summary(meta):
    expression = meta.get("License-Expression")
    if expression:
        return expression
    text = (meta.get("License") or "").strip()
    if text and text.upper() != "UNKNOWN" and "\n" not in text and len(text) <= 120:
        return text
    classifiers = [item.split(" :: ")[-1] for item in meta.get_all("Classifier", [])
                   if item.startswith("License :: ")]
    return " / ".join(classifiers) or "请查阅上游许可文件"


for kind in ("Translate", "MinerU"):
    lock = root / "Components" / (kind + ".json")
    print(kind, hashlib.sha256(lock.read_bytes()).hexdigest(), sep="\t")
    pins = dict(line.split("==") for line in lock.with_suffix(".in").read_text().splitlines())
    items = json.loads(lock.read_bytes())
    if list(pins) != [item["name"] for item in items]:
        raise ValueError(f"Pin and manifest mismatch in {kind}")
    for item in items:
        path = cache / kind / item["file"]
        with path.open("rb") as stream:
            if hashlib.file_digest(stream, "sha256").hexdigest() != item["sha256"]:
                raise ValueError(path.name)
        with zipfile.ZipFile(path) as wheel:
            name, = [n for n in wheel.namelist() if n.count("/") == 1 and n.endswith(".dist-info/METADATA")]
            meta = BytesParser(policy=default).parsebytes(wheel.read(name), headersonly=True)
            name = item["name"]
            if canonicalize_name(meta["Name"]) != name or Version(meta["Version"]) != Version(pins[name]):
                raise ValueError(path.name)
            target = dict(sys_platform="darwin", platform_machine="arm64", platform_system="Darwin",
                          python_version="3.12", python_full_version="3.12.16",
                          extra="pipeline" if name == "mineru" else "")
            for raw in meta.get_all("Requires-Dist", []):
                requirement = Requirement(raw)
                if requirement.marker and not requirement.marker.evaluate(target):
                    continue
                version = pins.get(canonicalize_name(requirement.name))
                if not version or not requirement.specifier.contains(version):
                    raise ValueError(f"{name} requires {raw}, pinned {version}")
            print(item["name"], meta["Version"], " ".join(summary(meta).split()),
                  "https://pypi.org/project/{}/{}/".format(item["name"], meta["Version"]), sep="\t")
