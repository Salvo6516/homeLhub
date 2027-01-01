"""
File operations: paths, permissions, trash, search and thumbnails.

    GET  /search?root&path&q           names that contain q, in subfolders too
    GET  /thumb?root&path              JPEG thumbnail (needs Pillow, otherwise 501)
    GET  /trash?root                   content of the trash
    POST /rename?root&path&name
    POST /move|copy?root&path&to_root&to_path
    POST /delete?root&path             moves to the trash
    POST /trash/restore?root&id
    POST /trash/empty?root             really deletes

Everything that modifies, uploads included, works only in the folders listed in
"writable_dirs" of the configuration (names taken from shared_dirs). No operation overwrites.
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
from homelhub_agent.i18n import t

TRASH = ".homelhub-trash"       # inside the shared folder: moving a file there is immediate
MAX_RESULTS = 300
SEARCH_SECONDS = 8              # the app waits 15 s
MAX_IMAGE = 50 * 1024 * 1024
_thumbs = threading.Semaphore(2)


@contextlib.contextmanager
def _os_errors():
    try:
        yield
    except PermissionError:
        raise FileError(403, t("Permission denied by the operating system, or file in use"))
    except FileNotFoundError:
        raise FileError(404, t("File or folder not found"))
    except FileExistsError:
        raise FileError(409, t("An item with this name already exists"))
    except OSError as e:
        if e.errno == errno.ENOSPC:
            raise FileError(507, t("No space left on the device"))
        raise FileError(400, t("Operation failed: {why}", why=e.strerror or e))


# ------------------------------------------------------------------ paths and permissions
def _is_trash(name):
    return name.casefold() == TRASH


def resolve(cfg, root, rel=""):
    """Returns (base_folder, real_path) or raises 404/403."""
    dirs = cfg["shared_dirs"]
    if root not in dirs:
        raise FileError(404, t("Unknown shared folder"))
    if why := why_closed(dirs[root], getattr(cfg, "path", None)):
        raise FileError(403, why)
    try:
        base = Path(dirs[root]).expanduser().resolve()
        target = (base / rel.lstrip("/\\")).resolve()   # resolve() follows symlinks too
    except (OSError, ValueError, RuntimeError):
        raise FileError(400, t("Invalid path"))
    if target != base and base not in target.parents:
        raise FileError(403, t("Path outside the shared folder"))
    if any(_is_trash(p) for p in target.relative_to(base).parts):
        raise FileError(403, t("The trash is managed from its own window"))
    return base, target


def writable(cfg, root):
    return root in cfg["shared_dirs"] and root in (cfg.get("writable_dirs") or [])


def require_write(cfg, root):
    if root not in cfg["shared_dirs"]:
        raise FileError(404, t("Unknown shared folder"))
    if not writable(cfg, root):
        raise FileError(403, t("\"{root}\" is read-only: it can be changed only on that device, in the settings of "
                               "the agent", root=root))


def roots(cfg):
    return [{"id": k, "name": k, "writable": writable(cfg, k)} for k in cfg["shared_dirs"]]


def check_name(name):
    """Name of a single item, valid on this system."""
    bad = '/\\\0' if os.name != "nt" else '/\\\0<>:"|?*'
    if name.strip() in ("", ".", "..") or _is_trash(name) or any(c in bad for c in name):
        raise FileError(400, t("Invalid name"))
    if os.name == "nt" and (name[-1] in ". " or min(name) < " "
                            or re.fullmatch(r"(con|prn|aux|nul|com\d|lpt\d)(\..*)?", name, re.I)):
        raise FileError(400, t("Name not valid on Windows"))
    return name


def _entry(cfg, root, rel):
    """The item itself: of a link, the link is touched, never what it points to."""
    p = Path(rel.lstrip("/\\"))
    if p.name in ("", ".."):
        raise FileError(400, t("This folder cannot be modified"))
    if _is_trash(p.name):
        raise FileError(403, t("The trash is managed from its own window"))
    base, parent = resolve(cfg, root, str(p.parent))
    src = parent / p.name
    if not os.path.lexists(src):
        raise FileError(404, t("File or folder not found"))
    return base, src


def _not_shared(cfg, src):
    """Moving a folder that contains a shared one would make it disappear from the app."""
    if _is_link(src):
        return
    real = src.resolve()
    for d in cfg["shared_dirs"].values():
        other = Path(d).expanduser().resolve()
        if other == real or real in other.parents:
            raise FileError(409, t("It contains a shared folder: it cannot be moved"))


def _target_dir(cfg, root, rel):
    require_write(cfg, root)
    _, d = resolve(cfg, root, rel)
    if not d.is_dir():
        raise FileError(404, t("The destination folder does not exist"))
    return d


def _free(d, name):
    """First free name: "photo.jpg", "photo (1).jpg", ..."""
    stem, ext = os.path.splitext(name)
    i, dest = 0, d / name
    while os.path.lexists(dest):
        i += 1
        dest = d / f"{stem} ({i}){ext}"
    return dest


# ------------------------------------------------------------------ copying and moving
def _is_link(p):
    return os.path.islink(p) or getattr(os.path, "isjunction", lambda _: False)(p)


def _copy(src, dst, moving):
    """When copying, links and special files are skipped; when moving nothing must be lost."""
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
        raise OSError(errno.EINVAL, "contains a special file")
    else:
        return
    with contextlib.suppress(OSError):      # the shared storage of Android does not accept permissions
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
            os.chmod(p, stat.S_IWRITE | stat.S_IREAD)   # Windows: read-only files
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
    """dst appears only when the copy is complete."""
    part = dst.with_name(f".homelhub-{secrets.token_hex(6)}.part")
    try:
        _copy(src, part, moving)
        if not os.path.lexists(part):
            raise FileError(400, t("This kind of file cannot be copied"))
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
        _copy_whole(src, dst, True)     # another disk: the original is removed only after the copy is done
        _remove(src)


def rename(cfg, root, rel, name):
    require_write(cfg, root)
    check_name(name)
    _, src = _entry(cfg, root, rel)
    _not_shared(cfg, src)
    dest = src.with_name(name)
    with _os_errors():
        if os.path.lexists(dest):
            # "photos" -> "Photos" where upper and lower case are the same: it is the same file
            same = name != src.name and name.casefold() == src.name.casefold() and os.path.samefile(src, dest)
            if not same:
                raise FileError(409, t("An item with this name already exists"))
        os.rename(src, dest)
    return {"name": name}


def _not_inside(src, d):
    real = src.resolve()
    if d == real or real in d.parents:
        raise FileError(400, t("A folder cannot end up inside itself"))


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
            raise FileError(409, t("An item with this name already exists"))
        _relocate(src, dest)
    return {"name": dest.name}


def copy(cfg, root, rel, to_root, to_rel):
    _, link = _entry(cfg, root, rel)
    _, src = resolve(cfg, root, rel)        # of a link the content is copied, if it is shared
    d = _target_dir(cfg, to_root, to_rel)
    if src.is_dir():
        _not_inside(src, d)
    with _os_errors():
        dest = _free(d, link.name)
        _copy_whole(src, dest, False)
    return {"name": dest.name}


# ------------------------------------------------------------------ trash
def _trash(cfg, root):
    base, _ = resolve(cfg, root)
    bin = base / TRASH
    if _is_link(bin):
        raise FileError(409, t("The trash is a link: I do not use it"))
    return base, bin


def delete(cfg, root, rel):
    require_write(cfg, root)
    base, src = _entry(cfg, root, rel)
    _not_shared(cfg, src)
    _, bin = _trash(cfg, root)
    slot = bin / f"{int(time.time() * 1000):x}-{secrets.token_hex(4)}"
    info = {"name": src.name, "path": src.relative_to(base).as_posix(), "deleted": time.time()}
    with _os_errors():
        slot.mkdir(parents=True)
        try:
            (slot / "info.json").write_text(json.dumps(info), encoding="utf-8")
            _relocate(src, slot / "item")
        except BaseException:
            if not os.path.lexists(slot / "item"):      # if it is there, it could be the only copy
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
    _, bin = _trash(cfg, root)
    items = []
    with _os_errors():
        for slot in (bin.iterdir() if bin.is_dir() else ()):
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
    _, bin = _trash(cfg, root)
    if not re.fullmatch(r"[0-9a-f]+-[0-9a-f]+", slot_id):
        raise FileError(400, t("Invalid item"))
    slot = bin / slot_id
    info = _info(slot)
    if info is None or not os.path.lexists(slot / "item"):
        raise FileError(404, t("It is no longer in the trash"))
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
    _, bin = _trash(cfg, root)
    with _os_errors():
        _remove(bin)
    return {"ok": True}


# ------------------------------------------------------------------ search and thumbnails
def _fold(s):
    return unicodedata.normalize("NFC", s).casefold()


def search(cfg, root, rel, q):
    base, start = resolve(cfg, root, rel)
    needle = _fold(q.strip())
    if not needle:
        raise FileError(400, t("Type what to search for"))
    if not start.is_dir():
        raise FileError(404, t("It is not a folder"))
    end = time.monotonic() + SEARCH_SECONDS
    todo, items = deque([start]), []        # breadth first: the closest results first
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
                        if is_dir and not _is_link(e.path):    # a link may lead out or go round in circles
                            todo.append(Path(e.path))
                        if needle not in _fold(e.name):
                            continue
                        (parent + e.name).encode()             # names that are not UTF-8: JSON cannot hold them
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
            raise FileError(501, t("Thumbnails not available: Pillow is missing"))
    _, f = resolve(cfg, root, rel)
    if not f.is_file():
        raise FileError(404, t("File not found"))
    if f.stat().st_size > MAX_IMAGE:
        raise FileError(413, t("Image too large"))
    with _thumbs:
        try:
            if androidos.EMBEDDED:
                return androidos.thumbnail(f)
            with Image.open(f, formats=["JPEG", "PNG", "GIF", "WEBP", "BMP"]) as img:
                img.draft("RGB", (512, 512))       # JPEG: decoded already reduced, much faster
                img = ImageOps.exif_transpose(img)
                img.thumbnail((256, 256))
                img = img.convert("RGBA")
                flat = Image.new("RGB", img.size, "white")
                flat.paste(img, mask=img.getchannel("A"))
                out = io.BytesIO()
                flat.save(out, "JPEG", quality=80)
                return out.getvalue()
        except Exception:       # damaged file, format not allowed or huge image
            raise FileError(415, t("Preview not available"))


# q contains the parameters of the address.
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
