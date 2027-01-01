"""
Il pacchetto per i server: un file solo, homelhub-agent.pyz, preparato da agent/package.py.

    python3 homelhub-agent.pyz              installa, o aggiorna, e apre il menu
    python3 homelhub-agent.pyz --update     lo stesso, senza menu

Sta tutto nella cartella dell'utente, senza amministratore. Per root in /usr/local.
"""
import hashlib
import io
import json
import os
import platform
import shutil
import subprocess
import sys
import tempfile
import urllib.error
import urllib.request
import zipfile
from pathlib import Path

from .loader import discover
from .service import HOME, Fail, Linux
from .system import SYSTEM

NAME = "homelhub-agent"
MARK = "package.json"               # distingue una nostra installazione dall'agent dell'app
REPO = "Salvo6516/homeLhub"
SIGN = "# Creato da HomeLhub"


def target():
    if os.geteuid() == 0:
        return Path("/usr/local/lib") / NAME
    return Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local/share") / NAME


def launcher():
    return (Path("/usr/local/bin") if os.geteuid() == 0 else Path.home() / ".local/bin") / NAME


def package(folder=HOME):
    """{"version", "build"} se l'agent viene da questo pacchetto, None se viene dall'app o dal repository."""
    try:
        return json.loads((Path(folder) / MARK).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None


def _wheels(names):
    """psutil per questo processore, se c'e', e le librerie valide ovunque."""
    libc = "manylinux" if platform.libc_ver()[0] == "glibc" else "musllinux"
    cpu = platform.machine() if sys.maxsize > 2 ** 32 else "32 bit"
    return [n for n in names if n.endswith(".whl") and (n.endswith("-any.whl") or libc in n and n.endswith(f"_{cpu}.whl"))]


def unpack(archive):
    """Prepara la versione nuova accanto alla vecchia e le scambia: mai un'installazione a meta'."""
    dest, command = target(), launcher()
    if dest.exists() and not package(dest):
        raise Fail(f"{dest} esiste gia' e non e' di HomeLhub: spostala e riprova")
    if command.exists() and SIGN not in command.read_text(encoding="utf-8", errors="replace"):
        raise Fail(f"{command} esiste gia' e non e' di HomeLhub: spostalo e riprova")
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = Path(tempfile.mkdtemp(dir=dest.parent, prefix=f".{NAME}-"))
    new, old = tmp / "new", tmp / "old"
    try:
        with zipfile.ZipFile(archive) as z:
            z.extractall(new, [n for n in z.namelist() if n.startswith("homelhub_agent/") or n == MARK])
            for w in _wheels(z.namelist()):
                zipfile.ZipFile(io.BytesIO(z.read(w))).extractall(new / "lib")
        if not package(new):
            raise Fail("Il pacchetto e' incompleto: copialo di nuovo")
        if dest.exists():
            dest.rename(old)
        try:
            new.rename(dest)
        except OSError:
            if old.exists():
                old.rename(dest)
            raise
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    command.parent.mkdir(parents=True, exist_ok=True)
    command.write_text(f"#!{sys.executable}\n{SIGN}\nimport runpy\nimport sys\n\nsys.path[0] = {str(dest)!r}\n"
                       'runpy.run_module("homelhub_agent", run_name="__main__", alter_sys=True)\n', encoding="utf-8")
    command.chmod(0o755)
    return package(dest)


def main(archive, args):
    """Eseguito dal pacchetto, prima di essere installato."""
    if SYSTEM != "linux":
        raise SystemExit("Questo pacchetto e' per Linux. Su Windows e Android l'agent e' dentro l'app.")
    try:
        service = Linux()
        other = service.owner()
        if other and other != target():
            raise Fail(f"Qui l'agent c'e' gia', in {other}. Se e' quello dell'app si gestisce da li': \"Questo dispositivo\"")
        before = package(target())
        now = unpack(archive)
        print(f"HomeLhub agent {now['version']} {'installato' if not before else 'aggiornato'} in {target()}")
        # Dal programma appena installato: il servizio deve partire da li'.
        subprocess.run([sys.executable, str(launcher()), "service", "resume"], stdout=subprocess.DEVNULL)
    except (Fail, OSError, zipfile.BadZipFile) as e:
        raise SystemExit(f"Non installato. {e}")
    if args != ["--update"] and sys.stdin.isatty():
        os.execv(sys.executable, [sys.executable, str(launcher()), *args])
    if not before:
        print(f"Ora apri il menu con: {command_name()}")


def command_name():
    """Il comando da scrivere: il nome basta solo se la cartella e' nel PATH."""
    return NAME if shutil.which(NAME) == str(launcher()) else str(launcher())


def _get(url):
    return urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": NAME}), timeout=20)


def latest():
    """(numero, indirizzo, impronta) dell'ultima versione pubblicata, o None."""
    try:
        with _get(f"https://api.github.com/repos/{REPO}/releases/latest") as r:
            release = json.load(r)
    except urllib.error.HTTPError as e:
        if e.code == 404:           # repository ancora privato, o nessuna versione
            return None
        raise
    found = next((a for a in release.get("assets", []) if a.get("name") == f"{NAME}.pyz"), None)
    build = str(release.get("tag_name", "")).rpartition(".")[2]
    if not found or not build.isdigit() or not str(found["browser_download_url"]).startswith(f"https://github.com/{REPO}/"):
        return None
    return int(build), found["browser_download_url"], str(found.get("digest") or "")


def update(source=None):
    """Da un file gia' copiato qui, o dall'ultima versione pubblicata. Dice com'e' andata."""
    mine = package()
    if not mine:
        raise Fail("Questo agent non viene dal pacchetto per i server: si aggiorna insieme all'app")
    if source:
        return _install(Path(source).expanduser())
    try:
        found = latest()
        if not found:
            raise Fail("Non trovo una versione pubblicata. Copia qui il pacchetto nuovo e aggiorna da quello: "
                       f"{command_name()} update FILE")
        build, url, digest = found
        if build <= mine["build"]:
            return f"Hai gia' l'ultima versione, la {mine['version']}."
        with _get(url) as r:
            data = r.read()
    except (OSError, ValueError) as e:
        raise Fail(f"Non riesco a scaricare l'aggiornamento: {e}")
    if digest and digest != f"sha256:{hashlib.sha256(data).hexdigest()}":
        raise Fail("Il file scaricato non corrisponde a quello pubblicato: non l'ho installato")
    with tempfile.TemporaryDirectory() as tmp:
        file = Path(tmp) / f"{NAME}.pyz"
        file.write_bytes(data)
        return _install(file)


def _install(file):
    if not file.is_file():
        raise Fail(f"Non trovo {file}")
    if not zipfile.is_zipfile(file):
        raise Fail(f"{file} non e' un pacchetto di HomeLhub")
    r = subprocess.run([sys.executable, str(file), "--update"], stdin=subprocess.DEVNULL, capture_output=True, text=True)
    if r.returncode:
        raise Fail(r.stderr.strip()[-300:] or "Aggiornamento non riuscito")
    return r.stdout.strip()


def remove(service, purge=False):
    """Toglie servizio e programma. La configurazione, che contiene il token, solo se richiesto."""
    if not package():
        raise Fail("Questo agent non viene dal pacchetto per i server: si toglie insieme all'app")
    service.uninstall()
    if purge:
        for name in ("config.json", "config.json.prima", "cert.pem", "key.pem", "service.json", "agent.log", "agent.log.1"):
            (service.folder / name).unlink(missing_ok=True)
        for m in discover(service.folder):
            if not m.custom:        # quelli scritti dall'utente restano
                shutil.rmtree(m.folder)
                shutil.rmtree(service.folder / "modules-data" / m.id, ignore_errors=True)
        for folder in (service.folder / "modules", service.folder / "modules-data", service.folder):
            try:
                folder.rmdir()
            except OSError:
                pass                # non c'e', o c'e' dell'altro che non abbiamo messo noi
    launcher().unlink(missing_ok=True)
    shutil.rmtree(HOME)
