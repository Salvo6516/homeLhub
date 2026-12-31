"""
Cio' che si chiede ad Android: batteria, volume, versione, miniature.

Dentro l'app si usano le API di sistema; in Termux (installazioni di prima) i comandi termux-*.
"""
import json
import shutil
import subprocess
import time

try:
    from java import jclass     # presente solo dentro l'app
except ImportError:
    jclass = None
EMBEDDED = jclass is not None


def _app():
    return jclass("com.chaquo.python.Python").getPlatform().getApplication()


def _termux(*cmd):
    if not shutil.which(cmd[0]):
        return None
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=5).stdout
    except (OSError, subprocess.TimeoutExpired):
        return None


_battery = (0.0, None)


def battery():
    """{percentage, plugged, status, temperature}, o None."""
    global _battery
    if _battery[1] is not None and time.monotonic() - _battery[0] < 10:
        return _battery[1]
    if EMBEDDED:
        i = _app().registerReceiver(None, jclass("android.content.IntentFilter")("android.intent.action.BATTERY_CHANGED"))
        level, scale = (i.getIntExtra("level", -1), i.getIntExtra("scale", 100)) if i else (-1, 100)
        data = None if level < 0 or not i.getBooleanExtra("present", True) else {
            "percentage": round(level / scale * 100),
            "plugged": "PLUGGED" if i.getIntExtra("plugged", 0) else "UNPLUGGED",
            "status": {2: "CHARGING", 3: "DISCHARGING", 4: "NOT_CHARGING", 5: "FULL"}.get(
                i.getIntExtra("status", 1), "UNKNOWN"),
            "temperature": i.getIntExtra("temperature", 0) / 10 or None,
        }
    else:
        try:
            data = json.loads(_termux("termux-battery-status") or "null")
        except ValueError:
            data = None
    _battery = (time.monotonic(), data)
    return data


def uptime():
    if EMBEDDED:
        return round(jclass("android.os.SystemClock").elapsedRealtime() / 1000)
    try:
        with open("/proc/uptime") as f:
            return round(float(f.read().split()[0]))
    except (OSError, ValueError):
        return 0


def release():
    v = jclass("android.os.Build$VERSION").RELEASE if EMBEDDED else (_termux("getprop", "ro.build.version.release") or "").strip()
    return f"Android {v}" if v else "Android"


def _audio():
    return _app().getSystemService("audio")


def volume():
    """Volume della musica in percento, o None."""
    if EMBEDDED:
        a = _audio()
        return round(a.getStreamVolume(3) / a.getStreamMaxVolume(3) * 100)      # 3 = musica
    try:
        m = next(s for s in json.loads(_termux("termux-volume") or "[]") if s.get("stream") == "music")
        return round(m["volume"] / m["max_volume"] * 100)
    except (ValueError, StopIteration, KeyError, ZeroDivisionError):
        return None


def set_volume(percent):
    """False se non si puo'."""
    if EMBEDDED:
        a = _audio()
        a.setStreamVolume(3, round(percent / 100 * a.getStreamMaxVolume(3)), 0)
        return True
    try:
        top = next(s for s in json.loads(_termux("termux-volume") or "[]") if s.get("stream") == "music")["max_volume"]
    except (ValueError, StopIteration, KeyError):
        return False
    return _termux("termux-volume", "music", str(round(percent / 100 * top))) is not None


def thumbnail(path):
    """JPEG di 256 px al massimo, con il lettore di immagini di Android."""
    size = jclass("android.util.Size")(256, 256)
    image = jclass("android.media.ThumbnailUtils").createImageThumbnail(jclass("java.io.File")(str(path)), size, None)
    out = jclass("java.io.ByteArrayOutputStream")()
    image.compress(jclass("android.graphics.Bitmap$CompressFormat").JPEG, 80, out)
    image.recycle()
    return bytes(out.toByteArray())
