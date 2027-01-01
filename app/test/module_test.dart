// Pagine dei moduli, disegnate dai blocchi dell'agent.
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
  {'type': 'value', 'label': 'Ospiti', 'value': '3', 'unit': 'online'},
  {'type': 'value', 'label': 'Temperatura', 'value': '71', 'unit': '°C', 'level': 'warn'},
  {'type': 'bar', 'label': 'Disco', 'value': 62, 'detail': '140 GB liberi'},
  {'type': 'title', 'text': 'Servizi'},
  {
    'type': 'list',
    'items': [
      {
        'title': 'nginx', 'detail': 'attivo · Un server web con una descrizione piuttosto lunga',
        'buttons': [
          {'type': 'button', 'label': 'Riavvia', 'action': 'restart', 'value': ['system', 'nginx'], 'confirm': 'Riavviare nginx?'},
          {'type': 'button', 'label': 'Ferma', 'action': 'stop', 'value': 1}
        ]
      },
      {'title': 'backup', 'detail': 'fallito', 'level': 'bad'},
    ]
  },
  {'type': 'ologramma', 'text': 'di un agent del futuro'},
  {'type': 'field', 'id': 'name', 'label': 'Nome', 'value': ''},
  {'type': 'button', 'label': 'Aggiungi', 'action': 'add'},
  {'type': 'switch', 'label': 'Manutenzione', 'detail': 'Ferma tutto', 'action': 'pause', 'on': false},
  {'type': 'choice', 'label': 'Profilo', 'action': 'mode', 'value': 'a', 'options': [{'value': 'a', 'label': 'Casa'}, {'value': 'b', 'label': 'Fuori'}]},
  'spazzatura',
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
    info = infoWith(['files', 'media', 'notifications'], more: [mod('services', 'Servizi', more: {'custom': true})]);
  });
  http.Client agent() => MockClient((r) async {
        if (r.method == 'POST') sent.add(jsonDecode(r.body) as Map);
        if (r.url.path == '/info' || r.url.path == '/modules') return reply(info);
        if (r.url.path.endsWith('/page')) return reply(page);
        if (r.url.path == '/m/mio/stats' || r.url.path == '/m/dashboard/stats') return reply(stats);
        if (r.url.path == '/m/mio/status') return reply({...media, 'title': 'Dal mio lettore'});
        if (r.url.path.endsWith('/do')) {
          return sent.last['action'] == 'stop' ? reply({'detail': 'Serve il permesso'}, 409) : reply({'message': 'Fatto', 'page': page});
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
    testWidgets('blocchi, azioni e campi a $width', (t) async {
      final store = DeviceStore(storage: MemoryStorage(), client: agent());
      await open(t, Scaffold(body: SingleChildScrollView(child: ModulePanel(store: store, device: device(), id: 'services'))), width);
      expect(t.takeException(), isNull);
      expect(find.text('Disco 62%'), findsOneWidget);
      expect(find.textContaining('futuro'), findsNothing);

      await t.tap(find.text('Riavvia'));
      await t.pumpAndSettle();
      expect(sent, isEmpty); // prima la conferma
      await t.tap(find.text('Annulla'));
      await t.pumpAndSettle();
      expect(sent, isEmpty);
      await t.tap(find.text('Riavvia'));
      await t.pumpAndSettle();
      await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(TextButton, 'Riavvia')));
      await t.pumpAndSettle();
      expect(sent.single, containsPair('value', ['system', 'nginx']));
      expect(find.text('Fatto'), findsOneWidget);

      // Cio' che si sta scrivendo sopravvive agli aggiornamenti, e dopo l'azione il campo si svuota.
      await t.enterText(find.byType(TextField), 'ssh');
      await t.pump(const Duration(seconds: 6));
      await t.pump();
      expect(find.text('ssh'), findsOneWidget);
      await t.tap(find.text('Aggiungi'));
      await t.pumpAndSettle();
      expect(sent.last['fields'], {'name': 'ssh'});
      expect(find.text('ssh'), findsNothing);

      await t.tap(find.text('Manutenzione'));
      await t.pumpAndSettle();
      expect((sent.last['action'], sent.last['value']), ('pause', true));
      await t.tap(find.text('Fuori'));
      await t.pumpAndSettle();
      expect((sent.last['action'], sent.last['value']), ('mode', 'b'));

      await t.pump(const Duration(seconds: 10)); // via gli avvisi di prima
      await t.tap(find.text('Ferma'));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(find.text('Serve il permesso'), findsOneWidget);
      expect(find.text('Disco 62%'), findsOneWidget); // la pagina resta
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('le pagine in piu\' vanno sotto Altro', (t) async {
    final store = DeviceStore(storage: MemoryStorage(), client: agent());
    (info['modules'] as List).add(mod('mio', 'Il mio'));
    await store.put(device());
    await open(t, DevicePage(store: store, id: '1'), 380);
    expect(find.text('Moduli'), findsOneWidget);
    expect(t.getCenter(find.text('Moduli')).dx, lessThan(t.getCenter(find.text('File')).dx));
    expect(find.text('Servizi'), findsNothing);
    await t.tap(find.text('Altro'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.text('Servizi'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(ModulePanel), findsOneWidget);
    expect(find.text('Altro'), findsNothing); // la striscia porta il nome della pagina aperta
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  void catalog({bool remote = false}) => info = infoWith(['files', 'media'], remote: remote, more: [
        mod('services', 'Servizi', more: {'custom': true}),
        mod('wake', 'Accendi un PC', more: {'installed': false, 'state': 'off', 'category': 'Rete', 'can': ['Manda un segnale']}),
        mod('rotto', 'Solo altrove', more: {'installed': false, 'state': 'unsupported', 'why': 'Serve systemd'}),
      ]);
  Future<void> tap(WidgetTester t, Finder f) async {
    await t.tap(f);
    await t.pump();
    await t.pump(const Duration(seconds: 1));
  }

  for (final width in [340.0, 1000.0]) {
    testWidgets('marketplace a $width', (t) async {
      catalog();
      final store = DeviceStore(storage: MemoryStorage(), client: agent());
      await store.put(device());
      await open(t, DevicePage(store: store, id: '1'), width);
      await tap(t, find.text('Moduli'));
      expect(find.byType(ModulesView), findsOneWidget);
      expect(find.text('Accendi un PC'), findsNothing); // non e' installato
      await tap(t, find.text('Servizi').first);
      expect(find.textContaining('si gestisce solo da lì'), findsOneWidget);
      expect(find.text('Disinstalla'), findsNothing);

      await tap(t, find.text(width < 760 ? '< installati' : 'Marketplace'));
      if (width < 760) await tap(t, find.text('Marketplace'));
      expect(find.text('Serve systemd'), findsOneWidget);
      await tap(t, find.text('Rete'));
      expect(find.text('Solo altrove'), findsNothing);
      await tap(t, find.text('Tutti'));
      await t.enterText(find.byType(TextField), 'pc accendi');
      await t.pump();
      expect(find.text('Solo altrove'), findsNothing);
      await tap(t, find.text('Accendi un PC').first);
      expect(find.text('Manda un segnale'), findsOneWidget);
      expect(find.text('Installa'), findsNothing); // il dispositivo non lo permette
      expect(find.textContaining('nas non lo permette'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('installare, spegnere e disinstallare a distanza', (t) async {
    catalog(remote: true);
    final store = DeviceStore(storage: MemoryStorage(), client: agent());
    await store.put(device());
    await open(t, Scaffold(body: ModulesView(source: RemoteModules(store, device()))), 380);
    await tap(t, find.text('Marketplace'));
    await tap(t, find.text('Accendi un PC'));
    final wake = (info['modules'] as List)[3] as Map<String, Object?>;
    wake.addAll({'installed': true, 'state': 'on', 'data': true});
    await tap(t, find.text('Installa'));
    expect(sent.single, {'id': 'wake', 'action': 'install', 'data': false});
    expect(store.devices.single.modules!.map((m) => m.id), contains('wake')); // compare subito nella barra
    await tap(t, find.text('Acceso'));
    await tap(t, find.text('Spegni'));
    expect(sent.last['action'], 'off');
    await tap(t, find.text('Disinstalla'));
    await tap(t, find.text('Annulla'));
    expect(sent, hasLength(2));
    await tap(t, find.text('Disinstalla'));
    await tap(t, find.text('Cancella anche i dati'));
    expect(sent.last, {'id': 'wake', 'action': 'uninstall', 'data': true});
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('cosa mostrare: ordine, nascosti, e cio\' che arriva dopo', (t) async {
    final storage = MemoryStorage();
    final store = DeviceStore(storage: storage, client: agent());
    await store.put(device());
    await open(t, ShownPage(store: store, id: '1'), 340);
    await tap(t, find.byTooltip('Media su'));
    await tap(t, find.text('Notifiche'));
    expect(t.takeException(), isNull);
    List<String> shown() => [for (final m in store.devices.single.pages) m.id];
    expect(shown(), ['media', 'files', 'services']);
    (info['modules'] as List).insert(0, mod('wake', 'Accendi un PC'));
    await store.learn(store.devices.single, info.cast());
    expect(shown(), ['media', 'files', 'services', 'wake']); // uno nuovo compare da solo, in fondo
    final again = DeviceStore(storage: storage, client: agent());
    await again.load();
    expect([for (final m in again.devices.single.pages) m.id], shown());
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('dal modulo di modifica si sceglie cosa vedere', (t) async {
    final store = DeviceStore(storage: MemoryStorage(), client: agent());
    await store.put(device());
    await open(t, DeviceForm(store: store, device: store.devices.single), 340);
    await tap(t, find.text('Cosa vuoi vedere'));
    expect(find.byType(ShownPage), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('un modulo proprio usa i blocchi ricchi, accanto agli altri', (t) async {
    info = infoWith(['stats'], more: [mod('mio', 'Il mio')]);
    page = {'blocks': [{'type': 'text', 'text': 'Ciao'}, {'type': 'stats'}, {'type': 'media'}, {'type': 'files'}]};
    final store = DeviceStore(storage: MemoryStorage(), client: agent());
    await store.put(device());
    await open(t, DevicePage(store: store, id: '1'), 380);
    await tap(t, find.text('Il mio'));
    await t.pump();
    expect(find.text('Ciao'), findsOneWidget);
    expect(find.text('Dal mio lettore'), findsOneWidget); // dai suoi percorsi, non da quelli di Media
    expect(find.byType(MeasureField), findsWidgets);
    expect(find.byType(MediaPanel), findsOneWidget);
    expect(find.byType(FilesPage), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('un agent di prima: si dice di aggiornarlo', (t) async {
    info = {'type': 'linux', 'features': ['stats', 'files'], 'modules': [{'id': 'files', 'name': 'File'}]};
    final store = DeviceStore(storage: MemoryStorage(), client: agent());
    await store.put(device());
    expect((store.devices.single.outdated, store.devices.single.modules), (true, null));
    expect(store.stateOf(store.devices.single).status, Status.online);
    await open(t, DevicePage(store: store, id: '1'), 380);
    expect(find.text('da aggiornare'), findsOneWidget);
    expect(find.textContaining('Aggiorna HomeLhub su nas'), findsOneWidget);
    expect(find.byType(Dock), findsNothing);
    info = infoWith(['stats']); // aggiornato: se ne accorge da sola
    await store.learn(store.devices.single, info.cast());
    await t.pump();
    expect(find.byType(Dock), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('senza moduli si arriva dritti al marketplace', (t) async {
    info = infoWith([]);
    final store = DeviceStore(storage: MemoryStorage(), client: agent());
    await store.put(device());
    await open(t, DevicePage(store: store, id: '1'), 340);
    expect(find.textContaining('Ancora nessun modulo'), findsOneWidget);
    expect(find.text('Modifica'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  test('l\'elenco salvato dalla versione di prima si legge ancora', () {
    final d = Device.fromJson({'id': '1', 'name': 'pc', 'host': 'h', 'token': 't', 'features': ['stats'], 'pages': {'x': 'X'}});
    expect((d.modules, d.api, d.outdated), (null, null, false));
    expect(d.pages, isEmpty);
  });
}
