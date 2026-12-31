// Ponte verso il codice Kotlin: invio delle notifiche di questo telefono, scelta e salvataggio dei file.
import 'dart:io';
import 'package:flutter/services.dart';
import 'devices.dart';

class Phone {
  static const _channel = MethodChannel('it.homelhub/notifications');
  static const _files = MethodChannel('it.homelhub/files');
  static bool get supported => Platform.isAndroid;

  /// {id, enabled, last}
  static Future<Map<String, dynamic>> status() async =>
      await _channel.invokeMapMethod<String, dynamic>('status') ?? {};

  static Future<void> use(Device d) => _channel.invokeMethod(
      'configure', {'id': d.id, 'host': d.host, 'port': d.port, 'token': d.token,
    'secure': d.secure, 'fingerprint': d.fingerprint});

  static Future<void> clear() => _channel.invokeMethod('clear');
  static Future<void> openSettings() => _channel.invokeMethod('openSettings');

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

  /// Dopo una modifica: se e' il dispositivo di questo telefono, riallinea il servizio.
  static Future<void> sync(Device d, {bool removed = false}) async {
    if (!supported || (await status())['id'] != d.id) return;
    removed ? await clear() : await use(d);
  }
}
