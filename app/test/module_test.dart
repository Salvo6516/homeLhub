// Module pages, drawn from the blocks of the agent.
import 'dart:convert';
import 'dart:io' show File;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homelhub/device_page.dart';
import 'package:homelhub/device_form.dart';
import 'package:homelhub/devices.dart';
import 'package:homelhub/files_page.dart';
import 'package:homelhub/marketplace.dart';
import 'package:homelhub/module_page.dart';
import 'package:homelhub/panels.dart';
import 'package:homelhub/settings.dart';
import 'package:homelhub/ui/kit.dart';
import 'package:homelhub/ui/theme.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'app_test.dart' show MemoryStorage, media, stats;
import 'fakes.dart';

http.Response reply(Object body, [int code = 200]) => http.Response.bytes(utf8.encode(jsonEncode(body)), code);

const blocks = [
  {'type': 'value', 'label': 'Guests', 'value': '3', 'unit': 'online'},
  {'type': 'value', 'label': 'Temperature', 'value': '71', 'unit': '°C', 'level': 'warn'},
  {'type': 'bar', 'label': 'Disk', 'value': 62, 'detail': '140 GB free'},
  {'type': 'title', 'text': 'Services'},
  {
    'type': 'list',
    'items': [
      {
        'title': 'nginx', 'detail': 'running · A web server with a rather long description',
        'buttons': [
          {'type': 'button', 'label': 'Restart', 'action': 'restart', 'value': ['system', 'nginx'], 'confirm': 'Restart nginx?'},
          {'type': 'button', 'label': 'Stop', 'action': 'stop', 'value': 1}
        ]
      },
      {'title': 'backup', 'detail': 'failed', 'level': 'bad'},
    ]
  },
  {'type': 'hologram', 'text': 'of an agent from the future'},
  {'type': 'field', 'id': 'name', 'label': 'Name', 'value': ''},
  {'type': 'button', 'label': 'Add', 'action': 'add'},
  {'type': 'switch', 'label': 'Maintenance', 'detail': 'Stop everything', 'action': 'pause', 'on': false},
  {'type': 'choice', 'label': 'Profile', 'action': 'mode', 'value': 'a', 'options': [{'value': 'a', 'label': 'Home'}, {'value': 'b', 'label': 'Away'}]},
  'garbage',
];

void main() {
  setUpAll(() async {
    for (final (family, file) in [('Courier Prime', 'CourierPrime'), ('Atkinson', 'AtkinsonHyperlegible')]) {
      final loader = FontLoader(family);
      for (final weight in ['Regular', 'Bold']) {
        loader.addFont(Future.value(ByteData.sublistView(File('fonts/$file-$weight.ttf').readAsBytesSync())));
      }
      await loader.load();
    }
  });

  final sent = <Map>[];
  var page = <String, Object?>{'blocks': blocks, 'refresh': 5};
  var info = <String, Object?>{};
  setUp(() {
    sent.clear();
    page = {'blocks': blocks, 'refresh': 5};
    info = infoWith(['files', 'media', 'notifications'], more: [mod('services', 'Services', more: {'custom': true})]);
  });
  http.Client agent() => MockClient((r) async {
        if (r.method == 'POST') sent.add(jsonDecode(r.body) as Map);
        if (r.url.path == '/info' || r.url.path == '/modules') return reply(info);
        if (r.url.path.endsWith('/page')) return reply(page);
        if (r.url.path == '/m/mine/stats' || r.url.path == '/m/dashboard/stats') return reply(stats);
        if (r.url.path == '/m/mine/status') return reply({...media, 'title': 'From my player'});
        if (r.url.path.endsWith('/do')) {
          return sent.last['action'] == 'stop' ? reply({'detail': 'Permission needed'}, 409) : reply({'message': 'Done', 'page': page});
        }
        return reply({'detail': 'Non trovato'}, 404);
      });
  Device device() => Device(id: '1', name: 'nas', host: 'h', token: 't', secure: true);

  Future<void> open(WidgetTester t, Widget child, double width) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(width, 1300);
    addTearDown(t.view.reset);
    final s = Settings();
    await t.pumpWidget(MaterialApp(theme: appTheme(s.palette(s.slotFor(dark: false))), home: child));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
  }

  for (final width in [340.0, 1000.0]) {
    testWidgets('blocks, actions and fields at $width', (t) async {
      final store = DeviceStore(storage: MemoryStorage(), client: agent());
      await open(t, Scaffold(body: SingleChildScrollView(child: ModulePanel(store: store, device: device(), id: 'services'))), width);
      expect(t.takeException(), isNull);
      expect(find.text('Disk 62%'), findsOneWidget);
      expect(find.textContaining('future'), findsNothing);

      await t.tap(find.text('Restart'));
      await t.pumpAndSettle();
      expect(sent, isEmpty); // confirm first
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(sent, isEmpty);
      await t.tap(find.text('Restart'));
      await t.pumpAndSettle();
      await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(TextButton, 'Restart')));
      await t.pumpAndSettle();
      expect(sent.single, containsPair('value', ['system', 'nginx']));
      expect(find.text('Done'), findsOneWidget);

      // What is being typed survives the refreshes, and after the action the field is emptied.
      await t.enterText(find.byType(TextField), 'ssh');
      await t.pump(const Duration(seconds: 6));
      await t.pump();
      expect(find.text('ssh'), findsOneWidget);
      await t.tap(find.text('Add'));
      await t.pumpAndSettle();
      expect(sent.last['fields'], {'name': 'ssh'});
      expect(find.text('ssh'), findsNothing);

      await t.tap(find.text('Maintenance'));
      await t.pumpAndSettle();
      expect((sent.last['action'], sent.last['value']), ('pause', true));
      await t.tap(find.text('Away'));
      await t.pumpAndSettle();
      expect((sent.last['action'], sent.last['value']), ('mode', 'b'));

      await t.pump(const Duration(seconds: 10)); // away with the earlier messages
      await t.tap(find.text('Stop'));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(find.text('Permission needed'), findsOneWidget);
      expect(find.text('Disk 62%'), findsOneWidget); // the page stays
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('the extra pages go under More', (t) async {
    final store = DeviceStore(storage: MemoryStorage(), client: agent());
    (info['modules'] as List).add(mod('mine', 'My own'));
    await store.put(device());
    await open(t, DevicePage(store: store, id: '1'), 380);
    expect(find.text('Modules'), findsOneWidget);
    expect(t.getCenter(find.text('Modules')).dx, lessThan(t.getCenter(find.text('File')).dx));
    expect(find.text('Services'), findsNothing);
    await t.tap(find.text('More'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.text('Services'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(ModulePanel), findsOneWidget);
    expect(find.text('More'), findsNothing); // the strip has the name of the open page
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  void catalog({bool remote = false}) => info = infoWith(['files', 'media'], remote: remote, more: [
        mod('services', 'Services', more: {'custom': true}),
        mod('wake', 'Wake a PC', more: {'installed': false, 'state': 'off', 'category': 'Network', 'can': ['Sends a signal']}),
        mod('broken', 'Only elsewhere', more: {'installed': false, 'state': 'unsupported', 'why': 'Needs systemd'}),
      ]);
  Future<void> tap(WidgetTester t, Finder f) async {
    await t.tap(f);
    await t.pump();
    await t.pump(const Duration(seconds: 1));
  }

  for (final width in [340.0, 1000.0]) {
    testWidgets('marketplace at $width', (t) async {
      catalog();
      final store = DeviceStore(storage: MemoryStorage(), client: agent());
      await store.put(device());
      await open(t, DevicePage(store: store, id: '1'), width);
      await tap(t, find.text('Modules'));
      expect(find.byType(ModulesView), findsOneWidget);
      expect(find.text('Wake a PC'), findsNothing); // it is not installed
      await tap(t, find.text('Services').first);
      expect(find.textContaining('it is managed only from there'), findsOneWidget);
      expect(find.text('Uninstall'), findsNothing);

      await tap(t, find.text(width < 760 ? '< installed' : 'Marketplace'));
      if (width < 760) await tap(t, find.text('Marketplace'));
      expect(find.text('Needs systemd'), findsOneWidget);
      await tap(t, find.text('Network'));
      expect(find.text('Only elsewhere'), findsNothing);
      await tap(t, find.text('All'));
      await t.enterText(find.byType(TextField), 'pc wake');
      await t.pump();
      expect(find.text('Only elsewhere'), findsNothing);
      await tap(t, find.text('Wake a PC').first);
      expect(find.text('Sends a signal'), findsOneWidget);
      expect(find.text('Install'), findsNothing); // the device does not allow it
      expect(find.textContaining('nas does not allow it'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('installing, turning off and uninstalling remotely', (t) async {
    catalog(remote: true);
    final store = DeviceStore(storage: MemoryStorage(), client: agent());
    await store.put(device());
    await open(t, Scaffold(body: ModulesView(source: RemoteModules(store, device()))), 380);
    await tap(t, find.text('Marketplace'));
    await tap(t, find.text('Wake a PC'));
    final wake = (info['modules'] as List)[3] as Map<String, Object?>;
    wake.addAll({'installed': true, 'state': 'on', 'data': true});
    await tap(t, find.text('Install'));
    expect(sent.single, {'id': 'wake', 'action': 'install', 'data': false});
    expect(store.devices.single.modules!.map((m) => m.id), contains('wake')); // it shows up in the bar right away
    await tap(t, find.text('On'));
    await tap(t, find.text('Turn off'));
    expect(sent.last['action'], 'off');
    await tap(t, find.text('Uninstall'));
    await tap(t, find.text('Cancel'));
    expect(sent, hasLength(2));
    await tap(t, find.text('Uninstall'));
    await tap(t, find.text('Delete its data too'));
    expect(sent.last, {'id': 'wake', 'action': 'uninstall', 'data': true});
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('what to show: order, hidden ones, and what comes later', (t) async {
    final storage = MemoryStorage();
    final store = DeviceStore(storage: storage, client: agent());
    await store.put(device());
    await open(t, ShownPage(store: store, id: '1'), 340);
    await tap(t, find.byTooltip('Media up'));
    await tap(t, find.text('Notifications'));
    expect(t.takeException(), isNull);
    List<String> shown() => [for (final m in store.devices.single.pages) m.id];
    expect(shown(), ['media', 'files', 'services']);
    (info['modules'] as List).insert(0, mod('wake', 'Wake a PC'));
    await store.learn(store.devices.single, info.cast());
    expect(shown(), ['media', 'files', 'services', 'wake']); // a new one shows up by itself, at the end
    final again = DeviceStore(storage: storage, client: agent());
    await again.load();
    expect([for (final m in again.devices.single.pages) m.id], shown());
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the edit form lets you choose what to see', (t) async {
    final store = DeviceStore(storage: MemoryStorage(), client: agent());
    await store.put(device());
    await open(t, DeviceForm(store: store, device: store.devices.single), 340);
    await tap(t, find.text('What you want to see'));
    expect(find.byType(ShownPage), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a module of your own uses the rich blocks, next to the others', (t) async {
    info = infoWith(['stats'], more: [mod('mine', 'My own')]);
    page = {'blocks': [{'type': 'text', 'text': 'Hello'}, {'type': 'stats'}, {'type': 'media'}, {'type': 'files'}]};
    final store = DeviceStore(storage: MemoryStorage(), client: agent());
    await store.put(device());
    await open(t, DevicePage(store: store, id: '1'), 380);
    await tap(t, find.text('My own'));
    await t.pump();
    expect(find.text('Hello'), findsOneWidget);
    expect(find.text('From my player'), findsOneWidget); // from its own paths, not those of Media
    expect(find.byType(MeasureField), findsWidgets);
    expect(find.byType(MediaPanel), findsOneWidget);
    expect(find.byType(FilesPage), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('an older agent: the app says to update it', (t) async {
    info = {'type': 'linux', 'features': ['stats', 'files'], 'modules': [{'id': 'files', 'name': 'File'}]};
    final store = DeviceStore(storage: MemoryStorage(), client: agent());
    await store.put(device());
    expect((store.devices.single.outdated, store.devices.single.modules), (true, null));
    expect(store.stateOf(store.devices.single).status, Status.online);
    await open(t, DevicePage(store: store, id: '1'), 380);
    expect(find.text('needs an update'), findsOneWidget);
    expect(find.textContaining('Update HomeLhub on nas'), findsOneWidget);
    expect(find.byType(Dock), findsNothing);
    info = infoWith(['stats']); // updated: it notices by itself
    await store.learn(store.devices.single, info.cast());
    await t.pump();
    expect(find.byType(Dock), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('without modules you go straight to the marketplace', (t) async {
    info = infoWith([]);
    final store = DeviceStore(storage: MemoryStorage(), client: agent());
    await store.put(device());
    await open(t, DevicePage(store: store, id: '1'), 340);
    expect(find.textContaining('No modules yet'), findsOneWidget);
    expect(find.text('Edit'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  test('the list saved by the earlier version can still be read', () {
    final d = Device.fromJson({'id': '1', 'name': 'pc', 'host': 'h', 'token': 't', 'features': ['stats'], 'pages': {'x': 'X'}});
    expect((d.modules, d.api, d.outdated), (null, null, false));
    expect(d.pages, isEmpty);
  });
}
