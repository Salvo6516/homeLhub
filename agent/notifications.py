"""
Fase 7 (PC) - notifiche in arrivo sul desktop.

Endpoint (stesso token degli altri):  GET /notifications
Stesso formato dell'agent Android: {available, reason, updated_s_ago, items:[{app,title,text,time}]}

Linux:   si ascoltano le chiamate Notify sul bus D-Bus della sessione utente (busctl monitor):
         funziona con qualsiasi ambiente grafico, ma vede solo le notifiche arrivate DOPO l'avvio dell'agent.
Windows: si legge il centro notifiche (UserNotificationListener) quando arriva una richiesta: una notifica
         chiusa sul PC sparisce anche da qui. Gli avvisi in tempo reale richiederebbero un'app pacchettizzata.
Le notifiche restano solo in memoria (ultime 50).
"""
import asyncio
import json
import platform
import shutil
import subprocess
import threading
import time
from collections import deque

from fastapi import APIRouter, Depends

from fileshare import require_token
from media import _env

router = APIRouter(prefix="/notifications", dependencies=[Depends(require_token)])
SYSTEM = platform.system()
MATCH = "type='method_call',interface='org.freedesktop.Notifications',member='Notify'"

_items = deque(maxlen=50)
_lock = threading.Lock()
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


def _monitor():
    while True:
        try:
            p = subprocess.Popen(
                ["busctl", "--user", "monitor", "--json=short", "--match", MATCH],
                stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, env=_env())
        except OSError as e:
            _state.update(running=False, reason=f"busctl non avviabile: {e}")
            time.sleep(30)
            continue
        _state.update(running=True, reason=None)
        for line in p.stdout:
            n = parse_line(line)
            if not n:
                continue
            with _lock:
                if _items and all(_items[0][k] == n[k] for k in ("app", "title", "text")) and n["time"] - _items[0]["time"] < 2000:
                    continue
                _items.appendleft(n)
                _state["last"] = time.time()
        _state.update(running=False, reason="Monitor D-Bus terminato, riprovo")
        time.sleep(5)


if SYSTEM == "Linux":
    if shutil.which("busctl"):
        threading.Thread(target=_monitor, daemon=True, name="notif-monitor").start()
    else:
        _state["reason"] = "busctl non trovato (serve systemd)"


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
    return {"app": app or "?", "title": texts[0][:200], "text": "\n".join(texts[1:])[:500], "time": when}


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


# ------------------------------------------------------------------ endpoint
@router.get("")
async def status():
    if SYSTEM == "Windows":
        return await _win_status()
    if SYSTEM != "Linux":
        return {"available": False, "reason": "Notifiche non ancora supportate su questo sistema.",
                "updated_s_ago": None, "items": []}
    ok = _state["running"]
    with _lock:
        items = list(_items)
    last = _state["last"]
    return {"available": ok, "reason": None if ok else (_state["reason"] or "Monitor non attivo"),
            "updated_s_ago": None if last is None else round(time.time() - last), "items": items}
