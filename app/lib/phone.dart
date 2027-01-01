// Bridge to the Kotlin code: notifications of this phone, picking and saving files.
import 'dart:io';
import 'package:flutter/services.dart';
import 'devices.dart';

class Phone {
  static const _channel = MethodChannel('it.homelhub/notifications');
  static const _files = MethodChannel('it.homelhub/files');
  static bool get supported => Platform.isAndroid;

  /// The device that receives notifications and player of this phone, '' if none.
  static Future<String> target() async => await _channel.invokeMethod<String>('target') ?? '';

  static Future<void> use(Device d) => _channel.invokeMethod(
      'configure', {'id': d.id, 'host': d.host, 'port': d.port, 'token': d.token,
    'secure': d.secure, 'fingerprint': d.fingerprint});

  static Future<void> clear() => _channel.invokeMethod('clear');

  /// Earlier versions could send them to another agent, chosen by hand: now they go only to the one of the app.
  static Future<void> forgetOthers(String id) async {
    if (supported && !{'', id}.contains(await target())) await clear();
  }

  /// Temporary copies of the chosen files, each in its own folder to delete after use.
  static Future<List<({File file, String name})>> pickFiles() async => [
        for (final f in await _files.invokeListMethod<Map>('pick') ?? <Map>[])
          (file: File(f['path'] as String), name: f['name'] as String)
      ];

  /// Copies the file to the public Downloads folder: final name and address to open it.
  static Future<({String name, String uri})> saveDownload(String path, String name) async {
    final r = (await _files.invokeMapMethod<String, String>('save', {'path': path, 'name': name}))!;
    return (name: r['name']!, uri: r['uri']!);
  }

  /// With the app Android suggests for that type of file.
  static Future<void> openDownload(String uri) => _files.invokeMethod('open', uri);
}
