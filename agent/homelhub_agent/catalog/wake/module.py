"""Accende i PC della stessa rete con il segnale Wake-on-LAN: sei byte 255 e sedici volte l'indirizzo della scheda."""
import json
import os
import re
import socket

from homelhub_agent import ui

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
    """AA:BB:CC:DD:EE:FF da com'e' scritto, o None."""
    digits = re.sub(r"[\s:.-]", "", mac).upper()
    return ":".join(digits[i:i + 2] for i in range(0, 12, 2)) if re.fullmatch(r"[0-9A-F]{12}", digits) else None


def broadcasts():
    """Un indirizzo per ogni rete a cui siamo collegati: quello generico esce da una sola."""
    found = {"255.255.255.255"}
    try:
        import psutil
        found |= {a.broadcast for all_ in psutil.net_if_addrs().values() for a in all_ if a.family == socket.AF_INET and a.broadcast}
    except (ImportError, OSError, RuntimeError):    # sui telefoni psutil non c'e'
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
        raise ui.Problem(f"Segnale non inviato: {why}")


def page():
    return [
        ui.items([ui.item(n, m, buttons=[ui.button("Accendi", "wake", m), ui.button("Togli", "forget", m, confirm=f"Togliere {n} dall'elenco?")])
                  for n, m in load()], empty="Ancora nessun PC: aggiungilo qui sotto."),
        ui.title("Aggiungi un PC"),
        ui.field("name", "Nome"),
        ui.field("mac", "Indirizzo MAC", hint="AA:BB:CC:DD:EE:FF"),
        ui.button("Aggiungi", "add"),
        ui.text("L'indirizzo MAC è quello della scheda di rete del PC. Su Windows si legge con  ipconfig /all  alla voce "
                "Indirizzo fisico, su Linux con  ip link.  Il Wake-on-LAN va abilitato sul PC."),
    ]


def add(value, fields):
    name, mac = fields.get("name", "").strip()[:60], clean(fields.get("mac", ""))
    if not name:
        raise ui.Problem("Scrivi il nome del PC")
    if not mac:
        raise ui.Problem("L'indirizzo MAC ha dodici cifre, per esempio AA:BB:CC:DD:EE:FF")
    save([p for p in load() if p[1] != mac] + [(name, mac)])
    return f"{name} aggiunto"


def known(mac):
    """Solo i PC dell'elenco."""
    found = next((n for n, m in load() if m == mac), None)
    if found is None:
        raise ui.Problem("Questo PC non è più nell'elenco")
    return found


def wake(mac, fields):
    name = known(mac)
    send(mac)
    return f"Segnale mandato a {name}. Può metterci un minuto ad accendersi"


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
