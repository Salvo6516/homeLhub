"""
Il catalogo: i moduli che si possono installare, e quali conviene mettere su un telefono, un PC o un server.

Sta in catalog/, dentro l'agent, e da li' non si esegue nulla: installare copia la cartella in modules/. Quando l'agent
si aggiorna si aggiornano anche le copie, tranne quelle modificate a mano.
"""
import json
import shutil
import tempfile
from pathlib import Path

from .config import Config
from .loader import ID, MARK, Bad, Module, digest, discover
from .system import SYSTEM

CATALOG = Path(__file__).with_name("catalog")
FORMAT = 2                          # nella configurazione: da quando i moduli si installano
BEFORE = ["dashboard", "files", "media", "notifications"]      # prima c'erano sempre questi
# Servizi della versione 2.0, che si aggiungeva a mano: e' lo stesso del catalogo.
ADOPT = {"services": "791255adf9664df7da9bb3246748db4b510ce7828cd18cdbb2a27b8aede11086"}
SKIP = shutil.ignore_patterns("__pycache__", ".*")


def profiles():
    return json.loads((CATALOG / "profiles.json").read_text(encoding="utf-8"))


def profile(config):
    name = config.get("profile")
    return name if name in profiles() else "phone" if SYSTEM == "android" else "pc"


def ids():
    return [f.parent.name for f in CATALOG.glob("*/module.json")]


def ordered(config, modules):
    """Nell'ordine del profilo, che e' quello in cui l'app li propone. Gli altri in fondo, per nome."""
    first = profiles()[profile(config)]["modules"]
    return sorted(modules, key=lambda m: (first.index(m.id) if m.id in first else len(first), m.info["name"].lower()))


def listing(config, running=()):
    """Installati e disponibili. running: quelli dell'agent acceso, che sanno anche com'e' andato l'avvio."""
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
    """Copia un modulo al suo posto, al posto di quello che c'e': mai uno a meta'."""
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
    """Dal file: quella in memoria puo' avere valori di questo solo avvio (run --host)."""
    return Config.load(config.path) if config.path.exists() else config


def keep(config, **changes):
    saved = _saved(config)
    saved.update(changes)
    saved.save()
    config.update(changes)


def turn(config, module, on):
    """Solo la scelta: avviarlo tocca all'agent."""
    now = _saved(config).get("modules") or []
    keep(config, modules=[i for i in now if i != module] + ([module] if on else []))


def install(config, module):
    """Dal catalogo. Resta acceso o spento com'era; quello nuovo nasce acceso."""
    if module not in ids():
        raise Bad(f"Nel catalogo non c'è {module}")
    found = Module(CATALOG / module, installed=False)
    if found.broken or found.why:
        raise Bad(found.why or found.error)
    if (config.path.parent / "modules" / module).exists():
        raise Bad(f"{found.info['name']} c'è già")
    place(CATALOG / module, config, mark=True)
    turn(config, module, True)
    return f"{found.info['name']} installato"


def remove(config, module, data=False):
    """data: cancella anche cio' che il modulo ha salvato."""
    home = config.path.parent
    dest = home / "modules" / module
    if not ID.fullmatch(module) or not dest.is_dir():
        raise Bad(f"Non c'è un modulo {module}")
    turn(config, module, False)
    shutil.rmtree(dest)
    kept = home / "modules-data" / module
    if data and kept.is_dir():
        shutil.rmtree(kept)
    return f"{module} disinstallato." + (f" I suoi dati restano in {kept}" if kept.exists() else "")


def setup(config, name, modules=None):
    """Prima configurazione: il profilo, o i moduli scelti partendo da li'. Cio' che qui non funziona si salta."""
    if name not in profiles():
        raise Bad(f"Profilo sconosciuto: {name}. Disponibili: {', '.join(profiles())}")
    wanted = profiles()[name]["modules"] if modules is None else modules
    unknown = [i for i in wanted if i not in ids()]
    if unknown:
        raise Bad(f"Nel catalogo non c'è {', '.join(unknown)}")
    on = _fill(config, wanted)
    keep(config, modules=on, profile=name, format=FORMAT)
    return f"{profiles()[name]['name']}: {', '.join(on) or 'nessun modulo'}"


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
    """Da quando i moduli di base erano parte dell'agent: restano tutti, accesi o spenti com'erano."""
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
    """Prima di avviare: passaggio dalla versione di prima, prima volta senza che nessuno abbia scelto, aggiornamenti."""
    migrate(config)
    if "modules" not in config:
        setup(config, profile(config))
    mine = ids()
    for m in discover(config.path.parent):
        if not m.custom and m.id in mine and digest(CATALOG / m.id) != m.digest:
            try:
                place(CATALOG / m.id, config, mark=True)
                print(f"Modulo {m.id} aggiornato")
            except OSError as e:
                print(f"ATTENZIONE: modulo {m.id} non aggiornato: {e}")
