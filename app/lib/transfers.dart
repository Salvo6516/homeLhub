// Downloads and uploads in chunks: files never go through memory whole.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'devices.dart';
import 'l10n.dart';
import 'phone.dart';

class Transfer {
  Transfer(this.device, this.name, this.total, {required this.upload, this.source});
  final Device device;
  final String? source; // "shared folder/path" of a download
  final String name;
  final bool upload;
  int? total;
  int done = 0;
  String? result, error;
  bool refused = false; // error of the agent on this file: the others may succeed
  File? file; // local copy of a successful download (not on Android)
  String? uri; // the same thing on Android
  bool get canOpen => result != null && (file != null || uri != null);
  bool get running => result == null && error == null;

  final _abort = Completer<void>();
  DateTime _last = DateTime.now();

  void cancel([String? reason]) {
    if (!running || _abort.isCompleted) return;
    _reason = reason ?? tr('Cancelled');
    _abort.complete();
  }

  String? _reason;

  /// Opens the file just downloaded with the default program.
  Future<void> open() async {
    if (uri case final u?) {
      try {
        return await Phone.openDownload(u);
      } on PlatformException catch (e) {
        throw AgentException(tr(e.message ?? 'It cannot be opened'));
      }
    }
    if (!await file!.exists()) throw AgentException(tr('The downloaded file is no longer there'));
    var opened = false;
    try {
      opened = await launchUrl(Uri.file(file!.absolute.path));
    } on PlatformException {
      // no program for that type
    }
    if (!opened) throw AgentException(tr('No program can open this file'));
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

/// The name comes from the other device: no paths and no characters forbidden by Windows.
String safeName(String name) {
  final n = name
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_')
      .replaceAll(RegExp(r'^[. ]+|[. ]+$'), '');
  return n.isEmpty ? 'file' : n;
}

/// First free name: "photo.jpg", "photo (1).jpg", ...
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
  final Directory? downloadDir; // only for the tests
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
      if (DateTime.now().difference(t._last) > stall) t.cancel(tr('The device no longer answers'));
    });
    try {
      t.result = await work();
    } catch (e) {
      t.refused = e is AgentException;
      t.error = t._reason ?? (e is http.ClientException ? tr('Connection interrupted: {message}', {'message': e.message}) : '$e');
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

  /// [into]: service copy in that folder, instead of Downloads.
  /// [onStart]: receives the partial file just created, to read while it grows.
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
      if (dir == null) throw AgentException(tr('Downloads folder not found'));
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
          throw AgentException(tr('Incomplete download'));
        }
        if (Phone.supported && into == null) {
          final saved = await Phone.saveDownload(part.path, clean);
          t.uri = saved.uri;
          return tr('Saved to Downloads: {name}', {'name': saved.name});
        }
        final dest = await freeFile(dir, clean);
        t.file = await part.rename(dest.path);
        return tr('Saved to {path}', {'path': dest.path});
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
      return tr('Uploaded');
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

  /// From one device to another: the data passes through here without being saved.
  Future<Transfer> relay(Device from, String fromRoot, String fromPath, Device to, String root, String path,
      String name, {required bool overwrite}) async {
    final t = Transfer(to, name, null, upload: true);
    await _run(t, () async {
      final over = Completer<void>(); // closes the source even if the destination refuses
      try {
        final r = await _client.send(http.AbortableRequest(
            'GET', from.uri(from.at('files', 'download'), {'root': fromRoot, 'path': fromPath}),
            abortTrigger: Future.any([t._abort.future, over.future]))
          ..headers.addAll(from.headers));
        if (r.statusCode != 200) {
          throw AgentException.fromResponse(r.statusCode, await r.stream.toBytes());
        }
        final length = r.contentLength;
        if (length == null) throw AgentException(tr('Unknown file size'));
        await _put(t, to, root, path, name, r.stream, length, overwrite);
        return tr('Copied from {name}', {'name': from.name});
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

/// Text of the error sent by the agent in the "detail" field.
String agentDetail(int status, List<int> body) {
  try {
    final j = jsonDecode(utf8.decode(body));
    if (j is Map && j['detail'] is String) return j['detail'] as String;
  } on FormatException {
    // not JSON: the HTTP code remains
  }
  return tr('HTTP error {status}', {'status': status});
}
