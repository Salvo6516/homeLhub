"""
L'agent come servizio di questo PC: avvio, avvio automatico e passaggio dall'agent installato a mano.

Lo chiama l'app (DesktopHost in local_agent.dart):  python -m homelhub_agent service COMANDO
Ogni comando stampa lo stato in JSON; un errore esce con 1 e il motivo.

    status              com'e' adesso
    start, stop         "Condividi" acceso o spento
    auto on|off         riparte da solo dopo un riavvio?
    linger on|off       Linux: attivo anche prima che l'utente acceda
    firewall            Windows: apre il firewall all'agent (chiede l'amministratore)
    takeover            prende il posto dell'agent installato a mano, con il suo token e le sue cartelle
    halt, resume        lo ferma senza spegnere "Condividi", e lo riaccende: li usa l'installer di Windows
    uninstall           toglie ogni traccia dagli avvii automatici; la configurazione resta

Linux: un servizio systemd dell'utente (di sistema, se l'utente e' root). Windows: un processo staccato e la chiave Run dell'utente.
"""
import getpass
import json
import os
import re
import shlex
import shutil
import socket
import subprocess
import sys
import time
from pathlib import Path

from .config import Config, default_path
from .system import QUIET, SYSTEM, build, session_env

HOME = Path(__file__).resolve().parent.parent       # la cartella che contiene homelhub_agent
PYTHON = [sys.executable, "-X", "utf8", "-m", "homelhub_agent"]


class Fail(Exception):
    pass


def _run(*cmd, timeout=30, **kw):
    try:
        return subprocess.run(cmd, stdin=subprocess.DEVNULL, capture_output=True, timeout=timeout,
                              **{"text": True, "errors": "replace", **QUIET, **kw})
    except FileNotFoundError:
        raise Fail(f"Manca il programma {cmd[0]}")
    except subprocess.TimeoutExpired:
        raise Fail(f"{cmd[0]} non risponde")


def _must(r, what):
    if r.returncode:
        raise Fail(f"{what}: {(r.stderr or r.stdout or '').strip()[-300:] or r.returncode}")
    return r


def previous(folder):
    """La configurazione dell'agent installato a mano. Se manca non si crea."""
    path = Path(folder) / "agent_config.json"
    if not path.is_file():
        raise Fail(f"In {folder} manca agent_config.json")
    try:
        return Config.load(path)
    except (OSError, ValueError, SystemExit) as e:
        raise Fail(f"Non riesco a leggere la configurazione in {folder}: {e}")


class Service:
    """Cio' che non dipende dal sistema. on = l'utente lo vuole acceso, auto = anche dopo un riavvio."""
    def __init__(self, config=None):
        self.config = Path(config or default_path())
        self.folder = self.config.parent
        self._file = self.folder / "service.json"

    @property
    def command(self):
        return [*PYTHON, "--config", str(self.config), "run", "--log"]

    @property
    def wanted(self):
        try:
            data = json.loads(self._file.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            data = {}
        return {"on": False, "auto": True, "adopted": False, **data}

    def want(self, **changes):
        self.folder.mkdir(mode=0o700, parents=True, exist_ok=True)
        tmp = self._file.with_suffix(".tmp")
        tmp.write_text(json.dumps({**self.wanted, **changes}), encoding="utf-8")
        os.replace(tmp, self._file)

    def status(self):
        w = self.wanted
        old = self.old()
        # Una volta passati, quello vecchio (spento) non interessa piu'.
        if old and w["adopted"] and not old["active"]:
            old = None
        if old:
            try:
                old["port"] = previous(old["folder"]).port
            except (Fail, ValueError):
                old = None          # senza la sua configurazione non c'e' niente da riprendere
        return {"on": w["on"], "auto": w["auto"], "old": old, "build": build(), "folder": str(self.folder),
                "name": socket.gethostname(), **self.extra()}

    def start(self):
        self.want(on=True)
        self.autostart()
        self.launch()

    def stop(self):
        self.want(on=False)
        self.autostart()
        self.halt()

    def auto(self, on):
        self.want(auto=on)
        self.autostart()

    def resume(self):
        if self.wanted["on"]:
            self.launch()

    def takeover(self):
        old = self.old()
        if not old:
            raise Fail("Non trovo un agent installato a mano")
        source = Path(old["folder"])
        data = dict(previous(source))
        if old["active"]:
            self.retire(old)        # se l'utente non autorizza ci si ferma qui, e non e' cambiato nulla
        if old["listen"]:
            data["listen"] = [old["listen"]]
        # Anche da questo PC, altrimenti l'app che lo gestisce non lo vedrebbe.
        listen = data.get("listen") or ["127.0.0.1"]
        listen = [listen] if isinstance(listen, str) else list(listen)
        if not {"0.0.0.0", "127.0.0.1"} & set(listen):
            listen.append("127.0.0.1")
        data["listen"] = listen
        if data.get("tls") == "off":
            data["tls"] = "optional"    # l'app gli parla solo cifrato; chi entrava in chiaro entra ancora
        self.folder.mkdir(mode=0o700, parents=True, exist_ok=True)
        if self.config.exists():
            os.replace(self.config, self.config.with_suffix(".json.prima"))
        # Con lo stesso certificato, chi e' gia' collegato non deve confermare di nuovo l'identita'.
        pems = [source / "cert.pem", source / "key.pem"]
        if all(p.exists() for p in pems):
            for p in pems:
                shutil.copy2(p, self.folder / p.name)
            os.chmod(self.folder / "key.pem", 0o600)
        Config(self.config, data).save()
        self.want(adopted=True)
        self.start()

    def uninstall(self):
        self.halt()
        self.want(on=False)
        self.autostart()


class Linux(Service):
    unit = os.environ.get("HOMELHUB_UNIT", "homelhub-agent.service")
    OLD = Path("/etc/systemd/system/device-agent.service")

    def __init__(self, config=None):
        super().__init__(config)
        self.root = os.geteuid() == 0

    def start(self):
        if not os.path.isdir("/run/systemd/system"):
            raise Fail("Questo sistema non usa systemd. Fai partire l'agent dal tuo gestore dei servizi, con: homelhub-agent run")
        super().start()

    def _ctl(self, *args):
        return _run("systemctl", *([] if self.root else ["--user"]), *args, env=session_env())

    def _admin(self, *cmd):
        """Da amministratore. La password si chiede nel terminale, se c'e', altrimenti sullo schermo."""
        if self.root:
            return _run(*cmd)
        by_hand = f"Si puo' fare anche da terminale, e poi riprovare qui: sudo {shlex.join(cmd)}"
        if sys.stdin and sys.stdin.isatty():
            if not shutil.which("sudo"):
                raise Fail(f"Serve l'amministratore. Come root esegui: {shlex.join(cmd)}")
            print(f"Serve l'amministratore per: {shlex.join(cmd)}", flush=True)
            r = subprocess.run(["sudo", *cmd])
            if r.returncode:
                raise Fail(f"Autorizzazione non concessa. {by_hand}")
            return r
        r = _run("pkexec", *cmd, timeout=180)
        if r.returncode in (126, 127):
            raise Fail(f"Autorizzazione non concessa. {by_hand}")
        return r

    @property
    def _unit_file(self):
        if self.root:
            return Path("/etc/systemd/system") / self.unit
        base = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
        return base / "systemd/user" / self.unit

    def _unit_text(self):
        def quote(s):
            return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("%", "%%").replace("$", "$$") + '"'
        home = str(HOME).replace("%", "%%")
        return ("# Creato da HomeLhub: si gestisce dall'app (\"Questo dispositivo\") o con il comando homelhub-agent.\n"
                "[Unit]\nDescription=HomeLhub agent\n"
                f"ConditionPathIsDirectory={home}/homelhub_agent\n\n"
                f"[Service]\nWorkingDirectory={home}\nExecStart={' '.join(map(quote, self.command))}\n"
                "Restart=always\nRestartSec=5\n\n[Install]\n"
                f"WantedBy={'multi-user' if self.root else 'default'}.target\n")

    def owner(self):
        """La cartella dell'agent che questo servizio avvia, se c'e' ancora: puo' essere quello dell'app."""
        try:
            m = re.search(r"^WorkingDirectory=(.+)$", self._unit_file.read_text(encoding="utf-8"), re.M)
        except OSError:
            return None
        folder = m and Path(m[1].replace("%%", "%"))
        return folder if folder and (folder / "homelhub_agent").is_dir() else None

    def _install(self):
        text = self._unit_text()
        if not self._unit_file.exists() or self._unit_file.read_text(encoding="utf-8") != text:
            self._unit_file.parent.mkdir(parents=True, exist_ok=True)
            self._unit_file.write_text(text, encoding="utf-8")
            _must(self._ctl("daemon-reload"), "systemd non ha accettato il servizio")

    def autostart(self):
        w = self.wanted
        if w["on"] and w["auto"]:
            self._install()
            _must(self._ctl("enable", self.unit), "Avvio automatico non attivato")
        elif self._unit_file.exists():
            self._ctl("disable", self.unit)

    def launch(self):
        self._install()
        _must(self._ctl("restart", self.unit), "Servizio non avviato")

    def halt(self):
        if self._unit_file.exists():
            _must(self._ctl("stop", self.unit), "Servizio non fermato")

    def uninstall(self):
        super().uninstall()
        if self._unit_file.exists():
            self._unit_file.unlink()
            self._ctl("daemon-reload")

    def extra(self):
        if self.root:
            return {}           # un servizio di sistema non aspetta nessuno
        try:
            return {"linger": _run("loginctl", "show-user", str(os.getuid()), "-p", "Linger", "--value").stdout.strip() == "yes"}
        except Fail:
            return {"linger": False}

    def linger(self, on):
        cmd = ["loginctl", "enable-linger" if on else "disable-linger"]
        if _run(*cmd, timeout=120).returncode:
            _must(self._admin(*cmd, getpass.getuser()), "Non riuscito")
        end = time.monotonic() + 5      # il gestore dei servizi dell'utente puo' star partendo adesso
        while on and time.monotonic() < end and not os.path.exists(f"/run/user/{os.getuid()}/systemd/private"):
            time.sleep(.1)

    def old(self):
        try:
            text = self.OLD.read_text(encoding="utf-8")
        except OSError:
            return None
        folder = re.search(r"^WorkingDirectory=(.+)$", text, re.M)
        if not folder:
            return None
        host = re.search(r"^ExecStart=.*--host[ =](\S+)", text, re.M)
        states = [_run("systemctl", q, self.OLD.name).stdout.strip() for q in ("is-active", "is-enabled")]
        return {"folder": folder[1].strip(), "listen": host and host[1],
                "active": states[0] in ("active", "activating") or states[1] == "enabled"}

    def retire(self, old):
        _must(self._admin("systemctl", "disable", "--now", self.OLD.name), "Il vecchio agent non si e' fermato")


class Windows(Service):
    RUN = r"Software\Microsoft\Windows\CurrentVersion\Run"
    NAME = "HomeLhubAgent"
    RULE = "HomeLhub (agent)"
    OLD = "homeLhubAgent"

    @property
    def command(self):
        # --supervise: qui non c'e' systemd a rilanciarlo se si ferma
        return [*super().command, "--supervise"]

    def _processes(self):
        """Quello che sorveglia per primo: altrimenti rilancerebbe l'altro."""
        import psutil
        found = []
        for p in psutil.process_iter(["cmdline"]):
            c = p.info["cmdline"] or []
            if "homelhub_agent" in c and "run" in c and str(self.config) in c and p.pid != os.getpid():
                found.append(p)
        return sorted(found, key=lambda p: "--supervise" not in p.info["cmdline"])

    def autostart(self):
        import winreg
        w = self.wanted
        with winreg.CreateKey(winreg.HKEY_CURRENT_USER, self.RUN) as k:
            if w["on"] and w["auto"]:
                winreg.SetValueEx(k, self.NAME, 0, winreg.REG_SZ, subprocess.list2cmdline(self.command))
            else:
                try:
                    winreg.DeleteValue(k, self.NAME)
                except FileNotFoundError:
                    pass

    def launch(self):
        self.halt()
        spawn(self.command)

    def halt(self):
        import psutil
        found = self._processes()
        for p in found:
            try:
                p.kill()
            except psutil.NoSuchProcess:
                pass
        _, alive = psutil.wait_procs(found, timeout=10)
        if alive:
            raise Fail("L'agent non si ferma")

    def extra(self):
        r = _run("netsh", "advfirewall", "firewall", "show", "rule", f"name={self.RULE}")
        return {"firewall": r.returncode == 0}

    def firewall(self):
        exe = sys.executable
        netsh = "netsh advfirewall firewall"
        # Se l'avviso di Windows e' stato rifiutato, ha creato regole che bloccano: prima si tolgono quelle.
        elevate("cmd.exe", f'/s /c "{netsh} delete rule name=all dir=in program="{exe}" & {netsh} add rule '
                           f'name="{self.RULE}" dir=in action=allow program="{exe}" profile=any"')
        self._until(lambda: self.extra()["firewall"], "La regola del firewall non e' stata creata")

    def _until(self, done, otherwise, seconds=60):
        end = time.monotonic() + seconds
        while not done():
            if time.monotonic() > end:
                raise Fail(otherwise)
            time.sleep(.5)

    def old(self):
        try:
            r = _run("schtasks", "/Query", "/TN", self.OLD, "/XML", "ONE", text=False, errors=None)
        except Fail:
            return None
        if r.returncode:
            return None
        return old_task(r.stdout.decode("utf-16" if b"\0" in r.stdout[:200] else "oem", "replace"))

    def retire(self, old):
        elevate(sys.executable, subprocess.list2cmdline(
            [*PYTHON[1:], "--config", str(self.config), "service", "retire-old"]))
        self._until(lambda: not (self.old() or {}).get("active"), "Il vecchio agent non si e' fermato")

    def retire_old(self):
        """Da amministratore: l'attivita' di prima girava con privilegi massimi."""
        import psutil
        old = self.old()
        if not old:
            return
        for p in psutil.process_iter(["cmdline"]):
            line = " ".join(p.info["cmdline"] or []).lower()
            if "run-agent." not in line:
                continue
            try:
                # wscript -> cmd -> python: fermare solo il primo lascerebbe vivo il resto
                tree = [p, *p.children(recursive=True)]
            except psutil.NoSuchProcess:
                continue
            for x in tree:
                try:
                    x.kill()
                except psutil.NoSuchProcess:
                    pass
        _must(_run("schtasks", "/Change", "/TN", self.OLD, "/DISABLE"), "Attivita' non disattivata")


def old_task(xml):
    """Cartella dell'agent e indirizzo dall'attivita' pianificata creata da install-task.ps1."""
    args = re.search(r"<Arguments>(.*?)</Arguments>", xml, re.S)
    m = args and re.match(r'\s*"?(.+?run-agent\.vbs)"?\s*(\S*)', args[1].replace("&quot;", '"').replace("&amp;", "&"))
    if not m:
        return None
    from pathlib import PureWindowsPath
    vbs = PureWindowsPath(m[1])
    settings = re.search(r"<Settings>(.*?)</Settings>", xml, re.S)
    return {"folder": str(vbs.parents[2] / "agent"), "listen": m[2] or None,
            "active": not (settings and "<Enabled>false</Enabled>" in settings[1])}


def spawn(command):
    """Un processo che resta quando chi lo lancia si chiude."""
    kw = dict(cwd=HOME, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if SYSTEM != "windows":
        return subprocess.Popen(command, start_new_session=True, **kw)
    detached, breakaway = 0x00000008 | 0x00000200, 0x01000000
    try:
        return subprocess.Popen(command, creationflags=detached | breakaway, **kw)
    except OSError:         # il lavoro di chi ci ha lanciati non permette di uscirne
        return subprocess.Popen(command, creationflags=detached, **kw)


def elevate(program, args):
    import ctypes
    shell = ctypes.windll.shell32.ShellExecuteW
    shell.restype = ctypes.c_void_p
    if (shell(None, "runas", program, args, str(HOME), 0) or 0) <= 32:
        raise Fail("Autorizzazione non concessa")


def supervise(command):
    """Su Windows fa la parte di systemd: rilancia l'agent se si ferma."""
    while True:
        subprocess.call(command, cwd=HOME, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                        stderr=subprocess.DEVNULL, **QUIET)
        time.sleep(5)


def main(config, command, value=None):
    kind = {"linux": Linux, "windows": Windows}.get(SYSTEM)
    try:
        if not kind:
            raise Fail("Su questo sistema l'agent non si installa come servizio")
        s = kind(config)
        do = {"start": s.start, "stop": s.stop, "takeover": s.takeover, "halt": s.halt, "resume": s.resume, "uninstall": s.uninstall,
              "status": lambda: None, "auto": lambda: s.auto(value == "on"),
              "linger": lambda: s.linger(value == "on")}
        if kind is Windows:
            del do["linger"]
            do |= {"firewall": s.firewall, "retire-old": s.retire_old}
        if command not in do:
            raise Fail(f"Comando non adatto a questo sistema: {command}")
        do[command]()
        print(json.dumps(s.status()))
    except (Fail, OSError) as e:
        print(e, file=sys.stderr)
        raise SystemExit(1)
