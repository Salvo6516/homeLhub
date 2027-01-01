"""Turns on the PCs of the same network with the Wake-on-LAN signal: six 255 bytes and sixteen times the address of the card."""
import json
import os
import re
import socket

from homelhub_agent import ui
from homelhub_agent.i18n import t

FILE = None
PORT = 9


def load():
    try:
        return [(str(n), str(m)) for n, m in json.loads(FILE.read_text(encoding="utf-8"))]
    except (OSError, ValueError, TypeError):
        return []


def save(pcs):
    tmp = FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(pcs, ensure_ascii=False), encoding="utf-8")
    os.replace(tmp, FILE)


def clean(mac):
    """AA:BB:CC:DD:EE:FF from however it is written, or None."""
    digits = re.sub(r"[\s:.-]", "", mac).upper()
    return ":".join(digits[i:i + 2] for i in range(0, 12, 2)) if re.fullmatch(r"[0-9A-F]{12}", digits) else None


def broadcasts():
    """An address for each network we are connected to: the generic one goes out of only one."""
    found = {"255.255.255.255"}
    try:
        import psutil
        found |= {a.broadcast for all_ in psutil.net_if_addrs().values() for a in all_ if a.family == socket.AF_INET and a.broadcast}
    except (ImportError, OSError, RuntimeError):    # there is no psutil on phones
        pass
    return found


def send(mac):
    packet = b"\xff" * 6 + bytes.fromhex(mac.replace(":", "")) * 16
    sent, why = 0, None
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        for address in broadcasts():
            try:
                s.sendto(packet, (address, PORT))
                sent += 1
            except OSError as e:
                why = e.strerror or e
    if not sent:
        raise ui.Problem(t("Signal not sent: {why}", why=why))


def page():
    return [
        ui.items([ui.item(n, m, buttons=[ui.button(t("Turn on"), "wake", m), ui.button(t("Remove"), "forget", m, confirm=t("Remove {n} from the list?", n=n))])
                  for n, m in load()], empty=t("No PCs yet: add one below.")),
        ui.title(t("Add a PC")),
        ui.field("name", t("Name")),
        ui.field("mac", t("MAC address"), hint="AA:BB:CC:DD:EE:FF"),
        ui.button(t("Add"), "add"),
        ui.text(t("The MAC address is the one of the network card of the PC. On Windows it is shown by  ipconfig "
                  "/all  under Physical Address, on Linux by  ip link.  Wake-on-LAN must be enabled on the PC.")),
    ]


def add(value, fields):
    name, mac = fields.get("name", "").strip()[:60], clean(fields.get("mac", ""))
    if not name:
        raise ui.Problem(t("Type the name of the PC"))
    if not mac:
        raise ui.Problem(t("The MAC address has twelve digits, for example AA:BB:CC:DD:EE:FF"))
    save([p for p in load() if p[1] != mac] + [(name, mac)])
    return t("{name} added", name=name)


def known(mac):
    """Only the PCs of the list."""
    found = next((n for n, m in load() if m == mac), None)
    if found is None:
        raise ui.Problem(t("This PC is no longer in the list"))
    return found


def wake(mac, fields):
    name = known(mac)
    send(mac)
    return t("Signal sent to {name}. It may take a minute to turn on", name=name)


def forget(mac, fields):
    known(mac)
    save([p for p in load() if p[1] != mac])


def setup(ctx):
    global FILE
    FILE = ctx.data / "pcs.json"
    ctx.page(page, refresh=10)
    ctx.action("add", add)
    ctx.action("wake", wake)
    ctx.action("forget", forget)
