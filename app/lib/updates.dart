// Notice when GitHub has a newer version. No keys: as long as the repository is
// private GitHub answers 404 and the app says nothing.
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'appimage.dart';

const _repo = 'Salvo6516/homeLhub';

/// Build number (the commits of the repository); 0 in development builds, which do not check.
const currentBuild = int.fromEnvironment('HOMELHUB_BUILD');

class Update {
  const Update(this.version, this.url);
  final String version;
  final Uri url;

  /// Update described by the answer of GitHub, or null if it is not newer than [build].
  static Update? parse(Object? release, {required int build, String? asset}) {
    if (release is! Map) return null;
    final version = RegExp(r'^v(\d+\.\d+\.(\d+))$').firstMatch('${release['tag_name']}');
    if (version == null || int.parse(version[2]!) <= build) return null;
    var url = '${release['html_url']}';
    for (final a in release['assets'] as List? ?? const []) {
      if (asset != null && a is Map && a['name'] == asset) url = '${a['browser_download_url']}';
    }
    // Only an address of this repository gets opened, whatever the answer says.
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
          : AppImage.here != null
              ? 'HomeLhub-x86_64.AppImage'
              : null; // on Arch Linux the release page opens

  /// At the start and when the app comes back to the front, at most every 12 hours.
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
      _last = null; // no Internet: try again next time
    }
  }
}
