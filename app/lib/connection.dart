// Connection to the agents: encrypted, with the certificate recognized by its saved fingerprint.
import 'dart:async';
import 'dart:io';
import 'package:cryptography/dart.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'l10n.dart';

/// Whoever answers at that address is not the saved device (or its certificate was made again).
class IdentityException implements Exception {
  const IdentityException([this.found]);
  final String? found; // the fingerprint found, if any
  @override
  String toString() => tr('The identity of the device does not match the saved one');
}

String fingerprintOf(X509Certificate c) =>
    [for (final b in const DartSha256().hashSync(c.der).bytes) b.toRadixString(16).padLeft(2, '0')].join();

/// Lowercase hex digits only, or null if it is not a fingerprint.
String? cleanFingerprint(String? text) {
  final t = (text ?? '').replaceAll(RegExp(r'[\s:]'), '').toLowerCase();
  return RegExp(r'^[0-9a-f]{64}$').hasMatch(t) ? t : null;
}

/// As the agent prints it: groups of four, four per line.
String prettyFingerprint(String fp) => [
      for (var i = 0; i < fp.length; i += 16)
        [for (var j = i; j < i + 16 && j < fp.length; j += 4) fp.substring(j, j + 4)].join(' ')
    ].join('\n').toUpperCase();

/// A known certificate must have the right fingerprint, even if the system would consider it valid;
/// without a saved fingerprint the system decides. The check happens before sending anything.
ConnectionTask<SecureSocket> _secure(ConnectionTask<SecureSocket> task, Iterable<String> pins) =>
    ConnectionTask.fromSocket(task.socket.then((s) {
      final cert = s.peerCertificate;
      final found = cert == null ? null : fingerprintOf(cert);
      if (found != null && pins.contains(found)) return s;
      s.destroy();
      throw IdentityException(found);
    }), task.cancel);

/// [pinsOf] gives the saved fingerprints for an address.
http.Client agentClient(Iterable<String> Function(String host, int port) pinsOf) {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  client.connectionFactory = (uri, _, _) async {
    if (!uri.isScheme('https')) return Socket.startConnect(uri.host, uri.port);
    final pins = pinsOf(uri.host, uri.port);
    if (pins.isEmpty) return SecureSocket.startConnect(uri.host, uri.port);
    return _secure(
        await SecureSocket.startConnect(uri.host, uri.port,
            context: SecurityContext(withTrustedRoots: false), onBadCertificate: (_) => true),
        pins);
  };
  return IOClient(client);
}

/// What is at an address, found out without sending the token.
class Probe {
  const Probe({required this.secure, this.fingerprint});
  final bool secure;
  final String? fingerprint; // null if the system already recognizes the certificate

  static const _wait = Duration(seconds: 6);

  /// Throws [SocketException] or [TimeoutException] if nobody answers.
  static Future<Probe> at(String host, int port) async {
    try {
      (await SecureSocket.connect(host, port, timeout: _wait)).destroy();
      return const Probe(secure: true);
    } on TlsException {
      // unrecognized certificate, or it does not speak TLS
    }
    try {
      final s = await SecureSocket.connect(host, port,
          timeout: _wait, context: SecurityContext(withTrustedRoots: false), onBadCertificate: (_) => true);
      final cert = s.peerCertificate;
      s.destroy();
      if (cert != null) return Probe(secure: true, fingerprint: fingerprintOf(cert));
    } on TlsException {
      // it does not speak TLS
    }
    return const Probe(secure: false);
  }
}
