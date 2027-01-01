"""GPU NVIDIA lette dalla libreria che sta nel driver (NVML): non serve installare altro."""
import ctypes
import os
import sys
import threading
import time

RETRY = 60          # s: il driver puo' non essere pronto quando l'agent parte con il computer


class _Use(ctypes.Structure):
    _fields_ = [("gpu", ctypes.c_uint), ("memory", ctypes.c_uint)]


class _Memory(ctypes.Structure):
    _fields_ = [("total", ctypes.c_ulonglong), ("free", ctypes.c_ulonglong), ("used", ctypes.c_ulonglong)]


_lock = threading.Lock()
_lib = None
_tried = None


def _open():
    if sys.platform != "win32":
        return ctypes.CDLL("libnvidia-ml.so.1")
    try:
        return ctypes.CDLL(os.path.join(os.environ["SystemRoot"], "System32", "nvml.dll"))
    except OSError:         # driver di qualche anno fa
        return ctypes.CDLL(os.path.join(os.environ["ProgramFiles"], "NVIDIA Corporation", "NVSMI", "nvml.dll"))


def _ready():
    global _lib, _tried
    with _lock:
        if _lib is None and (_tried is None or time.monotonic() - _tried > RETRY):
            _tried = time.monotonic()
            try:
                lib = _open()
                if lib.nvmlInit_v2() == 0:
                    _lib = lib
            except (OSError, AttributeError, KeyError):
                pass        # niente GPU NVIDIA, o niente driver
        return _lib


def _ask(name, handle, out, *before):
    """Il valore, o None se questa scheda non lo dice."""
    return out if getattr(_lib, name)(handle, *before, ctypes.byref(out)) == 0 else None


def _describe(i, h):
    name = ctypes.create_string_buffer(96)
    named = _lib.nvmlDeviceGetName(h, name, 96) == 0
    use, mem = _ask("nvmlDeviceGetUtilizationRates", h, _Use()), _ask("nvmlDeviceGetMemoryInfo", h, _Memory())
    temp = _ask("nvmlDeviceGetTemperature", h, ctypes.c_uint(), 0)      # 0: il sensore della GPU
    power = _ask("nvmlDeviceGetPowerUsage", h, ctypes.c_uint())         # mW
    return {
        "index": i,
        "name": name.value.decode("utf-8", "replace") if named else "GPU NVIDIA",
        "usage_percent": use and use.gpu,
        "vram_total_bytes": mem and mem.total,
        "vram_used_bytes": mem and mem.used,
        "vram_usage_percent": round(mem.used / mem.total * 100, 1) if mem and mem.total else None,
        "temperature_c": temp and temp.value,
        "power_w": power and power.value / 1000,
    }


def gpus():
    if not _ready():
        return []
    count = ctypes.c_uint()
    if _lib.nvmlDeviceGetCount_v2(ctypes.byref(count)):
        return []
    found = []
    for i in range(count.value):
        h = ctypes.c_void_p()
        if _lib.nvmlDeviceGetHandleByIndex_v2(i, ctypes.byref(h)) == 0:
            found.append(_describe(i, h))
    return found
