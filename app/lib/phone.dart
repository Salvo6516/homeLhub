// Ponte verso il servizio Kotlin che invia le notifiche di questo telefono al suo agent.
import 'dart:io';
import 'package:flutter/services.dart';
import 'devices.dart';

class Phone {
  static const _channel = MethodChannel('it.homelhub/notifications');
  static bool get supported => Platform.isAndroid;

  /// {id, enabled, last}
  static Future<Map<String, dynamic>> status() async =>
      await _channel.invokeMapMethod<String, dynamic>('status') ?? {};

  static Future<void> use(Device d) => _channel.invokeMethod(
      'configure', {'id': d.id, 'host': d.host, 'port': d.port, 'token': d.token});

  static Future<void> clear() => _channel.invokeMethod('clear');
  static Future<void> openSettings() => _channel.invokeMethod('openSettings');

  /// Dopo una modifica: se e' il dispositivo di questo telefono, riallinea il servizio.
  static Future<void> sync(Device d, {bool removed = false}) async {
    if (!supported || (await status())['id'] != d.id) return;
    removed ? await clear() : await use(d);
  }
}
