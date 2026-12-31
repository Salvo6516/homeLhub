"""Cose che dipendono dal sistema, usate da piu' moduli."""
import asyncio
import functools
import hashlib
import os
import platform
import sys
from pathlib import Path

# In Termux platform.system() risponde "Linux" o "Android" secondo la versione di Python.
SYSTEM = "android" if hasattr(sys, "getandroidapilevel") else platform.system().lower()

# Senza una console propria (pythonw), ogni programma lanciato ne aprirebbe una sullo schermo.
QUIET = {"creationflags": 0x08000000} if SYSTEM == "windows" else {}


@functools.cache
def build():
    """Cambia con ogni modifica al codice: l'app riconosce un agent rimasto alla versione di prima."""
    here = Path(__file__).parent
    h = hashlib.sha256()
    for f in sorted(p for p in here.rglob("*") if p.suffix in (".py", ".json")):
        h.update(str(f.relative_to(here)).replace("\\", "/").encode() + f.read_bytes().replace(b"\r\n", b"\n"))
    return h.hexdigest()[:12]


# Le librerie di Windows sono asincrone e vogliono sempre lo stesso ciclo: gira nel thread principale (core.serve).
loop = asyncio.new_event_loop()


def wait(coro, timeout=20):
    """Esegue una coroutine da un thread del server e ne aspetta il risultato."""
    return asyncio.run_coroutine_threadsafe(coro, loop).result(timeout)


def session_env():
    """Il servizio systemd non ha la sessione utente: servono bus D-Bus e socket audio dell'utente."""
    env = dict(os.environ)
    env.setdefault("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")
    env.setdefault("DBUS_SESSION_BUS_ADDRESS", f"unix:path={env['XDG_RUNTIME_DIR']}/bus")
    return env
