"""Certificato di questo dispositivo, creato qui al primo avvio. L'app lo riconosce dall'impronta."""
import ctypes
import ctypes.util
import hashlib
import os
import shutil
import ssl
import subprocess
import tempfile
from pathlib import Path

from .system import QUIET

DAYS = 7300


class NoTls(Exception):
    pass


def _libcrypto():
    """La stessa OpenSSL che usa Python: su Android sta nell'app, su Windows accanto a Python."""
    names = ("libcrypto_python.so", ctypes.util.find_library("crypto"), "libcrypto-3.dll", "libcrypto-3-x64.dll")
    for name in filter(None, names):
        try:
            lib = ctypes.CDLL(name)
            lib.EVP_PKEY_Q_keygen       # da OpenSSL 3
            return lib
        except (OSError, AttributeError):
            continue
    raise NoTls("libreria OpenSSL non trovata")


def _native(cert, key):
    c, ptr = _libcrypto(), ctypes.c_void_p

    def call(name, *args, result=ctypes.c_int):
        fn = getattr(c, name)
        fn.restype = result
        out = fn(*args)
        if not out:
            raise NoTls(f"OpenSSL: {name} non riuscita")
        return ptr(out) if result is ptr else out

    def text(write):
        """Cio' che una funzione PEM scrive, in memoria."""
        bio = call("BIO_new", call("BIO_s_mem", result=ptr), result=ptr)
        try:
            write(bio)
            buf = ctypes.create_string_buffer(8192)
            size = call("BIO_read", bio, buf, len(buf))
            return buf.raw[:size]
        finally:
            c.BIO_free_all(bio)

    pkey = call("EVP_PKEY_Q_keygen", None, None, ctypes.c_char_p(b"EC"), ctypes.c_char_p(b"P-256"), result=ptr)
    x = call("X509_new", result=ptr)
    try:
        call("X509_set_version", x, ctypes.c_long(2))
        serial = int.from_bytes(os.urandom(8), "big") >> 1 | 1
        call("ASN1_INTEGER_set_uint64", call("X509_get_serialNumber", x, result=ptr), ctypes.c_uint64(serial))
        call("X509_gmtime_adj", call("X509_getm_notBefore", x, result=ptr), ctypes.c_long(-86400), result=ptr)
        call("X509_time_adj_ex", call("X509_getm_notAfter", x, result=ptr), DAYS, ctypes.c_long(0), None, result=ptr)
        call("X509_set_pubkey", x, pkey)
        name = call("X509_get_subject_name", x, result=ptr)
        call("X509_NAME_add_entry_by_txt", name, b"CN", 0x1001, b"HomeLhub", -1, -1, 0)
        call("X509_set_issuer_name", x, name)
        call("X509_sign", x, pkey, call("EVP_sha256", result=ptr))
        key.write_bytes(text(lambda b: call("PEM_write_bio_PrivateKey", b, pkey, None, None, 0, None, None)))
        cert.write_bytes(text(lambda b: call("PEM_write_bio_X509", b, x)))
    finally:
        c.X509_free(x)
        c.EVP_PKEY_free(pkey)


def _openssl(cert, key):
    r = subprocess.run(
        ["openssl", "req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1", "-nodes",
         "-keyout", str(key), "-out", str(cert), "-days", str(DAYS), "-subj", "/CN=HomeLhub"],
        capture_output=True, text=True, timeout=30, **QUIET)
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
        for make in (_native, _openssl, _library):
            try:
                make(tmp / "cert.pem", tmp / "key.pem")
                context(tmp / "cert.pem", tmp / "key.pem")      # si leggono davvero?
                break
            except (NoTls, OSError, ImportError, subprocess.SubprocessError):
                continue
        else:
            raise NoTls("Non riesco a creare il certificato: installa openssl (in Termux: pkg install "
                        "openssl-tool) oppure: pip install cryptography")
        os.chmod(tmp / "key.pem", 0o600)
        os.replace(tmp / "key.pem", key)
        os.replace(tmp / "cert.pem", cert)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    return cert, key


def fingerprint(cert):
    return hashlib.sha256(ssl.PEM_cert_to_DER_cert(Path(cert).read_text(encoding="ascii"))).hexdigest()


def pretty(fp):
    """A gruppi di quattro, come la mostra l'app."""
    return " ".join(fp[i:i + 4] for i in range(0, len(fp), 4)).upper()


def context(cert, key):
    c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    c.minimum_version = ssl.TLSVersion.TLSv1_2
    c.load_cert_chain(cert, key)
    return c
