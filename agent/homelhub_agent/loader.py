"""
Modules: folders with module.json (what it is, where it works) and module.py with setup(ctx).

They are all alike and live in modules/, next to the configuration, however they got there: from the catalog
(market.py) or from a folder (custom.py). Their paths are under /m/<id>. A module that is off is not even
imported; one that fails at the start shows as "in error" and does not stop the others. See "Creating a module"
in the README.

Those coming from the catalog have their digest next to them, in the .catalog file. If it matches they can be managed
remotely too; a module of one's own, or modified by hand, is code nobody checked here: only from the device.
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
from .i18n import again, local, t
from .system import SYSTEM

ID = re.compile(r"[a-z][a-z0-9_]{1,30}")
MARK = ".catalog"
SYSTEMS = {"linux": "Linux", "windows": "Windows", "android": "Android"}


class Bad(Exception):
    """The folder is not a valid module, or what was asked cannot be done."""


def read_info(folder):
    """module.json, checked."""
    try:
        info = json.loads((folder / "module.json").read_text(encoding="utf-8-sig"))
    except FileNotFoundError:
        raise Bad(t("module.json is missing"))
    except (OSError, ValueError) as e:
        raise Bad(t("module.json cannot be read: {e}", e=e))
    if not isinstance(info, dict) or not ID.fullmatch(str(info.get("id"))):
        raise Bad(t("module.json needs \"id\": lowercase letters, digits and _, from 2 to 31 characters"))
    if not isinstance(info.get("name"), str) or not info["name"].strip():
        raise Bad(t("\"name\" is missing in module.json"))
    for key in ("systems", "needs", "can", "provides"):
        if not isinstance(info.get(key, []), list):
            raise Bad(t("\"{key}\" must be a list", key=key))
    if any(not isinstance(n, dict) or not (n.get("program") or n.get("library")) for n in info.get("needs", [])):
        raise Bad(t("Every entry of \"needs\" wants \"program\" or \"library\""))
    if not (folder / "module.py").is_file():
        raise Bad(t("module.py is missing"))
    return info


def digest(folder):
    """Changes with the code of the module, not with the files Python leaves next to it."""
    h = hashlib.sha256()
    for f in sorted(p for p in folder.rglob("*") if p.suffix in (".py", ".json")):
        h.update(f.relative_to(folder).as_posix().encode() + f.read_bytes())
    return h.hexdigest()


def unsupported(info):
    """Why the module cannot work here, or None. Does not run its code."""
    systems = info.get("systems", [SYSTEM])
    if SYSTEM not in systems:
        return t("Works only on {systems}", systems=" + ".join(SYSTEMS.get(s, str(s)) for s in systems))
    for n in info.get("needs", []):
        if not (shutil.which(n["program"]) if n.get("program") else importlib.util.find_spec(n["library"])):
            return t("Needs {n}, which is not here", n=need_name(n))
    return None


def need_name(n):
    return str(n.get("name") or n.get("program") or n.get("library"))


class Module:
    """A folder: installed, or still in the catalog."""
    def __init__(self, folder, installed=True):
        self.folder, self.installed = folder, installed
        self.state, self.error, self.why = "off", None, None        # off | on | error | unsupported
        self.routes, self.page = {}, False      # page: False, True, or the blocks if they never change
        self._ctx, self.broken = None, False
        try:
            self.info = read_info(folder)
            if self.info["id"] != folder.name:
                raise Bad(t("The folder must be named like the id: {id}", id=self.info['id']))
        except Bad as e:
            self.info = {"id": folder.name, "name": folder.name}
            self.state, self.error, self.broken = "error", again(e), True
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

    @property
    def name(self):
        return local(self.info, "name")

    def describe(self):
        d = {k: local(self.info, k) for k in ("id", "name", "version", "description", "details", "category", "author")}
        return {**d, "can": local(self.info, "can") or [], "needs": [need_name(n) for n in self.info.get("needs", [])],
                "systems": [SYSTEMS.get(s, str(s)) for s in self.info.get("systems", [SYSTEM])],
                "provides": self.info.get("provides", []), "settings": self.info.get("settings") is True, "installed": self.installed, "custom": self.custom,
                "state": self.state, "error": again(self.error), "why": again(self.why), "page": self.page if self.state == "on" else False}

    def _import(self):
        # As a package: module.py can import the files next to it with  from . import other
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
        if self._ctx:               # already started and then turned off: the code is still here
            self.state, self.routes = "on", self._ctx.routes
            return
        ctx = Context(self, config)
        self.error = None
        try:
            self._import().setup(ctx)
        except ImportError as e:
            self.state, self.error = "error", t("A dependency is missing: {why}", why=e.name or e)
        except (Exception, SystemExit) as e:
            traceback.print_exc()
            self.state, self.error = "error", f"{type(e).__name__}: {e}"
        else:
            self._ctx = ctx
            self.state, self.routes = "on", ctx.routes
            for thread in ctx.threads if background else ():
                thread.start()

    def stop(self):
        """The app no longer sees it. What runs in the background ends at the next restart of the agent."""
        if not self.broken and self.state != "unsupported":
            self.state, self.routes, self.error = "off", {}, None


def _act(actions, d):
    """Runs {action, value, fields} and returns what to say."""
    if not isinstance(d, dict):
        raise HttpError(400, t("Invalid JSON"))
    name, fields = d.get("action"), d.get("fields")
    action = actions.get(name) if isinstance(name, str) else None
    if not action:
        raise HttpError(404, t("Unknown action"))
    fields = fields if isinstance(fields, dict) else {}
    said = action(d.get("value"), {str(k): str(v) for k, v in fields.items()})
    return said if isinstance(said, str) else None


class Context:
    """What a module receives in setup()."""
    def __init__(self, module, config):
        self.config, self.system = config, SYSTEM
        self.routes, self.threads = {}, []
        self._module = module
        self._actions, self._settings = {}, None

    @property
    def data(self):
        """A folder for the files of the module: it stays when the module is updated."""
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
        """A function that runs for the whole life of the agent."""
        self.threads.append(threading.Thread(target=fn, daemon=True, name=f"{self._module.id}-{fn.__name__}"))

    def page(self, page, refresh=5):
        """The page in the app, made of blocks (see ui.py): a function that returns them, read again every refresh
        seconds, or directly the list if they never change."""
        fixed = None if callable(page) else ui.clean(page)

        def show(req=None):
            return {"blocks": ui.clean(page()) if fixed is None else fixed, "refresh": max(1, refresh)}

        def do(req):
            return {"message": _act(self._actions, req.json()), "page": show()}
        self._module.page = True if fixed is None else fixed
        self.get("/page", show)
        self.post("/do", do)

    def action(self, name, fn):
        """What a button does: fn(value, fields). If it returns a text, the app shows it."""
        self._actions[name] = fn

    def settings(self, page, **actions):
        """What is decided only from the device: a page like the other, but out of reach from the network. It is opened by
        the app of this device, the menu of servers and  homelhub-agent settings.  module.json needs "settings": true.
        It runs in a process of its own: what changes must be written in ctx.data, and read again by the normal page."""
        self._settings = page, actions

    def configure(self, d=None):
        """Called by those three. d: as for /do, or None for the page alone."""
        if not self._settings:
            raise Bad(t("{name} has nothing to set up", name=self._module.name))
        page, actions = self._settings
        return {"message": None if d is None else _act(actions, d), "page": {"blocks": ui.clean(page()), "refresh": 3600}}


def discover(folder):
    """The installed modules, given the folder of the configuration."""
    try:
        return [Module(p) for p in sorted((Path(folder) / "modules").iterdir()) if p.is_dir() and p.name[0] not in "._"]
    except OSError:
        return []


def configure(config, module, d=None):
    """The settings of a module that is on, without going through the agent: it is loaded here."""
    m = next((m for m in discover(config.path.parent) if m.id == module), None)
    if not m:
        raise Bad(t("{module} is not installed", module=module))
    if m.broken or m.why:
        raise Bad(m.error or m.why)
    if module not in (config.get("modules") or []):
        raise Bad(t("{name} is off: turn it on first", name=m.name))
    m.start(config, background=False)
    if m.error:
        raise Bad(m.error)
    try:
        return m._ctx.configure(d)
    except HttpError as e:
        raise Bad(e.detail)


def active(config):
    """The ids of the modules that are on."""
    wanted = config.get("modules") or []
    return [m.id for m in discover(config.path.parent) if m.state != "unsupported" and m.id in wanted]


def load(config):
    """All the installed modules, with those that are on started."""
    from . import market
    market.prepare(config)
    found = market.ordered(config, discover(config.path.parent))
    for m in found:
        if m.id in (config.get("modules") or []):
            m.start(config)
            if m.error:
                print(f"WARNING: module {m.id}: {m.error}")
    return found
