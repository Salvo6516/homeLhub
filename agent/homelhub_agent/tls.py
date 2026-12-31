"""Certificato di questo dispositivo, creato qui al primo avvio. L'app lo riconosce dall'impronta."""
import hashlib
import os
import shutil
import ssl
import subprocess
import tempfile
from pathlib import Path

DAYS = 7300


class NoTls(Exception):
    pass


def _openssl(cert, key):
    r = subprocess.run(
        ["openssl", "req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1", "-nodes",
         "-keyout", str(key), "-out", str(cert), "-days", str(DAYS), "-subj", "/CN=HomeLhub"],
        capture_output=True, text=True, timeout=30)
    if r.returncode:
        raise NoTls(f"openssl non ha creato il certificato: {r.stderr.strip()[-200:]}")


def _library(cert, key):
    from datetime import datetime, timedelta, timezone
    from cryptography import x509
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import ec
    from cryptography.x509.oid import NameOID
    k = ec.generate_private_key(ec.SECP256R1())
    who = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "HomeLhub")])
    now = datetime.now(timezone.utc)
    c = (x509.CertificateBuilder().subject_name(who).issuer_name(who).public_key(k.public_key())
         .serial_number(x509.random_serial_number())
         .not_valid_before(now - timedelta(days=1)).not_valid_after(now + timedelta(days=DAYS))
         .sign(k, hashes.SHA256()))
    key.write_bytes(k.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                                    serialization.NoEncryption()))
    cert.write_bytes(c.public_bytes(serialization.Encoding.PEM))


def ensure(folder):
    """(certificato, chiave) nella cartella della configurazione. Se manca uno dei due si ricreano."""
    cert, key = Path(folder) / "cert.pem", Path(folder) / "key.pem"
    if cert.exists() and key.exists():
        return cert, key
    if cert.exists() or key.exists():
        raise NoTls(f"In {folder} c'e' solo uno tra cert.pem e key.pem: rimetti l'altro, o toglili entrambi")
    # mkdtemp e' leggibile solo dal proprietario: la chiave non e' mai esposta
    tmp = Path(tempfile.mkdtemp(dir=folder, prefix=".tls-"))
    try:
        if shutil.which("openssl"):
            _openssl(tmp / "cert.pem", tmp / "key.pem")
        else:
            try:
                _library(tmp / "cert.pem", tmp / "key.pem")
            except ImportError:
                raise NoTls("Per la connessione cifrata serve openssl (in Termux: pkg install openssl-tool) "
                            "oppure: pip install cryptography")
        os.chmod(tmp / "key.pem", 0o600)
        os.replace(tmp / "key.pem", key)
        os.replace(tmp / "cert.pem", cert)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    return cert, key


def fingerprint(cert):
    return hashlib.sha256(ssl.PEM_cert_to_DER_cert(Path(cert).read_text())).hexdigest()


def pretty(fp):
    """A gruppi di quattro, come la mostra l'app."""
    return " ".join(fp[i:i + 4] for i in range(0, len(fp), 4)).upper()


def context(cert, key):
    c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    c.minimum_version = ssl.TLSVersion.TLSv1_2
    c.load_cert_chain(cert, key)
    return c
