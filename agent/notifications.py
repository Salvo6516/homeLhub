"""
Fase 7 (PC) - notifiche in arrivo sul desktop.

Endpoint (stesso token degli altri):  GET /notifications
Stesso formato dell'agent Android: {available, reason, updated_s_ago, items:[{app,title,text,time}]}

Linux:   si ascoltano le chiamate Notify sul bus D-Bus della sessione utente (busctl monitor):
         funziona con qualsiasi ambiente grafico, ma vede solo le notifiche arrivate DOPO l'avvio dell'agent.
Windows: non ancora supportato.
Le notifiche restano solo in memoria (ultime 50).
"""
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


@router.get("")
def status():
    if SYSTEM != "Linux":
        return {"available": False, "reason": "Notifiche non ancora supportate su questo sistema.",
                "updated_s_ago": None, "items": []}
    ok = _state["running"]
    with _lock:
        items = list(_items)
    last = _state["last"]
    return {"available": ok, "reason": None if ok else (_state["reason"] or "Monitor non attivo"),
            "updated_s_ago": None if last is None else round(time.time() - last), "items": items}
