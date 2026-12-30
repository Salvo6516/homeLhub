#!/usr/bin/env python3
"""Fase 12: copertina del brano come sfondo del player. Dalla radice del repository: python fase12.py"""
from pathlib import Path

done = {}


def patch(path, anchor, new, where="before"):
    text = done.get(path) or Path(path).read_text(encoding="utf-8")
    if text.count(anchor) != 1:
        raise SystemExit(f"{path}: punto non trovato: {anchor.strip()!r}. Nessun file modificato.")
    value = {"before": new + anchor, "after": anchor + new, "replace": new}[where]
    done[path] = text.replace(anchor, value)


M = "agent/media.py"
if "_set_art" in Path(M).read_text(encoding="utf-8"):
    raise SystemExit("Fase 12 già applicata.")

patch(M, "import asyncio\n", "import hashlib\nimport urllib.request\nfrom urllib.parse import unquote, urlsplit\n", "after")
patch(M, "from fastapi import APIRouter, Depends, HTTPException\n",
      "from fastapi import APIRouter, Depends, HTTPException, Response\n", "replace")
patch(M, '"title": None, "artist": None, "album": None,', ' "art": None,', "after")
patch(M, "def _num(x):", r'''MAX_ART = 5 * 1024 * 1024
_art = (None, b"", "")          # chiave, immagine, tipo: l'unica servita da /media/art
_lin_cache = None


def _set_art(data):
    """Accetta solo vere immagini entro il limite. Ritorna la chiave, o None."""
    global _art
    kinds = {b"\xff\xd8\xff": "image/jpeg", b"\x89PNG": "image/png", b"GIF8": "image/gif", b"RIFF": "image/webp"}
    kind = next((v for k, v in kinds.items() if data.startswith(k)), None)
    if not kind or len(data) > MAX_ART:
        return None
    _art = (hashlib.sha256(data).hexdigest()[:16], data, kind)
    return _art[0]


def _lin_art():
    """Solo l'indirizzo indicato dal lettore, mai uno scelto dal client."""
    global _lin_cache
    rc, url = _run(["playerctl", "metadata", "mpris:artUrl"])
    if rc != 0 or not url:
        return None
    try:
        u = urlsplit(url)
        if u.scheme == "file":
            path = unquote(u.path)
            if not os.path.isfile(path):
                return None
            mark = (url, os.path.getmtime(path), _art[0])
            opener = lambda: open(path, "rb")
        elif u.scheme in ("http", "https"):
            mark = (url, 0, _art[0])
            opener = lambda: urllib.request.urlopen(url, timeout=3)
        else:
            return None
        if mark != _lin_cache:
            with opener() as f:
                key = _set_art(f.read(MAX_ART + 1))
            if not key:
                return None
            _lin_cache = (mark[0], mark[1], key)
        return _art[0]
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


''')
patch(M, '    s["can"].update(play_pause=True, next=True, previous=True)', '    s["art"] = _lin_art()\n')
patch(M, '    s["can"].update(play_pause=bool(', '    s["art"] = await _win_art(props)\n')
patch(M, '@router.post("/command")', '''@router.get("/art")
def art():
    key, data, kind = _art
    if not key:
        raise HTTPException(404, "Nessuna copertina")
    return Response(data, media_type=kind)


''')

L = "agent/media_lite.py"
patch(L, "import json\n", "import base64\nimport hashlib\n")
patch(L, "MAX_BODY = 64 * 1024", "MAX_BODY = 512 * 1024", "replace")
patch(L, '        ack = d.get("ack")\n', r'''        art = base64.b64decode(d.get("art") or "")
        data["art"] = hashlib.sha256(art).hexdigest()[:16] if art.startswith(b"\xff\xd8") else None
''', "after")
patch(L, "_session.update(data=data, at=time.monotonic())",
      "_session.update(data=data, art=art, at=time.monotonic())", "replace")
patch(L, "def status():", '''def art():
    with _cond:
        data = _session["data"]
        if not data or not data.get("art") or time.monotonic() - _session["at"] > FRESH:
            raise fs.HttpError(404, "Nessuna copertina")
        return _session["art"]


''')

patch("agent/agent_android.py", '                if method == "POST" and u.path == "/media/command":',
      '''                if method == "GET" and u.path == "/media/art":
                    data = ml.art()
                    self.send_response(200)
                    self.send_header("Content-Type", "image/jpeg")
                    self.send_header("Content-Length", str(len(data)))
                    self.end_headers()
                    return self.wfile.write(data)
''')

K = "app/android/app/src/main/kotlin/it/homelhub/app/MediaBridge.kt"
patch(K, "import android.database.ContentObserver\n",
      "import android.graphics.Bitmap\nimport android.util.Base64\nimport java.io.ByteArrayOutputStream\n", "after")
patch(K, "    private fun describe(): JSONObject {", '''    /** Copertina ridotta a 384 px, in JPEG. */
    private fun cover(meta: MediaMetadata?): String? {
        val source = listOf(MediaMetadata.METADATA_KEY_ALBUM_ART, MediaMetadata.METADATA_KEY_ART,
            MediaMetadata.METADATA_KEY_DISPLAY_ICON).firstNotNullOfOrNull { meta?.getBitmap(it) } ?: return null
        val scale = minOf(1f, 384f / maxOf(source.width, source.height))
        val small = Bitmap.createScaledBitmap(source, maxOf(1, (source.width * scale).toInt()),
            maxOf(1, (source.height * scale).toInt()), true)
        val out = ByteArrayOutputStream()
        small.compress(Bitmap.CompressFormat.JPEG, 80, out)
        return Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP)
    }

''')
patch(K, '            .put("position_s", position)', '            .put("art", cover(meta))\n')

patch("app/lib/devices.dart", "  Future<Map<String, dynamic>> request(Device d, String path,",
      '''  Future<Uint8List> requestBytes(Device d, String path) async {
    final r = await _client.get(d.uri(path), headers: d.headers).timeout(const Duration(seconds: 8));
    if (r.statusCode != 200) throw AgentException.fromResponse(r.statusCode, r.bodyBytes);
    return r.bodyBytes;
  }

''')

P = "app/lib/panels.dart"
patch(P, "import 'dart:async';\n", "import 'dart:typed_data';\n", "after")
patch(P, "  Widget content(BuildContext context, Map<String, dynamic> data);\n",
      "\n  /// Permette a un pannello di mettere qualcosa dietro al contenuto.\n"
      "  Widget frame(BuildContext context, Widget child) => child;\n", "after")
patch(P, '''        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (data != null) content(context, data!),
            if (data == null && error == null) const LinearProgressIndicator(),
            if (error != null)
              Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ]),
        ),
      );
''', '''        clipBehavior: Clip.antiAlias,
        child: frame(
          context,
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (data != null) content(context, data!),
                  if (data == null && error == null) const LinearProgressIndicator(),
                  if (error != null)
                    Builder(
                        builder: (c) =>
                            Text(error!, style: TextStyle(color: Theme.of(c).colorScheme.error))),
                ]),
          ),
        ),
      );
''', "replace")
patch(P, "  @override\n  String get path => '/media/status';\n", '''  @override
  Widget frame(BuildContext context, Widget child) => CoverBackground(
      store: widget.store,
      device: widget.device,
      art: data?['available'] == true ? data!['art'] as String? : null,
      child: child);

''')
patch(P, "String when(int ms, {DateTime? now}) {", '''/// Copertina del brano come sfondo: si riscarica solo quando cambia la chiave.
class CoverBackground extends StatefulWidget {
  const CoverBackground(
      {super.key, required this.store, required this.device, this.art, required this.child});
  final Widget child;
  final DeviceStore store;
  final Device device;
  final String? art;
  @override
  State<CoverBackground> createState() => _CoverBackgroundState();
}

class _CoverBackgroundState extends State<CoverBackground> {
  Uint8List? _bytes;
  String? _loaded;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(CoverBackground old) {
    super.didUpdateWidget(old);
    _load();
  }

  Future<void> _load() async {
    final art = widget.art;
    if (art == null || art == _loaded || _busy) return;
    _busy = true;
    try {
      final bytes = await widget.store.requestBytes(widget.device, '/media/art');
      if (mounted) setState(() { _bytes = bytes; _loaded = art; });
    } catch (_) {
      // Si riprova al prossimo aggiornamento del pannello.
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final bytes = widget.art == null ? null : _bytes;
    // Sulla copertina il testo deve restare leggibile: tema scuro e un velo nero.
    final theme = bytes == null
        ? Theme.of(context)
        : ThemeData(
            colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal, brightness: Brightness.dark));
    return Theme(
      data: theme,
      child: Material(
        type: MaterialType.transparency,
        child: Stack(fit: StackFit.passthrough, children: [
          Positioned.fill(
            child: bytes == null
                ? const SizedBox.shrink()
                : Image.memory(bytes,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    excludeFromSemantics: true,
                    errorBuilder: (_, _, _) => const SizedBox.shrink()),
          ),
          if (bytes != null)
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: .25),
                      Colors.black.withValues(alpha: .65),
                      Colors.black.withValues(alpha: .85),
                    ],
                    stops: const [0, .45, 1],
                  ),
                ),
              ),
            ),
          ConstrainedBox(
              constraints: BoxConstraints(minHeight: bytes == null ? 0 : 360),
              child: widget.child),
        ]),
      ),
    );
  }
}

''')

for path, text in done.items():
    Path(path).write_text(text, encoding="utf-8")
    print("aggiornato", path)
