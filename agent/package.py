"""
Makes the package for Linux servers, a single file that only asks the server for Python 3.10 or later.

    python3 agent/package.py [FILE.pyz] [VERSION]
    python3 agent/package.py --lib FOLDER           only the libraries for this processor, for the AppImage

It contains the agent and the libraries below, with fixed version and digest: psutil for 64-bit Intel/AMD and ARM
processors, with glibc or musl; elsewhere the one of the system is used. How it is installed: homelhub_agent/install.py.
"""
import hashlib
import io
import json
import subprocess
import sys
import urllib.request
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
PYPI = "https://files.pythonhosted.org/packages/"
WHEELS = {
    "b5/70/5d8df3b09e25bce090399cf48e452d25c935ab72dad19406c77f4e828045/"
    "psutil-7.2.2-cp36-abi3-manylinux2010_x86_64.manylinux_2_12_x86_64.manylinux_2_28_x86_64.whl":
        "076a2d2f923fd4821644f5ba89f059523da90dc9014e85f8e45a5774ca5bc6f9",
    "63/65/37648c0c158dc222aba51c089eb3bdfa238e621674dc42d48706e639204f/"
    "psutil-7.2.2-cp36-abi3-manylinux2014_aarch64.manylinux_2_17_aarch64.manylinux_2_28_aarch64.whl":
        "b0726cecd84f9474419d67252add4ac0cd9811b04d61123054b9fb6f57df6e9e",
    "04/78/0acd37ca84ce3ddffaa92ef0f571e073faa6d8ff1f0559ab1272188ea2be/"
    "psutil-7.2.2-cp36-abi3-musllinux_1_2_x86_64.whl":
        "b58fabe35e80b264a4e3bb23e6b96f9e45a3df7fb7eed419ac0e5947c61e47cc",
    "8e/13/125093eadae863ce03c6ffdbae9929430d116a246ef69866dad94da3bfbc/"
    "psutil-7.2.2-cp36-abi3-musllinux_1_2_aarch64.whl":
        "fd04ef36b4a6d599bbdb225dd1d3f51e00105f6d48a28f006da7f9822f2606d8",
    "cb/3b/1d8a6af6db744ba52478a23957c081691a16276bd81543abf99635b64ad1/qrcode-8.3.1-py3-none-any.whl":
        "2676ce398e63997f1b56398940dd7371188de4953c6443f42f4d039f17a0f905",
}
MAIN = """import sys

if sys.version_info < (3, 10):
    sys.exit("Python 3.10 or later is needed, here there is " + sys.version.split()[0])
from homelhub_agent import install

install.main(__loader__.archive, sys.argv[1:])
"""


def wheel(path, digest, cache):
    file = cache / path.rpartition("/")[2]
    data = file.read_bytes() if file.exists() else b""
    if hashlib.sha256(data).hexdigest() != digest:
        with urllib.request.urlopen(PYPI + path, timeout=60) as r:
            data = r.read()
        if hashlib.sha256(data).hexdigest() != digest:
            raise SystemExit(f"The digest of {file.name} does not match: download stopped")
        cache.mkdir(parents=True, exist_ok=True)
        file.write_bytes(data)
    return file.name, data


def libraries(folder):
    sys.path.insert(0, str(HERE))
    from homelhub_agent.install import _wheels
    files = {path.rpartition("/")[2]: (path, digest) for path, digest in WHEELS.items()}
    for name in _wheels(files):
        _, data = wheel(*files[name], HERE.parent / "app/build/server-wheels")
        zipfile.ZipFile(io.BytesIO(data)).extractall(folder)


def main(out=None, version=None):
    if out == "--lib":
        return libraries(version)
    if not version:
        n = subprocess.run(["git", "-C", str(HERE), "rev-list", "--count", "HEAD"], capture_output=True, text=True, check=True)
        version = f"1.0.{n.stdout.strip()}"
    build = HERE.parent / "app/build"
    out = Path(out or build / "dist/homelhub-agent.pyz")
    out.parent.mkdir(parents=True, exist_ok=True)
    tmp = out.with_name(out.name + ".tmp")
    with open(tmp, "wb") as f:
        f.write(b"#!/usr/bin/env python3\n")
        with zipfile.ZipFile(f, "w", zipfile.ZIP_DEFLATED) as z:
            def add(name, data):        # fixed date: same content, same file
                z.writestr(zipfile.ZipInfo(name, (2026, 1, 1, 0, 0, 0)), data, zipfile.ZIP_DEFLATED)
            add("__main__.py", MAIN)
            add("package.json", json.dumps({"version": version, "build": int(version.rpartition(".")[2])}))
            source = HERE / "homelhub_agent"
            for p in sorted(source.rglob("*")):
                if p.suffix in (".py", ".json"):
                    add(p.relative_to(HERE).as_posix(), p.read_bytes())
            for path, digest in WHEELS.items():
                name, data = wheel(path, digest, build / "server-wheels")
                add(f"wheels/{name}", data)
    tmp.replace(out)
    print(f"Package for servers {version}: {out} ({out.stat().st_size // 1024} KB)")


if __name__ == "__main__":
    main(*sys.argv[1:3])
