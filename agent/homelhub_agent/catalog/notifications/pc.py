"""
Notifiche in arrivo sul desktop. GET /list, stesso formato su tutti i sistemi:
{available, reason, updated_s_ago, items:[{id,app,title,text,time}]}. Senza id non si puo' eliminare.

Linux:   si ascoltano le chiamate Notify sul bus D-Bus della sessione utente (busctl monitor):
         funziona con qualsiasi ambiente grafico, ma vede solo le notifiche arrivate DOPO l'avvio dell'agent.
         Dalla risposta si impara il numero dato a ognuna, che serve per chiuderla anche sul desktop.
Windows: si legge il centro notifiche (UserNotificationListener) quando arriva una richiesta: una notifica
         chiusa sul PC sparisce anche da qui. Gli avvisi in tempo reale richiederebbero un'app pacchettizzata.
Le notifiche restano solo in memoria (ultime 50).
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
from homelhub_agent.system import SYSTEM, session_env, wait

MATCH = "type='method_call',interface='org.freedesktop.Notifications',member='Notify'"
REPLY = "type='method_return',sender='org.freedesktop.Notifications'"

_items = deque(maxlen=50)
_lock = threading.Lock()
_ids = itertools.count(1)
_asked = {}         # (chi, numero della chiamata) -> id: aspettano la risposta
_real = {}          # id -> (centro notifiche, numero): per chiuderle davvero
_state = {"running": False, "reason": None, "last": None}


def parse_line(line):
    """Una riga JSON di `busctl monitor --json=short` -> notifica, oppure None."""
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
    """La risposta a una notifica: il suo numero, e chi la mostra. Vale solo finche' quello e' acceso."""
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
            return          # non risponde: dall'elenco sono gia' tolte


def _monitor():
    while True:
        try:
            p = subprocess.Popen(
                ["busctl", "--user", "monitor", "--json=short", "--match", MATCH, "--match", REPLY],
                stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, env=session_env())
        except OSError as e:
            _state.update(running=False, reason=f"busctl non avviabile: {e}")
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
        _state.update(running=False, reason="Monitor D-Bus terminato, riprovo")
        time.sleep(5)


# ------------------------------------------------------------------ Windows
_win = {"at": 0.0, "answer": None}


def _win_item(n):
    """Una notifica del centro notifiche -> formato comune, oppure None se non e' leggibile."""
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
    except Exception:       # programmi senza un nome registrato in Windows
        app = None
    return {"id": str(n.id), "app": app or "?", "title": texts[0][:200], "text": "\n".join(texts[1:])[:500], "time": when}


async def _win_read():
    try:
        from winrt.windows.ui.notifications import NotificationKinds
        from winrt.windows.ui.notifications.management import UserNotificationListener
    except ImportError:
        return [], "Librerie mancanti: pip install --upgrade -r requirements.txt"
    try:
        listener = UserNotificationListener.current
        access = listener.get_access_status()
        if access == 0:     # mai chiesto: Windows puo' mostrare una richiesta sul PC
            access = await asyncio.wait_for(listener.request_access_async(), 15)
        if access != 1:
            return [], "Accesso negato: Impostazioni > Privacy e sicurezza > Notifiche"
        found = await asyncio.wait_for(listener.get_notifications_async(NotificationKinds.TOAST), 5)
        items = [i for i in map(_win_item, found) if i]
    except Exception as e:
        return [], f"Notifiche non leggibili: {type(e).__name__} {e}".strip()
    return sorted(items, key=lambda i: i["time"], reverse=True)[:50], None


async def _win_status():
    if _win["answer"] is None or time.monotonic() - _win["at"] > 2:    # piu' app aperte, una sola lettura
        items, reason = await _win_read()
        _win.update(at=time.monotonic(), answer={
            "available": reason is None, "reason": reason,
            "updated_s_ago": 0 if reason is None else None, "items": items})
    return _win["answer"]


async def _win_dismiss(ids):
    try:
        from winrt.windows.ui.notifications.management import UserNotificationListener
        for i in ids:
            UserNotificationListener.current.remove_notification(int(i))
    except Exception as e:
        raise HttpError(409, f"Notifica non eliminata: {type(e).__name__} {e}".strip())
    finally:
        _win["answer"] = None


# ------------------------------------------------------------------ richieste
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
    return {"available": ok, "reason": None if ok else (_state["reason"] or "Monitor non attivo"),
            "updated_s_ago": None if last is None else round(time.time() - last), "items": items}


def setup(ctx):
    ctx.page([ui.notifications()])
    ctx.get("/list", status)
    if SYSTEM == "linux":
        if shutil.which("busctl"):
            ctx.background(_monitor)
        else:
            _state["reason"] = "busctl non trovato (serve systemd)"
