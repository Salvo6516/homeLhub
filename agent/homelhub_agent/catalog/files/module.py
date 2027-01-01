"""The shared folders of the configuration: no path can leave them, not even with .. or a link."""
import errno
import os
import tempfile
from pathlib import Path

from homelhub_agent import ui
from homelhub_agent.config import why_closed
from homelhub_agent.core import Data, File, HttpError
from homelhub_agent.i18n import t
from . import fileops as ops

CFG = None


def missing_dirs():
    return [(k, v) for k, v in CFG["shared_dirs"].items() if not Path(v).expanduser().is_dir()]


def resolve(root, rel=""):
    """Returns (base_folder, real_path) or raises 404/403."""
    return ops.resolve(CFG, root, rel)


def list_dir(root, rel=""):
    base, d = resolve(root, rel)
    if not d.is_dir():
        raise HttpError(404, t("It is not a folder"))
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
        raise HttpError(403, t("Permission denied by the operating system"))
    items.sort(key=lambda i: (not i["is_dir"], i["name"].lower()))
    return {"path": "" if d == base else d.relative_to(base).as_posix(), "items": items}


def download(root, rel):
    _, f = resolve(root, rel)
    if not f.is_file():
        raise HttpError(404, t("File not found"))
    return File(f)


def make_dir(root, rel, name):
    """Creates a folder for uploading whole folders. If it already exists that is fine."""
    ops.require_write(CFG, root)
    _, d = resolve(root, rel)
    dname = Path(name.replace("\\", "/")).name
    if not d.is_dir() or dname in ("", ".", "..", ops.TRASH):
        raise HttpError(400, t("Invalid folder or name"))
    _, dest = resolve(root, (Path(rel.lstrip("/\\")) / dname).as_posix())   # a symlink does not lead out
    try:
        dest.mkdir(exist_ok=True)
    except FileExistsError:
        raise HttpError(409, t("A file with this name already exists"))
    except PermissionError:
        raise HttpError(403, t("Write permission denied by the operating system"))
    except OSError:
        raise HttpError(400, t("Folder name not valid on this system"))
    return {"name": dname}


def upload(req):
    """The body of the request is the raw file."""
    root, rel = req.get("root"), req.get("path")
    fname = Path(req.get("name").replace("\\", "/")).name
    if "Content-Length" not in req.headers:
        raise HttpError(411, t("Content-Length is needed"))
    if req.length > int(CFG.get("max_upload_mb", 500)) * 1024 * 1024:
        raise HttpError(413, t("File too large"))
    ops.require_write(CFG, root)
    _, d = resolve(root, rel)
    if not d.is_dir() or fname.casefold() in ("", ".", "..", ops.TRASH):
        raise HttpError(400, t("Invalid folder or file name"))
    dest = d / fname
    if dest.exists() and req.get("overwrite").lower() != "true":
        raise HttpError(409, t("A file with this name already exists"))
    try:
        fd, tmp = tempfile.mkstemp(dir=d, suffix=".part")
    except PermissionError:
        raise HttpError(403, t("Write permission denied by the operating system"))
    try:
        with os.fdopen(fd, "wb") as out:
            while req.left:
                chunk = req.read(65536)
                if not chunk:
                    raise ConnectionResetError(t("Upload interrupted"))
                out.write(chunk)
        os.replace(tmp, dest)
    except BaseException as e:
        Path(tmp).unlink(missing_ok=True)
        if isinstance(e, OSError) and e.errno == errno.ENOSPC:
            raise HttpError(507, t("No space left on the device"))
        raise
    return {"name": fname, "size": req.length}


def setup(ctx):
    ctx.page([ui.files()])
    global CFG
    CFG = ctx.config
    for name, path in missing_dirs():
        print(f"WARNING: the shared folder '{name}' does not exist ({path})")
    for name, path in CFG["shared_dirs"].items():
        if why := why_closed(path, CFG.path):
            print(f"WARNING: the shared folder '{name}' stays closed ({path}). {why}")
    for (method, path), fn in ops.ROUTES.items():
        ctx.routes[method, path] = lambda req, fn=fn: fn(CFG, req.query)
    ctx.get("/roots", lambda req: ops.roots(CFG))
    ctx.get("/list", lambda req: list_dir(req.get("root"), req.get("path")))
    ctx.get("/thumb", lambda req: Data(ops.thumb(CFG, req.get("root"), req.get("path")), "image/jpeg"))
    ctx.get("/download", lambda req: download(req.get("root"), req.get("path")))
    ctx.put("/upload", upload)
    ctx.post("/mkdir", lambda req: make_dir(req.get("root"), req.get("path"), req.get("name")))
