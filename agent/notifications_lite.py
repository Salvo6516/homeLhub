"""Fase 7 (Android): riceve le notifiche dall'app HomeLhub e le tiene solo in memoria."""
import json
import time

import fileshare_lite as fs

MAX_BODY = 512 * 1024
_state = {"items": [], "at": None}


def receive(h):
    try:
        n = int(h.headers.get("Content-Length", ""))
    except ValueError:
        raise fs.HttpError(411, "Serve Content-Length")
    if not 0 < n <= MAX_BODY:
        raise fs.HttpError(413, "Corpo vuoto o troppo grande")
    try:
        items = json.loads(h.rfile.read(n))["items"]
        assert isinstance(items, list)
    except Exception:
        raise fs.HttpError(400, "JSON non valido")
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
