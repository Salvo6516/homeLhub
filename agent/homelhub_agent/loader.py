"""
Moduli: cartelle con module.json (chi e', dove funziona) e module.py con setup(ctx).

setup registra le funzioni che rispondono all'app. Un modulo spento non viene nemmeno importato;
uno che fallisce all'avvio risulta "in errore" e non ferma gli altri.
"""
import importlib
import json
import threading
import traceback
from pathlib import Path

from .system import SYSTEM

BUILTIN = Path(__file__).with_name("builtin")


class Module:
    def __init__(self, folder):
        self.info = json.loads((folder / "module.json").read_text(encoding="utf-8"))
        self.id = self.info["id"]
        self.provides = self.info.get("provides", [self.id])
        self.state, self.error = "off", None        # off | on | error | unsupported
        self.routes = {}
        if SYSTEM not in self.info.get("systems", [SYSTEM]):
            self.state = "unsupported"

    def describe(self):
        d = {k: self.info.get(k) for k in ("id", "name", "version", "description")}
        return {**d, "state": self.state, "error": self.error}

    def start(self, config):
        ctx = Context(self, config)
        try:
            importlib.import_module(f"{__package__}.builtin.{self.id}.module").setup(ctx)
        except ImportError as e:
            self.state, self.error = "error", f"Manca una dipendenza: {e.name or e}"
        except Exception as e:
            traceback.print_exc()
            self.state, self.error = "error", f"{type(e).__name__}: {e}"
        else:
            self.state, self.routes = "on", ctx.routes
            for t in ctx.threads:
                t.start()


class Context:
    """Cio' che un modulo riceve in setup()."""
    def __init__(self, module, config):
        self.config, self.system = config, SYSTEM
        self.routes, self.threads = {}, []
        self._module = module

    def get(self, path, fn):
        self.routes["GET", path] = fn

    def post(self, path, fn):
        self.routes["POST", path] = fn

    def put(self, path, fn):
        self.routes["PUT", path] = fn

    def background(self, fn):
        """Una funzione che gira per tutta la vita dell'agent."""
        self.threads.append(threading.Thread(target=fn, daemon=True, name=f"{self._module.id}-{fn.__name__}"))


def discover():
    return [Module(f.parent) for f in sorted(BUILTIN.glob("*/module.json"))]


def active(config):
    """Gli id dei moduli accesi: quelli scelti o, se non si e' scelto, tutti quelli adatti."""
    wanted = config.get("modules")
    return [m.id for m in discover() if m.state != "unsupported" and (wanted is None or m.id in wanted)]


def load(config):
    """Tutti i moduli, con avviati quelli attivi."""
    found, on = discover(), active(config)
    for m in found:
        if m.id in on:
            m.start(config)
            if m.error:
                print(f"ATTENZIONE: modulo {m.id}: {m.error}")
    return found
