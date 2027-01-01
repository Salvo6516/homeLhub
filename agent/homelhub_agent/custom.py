"""Modules of one's own: adding them from a folder or a zip, creating one. Those of the catalog: market.py."""
import json
import tempfile
import zipfile
from pathlib import Path

from . import market
from .i18n import local, t
from .loader import ID, Bad, active, read_info

WARNING = ("It is a program written by others, or by you: it can read and change everything you can on this "
           "device. Turn it on only if you know where it comes from.")
MAX_FILES, MAX_SIZE = 500, 20 << 20

EXAMPLE = '''"""{name}: {see}"""
import shutil

from homelhub_agent import ui

notes = []


def page():
    disk = shutil.disk_usage("/")
    return [
        ui.bar("{disk}", disk.used / disk.total * 100, f"{{disk.free >> 30}} {free}"),
        ui.title("{notes}"),
        ui.items([ui.item(n, buttons=[ui.button("{remove}", "remove", i, confirm="{sure}")])
                  for i, n in enumerate(notes)], empty="{empty}"),
        ui.field("text", "{new}"),
        ui.button("{add}", "add"),
    ]


def add(value, fields):
    text = fields.get("text", "").strip()
    if not text:
        raise ui.Problem("{write}")
    notes.append(text)
    return "{added}"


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
            raise Bad(t("The zip is too large to be a module"))
        z.extractall(dest)      # extractall removes .. and absolute paths by itself
    found = [p.parent for p in dest.rglob("module.json") if "__MACOSX" not in p.parts]
    if not found:
        raise Bad(t("module.json is missing in the zip"))
    top = min(found, key=lambda p: len(p.parts))
    return top


def add(config, source):
    """Copies the module. A new one stays off; one already on stays on."""
    source = Path(source).expanduser()
    if not source.exists():
        raise Bad(t("Cannot find {source}", source=source))
    with tempfile.TemporaryDirectory() as tmp:
        if not source.is_dir():
            if not zipfile.is_zipfile(source):
                raise Bad(t("A folder or a zip file is needed"))
            source = _unzip(source, Path(tmp))
        info = read_info(source)
        _free(info["id"])
        before = market.place(source, config, mark=False)[1]
    if info["id"] in active(config):
        return t("{name} updated. Restart the agent to use it.", name=local(info, "name"))
    return t("{name} updated, off. To turn it on:  homelhub-agent enable {id}" if before else
             "{name} added, off. To turn it on:  homelhub-agent enable {id}", name=local(info, "name"), id=info["id"])


def _free(module):
    if module in market.ids():
        raise Bad(t("\"{module}\" is the name of a module of the catalog: choose another one", module=module))


def new(config, module):
    if not ID.fullmatch(module):
        raise Bad(t("The id must have from 2 to 31 lowercase letters, digits or _"))
    _free(module)
    dest = config.path.parent / "modules" / module
    if dest.exists():
        raise Bad(t("Already exists: {dest}", dest=dest))
    dest.mkdir(mode=0o700, parents=True)
    name = module.replace("_", " ").capitalize()
    (dest / "module.json").write_text(json.dumps(
        {"id": module, "name": name, "version": "1.0.0", "description": t("An example to start from"),
         "systems": ["linux", "windows"]}, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    (dest / "module.py").write_text(EXAMPLE.format(
        name=name, see=t("see \"Creating a module\" in the HomeLhub README"), disk=t("Disk"), free=t("GB free"), notes=t("Notes"),
        remove=t("Remove"), sure=t("Remove this note?"), empty=t("None yet."), new=t("New note"), add=t("Add"),
        write=t("Write something"), added=t("Added")), encoding="utf-8")
    return (t("Created in {dest}\n"
              "Edit module.py, then turn it on:  homelhub-agent enable {module}\n"
              "After every change restart the agent:  homelhub-agent service resume", dest=dest, module=module))

