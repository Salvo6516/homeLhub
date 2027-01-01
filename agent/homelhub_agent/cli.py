"""The `homelhub-agent` command: python -m homelhub_agent <command>"""
import argparse
import ipaddress
import json
import secrets
import sys
from pathlib import Path

from . import VERSION, core, custom, loader, logfile, market, pairing
from .i18n import LANGUAGES, t, use
from .config import TLS_MODES, Config, default_path, why_closed
from .system import SYSTEM


def restart():
    return t("Restart the agent to apply it (with the service: service resume).")


def run(config):
    print(f"HomeLhub agent {VERSION}, configuration: {config.path}", flush=True)
    modules = loader.load(config)
    agent = core.Agent(config, modules)
    print("Modules on: " + (", ".join(m.id for m in modules if m.state == "on") or "none"))
    if config.listen == ["127.0.0.1"]:
        print("Listening only to this device: choose the address with  config listen ADDRESS")
    warn_public(config.listen)
    core.serve(agent)


def warn_public(hosts):
    for h in hosts:
        if core.is_public(h):
            print(f"WARNING: {h} is a public address: the agent will be reachable from the Internet.")


def modules(config, as_json=False):
    found = market.listing(config)
    if as_json:
        return print(json.dumps({"modules": found, "profiles": market.profiles(), "profile": market.profile(config)}))
    for title, here in ((t("Installed"), True), (t("In the catalog"), False)):
        print(title)
        for m in found:
            if m["installed"] == here:
                state = {"on": t("on"), "off": t("off") if here else "", "error": t("error"), "unsupported": t("not suitable")}[m["state"]]
                print(f"  {m['id']:15} {state:12} {m['error'] or m['why'] or m['description'] or ''}")


def switch(config, module, on):
    known = {m.id: m for m in loader.discover(config.path.parent)}
    if module not in known:
        raise SystemExit(t("{module} is not installed. To install it:  homelhub-agent install {module}", module=module) if module in market.ids()
                         else t("Unknown module: {module}. Installed: {names}", module=module, names=', '.join(known) or t("none")))
    if on and known[module].why:
        raise SystemExit(f"{module}: {known[module].why}")
    if on and known[module].broken:
        raise SystemExit(f"{module}: {known[module].error}")
    market.turn(config, module, on)
    print(t("{module}: on. {restart}" if on else "{module}: off. {restart}", module=module, restart=restart()))


def show(config):
    print(t("File:       {path}\n"
            "Name:       {name}\n"
            "Addresses:  {listen}\n"
            "Port:       {port}\n"
            "Encryption: {tls}\n"
            "Install modules remotely: {remote}\n"
            "Folders:", path=config.path, name=config.name, listen=", ".join(config.listen), port=config.port,
            tls=config.tls, remote=t("yes") if config.get("remote_install") is True else t("no")))
    for k, v in config["shared_dirs"].items():
        print(f"  {k}: {v}", t("(can be changed)") if k in (config.get("writable_dirs") or []) else "")


def configure(config, key, values):
    if key == "new-token":
        config["token"] = secrets.token_urlsafe(32)
        config.save()
        print(t("New token: the old one will no longer work. {restart} Then update the token in the app: the qr command.",
                restart=restart()))
        return
    if not key:
        return show(config)
    if not values:
        raise SystemExit(t("Missing value: config {key} VALUE", key=key))
    if key == "listen":
        try:
            config["listen"] = [str(ipaddress.ip_address(v)) for v in values]
        except ValueError as e:
            raise SystemExit(t("Invalid address: {e}", e=e))
        warn_public(values)
        if "0.0.0.0" in values or "::" in values:
            print(t("The agent will answer on all the networks this device is connected to."))
    elif key == "port":
        if not values[0].isdigit() or not 0 < int(values[0]) < 65536:
            raise SystemExit(t("Invalid port"))
        config["port"] = int(values[0])
    elif key == "tls":
        if values[0] not in TLS_MODES:
            raise SystemExit(t("Possible values: {values}", values=', '.join(TLS_MODES)))
        config["tls"] = values[0]
    elif key == "remote-install":
        if values[0] not in ("on", "off"):
            raise SystemExit(t("Possible values: on, off"))
        config["remote_install"] = values[0] == "on"
    else:
        config["name"] = " ".join(values)
    config.save()
    print(t("Saved. {restart}", restart=restart()))


def settings(config, module, action, values, raw):
    """raw: the request of the app. By hand instead:  settings commands add name=Backup run=/path/to/script"""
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
            print(t("  {label}:  settings {module} {action} field=value", label=b['label'], module=module, action=b['action']))


def main(argv=None):
    given = sys.argv[1:] if argv is None else argv
    first = argparse.ArgumentParser(add_help=False)     # the language first: the help has to be translated too
    first.add_argument("--lang", choices=list(LANGUAGES))
    lang = first.parse_known_args([a for a in given if a not in ("-h", "--help")])[0].lang
    use(lang or ("en" if "run" in given else None))
    ap = argparse.ArgumentParser(prog="homelhub-agent", description=t("HomeLhub agent"))
    ap.add_argument("--config", help=t("configuration file"))
    ap.add_argument("--lang", choices=list(LANGUAGES), help=t("language of the texts; without it, the one of the terminal"))
    ap.add_argument("--version", action="version", version=VERSION)
    sub = ap.add_subparsers(dest="cmd", metavar=t("command"), help=t("without a command it opens the menu (Linux)"))
    p = sub.add_parser("run", help=t("starts the agent"))
    p.add_argument("--host", action="append", help=t("address to listen on, in place of the configured one"))
    p.add_argument("--port", type=int)
    p.add_argument("--name")
    p.add_argument("--log", action="store_true", help=t("writes to agent.log, next to the configuration"))
    p.add_argument("--supervise", action="store_true", help=t("starts it again if it stops (where there is no systemd)"))
    p = sub.add_parser("update", help=t("updates the package for servers"))
    p.add_argument("file", nargs="?", help=t(
        "a homelhub-agent.pyz already copied here; if missing, the latest published version"))
    p = sub.add_parser("uninstall", help=t("uninstalls the package for servers"))
    p.add_argument("--purge", action="store_true", help=t("removes configuration, token and certificate too"))
    p = sub.add_parser("service", help=t("switching on and automatic start: status, start, stop, auto, linger..."))
    p.add_argument("action")
    p.add_argument("value", nargs="?", choices=["on", "off"])
    p = sub.add_parser("qr", help=t("shows address, token, fingerprint and QR code for the app"))
    p.add_argument("--host", help=t("address to write in the code"))
    p.add_argument("--port", type=int)
    p.add_argument("--name")
    p.add_argument("--text", action="store_true", help=t("without the QR code"))
    p = sub.add_parser("modules", help=t("the installed modules and the ones that can be installed"))
    p.add_argument("--json", action="store_true", help=t("with all the details, for the app"))
    sub.add_parser("install", help=t("installs a module of the catalog")).add_argument("module")
    p = sub.add_parser("setup", help=t("installs the modules of a profile: phone, pc, server"))
    p.add_argument("profile")
    p.add_argument("modules", nargs="*", metavar=t("module"), help=t("in place of those of the profile"))
    p.add_argument("--none", action="store_true", help=t("no module"))
    for name, text in (("enable", t("turns a module on")), ("disable", t("turns a module off"))):
        sub.add_parser(name, help=text).add_argument("module")
    p = sub.add_parser("add", help=t("adds or updates a module of your own, from a folder or a zip file"))
    p.add_argument("source")
    p = sub.add_parser("remove", help=t("uninstalls a module"))
    p.add_argument("module")
    p.add_argument("--data", action="store_true", help=t("deletes its data too"))
    p = sub.add_parser("new", help=t("creates an example module to start from"))
    p.add_argument("module", help=t("the id: lowercase letters, digits and _"))
    p = sub.add_parser("settings", help=t("what a module lets you decide only from here, for example your own commands"))
    p.add_argument("module")
    p.add_argument("action", nargs="?")
    p.add_argument("values", nargs="*", metavar=t("field=value"))
    p.add_argument("--json", help=argparse.SUPPRESS)
    sub.add_parser("check-folder", help=t("tells whether a folder can be shared")).add_argument("folder")
    p = sub.add_parser("config", help=t("shows or changes the configuration"))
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
            kept = "" if args.purge else t("The configuration, with the token, is still there: --purge removes that too.")
            return print(t("Uninstalled."), kept)
        except (service.Fail, OSError) as e:
            raise SystemExit(str(e))
    if args.cmd == "service":
        from . import service
        return service.main(args.config, args.action, args.value)
    if args.cmd == "run" and args.supervise:
        from . import service
        return service.supervise([*service.PYTHON, *(a for a in given if a != "--supervise")])
    if args.cmd == "run" and args.log:
        logfile.redirect((args.config and Path(args.config) or default_path()).parent)
    config = Config.load(args.config)
    if args.cmd in ("run", "qr"):       # they apply only this time
        if args.host:
            config["listen"] = args.host if args.cmd == "run" else [args.host]
        config.update({k: v for k, v in (("port", args.port), ("name", args.name)) if v})
    do = {"add": lambda: custom.add(config, args.source), "new": lambda: custom.new(config, args.module),
          "install": lambda: f"{market.install(config, args.module)}. {restart()}",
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
            raise SystemExit(t("Failed. {e}", e=e))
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
