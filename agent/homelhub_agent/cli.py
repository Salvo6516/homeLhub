"""Comando `homelhub-agent`: python -m homelhub_agent <comando>"""
import argparse
import ipaddress
import json
import secrets
import sys
from pathlib import Path

from . import VERSION, core, custom, loader, logfile, market, pairing
from .config import TLS_MODES, Config, default_path, why_closed
from .system import SYSTEM

RESTART = "Riavvia l'agent per applicarlo (con il servizio: service resume)."


def run(config):
    print(f"Agent HomeLhub {VERSION}, configurazione: {config.path}", flush=True)
    modules = loader.load(config)
    agent = core.Agent(config, modules)
    print("Moduli attivi: " + (", ".join(m.id for m in modules if m.state == "on") or "nessuno"))
    if config.listen == ["127.0.0.1"]:
        print("Ascolto solo da questo dispositivo: scegli l'indirizzo con  config listen INDIRIZZO")
    warn_public(config.listen)
    core.serve(agent)


def warn_public(hosts):
    for h in hosts:
        if core.is_public(h):
            print(f"ATTENZIONE: {h} e' un indirizzo pubblico: l'agent sara' raggiungibile da Internet.")


def modules(config, as_json=False):
    found = market.listing(config)
    if as_json:
        return print(json.dumps({"modules": found, "profiles": market.profiles(), "profile": market.profile(config)}))
    for title, here in (("Installati", True), ("Nel catalogo", False)):
        print(title)
        for m in found:
            if m["installed"] == here:
                state = {"on": "acceso", "off": "spento" if here else "", "error": "errore", "unsupported": "non adatto"}[m["state"]]
                print(f"  {m['id']:15} {state:12} {m['error'] or m['why'] or m['description'] or ''}")


def switch(config, module, on):
    known = {m.id: m for m in loader.discover(config.path.parent)}
    if module not in known:
        raise SystemExit(f"{module} non è installato. Per installarlo:  homelhub-agent install {module}" if module in market.ids()
                         else f"Modulo sconosciuto: {module}. Installati: {', '.join(known) or 'nessuno'}")
    if on and known[module].why:
        raise SystemExit(f"{module}: {known[module].why}")
    if on and known[module].broken:
        raise SystemExit(f"{module}: {known[module].error}")
    market.turn(config, module, on)
    print(f"{module}: {'acceso' if on else 'spento'}. {RESTART}")


def show(config):
    print(f"File:      {config.path}\nNome:      {config.name}\nIndirizzi: {', '.join(config.listen)}\n"
          f"Porta:     {config.port}\nCifratura: {config.tls}\n"
          f"Installare moduli a distanza: {'sì' if config.get('remote_install') is True else 'no'}\nCartelle:")
    for k, v in config["shared_dirs"].items():
        print(f"  {k}: {v}{' (modificabile)' if k in (config.get('writable_dirs') or []) else ''}")


def configure(config, key, values):
    if key == "new-token":
        config["token"] = secrets.token_urlsafe(32)
        config.save()
        print(f"Token nuovo: quello vecchio non funzionera' piu'. {RESTART} Poi aggiorna il token nell'app: comando qr.")
        return
    if not key:
        return show(config)
    if not values:
        raise SystemExit(f"Manca il valore: config {key} VALORE")
    if key == "listen":
        try:
            config["listen"] = [str(ipaddress.ip_address(v)) for v in values]
        except ValueError as e:
            raise SystemExit(f"Indirizzo non valido: {e}")
        warn_public(values)
        if "0.0.0.0" in values or "::" in values:
            print("L'agent rispondera' su tutte le reti a cui e' collegato questo dispositivo.")
    elif key == "port":
        if not values[0].isdigit() or not 0 < int(values[0]) < 65536:
            raise SystemExit("Porta non valida")
        config["port"] = int(values[0])
    elif key == "tls":
        if values[0] not in TLS_MODES:
            raise SystemExit(f"Valori possibili: {', '.join(TLS_MODES)}")
        config["tls"] = values[0]
    elif key == "remote-install":
        if values[0] not in ("on", "off"):
            raise SystemExit("Valori possibili: on, off")
        config["remote_install"] = values[0] == "on"
    else:
        config["name"] = " ".join(values)
    config.save()
    print(f"Salvato. {RESTART}")


def settings(config, module, action, values, raw):
    """raw: la richiesta dell'app. A mano invece:  settings commands add name=Backup run=/percorso/script"""
    if raw is not None:
        return print(json.dumps(loader.configure(config, module, json.loads(raw)), ensure_ascii=False))
    d = None
    if action:
        fields = dict(v.split("=", 1) for v in values if "=" in v)
        d = {"action": action, "value": next((v for v in values if "=" not in v), None), "fields": fields}
    r = loader.configure(config, module, d)
    if r["message"]:
        print(r["message"])
    for b in r["page"]["blocks"]:
        if b["type"] == "list":
            for i in b["items"]:
                print(f"  {i['title']}: {i.get('detail') or ''}")
                for x in i.get("buttons", []):
                    print(f"      {x['label']}:  settings {module} {x['action']} {x.get('value', '')}")
            if not b["items"]:
                print(f"  {b.get('empty') or ''}")
        elif b["type"] in ("title", "text"):
            print(b["text"])
        elif b["type"] == "field":
            print(f"  {b['id']}=  {b['label']}")
        elif b["type"] == "button":
            print(f"  {b['label']}:  settings {module} {b['action']} campo=valore")


def main(argv=None):
    ap = argparse.ArgumentParser(prog="homelhub-agent", description="Agent di HomeLhub")
    ap.add_argument("--config", help="file di configurazione")
    ap.add_argument("--version", action="version", version=VERSION)
    sub = ap.add_subparsers(dest="cmd", metavar="comando", help="senza comando apre il menu (Linux)")
    p = sub.add_parser("run", help="avvia l'agent")
    p.add_argument("--host", action="append", help="indirizzo su cui ascoltare, al posto di quello configurato")
    p.add_argument("--port", type=int)
    p.add_argument("--name")
    p.add_argument("--log", action="store_true", help="scrive in agent.log, accanto alla configurazione")
    p.add_argument("--supervise", action="store_true", help="lo rilancia se si ferma (dove non c'e' systemd)")
    p = sub.add_parser("update", help="aggiorna il pacchetto per i server")
    p.add_argument("file", nargs="?", help="un homelhub-agent.pyz gia' copiato qui; se manca, l'ultima versione pubblicata")
    p = sub.add_parser("uninstall", help="disinstalla il pacchetto per i server")
    p.add_argument("--purge", action="store_true", help="toglie anche configurazione, token e certificato")
    p = sub.add_parser("service", help="accensione e avvio automatico: status, start, stop, auto, linger...")
    p.add_argument("action")
    p.add_argument("value", nargs="?", choices=["on", "off"])
    p = sub.add_parser("qr", help="mostra indirizzo, token, impronta e codice QR per l'app")
    p.add_argument("--host", help="indirizzo da scrivere nel codice")
    p.add_argument("--port", type=int)
    p.add_argument("--name")
    p.add_argument("--text", action="store_true", help="senza codice QR")
    p = sub.add_parser("modules", help="i moduli installati e quelli che si possono installare")
    p.add_argument("--json", action="store_true", help="con tutti i dettagli, per l'app")
    sub.add_parser("install", help="installa un modulo del catalogo").add_argument("module")
    p = sub.add_parser("setup", help="installa i moduli di un profilo: phone, pc, server")
    p.add_argument("profile")
    p.add_argument("modules", nargs="*", metavar="modulo", help="al posto di quelli del profilo")
    p.add_argument("--none", action="store_true", help="nessun modulo")
    for name, text in (("enable", "attiva un modulo"), ("disable", "spegne un modulo")):
        sub.add_parser(name, help=text).add_argument("module")
    p = sub.add_parser("add", help="aggiunge o aggiorna un modulo proprio, da una cartella o da un file zip")
    p.add_argument("source")
    p = sub.add_parser("remove", help="disinstalla un modulo")
    p.add_argument("module")
    p.add_argument("--data", action="store_true", help="cancella anche i suoi dati")
    p = sub.add_parser("new", help="crea un modulo di esempio da cui partire")
    p.add_argument("module", help="l'id: lettere minuscole, numeri e _")
    p = sub.add_parser("settings", help="cio' che un modulo lascia decidere solo da qui, per esempio i comandi propri")
    p.add_argument("module")
    p.add_argument("action", nargs="?")
    p.add_argument("values", nargs="*", metavar="campo=valore")
    p.add_argument("--json", help=argparse.SUPPRESS)
    sub.add_parser("check-folder", help="dice se una cartella si puo' condividere").add_argument("folder")
    p = sub.add_parser("config", help="mostra o cambia la configurazione")
    p.add_argument("key", nargs="?", choices=["listen", "port", "name", "tls", "remote-install", "new-token"])
    p.add_argument("values", nargs="*")
    args = ap.parse_args(argv)

    if not args.cmd:
        if SYSTEM != "linux" or not sys.stdin.isatty() or not sys.stdout.isatty():
            ap.print_help()
            raise SystemExit(2)
        from . import tui
        return tui.Menu(args.config).run()
    if args.cmd in ("update", "uninstall"):
        from . import install, service
        try:
            if args.cmd == "update":
                return print(install.update(args.file))
            install.remove(service.Linux(args.config), args.purge)
            return print("Disinstallato." + ("" if args.purge else " La configurazione, con il token, e' rimasta: --purge toglie anche quella."))
        except (service.Fail, OSError) as e:
            raise SystemExit(str(e))
    if args.cmd == "service":
        from . import service
        return service.main(args.config, args.action, args.value)
    if args.cmd == "run" and args.supervise:
        from . import service
        given = sys.argv[1:] if argv is None else argv
        return service.supervise([*service.PYTHON, *(a for a in given if a != "--supervise")])
    if args.cmd == "run" and args.log:
        logfile.redirect((args.config and Path(args.config) or default_path()).parent)
    config = Config.load(args.config)
    if args.cmd in ("run", "qr"):       # valgono solo per questa volta
        if args.host:
            config["listen"] = args.host if args.cmd == "run" else [args.host]
        config.update({k: v for k, v in (("port", args.port), ("name", args.name)) if v})
    do = {"add": lambda: custom.add(config, args.source), "new": lambda: custom.new(config, args.module),
          "install": lambda: f"{market.install(config, args.module)}. {RESTART}",
          "remove": lambda: market.remove(config, args.module, args.data),
          "settings": lambda: settings(config, args.module, args.action, args.values, args.json),
          "setup": lambda: market.setup(config, args.profile, [] if args.none else args.modules or None)}
    if args.cmd in do or args.cmd in ("modules", "enable", "disable"):
        market.migrate(config)
    if args.cmd in do:
        try:
            said = do[args.cmd]()
            return None if said is None else print(said)
        except (loader.Bad, OSError) as e:
            raise SystemExit(f"Non riuscito. {e}")
    if args.cmd == "run":
        run(config)
    elif args.cmd == "qr":
        pairing.show(config, args.host, qr=not args.text)
    elif args.cmd == "modules":
        modules(config, args.json)
    elif args.cmd == "config":
        configure(config, args.key, args.values)
    elif args.cmd == "check-folder":
        if why := why_closed(args.folder, config.path):
            raise SystemExit(why)
    else:
        switch(config, args.module, args.cmd == "enable")
