"""
Configurazione: un file JSON leggibile solo dal proprietario. NON metterlo su Git, NON copiarlo tra dispositivi.

    token         segreto da inserire nell'app
    name          nome del dispositivo (se manca, quello del sistema)
    listen        indirizzi su cui ascoltare, es. ["192.168.1.10"]; ["0.0.0.0"] = tutte le reti
    port          porta (8000)
    tls           "required": solo connessioni cifrate; "optional": anche in chiaro, per le app non ancora
                  aggiornate; "off": mai cifrate, solo dietro un proxy che cifra
    modules       moduli accesi, tra quelli installati nella cartella modules/
    profile       phone, pc o server: l'ordine in cui l'app mostra i moduli, e quali mettere la prima volta
    remote_install  true: chi ha il token puo' installare e togliere i moduli del catalogo
    format        2 da quando i moduli si installano: serve a riconoscere una configurazione di prima
    shared_dirs   {"nome": "percorso"}: le uniche cartelle accessibili (tranne quelle con dentro chiavi: why_closed)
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


def _real(path):
    return Path(os.path.realpath(os.path.expanduser(path)))


def why_closed(folder, config_path=None):
    """Il motivo per cui una cartella non si condivide, o None. Chi leggesse il token o le chiavi SSH potrebbe
    fare tutto cio' che puo' fare l'utente: vale quindi anche per la home e per il disco intero, che le contengono."""
    here = _real(folder)
    config = Path(config_path or default_path())
    # I moduli sono programmi: chi li cambia comanda il dispositivo.
    secret = [config, config.with_name("modules"), config.with_name("modules-data"), "~/.ssh", "~/.gnupg"]
    if SYSTEM == "linux":
        secret.append(default_path().parent.with_name("homelhub"))      # i token degli altri dispositivi
    for s in map(_real, secret):
        if here == s or here in s.parents or s in here.parents:
            return "Qui ci sono le chiavi e le password di questo dispositivo: condividi una cartella più piccola, per esempio Documenti"
    return None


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
