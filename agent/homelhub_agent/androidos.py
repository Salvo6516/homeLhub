"""Cio' che si chiede ad Android dall'app: batteria, volume, versione, miniature."""
import json
import time

try:
    from java import jclass     # presente solo dentro l'app
except ImportError:
    jclass = None
EMBEDDED = jclass is not None


def _app():
    return jclass("com.chaquo.python.Python").getPlatform().getApplication()


_battery = (0.0, None)


def battery():
    """{percentage, plugged, status, temperature}, o None."""
    global _battery
    if _battery[1] is not None and time.monotonic() - _battery[0] < 10:
        return _battery[1]
    i = _app().registerReceiver(None, jclass("android.content.IntentFilter")("android.intent.action.BATTERY_CHANGED"))
    level, scale = (i.getIntExtra("level", -1), i.getIntExtra("scale", 100)) if i else (-1, 100)
    data = None if level < 0 or not i.getBooleanExtra("present", True) else {
        "percentage": round(level / scale * 100),
        "plugged": "PLUGGED" if i.getIntExtra("plugged", 0) else "UNPLUGGED",
        "status": {2: "CHARGING", 3: "DISCHARGING", 4: "NOT_CHARGING", 5: "FULL"}.get(
            i.getIntExtra("status", 1), "UNKNOWN"),
        "temperature": i.getIntExtra("temperature", 0) / 10 or None,
    }
    _battery = (time.monotonic(), data)
    return data


def uptime():
    return round(jclass("android.os.SystemClock").elapsedRealtime() / 1000)


def release():
    return f"Android {jclass('android.os.Build$VERSION').RELEASE}"


def _audio():
    return _app().getSystemService("audio")


def volume():
    """Volume della musica in percento."""
    a = _audio()
    return round(a.getStreamVolume(3) / a.getStreamMaxVolume(3) * 100)      # 3 = musica


def set_volume(percent):
    a = _audio()
    a.setStreamVolume(3, round(percent / 100 * a.getStreamMaxVolume(3)), 0)


def dismiss(ids):
    """Toglie delle notifiche. Puo' farlo solo il servizio che le legge (Listener.kt), in un altro processo della stessa app."""
    app = _app()
    app.sendBroadcast(jclass("android.content.Intent")("it.homelhub.app.DISMISS").setPackage(app.getPackageName())
                      .putExtra("ids", json.dumps(ids)))


def thumbnail(path):
    """JPEG di 256 px al massimo, con il lettore di immagini di Android."""
    size = jclass("android.util.Size")(256, 256)
    image = jclass("android.media.ThumbnailUtils").createImageThumbnail(jclass("java.io.File")(str(path)), size, None)
    out = jclass("java.io.ByteArrayOutputStream")()
    image.compress(jclass("android.graphics.Bitmap$CompressFormat").JPEG, 80, out)
    image.recycle()
    return bytes(out.toByteArray())
