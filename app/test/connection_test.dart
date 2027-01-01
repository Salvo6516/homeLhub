import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:homelhub/connection.dart';
import 'package:homelhub/devices.dart';
import 'package:homelhub/main.dart';
import 'package:homelhub/trust.dart';
import 'package:homelhub/ui/fields.dart';
import 'package:homelhub/ui/face.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:homelhub/files_page.dart';
import 'fakes.dart';
import 'app_test.dart' show MemoryStorage, stats;

final _openssl = Process.runSync('which', ['openssl']).exitCode == 0;

void main() {
  late Directory dir;
  final asked = <String>[];
  setUpAll(() => dir = Directory.systemTemp.createTempSync('homelhub'));
  tearDownAll(() => dir.deleteSync(recursive: true));

  void openssl(List<String> args) {
    final r = Process.runSync('openssl', args, workingDirectory: dir.path);
    if (r.exitCode != 0) fail('${r.stderr}');
  }

  void selfSigned(String name) => openssl(['req', '-x509', '-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:prime256v1',
        '-nodes', '-keyout', '$name.key', '-out', '$name.pem', '-days', '30', '-subj', '/CN=HomeLhub']);

  String pin(String name) {
    final r = Process.runSync('openssl', ['x509', '-in', '$name.pem', '-noout', '-fingerprint', '-sha256'],
        workingDirectory: dir.path);
    return cleanFingerprint('${r.stdout}'.trim().split('=').last)!;
  }

  Future<HttpServer> serve(String chain, String key) async {
    final context = SecurityContext()
      ..useCertificateChain('${dir.path}/$chain')
      ..usePrivateKey('${dir.path}/$key');
    final server = await HttpServer.bindSecure('127.0.0.1', 0, context);
    addTearDown(() => server.close(force: true));
    server.listen((r) {
      asked.add('${r.headers.value('authorization')}');
      r.response
        ..write(jsonEncode(stats))
        ..close();
    }, onError: (_) {});
    return server;
  }

  Future<DeviceState> poll(int port, String? fingerprint) async {
    asked.clear();
    final d = Device(id: '1', name: 'pc', host: '127.0.0.1', port: port, token: 'secret', secure: true,
        fingerprint: fingerprint, modules: modules(['stats']));
    final store = DeviceStore(storage: MemoryStorage());
    addTearDown(store.dispose);
    await store.put(d);
    return store.stateOf(d);
  }

  test('the token goes only to whoever has the saved certificate', () async {
    HttpOverrides.global = null; // real network, not the fake one of flutter_test
    selfSigned('real');
    selfSigned('fake');
    final real = await serve('real.pem', 'real.key');
    expect((await poll(real.port, pin('real'))).status, Status.online);
    expect(asked, everyElement('Bearer secret'));

    for (final wrong in [pin('fake'), null]) {
      expect((await poll(real.port, wrong)).status, Status.identity);
      expect(asked, isEmpty);
    }

    // Whoever pretends to be it, even attaching the real certificate, which is public.
    openssl(['req', '-new', '-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:prime256v1', '-nodes',
        '-keyout', 'thief.key', '-out', 'thief.csr', '-subj', '/CN=thief']);
    openssl(['x509', '-req', '-in', 'thief.csr', '-CA', 'fake.pem', '-CAkey', 'fake.key', '-CAcreateserial',
        '-out', 'thief.pem', '-days', '30']);
    File('${dir.path}/chain.pem').writeAsStringSync(
        File('${dir.path}/thief.pem').readAsStringSync() + File('${dir.path}/real.pem').readAsStringSync());
    final thief = await serve('chain.pem', 'thief.key');
    expect((await poll(thief.port, pin('real'))).status, Status.identity);
    expect(asked, isEmpty);
  }, skip: !_openssl);

  test('probe', () async {
    selfSigned('probe');
    asked.clear();
    final s = await serve('probe.pem', 'probe.key');
    final found = await Probe.at('127.0.0.1', s.port);
    expect((found.secure, found.fingerprint), (true, pin('probe')));
    final plain = await HttpServer.bind('127.0.0.1', 0);
    addTearDown(() => plain.close(force: true));
    plain.listen((r) => r.response.close(), onError: (_) {});
    expect((await Probe.at('127.0.0.1', plain.port)).secure, isFalse);
    expect(asked, isEmpty);
    final gone = await ServerSocket.bind('127.0.0.1', 0);
    final port = gone.port;
    await gone.close();
    await expectLater(Probe.at('127.0.0.1', port), throwsA(isA<SocketException>()));
  }, skip: !_openssl);

  test('old lists and import', () async {
    final old = Device.fromJson({'id': '1', 'name': 'pc', 'host': 'h', 'port': 8000, 'token': 't'});
    expect((old.secure, old.fingerprint, old.uri('/x').scheme), (false, null, 'http'));
    final store = DeviceStore(storage: MemoryStorage(), client: MockClient((_) async => http.Response('{}', 200)));
    await store.put(old.withConnection(secure: true, fingerprint: 'ab' * 32));
    await store.merge([old]);
    expect((store.devices.single.secure, store.devices.single.fingerprint), (true, 'ab' * 32));
    store.dispose();
  });

  group('confirm', () {
    final a = 'ab' * 32, b = 'cd' * 32;
    final fresh = Device(id: '1', name: 'pc', host: 'h', token: 't', secure: true);

    Future<Device?> run(WidgetTester t, Device d, Probe? found, {String? expected, String? tap, String? see}) async {
      Device? out;
      await t.pumpWidget(MaterialApp(
          home: Builder(
              builder: (c) => TextButton(
                  onPressed: () async => out = await establish(c, d,
                      expected: expected,
                      probe: (_, _) async => found ?? (throw const SocketException('off'))),
                  child: const Text('go')))));
      await t.tap(find.text('go'));
      await t.pumpAndSettle();
      if (see != null) expect(find.textContaining(see), findsWidgets);
      if (tap != null) {
        await t.tap(find.text(tap));
        await t.pumpAndSettle();
      }
      expect(find.byType(AlertDialog), findsNothing);
      return out;
    }

    testWidgets('cases', (t) async {
      final self = Probe(secure: true, fingerprint: a);
      expect((await run(t, fresh, self, see: 'ABAB ABAB ABAB ABAB', tap: 'It matches'))?.fingerprint, a);
      expect(await run(t, fresh, self, tap: 'Cancel'), isNull);
      expect((await run(t, fresh, self, expected: a))?.fingerprint, a); // from the QR code: no question
      expect(await run(t, fresh, self, expected: b, see: 'QR code', tap: 'Close'), isNull);
      final saved = fresh.withConnection(secure: true, fingerprint: b);
      expect((await run(t, saved, self, see: 'Identity changed', tap: 'It matches'))?.fingerprint, a);
      expect((await run(t, fresh, const Probe(secure: true)))?.fingerprint, isNull);
      // In the clear: accepted only by choice, and never if it was encrypted before
      const plain = Probe(secure: false);
      expect((await run(t, fresh, plain, see: 'does not encrypt', tap: 'Continue'))?.secure, isFalse);
      expect(await run(t, saved, plain, tap: 'Close'), isNull);
      expect((await run(t, fresh, null, tap: 'Save anyway'))?.secure, isTrue);
    });
  });

  testWidgets('without the status module it counts as on', (t) async {
    final d = Device(id: '1', name: 'nas', host: 'h', token: 't', secure: true, modules: modules(['files']));
    final paths = <String>[];
    final storage = MemoryStorage()..value = jsonEncode([d.toJson()]);
    final store = DeviceStore(
        storage: storage,
        client: MockClient((r) async {
          paths.add('${r.url.scheme} ${r.url.path}');
          return http.Response(jsonEncode({...infoWith(['files']), 'tls': {'fingerprint': 'x'}}), 200);
        }));
    await t.pumpWidget(HomeLhubApp(store: store));
    await t.pumpAndSettle();
    expect(find.text('1 of 1 is on'), findsOneWidget);
    expect(paths.toSet(), {'https /info'});
    expect(moodOf(d, store.stateOf(d)), Mood.awake);
    await t.tap(find.text('nas'));
    await t.pumpAndSettle();
    expect(find.byType(FilesPage), findsOneWidget); // opens on the first page there is
    expect(find.text('File'), findsOneWidget);
    expect(find.text('Status'), findsNothing);
    expect(find.text('Media'), findsNothing);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('offers encryption when the agent can do it', (t) async {
    final d = Device(id: '1', name: 'pc', host: 'h', token: 't');
    final storage = MemoryStorage()..value = jsonEncode([d.toJson()]);
    final store = DeviceStore(
        storage: storage,
        client: MockClient((r) async => http.Response(
            jsonEncode(r.url.path == '/info'
                ? {...infoWith(['stats']), 'tls': {'mode': 'optional', 'fingerprint': 'x'}}
                : stats),
            200)));
    await t.pumpWidget(HomeLhubApp(store: store));
    await t.pumpAndSettle();
    await t.tap(find.text('pc'));
    await t.pumpAndSettle();
    expect(find.textContaining('not\u00a0encrypted'), findsOneWidget);
    expect(find.text('Encrypt now'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}
