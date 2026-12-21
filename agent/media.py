"""
Fase 6 - controlli multimediali dei PC (Linux e Windows).

Endpoint (stesso token di /stats e /files):
    GET  /media/status
    POST /media/command?action=play|pause|toggle|next|previous|volume|mute[&value=0-100]

Linux:   playerctl (MPRIS) per il lettore, wpctl o pactl per il volume di sistema.
Windows: winsdk (Global System Media Transport Controls) per il lettore, pycaw per il volume.

Il formato della risposta e' lo stesso dell'agent Android (che sa solo regolare il volume):
il campo "can" dice alla dashboard quali controlli mostrare.
"""
import asyncio
import os
import platform
import re
import shutil
import subprocess

from fastapi import APIRouter, Depends, HTTPException

from fileshare import require_token

router = APIRouter(prefix="/media", dependencies=[Depends(require_token)])
SYSTEM = platform.system()
ACTIONS = {"play", "pause", "toggle", "next", "previous", "volume", "mute"}


def empty(reason=None):
    return {
        "available": False,          # True = c'e' un lettore attivo
        "reason": reason,
        "player": None,
        "state": "none",             # playing | paused | stopped | none
        "title": None, "artist": None, "album": None,
        "position_s": None, "length_s": None,
        "can": {"play_pause": False, "next": False, "previous": False, "volume": False, "mute": False},
        "volume_percent": None,      # volume di sistema
        "muted": None,
    }


def _num(x):
    try:
        return float(x)
    except (TypeError, ValueError):
        return None


# ------------------------------------------------------------------ Linux
def _env():
    """Il servizio systemd non ha la sessione utente: servono bus D-Bus e socket audio dell'utente."""
    env = dict(os.environ)
    env.setdefault("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")
    env.setdefault("DBUS_SESSION_BUS_ADDRESS", f"unix:path={env['XDG_RUNTIME_DIR']}/bus")
    return env


def _run(cmd, timeout=3):
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout, env=_env())
        return r.returncode, r.stdout.strip()
    except (OSError, subprocess.TimeoutExpired):
        return 1, ""


def _lin_volume():
    if shutil.which("wpctl"):
        rc, out = _run(["wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@"])
        m = re.search(r"Volume:\s*([\d.]+)", out)
        if rc == 0 and m:
            return round(float(m.group(1)) * 100), "[MUTED]" in out
    if shutil.which("pactl"):
        rc, out = _run(["pactl", "get-sink-volume", "@DEFAULT_SINK@"])
        m = re.search(r"(\d+)%", out)
        if rc == 0 and m:
            _, mute = _run(["pactl", "get-sink-mute", "@DEFAULT_SINK@"])
            return int(m.group(1)), "yes" in mute.lower()
    return None, None


def _lin_set_volume(pct):
    if shutil.which("wpctl"):
        return _run(["wpctl", "set-volume", "-l", "1.0", "@DEFAULT_AUDIO_SINK@", f"{pct / 100:.2f}"])[0] == 0
    if shutil.which("pactl"):
        return _run(["pactl", "set-sink-volume", "@DEFAULT_SINK@", f"{pct}%"])[0] == 0
    return False


def _lin_toggle_mute():
    if shutil.which("wpctl"):
        return _run(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"])[0] == 0
    if shutil.which("pactl"):
        return _run(["pactl", "set-sink-mute", "@DEFAULT_SINK@", "toggle"])[0] == 0
    return False


def _lin_status():
    s = empty()
    vol, muted = _lin_volume()
    s["volume_percent"], s["muted"] = vol, muted
    s["can"]["volume"] = s["can"]["mute"] = vol is not None
    if not shutil.which("playerctl"):
        s["reason"] = "playerctl non installato"
        return s
    rc, state = _run(["playerctl", "status"])
    if rc != 0:
        s["reason"] = "Nessun lettore multimediale attivo"
        return s
    fmt = "{{playerName}}\t{{title}}\t{{artist}}\t{{album}}\t{{mpris:length}}"
    _, meta = _run(["playerctl", "metadata", "--format", fmt])
    name, title, artist, album, length = (meta.split("\t") + [""] * 5)[:5]
    _, pos = _run(["playerctl", "position"])
    length_us = _num(length)
    s.update(
        available=True, reason=None, player=name or None, state=state.lower() or "stopped",
        title=title or None, artist=artist or None, album=album or None,
        position_s=_num(pos), length_s=length_us / 1e6 if length_us else None,
    )
    s["can"].update(play_pause=True, next=True, previous=True)
    return s


def _lin_command(action, value):
    if action == "volume":
        ok = _lin_set_volume(value)
    elif action == "mute":
        ok = _lin_toggle_mute()
    else:
        if not shutil.which("playerctl"):
            raise HTTPException(501, "playerctl non installato")
        arg = {"play": "play", "pause": "pause", "toggle": "play-pause",
               "next": "next", "previous": "previous"}[action]
        ok = _run(["playerctl", arg])[0] == 0
    if not ok:
        raise HTTPException(409, "Comando non riuscito (nessun lettore attivo o volume non regolabile)")


# ------------------------------------------------------------------ Windows
def _win_endpoint():
    """Volume principale di Windows. Ogni chiamata gira in un thread diverso: COM va inizializzato."""
    import comtypes
    try:
        comtypes.CoInitialize()
    except OSError:
        pass
    from ctypes import POINTER, cast
    from comtypes import CLSCTX_ALL
    from pycaw.pycaw import AudioUtilities, IAudioEndpointVolume
    dev = AudioUtilities.GetSpeakers()
    if hasattr(dev, "EndpointVolume"):          # pycaw recenti
        return dev.EndpointVolume
    iface = dev.Activate(IAudioEndpointVolume._iid_, CLSCTX_ALL, None)   # pycaw meno recenti
    return cast(iface, POINTER(IAudioEndpointVolume))


def _win_volume():
    try:
        ep = _win_endpoint()
        return round(ep.GetMasterVolumeLevelScalar() * 100), bool(ep.GetMute())
    except Exception:
        return None, None


def _win_volume_command(action, value):
    try:
        ep = _win_endpoint()
        if action == "volume":
            ep.SetMasterVolumeLevelScalar(value / 100, None)
        else:
            ep.SetMute(0 if ep.GetMute() else 1, None)
    except Exception as e:
        raise HTTPException(503, f"Volume non regolabile: {e}")


async def _win_session():
    try:
        from winrt.windows.media.control import GlobalSystemMediaTransportControlsSessionManager as Manager
    except ImportError:
        from winsdk.windows.media.control import GlobalSystemMediaTransportControlsSessionManager as Manager
    mgr = await Manager.request_async()
    return mgr.get_current_session()


async def _win_status():
    s = empty()
    vol, muted = await asyncio.to_thread(_win_volume)
    s["volume_percent"], s["muted"] = vol, muted
    s["can"]["volume"] = s["can"]["mute"] = vol is not None
    try:
        sess = await _win_session()
    except ImportError:
        s["reason"] = "winsdk non installato"
        return s
    if sess is None:
        s["reason"] = "Nessun lettore multimediale attivo"
        return s
    info = sess.get_playback_info()
    props = await sess.try_get_media_properties_async()
    tl = sess.get_timeline_properties()
    c = info.controls
    length = (tl.end_time - tl.start_time).total_seconds()
    s.update(
        available=True, reason=None, player=sess.source_app_user_model_id or None,
        state={4: "playing", 5: "paused", 3: "stopped"}.get(int(info.playback_status), "stopped"),
        title=props.title or None, artist=props.artist or None, album=props.album_title or None,
        position_s=tl.position.total_seconds(), length_s=length if length > 0 else None,
    )
    s["can"].update(play_pause=bool(c.is_play_pause_toggle_enabled),
                    next=bool(c.is_next_enabled), previous=bool(c.is_previous_enabled))
    return s


async def _win_command(action, value):
    if action in ("volume", "mute"):
        return await asyncio.to_thread(_win_volume_command, action, value)
    try:
        sess = await _win_session()
    except ImportError:
        raise HTTPException(501, "winsdk non installato")
    if sess is None:
        raise HTTPException(404, "Nessun lettore multimediale attivo")
    fn = {"play": sess.try_play_async, "pause": sess.try_pause_async,
          "toggle": sess.try_toggle_play_pause_async,
          "next": sess.try_skip_next_async, "previous": sess.try_skip_previous_async}[action]
    if not await fn():
        raise HTTPException(409, "Il lettore ha rifiutato il comando")


# ------------------------------------------------------------------ endpoint
@router.get("/status")
async def status():
    if SYSTEM == "Linux":
        return await asyncio.to_thread(_lin_status)
    if SYSTEM == "Windows":
        return await _win_status()
    return empty("Sistema non supportato")


@router.post("/command")
async def command(action: str, value: int | None = None):
    if action not in ACTIONS:
        raise HTTPException(400, "Azione sconosciuta")
    if action == "volume":
        if value is None or not 0 <= value <= 100:
            raise HTTPException(400, "Serve value tra 0 e 100")
    if SYSTEM == "Linux":
        await asyncio.to_thread(_lin_command, action, value)
    elif SYSTEM == "Windows":
        await _win_command(action, value)
    else:
        raise HTTPException(501, "Sistema non supportato")
    return {"ok": True}
