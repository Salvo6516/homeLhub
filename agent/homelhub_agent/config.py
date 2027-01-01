"""
Configuration: a JSON file readable only by its owner. Do NOT put it on Git, do NOT copy it between devices.

    token         secret to enter in the app
    name          name of the device (if missing, the one of the system)
    listen        addresses to listen on, e.g. ["192.168.1.10"]; ["0.0.0.0"] = all networks
    port          port (8000)
    tls           "required": encrypted connections only; "optional": in the clear too, for apps not updated
                  yet; "off": never encrypted, only behind a proxy that encrypts
    modules       modules turned on, among those installed in the modules/ folder
    profile       phone, pc or server: the order in which the app shows the modules, and which to install the first time
    remote_install  true: whoever has the token can install and remove the modules of the catalog
    format        2 since modules get installed: tells an earlier configuration apart
    shared_dirs   {"name": "path"}: the only accessible folders (except those with keys inside: why_closed)
    writable_dirs ["name"]: which of these can be modified (none, if missing)
    max_upload_mb limit for each uploaded file
"""
import json
import os
import secrets
import socket
from pathlib import Path

from .i18n import t
from .system import SYSTEM

TLS_MODES = ("required", "optional", "off")


def default_path():
    if os.environ.get("HOMELHUB_AGENT_DIR"):
        base = Path(os.environ["HOMELHUB_AGENT_DIR"])
    elif SYSTEM == "windows":
        base = Path(os.environ.get("APPDATA") or Path.home()) / "homelhub-agent"
    else:
        base = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config") / "homelhub-agent"
    return base / "config.json"


def _real(path):
    return Path(os.path.realpath(os.path.expanduser(path)))


def why_closed(folder, config_path=None):
    """The reason why a folder is not shared, or None. Whoever could read the token or the SSH keys could do
    everything the user can: so it applies to the home and to the whole disk too, which contain them."""
    here = _real(folder)
    config = Path(config_path or default_path())
    # Modules are programs: whoever changes them controls the device.
    secret = [config, config.with_name("modules"), config.with_name("modules-data"), "~/.ssh", "~/.gnupg"]
    if SYSTEM == "linux":
        secret.append(default_path().parent.with_name("homelhub"))      # the tokens of the other devices
    for s in map(_real, secret):
        if here == s or here in s.parents or s in here.parents:
            return t("The keys and passwords of this device are in here: share a smaller folder, for example Documents")
    return None


class Config(dict):
    """A dictionary that knows where it gets saved."""
    def __init__(self, path, data):
        super().__init__(data)
        self.path = Path(path)

    @classmethod
    def load(cls, path=None):
        path = Path(path or default_path())
        if path.exists():
            cfg = cls(path, json.loads(path.read_text(encoding="utf-8")))
            if not isinstance(cfg.get("token"), str) or len(cfg["token"]) < 16:
                raise SystemExit(t("Token missing or too short in {path}", path=path))
            cfg.setdefault("shared_dirs", {})
            return cfg
        cfg = cls(path, {
            "token": secrets.token_urlsafe(32),
            "listen": ["127.0.0.1"],
            "port": 8000,
            "tls": "required",
            "shared_dirs": {"Download": str(Path.home() / "Downloads")},
            "writable_dirs": [],
            "max_upload_mb": 500,
            "format": 2,
        })
        cfg.save()
        return cfg

    def save(self):
        """Strict permissions before writing the token, then rename: never half a file."""
        self.path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        tmp = self.path.with_name(self.path.name + ".tmp")
        tmp.unlink(missing_ok=True)
        with os.fdopen(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w", encoding="utf-8") as f:
            json.dump(self, f, indent=2, ensure_ascii=False)
        os.replace(tmp, self.path)

    @property
    def tls(self):
        """A configuration born before encryption accepts both, until the app has moved over."""
        mode = self.get("tls", "optional")
        if mode not in TLS_MODES:
            raise SystemExit(t("\"tls\" must be one of: {values}", values=", ".join(TLS_MODES)))
        return mode

    @property
    def name(self):
        return self.get("name") or socket.gethostname()

    @property
    def listen(self):
        v = self.get("listen") or ["127.0.0.1"]
        return [v] if isinstance(v, str) else list(v)

    @property
    def port(self):
        return int(self.get("port", 8000))
