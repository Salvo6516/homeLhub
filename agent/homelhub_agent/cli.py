"""Comando `homelhub-agent`: python -m homelhub_agent <comando>"""
import argparse
import ipaddress
import secrets
import sys
from pathlib import Path

from . import VERSION, core, loader, logfile, pairing
from .config import TLS_MODES, Config, default_path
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


def modules(config):
    active = loader.active(config)
    for m in loader.discover():
        state = "non adatto a questo sistema" if m.state == "unsupported" else "attivo" if m.id in active else "spento"
        print(f"{m.id:15} {state:28} {m.info['description']}")


def switch(config, module, on):
    known = {m.id: m for m in loader.discover()}
    if module not in known:
        raise SystemExit(f"Modulo sconosciuto: {module}. Disponibili: {', '.join(known)}")
    if on and known[module].state == "unsupported":
        raise SystemExit(f"{module} non funziona su questo sistema")
    config["modules"] = [i for i in loader.active(config) if i != module] + ([module] if on else [])
    config.save()
    print(f"{module}: {'attivo' if on else 'spento'}. {RESTART}")


def show(config):
    print(f"File:      {config.path}\nNome:      {config.name}\nIndirizzi: {', '.join(config.listen)}\n"
          f"Porta:     {config.port}\nCifratura: {config.tls}\nCartelle:")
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
    else:
        config["name"] = " ".join(values)
    config.save()
    print(f"Salvato. {RESTART}")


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
    sub.add_parser("modules", help="elenco dei moduli")
    for name, text in (("enable", "attiva un modulo"), ("disable", "spegne un modulo")):
        sub.add_parser(name, help=text).add_argument("module")
    p = sub.add_parser("config", help="mostra o cambia la configurazione")
    p.add_argument("key", nargs="?", choices=["listen", "port", "name", "tls", "new-token"])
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
    if args.cmd == "run":
        run(config)
    elif args.cmd == "qr":
        pairing.show(config, args.host, qr=not args.text)
    elif args.cmd == "modules":
        modules(config)
    elif args.cmd == "config":
        configure(config, args.key, args.values)
    else:
        switch(config, args.module, args.cmd == "enable")
