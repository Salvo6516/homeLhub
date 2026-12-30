#!/usr/bin/env python3
"""
Agent di diagnostica (Fase 3 + 4) - Android / Termux
Stesso JSON dell'agent desktop su /stats e /health, piu' token e file (/files/*).
Solo libreria standard.

Avvio:   python agent_android.py --host 100.64.0.13 --name telefono1
Verifica: python agent_android.py --check     (mostra cosa Android permette di leggere)
Prima volta con i file: termux-setup-storage  (poi controlla agent_config.json)
"""
import argparse
import json
import os
import re
import shutil
import socket
import subprocess
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlsplit

import fileshare_lite as fs
import media_lite as ml
import notifications_lite as nl


# ---------------------------------------------------------------- utilita'
def read(path):
    try:
        with open(path) as f:
            return f.read()
    except Exception:
        return None


def run(cmd, timeout=6):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout).stdout
    except Exception:
        return None


# ---------------------------------------------------------------- CPU
# Da Android 8 /proc/stat e' di solito negato alle app. Provo prima quello,
# poi il riepilogo di `top`. Se nessuno funziona, usage_percent resta null.
_cpu = {"total": None, "cores": [], "method": None}
_cpu_lock = threading.Lock()


def _proc_stat():
    txt = read("/proc/stat")
    if not txt:
        return None
    res = {}
    for line in txt.splitlines():
        if line.startswith("cpu"):
            p = line.split()
            v = [int(x) for x in p[1:9]]
            res[p[0]] = (sum(v), v[3] + v[4])   # (totale, idle+iowait)
    return res or None


def _top_usage():
    # Il primo campione di top e' senza riferimento (0%): serve il secondo.
    out = run(["top", "-b", "-n", "2", "-d", "1"], timeout=8)
    if not out:
        return None
    found = re.findall(r"(\d+)%cpu.*?(\d+)%idle", out)
    if not found or int(found[-1][0]) == 0:
        return None
    total, idle = int(found[-1][0]), int(found[-1][1])
    if idle == total:
        # Android nasconde /proc/stat: top mostra solo "idle" anche sotto carico.
        # Meglio "non disponibile" che uno 0% falso.
        return None
    return round((total - idle) / total * 100, 1)


def _cpu_sampler():
    while True:
        a = _proc_stat()
        if a:
            time.sleep(1.0)
            b = _proc_stat()
            if b:
                def pct(k):
                    dt = b[k][0] - a[k][0]
                    return round((1 - (b[k][1] - a[k][1]) / dt) * 100, 1) if dt > 0 else 0.0
                cores = sorted((k for k in b if k != "cpu"), key=lambda k: int(k[3:]))
                with _cpu_lock:
                    _cpu.update(total=pct("cpu"), cores=[pct(k) for k in cores], method="/proc/stat")
            continue
        val = _top_usage()
        with _cpu_lock:
            _cpu.update(total=val, cores=[], method="top" if val is not None else None)
        time.sleep(2.0)


# ---------------------------------------------------------------- batteria / temperatura
_bat = (0.0, None)


def battery():
    global _bat
    if time.time() - _bat[0] < 10:
        return _bat[1]
    data = None
    if shutil.which("termux-battery-status"):
        out = run(["termux-battery-status"], timeout=5)
        try:
            data = json.loads(out)
        except Exception:
            data = None
    _bat = (time.time(), data)
    return data

def battery_info():
    b = battery()
    if not b:
        return None
    plugged = str(b.get("plugged", "")).upper()
    status = str(b.get("status", "")).upper()
    return {
        "present": True,
        "percent": b.get("percentage"),
        "plugged": plugged not in ("", "UNPLUGGED"),
        "charging": status == "CHARGING",
        "status": status,
        "temperature_c": b.get("temperature"),
        "health": b.get("health"),
    }


def cpu_temp():
    best = None
    for tz in glob.glob("/sys/class/thermal/thermal_zone*"):
        t = read(tz + "/type")
        v = read(tz + "/temp")
        if not t or not v:
            continue
        try:
            x = float(v.strip())
        except ValueError:
            continue
        x = x / 1000 if x > 200 else x
        if any(k in t.lower() for k in ("cpu", "soc", "tsens", "mtktscpu")):
            return round(x, 1)
        best = best or round(x, 1)
    if best is not None:
        return best
    b = battery()
    return b.get("temperature") if b else None   # ripiego: temperatura batteria


import glob  # noqa: E402  (usato in cpu_temp)


def cpu_freq_mhz():
    vals = []
    for f in glob.glob("/sys/devices/system/cpu/cpu[0-9]*/cpufreq/scaling_cur_freq"):
        try:
            vals.append(int(read(f).strip()) / 1000)
        except Exception:
            pass
    return round(max(vals)) if vals else None


# ---------------------------------------------------------------- sezioni del JSON
def cpu_info():
    with _cpu_lock:
        total, cores = _cpu["total"], list(_cpu["cores"])
    return {
        "usage_percent": total,
        "per_core_percent": cores,
        "cores_physical": None,
        "cores_logical": os.cpu_count(),
        "freq_mhz": cpu_freq_mhz(),
        "temperature_c": cpu_temp(),
    }


def ram_info():
    txt = read("/proc/meminfo") or ""
    m = {k: int(v) * 1024 for k, v in re.findall(r"^(\w+):\s+(\d+) kB", txt, re.M)}
    total = m.get("MemTotal", 0)
    avail = m.get("MemAvailable", m.get("MemFree", 0))
    st, sf = m.get("SwapTotal", 0), m.get("SwapFree", 0)
    return {
        "total_bytes": total,
        "used_bytes": total - avail,
        "available_bytes": avail,
        "usage_percent": round((total - avail) / total * 100, 1) if total else 0,
        "swap_total_bytes": st,
        "swap_used_bytes": st - sf,
        "swap_percent": round((st - sf) / st * 100, 1) if st else 0,
    }


def disks_info():
    out, seen = [], set()
    for path, label in ((os.path.expanduser("~"), "/data"),
                        ("/storage/emulated/0", "/storage/emulated/0")):
        try:
            s = os.statvfs(path)
        except Exception:
            continue
        total, free = s.f_blocks * s.f_frsize, s.f_bavail * s.f_frsize
        if not total or (total, free) in seen:
            continue
        seen.add((total, free))
        used = total - s.f_bfree * s.f_frsize
        out.append({
            "device": label, "mountpoint": label, "fstype": "android",
            "total_bytes": total, "used_bytes": used, "free_bytes": free,
            "usage_percent": round(used / total * 100, 1),
        })
    return out


def android_release():
    v = (run(["getprop", "ro.build.version.release"]) or "").strip()
    return f"Android {v}" if v else "Android"


def uptime():
    t = read("/proc/uptime")
    try:
        return round(float(t.split()[0]))
    except Exception:
        return 0

# ---------------------------------------------------------------- multimedia
# Termux non puo' controllare i lettori delle altre app: lo fa l'app HomeLhub (media_lite).
# Senza l'app da qui si regola solo il volume.
def _music_stream():
    if not shutil.which("termux-volume"):
        return None
    try:
        streams = json.loads(run(["termux-volume"], timeout=5))
    except Exception:
        return None
    return next((s for s in streams if s.get("stream") == "music" and s.get("max_volume")), None)


def media_status():
    from_app = ml.status()
    if from_app:
        return from_app
    m = _music_stream()
    pct = round(m["volume"] / m["max_volume"] * 100) if m else None
    return {
        "available": False,
        "reason": "Per i controlli completi serve l'app HomeLhub su questo telefono, con l'accesso alle notifiche: qui si regola solo il volume.",
        "player": None, "state": "none",
        "title": None, "artist": None, "album": None, "position_s": None, "length_s": None,
        "can": {"play_pause": False, "next": False, "previous": False, "volume": pct is not None, "mute": False},
        "volume_percent": pct, "muted": None,
    }


def media_command(action, value):
    if ml.command(action, value):
        return {"ok": True}
    if action != "volume":
        raise fs.HttpError(501, "Serve l'app HomeLhub attiva su questo telefono: senza si regola solo il volume")
    try:
        pct = max(0, min(100, int(value)))
    except (TypeError, ValueError):
        raise fs.HttpError(400, "Serve value tra 0 e 100")
    m = _music_stream()
    if not m:
        raise fs.HttpError(503, "termux-volume non disponibile (serve Termux:API)")
    run(["termux-volume", "music", str(round(pct / 100 * m["max_volume"]))])
    return {"ok": True}

def build_stats(name):
    return {
        "timestamp": time.time(),
        "device": {"hostname": name, "os": android_release(), "uptime_seconds": uptime()},
        "cpu": cpu_info(),
        "ram": ram_info(),
        "disks": disks_info(),
        "gpus": [],
        "gpu_available": False,
        "battery": battery_info(),
    }


# ---------------------------------------------------------------- server
def make_handler(name):
    class H(BaseHTTPRequestHandler):
        timeout = 120   # un client fermo a meta' upload non blocca il thread per sempre

        def _send(self, code, body):
            raw = json.dumps(body).encode()
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)

        def _send_jpeg(self, data):
            self.send_response(200)
            self.send_header("Content-Type", "image/jpeg")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def _route(self, method):
            u = urlsplit(self.path)
            q = {k: v[0] for k, v in parse_qs(u.query).items()}
            root, rel = q.get("root", ""), q.get("path", "")
            try:
                if u.path == "/health" and method == "GET":
                    return self._send(200, {"status": "ok"})
                fs.require_token(self.headers)
                if method == "GET" and u.path == "/stats":
                    return self._send(200, build_stats(name))
                if method == "GET" and u.path == "/info":
                    return self._send(200, {"name": name, "type": "android",
                                            "features": ["stats", "files", "media", "notifications"]})
                if (method, u.path) in fs.ops.ROUTES:
                    return self._send(200, fs.ops.ROUTES[method, u.path](fs.CFG, q))
                if method == "GET" and u.path == "/files/thumb":
                    return self._send_jpeg(fs.ops.thumb(fs.CFG, root, rel))
                if method == "GET" and u.path == "/files/roots":
                    return self._send(200, fs.roots())
                if method == "GET" and u.path == "/files/list":
                    return self._send(200, fs.list_dir(root, rel))
                if method == "GET" and u.path == "/files/download":
                    return fs.send_download(self, root, rel)
                if method == "PUT" and u.path == "/files/upload":
                    ow = q.get("overwrite", "false").lower() == "true"
                    return self._send(200, fs.receive_upload(self, root, rel, q.get("name", ""), ow))
                if method == "POST" and u.path == "/files/mkdir":
                    return self._send(200, fs.make_dir(root, rel, q.get("name", "")))
                if method == "GET" and u.path == "/media/status":
                    return self._send(200, media_status())
                if method == "GET" and u.path == "/media/art":
                    return self._send_jpeg(ml.art(q.get("key")))
                if method == "POST" and u.path == "/media/command":
                    return self._send(200, media_command(q.get("action", ""), q.get("value")))
                if method == "POST" and u.path == "/media/session":
                    return self._send(200, ml.receive(self))
                if method == "GET" and u.path == "/media/commands":
                    return self._send(200, ml.commands(q.get("wait")))
                if method == "GET" and u.path == "/notifications":
                    return self._send(200, nl.status())
                if method == "POST" and u.path == "/notifications":
                    return self._send(200, nl.receive(self))
                raise fs.HttpError(404, "Non trovato")
            except fs.HttpError as e:
                self._send(e.code, {"detail": e.detail})
            except (BrokenPipeError, ConnectionResetError):
                pass   # il client ha chiuso a meta' trasferimento

        def do_GET(self):
            self._route("GET")

        def do_PUT(self):
            self._route("PUT")

        def do_POST(self):
            self._route("POST")

        def log_message(self, *a):
            pass
    return H


def tailscale_ip():
    try:
        import ipaddress
        import psutil  # opzionale
        net = ipaddress.ip_network("100.64.0.0/10")
        for addrs in psutil.net_if_addrs().values():
            for a in addrs:
                if a.family == socket.AF_INET and ipaddress.ip_address(a.address) in net:
                    return a.address
    except Exception:
        pass
    return None


def check():
    print("/proc/stat leggibile :", bool(_proc_stat()))
    print("top (riepilogo CPU)  :", _top_usage())
    print("/proc/meminfo        :", bool(read("/proc/meminfo")))
    print("RAM                  :", ram_info())
    print("Dischi               :", disks_info())
    print("Temperatura CPU      :", cpu_temp())
    print("Frequenza MHz        :", cpu_freq_mhz())
    print("Batteria (termux-api):", battery())
    print("Android              :", android_release())


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", default=None, help="IP Tailscale del telefono, es. 100.64.0.13")
    ap.add_argument("--port", type=int, default=8000)
    ap.add_argument("--name", default="android", help="nome mostrato nell'app")
    ap.add_argument("--check", action="store_true", help="stampa cosa Android permette di leggere")
    args = ap.parse_args()

    if args.check:
        check()
        raise SystemExit

    host = args.host or tailscale_ip()
    if not host:
        raise SystemExit("IP Tailscale non rilevato: passalo con --host 100.64.0.X "
                         "(non ascolto su 0.0.0.0 per non esporre il telefono alla rete di casa)")

    threading.Thread(target=_cpu_sampler, daemon=True, name="cpu-sampler").start()
    print(f"Agent Android in ascolto su http://{host}:{args.port}/stats")
    print(f"Token: {fs.CFG['token']}  (config: {fs.CONFIG_PATH})")
    for n, p in fs.missing_dirs():
        print(f"ATTENZIONE: la cartella condivisa '{n}' non esiste ({p}). "
              "Esegui termux-setup-storage o correggi agent_config.json")
    ThreadingHTTPServer((host, args.port), make_handler(args.name)).serve_forever()
