#!/usr/bin/env python3
"""Mostra il codice QR per aggiungere questo dispositivo dall'app (contiene il token).

    python qr.py [--host 100.x.y.z] [--name nome]
"""
import argparse
import json
import socket
import subprocess
from pathlib import Path
from urllib.parse import urlencode

try:
    import qrcode
except ImportError:
    raise SystemExit("Manca la libreria: pip install qrcode")

ap = argparse.ArgumentParser()
ap.add_argument("--host", help="IP Tailscale (obbligatorio su Android)")
ap.add_argument("--port", type=int, default=8000)
ap.add_argument("--name", default=socket.gethostname())
args = ap.parse_args()

config = Path(__file__).with_name("agent_config.json")
if not config.exists():
    raise SystemExit("Manca agent_config.json: avvia prima l'agent.")

host = args.host
if not host:
    try:
        out = subprocess.run(["tailscale", "ip", "-4"], capture_output=True, text=True, timeout=5)
        host = out.stdout.split()[0]
    except (OSError, IndexError, subprocess.TimeoutExpired):
        raise SystemExit("IP Tailscale non rilevato: usa --host 100.x.y.z")

token = json.loads(config.read_text(encoding="utf-8"))["token"]
qr = qrcode.QRCode(border=4)
qr.add_data("homelhub://add?" + urlencode(
    {"host": host, "port": args.port, "token": token, "name": args.name}))
qr.print_ascii(invert=True)
