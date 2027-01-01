"""Media on Android: the players are seen by the service of the app with access to notifications (MediaBridge.kt).

It sends the state of the player (POST /m/media/session) and waits for the commands with a
long request (GET /m/media/commands). Everything stays in memory only and uses the same token.
"""
import base64
import hashlib
import threading
import time

from homelhub_agent import androidos, ui
from homelhub_agent.core import Data, HttpError
from homelhub_agent.i18n import t

FRESH = 90          # s: the app sends the state again at least every 30
MAX_WAIT = 25       # s: longest duration of a request waiting for commands
ACK_TIMEOUT = 4     # s: time given to the app to run a command
APP_ACTIONS = {"play", "pause", "toggle", "next", "previous", "volume", "mute", "seek"}

_cond = threading.Condition()
_session = {"data": None, "at": 0.0}
_queue = []         # commands not delivered to the app yet
_acks = {}          # id -> outcome (None until the app answers)
_polls = {"waiting": 0, "last": 0.0}
_next_id = [1]


def _text(v):
    return v[:300] if isinstance(v, str) and v else None


def _num(v):
    return v if isinstance(v, (int, float)) and not isinstance(v, bool) else None


def receive(req):
    """State of the player from the app, with the outcome of the last command if any."""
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
        raise HttpError(400, t("Invalid JSON"))
    with _cond:
        _session.update(data=data, art=art, at=time.monotonic())
        if isinstance(ack, int) and ack in _acks:
            _acks[ack] = d.get("ok") is True
        _cond.notify_all()
    return {"ok": True}


def commands(wait):
    """Delivers the commands to the app; if there are none it waits, instead of having it ask all the time."""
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
            raise HttpError(404, t("No cover"))
        if key and key != data["art"]:      # track changed: the app tries again with the new key
            raise HttpError(404, t("Cover no longer available"))
        return _session["art"]


def status():
    """State according to the app, or None if the app is not talking to us."""
    with _cond:
        data, age = _session["data"], time.monotonic() - _session["at"]
        if data is None or age > FRESH:
            return None
        connected = _connected()
    s = dict(data, can=dict(data["can"]))
    speed = s.pop("speed")
    if s["state"] == "playing" and s["position_s"] is not None:   # the app tells only when something changes
        s["position_s"] = s["position_s"] + age * speed
        if s["length_s"]:
            s["position_s"] = min(s["position_s"], s["length_s"])
    if not connected:
        s["can"] = dict.fromkeys(s["can"], False)
    s["reason"] = None if s["available"] else t("No active media player")
    return s


def command(action, value):
    """True if done by the app, None if it is not connected: the volume remains."""
    if action not in APP_ACTIONS:
        raise HttpError(400, t("Unknown action"))
    if action == "volume":
        try:
            value = max(0, min(100, int(value)))
        except (TypeError, ValueError):
            raise HttpError(400, t("value between 0 and 100 is needed"))
    if action == "seek":
        try:
            value = max(0, int(value))
        except (TypeError, ValueError):
            raise HttpError(400, t("value in seconds is needed"))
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
        if cmd in _queue:       # never delivered: it must not go off later, by surprise
            _queue.remove(cmd)
    if ok is None:
        raise HttpError(504, t("The HomeLhub app of the phone did not answer"))
    if not ok:
        raise HttpError(409, t("The player refused the command"))
    return True


# ------------------------------------------------- without access to notifications: only the volume
def media_status():
    from_app = status()
    if from_app:
        return from_app
    pct = androidos.volume()
    return {
        "available": False,
        "reason": t("To see and control the player give HomeLhub access to notifications, on this phone: now "
                    "only the volume can be set."),
        "player": None, "state": "none", "kind": None,
        "title": None, "artist": None, "album": None, "position_s": None, "length_s": None,
        "can": {"play_pause": False, "next": False, "previous": False, "volume": True, "mute": False},
        "volume_percent": pct, "muted": None,
    }


def media_command(action, value):
    if command(action, value):
        return {"ok": True}
    if action != "volume":
        raise HttpError(501, t("Without access to notifications, on this phone, only the volume can be set"))
    try:
        pct = max(0, min(100, int(value)))
    except (TypeError, ValueError):
        raise HttpError(400, t("value between 0 and 100 is needed"))
    androidos.set_volume(pct)
    return {"ok": True}


def setup(ctx):
    ctx.page([ui.media()])
    ctx.get("/status", lambda req: media_status())
    ctx.get("/art", lambda req: Data(art(req.get("key")), "image/jpeg"))
    ctx.post("/command", lambda req: media_command(req.get("action"), req.get("value", None)))
    ctx.post("/session", receive)
    ctx.get("/commands", lambda req: commands(req.get("wait", None)))
