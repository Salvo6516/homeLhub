"""
Configurazione: un file JSON leggibile solo dal proprietario. NON metterlo su Git, NON copiarlo tra dispositivi.

    token         segreto da inserire nell'app
    name          nome del dispositivo (se manca, quello del sistema)
    listen        indirizzi su cui ascoltare, es. ["192.168.1.10"]; ["0.0.0.0"] = tutte le reti
    port          porta (8000)
    tls           "required": solo connessioni cifrate; "optional": anche in chiaro, per le app non ancora
                  aggiornate; "off": mai cifrate, solo dietro un proxy che cifra
    modules       moduli attivi; se manca, tutti quelli ufficiali adatti a questo sistema
    shared_dirs   {"nome": "percorso"}: le uniche cartelle accessibili
    writable_dirs ["nome"]: quali di queste si possono modificare (nessuna, se manca)
    max_upload_mb limite per file caricato
"""
import json
import os
import secrets
import socket
from pathlib import Path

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


class Config(dict):
    """Un dizionario che sa dove va salvato."""
    def __init__(self, path, data):
        super().__init__(data)
        self.path = Path(path)

    @classmethod
    def load(cls, path=None):
        path = Path(path or default_path())
        if path.exists():
            cfg = cls(path, json.loads(path.read_text(encoding="utf-8")))
            if not isinstance(cfg.get("token"), str) or len(cfg["token"]) < 16:
                raise SystemExit(f"Token mancante o troppo corto in {path}")
            cfg.setdefault("shared_dirs", {})
            return cfg
        # Su Android ~/storage/downloads esiste dopo "termux-setup-storage"
        download = Path.home() / ("storage/downloads" if SYSTEM == "android" else "Downloads")
        cfg = cls(path, {
            "token": secrets.token_urlsafe(32),
            "listen": ["127.0.0.1"],
            "port": 8000,
            "tls": "required",
            "shared_dirs": {"Download": str(download)},
            "writable_dirs": [],
            "max_upload_mb": 500,
        })
        cfg.save()
        return cfg

    def save(self):
        """Permessi stretti prima di scrivere il token, poi rename: mai un file a meta'."""
        self.path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        tmp = self.path.with_name(self.path.name + ".tmp")
        tmp.unlink(missing_ok=True)
        with os.fdopen(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w", encoding="utf-8") as f:
            json.dump(self, f, indent=2, ensure_ascii=False)
        os.replace(tmp, self.path)

    @property
    def tls(self):
        """Una configurazione nata prima della cifratura accetta entrambe, finche' l'app non e' passata."""
        mode = self.get("tls", "optional")
        if mode not in TLS_MODES:
            raise SystemExit(f'"tls" deve essere uno tra: {", ".join(TLS_MODES)}')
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
