"""Media su Android: i lettori li vede il servizio dell'app con l'accesso alle notifiche (MediaBridge.kt).

Manda lo stato del lettore (POST /m/media/session) e resta in attesa dei comandi con una
richiesta lunga (GET /m/media/commands). Tutto sta solo in memoria e usa lo stesso token.
"""
import base64
import hashlib
import threading
import time

from homelhub_agent import androidos, ui
from homelhub_agent.core import Data, HttpError

FRESH = 90          # s: l'app rimanda lo stato almeno ogni 30
MAX_WAIT = 25       # s: durata massima di una richiesta in attesa di comandi
ACK_TIMEOUT = 4     # s: tempo dato all'app per eseguire un comando
APP_ACTIONS = {"play", "pause", "toggle", "next", "previous", "volume", "mute", "seek"}

_cond = threading.Condition()
_session = {"data": None, "at": 0.0}
_queue = []         # comandi non ancora consegnati all'app
_acks = {}          # id -> esito (None finche' l'app non risponde)
_polls = {"waiting": 0, "last": 0.0}
_next_id = [1]


def _text(v):
    return v[:300] if isinstance(v, str) and v else None


def _num(v):
    return v if isinstance(v, (int, float)) and not isinstance(v, bool) else None


def receive(req):
    """Stato del lettore dall'app, con l'eventuale esito dell'ultimo comando."""
    d = req.json()
    try:
        can = d.get("can") or {}
        data = {
            "available": d.get("available") is True,
            "player": _text(d.get("player")),
            "state": d["state"] if d.get("state") in ("playing", "paused", "stopped") else "none",
            "kind": d["kind"] if d.get("kind") in ("music", "video") else None,
            "title": _text(d.get("title")), "artist": _text(d.get("artist")), "album": _text(d.get("album")),
            "position_s": _num(d.get("position_s")), "length_s": _num(d.get("length_s")),
            "speed": _num(d.get("speed")) or 1,
            "can": {k: can.get(k) is True for k in ("play_pause", "next", "previous", "volume", "mute", "seek")},
            "volume_percent": _num(d.get("volume_percent")), "muted": d.get("muted") is True,
        }
        ack = d.get("ack")
        art = base64.b64decode(d.get("art") or "")
        data["art"] = hashlib.sha256(art).hexdigest()[:16] if art.startswith(b"\xff\xd8") else None
    except Exception:
        raise HttpError(400, "JSON non valido")
    with _cond:
        _session.update(data=data, art=art, at=time.monotonic())
        if isinstance(ack, int) and ack in _acks:
            _acks[ack] = d.get("ok") is True
        _cond.notify_all()
    return {"ok": True}


def commands(wait):
    """Consegna i comandi all'app; se non ce ne sono aspetta, invece di farla richiedere di continuo."""
    try:
        wait = max(0.0, min(MAX_WAIT, float(wait)))
    except (TypeError, ValueError):
        wait = MAX_WAIT
    with _cond:
        _polls["waiting"] += 1
        try:
            _cond.wait_for(lambda: _queue, timeout=wait)
            out = list(_queue)
            _queue.clear()
        finally:
            _polls["waiting"] -= 1
            _polls["last"] = time.monotonic()
    return {"commands": out}


def _connected():
    return _polls["waiting"] > 0 or time.monotonic() - _polls["last"] < 3


def art(key=None):
    with _cond:
        data = _session["data"]
        if not data or not data.get("art") or time.monotonic() - _session["at"] > FRESH:
            raise HttpError(404, "Nessuna copertina")
        if key and key != data["art"]:      # brano cambiato: l'app riprova con la chiave nuova
            raise HttpError(404, "Copertina non piu' disponibile")
        return _session["art"]


def status():
    """Stato secondo l'app, oppure None se l'app non sta comunicando."""
    with _cond:
        data, age = _session["data"], time.monotonic() - _session["at"]
        if data is None or age > FRESH:
            return None
        connected = _connected()
    s = dict(data, can=dict(data["can"]))
    speed = s.pop("speed")
    if s["state"] == "playing" and s["position_s"] is not None:   # l'app avvisa solo quando qualcosa cambia
        s["position_s"] = s["position_s"] + age * speed
        if s["length_s"]:
            s["position_s"] = min(s["position_s"], s["length_s"])
    if not connected:
        s["can"] = dict.fromkeys(s["can"], False)
    s["reason"] = None if s["available"] else "Nessun lettore multimediale attivo"
    return s


def command(action, value):
    """True se eseguito dall'app, None se non e' collegata: resta il volume."""
    if action not in APP_ACTIONS:
        raise HttpError(400, "Azione sconosciuta")
    if action == "volume":
        try:
            value = max(0, min(100, int(value)))
        except (TypeError, ValueError):
            raise HttpError(400, "Serve value tra 0 e 100")
    if action == "seek":
        try:
            value = max(0, int(value))
        except (TypeError, ValueError):
            raise HttpError(400, "Serve value in secondi")
    with _cond:
        if not _connected():
            return None
        cid = _next_id[0]
        _next_id[0] += 1
        cmd = {"id": cid, "action": action, "value": value if action in ("volume", "seek") else None}
        _acks[cid] = None
        _queue.append(cmd)
        _cond.notify_all()
        _cond.wait_for(lambda: _acks[cid] is not None, timeout=ACK_TIMEOUT)
        ok = _acks.pop(cid)
        if cmd in _queue:       # mai consegnato: non deve partire piu' tardi, a sorpresa
            _queue.remove(cmd)
    if ok is None:
        raise HttpError(504, "L'app HomeLhub del telefono non ha risposto")
    if not ok:
        raise HttpError(409, "Il lettore ha rifiutato il comando")
    return True


# ------------------------------------------------- senza l'accesso alle notifiche: solo il volume
def media_status():
    from_app = status()
    if from_app:
        return from_app
    pct = androidos.volume()
    return {
        "available": False,
        "reason": "Per vedere e controllare il lettore dai a HomeLhub l'accesso alle notifiche, su questo telefono: ora si regola solo il volume.",
        "player": None, "state": "none", "kind": None,
        "title": None, "artist": None, "album": None, "position_s": None, "length_s": None,
        "can": {"play_pause": False, "next": False, "previous": False, "volume": True, "mute": False},
        "volume_percent": pct, "muted": None,
    }


def media_command(action, value):
    if command(action, value):
        return {"ok": True}
    if action != "volume":
        raise HttpError(501, "Senza l'accesso alle notifiche, su questo telefono, si regola solo il volume")
    try:
        pct = max(0, min(100, int(value)))
    except (TypeError, ValueError):
        raise HttpError(400, "Serve value tra 0 e 100")
    androidos.set_volume(pct)
    return {"ok": True}


def setup(ctx):
    ctx.page([ui.media()])
    ctx.get("/status", lambda req: media_status())
    ctx.get("/art", lambda req: Data(art(req.get("key")), "image/jpeg"))
    ctx.post("/command", lambda req: media_command(req.get("action"), req.get("value", None)))
    ctx.post("/session", receive)
    ctx.get("/commands", lambda req: commands(req.get("wait", None)))
