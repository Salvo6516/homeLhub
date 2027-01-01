// Terminal: with a real SSH server, started only for the test, and the page that uses it.
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:homelhub/device_page.dart';
import 'package:homelhub/devices.dart';
import 'package:homelhub/settings.dart';
import 'package:homelhub/ssh.dart';
import 'package:homelhub/terminal_page.dart';
import 'package:homelhub/ui/theme.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xterm/xterm.dart';
import 'app_test.dart' show MemoryStorage;
import 'fakes.dart';

final _sshd = ['/usr/bin/sshd', '/usr/sbin/sshd'].where((p) => File(p).existsSync()).firstOrNull;
final _user = Platform.environment['USER'] ?? '';
final String? _skip = Platform.isLinux && _sshd != null && _user.isNotEmpty ? null : 'there is no sshd here';

class Server {
  Server(this.dir, this.port, this._process, this.fingerprint);
  final Directory dir;
  final int port;
  final Process _process;
  final String fingerprint;
  String key(String name) => File('${dir.path}/$name').readAsStringSync();

  static Future<Server> start() async {
    final dir = Directory.systemTemp.createTempSync('homelhub-ssh');
    for (final (name, pass) in [('host', ''), ('user', ''), ('locked', 'secret'), ('other', '')]) {
      await Process.run('ssh-keygen', ['-q', '-t', 'ed25519', '-N', pass, '-f', '${dir.path}/$name']);
    }
    File('${dir.path}/auth').writeAsStringSync(
        File('${dir.path}/user.pub').readAsStringSync() + File('${dir.path}/locked.pub').readAsStringSync());
    final free = await ServerSocket.bind('127.0.0.1', 0), port = free.port;
    await free.close();
    File('${dir.path}/conf').writeAsStringSync('Port $port\nListenAddress 127.0.0.1\nHostKey ${dir.path}/host\n'
        'AuthorizedKeysFile ${dir.path}/auth\nPasswordAuthentication no\nKbdInteractiveAuthentication no\n'
        'UsePAM no\nStrictModes no\nPidFile none\nForceCommand /bin/sh\n'); // not the shell of whoever runs the tests
    final process = await Process.start(_sshd!, ['-D', '-f', '${dir.path}/conf', '-E', '${dir.path}/log']);
    for (var i = 0; i < 50; i++) {
      try {
        (await Socket.connect('127.0.0.1', port)).destroy();
        break;
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
    final said = await Process.run('ssh-keygen', ['-lf', '${dir.path}/host.pub']);
    return Server(dir, port, process, '${said.stdout}'.split(' ')[1]);
  }

  void stop() {
    _process.kill();
    dir.deleteSync(recursive: true);
  }
}

String screen(TerminalSession s) => s.terminal.buffer.getText();

Future<void> until(bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

/// Real network and fake time together: a bit of one, a bit of the other.
Future<void> both(WidgetTester t, bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pump(const Duration(milliseconds: 20));
  }
  await t.pump(const Duration(milliseconds: 400));
}

void main() {
  group('real server', skip: _skip, () {
    late Server server;
    setUpAll(() async => server = await Server.start());
    tearDownAll(() => server.stop());

    Future<String?> none(String p, bool v) async => null;

    test('logs in, types, resizes, leaves', () async {
      final s = TerminalSession();
      String? seen;
      await s.open('127.0.0.1', server.port, SshLogin(user: _user, key: server.key('user')),
          trust: (f) async => (seen = f) != '', ask: none);
      expect((s.link, s.error, seen), (Link.open, null, server.fingerprint));
      s.terminal.resize(91, 33);
      s.terminal.textInput('stty size; echo "perché €"\r');
      await until(() => screen(s).contains('\nperché €'));
      expect(screen(s), allOf(contains('33 91'), contains('\nperché €')));
      s.terminal.textInput('sleep 20\r');
      await Future<void>.delayed(const Duration(milliseconds: 200));
      s.toggleCtrl();
      s.terminal.textInput('c'); // Ctrl from the on-screen key
      expect(s.ctrl, isFalse);
      s.terminal.textInput('echo after\$((1+1))\r');
      await until(() => screen(s).contains('after2'));
      expect(screen(s), contains('after2'));
      s.terminal.textInput('exit\r');
      await until(() => s.link == Link.closed);
      expect(s.link, Link.closed);
      expect(screen(s), contains('after2')); // stays there to be read
      s.dispose();
    });

    test('whoever does not get in knows why', () async {
      Future<(Link, String)> tries(SshLogin l, {int? port, bool trust = true}) async {
        final s = TerminalSession();
        await s.open('127.0.0.1', port ?? server.port, l, trust: (_) async => trust, ask: none);
        final r = (s.link, s.error ?? '');
        s.dispose();
        return r;
      }

      expect(await tries(SshLogin(user: _user, key: server.key('locked'), passphrase: 'secret')), (Link.open, ''));
      expect((await tries(SshLogin(user: _user, key: server.key('locked')))).$2, contains('protected'));
      expect((await tries(SshLogin(user: _user, key: server.key('locked'), passphrase: 'x'))).$2, contains('wrong'));
      expect((await tries(SshLogin(user: _user, key: server.key('other')))).$2, contains('does not accept'));
      expect((await tries(SshLogin(user: _user, password: 'x'))).$2, contains('only keys'));
      expect((await tries(SshLogin(user: _user, key: 'dunno'))).$2, contains('not a private key'));
      expect((await tries(SshLogin(user: _user, key: server.key('user')), port: 1)).$2, contains('No SSH server'));
      expect(await tries(SshLogin(user: _user, key: server.key('user')), trust: false), (Link.idle, ''));
    });

    test('closing while connecting', () async {
      final s = TerminalSession();
      final opening = s.open('127.0.0.1', server.port, SshLogin(user: _user, key: server.key('user')), trust: (_) async => true, ask: none);
      s.close();
      await opening;
      expect(s.link, Link.idle);
      s.dispose();
    });

    for (final (name, vouched, secure) in [('the agent vouches', true, true), ('in the clear it asks', true, false), ('different fingerprint', false, true)]) {
      testWidgets('page: $name', (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(380, 800);
        addTearDown(t.view.reset);
        final store = DeviceStore(
            storage: MemoryStorage(),
            client: MockClient((r) async => http.Response(
                jsonEncode(r.url.path == '/m/terminal/ssh'
                    ? {'port': server.port, 'user': _user, 'running': true, 'keys': [vouched ? server.fingerprint : 'SHA256:other']}
                    : infoWith([], more: [mod('terminal', 'Terminal', more: {'page': [{'type': 'terminal'}]})])),
                200)));
        await store.put(Device(id: '1', name: 'nas', host: '127.0.0.1', token: 't', secure: secure));
        await store.terminals.save('1', SshLogin(user: _user, key: server.key('user'), remember: true));
        final s = Settings();
        await t.pumpWidget(MaterialApp(theme: appTheme(s.palette(s.slotFor(dark: false))), home: DevicePage(store: store, id: '1')));
        await t.pumpAndSettle();
        expect(find.byType(TerminalPanel), findsOneWidget);
        final session = store.terminals.of('1');
        await t.tap(find.text('Log in'));
        await both(t, () => session.link == Link.open || find.byType(AlertDialog).evaluate().isNotEmpty);
        if (!vouched || !secure) {
          expect(session.link, Link.connecting); // nothing is sent until there is an answer
          expect(find.text(vouched ? 'Is it your device?' : 'This is not the expected SSH server'), findsOneWidget);
          expect(find.text(server.fingerprint), findsOneWidget);
          await t.tap(find.text(vouched ? 'It matches' : 'Cancel').last);
          await both(t, () => session.link != Link.connecting);
        }
        if (vouched) {
          expect(session.link, Link.open);
          expect(find.byType(TerminalView), findsOneWidget);
          expect((await store.terminals.login('1'))!.hostKey, server.fingerprint);
          // The session stays open when changing page.
          await t.tap(find.text('Modules'));
          await t.pump();
          expect(find.byType(TerminalView), findsNothing);
          await t.tap(find.text('Terminal').last);
          await t.pump();
          await t.pump();
          expect((session.link, find.byType(TerminalView).evaluate().length), (Link.open, 1));
          await t.tap(find.text('Ctrl'));
          await t.pump();
          expect(session.ctrl, isTrue);
          expect(t.takeException(), isNull);
        } else {
          expect((session.link, session.error), (Link.idle, null));
          expect((await store.terminals.login('1'))!.hostKey, null);
        }
        await t.runAsync(() async => session.close());
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 15));
      });
    }
  });

  test('the logins: password only when asked to, never in the device list', () async {
    final disk = MemoryStorage();
    final a = Terminals(disk);
    await a.save('1', const SshLogin(user: 'self', password: 'secret', hostKey: 'SHA256:x'));
    expect(disk.value, isNot(contains('secret')));
    expect((await Terminals(disk).login('1'))!.hostKey, 'SHA256:x');
    await a.save('1', const SshLogin(user: 'self', password: 'secret', remember: true));
    expect((await Terminals(disk).login('1'))!.password, 'secret');
    await a.forget('1');
    expect(jsonDecode(disk.value!), isEmpty);
    disk.value = 'broken';
    expect(await Terminals(disk).login('1'), null);
  });

  testWidgets('server off: the page says how to turn it on', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(340, 800);
    addTearDown(t.view.reset);
    final store = DeviceStore(
        storage: MemoryStorage(),
        client: MockClient((r) async => http.Response.bytes(
            utf8.encode(jsonEncode(r.url.path == '/m/terminal/ssh'
                ? {'port': 2200, 'user': 'self', 'running': false, 'keys': [], 'help': 'Turn it on like this.'}
                : infoWith([], more: [mod('terminal', 'Terminal', more: {'page': [{'type': 'terminal'}]})]))),
            200)));
    await store.put(Device(id: '1', name: 'nas', host: 'h', token: 't', secure: true));
    final s = Settings();
    await t.pumpWidget(MaterialApp(theme: appTheme(s.palette(s.slotFor(dark: false))), home: DevicePage(store: store, id: '1')));
    await t.pumpAndSettle();
    expect(find.textContaining('Turn it on like this.'), findsOneWidget);
    expect(find.widgetWithText(TextField, '2200'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });
}
