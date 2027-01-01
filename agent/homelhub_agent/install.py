"""
The package for servers: a single file, homelhub-agent.pyz, made by agent/package.py.

    python3 homelhub-agent.pyz              installs, or updates, and opens the menu
    python3 homelhub-agent.pyz --update     the same, without the menu

Everything is in the folder of the user, without an administrator. For root in /usr/local.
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

from .i18n import t, use
from .loader import discover
from .service import HOME, Fail, Linux
from .system import SYSTEM, digest

NAME = "homelhub-agent"
MARK = "package.json"               # tells an installation of ours from the agent of the app
REPO = "Salvo6516/homeLhub"
SIGN = "# Created by HomeLhub"
SIGNS = (SIGN, "# Creato da HomeLhub")      # the earlier versions wrote it in Italian


def target(name=NAME):
    if os.geteuid() == 0:
        return Path("/usr/local/lib") / name
    return Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local/share") / name


def launcher():
    return (Path("/usr/local/bin") if os.geteuid() == 0 else Path.home() / ".local/bin") / NAME


def package(folder=HOME):
    """{"version", "build"} if the agent comes from this package, None if it comes from the app or the repository."""
    try:
        return json.loads((Path(folder) / MARK).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None


def _wheels(names):
    """psutil for this processor, if there is one, and the libraries valid everywhere."""
    libc = "manylinux" if platform.libc_ver()[0] == "glibc" else "musllinux"
    cpu = platform.machine() if sys.maxsize > 2 ** 32 else "32 bit"
    return [n for n in names if n.endswith(".whl") and (n.endswith("-any.whl") or libc in n and n.endswith(f"_{cpu}.whl"))]


def swap(dest, fill):
    """fill(folder) prepares the new version next to the old one, then they are swapped: never half an installation."""
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = Path(tempfile.mkdtemp(dir=dest.parent, prefix=f".{dest.name}-"))
    new, old = tmp / "new", tmp / "old"
    try:
        fill(new)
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


def from_appimage():
    """An AppImage is a disk that exists only while the app is open."""
    mounted = os.environ.get("APPDIR")
    return bool(mounted and os.environ.get("APPIMAGE")) and Path(mounted).resolve() in HOME.parents


def settled():
    """Where the agent of an AppImage runs from."""
    return target("homelhub") / "agent"


def settle():
    """Copies the agent out of the AppImage, if that version is not already there."""
    dest = settled()

    def content(folder):
        return digest(folder / "homelhub_agent"), sorted(p.name for p in folder.glob("lib/*"))
    if dest.exists() and content(dest) == content(HOME):
        return dest
    swap(dest, lambda new: shutil.copytree(HOME, new, ignore=shutil.ignore_patterns("__pycache__")))
    return dest


def unpack(archive):
    dest, command = target(), launcher()
    if dest.exists() and not package(dest):
        raise Fail(t("{dest} already exists and is not from HomeLhub: move it and try again", dest=dest))
    if command.exists() and not any(s in command.read_text(encoding="utf-8", errors="replace") for s in SIGNS):
        raise Fail(t("{command} already exists and is not from HomeLhub: move it and try again", command=command))

    def fill(new):
        with zipfile.ZipFile(archive) as z:
            z.extractall(new, [n for n in z.namelist() if n.startswith("homelhub_agent/") or n == MARK])
            for w in _wheels(z.namelist()):
                zipfile.ZipFile(io.BytesIO(z.read(w))).extractall(new / "lib")
        if not package(new):
            raise Fail(t("The package is incomplete: copy it again"))
    swap(dest, fill)
    command.parent.mkdir(parents=True, exist_ok=True)
    command.write_text(f"#!{sys.executable}\n{SIGN}\nimport runpy\nimport sys\n\nsys.path[0] = {str(dest)!r}\n"
                       'runpy.run_module("homelhub_agent", run_name="__main__", alter_sys=True)\n', encoding="utf-8")
    command.chmod(0o755)
    return package(dest)


def main(archive, args):
    """Run from the package, before being installed."""
    use(None)
    if SYSTEM != "linux":
        raise SystemExit(t("This package is for Linux. On Windows and Android the agent is inside the app."))
    try:
        service = Linux()
        other = service.owner()
        if other and other != target():
            raise Fail(t("The agent is already here, in {other}. If it is the one of the app it is managed from "
                         "there: \"This device\"", other=other))
        before = package(target())
        now = unpack(archive)
        print(t("HomeLhub agent {version} updated in {folder}" if before else "HomeLhub agent {version} installed in {folder}",
                version=now["version"], folder=target()))
        # From the program just installed: the service must start from there.
        subprocess.run([sys.executable, str(launcher()), "service", "resume"], stdout=subprocess.DEVNULL)
    except (Fail, OSError, zipfile.BadZipFile) as e:
        raise SystemExit(t("Not installed. {e}", e=e))
    if args != ["--update"] and sys.stdin.isatty():
        os.execv(sys.executable, [sys.executable, str(launcher()), *args])
    if not before:
        print(t("Now open the menu with: {command}", command=command_name()))


def command_name():
    """The command to type: the name is enough only if the folder is in PATH."""
    return NAME if shutil.which(NAME) == str(launcher()) else str(launcher())


def _get(url):
    return urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": NAME}), timeout=20)


def latest():
    """(number, address, digest) of the latest published version, or None."""
    try:
        with _get(f"https://api.github.com/repos/{REPO}/releases/latest") as r:
            release = json.load(r)
    except urllib.error.HTTPError as e:
        if e.code == 404:           # repository still private, or no version
            return None
        raise
    found = next((a for a in release.get("assets", []) if a.get("name") == f"{NAME}.pyz"), None)
    build = str(release.get("tag_name", "")).rpartition(".")[2]
    if not found or not build.isdigit() or not str(found["browser_download_url"]).startswith(f"https://github.com/{REPO}/"):
        return None
    return int(build), found["browser_download_url"], str(found.get("digest") or "")


def update(source=None):
    """From a file already copied here, or from the latest published version. Tells how it went."""
    mine = package()
    if not mine:
        raise Fail(t("This agent does not come from the package for servers: it is updated together with the app"))
    if source:
        return _install(Path(source).expanduser())
    try:
        found = latest()
        if not found:
            raise Fail(t("Cannot find a published version. Copy the new package here and update from that one: "
                         "{command} update FILE", command=command_name()))
        build, url, digest = found
        if build <= mine["build"]:
            return t("You already have the latest version, {version}.", version=mine['version'])
        with _get(url) as r:
            data = r.read()
    except (OSError, ValueError) as e:
        raise Fail(t("Cannot download the update: {e}", e=e))
    if digest and digest != f"sha256:{hashlib.sha256(data).hexdigest()}":
        raise Fail(t("The downloaded file does not match the published one: I did not install it"))
    with tempfile.TemporaryDirectory() as tmp:
        file = Path(tmp) / f"{NAME}.pyz"
        file.write_bytes(data)
        return _install(file)


def _install(file):
    if not file.is_file():
        raise Fail(t("Cannot find {file}", file=file))
    if not zipfile.is_zipfile(file):
        raise Fail(t("{file} is not a HomeLhub package", file=file))
    r = subprocess.run([sys.executable, str(file), "--update"], stdin=subprocess.DEVNULL, capture_output=True, text=True)
    if r.returncode:
        raise Fail(r.stderr.strip()[-300:] or t("Update failed"))
    return r.stdout.strip()


def remove(service, purge=False):
    """Removes service and program. The configuration, which contains the token, only if asked."""
    if not package():
        raise Fail(t("This agent does not come from the package for servers: it is removed together with the app"))
    service.uninstall()
    if purge:
        for name in ("config.json", "config.json.prima", "cert.pem", "key.pem", "service.json", "agent.log", "agent.log.1"):
            (service.folder / name).unlink(missing_ok=True)
        for m in discover(service.folder):
            if not m.custom:        # those written by the user stay
                shutil.rmtree(m.folder)
                shutil.rmtree(service.folder / "modules-data" / m.id, ignore_errors=True)
        for folder in (service.folder / "modules", service.folder / "modules-data", service.folder):
            try:
                folder.rmdir()
            except OSError:
                pass                # it is not there, or there is something else we did not put there
    launcher().unlink(missing_ok=True)
    shutil.rmtree(HOME)
