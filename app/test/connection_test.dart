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
    final d = Device(id: '1', name: 'pc', host: '127.0.0.1', port: port, token: 'segreto', secure: true,
        fingerprint: fingerprint, modules: modules(['stats']));
    final store = DeviceStore(storage: MemoryStorage());
    addTearDown(store.dispose);
    await store.put(d);
    return store.stateOf(d);
  }

  test('il token va solo a chi ha il certificato salvato', () async {
    HttpOverrides.global = null; // rete vera, non quella finta di flutter_test
    selfSigned('vero');
    selfSigned('finto');
    final real = await serve('vero.pem', 'vero.key');
    expect((await poll(real.port, pin('vero'))).status, Status.online);
    expect(asked, everyElement('Bearer segreto'));

    for (final wrong in [pin('finto'), null]) {
      expect((await poll(real.port, wrong)).status, Status.identity);
      expect(asked, isEmpty);
    }

    // Chi si spaccia per lui allegando anche il certificato vero, che e' pubblico.
    openssl(['req', '-new', '-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:prime256v1', '-nodes',
        '-keyout', 'ladro.key', '-out', 'ladro.csr', '-subj', '/CN=ladro']);
    openssl(['x509', '-req', '-in', 'ladro.csr', '-CA', 'finto.pem', '-CAkey', 'finto.key', '-CAcreateserial',
        '-out', 'ladro.pem', '-days', '30']);
    File('${dir.path}/catena.pem').writeAsStringSync(
        File('${dir.path}/ladro.pem').readAsStringSync() + File('${dir.path}/vero.pem').readAsStringSync());
    final thief = await serve('catena.pem', 'ladro.key');
    expect((await poll(thief.port, pin('vero'))).status, Status.identity);
    expect(asked, isEmpty);
  }, skip: !_openssl);

  test('sonda', () async {
    selfSigned('sonda');
    asked.clear();
    final s = await serve('sonda.pem', 'sonda.key');
    final found = await Probe.at('127.0.0.1', s.port);
    expect((found.secure, found.fingerprint), (true, pin('sonda')));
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

  test('elenchi vecchi e importazione', () async {
    final old = Device.fromJson({'id': '1', 'name': 'pc', 'host': 'h', 'port': 8000, 'token': 't'});
    expect((old.secure, old.fingerprint, old.uri('/x').scheme), (false, null, 'http'));
    final store = DeviceStore(storage: MemoryStorage(), client: MockClient((_) async => http.Response('{}', 200)));
    await store.put(old.withConnection(secure: true, fingerprint: 'ab' * 32));
    await store.merge([old]);
    expect((store.devices.single.secure, store.devices.single.fingerprint), (true, 'ab' * 32));
    store.dispose();
  });

  group('conferma', () {
    final a = 'ab' * 32, b = 'cd' * 32;
    final fresh = Device(id: '1', name: 'pc', host: 'h', token: 't', secure: true);

    Future<Device?> run(WidgetTester t, Device d, Probe? found, {String? expected, String? tap, String? see}) async {
      Device? out;
      await t.pumpWidget(MaterialApp(
          home: Builder(
              builder: (c) => TextButton(
                  onPressed: () async => out = await establish(c, d,
                      expected: expected,
                      probe: (_, _) async => found ?? (throw const SocketException('spento'))),
                  child: const Text('vai')))));
      await t.tap(find.text('vai'));
      await t.pumpAndSettle();
      if (see != null) expect(find.textContaining(see), findsWidgets);
      if (tap != null) {
        await t.tap(find.text(tap));
        await t.pumpAndSettle();
      }
      expect(find.byType(AlertDialog), findsNothing);
      return out;
    }

    testWidgets('casi', (t) async {
      final self = Probe(secure: true, fingerprint: a);
      expect((await run(t, fresh, self, see: 'ABAB ABAB ABAB ABAB', tap: 'È uguale'))?.fingerprint, a);
      expect(await run(t, fresh, self, tap: 'Annulla'), isNull);
      expect((await run(t, fresh, self, expected: a))?.fingerprint, a); // dal QR: nessuna domanda
      expect(await run(t, fresh, self, expected: b, see: 'codice QR', tap: 'Chiudi'), isNull);
      final saved = fresh.withConnection(secure: true, fingerprint: b);
      expect((await run(t, saved, self, see: 'Identità cambiata', tap: 'È uguale'))?.fingerprint, a);
      expect((await run(t, fresh, const Probe(secure: true)))?.fingerprint, isNull);
      // In chiaro: si accetta solo per scelta, e mai se prima era cifrato
      const plain = Probe(secure: false);
      expect((await run(t, fresh, plain, see: 'non cifra', tap: 'Continua'))?.secure, isFalse);
      expect(await run(t, saved, plain, tap: 'Chiudi'), isNull);
      expect((await run(t, fresh, null, tap: 'Salva comunque'))?.secure, isTrue);
    });
  });

  testWidgets('senza il modulo dello stato risulta acceso', (t) async {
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
    expect(find.text('1 acceso su 1'), findsOneWidget);
    expect(paths.toSet(), {'https /info'});
    expect(moodOf(d, store.stateOf(d)), Mood.awake);
    await t.tap(find.text('nas'));
    await t.pumpAndSettle();
    expect(find.byType(FilesPage), findsOneWidget); // si apre sulla prima pagina che c'e'
    expect(find.text('File'), findsOneWidget);
    expect(find.text('Stato'), findsNothing);
    expect(find.text('Media'), findsNothing);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('propone la cifratura quando l\'agent la sa fare', (t) async {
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
    expect(find.textContaining('non\u00a0cifrata'), findsOneWidget);
    expect(find.text('Attiva'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}
