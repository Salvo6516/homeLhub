"""Statistics of a Linux or Windows PC, with psutil."""
import json
import os
import platform
import re
import socket
import threading
import time
import urllib.request

import psutil

from homelhub_agent import ui
from . import nvidia

# --- CPU sampling in the background -----------------------------------------
# cpu_percent measures the usage since the previous call. If we did it inside
# /stats, several clients (or several open apps) would "steal" the starting
# point from each other, getting tiny intervals and noisy values.
# A single thread measures at fixed intervals; /stats only reads the last value.
CPU_SAMPLE_SECONDS = 1.0
_cpu_lock = threading.Lock()
_cpu_per_core: list[float] = []
_cpu_ready = threading.Event()


def _cpu_sampler():
    global _cpu_per_core
    psutil.cpu_percent(interval=None, percpu=True)   # first "empty" call
    while True:
        # interval=N blocks the thread for N seconds and measures exactly that interval
        values = psutil.cpu_percent(interval=CPU_SAMPLE_SECONDS, percpu=True)
        with _cpu_lock:
            _cpu_per_core = values
        _cpu_ready.set()


# --- CPU temperature on Windows (optional) ----------------------------------
# Needs LibreHardwareMonitor open (as administrator) with the Remote Web Server
# on (Options > Remote Web Server > Run). Reads http://127.0.0.1:8085/data.json
LHM_URL = "http://127.0.0.1:8085/data.json"
_lhm_cache = (0.0, None)      # (timestamp, value)
_lhm_failed_at = 0.0


def _parse_celsius(text: str) -> float | None:
    """'55,0 °C' or '55.0 °C' -> 55.0 (the decimal mark depends on the language of Windows)."""
    if "°C" not in text:
        return None
    m = re.search(r"-?\d+(?:[.,]\d+)?", text)
    return float(m.group().replace(",", ".")) if m else None


def _find_cpu_temps(node: dict, in_cpu: bool = False) -> list[tuple[str, float]]:
    """Walks the tree of the sensors and collects (name, value) of the temperatures under the CPU."""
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
    if now - _lhm_cache[0] < 2:                 # short cache: do not hammer LHM
        return _lhm_cache[1]
    if now - _lhm_failed_at < 30:               # do not try again at every request if it is off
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
    # Last value of the background sampler (at most ~1 s of waiting at the first start)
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
    # Temperature: available only on Linux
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
    try:
        s = psutil.swap_memory()
        swap = s.total, s.used, s.percent
    except (OSError, RuntimeError):     # Windows with the performance counters turned off
        swap = 0, 0, 0.0
    return {
        "total_bytes": m.total,
        "used_bytes": m.used,
        "available_bytes": m.available,
        "usage_percent": m.percent,
        "swap_total_bytes": swap[0],
        "swap_used_bytes": swap[1],
        "swap_percent": swap[2],
    }

def _linux_plugged():
    """psutil returns None with limited charging or "Not charging": read from sysfs."""
    if platform.system() != "Linux":
        return None
    root = "/sys/class/power_supply"
    try:
        names = os.listdir(root)
    except OSError:
        return None
    for n in names:                      # power supply (type Mains)
        try:
            if open(f"{root}/{n}/type").read().strip() == "Mains":
                return open(f"{root}/{n}/online").read().strip() == "1"
        except OSError:
            pass
    for n in names:                      # fallback: state of the battery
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
    """Laptop: battery data. Desktop (no battery): {"present": False}."""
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
        "secs_left": secs if secs >= 0 else None,   # -1 unknown, -2 unlimited (charging)
    }

IGNORED_FSTYPES = {"squashfs", "overlay", "tmpfs", "devtmpfs"}


def disks_info() -> list:
    """One entry per physical partition (btrfs mounts several subvolumes on the same device)."""
    seen = {}
    for p in psutil.disk_partitions(all=False):
        if p.fstype.lower() in IGNORED_FSTYPES:
            continue
        # If the partition was already seen, keep the shortest mountpoint (e.g. "/")
        if p.device in seen and len(seen[p.device].mountpoint) <= len(p.mountpoint):
            continue
        seen[p.device] = p

    disks = []
    for p in seen.values():
        try:
            u = psutil.disk_usage(p.mountpoint)
        except (PermissionError, OSError):
            continue  # e.g. empty CD drive on Windows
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


def stats(req=None):
    gpus = nvidia.gpus()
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
        "gpus": gpus,
        "gpu_available": bool(gpus),
    }


def setup(ctx):
    ctx.page([ui.stats()])
    ctx.background(_cpu_sampler)
    ctx.get("/stats", stats)
