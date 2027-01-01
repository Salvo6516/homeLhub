// Trascinamento dei file remoti verso altri programmi. Il codice nativo li mostra in un disco
// virtuale (Linux) o come file virtuali di Esplora file (Windows): qui si scaricano solo quando il
// programma di destinazione li legge davvero.
import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'devices.dart';
import 'transfers.dart';

class RemoteFile {
  RemoteFile(this.store, this.device, this.root, this.path, this.name, this.size, this.modified,
      {this.isDir = false, this.ancestors = const {}});
  final DeviceStore store;
  final Device device;
  final String root, path, name;
  final int size;
  final DateTime modified;
  final bool isDir;

  /// Percorsi reali delle cartelle che la contengono: un collegamento a una di loro sarebbe infinito.
  final Set<String> ancestors;
  Transfer? _transfer;

  String get _key => '${device.id}|$root|$path|$size|${modified.microsecondsSinceEpoch}';
}

class DragOut {
  static const _channel = MethodChannel('it.homelhub/drag');
  static bool get supported => Platform.isLinux || Platform.isWindows;

  /// Vero dall'inizio alla fine: i file rilasciati sulla nostra finestra non vanno ricaricati.
  static bool active = false;

  /// Errori che il programma di destinazione non saprebbe spiegare.
  static void Function(String)? onError;

  static final Map<int, RemoteFile> _files = {};
  static int _nextId = 1;

  /// Falso se il tasto del mouse e' gia' stato rilasciato.
  static Future<bool> start(List<RemoteFile> files) async {
    _channel.setMethodCallHandler(_onCall);
    active = true;
    try {
      return active = await _channel.invokeMethod<bool>('start', [
            for (final f in files) _describe(f)
          ]) ??
          false;
    } catch (_) {
      active = false;
      rethrow;
    }
  }

  static Map<String, Object> _describe(RemoteFile f) {
    final id = _nextId++;
    _files[id] = f;
    return {
      'id': id,
      'name': Platform.isWindows ? safeName(f.name) : f.name,
      'dir': f.isDir,
      'size': f.size,
      'mtime': f.modified.millisecondsSinceEpoch ~/ 1000,
    };
  }

  static Future<void> _list(RemoteFile f, int id, int gen) async {
    try {
      final r = await f.store
          .request(f.device, f.device.at('files', 'list'), query: {'root': f.root, 'path': f.path});
      final real = r['path'] as String, seen = {...f.ancestors, real};
      final items = [
        if (!f.ancestors.contains(real))
          for (final j in r['items'] as List)
            if (_validName(j['name'] as String))
              _describe(RemoteFile(
                  f.store, f.device, f.root, '${f.path}/${j['name']}', j['name'] as String,
                  (j['size'] as num?)?.toInt() ?? 0,
                  DateTime.fromMillisecondsSinceEpoch(((j['modified'] as num) * 1000).round()),
                  isDir: j['is_dir'] == true, ancestors: seen))
      ];
      await _channel.invokeMethod('listing', {'id': id, 'gen': gen, 'items': items});
    } catch (_) {
      await _channel.invokeMethod('failed', {'id': id, 'gen': gen});
    }
  }

  static bool _validName(String n) =>
      n.isNotEmpty && n != '.' && n != '..' && !n.contains('/') && !n.contains('\x00');

  static Future<void> _onCall(MethodCall call) async {
    if (call.method == 'error') return onError?.call(call.arguments as String);
    if (call.method == 'ended') {
      // I dati del rilascio possono arrivare un attimo dopo la fine.
      await Future<void>.delayed(const Duration(milliseconds: 500));
      active = false;
      return;
    }
    final a = call.arguments as Map, id = a['id'] as int, gen = a['gen'] as int;
    final f = _files[id];
    if (f == null) return;
    if (call.method == 'unused') f._transfer?.cancel('Non serve più');
    if (call.method == 'list') unawaited(_list(f, id, gen));
    if (call.method == 'need') unawaited(_fetch(f, id, gen));
  }

  static Future<void> _fetch(RemoteFile f, int id, int gen) async {
    Future<void> local(File file) =>
        _channel.invokeMethod('local', {'id': id, 'gen': gen, 'path': file.path});
    try {
      final dir = await _cacheFor(f._key);
      final cached = File('${dir.path}/${safeName(f.name)}');
      if (await cached.exists() && await cached.length() == f.size) return await local(cached);
      final t = await f.store.transfers.download(f.device, f.root, f.path, f.name, f.size,
          into: dir, onStart: (t, part) {
        f._transfer = t;
        return local(part);
      });
      if (t.file != null && await t.file!.length() == f.size) {
        f.store.transfers.dismiss(t);
        return;
      }
      if (t.error == 'Non serve più') f.store.transfers.dismiss(t);
    } catch (_) {
      // Chi copia riceve un errore di lettura: il motivo e' tra i trasferimenti.
    }
    await _channel.invokeMethod('failed', {'id': id, 'gen': gen});
  }

  static Future<Directory> _root() async =>
      Directory('${(await getApplicationCacheDirectory()).path}/trascinati');

  /// Cartella della copia: cambia se il file remoto cambia, cosi' la cache non e' mai vecchia.
  static Future<Directory> _cacheFor(String key) async {
    // FNV-1a: String.hashCode non e' garantito uguale tra un avvio e l'altro.
    var h = 0xcbf29ce484222325;
    for (final c in key.codeUnits) {
      h = (h ^ c) * 0x100000001b3;
    }
    return Directory('${(await _root()).path}/${h.toRadixString(16)}');
  }

  /// Toglie le copie piu' vecchie di un giorno.
  static Future<void> clean() async {
    final root = await _root();
    if (!await root.exists()) return;
    final limit = DateTime.now().subtract(const Duration(days: 1));
    await for (final d in root.list()) {
      if ((await d.stat()).modified.isBefore(limit)) await d.delete(recursive: true);
    }
  }
}
