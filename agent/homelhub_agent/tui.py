"""Il menu nel terminale, per i server: le stesse cose di "Questo dispositivo" nell'app. Solo libreria standard."""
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

BOLD, DIM, TAPE, OFF = "\x1b[1m", "\x1b[2m", "\x1b[1;7m", "\x1b[0m"
FACES = {"on": "■_■", "off": "-_- z", "failed": "?_?"}
KEYS = {b"\n": "enter", b"\r": "enter", b"\x7f": "back", b"\x08": "back", b"q": "back", b"k": "up", b"j": "down",
        b"\x1b[A": "up", b"\x1bOA": "up", b"\x1b[B": "down", b"\x1bOB": "down", b"\x1b": "back"}
# Reti interne (container e macchine virtuali): da fuori non portano qui.
VIRTUAL = re.compile(r"^(lo$|docker|br-|veth|virbr|vmnet|vboxnet|cni|flannel|cali)")


class Term:
    """Lo schermo: elenchi da scorrere con le frecce, domande, pagine da leggere."""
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
            raise EOFError              # terminale chiuso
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
        """items: (voce, dettaglio). Restituisce la posizione scelta, o None per tornare indietro."""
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
                print(f"\n  {DIM}frecce: scegli   invio: apri   q: indietro{OFF}", flush=True)
                k = self.key()
                if k == "up":
                    at = (at - 1) % len(items)
                elif k == "down":
                    at = (at + 1) % len(items)
                elif k == "enter":
                    return at
                elif k == "back":
                    return None

    def confirm(self, title, text, yes="Sì"):
        return self.choose(title, [("No", ""), (yes, "")], text) == 1

    def ask(self, title, text, default="", check=None, path=False):
        """Una riga di testo; None con Ctrl+C. check restituisce il motivo per cui non va bene."""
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
        print(f"\n  {DIM}premi un tasto{OFF}", flush=True)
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
    """[(indirizzo, rete)]: prima quelli privati, per ultimi quelli raggiungibili da Internet."""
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
    """L'agent di questa configurazione risponde? Il token si manda solo a chi ha il nostro certificato."""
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
    """Il comando che apre la porta, se qui c'e' un firewall conosciuto."""
    where = os.environ.get("PATH", "") + ":/usr/sbin:/sbin"
    if shutil.which("ufw", path=where):
        return f"sudo ufw allow {port}/tcp"
    if shutil.which("firewall-cmd", path=where):
        return f"sudo firewall-cmd --permanent --add-port={port}/tcp && sudo firewall-cmd --reload"
    return None


def where(config):
    """Le reti da cui si entra, a parole. 127.0.0.1 serve solo a questo menu e all'app."""
    if "0.0.0.0" in config.listen:
        return "tutte le reti"
    return ", ".join(x for x in config.listen if x != "127.0.0.1") or "nessuna rete"


def folder_problem(value, config_path=None):
    if not value:
        return None
    p = Path(value).expanduser()
    if not p.is_absolute():
        return "Scrivi il percorso completo, che comincia con /"
    if not p.is_dir():
        return "Questa cartella non esiste"
    return why_closed(p, config_path) if os.access(p, os.R_OK | os.X_OK) else "Non hai il permesso di leggerla"


def port_problem(value):
    if not value.isdigit() or not 0 < int(value) < 65536:
        return "Scrivi un numero da 1 a 65535"
    return "Sotto 1024 serve root" if int(value) < 1024 and os.geteuid() else None


class Menu:
    def __init__(self, path=None, term=None, svc=None):
        self.path = Path(path or default_path())
        self.term = term or Term()
        self.service = svc or service.Linux(self.path)
        self.config = None
        self.state = None               # on | off | failed
        self.note = ""                  # esito dell'ultima azione

    # ------------------------------------------------------------ avvio
    def run(self):
        try:
            if self.path.exists():
                self.config = Config.load(self.path)
                market.migrate(self.config)
            elif not self.setup():
                return
            if self.main() != "exit" and install.package():
                print(f"\n  Per riaprire il menu: {install.command_name()}")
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
                self.note = f"Non riuscito. {e}"

    def refresh(self):
        on = self.service.wanted["on"]
        self.state = "off" if not on else "on" if answers(self.config) else "failed"

    def head(self):
        self.refresh()
        c = self.config
        text = {"on": f"Condiviso con chi ha il codice, su {where(c)}, porta {c.port}.",
                "off": "Spento: nessuno può entrare.",
                "failed": f"Non risponde. {self.reason()}"}[self.state]
        public = [a for a in c.listen if core.is_public(a)]
        if "0.0.0.0" in c.listen:
            public = [a for a, _ in addresses() if core.is_public(a)]
        if public:
            text += f"\nRaggiungibile da Internet: {', '.join(public)}. Chi ha il codice entra da ovunque."
        return c.name, "\n".join(filter(None, (f"{FACES[self.state]}  {text}", self.note)))

    def items(self):
        c = self.config
        active = loader.active(c)
        on = [m.info["name"] for m in market.ordered(c, loader.discover(self.path.parent)) if m.id in active]
        folders = c["shared_dirs"]
        w = self.service.wanted
        mine = install.package()
        rows = [("Spegni" if w["on"] else "Accendi", "la condivisione", self.toggle),
                ("Collega un dispositivo", "codice QR, indirizzo, token", self.connect),
                ("Cartelle", ", ".join(folders) or "nessuna condivisa", self.folders),
                ("Moduli", ", ".join(on) or "nessuno", self.modules),
                ("Rete, nome e porta", f"{where(c)}, porta {c.port}", self.network),
                ("Avvia con il server", "sì" if w["auto"] else "no", self.auto),
                ("Registro", "cosa ha scritto l'agent", self.log)]
        if mine:
            rows += [("Aggiorna", f"adesso {mine['version']}", self.update), ("Disinstalla", "", self.uninstall)]
        return [*rows, ("Esci", "l'agent resta come lo lasci", None)]

    def setup(self):
        """Prima volta: poche domande, poi acceso. Finche' non si arriva in fondo non si scrive nulla."""
        root = "\nSei root: l'agent avrà i permessi su tutto. Se puoi, esci e installalo da un utente normale." if self.service.root else ""
        name = self.term.ask("Come si chiama questo server?", "Il nome che vedrai nell'app." + root, socket.gethostname())
        listen = name and self.pick_network("Da dove si può raggiungere?")
        if not listen:
            return False
        folder = self.term.ask("Quale cartella vuoi condividere?",
                               "Si vede solo quello che scegli, in sola lettura finché non dici altro. "
                               "Lascia vuoto per nessuna: puoi aggiungerne dopo.", check=lambda v: folder_problem(v, self.path), path=True)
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
            self.note = f"Non acceso. {e}"
        return True

    # ------------------------------------------------------------ accensione
    def turn_on(self):
        self.term.wait("Si sta accendendo…")
        if not self.service.root and not self.service.extra()["linger"]:
            try:
                self.service.linger(True)       # altrimenti si fermerebbe quando esci dal server
            except service.Fail:
                self.note = ("Attenzione: l'agent si fermerà quando esci da questa sessione. Per evitarlo: "
                             f"sudo loginctl enable-linger {getpass.getuser()}")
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
        # Intanto dall'app possono averne accesi, spenti o installati.
        self.config.update({k: v for k, v in Config.load(self.path).items() if k == "modules"})
        self.config.update(changes)
        self.config.save()
        if self.service.wanted["on"]:
            self.term.wait("Riavvio l'agent…")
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
            why = [x for x in run.split("\n") if x.startswith(("Non posso", "Connessione cifrata non"))]
            if why:
                return why[-1]
            if "In ascolto" in run:
                break
        return "Guarda il registro."

    # ------------------------------------------------------------ pagine
    def connect(self):
        c = self.config
        if self.state != "on":
            return self.term.page("Collega un dispositivo", "Il codice compare quando la condivisione è accesa.")
        mine = [a for a in c.listen if a not in ("0.0.0.0", "127.0.0.1")] or [a for a, _ in addresses()]
        nets = dict(addresses())
        items = [(a, "da Internet" if core.is_public(a) else nets.get(a, "")) for a in mine]
        items.append(("Un altro indirizzo o nome", "se il server è dietro un router o ha un dominio"))
        i = self.term.choose("Collega un dispositivo", items, "Con quale indirizzo l'altro dispositivo raggiunge questo server?")
        if i is None:
            return
        host = mine[i] if i < len(mine) else self.term.ask("Indirizzo o nome", "Senza https:// e senza porta.",
                                                           check=lambda v: None if re.fullmatch(r"[\w.:-]+", v) else "Non è valido")
        if not host:
            return
        hint = firewall(c.port)
        self.term.page("Collega un dispositivo",
                       "Nell'app: Impostazioni > Modifica lista > Aggiungi un dispositivo. Inquadra il codice o inserisci i dati a mano. "
                       "Dà accesso a questo server: non condividerlo."
                       + (f"\nSe non si collega, apri la porta: {hint}" if hint else ""),
                       lambda: pairing.show(c, host))

    def add_folder(self, path):
        path = os.path.realpath(os.path.expanduser(path))
        base = os.path.basename(path) or "Disco"
        shared, name, i = self.config["shared_dirs"], base, 2
        while name in shared:
            name, i = f"{base} {i}", i + 1
        self.config["shared_dirs"] = {**shared, name: path}

    def folders(self):
        at = 0
        while True:
            shared, writable = self.config["shared_dirs"], self.config.get("writable_dirs") or []
            names = list(shared)
            items = [(n, f"{'si può modificare' if n in writable else 'sola lettura'}   {shared[n]}") for n in names]
            at = self.term.choose("Cartelle", [*items, ("Aggiungi una cartella", "")],
                                  "Si vedono solo queste. Scegline una per cambiarla.", min(at, len(items)))
            if at is None:
                return
            if at == len(names):
                path = self.term.ask("Aggiungi una cartella", "Percorso completo. Il tasto Tab lo completa.",
                                     check=lambda v: folder_problem(v, self.path), path=True)
                if path:
                    self.add_folder(path)
                    self.save()
                continue
            n = names[at]
            what = self.term.choose(n, [("Solo lettura" if n in writable else "Permetti di modificarla",
                                         "" if n in writable else "caricare, rinominare, eliminare"),
                                        ("Non condividerla più", "i file restano dove sono")], shared[n])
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
                    ("Marketplace", "altri moduli da installare"), ("Da una cartella o da un file zip", "uno tuo, o di altri"),
                    ("Installare a distanza", f"{'permesso' if remote else 'non permesso'} a chi è collegato")]
            at = self.term.choose("Moduli", rows, "Cosa può vedere e fare chi è collegato.", min(at, len(rows) - 1))
            if at is None:
                return
            extra = at - len(here)
            if extra < 0:
                self.module(here[at])
            elif extra == 0:
                self.marketplace()
            elif extra == 1:
                self.add_module()
            elif remote or self.term.confirm("Installare a distanza", "Chi ha il codice di questo server potrà installare e togliere i "
                                             "moduli del marketplace, senza passare da qui.", "Permetti"):
                self.save(remote_install=not remote)

    @staticmethod
    def word(m):
        return {"on": "acceso", "off": "spento", "error": "errore", "unsupported": "non adatto"}[m["state"]]

    def about(self, m):
        return "\n".join(filter(None, [m["error"] or m["why"], m["description"], m["details"], *(f"- {x}" for x in m["can"])]))

    def module(self, m):
        on = m["state"] in ("on", "error")
        if m["settings"] and m["state"] == "on":
            i = self.term.choose(m["name"], [("Imposta", "si decide solo da qui"), ("Spegni o disinstalla", "")], self.about(m))
            if i != 1:
                return self.settings(m) if i == 0 else None
        rows = [] if m["state"] == "unsupported" else [("Spegni" if on else "Accendi", "")]
        i = self.term.choose(m["name"], [*rows, ("Disinstalla", "")], self.about(m))
        if i is None:
            return
        if i < len(rows):
            if on or not m["custom"] or self.term.confirm(m["name"], custom.WARNING, "Accendi"):
                self.change(market.turn, m["id"], not on)
            return
        choices = [("No, torna indietro", ""), ("Disinstalla", "i suoi dati restano" if m["data"] else "")]
        if m["data"]:
            choices.append(("Disinstalla e cancella i dati", ""))
        sure = self.term.choose(f"Disinstallare {m['name']}?", choices, "Sparisce per tutti quelli che usano questo server.")
        if sure:
            self.change(market.remove, m["id"], sure == 2)

    def settings(self, m):
        """La pagina di impostazioni di un modulo: gli elenchi si scelgono, i campi si chiedono uno alla volta."""
        d, at = None, 0
        while True:
            try:
                r = loader.configure(Config.load(self.path), m["id"], d)
            except (loader.Bad, OSError) as e:
                self.term.page(m["name"], f"Non riuscito. {e}")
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
                return self.term.page("Marketplace", "Hai già installato tutto.")
            at = self.term.choose("Marketplace", [(m["name"], m["why"] or m["description"]) for m in found], at=min(at, len(found) - 1))
            if at is None:
                return None
            m = found[at]
            if m["why"]:
                self.term.page(m["name"], self.about(m))
            elif self.term.choose(m["name"], [("Installa", ""), ("Indietro", "")], self.about(m)) == 0:
                self.change(market.install, m["id"])

    def change(self, work, *args):
        """Un cambiamento ai moduli, e l'agent riparte con quello."""
        try:
            work(self.config, *args)
        except (loader.Bad, OSError) as e:
            return self.term.page("Moduli", f"Non riuscito. {e}")
        self.save()

    def pick_modules(self):
        """Prima volta: il profilo dei server, da cambiare se serve. None per tornare indietro."""
        found = [m for m in market.listing(self.config) if m["state"] != "unsupported"]
        on, at = set(market.profiles()["server"]["modules"]), 0
        while True:
            rows = [(f"[{'x' if m['id'] in on else ' '}] {m['name']}", m["description"]) for m in found]
            at = self.term.choose("Cosa vuoi installare?", [("Continua", ""), *rows],
                                  "Invio per mettere o togliere. Puoi cambiare idea quando vuoi, da Moduli.", at)
            if at is None:
                return None
            if at == 0:
                return [m["id"] for m in found if m["id"] in on]
            on ^= {found[at - 1]["id"]}

    def add_module(self):
        source = self.term.ask("Aggiungi un modulo", "Percorso della cartella o del file zip.", path=True)
        if source:
            try:
                note = custom.add(self.config, source)
            except (loader.Bad, OSError) as e:
                note = str(e)
            self.term.page("Moduli", note)

    def pick_network(self, title):
        found = addresses()
        items = [(a, f"solo da questa rete ({n})" if not core.is_public(a) else f"da Internet ({n})") for a, n in found]
        items.append(("Tutte le reti", "anche quelle che si aggiungono dopo"))
        i = self.term.choose(title, items, "Scegli la rete di casa o la VPN, se c'è: è la scelta più sicura.")
        if i is None:
            return None
        listen = ["0.0.0.0"] if i == len(found) else [found[i][0], "127.0.0.1"]
        public = [a for a, _ in found if core.is_public(a)] if i == len(found) else [a for a in listen if core.is_public(a)]
        if public and not self.term.confirm("Raggiungibile da Internet", f"Chiunque potrà bussare a {', '.join(public)}. La connessione "
                                            "è cifrata e senza codice non si entra, ma una VPN è più sicura.", "Va bene così"):
            return self.pick_network(title)
        return listen

    def network(self):
        at = 0
        while True:
            c = self.config
            at = self.term.choose("Rete, nome e porta", [("Rete", where(c)), ("Nome", c.name), ("Porta", str(c.port)),
                                                         ("Cambia codice di accesso", "se l'ha visto chi non doveva")], at=at or 0)
            if at is None:
                return
            if at == 0:
                listen = self.pick_network("Da dove si può raggiungere?")
                if listen:
                    self.save(listen=listen)
            elif at == 1:
                name = self.term.ask("Nome", "Il nome che vedi nell'app.", c.name)
                if name:
                    self.save(name=name)
            elif at == 2:
                port = self.term.ask("Porta", "Chi è già collegato dovrà cambiarla nell'app.", str(c.port), port_problem)
                if port and int(port) != c.port:
                    self.save(port=int(port))
            elif self.term.confirm("Cambiare il codice?", "Chi è già collegato non potrà più entrare finché non gli dai quello nuovo.",
                                   "Cambia"):
                self.save(token=secrets.token_urlsafe(32))

    def log(self):
        room = max(5, shutil.get_terminal_size().lines - 7)
        self.term.page("Registro", body=lambda: print(self.tail(room) or "  Ancora vuoto."))

    def update(self):
        self.term.wait("Cerco una versione nuova…")
        before = install.package()
        self.term.page("Aggiorna", install.update())
        if install.package() != before:         # questo menu e' ancora quello di prima
            os.execv(sys.executable, [sys.executable, str(install.launcher()), "--config", str(self.path)])

    def uninstall(self):
        i = self.term.choose("Disinstalla", [("No, torna indietro", ""), ("Sì, ma tieni la configurazione", "se lo rimetti ritrovi codice e cartelle"),
                                             ("Sì, togli tutto", "anche codice e certificato")],
                             "I dispositivi collegati non vedranno più questo server. Le cartelle condivise non si toccano.")
        if not i:
            return None
        install.remove(self.service, purge=i == 2)
        print("\n  Disinstallato." + ("" if i == 2 else f" La configurazione è in {self.path.parent}"))
        return "exit"
