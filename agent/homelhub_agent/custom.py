"""I moduli propri: aggiungerli da una cartella o da uno zip, crearne uno. Quelli del catalogo: market.py."""
import json
import tempfile
import zipfile
from pathlib import Path

from . import market
from .loader import ID, Bad, active, read_info

WARNING = ("È un programma scritto da altri, o da te: può leggere e modificare tutto ciò che puoi tu su questo dispositivo. "
           "Accendilo solo se sai da dove viene.")
MAX_FILES, MAX_SIZE = 500, 20 << 20

EXAMPLE = '''"""{name}: vedi "Creare un modulo" nel README di HomeLhub"""
import shutil

from homelhub_agent import ui

notes = []


def page():
    disk = shutil.disk_usage("/")
    return [
        ui.bar("Disco", disk.used / disk.total * 100, f"{{disk.free >> 30}} GB liberi"),
        ui.title("Appunti"),
        ui.items([ui.item(n, buttons=[ui.button("Togli", "remove", i, confirm="Togliere questo appunto?")])
                  for i, n in enumerate(notes)], empty="Ancora nessuno."),
        ui.field("text", "Nuovo appunto"),
        ui.button("Aggiungi", "add"),
    ]


def add(value, fields):
    text = fields.get("text", "").strip()
    if not text:
        raise ui.Problem("Scrivi qualcosa")
    notes.append(text)
    return "Aggiunto"


def remove(value, fields):
    if value in range(len(notes)):
        notes.pop(value)


def setup(ctx):
    ctx.page(page, refresh=5)
    ctx.action("add", add)
    ctx.action("remove", remove)
'''


def _unzip(file, dest):
    with zipfile.ZipFile(file) as z:
        entries = [i for i in z.infolist() if not i.is_dir()]
        if len(entries) > MAX_FILES or sum(i.file_size for i in entries) > MAX_SIZE:
            raise Bad("Lo zip e' troppo grande per essere un modulo")
        z.extractall(dest)      # extractall toglie da solo .. e i percorsi assoluti
    found = [p.parent for p in dest.rglob("module.json") if "__MACOSX" not in p.parts]
    if not found:
        raise Bad("Nello zip manca module.json")
    top = min(found, key=lambda p: len(p.parts))
    return top


def add(config, source):
    """Copia il modulo. Uno nuovo resta spento; uno gia' acceso resta acceso."""
    source = Path(source).expanduser()
    if not source.exists():
        raise Bad(f"Non trovo {source}")
    with tempfile.TemporaryDirectory() as tmp:
        if not source.is_dir():
            if not zipfile.is_zipfile(source):
                raise Bad("Serve una cartella o un file zip")
            source = _unzip(source, Path(tmp))
        info = read_info(source)
        _free(info["id"])
        before = market.place(source, config, mark=False)[1]
    if info["id"] in active(config):
        return f"{info['name']} aggiornato. Riavvia l'agent per usarlo."
    return f"{info['name']} {'aggiornato' if before else 'aggiunto'}, spento. Per accenderlo:  homelhub-agent enable {info['id']}"


def _free(module):
    if module in market.ids():
        raise Bad(f"\"{module}\" è il nome di un modulo del catalogo: scegline un altro")


def new(config, module):
    if not ID.fullmatch(module):
        raise Bad("L'id deve avere da 2 a 31 lettere minuscole, numeri o _")
    _free(module)
    dest = config.path.parent / "modules" / module
    if dest.exists():
        raise Bad(f"Esiste già: {dest}")
    dest.mkdir(mode=0o700, parents=True)
    name = module.replace("_", " ").capitalize()
    (dest / "module.json").write_text(json.dumps(
        {"id": module, "name": name, "version": "1.0.0", "description": "Un esempio da cui partire",
         "systems": ["linux", "windows"]}, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    (dest / "module.py").write_text(EXAMPLE.format(name=name), encoding="utf-8")
    return (f"Creato in {dest}\nModifica module.py, poi accendilo:  homelhub-agent enable {module}\n"
            "Dopo ogni modifica riavvia l'agent:  homelhub-agent service resume")

