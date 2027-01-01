import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homelhub/backup.dart';
import 'package:homelhub/devices.dart';
import 'package:homelhub/local_agent.dart';
import 'package:homelhub/main.dart';
import 'package:homelhub/marketplace.dart';
import 'package:homelhub/qr.dart';
import 'package:homelhub/settings.dart';
import 'package:homelhub/this_device_page.dart';
import 'package:homelhub/ui/kit.dart';
import 'package:homelhub/ui/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'app_test.dart' show MemoryStorage;
import 'fakes.dart';

/// A PC with the agent still installed by hand.
class FakePc extends FakeHost {
  FakePc(super.dir);
  bool early = false;
  @override
  Future<Map<String, dynamic>> state() async => {
        'on': on, 'auto': auto, 'name': 'pc', 'linger': early, 'build': 'new',
      };
  @override
  Future<void> setEarly(bool v) async => early = v;
  @override
  List<Need> get needs => const [];
  @override
  get words => const (auto: 'Restarts', busy: 'Choose another one.', on: ' It goes on with the window closed too.');
}

class FakeHost implements AgentHost {
  FakeHost(this.dir);
  final Directory dir;
  final calls = <String>[];
  bool on = false, auto = true, works = true;
  List<Map<String, Object?>> catalog = [
    mod('dashboard', 'Status', what: 'stats', more: {'installed': false, 'state': 'off', 'page': false}),
    mod('files', 'File', what: 'files'),
    mod('mine', 'Mine', more: {'custom': true, 'state': 'off', 'page': false}),
    mod('services', 'Services', more: {'installed': false, 'state': 'unsupported', 'why': 'Needs systemd', 'page': false}),
  ];
  static const profiles = {
    'phone': {'name': 'Phone', 'modules': ['dashboard']},
    'pc': {'name': 'PC', 'modules': ['dashboard', 'files', 'services']},
  };
  @override
  Future<Map<String, dynamic>> state() async =>
      {'on': on, 'auto': auto, 'name': 'test phone', 'files': true, 'listener': false};
  @override
  Future<void> start() async {
    calls.add('start');
    on = true;
    if (works) {
      File('${dir.path}/cert.pem').writeAsStringSync('-----BEGIN CERTIFICATE-----\nAAAA\n-----END CERTIFICATE-----\n');
    } else {
      File('${dir.path}/agent.log').writeAsStringSync('Cannot listen on 0.0.0.0:8000: the port is already in use\n--- trying again\n');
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
        Need('files', 'File', ''), Need('listener', 'Notifications and player', 'why'), Need('notices', 'Warning', '')
      ];
  @override
  Future<Map<String, String>> sharedByDefault() async => const {'Download': '/x/Download'};
  @override
  Future<void> setEarly(bool v) async => calls.add('early $v');
  @override
  Future<String> manage(List<String> args) async {
    if (args.first == 'check-folder') return args[1] == '/home/me' ? throw const AgentError('The keys are in here') : '';
    if (args.first == 'settings') {
      calls.add(args.join(' '));
      return jsonEncode({
        'message': args[1] == '--json=null' ? null : 'Backup added',
        'page': {'blocks': [{'type': 'field', 'id': 'name', 'label': 'Name'}, {'type': 'button', 'label': 'Add', 'action': 'add'}]}
      });
    }
    if (args.first == 'modules') return jsonEncode({'modules': catalog, 'profiles': profiles, 'profile': 'pc'});
    calls.add(args.join(' '));
    if (args.first == 'setup') {
      final f = File('${dir.path}/config.json'), c = jsonDecode(f.readAsStringSync()) as Map;
      f.writeAsStringSync(jsonEncode({...c, 'modules': args.sublist(3)}));
    }
    return '';
  }
  @override
  get words => const (auto: 'Restarts', busy: 'Choose another one.', on: '');
}

void main() {
  // With the fake font of the tests every letter is almost twice as wide.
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

  // The page uses real files: real time and test time alternate.
  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 25; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 20));
    }
    await t.pumpAndSettle();
  }

  Map saved() => jsonDecode(File('${dir.path}/config.json').readAsStringSync()) as Map;

  test('first configuration, start, changes and restart', () async {
    final a = agent();
    await a.load();
    expect(a.running, Running.off);
    expect(a.name, 'test phone');
    expect(saved()['tls'], 'required');
    expect(a.token.length, greaterThan(40));
    await a.start();
    expect(a.running, Running.on);
    expect(a.device.fingerprint, hasLength(64));

    final p = parsePairing(a.pairing('10.0.0.2'))!;
    expect((p.host, p.port, p.token, p.name, p.fingerprint), ('10.0.0.2', 8000, a.token, a.name, a.fingerprint));

    host.calls.clear();
    await a.addFolder('/x/Photos');
    await a.addFolder('/y/Photos');
    await a.setWritable('Photos 2', true);
    expect(saved()['shared_dirs'], {'Download': '/x/Download', 'Photos': '/x/Photos', 'Photos 2': '/y/Photos'});
    expect(saved()['writable_dirs'], ['Photos 2']);
    await expectLater(a.addFolder('/home/me'), throwsA(isA<AgentError>()));
    expect(saved()['shared_dirs'], hasLength(3));
    await a.removeFolder('Photos 2');
    expect(saved()['writable_dirs'], isEmpty);
    expect(host.calls, [for (var i = 0; i < 4; i++) ...['stop', 'start']]);

    await a.stop();
    host.calls.clear();
    expect(a.fresh, isTrue);
    await a.manage(['setup', '--', 'pc', 'files']);
    expect(a.fresh, isFalse);
    expect(saved()['modules'], ['files']);
    expect(host.calls, ['setup -- pc files']); // off: just save
    final again = agent();
    await again.load();
    expect(again.token, a.token);
  });

  test('port taken', () async {
    host.works = false;
    final a = agent();
    await a.load();
    await a.start();
    expect(a.running, Running.failed);
    expect(a.problem, contains('Choose another'));
  });

  test('unknown keys and updated app', () async {
    final pc = FakePc(dir);
    var build = 'new';
    final a = LocalAgent(pc, probe: (_) async => pc.on ? {'build': build} : null, step: const Duration(milliseconds: 5));
    File('${dir.path}/config.json').writeAsStringSync(jsonEncode({
      'token': 'code-already-in-use', 'name': 'my pc', 'listen': ['100.64.0.9', '127.0.0.1'], 'port': 8000,
      'shared_dirs': {'Photos': '/x/Photos'}, 'future_key': 1,
    }));
    await a.load();
    await a.start();
    expect((a.running, a.token, a.name), (Running.on, 'code-already-in-use', 'my pc'));
    expect(a.reachable, ['100.64.0.9']);
    await a.setWritable('Photos', true);
    expect(saved()['future_key'], 1); // what the app does not know stays

    expect(a.outdated, isFalse);
    build = 'earlier one'; // app updated, agent still running
    await a.refresh();
    expect(a.outdated, isTrue);
  });

  test('modules: nothing gets lost on the way', () async {
    final pc = FakePc(dir);
    final a = LocalAgent(pc, probe: (_) async => pc.on ? {'modules': [{'id': 'files', 'state': 'error', 'error': 'x is missing'}]} : null,
        step: const Duration(milliseconds: 5));
    await a.load();
    // Meanwhile another device changed the modules: the change from here does not touch them.
    File('${dir.path}/config.json').writeAsStringSync(jsonEncode({...saved(), 'modules': ['mine']}));
    await a.change({'port': 9001});
    expect(saved()['modules'], ['mine']);
    final here = LocalModules(a);
    expect({for (final m in (await here.list()).modules) m.id: m.state}['files'], 'on');
    await here.act('services', 'install');
    await here.act('files', 'off');
    await here.act('mine', 'uninstall', data: true);
    expect(pc.calls, ['install -- services', 'disable -- files', 'remove --data -- mine']);
    expect(pc.on, isFalse); // it was off: it stays off
    await a.start();
    final files = (await here.list()).modules.firstWhere((m) => m.id == 'files');
    expect((files.state, files.error, files.on), ('error', 'x is missing', true)); // how the start went is known by the running agent
    pc.calls.clear();
    await here.act('mine', 'on');
    expect(pc.calls, ['enable -- mine', 'stop', 'start']);
  });

  testWidgets('settings of a module: only from here, without a restart', (t) async {
    final pc = FakePc(dir);
    pc.catalog = [mod('commands', 'Commands', more: {'settings': true}), mod('files', 'File', what: 'files')];
    final a = (await t.runAsync(() async {
      final a = LocalAgent(pc, probe: (_) async => null);
      await a.load();
      return a;
    }))!;
    final look = Settings();
    await t.pumpWidget(MaterialApp(theme: appTheme(look.palette(look.slotFor(dark: false))), home: ModulesPage(agent: a)));
    await settle(t);
    await t.tap(find.text('Commands').first);
    await settle(t);
    await t.ensureVisible(find.text('Set up'));
    await t.tap(find.text('Set up'));
    await settle(t);
    await t.enterText(find.byType(TextField), 'Backup');
    await t.tap(find.text('Add'));
    await settle(t);
    expect(find.text('Backup added'), findsOneWidget);
    expect(pc.calls, ['settings --json=null -- commands', 'settings --json={"action":"add","value":null,"fields":{"name":"Backup"}} -- commands']);
    await t.pumpWidget(const SizedBox());
  });

  test('by itself it never shares the whole home', () {
    final down = Directory('${dir.path}/Downloads')..createSync();
    expect(DesktopHost.downloads(down, dir.path), {'Download': down.path});
    expect(DesktopHost.downloads(dir, dir.path), isEmpty);
    expect(DesktopHost.downloads(dir, '${dir.path}/'), isEmpty);
    expect(DesktopHost.downloads(Directory('${dir.path}/missing'), dir.path), isEmpty);
    expect(DesktopHost.downloads(null, null), isEmpty);
  });

  test('why it does not start', () async {
    final pc = FakePc(dir)..works = false;
    final a = LocalAgent(pc, probe: (_) async => null, step: const Duration(milliseconds: 1));
    await a.load();
    await a.start();
    expect(a.problem, contains('Choose another'));
    File('${dir.path}/agent.log').writeAsStringSync('--- 1\nCannot listen: the port is already in use\n--- 2\nListening on x\n');
    a.problem = null;
    await a.refresh();
    expect(a.problem, startsWith('It does not answer')); // the error was from an earlier start
  });

  test('the configuration, which contains the code, is readable only by the user', () async {
    await agent().load();
    expect(File('${dir.path}/config.json').statSync().mode & 0x1ff, 0x180); // 0600
  }, testOn: 'linux');

  test('commands to the agent process, answers and errors', () async {
    final python = File('${dir.path}/python')
      ..writeAsStringSync('#!/bin/sh\ncase "\$*" in *firewall) echo "details" >&2; echo "Not allowed: è" >&2; exit 1;; esac\n'
          'pwd > args; echo "\$*" >> args; echo \'{"on": true, "folder": "/x/y"}\'\n');
    Process.runSync('chmod', ['+x', python.path]);
    final pc = DesktopHost(python.path, dir.path);
    expect((await pc.state())['on'], isTrue);
    expect((await pc.folder()).path, '/x/y');
    await pc.setAuto(false);
    expect(File('${dir.path}/args').readAsLinesSync(), [dir.path, '-X utf8 -m homelhub_agent --lang en service auto off']);
    await pc.manage(['add', '--', '/x/my module']);
    expect(File('${dir.path}/args').readAsLinesSync().last, '-X utf8 -m homelhub_agent --lang en add -- /x/my module');
    await expectLater(pc.ask('firewall'), throwsA(predicate((e) => '$e' == 'Not allowed: è')));
  }, testOn: 'linux');

  for (final width in [420.0, 1100.0]) {
    testWidgets('page of a PC at $width', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(width, 1400);
      addTearDown(t.view.reset);
      final pc = FakePc(dir);
      final a = (await t.runAsync(() async {
        final a = LocalAgent(pc, probe: (_) async => pc.on ? {'build': 'new'} : null, step: const Duration(milliseconds: 5));
        await a.load();
        return a;
      }))!;
      final settings = Settings()..use(Mode.full);
      await t.pumpWidget(MaterialApp(
          theme: appTheme(settings.palette(settings.slotFor(dark: false))),
          home: ThisDevicePage(agent: a, settings: settings, store: DeviceStore(storage: MemoryStorage()))));
      await settle(t);
      expect(find.text('Permissions'), findsNothing); // there are none on Linux
      await t.tap(find.text('Share'));
      await settle(t);
      expect(find.byType(ProfilePage), findsOneWidget); // the first time you choose what
      expect(find.text('Services'), findsNothing); // it would not work here
      expect(t.takeException(), isNull);
      await t.tap(find.text('Phone'));
      await t.pump();
      await t.tap(find.text('File'));
      await t.pump();
      await t.tap(find.text('Install and share'));
      await settle(t);
      expect(pc.calls, ['setup -- phone dashboard files', 'start']);
      expect(find.text('Shared with whoever has the code. It goes on with the window closed too.'), findsOneWidget);
      await t.tap(find.text('Even before login'));
      await settle(t);
      expect(pc.early, isTrue);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
  }

  test('the export does not contain the local device', () async {
    final file = await seal([
      Device(id: 'questo', name: 'self', host: '127.0.0.1', token: 't'),
      Device(id: '2', name: 'pc', host: 'h', token: 't')
    ], 'password-1');
    expect((await unseal(file, 'password-1')).single.name, 'pc');
  });

  for (final width in [360.0, 900.0]) {
    testWidgets('choice of the mode and page at $width', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(width, 2600);
      addTearDown(t.view.reset);
      final a = (await t.runAsync(ready))!;
      final settings = Settings();
      await t.pumpWidget(HomeLhubApp(store: DeviceStore(storage: MemoryStorage()), settings: settings, agent: a));
      await t.pump();
      expect(find.byType(ModePage), findsOneWidget);
      await t.tap(find.text('Agent only'));
      await t.pump();
      await settle(t);
      expect(settings.mode, Mode.agent);
      expect(find.byType(AgentHome), findsOneWidget);
      expect(find.text('It is not shared.'), findsOneWidget);
      expect(find.text('2 are missing'), findsOneWidget);
      await t.tap(find.byType(ToggleRow));
      await settle(t);
      await t.tap(find.text('Install and share'));
      await settle(t);
      expect(host.calls, containsAllInOrder(['ask notices', 'start']));
      expect(find.text('Shared with whoever has the code.'), findsOneWidget);
      await t.tap(find.text('Settings'));
      await settle(t);
      expect(find.text('How you use it here: agent only'), findsOneWidget);
      expect(find.text('Hub only'), findsNothing); // the choices only after a tap
      for (final (entry, page) in [
        ('Connection', ConnectPage), ('Folders', FoldersPage), ('Modules', ModulesPage),
        ('Permissions', PermissionsPage), ('Log', LogPage)
      ]) {
        await t.tap(find.text(entry));
        await settle(t);
        expect(find.byType(page), findsOneWidget);
        expect(t.takeException(), isNull);
        Navigator.of(t.element(find.byType(page))).pop();
        await settle(t);
      }
      await t.tap(find.text('How you use it here: agent only'));
      await settle(t);
      await t.tap(find.text('Hub only'));
      await settle(t);
      expect(settings.mode, Mode.hub);
      expect(host.on, isFalse);
      expect(find.text('Connection'), findsNothing); // nothing to manage
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('new code: the phone at home stays connected', (t) async {
    final a = (await t.runAsync(ready))!;
    await t.runAsync(a.start);
    final store = DeviceStore(storage: MemoryStorage());
    await t.pumpWidget(HomeLhubApp(store: store, settings: Settings()..use(Mode.full), agent: a));
    await settle(t);
    await t.runAsync(() => store.put(Device.fromJson({...a.device.toJson(), 'name': 'My own'})));
    final old = a.token;
    await t.runAsync(a.newToken);
    await settle(t);
    expect(a.token, isNot(old));
    expect((store.devices.single.token, store.devices.single.name), (a.token, 'My own'));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the QR code is drawn, with large text too', (t) async {
    final a = (await t.runAsync(() async {
      final a = await ready();
      await a.start();
      return a;
    }))!;
    await t.pumpWidget(MediaQuery(
        data: const MediaQueryData(size: Size(360, 800), textScaler: TextScaler.linear(1.6)),
        child: MaterialApp(home: ConnectPage(agent: a..networks = const [(name: 'wlan0', address: '192.168.1.5'), (name: 'tun0', address: '100.64.0.13')]))));
    expect(find.bySemanticsLabel('QR code to connect'), findsOneWidget);
    await t.tap(find.text('100.64.0.13'));
    await t.pump();
    expect(find.text(a.token), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('the labels at the bottom stay close and centered, however many', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(400, 800);
    addTearDown(t.view.reset);
    for (final names in [['Status', 'Notifications'], ['Status', 'File', 'Notifications'], ['Status', 'Media', 'File', 'Notifications']]) {
      await t.pumpWidget(MaterialApp(
          theme: appTheme(Settings().palette(Settings().slotFor(dark: false))),
          home: Scaffold(bottomNavigationBar: Dock([for (final n in names) DockItem(n, () {}, selected: n == 'Status')]))));
      final at = [for (final n in names) t.getRect(find.ancestor(of: find.text(n), matching: find.byType(InkWell)).first)];
      for (var i = 1; i < at.length; i++) {
        expect(at[i].left - at[i - 1].right, lessThan(12));
      }
      expect(at.first.left, closeTo(400 - at.last.right, 2));
    }
  });
}
