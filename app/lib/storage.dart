// Dove vive l'elenco dei dispositivi, token compresi.
import 'dart:io';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

abstract interface class DeviceStorage {
  /// Android e Windows cifrano senza chiedere nulla all'utente. Su Linux servirebbe un
  /// portachiavi con la sua password: si usa un file leggibile solo dall'utente (come ~/.ssh).
  factory DeviceStorage.forPlatform() =>
      Platform.isLinux ? FileStorage(FileStorage.defaultPath()) : const SecureStorage();

  Future<String?> read();
  Future<void> write(String value);
}

class SecureStorage implements DeviceStorage {
  const SecureStorage();
  static const _storage = FlutterSecureStorage();
  static const _key = 'devices';

  @override
  Future<String?> read() => _storage.read(key: _key);
  @override
  Future<void> write(String value) => _storage.write(key: _key, value: value);
}

class FileStorage implements DeviceStorage {
  FileStorage(this.path);
  final String path;

  static String defaultPath() {
    final xdg = Platform.environment['XDG_CONFIG_HOME'] ?? '';
    final base = xdg.startsWith('/') ? xdg : '${Platform.environment['HOME']}/.config';
    return '$base/homelhub/devices.json';
  }

  @override
  Future<String?> read() async {
    final f = File(path);
    return await f.exists() ? f.readAsString() : null;
  }

  /// Permessi stretti prima di scrivere i token, poi rename: mai un file a meta'.
  @override
  Future<void> write(String value) async {
    final tmp = File('$path.tmp');
    await tmp.parent.create(recursive: true);
    await tmp.writeAsString('');
    final r = await Process.run('chmod', ['600', tmp.path]);
    if (r.exitCode != 0) throw FileSystemException('chmod non riuscito: ${r.stderr}', tmp.path);
    await tmp.writeAsString(value, flush: true);
    await tmp.rename(path);
  }
}
