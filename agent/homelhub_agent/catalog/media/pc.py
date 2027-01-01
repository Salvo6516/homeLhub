"""
Controlli multimediali dei PC.

Linux:   playerctl (MPRIS) per il lettore, wpctl o pactl per il volume di sistema.
Windows: winsdk (Global System Media Transport Controls) per il lettore, pycaw per il volume.

Il campo "can" dello stato dice all'app quali controlli mostrare.
"""
import asyncio
import hashlib
import io
import urllib.request
from urllib.parse import unquote, urlsplit
import os
import re
import shutil
import subprocess
import threading

from homelhub_agent import ui
from homelhub_agent.core import Data, HttpError
from homelhub_agent.system import SYSTEM, session_env, wait

ACTIONS = {"play", "pause", "toggle", "next", "previous", "volume", "mute", "seek"}


def empty(reason=None):
    return {
        "available": False,          # True = c'e' un lettore attivo
        "reason": reason,
        "player": None,
        "state": "none",             # playing | paused | stopped | none
        "kind": None,                # music | video | None = non si sa
        "title": None, "artist": None, "album": None, "art": None,
        "position_s": None, "length_s": None,
        "can": {"play_pause": False, "next": False, "previous": False, "volume": False, "mute": False, "seek": False},
        "volume_percent": None,      # volume di sistema
        "muted": None,
    }


MAX_ART = 5 * 1024 * 1024
KEEP_ART = 6                    # piu' lettori e piu' app: ognuno chiede la sua
_arts = {}                      # chiave -> (immagine, tipo), dalla piu' vecchia; le sole servite da /art
_art_urls = {}                  # Linux: (indirizzo, data) -> chiave, per non rileggere ogni volta
_art_lock = threading.Lock()


def _shrink(data, kind):
    """Riduce a 768 px. Senza Pillow, o se l'immagine non si apre, resta l'originale."""
    try:
        from PIL import Image
        img = Image.open(io.BytesIO(data))
        img.thumbnail((768, 768))
        out = io.BytesIO()
        img.convert("RGB").save(out, "JPEG", quality=85)
        return out.getvalue(), "image/jpeg"
    except Exception:
        return data, kind


def _set_art(data):
    """Accetta solo vere immagini entro il limite. Ritorna la chiave, o None."""
    kinds = {b"\xff\xd8\xff": "image/jpeg", b"\x89PNG": "image/png", b"GIF8": "image/gif", b"RIFF": "image/webp"}
    kind = next((v for k, v in kinds.items() if data.startswith(k)), None)
    if not kind or len(data) > MAX_ART:
        return None
    key = hashlib.sha256(data).hexdigest()[:16]   # dell'originale: si riduce una volta sola
    if not _use_art(key):
        small = _shrink(data, kind)
        with _art_lock:
            _arts[key] = small
            while len(_arts) > KEEP_ART:
                del _arts[next(iter(_arts))]
    return key


def _use_art(key):
    """Se c'e' ancora, la segna come la piu' recente."""
    with _art_lock:
        if key not in _arts:
            return False
        _arts[key] = _arts.pop(key)
        return True


BROWSERS = ("chrom", "firefox", "308046b0af4a39cb", "brave", "edge", "opera", "vivaldi", "librewolf", "zen",
            "plasma-browser")           # 308046b0af4a39cb e' il nome con cui Windows chiama Firefox
AUDIO_APPS = ("spotify", "rhythmbox", "elisa", "amberol", "strawberry", "clementine", "lollypop", "tidal", "deezer",
              "audacious", "foobar", "aimp", "cmus", "mpd", "ncspot", "plexamp", "cider", "zunemusic")
VIDEO_APPS = ("totem", "celluloid", "haruna", "smplayer", "kodi", "jellyfin", "plex", "netflix", "clapper", "zunevideo",
              "mpc-hc", "potplayer")
AUDIO_SITES = ("music.youtube.com", "spotify.com", "soundcloud.com", "deezer.com", "tidal.com", "bandcamp.com",
               "music.apple.com", "music.amazon.com", "music.amazon.it")
VIDEO_SITES = ("youtube.com", "youtu.be", "netflix.com", "twitch.tv", "primevideo.com", "disneyplus.com", "raiplay.it",
               "vimeo.com", "mediasetinfinity.mediaset.it", "crunchyroll.com")
AUDIO_FILES = (".mp3", ".flac", ".ogg", ".oga", ".opus", ".m4a", ".wav", ".aac", ".wma", ".aiff")
VIDEO_FILES = (".mp4", ".mkv", ".webm", ".avi", ".mov", ".m4v", ".mpg", ".mpeg", ".ts", ".wmv", ".ogv")


def kind_of(player, url="", album="", told=None):
    """Musica o video? Nessuno lo dice con certezza: si va dall'indizio piu' sicuro al piu' debole."""
    name, parts = (player or "").lower(), urlsplit(url or "")
    host, path = (parts.hostname or "").lower(), parts.path.lower()
    on = lambda sites: any(host == s or host.endswith("." + s) for s in sites)
    if on(AUDIO_SITES) or path.endswith(AUDIO_FILES):
        return "music"
    if on(VIDEO_SITES) or path.endswith(VIDEO_FILES) or told == "video":
        return "video"
    if any(b in name for b in BROWSERS):        # su Windows dicono "musica" per tutto, quindi non fa testo
        return "music" if album else "video"
    if told or any(a in name for a in AUDIO_APPS):
        return told or "music"
    return "video" if any(v in name for v in VIDEO_APPS) else "music" if album else None


def _lin_players():
    rc, out = _run(["playerctl", "-l"])
    return out.split() if rc == 0 else []


def _lin_pick(players, wanted):
    """Quello richiesto, altrimenti chi sta suonando, altrimenti il primo."""
    if wanted in players:
        return wanted
    playing = (p for p in players if _run(["playerctl", "-p", p, "status"])[1] == "Playing")
    return next(playing, players[0] if players else None)


def _lin_art(player):
    """Solo l'indirizzo indicato dal lettore, mai uno scelto dal client."""
    rc, url = _run(["playerctl", "-p", player, "metadata", "mpris:artUrl"])
    if rc != 0 or not url:
        return None
    try:
        u = urlsplit(url)
        if u.scheme == "file":
            path = unquote(u.path)
            if not os.path.isfile(path):
                return None
            mark = (url, os.path.getmtime(path))
            opener = lambda: open(path, "rb")
        elif u.scheme in ("http", "https"):
            mark = (url, 0)
            opener = lambda: urllib.request.urlopen(url, timeout=3)
        else:
            return None
        key = _art_urls.get(mark)
        if key and _use_art(key):
            return key
        with opener() as f:
            key = _set_art(f.read(MAX_ART + 1))
        if key:
            if len(_art_urls) > 50:
                _art_urls.clear()
            _art_urls[mark] = key
        return key
    except (OSError, ValueError):
        return None


async def _win_art(props):
    try:
        try:
            from winrt.windows.storage.streams import Buffer, InputStreamOptions
        except ImportError:
            from winsdk.windows.storage.streams import Buffer, InputStreamOptions
        if props.thumbnail is None:
            return None
        stream = await props.thumbnail.open_read_async()
        size = stream.size
        if not 0 < size <= MAX_ART:
            return None
        got = await stream.read_async(Buffer(size), size, InputStreamOptions.READ_AHEAD)
        return _set_art(bytes(memoryview(got))[:got.length])
    except Exception:
        return None


def _num(x):
    try:
        return float(x)
    except (TypeError, ValueError):
        return None


# ------------------------------------------------------------------ Linux
def _run(cmd, timeout=3):
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout, env=session_env())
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


def _lin_status(player=None):
    s = empty()
    vol, muted = _lin_volume()
    s["volume_percent"], s["muted"] = vol, muted
    s["can"]["volume"] = s["can"]["mute"] = vol is not None
    if not shutil.which("playerctl"):
        s["reason"] = "playerctl non installato"
        return s
    s["players"] = _lin_players()
    chosen = _lin_pick(s["players"], player)
    rc, state = _run(["playerctl", "-p", chosen, "status"]) if chosen else (1, "")
    if rc != 0:
        s["reason"] = "Nessun lettore multimediale attivo"
        return s
    fmt = "{{playerName}}\t{{title}}\t{{artist}}\t{{album}}\t{{mpris:length}}\t{{xesam:url}}"
    _, meta = _run(["playerctl", "-p", chosen, "metadata", "--format", fmt])
    name, title, artist, album, length, url = (meta.split("\t") + [""] * 6)[:6]
    _, pos = _run(["playerctl", "-p", chosen, "position"])
    length_us = _num(length)
    s.update(
        available=True, reason=None, player=chosen, state=state.lower() or "stopped",
        kind=kind_of(name or chosen, url, album), title=title or None, artist=artist or None, album=album or None,
        position_s=_num(pos), length_s=length_us / 1e6 if length_us else None,
    )
    s["art"] = _lin_art(chosen)
    s["can"].update(play_pause=True, next=True, previous=True, seek=bool(length_us))
    return s


def _lin_command(action, value, player=None):
    if action == "volume":
        ok = _lin_set_volume(value)
    elif action == "mute":
        ok = _lin_toggle_mute()
    else:
        if not shutil.which("playerctl"):
            raise HttpError(501, "playerctl non installato")
        players = _lin_players()
        if player and player not in players:    # mai passare a playerctl un nome scelto dal client
            raise HttpError(404, "Lettore non più attivo")
        chosen = _lin_pick(players, player)
        if not chosen:
            raise HttpError(404, "Nessun lettore multimediale attivo")
        args = ["position", str(value)] if action == "seek" else [
            {"play": "play", "pause": "pause", "toggle": "play-pause",
             "next": "next", "previous": "previous"}[action]]
        ok = _run(["playerctl", "-p", chosen, *args])[0] == 0
    if not ok:
        raise HttpError(409, "Comando non riuscito (nessun lettore attivo o volume non regolabile)")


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
        raise HttpError(503, f"Volume non regolabile: {e}")


async def _win_session(player=None):
    try:
        from winrt.windows.media.control import GlobalSystemMediaTransportControlsSessionManager as Manager
    except ImportError:
        from winsdk.windows.media.control import GlobalSystemMediaTransportControlsSessionManager as Manager
    mgr = await Manager.request_async()
    sessions = {x.source_app_user_model_id: x for x in mgr.get_sessions()}
    return sessions.get(player) or mgr.get_current_session(), list(sessions)


def _win_kind(info):
    try:
        return {1: "music", 2: "video"}.get(int(info.playback_type))
    except TypeError:       # molti lettori non lo dichiarano
        return None


async def _win_status(player=None):
    s = empty()
    vol, muted = await asyncio.to_thread(_win_volume)
    s["volume_percent"], s["muted"] = vol, muted
    s["can"]["volume"] = s["can"]["mute"] = vol is not None
    try:
        sess, s["players"] = await _win_session(player)
    except ImportError:
        s["reason"] = "winsdk non installato"
        return s
    except OSError as e:        # edizioni di Windows senza i componenti multimediali
        s["reason"] = f"Lettori non leggibili: {e}"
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
        kind=kind_of(sess.source_app_user_model_id, album=props.album_title, told=_win_kind(info)),
        title=props.title or None, artist=props.artist or None, album=props.album_title or None,
        position_s=tl.position.total_seconds(), length_s=length if length > 0 else None,
    )
    s["art"] = await _win_art(props)
    s["can"].update(play_pause=bool(c.is_play_pause_toggle_enabled),
                    next=bool(c.is_next_enabled), previous=bool(c.is_previous_enabled),
                    seek=bool(c.is_playback_position_enabled) and length > 0)
    return s


async def _win_command(action, value, player=None):
    if action in ("volume", "mute"):
        return await asyncio.to_thread(_win_volume_command, action, value)
    try:
        sess, players = await _win_session(player)
    except ImportError:
        raise HttpError(501, "winsdk non installato")
    except OSError as e:
        raise HttpError(503, f"Lettori non leggibili: {e}")
    if player and player not in players:
        raise HttpError(404, "Lettore non più attivo")
    if sess is None:
        raise HttpError(404, "Nessun lettore multimediale attivo")
    fn = {"play": sess.try_play_async, "pause": sess.try_pause_async,
          "toggle": sess.try_toggle_play_pause_async,
          "next": sess.try_skip_next_async, "previous": sess.try_skip_previous_async,
          "seek": lambda: sess.try_change_playback_position_async(value * 10_000_000)}[action]
    if not await fn():
        raise HttpError(409, "Il lettore ha rifiutato il comando")


# ------------------------------------------------------------------ richieste
def status(req):
    player = req.get("player", None)
    return wait(_win_status(player)) if SYSTEM == "windows" else _lin_status(player)


def art(req):
    with _art_lock:
        found = _arts.get(req.get("key") or next(reversed(_arts), None))     # app vecchia: l'ultima
    if not found:
        raise HttpError(404, "Nessuna copertina")
    return Data(*found)


def command(req):
    action, player = req.get("action"), req.get("player", None)
    if action not in ACTIONS:
        raise HttpError(400, "Azione sconosciuta")
    try:
        value = int(req.get("value", "-1"))
    except ValueError:
        value = -1
    if action == "volume" and not 0 <= value <= 100:
        raise HttpError(400, "Serve value tra 0 e 100")
    if action == "seek" and value < 0:
        raise HttpError(400, "Serve value in secondi")
    if SYSTEM == "windows":
        wait(_win_command(action, value, player))
    else:
        _lin_command(action, value, player)
    return {"ok": True}


def setup(ctx):
    ctx.page([ui.media()])
    ctx.get("/status", status)
    ctx.get("/art", art)
    ctx.post("/command", command)
