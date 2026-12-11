"""
Agent di diagnostica (Fase 1) - Windows + Linux
Espone le statistiche del dispositivo come JSON su /stats

Avvio:  python agent.py
        python agent.py --host 100.64.0.11 --port 8000
"""
import argparse
import ipaddress
import platform
import socket
import time

import psutil
import uvicorn
from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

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
app.add_middleware(CORSMiddleware, allow_origins=["*"], allow_methods=["*"], allow_headers=["*"])

# Prima chiamata "a vuoto": cpu_percent misura rispetto alla chiamata precedente
psutil.cpu_percent(interval=None)


def tailscale_ip() -> str | None:
    """Cerca l'IP Tailscale (range 100.64.0.0/10) tra le interfacce di rete."""
    cgnat = ipaddress.ip_network("100.64.0.0/10")
    for addrs in psutil.net_if_addrs().values():
        for a in addrs:
            if a.family == socket.AF_INET and ipaddress.ip_address(a.address) in cgnat:
                return a.address
    return None



# --- Temperatura CPU su Windows (opzionale) ----------------------------------
# Richiede LibreHardwareMonitor aperto (come amministratore): espone i sensori via WMI.
_lhm = None
_lhm_failed_at = 0.0


def windows_cpu_temp():
    global _lhm, _lhm_failed_at
    if platform.system() != "Windows":
        return None
    if _lhm is None:
        if time.time() - _lhm_failed_at < 30:  # non riprovare a ogni richiesta
            return None
        try:
            import wmi
            _lhm = wmi.WMI(namespace="root\\LibreHardwareMonitor")
        except Exception:
            _lhm_failed_at = time.time()
            return None
    try:
        temps = [s for s in _lhm.Sensor() if s.SensorType == "Temperature"
                 and "cpu" in s.Identifier.lower()]
        for s in temps:
            if s.Name == "CPU Package":
                return float(s.Value)
        return max((float(s.Value) for s in temps), default=None)
    except Exception:
        _lhm = None
        _lhm_failed_at = time.time()
        return None


def cpu_info() -> dict:
    freq = psutil.cpu_freq()
    # Una sola lettura: due chiamate ravvicinate misurerebbero un intervallo quasi nullo
    per_core = psutil.cpu_percent(interval=None, percpu=True)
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


@app.get("/stats")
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
    uvicorn.run(app, host=host, port=args.port)
