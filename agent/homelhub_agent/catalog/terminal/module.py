"""Terminal: the app talks to the SSH server of the device. Here we only say where it is and how to recognize it."""
import base64
import getpass
import hashlib
import os
import re
import socket
from pathlib import Path

from homelhub_agent import ui
from homelhub_agent.i18n import t
from homelhub_agent.system import SYSTEM

FOLDER = Path(os.environ.get("ProgramData", r"C:\ProgramData")) / "ssh" if SYSTEM == "windows" else Path("/etc/ssh")
HELP = {
    "linux": "Turn on the SSH server with  sudo systemctl enable --now sshd  (on Debian and Ubuntu it is "
             "called ssh, and openssh-server may have to be installed first).",
    "windows": "In Settings > System > Optional features add OpenSSH Server. Then, in PowerShell as "
               "administrator:  Start-Service sshd; Set-Service sshd -StartupType Automatic",
}


def port(folder=None):
    """The first port written in the configuration, or 22. Files that cannot be read are skipped."""
    folder = folder or FOLDER
    for file in [*sorted((folder / "sshd_config.d").glob("*.conf")), folder / "sshd_config"]:
        try:
            found = re.search(r"^\s*Port[\s=]+(\d{1,5})\b", file.read_text(errors="replace"), re.I | re.M)
        except OSError:
            continue
        if found and 0 < int(found[1]) < 65536:
            return int(found[1])
    return 22


def keys(folder=None):
    """The fingerprints as OpenSSH writes them: SHA256:... Everyone can read the public keys."""
    found = []
    for file in sorted((folder or FOLDER).glob("ssh_host_*_key.pub")):
        try:
            raw = base64.b64decode(file.read_text().split()[1])
        except (OSError, ValueError, IndexError):
            continue
        found.append("SHA256:" + base64.b64encode(hashlib.sha256(raw).digest()).decode().rstrip("="))
    return found


def running(number):
    try:
        import psutil
        return any(c.status == psutil.CONN_LISTEN and c.laddr.port == number for c in psutil.net_connections("tcp"))
    except Exception:               # without psutil, or without permission
        try:
            socket.create_connection(("127.0.0.1", number), 1).close()
            return True
        except OSError:
            return False


def ssh(req):
    number = port()
    on = running(number)
    return {"port": number, "user": getpass.getuser(), "running": on, "keys": keys(), "help": None if on else t(HELP[SYSTEM])}


def setup(ctx):
    ctx.get("/ssh", ssh)
    ctx.page([ui.terminal()])
