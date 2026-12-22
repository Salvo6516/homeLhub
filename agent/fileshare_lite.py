"""
Fase 4 (Android) - token e accesso ai file, solo libreria standard.
Stessa configurazione e stessi endpoint di fileshare.py dei PC:
    GET /files/roots   GET /files/list   GET /files/download   PUT /files/upload

Config in agent/agent_config.json (creata al primo avvio, NON copiarla da un altro
dispositivo e NON metterla su Git): token, shared_dirs, max_upload_mb.
"""
import hmac
import json
import os
import secrets
import tempfile
from pathlib import Path
from urllib.parse import quote

CONFIG_PATH = Path(__file__).with_name("agent_config.json")


class HttpError(Exception):
    def __init__(self, code, detail):
        super().__init__(detail)
        self.code, self.detail = code, detail


def load_config():
    if CONFIG_PATH.exists():
        return json.loads(CONFIG_PATH.read_text(encoding="utf-8"))
    cfg = {
        "token": secrets.token_urlsafe(32),
        # ~/storage/downloads esiste dopo "termux-setup-storage"
        "shared_dirs": {"Download": str(Path.home() / "storage" / "downloads")},
        "max_upload_mb": 500,
    }
    CONFIG_PATH.write_text(json.dumps(cfg, indent=2), encoding="utf-8")
    try:
        os.chmod(CONFIG_PATH, 0o600)
    except OSError:
        pass
    return cfg


CFG = load_config()


def missing_dirs():
    return [(k, v) for k, v in CFG["shared_dirs"].items() if not Path(v).expanduser().is_dir()]


def require_token(headers):
    h = headers.get("Authorization", "")
    given = h[7:] if h.lower().startswith("bearer ") else ""
    if not hmac.compare_digest(given.encode(), CFG["token"].encode()):
        raise HttpError(401, "Token mancante o errato")


def resolve(root, rel=""):
    """Ritorna (cartella_base, percorso_reale) oppure solleva 404/403."""
    dirs = CFG["shared_dirs"]
    if root not in dirs:
        raise HttpError(404, "Cartella condivisa sconosciuta")
    base = Path(dirs[root]).expanduser().resolve()
    target = (base / rel.lstrip("/\\")).resolve()   # resolve() segue anche i symlink
    if target != base and base not in target.parents:
        raise HttpError(403, "Percorso fuori dalla cartella condivisa")
    return base, target


def roots():
    return [{"id": k, "name": k} for k in CFG["shared_dirs"]]


def list_dir(root, rel=""):
    base, d = resolve(root, rel)
    if not d.is_dir():
        raise HttpError(404, "Non e' una cartella")
    items = []
    try:
        for e in os.scandir(d):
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


def send_download(h, root, rel):
    """h = il BaseHTTPRequestHandler: il file viene mandato a blocchi, mai tutto in memoria."""
    _, f = resolve(root, rel)
    if not f.is_file():
        raise HttpError(404, "File non trovato")
    try:
        fh = open(f, "rb")
    except PermissionError:
        raise HttpError(403, "Permesso negato dal sistema operativo")
    with fh:
        h.send_response(200)
        h.send_header("Content-Type", "application/octet-stream")
        h.send_header("Content-Length", str(os.fstat(fh.fileno()).st_size))
        h.send_header("Content-Disposition", "attachment; filename*=UTF-8''" + quote(f.name))
        h._cors()
        h.end_headers()
        while True:
            chunk = fh.read(65536)
            if not chunk:
                break
            h.wfile.write(chunk)


def _drain(h, n):
    """Scarta il corpo gia' in arrivo: senza, il browser perde la risposta d'errore (409, 400)."""
    while n > 0:
        c = h.rfile.read(min(65536, n))
        if not c:
            break
        n -= len(c)


def make_dir(root, rel, name):
    """Crea una cartella per il caricamento di cartelle intere. Se esiste gia' va bene cosi'."""
    _, d = resolve(root, rel)
    dname = Path(name.replace("\\", "/")).name
    if not d.is_dir() or dname in ("", ".", ".."):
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


def receive_upload(h, root, rel, name, overwrite):
    _, d = resolve(root, rel)
    fname = Path(name.replace("\\", "/")).name
    try:
        length = int(h.headers.get("Content-Length", ""))
    except ValueError:
        raise HttpError(411, "Serve Content-Length")
    if length > int(CFG.get("max_upload_mb", 500)) * 1024 * 1024:
        raise HttpError(413, "File troppo grande")
    if not d.is_dir() or fname in ("", ".", ".."):
        _drain(h, length)
        raise HttpError(400, "Cartella o nome file non valido")
    dest = d / fname
    if dest.exists() and not overwrite:
        _drain(h, length)
        raise HttpError(409, "Esiste gia' un file con questo nome")
    try:
        fd, tmp = tempfile.mkstemp(dir=d, suffix=".part")
    except PermissionError:
        _drain(h, length)
        raise HttpError(403, "Permesso di scrittura negato dal sistema operativo")
    try:
        with os.fdopen(fd, "wb") as out:
            left = length
            while left > 0:
                chunk = h.rfile.read(min(65536, left))
                if not chunk:
                    raise HttpError(400, "Caricamento interrotto")
                out.write(chunk)
                left -= len(chunk)
        os.replace(tmp, dest)
    except BaseException:
        Path(tmp).unlink(missing_ok=True)
        raise
    return {"name": fname, "size": length}
