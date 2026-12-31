// Ponte verso il codice Kotlin: notifiche di questo telefono, scelta e salvataggio dei file.
import 'dart:io';
import 'package:flutter/services.dart';
import 'devices.dart';

class Phone {
  static const _channel = MethodChannel('it.homelhub/notifications');
  static const _files = MethodChannel('it.homelhub/files');
  static bool get supported => Platform.isAndroid;

  /// Il dispositivo a cui vanno notifiche e lettore di questo telefono, '' se nessuno.
  static Future<String> target() async => await _channel.invokeMethod<String>('target') ?? '';

  static Future<void> use(Device d) => _channel.invokeMethod(
      'configure', {'id': d.id, 'host': d.host, 'port': d.port, 'token': d.token,
    'secure': d.secure, 'fingerprint': d.fingerprint});

  static Future<void> clear() => _channel.invokeMethod('clear');

  /// Le versioni di prima potevano inviarle a un altro agent, scelto a mano: ora vanno solo a quello dell'app.
  static Future<void> forgetOthers(String id) async {
    if (supported && !{'', id}.contains(await target())) await clear();
  }

  /// Copie temporanee dei file scelti, ognuna in una cartella propria da cancellare dopo l'uso.
  static Future<List<({File file, String name})>> pickFiles() async => [
        for (final f in await _files.invokeListMethod<Map>('pick') ?? <Map>[])
          (file: File(f['path'] as String), name: f['name'] as String)
      ];

  /// Copia il file nella cartella Download pubblica: nome finale e indirizzo per aprirlo.
  static Future<({String name, String uri})> saveDownload(String path, String name) async {
    final r = (await _files.invokeMapMethod<String, String>('save', {'path': path, 'name': name}))!;
    return (name: r['name']!, uri: r['uri']!);
  }

  /// Con l'app che Android propone per quel tipo di file.
  static Future<void> openDownload(String uri) => _files.invokeMethod('open', uri);
}
