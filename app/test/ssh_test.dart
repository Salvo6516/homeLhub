// Terminale: con un vero server SSH, acceso solo per il test, e la pagina che lo usa.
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
final String? _skip = Platform.isLinux && _sshd != null && _user.isNotEmpty ? null : 'qui non c\'è sshd';

class Server {
  Server(this.dir, this.port, this._process, this.fingerprint);
  final Directory dir;
  final int port;
  final Process _process;
  final String fingerprint;
  String key(String name) => File('${dir.path}/$name').readAsStringSync();

  static Future<Server> start() async {
    final dir = Directory.systemTemp.createTempSync('homelhub-ssh');
    for (final (name, pass) in [('host', ''), ('user', ''), ('locked', 'segreta'), ('other', '')]) {
      await Process.run('ssh-keygen', ['-q', '-t', 'ed25519', '-N', pass, '-f', '${dir.path}/$name']);
    }
    File('${dir.path}/auth').writeAsStringSync(
        File('${dir.path}/user.pub').readAsStringSync() + File('${dir.path}/locked.pub').readAsStringSync());
    final free = await ServerSocket.bind('127.0.0.1', 0), port = free.port;
    await free.close();
    File('${dir.path}/conf').writeAsStringSync('Port $port\nListenAddress 127.0.0.1\nHostKey ${dir.path}/host\n'
        'AuthorizedKeysFile ${dir.path}/auth\nPasswordAuthentication no\nKbdInteractiveAuthentication no\n'
        'UsePAM no\nStrictModes no\nPidFile none\nForceCommand /bin/sh\n'); // non la shell di chi fa il test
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

/// Rete vera e tempo finto insieme: un po' dell'una, un po' dell'altro.
Future<void> both(WidgetTester t, bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pump(const Duration(milliseconds: 20));
  }
  await t.pump(const Duration(milliseconds: 400));
}

void main() {
  group('server vero', skip: _skip, () {
    late Server server;
    setUpAll(() async => server = await Server.start());
    tearDownAll(() => server.stop());

    Future<String?> none(String p, bool v) async => null;

    test('entra, scrive, ridimensiona, esce', () async {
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
      s.terminal.textInput('c'); // Ctrl dal tasto sullo schermo
      expect(s.ctrl, isFalse);
      s.terminal.textInput('echo dopo\$((1+1))\r');
      await until(() => screen(s).contains('dopo2'));
      expect(screen(s), contains('dopo2'));
      s.terminal.textInput('exit\r');
      await until(() => s.link == Link.closed);
      expect(s.link, Link.closed);
      expect(screen(s), contains('dopo2')); // resta da leggere
      s.dispose();
    });

    test('chi non entra sa perche\'', () async {
      Future<(Link, String)> tries(SshLogin l, {int? port, bool trust = true}) async {
        final s = TerminalSession();
        await s.open('127.0.0.1', port ?? server.port, l, trust: (_) async => trust, ask: none);
        final r = (s.link, s.error ?? '');
        s.dispose();
        return r;
      }

      expect(await tries(SshLogin(user: _user, key: server.key('locked'), passphrase: 'segreta')), (Link.open, ''));
      expect((await tries(SshLogin(user: _user, key: server.key('locked')))).$2, contains('protetta'));
      expect((await tries(SshLogin(user: _user, key: server.key('locked'), passphrase: 'x'))).$2, contains('sbagliata'));
      expect((await tries(SshLogin(user: _user, key: server.key('other')))).$2, contains('non accetta'));
      expect((await tries(SshLogin(user: _user, password: 'x'))).$2, contains('solo le chiavi'));
      expect((await tries(SshLogin(user: _user, key: 'boh'))).$2, contains('non è una chiave'));
      expect((await tries(SshLogin(user: _user, key: server.key('user')), port: 1)).$2, contains('Non risponde'));
      expect(await tries(SshLogin(user: _user, key: server.key('user')), trust: false), (Link.idle, '')); // l'ha deciso chi usa l'app
    });

    test('chiudere mentre si collega', () async {
      final s = TerminalSession();
      final opening = s.open('127.0.0.1', server.port, SshLogin(user: _user, key: server.key('user')), trust: (_) async => true, ask: none);
      s.close();
      await opening;
      expect(s.link, Link.idle);
      s.dispose();
    });

    for (final (name, vouched, secure) in [('l\'agent garantisce', true, true), ('in chiaro si chiede', true, false), ('impronta diversa', false, true)]) {
      testWidgets('pagina: $name', (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(380, 800);
        addTearDown(t.view.reset);
        final store = DeviceStore(
            storage: MemoryStorage(),
            client: MockClient((r) async => http.Response(
                jsonEncode(r.url.path == '/m/terminal/ssh'
                    ? {'port': server.port, 'user': _user, 'running': true, 'keys': [vouched ? server.fingerprint : 'SHA256:altra']}
                    : infoWith([], more: [mod('terminal', 'Terminale', more: {'page': [{'type': 'terminal'}]})])),
                200)));
        await store.put(Device(id: '1', name: 'nas', host: '127.0.0.1', token: 't', secure: secure));
        await store.terminals.save('1', SshLogin(user: _user, key: server.key('user'), remember: true));
        final s = Settings();
        await t.pumpWidget(MaterialApp(theme: appTheme(s.palette(s.slotFor(dark: false))), home: DevicePage(store: store, id: '1')));
        await t.pumpAndSettle();
        expect(find.byType(TerminalPanel), findsOneWidget);
        final session = store.terminals.of('1');
        await t.tap(find.text('Entra'));
        await both(t, () => session.link == Link.open || find.byType(AlertDialog).evaluate().isNotEmpty);
        if (!vouched || !secure) {
          expect(session.link, Link.connecting); // finche' non si risponde non si manda niente
          expect(find.text(vouched ? 'È il tuo dispositivo?' : 'Il server SSH non è quello previsto'), findsOneWidget);
          expect(find.text(server.fingerprint), findsOneWidget);
          await t.tap(find.text(vouched ? 'È uguale' : 'Annulla').last);
          await both(t, () => session.link != Link.connecting);
        }
        if (vouched) {
          expect(session.link, Link.open);
          expect(find.byType(TerminalView), findsOneWidget);
          expect((await store.terminals.login('1'))!.hostKey, server.fingerprint);
          // Cambiando pagina la sessione resta aperta.
          await t.tap(find.text('Moduli'));
          await t.pump();
          expect(find.byType(TerminalView), findsNothing);
          await t.tap(find.text('Terminale').last);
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

  test('gli accessi: password solo se lo si chiede, mai nell\'elenco dei dispositivi', () async {
    final disk = MemoryStorage();
    final a = Terminals(disk);
    await a.save('1', const SshLogin(user: 'io', password: 'segreta', hostKey: 'SHA256:x'));
    expect(disk.value, isNot(contains('segreta')));
    expect((await Terminals(disk).login('1'))!.hostKey, 'SHA256:x');
    await a.save('1', const SshLogin(user: 'io', password: 'segreta', remember: true));
    expect((await Terminals(disk).login('1'))!.password, 'segreta');
    await a.forget('1');
    expect(jsonDecode(disk.value!), isEmpty);
    disk.value = 'rotto';
    expect(await Terminals(disk).login('1'), null);
  });

  testWidgets('server spento: si dice come accenderlo', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(340, 800);
    addTearDown(t.view.reset);
    final store = DeviceStore(
        storage: MemoryStorage(),
        client: MockClient((r) async => http.Response.bytes(
            utf8.encode(jsonEncode(r.url.path == '/m/terminal/ssh'
                ? {'port': 2200, 'user': 'io', 'running': false, 'keys': [], 'help': 'Accendilo così.'}
                : infoWith([], more: [mod('terminal', 'Terminale', more: {'page': [{'type': 'terminal'}]})]))),
            200)));
    await store.put(Device(id: '1', name: 'nas', host: 'h', token: 't', secure: true));
    final s = Settings();
    await t.pumpWidget(MaterialApp(theme: appTheme(s.palette(s.slotFor(dark: false))), home: DevicePage(store: store, id: '1')));
    await t.pumpAndSettle();
    expect(find.textContaining('Accendilo così.'), findsOneWidget);
    expect(find.widgetWithText(TextField, '2200'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });
}
