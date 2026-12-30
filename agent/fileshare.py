"""
Fase 4 - sicurezza e accesso ai file per l'agent.

- Config in agent/agent_config.json (creata al primo avvio, NON metterla su Git):
    token         segreto da inserire nell'app
    shared_dirs   {"nome": "percorso"}: le uniche cartelle accessibili
    writable_dirs ["nome"]: quali di queste si possono modificare (nessuna, se manca)
    max_upload_mb limite per file caricato
- Ogni endpoint /files/* richiede l'header  Authorization: Bearer <token>
- Nessun percorso puo' uscire dalle cartelle condivise (anche con .. o symlink).
"""
import hmac
import json
import os
import secrets
import tempfile
from pathlib import Path

from fastapi import APIRouter, Depends, HTTPException, Request, Response
from fastapi.responses import FileResponse

import fileops as ops

CONFIG_PATH = Path(__file__).with_name("agent_config.json")


def load_config() -> dict:
    if CONFIG_PATH.exists():
        return json.loads(CONFIG_PATH.read_text(encoding="utf-8"))
    cfg = {
        "token": secrets.token_urlsafe(32),
        "shared_dirs": {"Download": str(Path.home() / "Downloads")},
        "writable_dirs": [],
        "max_upload_mb": 500,
    }
    CONFIG_PATH.write_text(json.dumps(cfg, indent=2), encoding="utf-8")
    try:
        os.chmod(CONFIG_PATH, 0o600)   # solo il proprietario (Linux)
    except OSError:
        pass
    return cfg


CFG = load_config()


def require_token(request: Request):
    header = request.headers.get("authorization", "")
    given = header[7:] if header.lower().startswith("bearer ") else ""
    if not hmac.compare_digest(given.encode(), CFG["token"].encode()):
        raise HTTPException(401, "Token mancante o errato")


router = APIRouter(prefix="/files", dependencies=[Depends(require_token)])


def _call(fn, *args):
    try:
        return fn(CFG, *args)
    except ops.FileError as e:
        raise HTTPException(e.code, e.detail)


def _resolve(root: str, rel: str = ""):
    """Ritorna (cartella_base, percorso_reale) oppure solleva 404/403."""
    return _call(ops.resolve, root, rel)


@router.get("/roots")
def roots():
    return ops.roots(CFG)


@router.get("/list")
def list_dir(root: str, path: str = ""):
    base, d = _resolve(root, path)
    if not d.is_dir():
        raise HTTPException(404, "Non e' una cartella")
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
        raise HTTPException(403, "Permesso negato dal sistema operativo")
    items.sort(key=lambda i: (not i["is_dir"], i["name"].lower()))
    rel = "" if d == base else d.relative_to(base).as_posix()
    return {"path": rel, "items": items}


@router.get("/download")
def download(root: str, path: str):
    _, f = _resolve(root, path)
    if not f.is_file():
        raise HTTPException(404, "File non trovato")
    return FileResponse(f, filename=f.name)


@router.post("/mkdir")
def mkdir(root: str, path: str = "", name: str = ""):
    """Crea una cartella per il caricamento di cartelle intere. Se esiste gia' va bene cosi'."""
    _call(ops.require_write, root)
    _, d = _resolve(root, path)
    dname = Path(name.replace("\\", "/")).name
    if not d.is_dir() or dname in ("", ".", "..", ops.TRASH):
        raise HTTPException(400, "Cartella o nome non valido")
    _, dest = _resolve(root, (Path(path.lstrip("/\\")) / dname).as_posix())   # un symlink non porta fuori
    try:
        dest.mkdir(exist_ok=True)
    except FileExistsError:
        raise HTTPException(409, "Esiste gia' un file con questo nome")
    except PermissionError:
        raise HTTPException(403, "Permesso di scrittura negato dal sistema operativo")
    except OSError:
        raise HTTPException(400, "Nome di cartella non valido su questo sistema")
    return {"name": dname}


@router.put("/upload")
async def upload(request: Request, root: str, path: str = "", name: str = "", overwrite: bool = False):
    """Il corpo della richiesta e' il file grezzo (nessuna dipendenza multipart)."""
    _call(ops.require_write, root)
    _, d = _resolve(root, path)
    fname = Path(name.replace("\\", "/")).name
    if not d.is_dir() or fname.casefold() in ("", ".", "..", ops.TRASH):
        raise HTTPException(400, "Cartella o nome file non valido")
    dest = d / fname
    if dest.exists() and not overwrite:
        raise HTTPException(409, "Esiste gia' un file con questo nome")
    limit = int(CFG.get("max_upload_mb", 500)) * 1024 * 1024
    size = 0
    fd, tmp = tempfile.mkstemp(dir=d, suffix=".part")
    try:
        with os.fdopen(fd, "wb") as out:
            async for chunk in request.stream():
                size += len(chunk)
                if size > limit:
                    raise HTTPException(413, "File troppo grande")
                out.write(chunk)
        os.replace(tmp, dest)
    except BaseException:
        Path(tmp).unlink(missing_ok=True)
        raise
    return {"name": fname, "size": size}


@router.get("/thumb")
def thumb(root: str, path: str):
    return Response(_call(ops.thumb, root, path), media_type="image/jpeg")


def _add(method, path, fn):
    def endpoint(request: Request):     # non async: le copie lunghe non bloccano l'agent
        return _call(fn, request.query_params)
    router.add_api_route(path.removeprefix("/files"), endpoint, methods=[method])


for (_method, _path), _fn in ops.ROUTES.items():
    _add(_method, _path, _fn)
