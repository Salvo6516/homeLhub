// Connessione agli agent: cifrata, con il certificato riconosciuto dall'impronta salvata.
import 'dart:async';
import 'dart:io';
import 'package:cryptography/dart.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// Chi risponde a quell'indirizzo non e' il dispositivo salvato (o il suo certificato e' stato rifatto).
class IdentityException implements Exception {
  const IdentityException([this.found]);
  final String? found; // l'impronta trovata, se c'e'
  @override
  String toString() => "L'identità del dispositivo non corrisponde a quella salvata";
}

String fingerprintOf(X509Certificate c) =>
    [for (final b in const DartSha256().hashSync(c.der).bytes) b.toRadixString(16).padLeft(2, '0')].join();

/// Solo cifre esadecimali minuscole, o null se non e' un'impronta.
String? cleanFingerprint(String? text) {
  final t = (text ?? '').replaceAll(RegExp(r'[\s:]'), '').toLowerCase();
  return RegExp(r'^[0-9a-f]{64}$').hasMatch(t) ? t : null;
}

/// Come la stampa l'agent: gruppi di quattro, quattro per riga.
String prettyFingerprint(String fp) => [
      for (var i = 0; i < fp.length; i += 16)
        [for (var j = i; j < i + 16 && j < fp.length; j += 4) fp.substring(j, j + 4)].join(' ')
    ].join('\n').toUpperCase();

/// Un certificato conosciuto deve avere l'impronta giusta, anche se il sistema lo riterrebbe valido;
/// senza impronta salvata vale il giudizio del sistema. Il controllo avviene prima di mandare qualsiasi cosa.
ConnectionTask<SecureSocket> _secure(ConnectionTask<SecureSocket> task, Iterable<String> pins) =>
    ConnectionTask.fromSocket(task.socket.then((s) {
      final cert = s.peerCertificate;
      final found = cert == null ? null : fingerprintOf(cert);
      if (found != null && pins.contains(found)) return s;
      s.destroy();
      throw IdentityException(found);
    }), task.cancel);

/// [pinsOf] da' le impronte salvate per un indirizzo.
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

/// Cosa c'e' a un indirizzo, scoperto senza mandare il token.
class Probe {
  const Probe({required this.secure, this.fingerprint});
  final bool secure;
  final String? fingerprint; // null se il certificato e' gia' riconosciuto dal sistema

  static const _wait = Duration(seconds: 6);

  /// Lancia [SocketException] o [TimeoutException] se non risponde nessuno.
  static Future<Probe> at(String host, int port) async {
    try {
      (await SecureSocket.connect(host, port, timeout: _wait)).destroy();
      return const Probe(secure: true);
    } on TlsException {
      // certificato non riconosciuto, oppure non parla TLS
    }
    try {
      final s = await SecureSocket.connect(host, port,
          timeout: _wait, context: SecurityContext(withTrustedRoots: false), onBadCertificate: (_) => true);
      final cert = s.peerCertificate;
      s.destroy();
      if (cert != null) return Probe(secure: true, fingerprint: fingerprintOf(cert));
    } on TlsException {
      // non parla TLS
    }
    return const Probe(secure: false);
  }
}
