"""
Prepara il Python che l'installer di Windows mette accanto all'app, per l'agent. Funziona anche da Linux.

    python runtime.py CARTELLA          la crea, o non fa nulla se e' gia' aggiornata

Versioni e impronte sono fissate: qui e in runtime-requirements.txt.
Per aggiornare le librerie:  pip download con le stesse opzioni di sotto, poi pip hash.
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
# Niente variabili d'ambiente ne' registro: solo queste cartelle, relative a python.exe.
PATHS = "python314.zip\n.\nLib\\site-packages\n..\\agent\n"


def main(target):
    target = Path(target).resolve()
    stamp = hashlib.sha256(Path(__file__).read_bytes() + REQUIREMENTS.read_bytes()).hexdigest()
    mark = target / "homelhub-runtime.txt"
    if mark.exists() and mark.read_text() == stamp:
        return print(f"Python per Windows gia' pronto: {target}")
    if target.exists() and not mark.exists() and any(target.iterdir()):
        raise SystemExit(f"{target} esiste e non l'ho creata io: non la tocco")
    data = urllib.request.urlopen(URL, timeout=60).read()
    if hashlib.sha256(data).hexdigest() != SHA256:
        raise SystemExit("L'impronta di Python non corrisponde: scaricamento interrotto")
    target.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=target.parent) as tmp:
        out = Path(tmp) / "python"
        zipfile.ZipFile(io.BytesIO(data)).extractall(out)
        (out / "python314._pth").write_text(PATHS)
        # Un ambiente a parte: pip non e' sempre installato, e il Python del sistema non si tocca.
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
    print(f"Python per Windows pronto: {target}")


if __name__ == "__main__":
    main(sys.argv[1])
