"""Things that depend on the system, used by more than one module."""
import asyncio
import functools
import hashlib
import os
import platform
import sys
from pathlib import Path

SYSTEM = "android" if hasattr(sys, "getandroidapilevel") else platform.system().lower()

# Without a console of its own (pythonw), every program launched would open one on the screen.
QUIET = {"creationflags": 0x08000000} if SYSTEM == "windows" else {}


def digest(here):
    h = hashlib.sha256()
    for f in sorted(p for p in here.rglob("*") if p.suffix in (".py", ".json")):
        h.update(str(f.relative_to(here)).replace("\\", "/").encode() + f.read_bytes().replace(b"\r\n", b"\n"))
    return h.hexdigest()[:12]


@functools.cache
def build():
    """Changes with every change to the code: the app recognizes an agent left at the earlier version."""
    return digest(Path(__file__).parent)


# The Windows libraries are asynchronous and always want the same loop: it runs in the main thread (core.serve).
loop = asyncio.new_event_loop()


def wait(coro, timeout=20):
    """Runs a coroutine from a thread of the server and waits for its result."""
    return asyncio.run_coroutine_threadsafe(coro, loop).result(timeout)


def session_env():
    """The systemd service does not have the session of the user: it needs the user's D-Bus bus and audio socket."""
    env = dict(os.environ)
    env.setdefault("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")
    env.setdefault("DBUS_SESSION_BUS_ADDRESS", f"unix:path={env['XDG_RUNTIME_DIR']}/bus")
    return env
