"""systemd services chosen by the user. Starting and stopping the system ones needs permissions: see the guide in the README."""
import json
import os
import re
import subprocess

from homelhub_agent import ui
from homelhub_agent.i18n import t
from homelhub_agent.system import session_env

NAME = re.compile(r"[A-Za-z0-9:_.@\\-]{1,200}")
STATES = {"active": "running", "inactive": "stopped", "failed": "failed", "activating": "starting",
          "deactivating": "stopping", "missing": "does not exist"}
DO = {"start": "{name} started", "stop": "{name} stopped", "restart": "{name} restarted"}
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
    """scope: "user" or "system"."""
    try:
        return subprocess.run(["systemctl", f"--{scope}", "--no-ask-password", *args], capture_output=True, text=True,
                              timeout=timeout, env=session_env(), stdin=subprocess.DEVNULL)
    except FileNotFoundError:
        raise ui.Problem(t("There is no systemd on this system"))
    except subprocess.TimeoutExpired:
        raise ui.Problem(t("systemd does not answer: check again in a while"))


def describe(scope, names):
    """{name: (state, description)}, with a single call."""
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
            ui.button(t("Restart"), "restart", key, confirm=t("Restart {name}?", name=name)),
            ui.button(t("Stop"), "stop", key, confirm=t("Stop {name}?", name=name))] if on else [ui.button(t("Start"), "start", key)]
        word = t(STATES.get(state, "does not exist"))
        rows.append(ui.item(name.removesuffix(".service"), f"{word} · {about}" if about else word,
                            level="bad" if state == "failed" else "warn" if state == "missing" else None,
                            buttons=[*buttons, ui.button(t("Remove"), "forget", key, confirm=t(
                                "Stop showing {name}? The service stays as it is.", name=name))]))
    return [
        ui.items(rows, empty=t("None yet: type below which one you want to follow.")),
        ui.title(t("Add")),
        ui.field("name", t("Name of the service"), hint="nginx"),
        ui.button(t("Add"), "add", "system"),
        ui.button(t("Add from my user"), "add", "user"),
    ]


def add(scope, fields):
    name = fields.get("name", "").strip()
    if scope not in ("system", "user") or not NAME.fullmatch(name) or name.startswith("-"):
        raise ui.Problem(t("Type the name of a service, for example nginx"))
    if "." not in name.rpartition("@")[2]:
        name += ".service"
    if describe(scope, [name]).get(name, ("missing",))[0] == "missing":
        raise ui.Problem(t("{name} is not among the services of your user" if scope == "user"
                           else "{name} is not among the system services", name=name))
    units = load()
    if (scope, name) not in units:
        save([*units, (scope, name)])


def known(value):
    """Only the services of the list: never just any name that came from the network."""
    unit = tuple(value) if isinstance(value, list) else None
    if unit not in load():
        raise ui.Problem(t("This service is no longer in the list"))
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
            raise ui.Problem(t("Permission to control the system services is needed: how to give it is explained "
                               "in the HomeLhub guide, in Controlling system services") if denied
                             else why[0] if why else t("Failed"))
        return t(DO[verb], name=name.removesuffix(".service"))
    return run


def setup(ctx):
    global FILE
    FILE = ctx.data / "services.json"
    ctx.page(page, refresh=4)
    ctx.action("add", add)
    ctx.action("forget", forget)
    for verb in DO:
        ctx.action(verb, command(verb))
