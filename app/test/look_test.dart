import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homelhub/devices.dart';
import 'package:homelhub/list_page.dart';
import 'package:homelhub/main.dart';
import 'package:homelhub/palette.dart';
import 'package:homelhub/settings.dart';
import 'package:homelhub/storage.dart';
import 'package:homelhub/ui/icons.dart';
import 'package:homelhub/ui/face.dart';
import 'package:homelhub/ui/kit.dart';
import 'package:homelhub/vitals.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'fakes.dart';
import 'package:material_ui/material_ui.dart';

class _Memory implements DeviceStorage {
  _Memory([this.value]);
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String v) async => value = v;
}

Map<String, dynamic> _stats(num cpu, {num battery = 80, num disk = 50, bool plugged = false}) => {
      'device': {'os': 'Linux', 'uptime_seconds': 90000},
      'cpu': {'usage_percent': cpu, 'temperature_c': 50, 'per_core_percent': [10, 95]},
      'ram': {'usage_percent': 40, 'used_bytes': 1 << 32, 'total_bytes': 1 << 34},
      'gpus': [],
      'disks': [
        {'mountpoint': '/', 'usage_percent': 20},
        {'mountpoint': '/dati', 'usage_percent': disk},
      ],
      'battery': {'present': true, 'percent': battery, 'plugged': plugged},
    };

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

  test('esadecimali', () {
    expect(parseHex('#FE8019'), const Color(0xFFFE8019));
    expect(parseHex(' fe8019 '), const Color(0xFFFE8019));
    expect(parseHex('#abc'), const Color(0xFFAABBCC));
    for (final bad in ['', '#12', '#12345', '#1234567', 'ciao', '#gggggg']) {
      expect(parseHex(bad), isNull, reason: bad);
    }
    expect(hexOf(const Color(0xFF00000A)), '#00000a');
  });

  test('palette pronte: testi leggibili ovunque', () {
    expect({for (final p in presets) p.name}.length, presets.length);
    for (final p in presets) {
      expect(p.problems, isEmpty, reason: p.name);
      for (final c in [...p.devices, p.accent, p.warn, p.bad]) {
        expect(contrast(p.on(c), c), greaterThanOrEqualTo(4.5), reason: '${p.name} ${hexOf(c)}');
        // Pagina del dispositivo: testi sui fondi tinti e barrette distinguibili dal fondo.
        final q = p.around(c);
        for (final back in [q.bg, q.surf]) {
          expect(contrast(q.ink, back), greaterThanOrEqualTo(4.5), reason: '${p.name} ${hexOf(c)}');
        }
        final tones = q.tones(c, 8);
        expect(tones.length, 8);
        for (final t in tones) {
          expect(contrast(t, q.surf), greaterThanOrEqualTo(2.2), reason: '${p.name} ${hexOf(t)}');
        }
      }
      expect(AppPalette.parse(p.text), p);
    }
  });

  test('palette illeggibile: segnalata e corretta solo nei testi', () {
    final p = presets.first.withColor(3, const Color(0xFF555555)).withColor(4, const Color(0xFF444444));
    expect(p.problems.length, 4);
    final f = p.fixed();
    expect(f.problems, isEmpty);
    expect([...f.colors]..removeRange(3, 5), [...p.colors]..removeRange(3, 5));
  });

  test('palette dagli appunti non valida', () {
    for (final bad in [null, '', '{', '[]', '{"name":"x"}', '{"name":"x","colors":["#fff"]}', '{"name":1,"colors":[]}']) {
      expect(AppPalette.parse(bad), isNull, reason: '$bad');
    }
  });

  test('preferenze: rilettura, file rovinato, copie', () async {
    final dir = await Directory.systemTemp.createTemp('homelhub');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/homelhub/settings.json';
    final a = Settings(path: path)..follow(false);
    a.choose(Slot.single, 'Nord');
    final copy = a.edit(Slot.single, a.palette(Slot.single).withColor(6, const Color(0xFF123456)));
    expect(copy.name, 'Nord mia');
    a.edit(Slot.single, copy.withColor(7, const Color(0xFF654321))); // la copia si modifica, non si moltiplica
    expect(a.custom.length, 1);
    a.pin('x');
    await a.save();

    final b = Settings(path: path);
    await b.load();
    expect((b.followSystem, b.pinned, b.palette(Slot.single).accent), (false, 'x', const Color(0xFF123456)));
    expect(presets[2].accent, isNot(const Color(0xFF123456)));
    b.remove(b.custom.single);
    expect(b.palette(Slot.single).name, 'Gruvbox');
    await b.save();

    for (final broken in ['', '{', '[]', '{"palettes": 3, "single": 4}', '{"palettes": [{"name": "x"}]}']) {
      await File(path).writeAsString(broken);
      final c = Settings(path: path);
      await c.load();
      expect(c.palette(Slot.dark).name, 'Gruvbox', reason: broken);
      expect(c.palette(Slot.single).name, 'Gruvbox', reason: broken);
    }
  });

  test('colore del dispositivo: indice vecchio, fuori elenco e libero', () {
    final p = presets.first;
    expect(p.device(null), p.devices[0]);
    expect(p.device(7), p.devices[1]);
    expect(p.device(0xFF112233), const Color(0xFF112233));
    final d = Device.fromJson(jsonDecode(jsonEncode(
        Device(id: '1', name: 'a', host: 'a', token: 't', color: 0xFF112233).toJson())) as Map<String, dynamic>);
    expect(d.color, 0xFF112233);
  });

  test('misure e soglie', () {
    final v = Vitals(_stats(30, disk: 91));
    expect([for (final b in v.bars(big: true)) '${b.label} ${b.text}'], ['RAM 40%', 'Disco 91%', 'Temp. 50°']);
    expect([for (final b in v.bars(big: false)) b.label], ['RAM', 'Disco']);
    expect(v.all.first.detail, '4 di 16 GB');
    expect([for (final x in v.all) x.level],
        [Level.normal, Level.normal, Level.bad, Level.normal]);
    expect(levelOf(Kind.battery, 11), Level.bad);
    expect(levelOf(Kind.battery, 90), Level.normal);
    // Agent che non sa dire quasi nulla: nessun errore.
    final empty = Vitals({});
    expect((empty.headline.text, empty.battery, empty.bars(big: true).length), ('n/d', null, 1));
  });

  test('avvisi: una volta sola, non per un picco', () {
    final w = Watch();
    final hot = [for (var i = 0; i < 8; i++) ...w.online(Vitals(_stats(97)))];
    expect(hot, ['CPU oltre il 90%']);
    expect(w.strained, isTrue);
    w.online(Vitals(_stats(10)));
    expect(w.strained, isTrue); // un attimo di calma non basta
    for (var i = 0; i < 9; i++) {
      w.online(Vitals(_stats(10)));
    }
    expect(w.strained, isFalse);
    expect(w.online(Vitals(_stats(10, battery: 11))), ['batteria al 11%']);
    expect(w.online(Vitals(_stats(10, battery: 10))), isEmpty);
    expect(w.online(Vitals(_stats(10, disk: 93))), ['Disco /dati pieno al 93%']);
    expect(w.offline(known: true), isEmpty);
    expect(w.offline(known: true), ['non risponde più']);
    expect(w.offline(known: true), isEmpty);
    expect(w.online(Vitals(_stats(10, disk: 93))), ['è di nuovo raggiungibile']);
    expect([w.notifications(3), w.notifications(5), w.notifications(null), w.notifications(5), w.notifications(6)],
        [<String>[], ['2 notifiche nuove'], <String>[], <String>[], ['una notifica nuova']]);
    for (var i = 0; i < 100; i++) {
      w.online(Vitals(_stats(10)));
    }
    expect(w.history.length, Watch.length);
  });

  DeviceStore store(List<Device> devices, {Set<String> dead = const {}}) => DeviceStore(
      storage: _Memory(jsonEncode([for (final d in devices) d.toJson()])),
      client: MockClient((r) async => dead.contains(r.url.host)
          ? throw const SocketException('spento')
          : r.url.path == '/info'
              ? http.Response(jsonEncode(infoWith(['stats'])), 200)
          : r.url.path == '/m/dashboard/stats'
              ? http.Response(jsonEncode(_stats(34, battery: r.url.host == 'b' ? 9 : 80)), 200)
              : http.Response('{"detail": "Not Found"}', 404)));

  Device device(String id) => Device(id: id, name: 'nome-$id', host: id, token: 't', modules: modules(['stats']), color: id.codeUnitAt(0) - 97);

  for (final width in [360.0, 1280.0]) {
    testWidgets('iniziale a $width: umori, primo piano, puntina', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(width, 900);
      addTearDown(t.view.reset);
      final settings = Settings();
      await t.pumpWidget(HomeLhubApp(
          store: store([device('a'), device('b'), device('c')], dead: {'c'}), settings: settings));
      await t.pumpAndSettle();
      Mood mood(String id) => t
          .widget<Face>(find.descendant(of: find.byKey(ValueKey(id)), matching: find.byType(Face)))
          .mood;
      expect((mood('a'), mood('b'), mood('c')), (Mood.awake, Mood.weak, Mood.asleep));
      expect(find.text('2 accesi su 3'), findsOneWidget);
      double size(String id) => t.getSize(find.byKey(ValueKey(id))).height;
      expect(size('a'), greaterThan(size('b')));
      settings.pin('b');
      await t.pumpAndSettle();
      expect(size('b'), greaterThan(size('a')));

      await t.tap(find.byKey(const ValueKey('b')));
      await t.pumpAndSettle();
      expect(find.text('Batteria critica'), findsOneWidget);
      expect(find.text('Disco /dati'), findsOneWidget);
      expect(settings.last, 'b');
      await t.tap(find.text('< casa'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('la palette cambia a caldo in tutta l\'app', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(420, 2600);
    addTearDown(t.view.reset);
    final settings = Settings()..follow(false);
    await t.pumpWidget(HomeLhubApp(store: store([device('a')]), settings: settings));
    await t.pumpAndSettle();
    await t.tap(find.text('Impostazioni'));
    await t.pumpAndSettle();
    await t.tap(find.text('Aspetto'));
    await t.pumpAndSettle();
    await t.tap(find.text('Nord'));
    await t.pumpAndSettle();
    expect(settings.palette(Slot.single).name, 'Nord');

    final field = find.widgetWithText(TextField, 'Sfondo');
    await t.enterText(field, '#zz');
    await t.pumpAndSettle();
    expect(find.text('Esempio: #fe8019'), findsOneWidget);
    expect(settings.custom, isEmpty);
    await t.enterText(field, '#102030');
    await t.pumpAndSettle();
    expect(settings.palette(Slot.single).bg, const Color(0xFF102030));
    expect(t.widget<MaterialApp>(find.byType(MaterialApp)).theme!.scaffoldBackgroundColor, const Color(0xFF102030));

    await t.enterText(find.widgetWithText(TextField, 'Testo'), '#203040');
    await t.pumpAndSettle();
    expect(find.text('Si legge male'), findsOneWidget);
    await t.tap(find.text('Correggi i testi'));
    await t.pumpAndSettle();
    expect(find.text('Si legge male'), findsNothing);
    await t.tap(find.byTooltip('Annulla modifica'));
    await t.pumpAndSettle();
    expect(find.text('Si legge male'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  // Finestre di ogni misura, nome lungo, musica accesa e testo ingrandito: niente deve uscire dai bordi.
  for (final scale in [1.0, 2.0]) {
    testWidgets('nessun testo tagliato fuori, testo x$scale', (t) async {
      t.view.devicePixelRatio = 1;
      t.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearAllTestValues);
      DeviceStore fresh() => DeviceStore(
          storage: _Memory(jsonEncode([
            for (final id in ['a', 'b', 'c'])
              Device(id: id, name: 'portatile-del-soggiorno-$id', host: id, token: 't', modules: modules(['stats', 'media'])).toJson()
          ])),
          client: MockClient((r) async => r.url.host == 'c'
              ? throw const SocketException('spento')
              : http.Response(
                  jsonEncode(r.url.path == '/info'
                      ? infoWith(['stats', 'media'])
                      : r.url.path == '/m/dashboard/stats'
                      ? _stats(97, plugged: true)
                      : {'available': true, 'state': 'playing', 'title': 'Un titolo piuttosto lungo', 'artist': 'Artista', 'can': {'play_pause': true}}),
                  200)));
      for (final width in [320.0, 360.0, 480.0, 600.0, 759.0, 761.0, 820.0, 954.0, 1100.0, 1920.0]) {
        t.view.physicalSize = Size(width, 700);
        await t.pumpWidget(HomeLhubApp(key: ValueKey(width), store: fresh()));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: 'iniziale a $width');
        await t.tapAt(t.getTopLeft(find.byKey(const ValueKey('a'))) + const Offset(40, 40));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: 'dispositivo a $width');
        await t.tap(find.text('Media').last);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: 'media a $width');
        await t.pumpWidget(const SizedBox());
      }
    });
  }

  testWidgets('in casa resta solo Impostazioni, con dentro tutto il resto', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 800);
    addTearDown(t.view.reset);
    final home = store([device('a'), device('b')]);
    await t.pumpWidget(HomeLhubApp(store: home, settings: Settings()));
    await t.pumpAndSettle();
    expect(find.text('Aggiungi'), findsNothing);
    expect(find.text('Aspetto'), findsNothing);
    await t.tap(find.text('Impostazioni'));
    await t.pumpAndSettle();
    expect(t.getTopLeft(find.text('Aspetto')).dy, lessThan(t.getTopLeft(find.text('Modifica lista')).dy));
    expect(find.text('Questo dispositivo'), findsNothing); // qui l'agent non si gestisce ancora
    await t.tap(find.text('Modifica lista'));
    await t.pumpAndSettle();
    expect(find.byTooltip('Su'), findsNWidgets(2));
    await t.tap(find.byTooltip('Rinomina').first);
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'Salotto');
    await t.tap(find.text('Rinomina').last);
    await t.pumpAndSettle();
    expect(home.devices.first.name, 'Salotto');
    expect(find.text('Salotto'), findsOneWidget);
    await t.tap(find.byTooltip('Togli').first);
    await t.pumpAndSettle();
    await t.tap(find.text('Annulla'));
    await t.pumpAndSettle();
    expect(home.devices, hasLength(2));
    await t.tap(find.byTooltip('Togli').first);
    await t.pumpAndSettle();
    await t.tap(find.text('Togli'));
    await t.pumpAndSettle();
    expect(home.devices.single.name, isNot('Salotto'));
    for (final x in ['Aggiungi un dispositivo', 'Esporta o importa']) {
      await t.tap(find.text(x));
      await t.pumpAndSettle();
      expect(find.byType(ListPage), findsNothing);
      await t.pageBack();
      await t.pumpAndSettle();
    }
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());

    await t.pumpWidget(HomeLhubApp(store: store([]), settings: Settings()));
    await t.pumpAndSettle();
    expect(find.text('Aggiungi il primo dispositivo'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('i testi di Aspetto si leggono con ogni palette', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(420, 2800);
    addTearDown(t.view.reset);
    final settings = Settings();
    await t.pumpWidget(HomeLhubApp(store: store([device('a')]), settings: settings));
    await t.pumpAndSettle();
    await t.tap(find.text('Impostazioni'));
    await t.pumpAndSettle();
    await t.tap(find.text('Aspetto'));
    await t.pumpAndSettle();
    for (final p in presets) {
      settings.choose(Slot.light, p.name);
      await t.pumpAndSettle();
      for (final (label, back) in [('Tema chiaro', p.accent), ('Tema scuro', p.high), ('Segui il sistema', p.bg), ('Copia', p.bg)]) {
        final text = t.widget<RichText>(find.descendant(of: find.text(label), matching: find.byType(RichText)));
        expect(contrast(text.text.style!.color!, back), greaterThanOrEqualTo(4.5), reason: '${p.name}: $label');
      }
    }
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('in carica: fulmine accanto alla percentuale', (t) async {
    for (final plugged in [true, false]) {
      await t.pumpWidget(MaterialApp(home: BatteryMark(82, plugged: plugged, color: const Color(0xFF000000))));
      expect(find.text('82%'), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w is Px && w.name == 'bolt'), plugged ? findsOneWidget : findsNothing);
      expect(find.bySemanticsLabel(plugged ? 'Batteria 82%, collegata' : 'Batteria 82%'), findsOneWidget);
    }
  });

  testWidgets('riduci movimento: tutto fermo', (t) async {
    await t.pumpWidget(const MaterialApp(
        home: MediaQuery(
            data: MediaQueryData(disableAnimations: true),
            child: Column(children: [Face(Mood.music, size: 40), Face(Mood.strained, size: 40)]))));
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 333));
      expect(t.binding.hasScheduledFrame, isFalse);
    }
  });
}
