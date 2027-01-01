"""Statistics of an Android phone. Some readings are denied by Android: they stay null."""
import glob
import os
import re
import threading
import time

from homelhub_agent import androidos, ui
from .cpuidle import Reader


# ---------------------------------------------------------------- utilities
def read(path):
    try:
        with open(path) as f:
            return f.read()
    except Exception:
        return None


# ---------------------------------------------------------------- CPU
_cpu = {"total": None, "cores": [], "estimated": False}
_cpu_lock = threading.Lock()


def _cpu_sampler():
    reader = Reader()
    while True:
        cores, estimated = reader.read()
        with _cpu_lock:
            _cpu.update(total=round(sum(cores) / len(cores), 1) if cores else None, cores=cores or [],
                        estimated=estimated)
        time.sleep(1.5 if cores else 5)


# ---------------------------------------------------------------- battery / temperature
def battery_info():
    b = androidos.battery()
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
    b = androidos.battery()
    return b.get("temperature") if b else None   # fallback: battery temperature


def cpu_freq_mhz():
    vals = []
    for f in glob.glob("/sys/devices/system/cpu/cpu[0-9]*/cpufreq/scaling_cur_freq"):
        try:
            vals.append(int(read(f).strip()) / 1000)
        except Exception:
            pass
    return round(max(vals)) or None if vals else None


# ---------------------------------------------------------------- sections of the JSON
def cpu_info():
    with _cpu_lock:
        total, cores, estimated = _cpu["total"], list(_cpu["cores"]), _cpu["estimated"]
    return {
        "usage_percent": total,
        "per_core_percent": cores,
        "estimated": estimated,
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


def build_stats(name):
    return {
        "timestamp": time.time(),
        "device": {"hostname": name, "os": androidos.release(), "uptime_seconds": androidos.uptime()},
        "cpu": cpu_info(),
        "ram": ram_info(),
        "disks": disks_info(),
        "gpus": [],
        "gpu_available": False,
        "battery": battery_info(),
    }


def setup(ctx):
    ctx.page([ui.stats()])
    ctx.background(_cpu_sampler)
    ctx.get("/stats", lambda req: build_stats(ctx.config.name))
