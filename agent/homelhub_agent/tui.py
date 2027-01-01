"""The menu in the terminal, for servers: the same things as "This device" in the app. Standard library only."""
import contextlib
import getpass
import http.client
import os
import re
import secrets
import select
import shutil
import socket
import ssl
import sys
import textwrap
import time
from pathlib import Path

from . import core, custom, install, loader, market, pairing, service
from .config import Config, default_path, why_closed
from .i18n import t

BOLD, DIM, TAPE, OFF = "\x1b[1m", "\x1b[2m", "\x1b[1;7m", "\x1b[0m"
FACES = {"on": "■_■", "off": "-_- z", "failed": "?_?"}
KEYS = {b"\n": "enter", b"\r": "enter", b"\x7f": "back", b"\x08": "back", b"q": "back", b"k": "up", b"j": "down",
        b"\x1b[A": "up", b"\x1bOA": "up", b"\x1b[B": "down", b"\x1bOB": "down", b"\x1b": "back"}
# Internal networks (containers and virtual machines): from outside they do not lead here.
VIRTUAL = re.compile(r"^(lo$|docker|br-|veth|virbr|vmnet|vboxnet|cni|flannel|cali)")


class Term:
    """The screen: lists to scroll with the arrows, questions, pages to read."""
    def __init__(self):
        self.fd = sys.stdin.fileno()

    @contextlib.contextmanager
    def _keys(self):
        import termios
        import tty
        old = termios.tcgetattr(self.fd)
        try:
            tty.setcbreak(self.fd)
            yield
        finally:
            termios.tcsetattr(self.fd, termios.TCSADRAIN, old)

    def key(self):
        c = os.read(self.fd, 1)
        if not c:
            raise EOFError              # terminal closed
        if c == b"\x1b" and select.select([self.fd], [], [], .05)[0]:
            c += os.read(self.fd, 2)
        return KEYS.get(c, c.decode("latin-1"))

    def _wrap(self, text, width):
        return [x for line in text.split("\n") for x in textwrap.wrap(line, width) or [""]]

    def _head(self, title, text):
        width = max(20, min(shutil.get_terminal_size().columns, 90) - 4)
        print(f"\x1b[H\x1b[2J\n  {TAPE} {title} {OFF}\n")
        lines = self._wrap(text, width) if text else []
        for x in lines:
            print("  " + x)
        if lines:
            print()
        return len(lines) + bool(lines) + 3

    def choose(self, title, items, text="", at=0):
        """items: (entry, detail). Returns the chosen position, or None to go back."""
        with self._keys():
            while True:
                used = self._head(title, text)
                columns, lines = shutil.get_terminal_size()
                room = max(3, lines - used - 3)
                first = max(0, min(at - room + 1, len(items) - room) if at >= room else 0)
                pad = max(len(a) for a, _ in items) + 3
                for i, (label, detail) in list(enumerate(items))[first:first + room]:
                    detail = detail[:max(0, columns - pad - 6)]
                    print(f"{BOLD}  > {label:{pad}}{OFF}{detail}" if i == at else f"    {label:{pad}}{DIM}{detail}{OFF}")
                print(t("\n  {dim}arrows: choose   enter: open   q: back{off}", dim=DIM, off=OFF), flush=True)
                k = self.key()
                if k == "up":
                    at = (at - 1) % len(items)
                elif k == "down":
                    at = (at + 1) % len(items)
                elif k == "enter":
                    return at
                elif k == "back":
                    return None

    def confirm(self, title, text, yes=None):
        return self.choose(title, [(t("No"), ""), (yes or t("Yes"), "")], text) == 1

    def ask(self, title, text, default="", check=None, path=False):
        """A line of text; None with Ctrl+C. check returns the reason why it is not right."""
        self._head(title, text)
        with contextlib.suppress(ImportError):
            import readline
            readline.set_completer(_complete if path else None)
            readline.set_completer_delims("")
            readline.parse_and_bind("tab: complete")
        while True:
            try:
                value = input(f"  {f'[{default}] ' if default else ''}> ").strip() or default
            except (KeyboardInterrupt, EOFError):
                return None
            wrong = check and check(value)
            if not wrong:
                return value
            print(f"  {wrong}")

    def page(self, title, text="", body=None):
        self._head(title, text)
        if body:
            body()
        print(t("\n  {dim}press a key{off}", dim=DIM, off=OFF), flush=True)
        with self._keys():
            self.key()

    def wait(self, text):
        print(f"\n  {text}", flush=True)


def _complete(text, state):
    base = os.path.expanduser(text)
    folder, _, start = base.rpartition("/")
    try:
        found = sorted(e.path + "/" for e in os.scandir(folder or "/") if e.is_dir() and e.name.startswith(start)
                       and (start or not e.name.startswith(".")))
    except OSError:
        found = []
    return found[state] if state < len(found) else None


def addresses():
    """[(address, network)]: the private ones first, the ones reachable from the Internet last."""
    try:
        import psutil
        found = [(a.address, name) for name, all_ in psutil.net_if_addrs().items() if not VIRTUAL.match(name)
                 for a in all_ if a.family == socket.AF_INET and not a.address.startswith(("127.", "169.254."))]
    except ImportError:
        found = [(a, "") for a in (pairing.local_ip(),) if a != "127.0.0.1"]
    return sorted(found, key=lambda x: core.is_public(x[0]))


def free_port(start=8000):
    for port in range(start, start + 50):
        with socket.socket() as s:
            s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            try:
                s.bind(("0.0.0.0", port))
                return port
            except OSError:
                continue
    return start


def answers(config, timeout=2):
    """Does the agent of this configuration answer? The token is sent only to whoever has our certificate."""
    here = {"0.0.0.0", "127.0.0.1"} & set(config.listen)
    host = "127.0.0.1" if here else config.listen[0]
    try:
        if config.tls == "off":
            c = http.client.HTTPConnection(host, config.port, timeout=timeout)
        else:
            ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
            ctx.check_hostname = False
            ctx.load_verify_locations(config.path.parent / "cert.pem")
            c = http.client.HTTPSConnection(host, config.port, timeout=timeout, context=ctx)
        with contextlib.closing(c):
            c.request("GET", "/info", headers={"Authorization": f"Bearer {config['token']}"})
            return c.getresponse().status == 200
    except (OSError, http.client.HTTPException):
        return False


def firewall(port):
    """The command that opens the port, if there is a known firewall here."""
    where = os.environ.get("PATH", "") + ":/usr/sbin:/sbin"
    if shutil.which("ufw", path=where):
        return f"sudo ufw allow {port}/tcp"
    if shutil.which("firewall-cmd", path=where):
        return f"sudo firewall-cmd --permanent --add-port={port}/tcp && sudo firewall-cmd --reload"
    return None


def where(config):
    """The networks one can get in from, in words. 127.0.0.1 is only for this menu and the app."""
    if "0.0.0.0" in config.listen:
        return t("all networks")
    return ", ".join(x for x in config.listen if x != "127.0.0.1") or t("no network")


def folder_problem(value, config_path=None):
    if not value:
        return None
    p = Path(value).expanduser()
    if not p.is_absolute():
        return t("Type the full path, starting with /")
    if not p.is_dir():
        return t("This folder does not exist")
    return why_closed(p, config_path) if os.access(p, os.R_OK | os.X_OK) else t("You do not have permission to read it")


def port_problem(value):
    if not value.isdigit() or not 0 < int(value) < 65536:
        return t("Type a number from 1 to 65535")
    return t("Below 1024 root is needed") if int(value) < 1024 and os.geteuid() else None


class Menu:
    def __init__(self, path=None, term=None, svc=None):
        self.path = Path(path or default_path())
        self.term = term or Term()
        self.service = svc or service.Linux(self.path)
        self.config = None
        self.state = None               # on | off | failed
        self.note = ""                  # outcome of the last action

    # ------------------------------------------------------------ start
    def run(self):
        try:
            if self.path.exists():
                self.config = Config.load(self.path)
                market.migrate(self.config)
            elif not self.setup():
                return
            if self.main() != "exit" and install.package():
                print(t("\n  To open the menu again: {command}", command=install.command_name()))
        except (KeyboardInterrupt, EOFError):
            print(OFF)

    def main(self):
        at = 0
        while True:
            items = self.items()
            head, text = self.head()
            self.note = ""
            at = self.term.choose(head, [(a, b) for a, b, _ in items], text, at)
            if at is None or items[at][2] is None:
                return None
            try:
                if items[at][2]() == "exit":
                    return "exit"
            except (service.Fail, OSError) as e:
                self.note = t("Failed. {e}", e=e)

    def refresh(self):
        on = self.service.wanted["on"]
        self.state = "off" if not on else "on" if answers(self.config) else "failed"

    def head(self):
        self.refresh()
        c = self.config
        text = {"on": t("Shared with whoever has the code, on {c}, port {port}.", c=where(c), port=c.port),
                "off": t("Off: nobody can get in."),
                "failed": t("It does not answer. {reason}", reason=self.reason())}[self.state]
        public = [a for a in c.listen if core.is_public(a)]
        if "0.0.0.0" in c.listen:
            public = [a for a, _ in addresses() if core.is_public(a)]
        if public:
            text += t("\nReachable from the Internet: {public}. Whoever has the code gets in from anywhere.", public=', '.join(public))
        return c.name, "\n".join(filter(None, (f"{FACES[self.state]}  {text}", self.note)))

    def items(self):
        c = self.config
        active = loader.active(c)
        on = [m.name for m in market.ordered(c, loader.discover(self.path.parent)) if m.id in active]
        folders = c["shared_dirs"]
        w = self.service.wanted
        mine = install.package()
        rows = [(t("Turn off") if w["on"] else t("Turn on"), t("sharing"), self.toggle),
                (t("Connect a device"), t("QR code, address, token"), self.connect),
                (t("Folders"), ", ".join(folders) or t("none shared"), self.folders),
                (t("Modules"), ", ".join(on) or t("none"), self.modules),
                (t("Network, name and port"), t("{network}, port {port}", network=where(c), port=c.port), self.network),
                (t("Start with the server"), t("yes") if w["auto"] else t("no"), self.auto),
                (t("Log"), t("what the agent wrote"), self.log)]
        if mine:
            rows += [(t("Update"), t("now {version}", version=mine["version"]), self.update), (t("Uninstall"), "", self.uninstall)]
        return [*rows, (t("Exit"), t("the agent stays as you leave it"), None)]

    def setup(self):
        """First time: a few questions, then it is on. Nothing is written until the end is reached."""
        root = t("\n"
                 "You are root: the agent will have permissions on everything. If you can, exit and install it "
                 "as a normal user.") if self.service.root else ""
        name = self.term.ask(t("What is this server called?"), t("The name you will see in the app.") + root, socket.gethostname())
        listen = name and self.pick_network(t("Where can it be reached from?"))
        if not listen:
            return False
        folder = self.term.ask(t("Which folder do you want to share?"),
                               t("Only what you choose can be seen, read-only until you say otherwise. Leave it "
                                 "empty for none: you can add some later."), check=lambda v: folder_problem(v, self.path), path=True)
        if folder is None:
            return False
        self.config = Config(self.path, {
            "token": secrets.token_urlsafe(32), "name": name, "listen": listen, "port": free_port(), "tls": "required",
            "profile": "server", "shared_dirs": {}, "writable_dirs": [], "max_upload_mb": 500, "format": market.FORMAT})
        modules = self.pick_modules()
        if modules is None:
            return False
        if folder:
            self.add_folder(folder)
        self.config.save()
        market.setup(self.config, "server", modules)
        try:
            self.turn_on()
            if self.state == "on":
                self.connect()
        except service.Fail as e:
            self.note = t("Not turned on. {e}", e=e)
        return True

    # ------------------------------------------------------------ switching on
    def turn_on(self):
        self.term.wait(t("Starting…"))
        if not self.service.root and not self.service.extra()["linger"]:
            try:
                self.service.linger(True)       # otherwise it would stop when you leave the server
            except service.Fail:
                self.note = (t("Warning: the agent will stop when you leave this session. To avoid it: sudo "
                               "loginctl enable-linger {getuser}", getuser=getpass.getuser()))
        self.service.start()
        self.settle()

    def settle(self):
        end = time.monotonic() + 10
        while not answers(self.config) and time.monotonic() < end:
            time.sleep(.3)
        self.refresh()

    def toggle(self):
        if self.service.wanted["on"]:
            self.service.stop()
        else:
            self.turn_on()

    def save(self, **changes):
        # Meanwhile some may have been turned on, off or installed from the app.
        self.config.update({k: v for k, v in Config.load(self.path).items() if k == "modules"})
        self.config.update(changes)
        self.config.save()
        if self.service.wanted["on"]:
            self.term.wait(t("Restarting the agent…"))
            self.service.launch()
            self.settle()

    def auto(self):
        self.service.auto(not self.service.wanted["auto"])

    def tail(self, lines=40):
        try:
            text = (self.path.parent / "agent.log").read_text(encoding="utf-8", errors="replace")
        except OSError:
            return ""
        return "\n".join(text.rstrip().split("\n")[-lines:])

    def reason(self):
        for run in reversed(self.tail().split("\n--- ")[-2:]):
            why = [x for x in run.split("\n") if x.startswith(("Cannot listen", "Encrypted connection not"))]
            if why:
                return why[-1]
            if "Listening on" in run:
                break
        return t("Look at the log.")

    # ------------------------------------------------------------ pages
    def connect(self):
        c = self.config
        if self.state != "on":
            return self.term.page(t("Connect a device"), t("The code appears when sharing is on."))
        mine = [a for a in c.listen if a not in ("0.0.0.0", "127.0.0.1")] or [a for a, _ in addresses()]
        nets = dict(addresses())
        items = [(a, t("from the Internet") if core.is_public(a) else nets.get(a, "")) for a in mine]
        items.append((t("Another address or name"), t("if the server is behind a router or has a domain")))
        i = self.term.choose(t("Connect a device"), items, t(
                "With which address does the other device reach this server?"))
        if i is None:
            return
        host = mine[i] if i < len(mine) else self.term.ask(t("Address or name"), t(
                "Without https:// and without the port."),
                                                           check=lambda v: None if re.fullmatch(r"[\w.:-]+", v) else t("It is not valid"))
        if not host:
            return
        hint = firewall(c.port)
        self.term.page(t("Connect a device"),
                       t("In the app: Settings > Edit list > Add a device. Scan the code or type the data by "
                         "hand. It gives access to this server: do not share it.")
                       + (t("\nIf it does not connect, open the port: {hint}", hint=hint) if hint else ""),
                       lambda: pairing.show(c, host))

    def add_folder(self, path):
        path = os.path.realpath(os.path.expanduser(path))
        base = os.path.basename(path) or t("Disk")
        shared, name, i = self.config["shared_dirs"], base, 2
        while name in shared:
            name, i = f"{base} {i}", i + 1
        self.config["shared_dirs"] = {**shared, name: path}

    def folders(self):
        at = 0
        while True:
            shared, writable = self.config["shared_dirs"], self.config.get("writable_dirs") or []
            names = list(shared)
            items = [(n, f"{t('can be changed') if n in writable else t('read-only')}   {shared[n]}") for n in names]
            at = self.term.choose(t("Folders"), [*items, (t("Add a folder"), "")],
                                  t("Only these can be seen. Choose one to change it."), min(at, len(items)))
            if at is None:
                return
            if at == len(names):
                path = self.term.ask(t("Add a folder"), t("Full path. The Tab key completes it."),
                                     check=lambda v: folder_problem(v, self.path), path=True)
                if path:
                    self.add_folder(path)
                    self.save()
                continue
            n = names[at]
            what = self.term.choose(n, [(t("Read-only") if n in writable else t("Allow changing it"),
                                         "" if n in writable else t("uploading, renaming, deleting")),
                                        (t("Stop sharing it"), t("the files stay where they are"))], shared[n])
            if what == 0:
                self.save(writable_dirs=[x for x in writable if x != n] + ([] if n in writable else [n]))
            elif what == 1:
                self.save(shared_dirs={k: v for k, v in shared.items() if k != n},
                          writable_dirs=[x for x in writable if x != n])

    def modules(self):
        at = 0
        while True:
            config = Config.load(self.path)
            here = [m for m in market.listing(config) if m["installed"]]
            remote = config.get("remote_install") is True
            rows = [*((m["name"], f"{self.word(m)}   {m['error'] or m['why'] or m['description'] or ''}") for m in here),
                    (t("Marketplace"), t("other modules to install")), (t("From a folder or a zip file"), t("one of yours, or of others")),
                    (t("Remote install"), t("allowed for whoever is connected" if remote else "not allowed for whoever is connected"))]
            at = self.term.choose(t("Modules"), rows, t("What whoever connects can see and do."), min(at, len(rows) - 1))
            if at is None:
                return
            extra = at - len(here)
            if extra < 0:
                self.module(here[at])
            elif extra == 0:
                self.marketplace()
            elif extra == 1:
                self.add_module()
            elif remote or self.term.confirm(t("Remote install"), t(
                    "Whoever has the code of this server will be able to install and remove the marketplace modules, "
                    "without coming here."), t("Allow")):
                self.save(remote_install=not remote)

    @staticmethod
    def word(m):
        return {"on": t("on"), "off": t("off"), "error": t("error"), "unsupported": t("not suitable")}[m["state"]]

    def about(self, m):
        return "\n".join(filter(None, [m["error"] or m["why"], m["description"], m["details"], *(f"- {x}" for x in m["can"])]))

    def module(self, m):
        on = m["state"] in ("on", "error")
        if m["settings"] and m["state"] == "on":
            i = self.term.choose(m["name"], [(t("Set up"), t("decided only from here")), (t("Turn off or uninstall"), "")], self.about(m))
            if i != 1:
                return self.settings(m) if i == 0 else None
        rows = [] if m["state"] == "unsupported" else [(t("Turn off") if on else t("Turn on"), "")]
        i = self.term.choose(m["name"], [*rows, (t("Uninstall"), "")], self.about(m))
        if i is None:
            return
        if i < len(rows):
            if on or not m["custom"] or self.term.confirm(m["name"], t(custom.WARNING), t("Turn on")):
                self.change(market.turn, m["id"], not on)
            return
        choices = [(t("No, go back"), ""), (t("Uninstall"), t("its data stays") if m["data"] else "")]
        if m["data"]:
            choices.append((t("Uninstall and delete the data"), ""))
        sure = self.term.choose(t("Uninstall {name}?", name=m['name']), choices, t(
                "It disappears for everyone who uses this server."))
        if sure:
            self.change(market.remove, m["id"], sure == 2)

    def settings(self, m):
        """The settings page of a module: lists are chosen from, fields are asked one at a time."""
        d, at = None, 0
        while True:
            try:
                r = loader.configure(Config.load(self.path), m["id"], d)
            except (loader.Bad, OSError) as e:
                self.term.page(m["name"], t("Failed. {e}", e=e))
                if d is None:
                    return
                d = None
                continue
            d, blocks = None, r["page"]["blocks"]
            items = [i for b in blocks if b["type"] == "list" for i in b["items"]]
            fields = [b for b in blocks if b["type"] == "field"]
            buttons = [b for b in blocks if b["type"] == "button"]
            rows = [*((i["title"], i.get("detail") or "") for i in items), *((b["label"], "") for b in buttons)]
            text = "\n".join(filter(None, [r["message"], *(b["text"] for b in blocks if b["type"] == "text")]))
            if not rows:
                return self.term.page(m["name"], text)
            at = self.term.choose(m["name"], rows, text, min(at, len(rows) - 1))
            if at is None:
                return
            given = {}
            if at < len(items):
                inside = items[at].get("buttons", [])
                i = self.term.choose(items[at]["title"], [(b["label"], "") for b in inside], items[at].get("detail") or "") if inside else None
                if i is None:
                    continue
                button = inside[i]
            else:
                button = buttons[at - len(items)]
                for f in fields:
                    given[f["id"]] = self.term.ask(f["label"], f.get("hint") or "", f.get("value") or "")
                    if given[f["id"]] is None:
                        break
                if None in given.values():
                    continue
            if not button.get("confirm") or self.term.confirm(button["label"], button["confirm"]):
                d = {"action": button["action"], "value": button.get("value"), "fields": given}

    def marketplace(self):
        at = 0
        while True:
            found = [m for m in market.listing(Config.load(self.path)) if not m["installed"]]
            found.sort(key=lambda m: m["state"] == "unsupported")
            if not found:
                return self.term.page(t("Marketplace"), t("You have already installed everything."))
            at = self.term.choose(t("Marketplace"), [(m["name"], m["why"] or m["description"]) for m in found], at=min(at, len(found) - 1))
            if at is None:
                return None
            m = found[at]
            if m["why"]:
                self.term.page(m["name"], self.about(m))
            elif self.term.choose(m["name"], [(t("Install"), ""), (t("Back"), "")], self.about(m)) == 0:
                self.change(market.install, m["id"])

    def change(self, work, *args):
        """A change to the modules, and the agent starts again with that."""
        try:
            work(self.config, *args)
        except (loader.Bad, OSError) as e:
            return self.term.page(t("Modules"), t("Failed. {e}", e=e))
        self.save()

    def pick_modules(self):
        """First time: the profile of servers, to change if needed. None to go back."""
        found = [m for m in market.listing(self.config) if m["state"] != "unsupported"]
        on, at = set(market.profiles()["server"]["modules"]), 0
        while True:
            rows = [(f"[{'x' if m['id'] in on else ' '}] {m['name']}", m["description"]) for m in found]
            at = self.term.choose(t("What do you want to install?"), [(t("Continue"), ""), *rows],
                                  t("Enter to add or remove. You can change your mind at any time, from Modules."), at)
            if at is None:
                return None
            if at == 0:
                return [m["id"] for m in found if m["id"] in on]
            on ^= {found[at - 1]["id"]}

    def add_module(self):
        source = self.term.ask(t("Add a module"), t("Path of the folder or of the zip file."), path=True)
        if source:
            try:
                note = custom.add(self.config, source)
            except (loader.Bad, OSError) as e:
                note = str(e)
            self.term.page(t("Modules"), note)

    def pick_network(self, title):
        found = addresses()
        items = [(a, t("only from this network ({n})", n=n) if not core.is_public(a) else t("from the Internet ({n})", n=n)) for a, n in found]
        items.append((t("All networks"), t("those added later too")))
        i = self.term.choose(title, items, t(
                "Choose the home network or the VPN, if there is one: it is the safest choice."))
        if i is None:
            return None
        listen = ["0.0.0.0"] if i == len(found) else [found[i][0], "127.0.0.1"]
        public = [a for a, _ in found if core.is_public(a)] if i == len(found) else [a for a in listen if core.is_public(a)]
        if public and not self.term.confirm(t("Reachable from the Internet"), t(
                "Anyone will be able to knock at {public}. The connection is encrypted and nobody gets in without the "
                "code, but a VPN is safer.", public=', '.join(public)), t("It is fine")):
            return self.pick_network(title)
        return listen

    def network(self):
        at = 0
        while True:
            c = self.config
            at = self.term.choose(t("Network, name and port"), [(t("Network"), where(c)), (t("Name"), c.name), (t("Port"), str(c.port)),
                                                         (t("Change access code"), t(
                                                                 "if someone saw it who should not have"))], at=at or 0)
            if at is None:
                return
            if at == 0:
                listen = self.pick_network(t("Where can it be reached from?"))
                if listen:
                    self.save(listen=listen)
            elif at == 1:
                name = self.term.ask(t("Name"), t("The name you see in the app."), c.name)
                if name:
                    self.save(name=name)
            elif at == 2:
                port = self.term.ask(t("Port"), t("Whoever is already connected will have to change it in the app."), str(c.port), port_problem)
                if port and int(port) != c.port:
                    self.save(port=int(port))
            elif self.term.confirm(t("Change the code?"), t(
                    "Whoever is already connected will not get in until you give them the new one."),
                                   t("Change")):
                self.save(token=secrets.token_urlsafe(32))

    def log(self):
        room = max(5, shutil.get_terminal_size().lines - 7)
        self.term.page(t("Log"), body=lambda: print(self.tail(room) or t("  Still empty.")))

    def update(self):
        self.term.wait(t("Looking for a new version…"))
        before = install.package()
        self.term.page(t("Update"), install.update())
        if install.package() != before:         # this menu is still the earlier one
            os.execv(sys.executable, [sys.executable, str(install.launcher()), "--config", str(self.path)])

    def uninstall(self):
        i = self.term.choose(t("Uninstall"), [(t("No, go back"), ""), (t("Yes, but keep the configuration"), t("if you put it back you will find code and folders again")),
                                             (t("Yes, remove everything"), t("code and certificate too"))],
                             t("The connected devices will no longer see this server. The shared folders are not "
                               "touched."))
        if not i:
            return None
        install.remove(self.service, purge=i == 2)
        print("\n ", t("Uninstalled."), "" if i == 2 else t("The configuration is in {parent}", parent=self.path.parent))
        return "exit"
