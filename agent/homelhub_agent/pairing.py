"""Address to give to the app: as text and as a QR code."""
import shutil
import socket
import sys
from urllib.parse import urlencode

from . import tls
from .i18n import t


def local_ip():
    """The address this device goes out to the network with. Sends nothing."""
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        try:
            s.connect(("192.0.2.1", 9))
            return s.getsockname()[0]
        except OSError:
            return "127.0.0.1"


def address(config):
    """The first address that is useful from another device."""
    host = next((h for h in config.listen if h not in ("127.0.0.1", "::1", "localhost")), None)
    return local_ip() if host in ("0.0.0.0", "::", None) else host


def show(config, host=None, qr=True):
    host = host or address(config)
    data = {"host": host, "port": config.port, "token": config["token"], "name": config.name}
    fp = None
    if config.tls != "off":
        fp = tls.fingerprint(tls.ensure(config.path.parent)[0])
        data["fp"] = fp
    print(t("Address: {host}\nPort:    {port}\nToken:   {token}", host=host, port=config.port, token=config['token']))
    if fp:
        words = tls.pretty(fp).split()
        print(t("Fingerprint:") + "  " + "\n              ".join(" ".join(words[i:i + 4]) for i in range(0, 16, 4)))
    if not qr:
        return
    try:
        import qrcode
    except ImportError:
        print(t("\nFor the QR code: pip install qrcode"))
        return
    code = qrcode.QRCode(border=4)
    code.add_data("homelhub://add?" + urlencode(data))
    code.make()
    width, height = code.modules_count + 8, (code.modules_count + 9) // 2
    if sys.stdout.isatty():
        room = shutil.get_terminal_size()
        if room.columns < width:
            print(t("\nThe window is too narrow for the QR code: make it at least {width} columns wide.", width=width))
            return
        if room.lines < height:
            print(t("\n(If you cannot see the whole code, make the window at least {height} lines high)", height=height + 1))
    # In a terminal the colors are fixed: dark on light even with a light theme.
    code.print_ascii(tty=sys.stdout.isatty(), invert=True)
