// Where the device list lives, tokens included.
import 'dart:io';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

abstract interface class DeviceStorage {
  /// Android and Windows encrypt without asking the user anything. On Linux it would take a
  /// keyring with its own password: a file readable only by the user is used instead (like ~/.ssh).
  /// [name]: one entry per kind of thing, the devices and the SSH logins.
  factory DeviceStorage.forPlatform([String name = 'devices']) =>
      Platform.isLinux ? FileStorage(FileStorage.defaultPath(name)) : SecureStorage(name);

  Future<String?> read();
  Future<void> write(String value);
}

class SecureStorage implements DeviceStorage {
  const SecureStorage([this._key = 'devices']);
  static const _storage = FlutterSecureStorage();
  final String _key;

  @override
  Future<String?> read() => _storage.read(key: _key);
  @override
  Future<void> write(String value) => _storage.write(key: _key, value: value);
}

class FileStorage implements DeviceStorage {
  FileStorage(this.path);
  final String path;

  static String defaultPath([String name = 'devices']) {
    final xdg = Platform.environment['XDG_CONFIG_HOME'] ?? '';
    final base = xdg.startsWith('/') ? xdg : '${Platform.environment['HOME']}/.config';
    return '$base/homelhub/$name.json';
  }

  @override
  Future<String?> read() async {
    final f = File(path);
    return await f.exists() ? f.readAsString() : null;
  }

  /// Strict permissions before writing the tokens, then rename: never half a file.
  @override
  Future<void> write(String value) async {
    final tmp = File('$path.tmp');
    await tmp.parent.create(recursive: true);
    await tmp.writeAsString('');
    final r = await Process.run('chmod', ['600', tmp.path]);
    if (r.exitCode != 0) throw FileSystemException('chmod failed: ${r.stderr}', tmp.path);
    await tmp.writeAsString(value, flush: true);
    await tmp.rename(path);
  }
}
