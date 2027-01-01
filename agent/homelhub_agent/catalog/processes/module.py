"""The programs that use the most processor or memory. Only those of the same user as the agent can be closed."""
import getpass
import os
import time

import psutil

from homelhub_agent import ui
from homelhub_agent.i18n import t

SHOWN = 15
CORES = psutil.cpu_count() or 1
_by = "cpu"
_seen = {}          # (pid, start) -> Process: the CPU is measured between one reading and the next
_read = (0.0, [])


def _mine():
    """The name of our own user as psutil writes it."""
    try:
        return psutil.Process().username()
    except psutil.Error:
        return getpass.getuser()


ME = _mine()


def untouchable():
    """The agent and whoever started it: closing them from here there would be no way back."""
    try:
        return {os.getpid(), *(p.pid for p in psutil.Process().parents())}
    except psutil.Error:
        return {os.getpid(), os.getppid()}


def read():
    """[(process, name, user, cpu, memory)]. Several open apps do a single reading."""
    global _seen, _read
    if time.monotonic() - _read[0] < 1.5:
        return _read[1]
    now, rows = {}, []
    for p in psutil.process_iter():
        try:
            key = (p.pid, p.create_time())
            p = _seen.get(key, p)
            with p.oneshot():
                cpu = p.cpu_percent() / CORES       # the first time it is 0
                rows.append((p, p.name(), p.username(), cpu, p.memory_info().rss))
            now[key] = p
        except (psutil.Error, OSError):             # ended in the meantime, or protected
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
            buttons=[ui.button(t("Close"), "close", [p.pid, p.create_time()],
                               confirm=t("Close {name}? What is not saved gets lost.", name=name))] if can else ()))
    return [ui.choice(t("Sorted by"), "sort", _by, {"cpu": t("Processor"), "memory": t("Memory")}), ui.items(found)]


def sort(value, fields):
    global _by
    if value in ("cpu", "memory"):
        _by = value


def close(value, fields):
    """value: number and start time. The number alone is not enough: it may already belong to another program."""
    global _read
    try:
        pid, born = int(value[0]), float(value[1])
        p = psutil.Process(pid)
        if p.create_time() != born:
            raise psutil.NoSuchProcess(pid)
        name = p.name()
        if p.username() != ME or pid in untouchable():
            raise ui.Problem(t("{name} cannot be closed from here", name=name))
        p.terminate()
        try:
            p.wait(3)
        except psutil.TimeoutExpired:
            return t("{name} has not closed yet: maybe it is asking to save", name=name)
    except (TypeError, ValueError, IndexError):
        raise ui.Problem(t("Invalid program"))
    except psutil.NoSuchProcess:
        raise ui.Problem(t("This program is already closed"))
    except psutil.AccessDenied:
        raise ui.Problem(t("The system does not allow closing it"))
    finally:
        _read = (0.0, [])
    return t("{name} closed", name=name)


def setup(ctx):
    ctx.page(page, refresh=3)
    ctx.action("sort", sort)
    ctx.action("close", close)
