"""
Moduli: cartelle con module.json (chi e', dove funziona) e module.py con setup(ctx).

Sono tutti uguali e stanno in modules/, accanto alla configurazione, comunque ci siano arrivati: dal catalogo
(market.py) o da una cartella (custom.py). I loro percorsi stanno sotto /m/<id>. Un modulo spento non viene nemmeno
importato; uno che fallisce all'avvio risulta "in errore" e non ferma gli altri. Vedi "Creare un modulo" nel README.

Chi viene dal catalogo ha accanto la sua impronta, nel file .catalog. Se corrisponde si puo' comandare anche a distanza;
un modulo proprio, o modificato a mano, e' codice che qui nessuno ha controllato: solo dal dispositivo.
"""
import hashlib
import importlib.util
import json
import re
import shutil
import sys
import threading
import traceback
from pathlib import Path

from . import ui
from .core import HttpError
from .system import SYSTEM

ID = re.compile(r"[a-z][a-z0-9_]{1,30}")
MARK = ".catalog"
SYSTEMS = {"linux": "Linux", "windows": "Windows", "android": "Android"}


class Bad(Exception):
    """La cartella non e' un modulo valido, o non si puo' fare cio' che si chiede."""


def read_info(folder):
    """module.json, controllato."""
    try:
        info = json.loads((folder / "module.json").read_text(encoding="utf-8-sig"))
    except FileNotFoundError:
        raise Bad("Manca module.json")
    except (OSError, ValueError) as e:
        raise Bad(f"module.json non si legge: {e}")
    if not isinstance(info, dict) or not ID.fullmatch(str(info.get("id"))):
        raise Bad("In module.json serve \"id\": lettere minuscole, numeri e _, da 2 a 31 caratteri")
    if not isinstance(info.get("name"), str) or not info["name"].strip():
        raise Bad("In module.json manca \"name\"")
    for key in ("systems", "needs", "can", "provides"):
        if not isinstance(info.get(key, []), list):
            raise Bad(f"\"{key}\" deve essere un elenco")
    if any(not isinstance(n, dict) or not (n.get("program") or n.get("library")) for n in info.get("needs", [])):
        raise Bad("Ogni voce di \"needs\" vuole \"program\" o \"library\"")
    if not (folder / "module.py").is_file():
        raise Bad("Manca module.py")
    return info


def digest(folder):
    """Cambia con il codice del modulo, non con i file che Python ci lascia accanto."""
    h = hashlib.sha256()
    for f in sorted(p for p in folder.rglob("*") if p.suffix in (".py", ".json")):
        h.update(f.relative_to(folder).as_posix().encode() + f.read_bytes())
    return h.hexdigest()


def unsupported(info):
    """Perche' il modulo non puo' funzionare qui, o None. Non ne esegue il codice."""
    systems = info.get("systems", [SYSTEM])
    if SYSTEM not in systems:
        return "Funziona solo su " + " e ".join(SYSTEMS.get(s, str(s)) for s in systems)
    for n in info.get("needs", []):
        if not (shutil.which(n["program"]) if n.get("program") else importlib.util.find_spec(n["library"])):
            return f"Serve {need_name(n)}, che qui non c'è"
    return None


def need_name(n):
    return str(n.get("name") or n.get("program") or n.get("library"))


class Module:
    """Una cartella: installata, o ancora nel catalogo."""
    def __init__(self, folder, installed=True):
        self.folder, self.installed = folder, installed
        self.state, self.error, self.why = "off", None, None        # off | on | error | unsupported
        self.routes, self.page = {}, False      # page: False, True, o i blocchi se non cambiano mai
        self._ctx, self.broken = None, False
        try:
            self.info = read_info(folder)
            if self.info["id"] != folder.name:
                raise Bad(f"La cartella deve chiamarsi come l'id: {self.info['id']}")
        except Bad as e:
            self.info = {"id": folder.name, "name": folder.name}
            self.state, self.error, self.broken = "error", str(e), True
        self.id = self.info["id"]
        self.digest = digest(folder)
        self.custom = installed and not self._from_catalog()
        self.why = unsupported(self.info)
        if self.why and not self.broken:
            self.state = "unsupported"

    def _from_catalog(self):
        try:
            return (self.folder / MARK).read_text().strip() == self.digest
        except OSError:
            return False

    def describe(self):
        d = {k: self.info.get(k) for k in ("id", "name", "version", "description", "details", "category", "author")}
        return {**d, "can": self.info.get("can", []), "needs": [need_name(n) for n in self.info.get("needs", [])],
                "systems": [SYSTEMS.get(s, str(s)) for s in self.info.get("systems", [SYSTEM])],
                "provides": self.info.get("provides", []), "settings": self.info.get("settings") is True, "installed": self.installed, "custom": self.custom,
                "state": self.state, "error": self.error, "why": self.why, "page": self.page if self.state == "on" else False}

    def _import(self):
        # Come un pacchetto: module.py puo' importare i file accanto con  from . import altro
        name = f"homelhub_module_{self.id}"
        for old in [k for k in sys.modules if k == name or k.startswith(name + ".")]:
            del sys.modules[old]
        spec = importlib.util.spec_from_file_location(name, self.folder / "module.py", submodule_search_locations=[str(self.folder)])
        sys.modules[name] = module = importlib.util.module_from_spec(spec)
        try:
            spec.loader.exec_module(module)
        except BaseException:
            del sys.modules[name]
            raise
        return module

    def start(self, config, background=True):
        if self.broken or self.state in ("unsupported", "on"):
            return
        if self._ctx:               # gia' avviato e poi spento: il codice e' ancora qui
            self.state, self.routes = "on", self._ctx.routes
            return
        ctx = Context(self, config)
        self.error = None
        try:
            self._import().setup(ctx)
        except ImportError as e:
            self.state, self.error = "error", f"Manca una dipendenza: {e.name or e}"
        except (Exception, SystemExit) as e:
            traceback.print_exc()
            self.state, self.error = "error", f"{type(e).__name__}: {e}"
        else:
            self._ctx = ctx
            self.state, self.routes = "on", ctx.routes
            for t in ctx.threads if background else ():
                t.start()

    def stop(self):
        """L'app non lo vede piu'. Cio' che gira in sottofondo finisce al prossimo riavvio dell'agent."""
        if not self.broken and self.state != "unsupported":
            self.state, self.routes, self.error = "off", {}, None


def _act(actions, d):
    """Esegue {action, value, fields} e restituisce cosa dire."""
    if not isinstance(d, dict):
        raise HttpError(400, "JSON non valido")
    name, fields = d.get("action"), d.get("fields")
    action = actions.get(name) if isinstance(name, str) else None
    if not action:
        raise HttpError(404, "Azione sconosciuta")
    fields = fields if isinstance(fields, dict) else {}
    said = action(d.get("value"), {str(k): str(v) for k, v in fields.items()})
    return said if isinstance(said, str) else None


class Context:
    """Cio' che un modulo riceve in setup()."""
    def __init__(self, module, config):
        self.config, self.system = config, SYSTEM
        self.routes, self.threads = {}, []
        self._module = module
        self._actions, self._settings = {}, None

    @property
    def data(self):
        """Una cartella per i file del modulo: resta quando il modulo si aggiorna."""
        folder = self.config.path.parent / "modules-data" / self._module.id
        folder.mkdir(mode=0o700, parents=True, exist_ok=True)
        return folder

    def _add(self, method, path, fn):
        self.routes[method, f"/m/{self._module.id}{path}"] = fn

    def get(self, path, fn):
        self._add("GET", path, fn)

    def post(self, path, fn):
        self._add("POST", path, fn)

    def put(self, path, fn):
        self._add("PUT", path, fn)

    def background(self, fn):
        """Una funzione che gira per tutta la vita dell'agent."""
        self.threads.append(threading.Thread(target=fn, daemon=True, name=f"{self._module.id}-{fn.__name__}"))

    def page(self, page, refresh=5):
        """La pagina nell'app, fatta di blocchi (vedi ui.py): una funzione che li restituisce, riletta ogni refresh
        secondi, o direttamente l'elenco se non cambiano mai."""
        fixed = None if callable(page) else ui.clean(page)

        def show(req=None):
            return {"blocks": ui.clean(page()) if fixed is None else fixed, "refresh": max(1, refresh)}

        def do(req):
            return {"message": _act(self._actions, req.json()), "page": show()}
        self._module.page = True if fixed is None else fixed
        self.get("/page", show)
        self.post("/do", do)

    def action(self, name, fn):
        """Cosa fa un pulsante: fn(value, fields). Se restituisce un testo, l'app lo mostra."""
        self._actions[name] = fn

    def settings(self, page, **actions):
        """Cio' che si decide solo dal dispositivo: una pagina come l'altra, ma che dalla rete non si raggiunge. La aprono
        l'app di questo dispositivo, il menu dei server e  homelhub-agent settings.  In module.json serve "settings": true.
        Gira in un processo a parte: cio' che cambia va scritto in ctx.data, e riletto dalla pagina normale."""
        self._settings = page, actions

    def configure(self, d=None):
        """Chiamata da quei tre. d: come per /do, o None per la sola pagina."""
        if not self._settings:
            raise Bad(f"{self._module.info['name']} non ha niente da impostare")
        page, actions = self._settings
        return {"message": None if d is None else _act(actions, d), "page": {"blocks": ui.clean(page()), "refresh": 3600}}


def discover(folder):
    """I moduli installati, data la cartella della configurazione."""
    try:
        return [Module(p) for p in sorted((Path(folder) / "modules").iterdir()) if p.is_dir() and p.name[0] not in "._"]
    except OSError:
        return []


def configure(config, module, d=None):
    """Le impostazioni di un modulo acceso, senza passare dall'agent: lo si carica qui."""
    m = next((m for m in discover(config.path.parent) if m.id == module), None)
    if not m:
        raise Bad(f"{module} non è installato")
    if m.broken or m.why:
        raise Bad(m.error or m.why)
    if module not in (config.get("modules") or []):
        raise Bad(f"{m.info['name']} è spento: prima accendilo")
    m.start(config, background=False)
    if m.error:
        raise Bad(m.error)
    try:
        return m._ctx.configure(d)
    except HttpError as e:
        raise Bad(e.detail)


def active(config):
    """Gli id dei moduli accesi."""
    wanted = config.get("modules") or []
    return [m.id for m in discover(config.path.parent) if m.state != "unsupported" and m.id in wanted]


def load(config):
    """Tutti i moduli installati, con avviati quelli accesi."""
    from . import market
    market.prepare(config)
    found = market.ordered(config, discover(config.path.parent))
    for m in found:
        if m.id in (config.get("modules") or []):
            m.start(config)
            if m.error:
                print(f"ATTENZIONE: modulo {m.id}: {m.error}")
    return found
