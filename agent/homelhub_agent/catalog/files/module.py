"""Le cartelle condivise della configurazione: nessun percorso puo' uscirne, nemmeno con .. o un collegamento."""
import errno
import os
import tempfile
from pathlib import Path

from homelhub_agent import ui
from homelhub_agent.config import why_closed
from homelhub_agent.core import Data, File, HttpError
from . import fileops as ops

CFG = None


def missing_dirs():
    return [(k, v) for k, v in CFG["shared_dirs"].items() if not Path(v).expanduser().is_dir()]


def resolve(root, rel=""):
    """Ritorna (cartella_base, percorso_reale) oppure solleva 404/403."""
    return ops.resolve(CFG, root, rel)


def list_dir(root, rel=""):
    base, d = resolve(root, rel)
    if not d.is_dir():
        raise HttpError(404, "Non e' una cartella")
    items = []
    try:
        for e in os.scandir(d):
            if e.name.casefold() == ops.TRASH:
                continue
            try:
                st = e.stat()
                is_dir = e.is_dir()
            except OSError:
                continue
            items.append({"name": e.name, "is_dir": is_dir,
                          "size": None if is_dir else st.st_size, "modified": st.st_mtime})
    except PermissionError:
        raise HttpError(403, "Permesso negato dal sistema operativo")
    items.sort(key=lambda i: (not i["is_dir"], i["name"].lower()))
    return {"path": "" if d == base else d.relative_to(base).as_posix(), "items": items}


def download(root, rel):
    _, f = resolve(root, rel)
    if not f.is_file():
        raise HttpError(404, "File non trovato")
    return File(f)


def make_dir(root, rel, name):
    """Crea una cartella per il caricamento di cartelle intere. Se esiste gia' va bene cosi'."""
    ops.require_write(CFG, root)
    _, d = resolve(root, rel)
    dname = Path(name.replace("\\", "/")).name
    if not d.is_dir() or dname in ("", ".", "..", ops.TRASH):
        raise HttpError(400, "Cartella o nome non valido")
    _, dest = resolve(root, (Path(rel.lstrip("/\\")) / dname).as_posix())   # un symlink non porta fuori
    try:
        dest.mkdir(exist_ok=True)
    except FileExistsError:
        raise HttpError(409, "Esiste gia' un file con questo nome")
    except PermissionError:
        raise HttpError(403, "Permesso di scrittura negato dal sistema operativo")
    except OSError:
        raise HttpError(400, "Nome di cartella non valido su questo sistema")
    return {"name": dname}


def upload(req):
    """Il corpo della richiesta e' il file grezzo."""
    root, rel = req.get("root"), req.get("path")
    fname = Path(req.get("name").replace("\\", "/")).name
    if "Content-Length" not in req.headers:
        raise HttpError(411, "Serve Content-Length")
    if req.length > int(CFG.get("max_upload_mb", 500)) * 1024 * 1024:
        raise HttpError(413, "File troppo grande")
    ops.require_write(CFG, root)
    _, d = resolve(root, rel)
    if not d.is_dir() or fname.casefold() in ("", ".", "..", ops.TRASH):
        raise HttpError(400, "Cartella o nome file non valido")
    dest = d / fname
    if dest.exists() and req.get("overwrite").lower() != "true":
        raise HttpError(409, "Esiste gia' un file con questo nome")
    try:
        fd, tmp = tempfile.mkstemp(dir=d, suffix=".part")
    except PermissionError:
        raise HttpError(403, "Permesso di scrittura negato dal sistema operativo")
    try:
        with os.fdopen(fd, "wb") as out:
            while req.left:
                chunk = req.read(65536)
                if not chunk:
                    raise ConnectionResetError("Caricamento interrotto")
                out.write(chunk)
        os.replace(tmp, dest)
    except BaseException as e:
        Path(tmp).unlink(missing_ok=True)
        if isinstance(e, OSError) and e.errno == errno.ENOSPC:
            raise HttpError(507, "Spazio esaurito sul dispositivo")
        raise
    return {"name": fname, "size": req.length}


def setup(ctx):
    ctx.page([ui.files()])
    global CFG
    CFG = ctx.config
    for name, path in missing_dirs():
        print(f"ATTENZIONE: la cartella condivisa '{name}' non esiste ({path})")
    for name, path in CFG["shared_dirs"].items():
        if why := why_closed(path, CFG.path):
            print(f"ATTENZIONE: la cartella condivisa '{name}' resta chiusa ({path}). {why}")
    for (method, path), fn in ops.ROUTES.items():
        ctx.routes[method, path] = lambda req, fn=fn: fn(CFG, req.query)
    ctx.get("/roots", lambda req: ops.roots(CFG))
    ctx.get("/list", lambda req: list_dir(req.get("root"), req.get("path")))
    ctx.get("/thumb", lambda req: Data(ops.thumb(CFG, req.get("root"), req.get("path")), "image/jpeg"))
    ctx.get("/download", lambda req: download(req.get("root"), req.get("path")))
    ctx.put("/upload", upload)
    ctx.post("/mkdir", lambda req: make_dir(req.get("root"), req.get("path"), req.get("name")))
