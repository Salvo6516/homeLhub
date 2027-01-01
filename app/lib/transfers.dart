// Download e upload a blocchi: i file non passano mai interi dalla memoria.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'devices.dart';
import 'phone.dart';

class Transfer {
  Transfer(this.device, this.name, this.total, {required this.upload, this.source});
  final Device device;
  final String? source; // "cartella condivisa/percorso" di un download
  final String name;
  final bool upload;
  int? total;
  int done = 0;
  String? result, error;
  bool refused = false; // errore dell'agent su questo file: gli altri possono riuscire
  File? file; // copia locale di un download riuscito (non su Android)
  String? uri; // la stessa cosa su Android
  bool get canOpen => result != null && (file != null || uri != null);
  bool get running => result == null && error == null;

  final _abort = Completer<void>();
  DateTime _last = DateTime.now();

  void cancel([String reason = 'Annullato']) {
    if (!running || _abort.isCompleted) return;
    _reason = reason;
    _abort.complete();
  }

  String? _reason;

  /// Apre il file appena scaricato con il programma predefinito.
  Future<void> open() async {
    if (uri case final u?) {
      try {
        return await Phone.openDownload(u);
      } on PlatformException catch (e) {
        throw AgentException(e.message ?? 'Non riesco ad aprirlo');
      }
    }
    if (!await file!.exists()) throw const AgentException('Il file scaricato non c\'è più');
    var opened = false;
    try {
      opened = await launchUrl(Uri.file(file!.absolute.path));
    } on PlatformException {
      // nessun programma per quel tipo
    }
    if (!opened) throw const AgentException('Nessun programma può aprire questo file');
  }
}

class _Put extends http.BaseRequest with http.Abortable {
  _Put(Uri url, this.body, this.abortTrigger) : super('PUT', url);
  final Stream<List<int>> body;
  @override
  final Future<void>? abortTrigger;

  @override
  http.ByteStream finalize() {
    super.finalize();
    return http.ByteStream(body);
  }
}

/// Il nome arriva dall'altro dispositivo: niente percorsi ne' caratteri vietati da Windows.
String safeName(String name) {
  final n = name
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_')
      .replaceAll(RegExp(r'^[. ]+|[. ]+$'), '');
  return n.isEmpty ? 'file' : n;
}

/// Primo nome libero: "foto.jpg", "foto (1).jpg", ...
Future<File> freeFile(Directory dir, String name) async {
  final dot = name.lastIndexOf('.');
  final stem = dot > 0 ? name.substring(0, dot) : name, ext = dot > 0 ? name.substring(dot) : '';
  for (var i = 0;; i++) {
    final path = '${dir.path}${Platform.pathSeparator}$stem${i == 0 ? '' : ' ($i)'}$ext';
    if (await FileSystemEntity.type(path) == FileSystemEntityType.notFound) return File(path);
  }
}

class Transfers extends ChangeNotifier {
  Transfers(this._client, {this.downloadDir});
  final http.Client _client;
  final Directory? downloadDir; // solo per i test
  final List<Transfer> items = [];
  static const stall = Duration(seconds: 60);
  DateTime _drawn = DateTime(0);
  bool _disposed = false;

  void _notify({bool force = false}) {
    final now = DateTime.now();
    if (_disposed || (!force && now.difference(_drawn).inMilliseconds < 100)) return;
    _drawn = now;
    notifyListeners();
  }

  void dismiss(Transfer t) {
    items.remove(t);
    _notify(force: true);
  }

  Future<void> _run(Transfer t, Future<String> Function() work) async {
    items.insert(0, t);
    _notify(force: true);
    final watchdog = Timer.periodic(const Duration(seconds: 5), (_) {
      if (DateTime.now().difference(t._last) > stall) t.cancel('Il dispositivo non risponde più');
    });
    try {
      t.result = await work();
    } catch (e) {
      t.refused = e is AgentException;
      t.error = t._reason ?? (e is http.ClientException ? 'Connessione interrotta: ${e.message}' : '$e');
    } finally {
      watchdog.cancel();
      _notify(force: true);
    }
  }

  void _progress(Transfer t, int bytes) {
    t.done += bytes;
    t._last = DateTime.now();
    _notify();
  }

  /// [into]: copia di servizio in quella cartella, invece che in Download.
  /// [onStart]: riceve il file parziale appena creato, da leggere mentre cresce.
  Future<Transfer> download(Device d, String root, String path, String name, int? size,
      {Directory? into, Future<void> Function(Transfer, File)? onStart}) async {
    final t = Transfer(d, name, size, upload: false, source: '$root/$path');
    await _run(t, () async {
      final r = await _client.send(http.AbortableRequest(
          'GET', d.uri(d.at('files', 'download'), {'root': root, 'path': path}),
          abortTrigger: t._abort.future)
        ..headers.addAll(d.headers));
      if (r.statusCode != 200) {
        throw AgentException.fromResponse(r.statusCode, await r.stream.toBytes());
      }
      t.total = r.contentLength ?? size;
      final dir = into ??
          downloadDir ??
          (Phone.supported ? await getTemporaryDirectory() : await getDownloadsDirectory());
      if (dir == null) throw const AgentException('Cartella Download non trovata');
      await dir.create(recursive: true);
      final clean = safeName(name);
      final part = await freeFile(dir, '$clean.${DateTime.now().microsecondsSinceEpoch}.part');
      try {
        await part.create();
        await onStart?.call(t, part);
        final out = part.openWrite();
        try {
          await out.addStream(r.stream.map((b) {
            _progress(t, b.length);
            return b;
          }));
        } finally {
          await out.close();
        }
        if (r.contentLength != null && t.done != r.contentLength) {
          throw const AgentException('Download incompleto');
        }
        if (Phone.supported && into == null) {
          final saved = await Phone.saveDownload(part.path, clean);
          t.uri = saved.uri;
          return 'Salvato in Download: ${saved.name}';
        }
        final dest = await freeFile(dir, clean);
        t.file = await part.rename(dest.path);
        return 'Salvato in ${dest.path}';
      } finally {
        if (await part.exists()) await part.delete();
      }
    });
    return t;
  }

  Future<Transfer> upload(Device d, String root, String path, File file, String name,
      {required bool overwrite}) async {
    final t = Transfer(d, name, null, upload: true);
    await _run(t, () async {
      await _put(t, d, root, path, name, file.openRead(), await file.length(), overwrite);
      return 'Caricato';
    });
    return t;
  }

  Future<void> _put(Transfer t, Device d, String root, String path, String name, Stream<List<int>> data,
      int length, bool overwrite) async {
    t.total = length;
    final body = data.map((b) {
      _progress(t, b.length);
      return b;
    });
    final uri = d.uri(d.at('files', 'upload'), {'root': root, 'path': path, 'name': name, 'overwrite': '$overwrite'});
    final r = await _client.send(_Put(uri, body, t._abort.future)
      ..contentLength = length
      ..headers.addAll(d.headers));
    final reply = await r.stream.toBytes();
    if (r.statusCode != 200) throw AgentException.fromResponse(r.statusCode, reply);
  }

  /// Da un dispositivo a un altro: i dati passano da qui senza essere salvati.
  Future<Transfer> relay(Device from, String fromRoot, String fromPath, Device to, String root, String path,
      String name, {required bool overwrite}) async {
    final t = Transfer(to, name, null, upload: true);
    await _run(t, () async {
      final over = Completer<void>(); // chiude la sorgente anche se la destinazione rifiuta
      try {
        final r = await _client.send(http.AbortableRequest(
            'GET', from.uri(from.at('files', 'download'), {'root': fromRoot, 'path': fromPath}),
            abortTrigger: Future.any([t._abort.future, over.future]))
          ..headers.addAll(from.headers));
        if (r.statusCode != 200) {
          throw AgentException.fromResponse(r.statusCode, await r.stream.toBytes());
        }
        final length = r.contentLength;
        if (length == null) throw const AgentException('Dimensione del file sconosciuta');
        await _put(t, to, root, path, name, r.stream, length, overwrite);
        return 'Copiato da ${from.name}';
      } finally {
        over.complete();
      }
    });
    return t;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Testo dell'errore mandato dall'agent nel campo "detail".
String agentDetail(int status, List<int> body) {
  try {
    final j = jsonDecode(utf8.decode(body));
    if (j is Map && j['detail'] is String) return j['detail'] as String;
  } on FormatException {
    // non e' JSON: resta il codice HTTP
  }
  return 'Errore HTTP $status';
}
