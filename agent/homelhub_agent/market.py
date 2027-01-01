"""
The catalog: the modules that can be installed, and which ones suit a phone, a PC or a server.

It lives in catalog/, inside the agent, and nothing is run from there: installing copies the folder into modules/. When
the agent is updated the copies are updated too, except those modified by hand.
"""
import json
import shutil
import tempfile
from pathlib import Path

from .config import Config
from .i18n import local, t
from .loader import ID, MARK, Bad, Module, digest, discover
from .system import SYSTEM

CATALOG = Path(__file__).with_name("catalog")
FORMAT = 2                          # in the configuration: since modules get installed
BEFORE = ["dashboard", "files", "media", "notifications"]      # these were always there before
# Services from version 2.0, which was added by hand: it is the same as the one of the catalog.
ADOPT = {"services": "791255adf9664df7da9bb3246748db4b510ce7828cd18cdbb2a27b8aede11086"}
SKIP = shutil.ignore_patterns("__pycache__", ".*")


def profiles():
    found = json.loads((CATALOG / "profiles.json").read_text(encoding="utf-8"))
    return {k: {"name": local(p, "name"), "modules": p["modules"]} for k, p in found.items()}


def profile(config):
    name = config.get("profile")
    return name if name in profiles() else "phone" if SYSTEM == "android" else "pc"


def ids():
    return [f.parent.name for f in CATALOG.glob("*/module.json")]


def ordered(config, modules):
    """In the order of the profile, which is the one the app suggests them in. The others at the end, by name."""
    first = profiles()[profile(config)]["modules"]
    return sorted(modules, key=lambda m: (first.index(m.id) if m.id in first else len(first), m.name.lower()))


def listing(config, running=()):
    """Installed and available. running: those of the running agent, which also know how the start went."""
    home = config.path.parent
    here = {m.id: m for m in running or discover(home)}
    on = config.get("modules") or []
    found = []
    for m in ordered(config, [*here.values(), *(Module(CATALOG / i, installed=False) for i in ids() if i not in here)]):
        d = m.describe()
        if not running and m.installed and m.state == "off" and m.id in on:
            d["state"] = "on"
        data = home / "modules-data" / m.id
        found.append({**d, "data": data.is_dir() and any(data.iterdir())})
    return found


def place(source, config, mark):
    """Copies a module into place, in place of the one that is there: never half of one."""
    home = config.path.parent / "modules"
    home.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=home, prefix=".") as tmp:
        new, old = Path(tmp) / "new", Path(tmp) / "old"
        shutil.copytree(source, new, ignore=SKIP)
        if mark:
            (new / MARK).write_text(digest(new))
        dest = home / source.name if mark else home / json.loads((new / "module.json").read_text(encoding="utf-8-sig"))["id"]
        before = dest.exists()
        if before:
            dest.rename(old)
        try:
            new.rename(dest)
        except OSError:
            if before:
                old.rename(dest)
            raise
    return dest, before


def _saved(config):
    """From the file: the one in memory may have values of this start only (run --host)."""
    return Config.load(config.path) if config.path.exists() else config


def keep(config, **changes):
    saved = _saved(config)
    saved.update(changes)
    saved.save()
    config.update(changes)


def turn(config, module, on):
    """Only the choice: starting it is up to the agent."""
    now = _saved(config).get("modules") or []
    keep(config, modules=[i for i in now if i != module] + ([module] if on else []))


def install(config, module):
    """From the catalog. It stays on or off as it was; a new one starts on."""
    if module not in ids():
        raise Bad(t("{module} is not in the catalog", module=module))
    found = Module(CATALOG / module, installed=False)
    if found.broken or found.why:
        raise Bad(found.why or found.error)
    if (config.path.parent / "modules" / module).exists():
        raise Bad(t("{name} is already here", name=found.name))
    place(CATALOG / module, config, mark=True)
    turn(config, module, True)
    return t("{name} installed", name=found.name)


def remove(config, module, data=False):
    """data: deletes what the module saved too."""
    home = config.path.parent
    dest = home / "modules" / module
    if not ID.fullmatch(module) or not dest.is_dir():
        raise Bad(t("There is no module {module}", module=module))
    turn(config, module, False)
    shutil.rmtree(dest)
    kept = home / "modules-data" / module
    if data and kept.is_dir():
        shutil.rmtree(kept)
    said = t("{module} uninstalled.", module=module)
    return f"{said} {t('Its data stays in {kept}', kept=kept)}" if kept.exists() else said


def setup(config, name, modules=None):
    """First configuration: the profile, or the modules chosen starting from it. What does not work here is skipped."""
    if name not in profiles():
        raise Bad(t("Unknown profile: {name}. Available: {profiles}", name=name, profiles=', '.join(profiles())))
    wanted = profiles()[name]["modules"] if modules is None else modules
    unknown = [i for i in wanted if i not in ids()]
    if unknown:
        raise Bad(t("Not in the catalog: {unknown}", unknown=', '.join(unknown)))
    on = _fill(config, wanted)
    keep(config, modules=on, profile=name, format=FORMAT)
    return f"{profiles()[name]['name']}: {', '.join(on) or t('no module')}"


def _fill(config, wanted):
    done = []
    for i in wanted:
        if (config.path.parent / "modules" / i).exists():
            done.append(i)
        elif not Module(CATALOG / i, installed=False).why:
            place(CATALOG / i, config, mark=True)
            done.append(i)
    return done


def migrate(config):
    """Since the base modules were part of the agent: they all stay, on or off as they were."""
    if config.get("format") == FORMAT:
        return
    here = _fill(config, BEFORE)
    for i, known in ADOPT.items():
        folder = config.path.parent / "modules" / i
        if folder.is_dir() and digest(folder) == known:
            (folder / MARK).write_text(known)
    on = config.get("modules")
    keep(config, modules=here if on is None else on, format=FORMAT)


def prepare(config):
    """Before starting: moving from the earlier version, first time without anyone having chosen, updates."""
    migrate(config)
    if "modules" not in config:
        setup(config, profile(config))
    mine = ids()
    for m in discover(config.path.parent):
        if not m.custom and m.id in mine and digest(CATALOG / m.id) != m.digest:
            try:
                place(CATALOG / m.id, config, mark=True)
                print(f"Module {m.id} updated")
            except OSError as e:
                print(f"WARNING: module {m.id} not updated: {e}")
