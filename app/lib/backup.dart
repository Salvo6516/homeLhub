// Elenco dei dispositivi (token compresi) cifrato con una password: PBKDF2 + AES-GCM.
import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'package:cryptography/cryptography.dart';
import 'devices.dart';

Future<SecretKey> _key(String password, List<int> salt) =>
    Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: 200000, bits: 256)
        .deriveKeyFromPassword(password: password, nonce: salt);

// In un isolate: la derivazione della chiave bloccherebbe l'interfaccia.
Future<String> seal(List<Device> devices, String password) {
  final text = jsonEncode([
    // "127.0.0.1" altrove sarebbe un altro dispositivo.
    for (final d in devices) if (d.host != '127.0.0.1') d.toJson()
  ]);
  return Isolate.run(() async {
    final random = Random.secure();
    final salt = List.generate(16, (_) => random.nextInt(256));
    final box = await AesGcm.with256bits()
        .encrypt(utf8.encode(text), secretKey: await _key(password, salt));
    return jsonEncode({
      'homelhub': 1,
      'salt': base64Encode(salt),
      'nonce': base64Encode(box.nonce),
      'data': base64Encode(box.cipherText),
      'mac': base64Encode(box.mac.bytes),
    });
  });
}

/// Lancia [SecretBoxAuthenticationError] se la password e' errata o il file e' alterato.
Future<List<Device>> unseal(String file, String password) async {
  final text = await Isolate.run(() async {
    final j = jsonDecode(file) as Map<String, dynamic>;
    if (j['homelhub'] != 1) throw const FormatException('Non è un file di HomeLhub');
    List<int> bytes(String k) => base64Decode(j[k] as String);
    final box = SecretBox(bytes('data'), nonce: bytes('nonce'), mac: Mac(bytes('mac')));
    return utf8.decode(await AesGcm.with256bits()
        .decrypt(box, secretKey: await _key(password, bytes('salt'))));
  });
  return [for (final d in jsonDecode(text) as List) Device.fromJson(d as Map<String, dynamic>)];
}
