// Avviso quando su GitHub c'e' una versione piu' nuova. Nessuna chiave: finche' il repository e'
// privato GitHub risponde 404 e l'app non dice nulla.
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

const _repo = 'Salvo6516/homeLhub';

/// Numero della build (i commit del repository); 0 nelle build di sviluppo, che non controllano.
const currentBuild = int.fromEnvironment('HOMELHUB_BUILD');

class Update {
  const Update(this.version, this.url);
  final String version;
  final Uri url;

  /// Aggiornamento descritto dalla risposta di GitHub, o null se non e' piu' nuovo di [build].
  static Update? parse(Object? release, {required int build, String? asset}) {
    if (release is! Map) return null;
    final version = RegExp(r'^v(\d+\.\d+\.(\d+))$').firstMatch('${release['tag_name']}');
    if (version == null || int.parse(version[2]!) <= build) return null;
    var url = '${release['html_url']}';
    for (final a in release['assets'] as List? ?? const []) {
      if (asset != null && a is Map && a['name'] == asset) url = '${a['browser_download_url']}';
    }
    // Si apre solo un indirizzo di questo repository, qualunque cosa dica la risposta.
    if (!url.startsWith('https://github.com/$_repo/')) return null;
    return Update(version[1]!, Uri.parse(url));
  }
}

class Updates {
  static final available = ValueNotifier<Update?>(null);
  static DateTime? _last;

  static String? get _asset => Platform.isAndroid
      ? 'HomeLhub.apk'
      : Platform.isWindows
          ? 'HomeLhub-Setup.exe'
          : null; // su Linux si apre la pagina della versione

  /// All'avvio e quando l'app torna in primo piano, al massimo ogni 12 ore.
  static Future<void> check() async {
    final now = DateTime.now();
    if (currentBuild == 0 || (_last != null && now.difference(_last!).inHours < 12)) return;
    _last = now;
    try {
      final r = await http.get(Uri.https('api.github.com', '/repos/$_repo/releases/latest'),
          headers: {'Accept': 'application/vnd.github+json'}).timeout(const Duration(seconds: 10));
      if (r.statusCode != 200) return;
      available.value = Update.parse(jsonDecode(utf8.decode(r.bodyBytes)), build: currentBuild, asset: _asset);
    } catch (_) {
      _last = null; // senza Internet: si riprova la prossima volta
    }
  }
}
