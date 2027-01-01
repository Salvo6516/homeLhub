// Le immagini del README, da una casa inventata:  flutter test tool/immagini_readme.dart
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homelhub/device_page.dart';
import 'package:homelhub/devices.dart';
import 'package:homelhub/main.dart';
import 'package:homelhub/palette.dart';
import 'package:homelhub/settings.dart';
import 'package:homelhub/ui/theme.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import '../test/app_test.dart' show MemoryStorage;
import '../test/fakes.dart';

const gb = 1 << 30;
final day = DateTime(2026, 12, 20, 18, 30).millisecondsSinceEpoch / 1000;

Map<String, Object?> disk(String at, int used, int total) =>
    {'mountpoint': at, 'usage_percent': 100 * used / total, 'used_bytes': used * gb, 'total_bytes': total * gb};

Map<String, Object?> stats(String id, int tick) {
  num wave(num base, num swing) => (base + swing * sin(tick / 2.3) + swing / 2 * sin(tick * 1.7)).clamp(1, 100).round();
  final cpu = switch (id) { 'studio' => wave(46, 14), 'portatile' => wave(23, 8), 'telefono' => wave(18, 6), _ => wave(9, 4) };
  const shape = [1.5, .5, 1.3, .2, 2.05, .7, .1, .9, 1.8, .4, 1.1, .3, .15, .8, 1.6, .6];
  return {
    'device': {'os': id, 'uptime_seconds': id == 'server' ? 86400 * 41 : 3600 * 7},
    'cpu': {
      'usage_percent': cpu,
      'temperature_c': id == 'studio' ? 61 : 44,
      'cores_physical': 8, 'cores_logical': 16, 'freq_mhz': 4350,
      'per_core_percent': [for (final x in shape) (cpu * x).clamp(1, 100).round()],
    },
    'ram': {'usage_percent': id == 'studio' ? 58 : 37, 'used_bytes': (id == 'studio' ? 18.6 : 5.9) * gb, 'total_bytes': (id == 'studio' ? 32 : 16) * gb},
    'gpus': [
      if (id == 'studio')
        {'name': 'Scheda video', 'usage_percent': 34, 'temperature_c': 55, 'vram_usage_percent': 41, 'vram_used_bytes': 4.9 * gb, 'vram_total_bytes': 12 * gb}
    ],
    'disks': id == 'studio' ? [disk('/', 212, 476), disk('/dati', 1530, 1863)] : [disk('/', 61, 238)],
    if (id == 'portatile') 'battery': {'present': true, 'percent': 21, 'plugged': false, 'secs_left': 5400},
    if (id == 'telefono') 'battery': {'present': true, 'percent': 76, 'plugged': true},
  };
}

Map<String, Object?> media(String id) => {
      'available': true, 'player': 'Lettore', 'state': id == 'server' || id == 'telefono' ? 'stopped' : 'playing',
      'kind': id == 'portatile' ? 'video' : 'music',
      'title': id == 'portatile' ? 'Il faro in inverno' : 'Strade di pioggia',
      'artist': id == 'portatile' ? 'Documentario' : 'I Lampioni',
      'album': id == 'portatile' ? null : 'Notte in centro',
      'position_s': 84.0, 'length_s': 231.0, 'volume_percent': 45, 'muted': false,
      'can': {'play_pause': true, 'next': true, 'previous': true, 'volume': true, 'mute': true},
    };

Map<String, Object?> file(String name, [int? size, double ago = 0]) =>
    {'name': name, 'is_dir': size == null, 'size': size, 'modified': day - ago * 86400};

final commands = {
  'blocks': [
    {'type': 'title', 'text': 'Alimentazione'},
    {
      'type': 'list',
      'items': [
        for (final (name, detail) in [('Spegni', 'Chiude tutto e spegne'), ('Riavvia', 'Chiude tutto e riparte'), ('Sospendi', 'Si riaccende dalla tastiera')])
          {'title': name, 'detail': detail, 'buttons': [{'type': 'button', 'label': name, 'action': 'x'}]}
      ]
    },
    {'type': 'title', 'text': 'Comandi tuoi'},
    {
      'type': 'list',
      'items': [
        {'title': 'Copia di sicurezza', 'detail': 'Riuscito, 12 secondi', 'buttons': [{'type': 'button', 'label': 'Avvia', 'action': 'x'}]},
        {'title': 'Luci della scrivania', 'detail': 'Mai avviato', 'buttons': [{'type': 'button', 'label': 'Avvia', 'action': 'x'}]},
      ]
    },
  ]
};

void main() {
  var tick = 0;
  final client = MockClient((r) async {
    final id = r.url.host;
    final body = switch (r.url.path) {
      '/info' => {
          ...infoWith(['stats', 'files', 'media', 'notifications'], more: [if (id == 'studio') mod('commands', 'Comandi')]),
          'type': id == 'telefono' ? 'android' : id == 'portatile' ? 'windows' : 'linux',
        },
      '/m/media/status' => media(id),
      '/m/notifications/list' => {
          'available': true,
          'items': [for (var i = 0; i < (id == 'telefono' && tick > 30 ? 2 : 1); i++) {'id': '$i', 'app': 'Posta', 'title': 'Pacco in arrivo', 'text': '', 'time': day * 1000}]
        },
      '/m/files/roots' => [{'id': 'Documenti', 'name': 'Documenti', 'writable': true}, {'id': 'Foto', 'name': 'Foto', 'writable': false}],
      '/m/files/list' => {
          'path': '',
          'items': [file('Casa'), file('Ricette', null, 3), file('Viaggi', null, 12), file('Bolletta dicembre.pdf', 184320, 1), file('Lista della spesa.txt', 812),
            file('Montaggio libreria.mp4', 148 << 20, 5), file('Musica per cena.m3u', 2300, 8), file('Preventivo.odt', 42100, 9), file('Progetto orto.ods', 31900, 21)],
        },
      '/m/commands/page' => commands,
      '/m/dashboard/stats' => stats(id, tick),
      _ => null,
    };
    if (body == null || (id == 'server' && tick < 12)) return http.Response('{"detail": "no"}', 404);
    return http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
  });

  setUpAll(() async {
    for (final (family, file) in [('Courier Prime', 'CourierPrime'), ('Atkinson', 'AtkinsonHyperlegible')]) {
      final loader = FontLoader(family);
      for (final weight in ['Regular', 'Bold']) {
        loader.addFont(Future.value(ByteData.sublistView(File('fonts/$file-$weight.ttf').readAsBytesSync())));
      }
      await loader.load();
    }
    // Le icone dei file vengono da Flutter.
    final icons = File('${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
    await (FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())))).load();
    Directory('../immagini').createSync();
  });

  Future<void> shoot(WidgetTester t, String name, Size size, Widget Function(DeviceStore, Settings) page,
      {String? tap, double scroll = 0}) async {
    tick = 0;
    t.view.devicePixelRatio = 2;
    t.view.physicalSize = size * 2;
    addTearDown(t.view.reset);
    final store = DeviceStore(storage: MemoryStorage(), client: client), settings = Settings();
    await store.load();
    for (final (i, n) in ['Studio', 'Portatile', 'Telefono', 'Server'].indexed) {
      await store.put(Device(id: n.toLowerCase(), name: n, host: n.toLowerCase(), token: 't', secure: true, color: i));
    }
    settings.pin('studio');
    store.start();
    final key = GlobalKey();
    await t.pumpWidget(RepaintBoundary(
        key: key,
        child: MaterialApp(
            debugShowCheckedModeBanner: false, theme: appTheme(presets.first), home: page(store, settings))));
    for (; tick < 45; tick++) {
      await t.pump(const Duration(seconds: 3));
    }
    if (tap != null) {
      await t.tap(find.text(tap).last);
      await t.pump();
    }
    if (scroll > 0) await t.drag(find.byType(SingleChildScrollView).first, Offset(0, -scroll));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(milliseconds: 600));
    await t.runAsync(() async {
      final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('../immagini/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
    expect(t.takeException(), isNull);
    store.stop();
    await t.pumpWidget(const SizedBox());
  }

  const phone = Size(390, 800);
  Widget home(DeviceStore s, Settings x) => HomePage(store: s, settings: x);
  Widget device(DeviceStore s, Settings _) => DevicePage(store: s, id: 'studio');
  testWidgets('casa', (t) => shoot(t, 'casa', const Size(1180, 740), home));
  testWidgets('telefono', (t) => shoot(t, 'telefono', phone, home));
  testWidgets('stato', (t) => shoot(t, 'stato', phone, device, scroll: 1500));
  testWidgets('file', (t) => shoot(t, 'file', phone, device, tap: 'File'));
  testWidgets('media', (t) => shoot(t, 'media', phone, device, tap: 'Media'));
}
