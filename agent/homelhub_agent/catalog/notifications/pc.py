"""
Notifications arriving on the desktop. GET /list, same format on every system:
{available, reason, updated_s_ago, items:[{id,app,title,text,time}]}. Without an id it cannot be deleted.

Linux:   we listen to the Notify calls on the D-Bus bus of the user session (busctl monitor):
         it works with any desktop environment, but sees only the notifications that arrived AFTER the agent started.
         The answer tells the number given to each, needed to close it on the desktop too.
Windows: the notification center is read (UserNotificationListener) when a request arrives: a notification
         closed on the PC disappears from here too. Real-time notices would require a packaged app.
Notifications stay in memory only (last 50).
"""
import asyncio
import itertools
import json
import shutil
import subprocess
import threading
import time
from collections import deque

from homelhub_agent import ui
from homelhub_agent.core import HttpError
from homelhub_agent.i18n import again, t
from homelhub_agent.system import SYSTEM, session_env, wait

MATCH = "type='method_call',interface='org.freedesktop.Notifications',member='Notify'"
REPLY = "type='method_return',sender='org.freedesktop.Notifications'"

_items = deque(maxlen=50)
_lock = threading.Lock()
_ids = itertools.count(1)
_asked = {}         # (who, number of the call) -> id: waiting for the answer
_real = {}          # id -> (notification center, number): to really close them
_state = {"running": False, "reason": None, "last": None}


def parse_line(line):
    """A JSON line of `busctl monitor --json=short` -> notification, or None."""
    try:
        msg = json.loads(line)
        if msg.get("member") != "Notify":
            return None
        app, _rid, _icon, title, text = msg["payload"]["data"][:5]
    except Exception:
        return None
    title, text = str(title).strip(), str(text).strip()
    if not title and not text:
        return None
    return {"app": str(app) or "?", "title": title[:200], "text": text[:500], "time": int(time.time() * 1000)}


def _remember(line, id):
    msg = json.loads(line)
    _asked[msg.get("sender"), msg.get("cookie")] = id
    while len(_asked) > 50:
        del _asked[next(iter(_asked))]


def _learn(line):
    """The answer to a notification: its number, and who shows it. Valid only as long as that one is running."""
    try:
        msg = json.loads(line)
        id = _asked.pop((msg["destination"], msg["reply_cookie"]), None)
        if id:
            with _lock:
                keep = {i["id"] for i in _items}
                for old in [k for k in _real if k not in keep]:
                    del _real[old]
                _real[id] = msg["sender"], int(msg["payload"]["data"][0])
    except (KeyError, IndexError, TypeError, ValueError):
        pass


def _close(where):
    for sender, number in where:
        try:
            subprocess.run(["busctl", "--user", "call", sender, "/org/freedesktop/Notifications",
                            "org.freedesktop.Notifications", "CloseNotification", "u", str(number)],
                           stdin=subprocess.DEVNULL, capture_output=True, timeout=3, env=session_env())
        except (OSError, subprocess.TimeoutExpired):
            return          # it does not answer: they are already gone from the list


def _monitor():
    while True:
        try:
            p = subprocess.Popen(
                ["busctl", "--user", "monitor", "--json=short", "--match", MATCH, "--match", REPLY],
                stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, env=session_env())
        except OSError as e:
            _state.update(running=False, reason=t("busctl cannot be started: {e}", e=e))
            time.sleep(30)
            continue
        _state.update(running=True, reason=None)
        for line in p.stdout:
            n = parse_line(line)
            if not n:
                _learn(line)
                continue
            with _lock:
                if _items and all(_items[0][k] == n[k] for k in ("app", "title", "text")) and n["time"] - _items[0]["time"] < 2000:
                    continue
                n["id"] = str(next(_ids))
                _items.appendleft(n)
                _remember(line, n["id"])
                _state["last"] = time.time()
        _state.update(running=False, reason=t("D-Bus monitor ended, trying again"))
        time.sleep(5)


# ------------------------------------------------------------------ Windows
_win = {"at": 0.0, "answer": None}


def _win_item(n):
    """A notification of the notification center -> common format, or None if it cannot be read."""
    try:
        texts = [t.text.strip() for b in n.notification.visual.bindings for t in b.get_text_elements()]
        texts = [t for t in texts if t]
        when = int(n.creation_time.timestamp() * 1000)
    except Exception:
        return None
    if not texts:
        return None
    try:
        app = n.app_info.display_info.display_name
    except Exception:       # programs without a name registered in Windows
        app = None
    return {"id": str(n.id), "app": app or "?", "title": texts[0][:200], "text": "\n".join(texts[1:])[:500], "time": when}


async def _win_read():
    try:
        from winrt.windows.ui.notifications import NotificationKinds
        from winrt.windows.ui.notifications.management import UserNotificationListener
    except ImportError:
        return [], t("Missing libraries: pip install --upgrade -r requirements.txt")
    try:
        listener = UserNotificationListener.current
        access = listener.get_access_status()
        if access == 0:     # never asked: Windows may show a request on the PC
            access = await asyncio.wait_for(listener.request_access_async(), 15)
        if access != 1:
            return [], t("Access denied: Settings > Privacy & security > Notifications")
        found = await asyncio.wait_for(listener.get_notifications_async(NotificationKinds.TOAST), 5)
        items = [i for i in map(_win_item, found) if i]
    except Exception as e:
        return [], t("The notifications cannot be read: {name} {e}", name=type(e).__name__, e=e).strip()
    return sorted(items, key=lambda i: i["time"], reverse=True)[:50], None


async def _win_status():
    if _win["answer"] is None or time.monotonic() - _win["at"] > 2:    # several apps open, a single reading
        items, reason = await _win_read()
        _win.update(at=time.monotonic(), answer={
            "available": reason is None, "reason": reason,
            "updated_s_ago": 0 if reason is None else None, "items": items})
    return {**_win["answer"], "reason": again(_win["answer"]["reason"])}


async def _win_dismiss(ids):
    try:
        from winrt.windows.ui.notifications.management import UserNotificationListener
        for i in ids:
            UserNotificationListener.current.remove_notification(int(i))
    except Exception as e:
        raise HttpError(409, t("Notification not deleted: {name} {e}", name=type(e).__name__, e=e))
    finally:
        _win["answer"] = None


# ------------------------------------------------------------------ requests
def dismiss(ids):
    if SYSTEM == "windows":
        return wait(_win_dismiss([i for i in ids if i.isdecimal()]))
    with _lock:
        left = [i for i in _items if i["id"] not in ids]
        _items.clear()
        _items.extend(left)
        where = [_real.pop(i) for i in ids if i in _real]
    threading.Thread(target=_close, args=(where,), daemon=True).start()


def status(req=None):
    if SYSTEM == "windows":
        return wait(_win_status(), 30)
    ok = _state["running"]
    with _lock:
        items = list(_items)
    last = _state["last"]
    return {"available": ok, "reason": None if ok else (again(_state["reason"]) or t("Monitor not running")),
            "updated_s_ago": None if last is None else round(time.time() - last), "items": items}


def setup(ctx):
    ctx.page([ui.notifications()])
    ctx.get("/list", status)
    if SYSTEM == "linux":
        if shutil.which("busctl"):
            ctx.background(_monitor)
        else:
            _state["reason"] = t("busctl not found (needs systemd)")
