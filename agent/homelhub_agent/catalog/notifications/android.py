"""Riceve le notifiche dall'app HomeLhub del telefono e le tiene solo in memoria."""
import time

from homelhub_agent import ui
from homelhub_agent.core import HttpError

_state = {"items": [], "at": None}


def receive(req):
    body = req.json()
    items = body.get("items") if isinstance(body, dict) else None
    if not isinstance(items, list):
        raise HttpError(400, "JSON non valido")
    _state.update(items=items[:50], at=time.time())
    return {"ok": True}


def status():
    at = _state["at"]
    age = None if at is None else round(time.time() - at)
    ok = age is not None and age < 90      # l'app rimanda l'elenco ogni 30 s
    return {
        "available": ok,
        "reason": None if ok else "L'app HomeLhub non sta inviando: controlla permesso e batteria.",
        "updated_s_ago": age,
        "items": _state["items"] if ok else [],
    }


def setup(ctx):
    ctx.page([ui.notifications()])
    ctx.get("/list", lambda req: status())
    ctx.post("/list", receive)
