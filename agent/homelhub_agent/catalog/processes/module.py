"""I programmi che usano piu' processore o memoria. Si chiudono solo quelli dello stesso utente dell'agent."""
import getpass
import os
import time

import psutil

from homelhub_agent import ui

SHOWN = 15
CORES = psutil.cpu_count() or 1
_by = "cpu"
_seen = {}          # (pid, avvio) -> Process: la CPU si misura tra una lettura e l'altra
_read = (0.0, [])


def _mine():
    """Il nome del proprio utente come lo scrive psutil."""
    try:
        return psutil.Process().username()
    except psutil.Error:
        return getpass.getuser()


ME = _mine()


def untouchable():
    """L'agent e chi lo ha avviato: chiudendoli da qui non si potrebbe piu' tornare indietro."""
    try:
        return {os.getpid(), *(p.pid for p in psutil.Process().parents())}
    except psutil.Error:
        return {os.getpid(), os.getppid()}


def read():
    """[(processo, nome, utente, cpu, memoria)]. Piu' app aperte fanno una sola lettura."""
    global _seen, _read
    if time.monotonic() - _read[0] < 1.5:
        return _read[1]
    now, rows = {}, []
    for p in psutil.process_iter():
        try:
            key = (p.pid, p.create_time())
            p = _seen.get(key, p)
            with p.oneshot():
                cpu = p.cpu_percent() / CORES       # la prima volta e' 0
                rows.append((p, p.name(), p.username(), cpu, p.memory_info().rss))
            now[key] = p
        except (psutil.Error, OSError):             # finito nel frattempo, o protetto
            continue
    if not _seen and rows:
        _seen = now
        time.sleep(.3)
        return read()
    _seen, _read = now, (time.monotonic(), rows)
    return rows


def size(n):
    return f"{n / (1 << 30):.1f} GB".replace(".", ",") if n >= 1 << 30 else f"{n >> 20} MB"


def page():
    rows, keep = read(), untouchable()
    rows = sorted((r for r in rows if r[0].pid), key=lambda r: (r[3], r[4]) if _by == "cpu" else r[4], reverse=True)[:SHOWN]
    found = []
    for p, name, user, cpu, memory in rows:
        can = user == ME and p.pid not in keep
        found.append(ui.item(
            name, f"{cpu:.1f}% CPU · {size(memory)}".replace(".", ",") + ("" if user == ME else f" · {user.rpartition(chr(92))[2]}"),
            buttons=[ui.button("Chiudi", "close", [p.pid, p.create_time()],
                               confirm=f"Chiudere {name}? Ciò che non è salvato va perso.")] if can else ()))
    return [ui.choice("In ordine di", "sort", _by, {"cpu": "Processore", "memory": "Memoria"}), ui.items(found)]


def sort(value, fields):
    global _by
    if value in ("cpu", "memory"):
        _by = value


def close(value, fields):
    """value: numero e ora di avvio. Il numero da solo non basta: puo' essere gia' di un altro programma."""
    global _read
    try:
        pid, born = int(value[0]), float(value[1])
        p = psutil.Process(pid)
        if p.create_time() != born:
            raise psutil.NoSuchProcess(pid)
        name = p.name()
        if p.username() != ME or pid in untouchable():
            raise ui.Problem(f"{name} non si può chiudere da qui")
        p.terminate()
        try:
            p.wait(3)
        except psutil.TimeoutExpired:
            return f"{name} non si è ancora chiuso: forse chiede di salvare"
    except (TypeError, ValueError, IndexError):
        raise ui.Problem("Programma non valido")
    except psutil.NoSuchProcess:
        raise ui.Problem("Questo programma è già chiuso")
    except psutil.AccessDenied:
        raise ui.Problem("Il sistema non permette di chiuderlo")
    finally:
        _read = (0.0, [])
    return f"{name} chiuso"


def setup(ctx):
    ctx.page(page, refresh=3)
    ctx.action("sort", sort)
    ctx.action("close", close)
