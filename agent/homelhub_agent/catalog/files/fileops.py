"""
Operazioni sui file: percorsi, permessi, cestino, ricerca e miniature.

    GET  /search?root&path&q           nomi che contengono q, anche nelle sottocartelle
    GET  /thumb?root&path              miniatura JPEG (serve Pillow, altrimenti 501)
    GET  /trash?root                   contenuto del cestino
    POST /rename?root&path&name
    POST /move|copy?root&path&to_root&to_path
    POST /delete?root&path             sposta nel cestino
    POST /trash/restore?root&id
    POST /trash/empty?root             elimina davvero

Tutto cio' che modifica, caricamenti compresi, funziona solo nelle cartelle elencate in
"writable_dirs" della configurazione (nomi presi da shared_dirs). Nessuna operazione sovrascrive.
"""
import contextlib
import errno
import io
import json
import os
import re
import secrets
import shutil
import stat
import threading
import time
import unicodedata
from collections import deque
from pathlib import Path

from homelhub_agent import androidos
from homelhub_agent.config import why_closed
from homelhub_agent.core import HttpError as FileError

TRASH = ".homelhub-trash"       # dentro la cartella condivisa: spostarci un file e' immediato
MAX_RESULTS = 300
SEARCH_SECONDS = 8              # l'app aspetta 15 s
MAX_IMAGE = 50 * 1024 * 1024
_thumbs = threading.Semaphore(2)


@contextlib.contextmanager
def _os_errors():
    try:
        yield
    except PermissionError:
        raise FileError(403, "Permesso negato dal sistema operativo, o file in uso")
    except FileNotFoundError:
        raise FileError(404, "File o cartella non trovati")
    except FileExistsError:
        raise FileError(409, "Esiste gia' un elemento con questo nome")
    except OSError as e:
        if e.errno == errno.ENOSPC:
            raise FileError(507, "Spazio esaurito sul dispositivo")
        raise FileError(400, f"Operazione non riuscita: {e.strerror or e}")


# ------------------------------------------------------------------ percorsi e permessi
def _is_trash(name):
    return name.casefold() == TRASH


def resolve(cfg, root, rel=""):
    """Ritorna (cartella_base, percorso_reale) oppure solleva 404/403."""
    dirs = cfg["shared_dirs"]
    if root not in dirs:
        raise FileError(404, "Cartella condivisa sconosciuta")
    if why := why_closed(dirs[root], getattr(cfg, "path", None)):
        raise FileError(403, why)
    try:
        base = Path(dirs[root]).expanduser().resolve()
        target = (base / rel.lstrip("/\\")).resolve()   # resolve() segue anche i symlink
    except (OSError, ValueError, RuntimeError):
        raise FileError(400, "Percorso non valido")
    if target != base and base not in target.parents:
        raise FileError(403, "Percorso fuori dalla cartella condivisa")
    if any(_is_trash(p) for p in target.relative_to(base).parts):
        raise FileError(403, "Il cestino si gestisce dalla sua finestra")
    return base, target


def writable(cfg, root):
    return root in cfg["shared_dirs"] and root in (cfg.get("writable_dirs") or [])


def require_write(cfg, root):
    if root not in cfg["shared_dirs"]:
        raise FileError(404, "Cartella condivisa sconosciuta")
    if not writable(cfg, root):
        raise FileError(403, f'"{root}" e\' in sola lettura: si puo\' cambiare solo '
                             "su quel dispositivo, nelle impostazioni dell'agent")


def roots(cfg):
    return [{"id": k, "name": k, "writable": writable(cfg, k)} for k in cfg["shared_dirs"]]


def check_name(name):
    """Nome di un solo elemento, valido su questo sistema."""
    bad = '/\\\0' if os.name != "nt" else '/\\\0<>:"|?*'
    if name.strip() in ("", ".", "..") or _is_trash(name) or any(c in bad for c in name):
        raise FileError(400, "Nome non valido")
    if os.name == "nt" and (name[-1] in ". " or min(name) < " "
                            or re.fullmatch(r"(con|prn|aux|nul|com\d|lpt\d)(\..*)?", name, re.I)):
        raise FileError(400, "Nome non valido su Windows")
    return name


def _entry(cfg, root, rel):
    """L'elemento in se': di un collegamento si tocca il collegamento, mai cio' a cui punta."""
    p = Path(rel.lstrip("/\\"))
    if p.name in ("", ".."):
        raise FileError(400, "Questa cartella non si puo' modificare")
    if _is_trash(p.name):
        raise FileError(403, "Il cestino si gestisce dalla sua finestra")
    base, parent = resolve(cfg, root, str(p.parent))
    src = parent / p.name
    if not os.path.lexists(src):
        raise FileError(404, "File o cartella non trovati")
    return base, src


def _not_shared(cfg, src):
    """Spostare una cartella che ne contiene una condivisa la farebbe sparire dall'app."""
    if _is_link(src):
        return
    real = src.resolve()
    for d in cfg["shared_dirs"].values():
        other = Path(d).expanduser().resolve()
        if other == real or real in other.parents:
            raise FileError(409, "Contiene una cartella condivisa: non si puo' spostare")


def _target_dir(cfg, root, rel):
    require_write(cfg, root)
    _, d = resolve(cfg, root, rel)
    if not d.is_dir():
        raise FileError(404, "La cartella di destinazione non esiste")
    return d


def _free(d, name):
    """Primo nome libero: "foto.jpg", "foto (1).jpg", ..."""
    stem, ext = os.path.splitext(name)
    i, dest = 0, d / name
    while os.path.lexists(dest):
        i += 1
        dest = d / f"{stem} ({i}){ext}"
    return dest


# ------------------------------------------------------------------ copia e spostamento
def _is_link(p):
    return os.path.islink(p) or getattr(os.path, "isjunction", lambda _: False)(p)


def _copy(src, dst, moving):
    """Copiando si saltano collegamenti e file speciali; spostando non si deve perdere nulla."""
    if _is_link(src):
        if moving:
            os.symlink(os.readlink(src), dst)
        return
    mode = os.lstat(src).st_mode
    if stat.S_ISDIR(mode):
        os.mkdir(dst)
        for name in os.listdir(src):
            if moving or not _is_trash(name):
                _copy(os.path.join(src, name), os.path.join(dst, name), moving)
    elif stat.S_ISREG(mode):
        shutil.copyfile(src, dst)
    elif moving:
        raise OSError(errno.EINVAL, "contiene un file speciale")
    else:
        return
    with contextlib.suppress(OSError):      # la memoria condivisa di Android non accetta permessi
        shutil.copystat(src, dst)


def _remove(p):
    if not os.path.lexists(p):
        return
    if _is_link(p) or not os.path.isdir(p):
        try:
            os.unlink(p)
        except PermissionError:
            if _is_link(p):
                raise
            os.chmod(p, stat.S_IWRITE | stat.S_IREAD)   # Windows: file di sola lettura
            os.unlink(p)
        return
    try:
        shutil.rmtree(p)
    except PermissionError:
        for d, _, files in os.walk(p):
            os.chmod(d, stat.S_IRWXU)
            for f in files:
                if not _is_link(os.path.join(d, f)):
                    os.chmod(os.path.join(d, f), stat.S_IWRITE | stat.S_IREAD)
        shutil.rmtree(p)


def _copy_whole(src, dst, moving):
    """dst compare solo quando la copia e' completa."""
    part = dst.with_name(f".homelhub-{secrets.token_hex(6)}.part")
    try:
        _copy(src, part, moving)
        if not os.path.lexists(part):
            raise FileError(400, "Questo tipo di file non si puo' copiare")
        os.rename(part, dst)
    except BaseException:
        with contextlib.suppress(OSError):
            _remove(part)
        raise


def _relocate(src, dst):
    try:
        os.rename(src, dst)
    except OSError as e:
        if e.errno != errno.EXDEV:
            raise
        _copy_whole(src, dst, True)     # altro disco: l'originale si toglie solo a copia finita
        _remove(src)


def rename(cfg, root, rel, name):
    require_write(cfg, root)
    check_name(name)
    _, src = _entry(cfg, root, rel)
    _not_shared(cfg, src)
    dest = src.with_name(name)
    with _os_errors():
        if os.path.lexists(dest):
            # "foto" -> "Foto" dove maiuscole e minuscole sono uguali: e' lo stesso file
            same = name != src.name and name.casefold() == src.name.casefold() and os.path.samefile(src, dest)
            if not same:
                raise FileError(409, "Esiste gia' un elemento con questo nome")
        os.rename(src, dest)
    return {"name": name}


def _not_inside(src, d):
    real = src.resolve()
    if d == real or real in d.parents:
        raise FileError(400, "Una cartella non puo' finire dentro se stessa")


def move(cfg, root, rel, to_root, to_rel):
    require_write(cfg, root)
    _, src = _entry(cfg, root, rel)
    _not_shared(cfg, src)
    d = _target_dir(cfg, to_root, to_rel)
    if not _is_link(src):
        _not_inside(src, d)
    dest = d / src.name
    with _os_errors():
        if os.path.lexists(dest):
            raise FileError(409, "Esiste gia' un elemento con questo nome")
        _relocate(src, dest)
    return {"name": dest.name}


def copy(cfg, root, rel, to_root, to_rel):
    _, link = _entry(cfg, root, rel)
    _, src = resolve(cfg, root, rel)        # di un collegamento si copia il contenuto, se e' condiviso
    d = _target_dir(cfg, to_root, to_rel)
    if src.is_dir():
        _not_inside(src, d)
    with _os_errors():
        dest = _free(d, link.name)
        _copy_whole(src, dest, False)
    return {"name": dest.name}


# ------------------------------------------------------------------ cestino
def _trash(cfg, root):
    base, _ = resolve(cfg, root)
    t = base / TRASH
    if _is_link(t):
        raise FileError(409, "Il cestino e' un collegamento: non lo uso")
    return base, t


def delete(cfg, root, rel):
    require_write(cfg, root)
    base, src = _entry(cfg, root, rel)
    _not_shared(cfg, src)
    _, t = _trash(cfg, root)
    slot = t / f"{int(time.time() * 1000):x}-{secrets.token_hex(4)}"
    info = {"name": src.name, "path": src.relative_to(base).as_posix(), "deleted": time.time()}
    with _os_errors():
        slot.mkdir(parents=True)
        try:
            (slot / "info.json").write_text(json.dumps(info), encoding="utf-8")
            _relocate(src, slot / "item")
        except BaseException:
            if not os.path.lexists(slot / "item"):      # se c'e', potrebbe essere l'unica copia
                _remove(slot)
            raise
    return {"id": slot.name}


def _info(slot):
    try:
        d = json.loads((slot / "info.json").read_text(encoding="utf-8"))
        return {"name": str(d["name"]), "path": str(d["path"]), "deleted": float(d["deleted"])}
    except (OSError, ValueError, KeyError, TypeError):
        return None


def trash_list(cfg, root):
    _, t = _trash(cfg, root)
    items = []
    with _os_errors():
        for slot in (t.iterdir() if t.is_dir() else ()):
            info, item = _info(slot), slot / "item"
            if info is None or not os.path.lexists(item):
                continue
            is_dir = item.is_dir() and not _is_link(item)
            items.append({"id": slot.name, **info, "is_dir": is_dir,
                          "size": None if is_dir else os.lstat(item).st_size})
    items.sort(key=lambda i: -i["deleted"])
    return {"items": items}


def restore(cfg, root, slot_id):
    require_write(cfg, root)
    _, t = _trash(cfg, root)
    if not re.fullmatch(r"[0-9a-f]+-[0-9a-f]+", slot_id):
        raise FileError(400, "Elemento non valido")
    slot = t / slot_id
    info = _info(slot)
    if info is None or not os.path.lexists(slot / "item"):
        raise FileError(404, "Non e' piu' nel cestino")
    rel = Path(info["path"])
    base, parent = resolve(cfg, root, str(rel.parent))
    with _os_errors():
        parent.mkdir(parents=True, exist_ok=True)
        dest = _free(parent, check_name(rel.name))
        _relocate(slot / "item", dest)
        with contextlib.suppress(OSError):
            _remove(slot)
    return {"path": dest.relative_to(base).as_posix()}


def empty_trash(cfg, root):
    require_write(cfg, root)
    _, t = _trash(cfg, root)
    with _os_errors():
        _remove(t)
    return {"ok": True}


# ------------------------------------------------------------------ ricerca e miniature
def _fold(s):
    return unicodedata.normalize("NFC", s).casefold()


def search(cfg, root, rel, q):
    base, start = resolve(cfg, root, rel)
    needle = _fold(q.strip())
    if not needle:
        raise FileError(400, "Scrivi cosa cercare")
    if not start.is_dir():
        raise FileError(404, "Non e' una cartella")
    end = time.monotonic() + SEARCH_SECONDS
    todo, items = deque([start]), []        # in ampiezza: prima i risultati piu' vicini
    while todo:
        d = todo.popleft()
        parent = "" if d == base else d.relative_to(base).as_posix()
        try:
            with os.scandir(d) as entries:
                for e in entries:
                    if time.monotonic() > end:
                        return {"items": items, "truncated": True}
                    if _is_trash(e.name):
                        continue
                    try:
                        is_dir = e.is_dir()
                        if is_dir and not _is_link(e.path):    # un collegamento puo' uscire o girare in tondo
                            todo.append(Path(e.path))
                        if needle not in _fold(e.name):
                            continue
                        (parent + e.name).encode()             # nomi non UTF-8: il JSON non li regge
                        st = e.stat()
                    except (OSError, UnicodeError):
                        continue
                    if len(items) == MAX_RESULTS:
                        return {"items": items, "truncated": True}
                    items.append({"name": e.name, "parent": parent, "is_dir": is_dir,
                                  "size": None if is_dir else st.st_size, "modified": st.st_mtime})
        except OSError:
            continue
    return {"items": items, "truncated": False}


def thumb(cfg, root, rel):
    if not androidos.EMBEDDED:
        try:
            from PIL import Image, ImageOps
        except ImportError:
            raise FileError(501, "Miniature non disponibili: manca Pillow")
    _, f = resolve(cfg, root, rel)
    if not f.is_file():
        raise FileError(404, "File non trovato")
    if f.stat().st_size > MAX_IMAGE:
        raise FileError(413, "Immagine troppo grande")
    with _thumbs:
        try:
            if androidos.EMBEDDED:
                return androidos.thumbnail(f)
            with Image.open(f, formats=["JPEG", "PNG", "GIF", "WEBP", "BMP"]) as img:
                img.draft("RGB", (512, 512))       # JPEG: decodifica gia' ridotta, molto piu' veloce
                img = ImageOps.exif_transpose(img)
                img.thumbnail((256, 256))
                img = img.convert("RGBA")
                flat = Image.new("RGB", img.size, "white")
                flat.paste(img, mask=img.getchannel("A"))
                out = io.BytesIO()
                flat.save(out, "JPEG", quality=80)
                return out.getvalue()
        except Exception:       # file rovinato, formato non ammesso o immagine enorme
            raise FileError(415, "Anteprima non disponibile")


# q contiene i parametri dell'indirizzo.
ROUTES = {
    ("GET", "/search"): lambda c, q: search(c, q.get("root", ""), q.get("path", ""), q.get("q", "")),
    ("GET", "/trash"): lambda c, q: trash_list(c, q.get("root", "")),
    ("POST", "/rename"): lambda c, q: rename(c, q.get("root", ""), q.get("path", ""), q.get("name", "")),
    ("POST", "/move"): lambda c, q: move(
        c, q.get("root", ""), q.get("path", ""), q.get("to_root", ""), q.get("to_path", "")),
    ("POST", "/copy"): lambda c, q: copy(
        c, q.get("root", ""), q.get("path", ""), q.get("to_root", ""), q.get("to_path", "")),
    ("POST", "/delete"): lambda c, q: delete(c, q.get("root", ""), q.get("path", "")),
    ("POST", "/trash/restore"): lambda c, q: restore(c, q.get("root", ""), q.get("id", "")),
    ("POST", "/trash/empty"): lambda c, q: empty_trash(c, q.get("root", "")),
}
