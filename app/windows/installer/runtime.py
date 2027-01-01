"""
Prepares the Python the Windows installer puts next to the app, for the agent. It works from Linux too.

    python runtime.py FOLDER            creates it, or does nothing if it is already up to date

Versions and digests are fixed: here and in runtime-requirements.txt.
To update the libraries:  pip download with the same options as below, then pip hash.
"""
import hashlib
import io
import shutil
import subprocess
import sys
import tempfile
import urllib.request
import venv
import zipfile
from pathlib import Path

VERSION = "3.14.11"
SHA256 = "52b9775fe08eb7344068fb2ea161482cd78fdccbbe921603271cd60aaaec5964"
URL = f"https://www.python.org/ftp/python/{VERSION}/python-{VERSION}-embed-amd64.zip"
REQUIREMENTS = Path(__file__).with_name("runtime-requirements.txt")
# No environment variables and no registry: only these folders, relative to python.exe.
PATHS = "python314.zip\n.\nLib\\site-packages\n..\\agent\n"


def main(target):
    target = Path(target).resolve()
    stamp = hashlib.sha256(Path(__file__).read_bytes() + REQUIREMENTS.read_bytes()).hexdigest()
    mark = target / "homelhub-runtime.txt"
    if mark.exists() and mark.read_text() == stamp:
        return print(f"Python for Windows already there: {target}")
    if target.exists() and not mark.exists() and any(target.iterdir()):
        raise SystemExit(f"{target} exists and was not created by this script: leaving it alone")
    data = urllib.request.urlopen(URL, timeout=60).read()
    if hashlib.sha256(data).hexdigest() != SHA256:
        raise SystemExit("The digest of Python does not match: download stopped")
    target.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=target.parent) as tmp:
        out = Path(tmp) / "python"
        zipfile.ZipFile(io.BytesIO(data)).extractall(out)
        (out / "python314._pth").write_text(PATHS)
        # An environment of its own: pip is not always installed, and the Python of the system is left alone.
        venv.create(Path(tmp) / "venv", with_pip=True)
        pip = Path(tmp) / "venv" / ("Scripts/python.exe" if sys.platform == "win32" else "bin/python")
        subprocess.run([pip, "-m", "pip", "install", "--quiet", "--disable-pip-version-check", "--no-deps",
                        "--no-compile", "--only-binary=:all:", "--platform", "win_amd64", "--python-version", "3.14",
                        "--implementation", "cp", "--require-hashes", "-r", str(REQUIREMENTS),
                        "--target", str(out / "Lib/site-packages")], check=True)
        shutil.rmtree(out / "Lib/site-packages/bin", ignore_errors=True)
        (out / mark.name).write_text(stamp)
        if target.exists():
            shutil.rmtree(target)
        out.rename(target)
    print(f"Python for Windows ready: {target}")


if __name__ == "__main__":
    main(sys.argv[1])
