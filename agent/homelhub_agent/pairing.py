"""Indirizzo da dare all'app: come testo e come codice QR."""
import shutil
import socket
import sys
from urllib.parse import urlencode

from . import tls


def local_ip():
    """L'indirizzo con cui questo dispositivo esce in rete. Non manda nulla."""
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        try:
            s.connect(("192.0.2.1", 9))
            return s.getsockname()[0]
        except OSError:
            return "127.0.0.1"


def address(config):
    """Il primo indirizzo utile da un altro dispositivo."""
    host = next((h for h in config.listen if h not in ("127.0.0.1", "::1", "localhost")), None)
    return local_ip() if host in ("0.0.0.0", "::", None) else host


def show(config, host=None, qr=True):
    host = host or address(config)
    data = {"host": host, "port": config.port, "token": config["token"], "name": config.name}
    fp = None
    if config.tls != "off":
        fp = tls.fingerprint(tls.ensure(config.path.parent)[0])
        data["fp"] = fp
    print(f"Indirizzo: {host}\nPorta:     {config.port}\nToken:     {config['token']}")
    if fp:
        words = tls.pretty(fp).split()
        print("Impronta:  " + "\n           ".join(" ".join(words[i:i + 4]) for i in range(0, 16, 4)))
    if not qr:
        return
    try:
        import qrcode
    except ImportError:
        print("\nPer il codice QR: pip install qrcode")
        return
    code = qrcode.QRCode(border=4)
    code.add_data("homelhub://add?" + urlencode(data))
    code.make()
    width, height = code.modules_count + 8, (code.modules_count + 9) // 2
    if sys.stdout.isatty():
        room = shutil.get_terminal_size()
        if room.columns < width:
            print(f"\nLa finestra è stretta per il codice QR: allargala ad almeno {width} colonne.")
            return
        if room.lines < height:
            print(f"\n(Se il codice non si vede intero, ingrandisci la finestra ad almeno {height + 1} righe)")
    # In un terminale si fissano i colori: scuro su chiaro anche con un tema chiaro.
    code.print_ascii(tty=sys.stdout.isatty(), invert=True)
