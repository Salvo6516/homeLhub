"""Servizi systemd scelti dall'utente. Avviare e fermare quelli di sistema richiede i permessi: vedi la guida nel README."""
import json
import os
import re
import subprocess

from homelhub_agent import ui
from homelhub_agent.system import session_env

NAME = re.compile(r"[A-Za-z0-9:_.@\\-]{1,200}")
STATES = {"active": "attivo", "inactive": "fermo", "failed": "fallito", "activating": "si avvia", "deactivating": "si ferma"}
DO = {"start": "avviato", "stop": "fermato", "restart": "riavviato"}
FILE = None


def load():
    try:
        return [tuple(x) for x in json.loads(FILE.read_text(encoding="utf-8"))]
    except (OSError, ValueError):
        return []


def save(units):
    tmp = FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(units), encoding="utf-8")
    os.replace(tmp, FILE)


def ctl(scope, *args, timeout=4):
    """scope: "user" o "system"."""
    try:
        return subprocess.run(["systemctl", f"--{scope}", "--no-ask-password", *args], capture_output=True, text=True,
                              timeout=timeout, env=session_env(), stdin=subprocess.DEVNULL)
    except FileNotFoundError:
        raise ui.Problem("Su questo sistema non c'è systemd")
    except subprocess.TimeoutExpired:
        raise ui.Problem("systemd non risponde: controlla tra poco")


def describe(scope, names):
    """{nome: (stato, descrizione)}, con una sola chiamata."""
    if not names:
        return {}
    out = ctl(scope, "show", "-p", "Id,ActiveState,LoadState,Description", "--", *names).stdout
    found = {}
    for name, part in zip(names, out.strip().split("\n\n")):
        d = dict(line.split("=", 1) for line in part.splitlines() if "=" in line)
        found[name] = ("missing" if d.get("LoadState") == "not-found" else d.get("ActiveState", ""), d.get("Description", ""))
    return found


def page():
    units = load()
    info = {(s, n): v for s in ("system", "user") for n, v in describe(s, [n for x, n in units if x == s]).items()}
    rows = []
    for scope, name in units:
        state, about = info.get((scope, name), ("missing", ""))
        key = [scope, name]
        on = state in ("active", "activating")
        buttons = [] if state == "missing" else [
            ui.button("Riavvia", "restart", key, confirm=f"Riavviare {name}?"),
            ui.button("Ferma", "stop", key, confirm=f"Fermare {name}?")] if on else [ui.button("Avvia", "start", key)]
        rows.append(ui.item(name.removesuffix(".service"), f"{STATES.get(state, 'non esiste')} · {about}" if about else STATES.get(state, "non esiste"),
                            level="bad" if state == "failed" else "warn" if state == "missing" else None,
                            buttons=[*buttons, ui.button("Togli", "forget", key, confirm=f"Non mostrare più {name}? Il servizio resta com'è.")]))
    return [
        ui.items(rows, empty="Ancora nessuno: scrivi qui sotto quale vuoi seguire."),
        ui.title("Aggiungi"),
        ui.field("name", "Nome del servizio", hint="nginx"),
        ui.button("Aggiungi", "add", "system"),
        ui.button("Aggiungi dal mio utente", "add", "user"),
    ]


def add(scope, fields):
    name = fields.get("name", "").strip()
    if scope not in ("system", "user") or not NAME.fullmatch(name) or name.startswith("-"):
        raise ui.Problem("Scrivi il nome di un servizio, per esempio nginx")
    if "." not in name.rpartition("@")[2]:
        name += ".service"
    if describe(scope, [name]).get(name, ("missing",))[0] == "missing":
        raise ui.Problem(f"{name} non esiste" + (" tra i servizi del tuo utente" if scope == "user" else " tra i servizi di sistema"))
    units = load()
    if (scope, name) not in units:
        save([*units, (scope, name)])


def known(value):
    """Solo i servizi dell'elenco: mai un nome qualsiasi arrivato dalla rete."""
    unit = tuple(value) if isinstance(value, list) else None
    if unit not in load():
        raise ui.Problem("Questo servizio non è più nell'elenco")
    return unit


def forget(value, fields):
    unit = known(value)
    save([u for u in load() if u != unit])


def command(verb):
    def run(value, fields):
        scope, name = known(value)
        r = ctl(scope, "--no-block", verb, "--", name)
        if r.returncode:
            why = (r.stderr or "").strip().splitlines()
            denied = any("uthentication" in w or "ccess denied" in w for w in why)
            raise ui.Problem("Serve il permesso di comandare i servizi di sistema: come darlo è spiegato nella guida di HomeLhub, in Comandare i servizi di sistema" if denied
                             else why[0] if why else "Non riuscito")
        return f"{name.removesuffix('.service')} {DO[verb]}"
    return run


def setup(ctx):
    global FILE
    FILE = ctx.data / "services.json"
    ctx.page(page, refresh=4)
    ctx.action("add", add)
    ctx.action("forget", forget)
    for verb in DO:
        ctx.action(verb, command(verb))
