// Il collegamento SSH del terminale: accesso, identita' del server, sessioni che restano aperte cambiando pagina.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';
import 'package:xterm/xterm.dart';
import 'storage.dart';

/// Come si entra in un dispositivo. Non va nel backup e non passa mai dall'agent.
class SshLogin {
  const SshLogin({this.user = '', this.port, this.password = '', this.key = '', this.passphrase = '', this.remember = false, this.hostKey});
  factory SshLogin.fromJson(Map j) => SshLogin(
      user: '${j['user'] ?? ''}', port: j['port'] is int ? j['port'] as int : null, password: '${j['password'] ?? ''}',
      key: '${j['key'] ?? ''}', passphrase: '${j['passphrase'] ?? ''}', remember: j['remember'] == true, hostKey: j['hostKey'] as String?);

  final String user, password, key, passphrase;
  final int? port; // null = quella che dice l'agent
  final bool remember; // password e chiave si salvano solo cosi'
  final String? hostKey; // impronta del server gia' riconosciuto

  SshLogin trusting(String? fingerprint) => SshLogin(
      user: user, port: port, password: password, key: key, passphrase: passphrase, remember: remember, hostKey: fingerprint);

  Map<String, dynamic> toJson() => {
        'user': user, 'port': port, 'hostKey': hostKey, 'remember': remember,
        if (remember) ...{'password': password, 'key': key, 'passphrase': passphrase},
      };
}

/// Accessi salvati e terminali aperti, uno per dispositivo.
class Terminals {
  Terminals(this._storage);
  final DeviceStorage? _storage; // null = solo in memoria
  final _open = <String, TerminalSession>{};
  Map<String, SshLogin>? _logins;
  Future<void> _writing = Future.value();

  TerminalSession of(String device) => _open.putIfAbsent(device, TerminalSession.new);

  Future<Map<String, SshLogin>> _all() async {
    if (_logins != null) return _logins!;
    final raw = await _storage?.read();
    var found = <String, SshLogin>{};
    try {
      found = {for (final e in (jsonDecode(raw ?? '{}') as Map).entries) '${e.key}': SshLogin.fromJson(e.value as Map)};
    } catch (_) {} // rovinato: si riscrive, al massimo si richiede la password
    return _logins ??= found;
  }

  Future<SshLogin?> login(String device) async => (await _all())[device];

  Future<void> save(String device, SshLogin login) => _write((all) => all[device] = login);

  Future<void> forget(String device) async {
    _open.remove(device)?.dispose();
    await _write((all) => all.remove(device));
  }

  Future<void> _write(void Function(Map<String, SshLogin>) change) => _writing = _writing.catchError((_) {}).then((_) async {
        final all = await _all(), before = jsonEncode(all);
        change(all);
        final now = jsonEncode(all);
        if (now != before) await _storage?.write(now);
      });

  void dispose() {
    for (final s in _open.values) {
      s.dispose();
    }
    _open.clear();
  }
}

enum Link { idle, connecting, open, closed }

/// Una domanda del server oltre alla password, per esempio un codice. null = si rinuncia.
typedef AskServer = Future<String?> Function(String prompt, bool visible);

class TerminalSession extends ChangeNotifier {
  Terminal terminal = Terminal(maxLines: 5000);
  final controller = TerminalController();
  Link link = Link.idle;
  String? error, title;
  bool ctrl = false; // dal tasto sullo schermo: vale per il prossimo carattere
  SSHClient? _client;
  SSHSession? _shell;
  int _turn = 0; // chiudendo mentre si collega, cio' che arriva dopo non conta
  bool _disposed = false;

  void _set(Link l, [String? e]) {
    link = l;
    error = e;
    if (!_disposed) notifyListeners();
  }

  void toggleCtrl() {
    ctrl = !ctrl;
    notifyListeners();
  }

  /// [trust] decide se il server e' quello giusto, prima di mandargli qualunque cosa.
  Future<void> open(String host, int port, SshLogin login,
      {required Future<bool> Function(String fingerprint) trust, required AskServer ask}) async {
    close();
    final turn = ++_turn;
    _set(Link.connecting);
    SSHClient? client;
    var refused = false, gaveUp = false, sentPassword = false, sentAnswer = false;
    try {
      final keys = login.key.isEmpty
          ? null
          : SSHKeyPair.fromPem(login.key, SSHKeyPair.isEncryptedPem(login.key) ? login.passphrase : null);
      final socket = await SSHSocket.connect(host, port, timeout: const Duration(seconds: 10));
      if (turn != _turn) {
        socket.destroy();
        return;
      }
      _client = client = SSHClient(
        socket,
        username: login.user,
        identities: keys,
        onVerifyHostKey: (type, fingerprint) async {
          final ok = await trust(latin1.decode(fingerprint));
          refused = !ok;
          return ok;
        },
        // Una volta sola: la stessa password sbagliata non va ripetuta.
        onPasswordRequest: login.password.isEmpty
            ? null
            : () {
                if (sentPassword) return null;
                sentPassword = true;
                return login.password;
              },
        onUserInfoRequest: (r) async {
          if (r.prompts.length == 1 && !r.prompts.single.echo && login.password.isNotEmpty && !sentAnswer) {
            sentAnswer = true;
            return [login.password];
          }
          final answers = <String>[];
          for (final p in r.prompts) {
            final a = await ask(p.promptText.trim(), p.echo);
            if (a == null) {
              gaveUp = true;
              return null;
            }
            answers.add(a);
          }
          return answers;
        },
      );
      await client.authenticated;
      if (turn != _turn) {
        client.close();
        return;
      }
      // Quello di prima resta leggibile finche' non si entra di nuovo.
      terminal = Terminal(maxLines: 5000, onTitleChange: (t) {
        title = t;
        if (!_disposed) notifyListeners();
      });
      title = null;
      final shell = _shell = await client.shell(pty: const SSHPtyConfig(width: 80, height: 24));
      if (turn != _turn) {
        client.close();
        return;
      }
      final t = terminal
        ..onOutput = _type
        ..onResize = (w, h, pw, ph) => shell.resizeTerminal(w, h, pw, ph);
      for (final out in [shell.stdout, shell.stderr]) {
        const Utf8Decoder(allowMalformed: true).bind(out).listen(t.write, onError: (_) {});
      }
      unawaited(shell.done.then((_) => _ended(turn), onError: (_) => _ended(turn)));
      unawaited(client.done.then((_) => _ended(turn), onError: (_) => _ended(turn)));
      _set(Link.open);
    } catch (e) {
      client?.close();
      if (turn == _turn) _set(Link.idle, refused || gaveUp ? null : explain(e, login));
    }
  }

  void _type(String data) {
    var out = data;
    if (ctrl && data.length == 1) {
      final c = data.toUpperCase().codeUnitAt(0);
      if (c >= 0x40 && c < 0x60) out = String.fromCharCode(c & 0x1f);
      ctrl = false;
      if (!_disposed) notifyListeners();
    }
    if (link == Link.open) _shell?.write(utf8.encode(out));
  }

  void _ended(int turn) {
    if (turn != _turn) return;
    _turn++;
    _client?.close();
    _client = _shell = null;
    _set(Link.closed);
  }

  void close() {
    _turn++;
    _client?.close();
    _client = _shell = null;
    ctrl = false;
    if (link != Link.idle) _set(Link.idle);
  }

  @override
  void dispose() {
    _disposed = true;
    close();
    super.dispose();
  }
}

/// Il motivo, in parole.
String explain(Object e, SshLogin login) => switch (e) {
      SSHKeyDecryptError() => login.passphrase.isEmpty
          ? 'Questa chiave è protetta: scrivi la sua password.'
          : 'La password della chiave è sbagliata.',
      SSHKeyDecodeError() || FormatException() || UnsupportedError() => 'Questo file non è una chiave privata che so leggere.',
      SSHAuthFailError() => login.key.isNotEmpty
          ? 'Non entra: il server non accetta questo utente con questa chiave.'
          : login.password.isEmpty
              ? 'Serve la password, o una chiave.'
              : 'Non entra: utente o password sbagliati, oppure il server accetta solo le chiavi.',
      SSHAuthError() => 'Il server ha chiuso la connessione prima di finire l\'accesso.',
      SSHHandshakeError() => 'Il server non si capisce con questa app: $e',
      SocketException() || TimeoutException() => 'Non risponde nessun server SSH su questa porta.',
      SSHError() => 'Collegamento non riuscito: $e',
      _ => 'Collegamento non riuscito: $e',
    };
