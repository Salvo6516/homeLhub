"""
Agent di diagnostica (Fase 1) - Windows + Linux
Espone le statistiche del dispositivo come JSON su /stats

Avvio:  python agent.py
        python agent.py --host 100.64.0.11 --port 8000
"""
import argparse
import ipaddress
import json
import platform
import re
import socket
import threading
import time
import urllib.request

import psutil
import uvicorn
from fastapi import Depends, FastAPI
from fastapi.middleware.cors import CORSMiddleware
from fileshare import CFG, CONFIG_PATH, require_token, router as files_router
from media import router as media_router
from notifications import router as notifications_router

# --- GPU NVIDIA (opzionale: se non c'e', l'agent funziona lo stesso) ---------
try:
    import pynvml
    pynvml.nvmlInit()
    GPU_OK = True
except Exception as e:
    GPU_OK = False
    GPU_ERROR = str(e)

app = FastAPI(title="Device Agent")

# Serve alla dashboard (altra origine nel browser). In Fase 4 lo restringeremo.
app.add_middleware(
    CORSMiddleware,
    allow_origin_regex=r"^http://(100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])(\.\d{1,3}){2}|localhost|127\.0\.0\.1)(:\d+)?$",
    allow_methods=["GET", "PUT", "POST"],
    allow_headers=["Authorization"],
)
app.include_router(files_router)
app.include_router(media_router)
app.include_router(notifications_router)


# --- Campionamento CPU in background -----------------------------------------
# cpu_percent misura l'uso dalla chiamata precedente. Se lo facessimo dentro
# /stats, piu' client (o piu' schede della dashboard) si "ruberebbero" il punto
# di partenza a vicenda, ottenendo intervalli minuscoli e valori rumorosi.
# Un solo thread misura a intervalli fissi; /stats legge soltanto l'ultimo valore.
CPU_SAMPLE_SECONDS = 1.0
_cpu_lock = threading.Lock()
_cpu_per_core: list[float] = []
_cpu_ready = threading.Event()


def _cpu_sampler():
    global _cpu_per_core
    psutil.cpu_percent(interval=None, percpu=True)   # prima chiamata "a vuoto"
    while True:
        # interval=N blocca il thread per N secondi e misura esattamente quell'intervallo
        values = psutil.cpu_percent(interval=CPU_SAMPLE_SECONDS, percpu=True)
        with _cpu_lock:
            _cpu_per_core = values
        _cpu_ready.set()


threading.Thread(target=_cpu_sampler, daemon=True, name="cpu-sampler").start()


def tailscale_ip() -> str | None:
    """Cerca l'IP Tailscale (range 100.64.0.0/10) tra le interfacce di rete."""
    cgnat = ipaddress.ip_network("100.64.0.0/10")
    for addrs in psutil.net_if_addrs().values():
        for a in addrs:
            if a.family == socket.AF_INET and ipaddress.ip_address(a.address) in cgnat:
                return a.address
    return None



# --- Temperatura CPU su Windows (opzionale) ----------------------------------
# Richiede LibreHardwareMonitor aperto (come amministratore) con il Remote Web Server
# attivo (Options > Remote Web Server > Run). Legge http://127.0.0.1:8085/data.json
LHM_URL = "http://127.0.0.1:8085/data.json"
_lhm_cache = (0.0, None)      # (timestamp, valore)
_lhm_failed_at = 0.0


def _parse_celsius(text: str) -> float | None:
    """'55,0 °C' o '55.0 °C' -> 55.0 (il separatore decimale dipende dalla lingua di Windows)."""
    if "°C" not in text:
        return None
    m = re.search(r"-?\d+(?:[.,]\d+)?", text)
    return float(m.group().replace(",", ".")) if m else None


def _find_cpu_temps(node: dict, in_cpu: bool = False) -> list[tuple[str, float]]:
    """Scorre l'albero dei sensori e raccoglie (nome, valore) delle temperature sotto la CPU."""
    in_cpu = in_cpu or "cpu" in str(node.get("ImageURL", "")).lower()
    found = []
    if in_cpu:
        value = _parse_celsius(str(node.get("Value", "")))
        if value is not None:
            found.append((str(node.get("Text", "")), value))
    for child in node.get("Children", []):
        found += _find_cpu_temps(child, in_cpu)
    return found


def windows_cpu_temp():
    global _lhm_cache, _lhm_failed_at
    if platform.system() != "Windows":
        return None
    now = time.time()
    if now - _lhm_cache[0] < 2:                 # cache breve: non martellare LHM
        return _lhm_cache[1]
    if now - _lhm_failed_at < 30:               # non riprovare a ogni richiesta se e' spento
        return None
    try:
        with urllib.request.urlopen(LHM_URL, timeout=1.5) as r:
            temps = _find_cpu_temps(json.load(r))
    except Exception:
        _lhm_failed_at = now
        return None
    value = None
    for name, v in temps:
        if name == "CPU Package":
            value = v
            break
    if value is None and temps:
        value = max(v for _, v in temps)
    _lhm_cache = (now, value)
    return value


def cpu_info() -> dict:
    freq = psutil.cpu_freq()
    # Ultimo valore del campionatore in background (al massimo ~1 s di attesa al primo avvio)
    _cpu_ready.wait(timeout=CPU_SAMPLE_SECONDS + 1)
    with _cpu_lock:
        per_core = list(_cpu_per_core) or [0.0] * (psutil.cpu_count(logical=True) or 1)
    data = {
        "usage_percent": round(sum(per_core) / len(per_core), 1),
        "per_core_percent": per_core,
        "cores_physical": psutil.cpu_count(logical=False),
        "cores_logical": psutil.cpu_count(logical=True),
        "freq_mhz": round(freq.current) if freq else None,
        "temperature_c": None,
    }
    # Temperatura: disponibile solo su Linux
    if hasattr(psutil, "sensors_temperatures"):
        try:
            temps = psutil.sensors_temperatures()
            for key in ("coretemp", "k10temp", "cpu_thermal"):
                if key in temps and temps[key]:
                    data["temperature_c"] = temps[key][0].current
                    break
        except Exception:
            pass
    if data["temperature_c"] is None:
        data["temperature_c"] = windows_cpu_temp()
    return data


def ram_info() -> dict:
    m = psutil.virtual_memory()
    s = psutil.swap_memory()
    return {
        "total_bytes": m.total,
        "used_bytes": m.used,
        "available_bytes": m.available,
        "usage_percent": m.percent,
        "swap_total_bytes": s.total,
        "swap_used_bytes": s.used,
        "swap_percent": s.percent,
    }

def _linux_plugged():
    """psutil restituisce None con carica limitata o "Not charging": leggo da sysfs."""
    import os
    if platform.system() != "Linux":
        return None
    root = "/sys/class/power_supply"
    try:
        names = os.listdir(root)
    except OSError:
        return None
    for n in names:                      # alimentatore (tipo Mains)
        try:
            if open(f"{root}/{n}/type").read().strip() == "Mains":
                return open(f"{root}/{n}/online").read().strip() == "1"
        except OSError:
            pass
    for n in names:                      # ripiego: stato della batteria
        try:
            st = open(f"{root}/{n}/status").read().strip().lower()
        except OSError:
            continue
        if st == "discharging":
            return False
        if st:
            return True
    return None


def battery_info() -> dict:
    """Portatile: dati batteria. Fisso (nessuna batteria): {"present": False}."""
    try:
        b = psutil.sensors_battery() if hasattr(psutil, "sensors_battery") else None
    except Exception:
        b = None
    if b is None:
        return {"present": False}
    plugged = b.power_plugged
    if plugged is None:
        plugged = _linux_plugged()
    secs = int(b.secsleft)
    return {
        "present": True,
        "percent": round(b.percent, 1),
        "plugged": plugged,                         # True / False / None
        "secs_left": secs if secs >= 0 else None,   # -1 sconosciuto, -2 illimitato (in carica)
    }

IGNORED_FSTYPES = {"squashfs", "overlay", "tmpfs", "devtmpfs"}


def disks_info() -> list:
    """Una voce per partizione fisica (btrfs monta piu' sottovolumi sullo stesso device)."""
    seen = {}
    for p in psutil.disk_partitions(all=False):
        if p.fstype.lower() in IGNORED_FSTYPES:
            continue
        # Se la partizione e' gia' stata vista, tieni il mountpoint piu' corto (es. "/")
        if p.device in seen and len(seen[p.device].mountpoint) <= len(p.mountpoint):
            continue
        seen[p.device] = p

    disks = []
    for p in seen.values():
        try:
            u = psutil.disk_usage(p.mountpoint)
        except (PermissionError, OSError):
            continue  # es. lettore CD vuoto su Windows
        disks.append({
            "device": p.device,
            "mountpoint": p.mountpoint,
            "fstype": p.fstype,
            "total_bytes": u.total,
            "used_bytes": u.used,
            "free_bytes": u.free,
            "usage_percent": u.percent,
        })
    return disks


def gpus_info() -> list:
    if not GPU_OK:
        return []
    gpus = []
    for i in range(pynvml.nvmlDeviceGetCount()):
        h = pynvml.nvmlDeviceGetHandleByIndex(i)
        name = pynvml.nvmlDeviceGetName(h)
        if isinstance(name, bytes):
            name = name.decode()
        util = pynvml.nvmlDeviceGetUtilizationRates(h)
        mem = pynvml.nvmlDeviceGetMemoryInfo(h)
        try:
            temp = pynvml.nvmlDeviceGetTemperature(h, pynvml.NVML_TEMPERATURE_GPU)
        except Exception:
            temp = None
        try:
            power = pynvml.nvmlDeviceGetPowerUsage(h) / 1000  # mW -> W
        except Exception:
            power = None
        gpus.append({
            "index": i,
            "name": name,
            "usage_percent": util.gpu,
            "vram_total_bytes": mem.total,
            "vram_used_bytes": mem.used,
            "vram_usage_percent": round(mem.used / mem.total * 100, 1),
            "temperature_c": temp,
            "power_w": power,
        })
    return gpus


@app.get("/health")
def health():
    return {"status": "ok"}


@app.get("/stats", dependencies=[Depends(require_token)])
def stats():
    return {
        "timestamp": time.time(),
        "device": {
            "hostname": socket.gethostname(),
            "os": f"{platform.system()} {platform.release()}",
            "uptime_seconds": round(time.time() - psutil.boot_time()),
        },
        "cpu": cpu_info(),
        "ram": ram_info(),
        "disks": disks_info(),
        "battery": battery_info(),
        "gpus": gpus_info(),
        "gpu_available": GPU_OK,
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--host", default=None,
                        help="IP su cui ascoltare (default: IP Tailscale rilevato automaticamente)")
    parser.add_argument("--port", type=int, default=8000)
    args = parser.parse_args()

    host = args.host or tailscale_ip() or "127.0.0.1"
    print(f"Agent in ascolto su http://{host}:{args.port}/stats")
    print(f"Token: {CFG['token']}  (config: {CONFIG_PATH})")
    uvicorn.run(app, host=host, port=args.port)
