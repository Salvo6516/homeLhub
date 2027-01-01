"""Ready-made commands and commands of one's own. Only which one to start arrives from the network: the text is written on the device."""
import collections
import json
import os
import secrets
import signal
import subprocess
import threading
import time

from homelhub_agent import ui
from homelhub_agent.i18n import t
from homelhub_agent.system import SYSTEM

FILE = None
LINES, WIDTH = 40, 300
POWER = {       # action: (label, question, logind method that tells whether it can be done)
    "off": ("Shut down", "Shut down the device? You will not be able to turn it back on from here, unless another "
                      "one can wake it.", "CanPowerOff"),
    "reboot": ("Restart", "Restart the device? It will not answer for a few minutes.", "CanReboot"),
    "suspend": ("Suspend", "Suspend the device? It will not answer until someone wakes it.", "CanSuspend"),
    "lock": ("Lock screen", None, None),
}
runs = {}           # id of the command -> Run
_last = None        # the last one started: its result is shown
_lock = threading.Lock()
_can = (-1e9, {})


def quiet(*args, timeout=5):
    try:
        return subprocess.run(args, capture_output=True, text=True, timeout=timeout, stdin=subprocess.DEVNULL, errors="replace")
    except (OSError, subprocess.TimeoutExpired):
        return None


# ---------------------------------------------------------------- shutting down and restarting
def display():
    """The graphical session of the user, if there is one."""
    r = quiet("loginctl", "show-user", str(os.getuid()), "-p", "Display", "--value")
    return r.stdout.strip() if r and r.returncode == 0 else ""


def possible():
    """{action: "yes" | "ask" | "no"}. ask: the system would want the password of an administrator."""
    global _can
    if SYSTEM == "windows":
        return dict.fromkeys(POWER, "yes")
    if time.monotonic() - _can[0] < 30:
        return _can[1]
    found = {"lock": "yes" if display() else "no"}
    for action, (_, _, method) in POWER.items():
        if method:
            r = quiet("busctl", "call", "org.freedesktop.login1", "/org/freedesktop/login1", "org.freedesktop.login1.Manager", method)
            said = r.stdout.split('"')[1] if r and r.stdout.count('"') == 2 else ""
            found[action] = {"yes": "yes", "challenge": "ask"}.get(said, "no")
    _can = (time.monotonic(), found)
    return found


def suspend():
    """After answering the app, which would otherwise be left waiting."""
    time.sleep(1)
    if SYSTEM == "windows":
        import ctypes
        ctypes.windll.powrprof.SetSuspendState(0, 0, 0)
        return
    r = quiet("systemctl", "suspend", "--no-ask-password", timeout=60)
    if r and r.returncode:
        print(f"Suspending failed: {r.stderr.strip()}")


def power(action, fields):
    if not isinstance(action, str) or possible().get(action) != "yes":
        raise ui.Problem(t("This device does not allow it"))
    if action == "suspend":
        threading.Thread(target=suspend, daemon=True).start()
        return t("Suspending it")
    if SYSTEM == "windows":
        if action == "lock":
            import ctypes
            if not ctypes.windll.user32.LockWorkStation():
                raise ui.Problem(t("Failed: the agent is not in the session of whoever uses the PC"))
            return t("Screen locked")
        r = quiet("shutdown", "/s" if action == "off" else "/r", "/t", "5")
    elif action == "lock":
        r = quiet("loginctl", "lock-session", display())
    else:
        r = quiet("systemctl", "poweroff" if action == "off" else "reboot", "--no-ask-password", timeout=20)
    if not r or r.returncode:
        raise ui.Problem(t("Failed. {why}", why=(r.stderr or r.stdout).strip()[:300] if r else t("The system does not answer")))
    return {"off": t("Shutting down"), "reboot": t("Restarting"), "lock": t("Screen locked")}[action]


# ---------------------------------------------------------------- commands of one's own
def load():
    try:
        return [{"id": str(c["id"]), "name": str(c["name"]), "run": str(c["run"]), "ask": c.get("ask") is not False}
                for c in json.loads(FILE.read_text(encoding="utf-8"))]
    except (OSError, ValueError, TypeError, KeyError, AttributeError):
        return []


def save(commands):
    tmp = FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(commands, ensure_ascii=False, indent=1), encoding="utf-8")
    os.chmod(tmp, 0o600)        # a command may contain a password
    os.replace(tmp, FILE)


def known(id):
    found = next((c for c in load() if c["id"] == id), None)
    if not found:
        raise ui.Problem(t("This command is no longer there"))
    return found


class Run:
    def __init__(self, command):
        self.name, self.out, self.code, self.stopped = command["name"], collections.deque(maxlen=LINES), None, False
        # The app starts the agent with its own Python: the commands must find the one of the system.
        env = {k: v for k, v in os.environ.items() if k not in ("PYTHONPATH", "PYTHONHOME", "PYTHONUTF8")}
        extra = {"creationflags": subprocess.CREATE_NO_WINDOW} if SYSTEM == "windows" else {"start_new_session": True}
        self.proc = subprocess.Popen(command["run"], shell=True, cwd=os.path.expanduser("~"), env=env, stdin=subprocess.DEVNULL,
                                     stdout=subprocess.PIPE, stderr=subprocess.STDOUT, **extra)
        self.end = None
        threading.Thread(target=self._read, daemon=True).start()
        threading.Thread(target=self._wait, daemon=True).start()

    def _read(self):
        # In chunks and not in lines: an endless line must not fill the memory.
        with self.proc.stdout as pipe:
            for raw in iter(lambda: pipe.readline(4096), b""):
                self.out.append(raw.decode("oem" if SYSTEM == "windows" else "utf-8", "replace").rstrip()[:WIDTH])

    def _wait(self):
        code = self.proc.wait()
        time.sleep(.1)          # the last lines
        self.code, self.end = code, time.strftime("%H:%M")

    @property
    def active(self):
        return self.end is None

    def stop(self):
        self.stopped = True
        if SYSTEM == "windows":
            quiet("taskkill", "/T", "/F", "/PID", str(self.proc.pid))
            return
        for how in (signal.SIGTERM, signal.SIGKILL):
            try:
                os.killpg(self.proc.pid, how)
                self.proc.wait(3)
                return
            except subprocess.TimeoutExpired:
                continue
            except OSError:
                return

    def words(self):
        if self.active:
            return t("Running…"), None
        if self.stopped:
            return t("Stopped at {end}", end=self.end), None
        return (t("Finished at {end}", end=self.end), None) if self.code == 0 else (t("Failed at {end}, code {code}", end=self.end, code=self.code), "bad")


def start(id, fields):
    global _last
    command = known(id)
    with _lock:             # two taps, or two apps together
        if id in runs and runs[id].active:
            raise ui.Problem(t("{name} is already running", name=command['name']))
        try:
            runs[id] = run = Run(command)
        except OSError as e:
            raise ui.Problem(t("It does not start: {why}", why=e.strerror or e))
        _last = id
    for _ in range(15):     # the short ones answer right away with the result
        if not run.active:
            break
        time.sleep(.1)
    return f"{command['name']}: {run.words()[0].lower()}"


def stop(id, fields):
    command = known(id)
    if id in runs and runs[id].active:
        runs[id].stop()
        return t("{name} stopped", name=command["name"])


def page():
    can, mine, rows = possible(), load(), []
    blocks = [ui.button(t(label), "power", action, confirm=question and t(question))
              for action, (label, question, _) in POWER.items() if can.get(action) == "yes"]
    if "ask" in can.values():
        blocks.append(ui.text(t("To shut down and restart from here the system asks for an extra permission: the "
                                "installation guide of the agent explains it.")))
    for c in mine:
        run = runs.get(c["id"])
        detail, level = run.words() if run else (None, None)
        rows.append(ui.item(c["name"], detail, level, [
            ui.button(t("Stop"), "stop", c["id"]) if run and run.active else
            ui.button(t("Start"), "start", c["id"], confirm=t("Start {name}?", name=c['name']) if c["ask"] else None)]))
    blocks += [ui.title(t("Your commands")),
               ui.items(rows, empty=t("None yet. They are added only from the device: This device > Modules > "
                                      "Commands > Set up."))]
    if _last in {c["id"] for c in mine}:
        out = "\n".join(runs[_last].out).strip()
        blocks += [ui.title(runs[_last].name), ui.text(out or (t("Nothing yet.") if runs[_last].active else t("It wrote nothing.")), mono=bool(out))]
    return blocks


# ---------------------------------------------------------------- only from the device
def settings():
    return [
        ui.text(t("Whoever has the code of this device can start them, but not read their text or change them. "
                  "They run with your permissions, from your personal folder, and cannot ask you questions.")),
        ui.items([ui.item(c["name"], c["run"], buttons=[
            ui.button(t("Do not ask to confirm") if c["ask"] else t("Ask to confirm"), "ask", c["id"]),
            ui.button(t("Remove"), "remove", c["id"], confirm=t("Remove {name}?", name=c['name']))]) for c in load()], empty=t("No commands yet.")),
        ui.title(t("Add a command")),
        ui.field("name", t("Name"), hint="Backup"),
        ui.field("run", t("Command"), hint=t("For example the path of a script")),
        ui.button(t("Add"), "add"),
    ]


def add(value, fields):
    name, run = fields.get("name", "").strip()[:60], fields.get("run", "").strip()
    if not name or not run:
        raise ui.Problem(t("Type the name and the command"))
    save([*load(), {"id": secrets.token_hex(6), "name": name, "run": run, "ask": True}])
    return t("{name} added", name=name)


def ask(id, fields):
    known(id)
    save([{**c, "ask": not c["ask"]} if c["id"] == id else c for c in load()])


def remove(id, fields):
    known(id)
    save([c for c in load() if c["id"] != id])


def setup(ctx):
    global FILE
    FILE = ctx.data / "commands.json"
    ctx.page(page, refresh=3)
    ctx.action("power", power)
    ctx.action("start", start)
    ctx.action("stop", stop)
    ctx.settings(settings, add=add, ask=ask, remove=remove)
