"""Comandi pronti e comandi propri. Dalla rete arriva solo quale avviare: il testo si scrive dal dispositivo."""
import collections
import json
import os
import secrets
import signal
import subprocess
import threading
import time

from homelhub_agent import ui
from homelhub_agent.system import SYSTEM

FILE = None
LINES, WIDTH = 40, 300
POWER = {       # azione: (etichetta, domanda, metodo di logind che dice se si puo')
    "off": ("Spegni", "Spegnere il dispositivo? Da qui non potrai riaccenderlo, a meno che un altro non sappia svegliarlo.", "CanPowerOff"),
    "reboot": ("Riavvia", "Riavviare il dispositivo? Per qualche minuto non risponderà.", "CanReboot"),
    "suspend": ("Sospendi", "Sospendere il dispositivo? Non risponderà finché qualcuno non lo risveglia.", "CanSuspend"),
    "lock": ("Blocca schermo", None, None),
}
runs = {}           # id del comando -> Run
_last = None        # l'ultimo avviato: se ne mostra il risultato
_lock = threading.Lock()
_can = (-1e9, {})


def quiet(*args, timeout=5):
    try:
        return subprocess.run(args, capture_output=True, text=True, timeout=timeout, stdin=subprocess.DEVNULL, errors="replace")
    except (OSError, subprocess.TimeoutExpired):
        return None


# ---------------------------------------------------------------- spegnere e riavviare
def display():
    """La sessione grafica dell'utente, se c'e'."""
    r = quiet("loginctl", "show-user", str(os.getuid()), "-p", "Display", "--value")
    return r.stdout.strip() if r and r.returncode == 0 else ""


def possible():
    """{azione: "yes" | "ask" | "no"}. ask: il sistema vorrebbe la password di un amministratore."""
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
    """Dopo aver risposto all'app, che altrimenti resterebbe in attesa."""
    time.sleep(1)
    if SYSTEM == "windows":
        import ctypes
        ctypes.windll.powrprof.SetSuspendState(0, 0, 0)
        return
    r = quiet("systemctl", "suspend", "--no-ask-password", timeout=60)
    if r and r.returncode:
        print(f"Sospensione non riuscita: {r.stderr.strip()}")


def power(action, fields):
    if not isinstance(action, str) or possible().get(action) != "yes":
        raise ui.Problem("Questo dispositivo non lo permette")
    if action == "suspend":
        threading.Thread(target=suspend, daemon=True).start()
        return "Lo sospendo"
    if SYSTEM == "windows":
        if action == "lock":
            import ctypes
            if not ctypes.windll.user32.LockWorkStation():
                raise ui.Problem("Non riuscito: l'agent non è nella sessione di chi usa il PC")
            return "Schermo bloccato"
        r = quiet("shutdown", "/s" if action == "off" else "/r", "/t", "5")
    elif action == "lock":
        r = quiet("loginctl", "lock-session", display())
    else:
        r = quiet("systemctl", "poweroff" if action == "off" else "reboot", "--no-ask-password", timeout=20)
    if not r or r.returncode:
        raise ui.Problem(f"Non riuscito. {(r.stderr or r.stdout).strip()[:300] if r else 'Il sistema non risponde'}")
    return {"off": "Si sta spegnendo", "reboot": "Si sta riavviando", "lock": "Schermo bloccato"}[action]


# ---------------------------------------------------------------- comandi propri
def load():
    try:
        return [{"id": str(c["id"]), "name": str(c["name"]), "run": str(c["run"]), "ask": c.get("ask") is not False}
                for c in json.loads(FILE.read_text(encoding="utf-8"))]
    except (OSError, ValueError, TypeError, KeyError, AttributeError):
        return []


def save(commands):
    tmp = FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(commands, ensure_ascii=False, indent=1), encoding="utf-8")
    os.chmod(tmp, 0o600)        # un comando puo' contenere una password
    os.replace(tmp, FILE)


def known(id):
    found = next((c for c in load() if c["id"] == id), None)
    if not found:
        raise ui.Problem("Questo comando non c'è più")
    return found


class Run:
    def __init__(self, command):
        self.name, self.out, self.code, self.stopped = command["name"], collections.deque(maxlen=LINES), None, False
        # L'app avvia l'agent con il suo Python: i comandi devono trovare quello del sistema.
        env = {k: v for k, v in os.environ.items() if k not in ("PYTHONPATH", "PYTHONHOME", "PYTHONUTF8")}
        extra = {"creationflags": subprocess.CREATE_NO_WINDOW} if SYSTEM == "windows" else {"start_new_session": True}
        self.proc = subprocess.Popen(command["run"], shell=True, cwd=os.path.expanduser("~"), env=env, stdin=subprocess.DEVNULL,
                                     stdout=subprocess.PIPE, stderr=subprocess.STDOUT, **extra)
        self.end = None
        threading.Thread(target=self._read, daemon=True).start()
        threading.Thread(target=self._wait, daemon=True).start()

    def _read(self):
        # A pezzi e non a righe: una riga infinita non deve riempire la memoria.
        with self.proc.stdout as pipe:
            for raw in iter(lambda: pipe.readline(4096), b""):
                self.out.append(raw.decode("oem" if SYSTEM == "windows" else "utf-8", "replace").rstrip()[:WIDTH])

    def _wait(self):
        code = self.proc.wait()
        time.sleep(.1)          # le ultime righe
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
            return "In corso…", None
        if self.stopped:
            return f"Fermato alle {self.end}", None
        return (f"Finito alle {self.end}", None) if self.code == 0 else (f"Non riuscito alle {self.end}, codice {self.code}", "bad")


def start(id, fields):
    global _last
    command = known(id)
    with _lock:             # due tocchi, o due app insieme
        if id in runs and runs[id].active:
            raise ui.Problem(f"{command['name']} è già in corso")
        try:
            runs[id] = run = Run(command)
        except OSError as e:
            raise ui.Problem(f"Non parte: {e.strerror or e}")
        _last = id
    for _ in range(15):     # quelli brevi rispondono subito con il risultato
        if not run.active:
            break
        time.sleep(.1)
    return f"{command['name']}: {run.words()[0].lower()}"


def stop(id, fields):
    command = known(id)
    if id in runs and runs[id].active:
        runs[id].stop()
        return f"{command['name']} fermato"


def page():
    can, mine, rows = possible(), load(), []
    blocks = [ui.button(label, "power", action, confirm=question)
              for action, (label, question, _) in POWER.items() if can.get(action) == "yes"]
    if "ask" in can.values():
        blocks.append(ui.text("Per spegnere e riavviare da qui il sistema chiede un permesso in più: lo spiega la guida "
                              "all'installazione dell'agent."))
    for c in mine:
        run = runs.get(c["id"])
        detail, level = run.words() if run else (None, None)
        rows.append(ui.item(c["name"], detail, level, [
            ui.button("Ferma", "stop", c["id"]) if run and run.active else
            ui.button("Avvia", "start", c["id"], confirm=f"Avviare {c['name']}?" if c["ask"] else None)]))
    blocks += [ui.title("I tuoi comandi"),
               ui.items(rows, empty="Ancora nessuno. Si aggiungono solo dal dispositivo: Questo dispositivo > Moduli > Comandi > Imposta.")]
    if _last in {c["id"] for c in mine}:
        out = "\n".join(runs[_last].out).strip()
        blocks += [ui.title(runs[_last].name), ui.text(out or ("Ancora niente." if runs[_last].active else "Non ha scritto niente."), mono=bool(out))]
    return blocks


# ---------------------------------------------------------------- solo dal dispositivo
def settings():
    return [
        ui.text("Chi ha il codice di questo dispositivo può avviarli, ma non leggerne il testo né cambiarlo. Girano con i tuoi "
                "permessi, dalla tua cartella personale, e non possono farti domande."),
        ui.items([ui.item(c["name"], c["run"], buttons=[
            ui.button("Non chiedere conferma" if c["ask"] else "Chiedi conferma", "ask", c["id"]),
            ui.button("Togli", "remove", c["id"], confirm=f"Togliere {c['name']}?")]) for c in load()], empty="Ancora nessun comando."),
        ui.title("Aggiungi un comando"),
        ui.field("name", "Nome", hint="Backup"),
        ui.field("run", "Comando", hint="Per esempio il percorso di uno script"),
        ui.button("Aggiungi", "add"),
    ]


def add(value, fields):
    name, run = fields.get("name", "").strip()[:60], fields.get("run", "").strip()
    if not name or not run:
        raise ui.Problem("Scrivi il nome e il comando")
    save([*load(), {"id": secrets.token_hex(6), "name": name, "run": run, "ask": True}])
    return f"{name} aggiunto"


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
