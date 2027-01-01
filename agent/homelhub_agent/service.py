"""
The agent as a service of this PC: start and automatic start.

Called by the app (DesktopHost in local_agent.dart):  python -m homelhub_agent service COMMAND
Every command prints the state as JSON; an error exits with 1 and the reason.

    status              how it is now
    start, stop         "Share" on or off
    auto on|off         does it start again by itself after a reboot?
    linger on|off       Linux: running even before the user logs in
    firewall            Windows: opens the firewall to the agent (asks for the administrator)
    halt, resume        stops it without turning "Share" off, and starts it again: used by the Windows installer
    uninstall           removes every trace from the automatic starts; the configuration stays

Linux: a systemd service of the user (of the system, if the user is root). Windows: a detached process and the Run key
of the user.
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

from .config import default_path
from .i18n import t
from .system import QUIET, SYSTEM, build, session_env

HOME = Path(__file__).resolve().parent.parent       # the folder that contains homelhub_agent
PYTHON = [sys.executable, "-X", "utf8", "-m", "homelhub_agent"]


class Fail(Exception):
    pass


def _run(*cmd, timeout=30, **kw):
    try:
        return subprocess.run(cmd, stdin=subprocess.DEVNULL, capture_output=True, timeout=timeout,
                              **{"text": True, "errors": "replace", **QUIET, **kw})
    except FileNotFoundError:
        raise Fail(t("The program {cmd} is missing", cmd=cmd[0]))
    except subprocess.TimeoutExpired:
        raise Fail(t("{cmd} does not answer", cmd=cmd[0]))


def _must(r, what):
    if r.returncode:
        raise Fail(f"{what}: {(r.stderr or r.stdout or '').strip()[-300:] or r.returncode}")
    return r


class Service:
    """What does not depend on the system. on = the user wants it running, auto = after a reboot too."""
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
        return {"on": False, "auto": True, **data}

    def want(self, **changes):
        self.folder.mkdir(mode=0o700, parents=True, exist_ok=True)
        tmp = self._file.with_suffix(".tmp")
        tmp.write_text(json.dumps({**self.wanted, **changes}), encoding="utf-8")
        os.replace(tmp, self._file)

    def status(self):
        w = self.wanted
        return {"on": w["on"], "auto": w["auto"], "build": build(), "folder": str(self.folder),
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

    def uninstall(self):
        self.halt()
        self.want(on=False)
        self.autostart()


class Linux(Service):
    unit = os.environ.get("HOMELHUB_UNIT", "homelhub-agent.service")

    def __init__(self, config=None):
        super().__init__(config)
        self.root = os.geteuid() == 0
        from . import install       # which needs this file
        self.moving = install.from_appimage()
        self.home = install.settled() if self.moving else HOME

    def start(self):
        if not os.path.isdir("/run/systemd/system"):
            raise Fail(t("This system does not use systemd. Start the agent from your own service manager, with: "
                         "homelhub-agent run"))
        super().start()

    def _ctl(self, *args):
        return _run("systemctl", *([] if self.root else ["--user"]), *args, env=session_env())

    def _admin(self, *cmd):
        """As administrator. The password is asked in the terminal, if there is one, otherwise on the screen."""
        if self.root:
            return _run(*cmd)
        by_hand = t("It can also be done from a terminal, and then tried again here: sudo {cmd}", cmd=shlex.join(cmd))
        if sys.stdin and sys.stdin.isatty():
            if not shutil.which("sudo"):
                raise Fail(t("The administrator is needed. As root run: {cmd}", cmd=shlex.join(cmd)))
            print(t("The administrator is needed for: {cmd}", cmd=shlex.join(cmd)), flush=True)
            r = subprocess.run(["sudo", *cmd])
            if r.returncode:
                raise Fail(t("Permission not granted. {by_hand}", by_hand=by_hand))
            return r
        r = _run("pkexec", *cmd, timeout=180)
        if r.returncode in (126, 127):
            raise Fail(t("Permission not granted. {by_hand}", by_hand=by_hand))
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
        home = str(self.home).replace("%", "%%")
        return ("# Created by HomeLhub: it is managed from the app (\"This device\") or with the homelhub-agent "
                "command.\n"
                "[Unit]\n"
                "Description=HomeLhub agent\n"
                f"ConditionPathIsDirectory={home}/homelhub_agent\n"
                "\n"
                "[Service]\n"
                f"WorkingDirectory={home}\n"
                f"ExecStart={' '.join(map(quote, self.command))}\n"
                "Restart=always\n"
                "RestartSec=5\n"
                "\n"
                "[Install]\n"
                f"WantedBy={'multi-user' if self.root else 'default'}.target\n")

    def owner(self):
        """The folder of the agent this service starts, if it is still there: it can be the one of the app."""
        try:
            m = re.search(r"^WorkingDirectory=(.+)$", self._unit_file.read_text(encoding="utf-8"), re.M)
        except OSError:
            return None
        folder = m and Path(m[1].replace("%%", "%"))
        return folder if folder and (folder / "homelhub_agent").is_dir() else None

    def _install(self):
        if self.moving:
            from . import install
            install.settle()
        text = self._unit_text()
        if not self._unit_file.exists() or self._unit_file.read_text(encoding="utf-8") != text:
            self._unit_file.parent.mkdir(parents=True, exist_ok=True)
            self._unit_file.write_text(text, encoding="utf-8")
            _must(self._ctl("daemon-reload"), t("systemd did not accept the service"))

    def autostart(self):
        w = self.wanted
        if w["on"] and w["auto"]:
            self._install()
            _must(self._ctl("enable", self.unit), t("Automatic start not turned on"))
        elif self._unit_file.exists():
            self._ctl("disable", self.unit)

    def launch(self):
        self._install()
        _must(self._ctl("restart", self.unit), t("Service not started"))

    def halt(self):
        if self._unit_file.exists():
            _must(self._ctl("stop", self.unit), t("Service not stopped"))

    def uninstall(self):
        super().uninstall()
        if self._unit_file.exists():
            self._unit_file.unlink()
            self._ctl("daemon-reload")
        if self.moving:
            shutil.rmtree(self.home, ignore_errors=True)

    def extra(self):
        if self.root:
            return {}           # a system service does not wait for anyone
        try:
            return {"linger": _run("loginctl", "show-user", str(os.getuid()), "-p", "Linger", "--value").stdout.strip() == "yes"}
        except Fail:
            return {"linger": False}

    def linger(self, on):
        cmd = ["loginctl", "enable-linger" if on else "disable-linger"]
        if _run(*cmd, timeout=120).returncode:
            _must(self._admin(*cmd, getpass.getuser()), t("Failed"))
        end = time.monotonic() + 5      # the service manager of the user may be starting right now
        while on and time.monotonic() < end and not os.path.exists(f"/run/user/{os.getuid()}/systemd/private"):
            time.sleep(.1)


class Windows(Service):
    RUN = r"Software\Microsoft\Windows\CurrentVersion\Run"
    NAME = "HomeLhubAgent"
    RULE = "HomeLhub (agent)"

    @property
    def command(self):
        # --supervise: here there is no systemd to start it again if it stops
        return [*super().command, "--supervise"]

    def _processes(self):
        """The one that watches first: otherwise it would start the other again."""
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
            raise Fail(t("The agent does not stop"))

    def extra(self):
        r = _run("netsh", "advfirewall", "firewall", "show", "rule", f"name={self.RULE}")
        return {"firewall": r.returncode == 0}

    def firewall(self):
        exe = sys.executable
        netsh = "netsh advfirewall firewall"
        # If the Windows notice was refused, it created rules that block: those are removed first.
        elevate("cmd.exe", f'/s /c "{netsh} delete rule name=all dir=in program="{exe}" & {netsh} add rule '
                           f'name="{self.RULE}" dir=in action=allow program="{exe}" profile=any"')
        self._until(lambda: self.extra()["firewall"], t("The firewall rule was not created"))

    def _until(self, done, otherwise, seconds=60):
        end = time.monotonic() + seconds
        while not done():
            if time.monotonic() > end:
                raise Fail(otherwise)
            time.sleep(.5)


def spawn(command):
    """A process that stays when whoever launches it closes."""
    kw = dict(cwd=HOME, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if SYSTEM != "windows":
        return subprocess.Popen(command, start_new_session=True, **kw)
    detached, breakaway = 0x00000008 | 0x00000200, 0x01000000
    try:
        return subprocess.Popen(command, creationflags=detached | breakaway, **kw)
    except OSError:         # the job of whoever launched us does not allow leaving it
        return subprocess.Popen(command, creationflags=detached, **kw)


def elevate(program, args):
    import ctypes
    shell = ctypes.windll.shell32.ShellExecuteW
    shell.restype = ctypes.c_void_p
    if (shell(None, "runas", program, args, str(HOME), 0) or 0) <= 32:
        raise Fail(t("Permission not granted"))


def supervise(command):
    """On Windows it plays the part of systemd: starts the agent again if it stops."""
    while True:
        subprocess.call(command, cwd=HOME, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                        stderr=subprocess.DEVNULL, **QUIET)
        time.sleep(5)


def main(config, command, value=None):
    kind = {"linux": Linux, "windows": Windows}.get(SYSTEM)
    try:
        if not kind:
            raise Fail(t("On this system the agent is not installed as a service"))
        s = kind(config)
        do = {"start": s.start, "stop": s.stop, "halt": s.halt, "resume": s.resume, "uninstall": s.uninstall,
              "status": lambda: None, "auto": lambda: s.auto(value == "on"),
              "linger": lambda: s.linger(value == "on")}
        if kind is Windows:
            del do["linger"]
            do["firewall"] = s.firewall
        if command not in do:
            raise Fail(t("Command not suitable for this system: {command}", command=command))
        do[command]()
        print(json.dumps(s.status()))
    except (Fail, OSError) as e:
        print(e, file=sys.stderr)
        raise SystemExit(1)
