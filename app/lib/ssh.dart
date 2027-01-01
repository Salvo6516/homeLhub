// The SSH connection of the terminal: login, identity of the server, sessions that stay open when changing page.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';
import 'package:xterm/xterm.dart';
import 'l10n.dart';
import 'storage.dart';

/// How to log in to a device. It does not go in the backup and never passes through the agent.
class SshLogin {
  const SshLogin({this.user = '', this.port, this.password = '', this.key = '', this.passphrase = '', this.remember = false, this.hostKey});
  factory SshLogin.fromJson(Map j) => SshLogin(
      user: '${j['user'] ?? ''}', port: j['port'] is int ? j['port'] as int : null, password: '${j['password'] ?? ''}',
      key: '${j['key'] ?? ''}', passphrase: '${j['passphrase'] ?? ''}', remember: j['remember'] == true, hostKey: j['hostKey'] as String?);

  final String user, password, key, passphrase;
  final int? port; // null = the one the agent says
  final bool remember; // password and key are saved only this way
  final String? hostKey; // fingerprint of the server already recognized

  SshLogin trusting(String? fingerprint) => SshLogin(
      user: user, port: port, password: password, key: key, passphrase: passphrase, remember: remember, hostKey: fingerprint);

  Map<String, dynamic> toJson() => {
        'user': user, 'port': port, 'hostKey': hostKey, 'remember': remember,
        if (remember) ...{'password': password, 'key': key, 'passphrase': passphrase},
      };
}

/// Saved logins and open terminals, one per device.
class Terminals {
  Terminals(this._storage);
  final DeviceStorage? _storage; // null = in memory only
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
    } catch (_) {} // damaged: it gets rewritten, at most the password is asked again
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

/// A question from the server beyond the password, for example a code. null = give up.
typedef AskServer = Future<String?> Function(String prompt, bool visible);

class TerminalSession extends ChangeNotifier {
  Terminal terminal = Terminal(maxLines: 5000);
  final controller = TerminalController();
  Link link = Link.idle;
  String? error, title;
  bool ctrl = false; // from the on-screen key: applies to the next character
  SSHClient? _client;
  SSHSession? _shell;
  int _turn = 0; // when closing while connecting, what comes later does not count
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

  /// [trust] decides whether the server is the right one, before sending it anything.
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
        // Only once: the same wrong password must not be repeated.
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
      // The previous one stays readable until the next login.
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

/// The reason, in words.
String explain(Object e, SshLogin login) => switch (e) {
      SSHKeyDecryptError() => login.passphrase.isEmpty
          ? tr('This key is protected: type its password.')
          : tr('The password of the key is wrong.'),
      SSHKeyDecodeError() || FormatException() || UnsupportedError() => tr('This file is not a private key that can be read.'),
      SSHAuthFailError() => login.key.isNotEmpty
          ? tr('Login refused: the server does not accept this user with this key.')
          : login.password.isEmpty
              ? tr('A password or a key is needed.')
              : tr('Login refused: wrong user or password, or the server accepts only keys.'),
      SSHAuthError() => tr('The server closed the connection before the login was complete.'),
      SSHHandshakeError() => tr('The server and this app do not understand each other: {e}', {'e': e}),
      SocketException() || TimeoutException() => tr('No SSH server answers on this port.'),
      SSHError() => tr('Could not connect: {e}', {'e': e}),
      _ => tr('Could not connect: {e}', {'e': e}),
    };
