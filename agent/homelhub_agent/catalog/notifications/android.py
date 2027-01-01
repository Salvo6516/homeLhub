"""Receives the notifications from the HomeLhub app of the phone and keeps them only in memory."""
import time

from homelhub_agent import androidos, ui
from homelhub_agent.core import HttpError
from homelhub_agent.i18n import t

_state = {"items": [], "at": None}


def receive(req):
    body = req.json()
    items = body.get("items") if isinstance(body, dict) else None
    if not isinstance(items, list):
        raise HttpError(400, t("Invalid JSON"))
    _state.update(items=items[:50], at=time.time())
    return {"ok": True}


def status():
    at = _state["at"]
    age = None if at is None else round(time.time() - at)
    ok = age is not None and age < 90      # the app sends the list again every 30 s
    return {
        "available": ok,
        "reason": None if ok else t("The HomeLhub app is not sending: check permission and battery."),
        "updated_s_ago": age,
        "items": _state["items"] if ok else [],
    }


def dismiss(ids):
    """They are removed by the service of the app, which then sends the list again; here they disappear right away."""
    found = [i["id"] for i in _state["items"] if isinstance(i, dict) and i.get("id") in ids]
    if found:
        androidos.dismiss(found)
        _state["items"] = [i for i in _state["items"] if not isinstance(i, dict) or i.get("id") not in ids]


def setup(ctx):
    ctx.page([ui.notifications()])
    ctx.get("/list", lambda req: status())
    ctx.post("/list", receive)
