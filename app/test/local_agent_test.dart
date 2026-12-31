import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homelhub/backup.dart';
import 'package:homelhub/devices.dart';
import 'package:homelhub/local_agent.dart';
import 'package:homelhub/main.dart';
import 'package:homelhub/qr.dart';
import 'package:homelhub/settings.dart';
import 'package:homelhub/this_device_page.dart';
import 'package:homelhub/ui/kit.dart';
import 'package:homelhub/ui/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'app_test.dart' show MemoryStorage;

/// Un PC con ancora l'agent installato a mano.
class FakePc extends FakeHost {
  FakePc(super.dir);
  bool taken = false, early = false, refuse = false;
  @override
  Future<Map<String, dynamic>> state() async => {
        'on': on, 'auto': auto, 'name': 'pc', 'linger': early, 'build': 'nuovo',
        'old': taken ? null : {'folder': '/home/io/homeLhub/agent', 'active': true, 'listen': '100.64.0.9', 'port': 8000},
      };
  @override
  Future<void> takeover() async {
    if (refuse) throw const AgentError('Autorizzazione non concessa');
    File('${dir.path}/config.json').writeAsStringSync(jsonEncode({
      'token': 'codice-di-prima-di-prova', 'name': 'il mio pc', 'listen': ['100.64.0.9', '127.0.0.1'], 'port': 8000,
      'shared_dirs': {'Foto': '/x/Foto'}, 'chiave_futura': 1,
    }));
    taken = true;
    await start();
  }

  @override
  Future<void> setEarly(bool v) async => early = v;
  @override
  List<Need> get needs => const [];
  @override
  get words => const (auto: 'Riparte', busy: 'Scegline un\'altra.', on: ' Continua anche a finestra chiusa.');
}

class FakeHost implements AgentHost {
  FakeHost(this.dir);
  final Directory dir;
  final calls = <String>[];
  bool on = false, auto = true, works = true;
  @override
  Future<Map<String, dynamic>> state() async =>
      {'on': on, 'auto': auto, 'name': 'telefono di prova', 'files': true, 'listener': false};
  @override
  Future<void> start() async {
    calls.add('start');
    on = true;
    if (works) {
      File('${dir.path}/cert.pem').writeAsStringSync('-----BEGIN CERTIFICATE-----\nAAAA\n-----END CERTIFICATE-----\n');
    } else {
      File('${dir.path}/agent.log').writeAsStringSync('Non posso ascoltare su 0.0.0.0:8000: la porta e\' gia\' occupata\n--- riprovo\n');
    }
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
    on = false;
  }

  @override
  Future<void> setAuto(bool v) async => auto = v;
  @override
  Future<void> ask(String need) async => calls.add('ask $need');
  @override
  Future<Directory> folder() async => dir;
  @override
  List<Need> get needs => const [
        Need('files', 'File', ''), Need('listener', 'Notifiche e lettore', 'perche'), Need('notices', 'Avviso', '')
      ];
  @override
  Future<Map<String, String>> sharedByDefault() async => const {'Download': '/x/Download'};
  @override
  Future<void> takeover() async => calls.add('takeover');
  @override
  Future<void> setEarly(bool v) async => calls.add('early $v');
  @override
  get words => const (auto: 'Riparte', busy: 'Ferma Termux.', on: '');
}

void main() {
  // Con il carattere finto dei test ogni lettera e' larga quasi il doppio.
  setUpAll(() async {
    for (final (family, file) in [('Courier Prime', 'CourierPrime'), ('Atkinson', 'AtkinsonHyperlegible')]) {
      final loader = FontLoader(family);
      for (final weight in ['Regular', 'Bold']) {
        loader.addFont(Future.value(ByteData.sublistView(File('fonts/$file-$weight.ttf').readAsBytesSync())));
      }
      await loader.load();
    }
  });

  late Directory dir;
  late FakeHost host;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('homelhub');
    host = FakeHost(dir);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  LocalAgent agent() => LocalAgent(host, probe: (_) async => host.on && host.works ? <String, dynamic>{} : null,
      step: const Duration(milliseconds: 5));
  Future<LocalAgent> ready() async {
    final a = agent();
    await a.load();
    return a;
  }

  // La pagina usa file veri: si alternano tempo reale e tempo dei test.
  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 25; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 20));
    }
    await t.pumpAndSettle();
  }

  Map saved() => jsonDecode(File('${dir.path}/config.json').readAsStringSync()) as Map;

  test('prima configurazione, avvio, modifiche e riavvio', () async {
    final a = agent();
    await a.load();
    expect(a.running, Running.off);
    expect(a.name, 'telefono di prova');
    expect(saved()['tls'], 'required');
    expect(a.token.length, greaterThan(40));
    await a.start();
    expect(a.running, Running.on);
    expect(a.device.fingerprint, hasLength(64));

    final p = parsePairing(a.pairing('10.0.0.2'))!;
    expect((p.host, p.port, p.token, p.name, p.fingerprint), ('10.0.0.2', 8000, a.token, a.name, a.fingerprint));

    host.calls.clear();
    await a.addFolder('/x/Foto');
    await a.addFolder('/y/Foto');
    await a.setWritable('Foto 2', true);
    expect(saved()['shared_dirs'], {'Download': '/x/Download', 'Foto': '/x/Foto', 'Foto 2': '/y/Foto'});
    expect(saved()['writable_dirs'], ['Foto 2']);
    await a.removeFolder('Foto 2');
    expect(saved()['writable_dirs'], isEmpty);
    expect(host.calls, [for (var i = 0; i < 4; i++) ...['stop', 'start']]);

    await a.stop();
    host.calls.clear();
    await a.setModule('media', false);
    expect(saved()['modules'], ['dashboard', 'files', 'notifications']);
    expect(host.calls, isEmpty); // spento: si salva e basta
    final again = agent();
    await again.load();
    expect(again.token, a.token);
  });

  test('porta occupata', () async {
    host.works = false;
    final a = agent();
    await a.load();
    await a.start();
    expect(a.running, Running.failed);
    expect(a.problem, contains('Termux'));
  });

  test('dal vecchio agent a quello dell\'app', () async {
    final pc = FakePc(dir);
    var build = 'nuovo';
    final a = LocalAgent(pc, probe: (_) async => pc.on ? {'build': build} : null, step: const Duration(milliseconds: 5));
    await a.load();
    expect(a.old, (folder: '/home/io/homeLhub/agent', active: true, port: 8000));
    final mine = a.token;

    pc.refuse = true;
    await expectLater(a.takeover(), throwsA(isA<AgentError>()));
    expect((a.running, a.token, a.old?.active), (Running.off, mine, true)); // tutto come prima

    pc.refuse = false;
    await a.takeover();
    expect((a.running, a.token, a.old), (Running.on, 'codice-di-prima-di-prova', null));
    expect(a.name, 'il mio pc');
    expect(a.folders, {'Foto': '/x/Foto'});
    expect(a.reachable, ['100.64.0.9']);
    await a.setWritable('Foto', true);
    expect(saved()['chiave_futura'], 1); // cio' che l'app non conosce resta

    expect(a.outdated, isFalse);
    build = 'di prima'; // app aggiornata, agent ancora acceso
    await a.refresh();
    expect(a.outdated, isTrue);
  });

  test('di suo non condivide mai l\'intera home', () {
    final down = Directory('${dir.path}/Scaricati')..createSync();
    expect(DesktopHost.downloads(down, dir.path), {'Download': down.path});
    expect(DesktopHost.downloads(dir, dir.path), isEmpty);
    expect(DesktopHost.downloads(dir, '${dir.path}/'), isEmpty);
    expect(DesktopHost.downloads(Directory('${dir.path}/manca'), dir.path), isEmpty);
    expect(DesktopHost.downloads(null, null), isEmpty);
  });

  test('porta occupata dal vecchio agent', () async {
    final pc = FakePc(dir)..works = false;
    final a = LocalAgent(pc, probe: (_) async => null, step: const Duration(milliseconds: 1));
    await a.load();
    await a.start();
    expect(a.problem, contains('installato a mano'));
    await a.change({'port': 9000});
    expect(a.problem, contains('Scegline')); // quello usa la 8000: qui c'e' altro
    File('${dir.path}/agent.log').writeAsStringSync('--- 1\nNon posso ascoltare: la porta e\' gia\' occupata\n--- 2\nIn ascolto su x\n');
    a.problem = null;
    await a.refresh();
    expect(a.problem, startsWith('Non risponde')); // l'errore era di un avvio precedente
  });

  test('la configurazione, che contiene il codice, la legge solo l\'utente', () async {
    await agent().load();
    expect(File('${dir.path}/config.json').statSync().mode & 0x1ff, 0x180); // 0600
  }, testOn: 'linux');

  test('comandi al processo dell\'agent, risposte ed errori', () async {
    final python = File('${dir.path}/python')
      ..writeAsStringSync('#!/bin/sh\ncase "\$*" in *takeover) echo "dettagli" >&2; echo "Non è permesso" >&2; exit 1;; esac\n'
          'pwd > args; echo "\$*" >> args; echo \'{"on": true, "folder": "/x/y"}\'\n');
    Process.runSync('chmod', ['+x', python.path]);
    final pc = DesktopHost(python.path, dir.path);
    expect((await pc.state())['on'], isTrue);
    expect((await pc.folder()).path, '/x/y');
    await pc.setAuto(false);
    expect(File('${dir.path}/args').readAsLinesSync(), [dir.path, '-X utf8 -m homelhub_agent service auto off']);
    await expectLater(pc.takeover(), throwsA(predicate((e) => '$e' == 'Non è permesso')));
  }, testOn: 'linux');

  for (final width in [420.0, 1100.0]) {
    testWidgets('pagina di un PC a $width', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(width, 1400);
      addTearDown(t.view.reset);
      final pc = FakePc(dir);
      final a = (await t.runAsync(() async {
        final a = LocalAgent(pc, probe: (_) async => pc.on ? {'build': 'nuovo'} : null, step: const Duration(milliseconds: 5));
        await a.load();
        return a;
      }))!;
      final settings = Settings()..use(Mode.full);
      await t.pumpWidget(MaterialApp(
          theme: appTheme(settings.palette(settings.slotFor(dark: false))),
          home: ThisDevicePage(agent: a, settings: settings, store: DeviceStore(storage: MemoryStorage()))));
      await settle(t);
      expect(find.text('Qui c\'è già un agent'), findsOneWidget);
      expect(find.text('Permessi'), findsNothing); // su Linux non ce ne sono
      await t.tap(find.text('Passa a quello dell\'app'));
      await settle(t);
      expect(find.text('Qui c\'è già un agent'), findsNothing);
      expect(find.text('Condiviso con chi ha il codice. Continua anche a finestra chiusa.'), findsOneWidget);
      await t.tap(find.text('Anche prima di entrare'));
      await settle(t);
      expect(pc.early, isTrue);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
  }

  test("l'esportazione non contiene il dispositivo locale", () async {
    final file = await seal([
      Device(id: 'questo', name: 'io', host: '127.0.0.1', token: 't'),
      Device(id: '2', name: 'pc', host: 'h', token: 't')
    ], 'password-1');
    expect((await unseal(file, 'password-1')).single.name, 'pc');
  });

  for (final width in [360.0, 900.0]) {
    testWidgets('scelta del modo e pagina a $width', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(width, 2600);
      addTearDown(t.view.reset);
      final a = (await t.runAsync(ready))!;
      final settings = Settings();
      await t.pumpWidget(HomeLhubApp(store: DeviceStore(storage: MemoryStorage()), settings: settings, agent: a));
      await t.pump();
      expect(find.byType(ModePage), findsOneWidget);
      await t.tap(find.text('Solo agent'));
      await t.pump();
      await settle(t);
      expect(settings.mode, Mode.agent);
      expect(find.byType(AgentHome), findsOneWidget);
      expect(find.text('Non è condiviso.'), findsOneWidget);
      expect(find.text('Ne mancano 2'), findsOneWidget);
      await t.tap(find.byType(ToggleRow));
      await settle(t);
      expect(host.calls, containsAllInOrder(['ask notices', 'start']));
      expect(find.text('Condiviso con chi ha il codice.'), findsOneWidget);
      await t.tap(find.text('Impostazioni'));
      await settle(t);
      expect(find.text('Come lo usi qui: solo agent'), findsOneWidget);
      expect(find.text('Solo hub'), findsNothing); // le scelte solo dopo un tocco
      for (final (entry, page) in [
        ('Collegamento', ConnectPage), ('Cartelle', FoldersPage), ('Moduli', ModulesPage),
        ('Permessi', PermissionsPage), ('Registro', LogPage)
      ]) {
        await t.tap(find.text(entry));
        await settle(t);
        expect(find.byType(page), findsOneWidget);
        expect(t.takeException(), isNull);
        Navigator.of(t.element(find.byType(page))).pop();
        await settle(t);
      }
      await t.tap(find.text('Come lo usi qui: solo agent'));
      await settle(t);
      await t.tap(find.text('Solo hub'));
      await settle(t);
      expect(settings.mode, Mode.hub);
      expect(host.on, isFalse);
      expect(find.text('Collegamento'), findsNothing); // niente da gestire
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('codice nuovo: il telefono in casa resta collegato', (t) async {
    final a = (await t.runAsync(ready))!;
    await t.runAsync(a.start);
    final store = DeviceStore(storage: MemoryStorage());
    await t.pumpWidget(HomeLhubApp(store: store, settings: Settings()..use(Mode.full), agent: a));
    await settle(t);
    await t.runAsync(() => store.put(Device.fromJson({...a.device.toJson(), 'name': 'Il mio'})));
    final old = a.token;
    await t.runAsync(a.newToken);
    await settle(t);
    expect(a.token, isNot(old));
    expect((store.devices.single.token, store.devices.single.name), (a.token, 'Il mio'));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('il codice QR si disegna, anche con testo grande', (t) async {
    final a = (await t.runAsync(() async {
      final a = await ready();
      await a.start();
      return a;
    }))!;
    await t.pumpWidget(MediaQuery(
        data: const MediaQueryData(size: Size(360, 800), textScaler: TextScaler.linear(1.6)),
        child: MaterialApp(home: ConnectPage(agent: a..networks = const [(name: 'wlan0', address: '192.168.1.5'), (name: 'tun0', address: '100.64.0.13')]))));
    expect(find.bySemanticsLabel('Codice QR per collegarsi'), findsOneWidget);
    await t.tap(find.text('100.64.0.13'));
    await t.pump();
    expect(find.text(a.token), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('le etichette in basso restano vicine e centrate, quante che siano', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(400, 800);
    addTearDown(t.view.reset);
    for (final names in [['Stato', 'Notifiche'], ['Stato', 'File', 'Notifiche'], ['Stato', 'Media', 'File', 'Notifiche']]) {
      await t.pumpWidget(MaterialApp(
          theme: appTheme(Settings().palette(Settings().slotFor(dark: false))),
          home: Scaffold(bottomNavigationBar: Dock([for (final n in names) DockItem(n, () {}, selected: n == 'Stato')]))));
      final at = [for (final n in names) t.getRect(find.ancestor(of: find.text(n), matching: find.byType(InkWell)).first)];
      for (var i = 1; i < at.length; i++) {
        expect(at[i].left - at[i - 1].right, lessThan(12));
      }
      expect(at.first.left, closeTo(400 - at.last.right, 2));
    }
  });
}
