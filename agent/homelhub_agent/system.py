"""Cose che dipendono dal sistema, usate da piu' moduli."""
import asyncio
import os
import platform
import sys

# In Termux platform.system() risponde "Linux" o "Android" secondo la versione di Python.
SYSTEM = "android" if hasattr(sys, "getandroidapilevel") else platform.system().lower()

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
