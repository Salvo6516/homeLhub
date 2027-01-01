import 'dart:convert';
import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homelhub/device_form.dart';
import 'package:homelhub/devices.dart';
import 'package:homelhub/main.dart';
import 'package:homelhub/panels.dart';
import 'package:homelhub/palette.dart';
import 'package:homelhub/storage.dart';
import 'package:homelhub/ui/theme.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'fakes.dart';

const stats = {
  'device': {'os': 'Linux', 'uptime_seconds': 90000},
  'cpu': {'usage_percent': null}, // come su Android quando non e' leggibile
  'ram': {'usage_percent': 42.4},
  'gpus': [],
  'disks': [],
  'battery': {'present': false},
};

const media = {
  'available': true, 'player': 'mpv', 'state': 'playing', 'title': 'Perché no', 'artist': 'Tizio',
  'album': null, 'position_s': 61.5, 'length_s': 200.0, 'volume_percent': 30, 'muted': false,
  'can': {'play_pause': true, 'next': true, 'previous': false, 'volume': true, 'mute': true},
};
const notifications = {
  'available': true,
  'items': [{'app': 'Posta', 'title': 'Ciao', 'text': 'Testo', 'time': 1797949912375}],
};

class MemoryStorage implements DeviceStorage {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String v) async => value = v;
}

void main() {
  late MemoryStorage storage;
  final pc = Device(id: '1', name: 'pc', host: '100.64.0.9', token: 'giusto');

  final commands = <String>[];
  DeviceStore newStore() => DeviceStore(
      storage: storage,
      client: MockClient((r) async {
        if (r.headers['Authorization'] != 'Bearer giusto') return http.Response('{}', 401);
        if (r.url.path == '/m/media/command') {
          commands.add('${r.method} ${r.url.query}');
          return r.url.queryParameters['action'] == 'next'
              ? http.Response('{"detail": "Il lettore ha rifiutato il comando"}', 409)
              : http.Response('{"ok": true}', 200);
        }
        return http.Response.bytes(
            utf8.encode(jsonEncode(switch (r.url.path) {
              '/m/media/status' => media,
              '/m/notifications/list' => notifications,
              '/info' => infoWith(['stats', 'files', 'media', 'notifications']),
              _ => stats,
            })),
            200);
      }));

  setUp(() => storage = MemoryStorage());

  test('salva, rilegge, modifica e toglie', () async {
    final a = newStore();
    await a.load();
    await a.put(pc);
    expect(a.stateOf(pc).status, Status.online);

    final b = newStore();
    await b.load();
    expect(b.devices.single.token, 'giusto');
    final wrong = Device(id: '1', name: 'pc', host: '100.64.0.9', token: 'no');
    await b.put(wrong);
    expect(b.devices.length, 1);
    expect(b.stateOf(wrong).status, Status.auth);
    await b.remove(wrong);
    expect(b.devices, isEmpty);
  });

  test('file su Linux: rilettura e permessi 600', () async {
    final dir = await Directory.systemTemp.createTemp('homelhub');
    addTearDown(() => dir.delete(recursive: true));
    final f = FileStorage('${dir.path}/homelhub/devices.json');
    expect(await f.read(), isNull);
    await f.write('uno');
    await f.write('due');
    expect(await f.read(), 'due');
    expect((await File(f.path).stat()).mode & 0x1ff, 0x180); // rw-------
    expect(await File('${f.path}.tmp').exists(), isFalse);
  }, skip: !Platform.isLinux);

  test('orari', () {
    final d = DateTime(2026, 12, 22, 9, 5);
    expect(when(d.millisecondsSinceEpoch, now: DateTime(2026, 12, 22, 20)), '09:05');
    expect(when(d.millisecondsSinceEpoch, now: DateTime(2026, 12, 23)), '22/12 09:05');
    expect(clock(367.7), '6:07');
  });

  test('validazione', () {
    expect(validateHost('100.64.0.11'), isNull);
    expect(validateHost('pc.rete.ts.net'), isNull);
    expect(validateHost('http://100.64.0.11'), isNotNull);
    expect(validateHost('100.64.0.11:8000'), isNotNull);
    expect(validateHost('fd7a:115c::1'), isNull);
    expect(Device(id: '1', name: '', host: 'fd7a::1', token: '', secure: true).uri('/x').toString(), 'https://[fd7a::1]:8000/x');
    expect(validatePort('70000'), isNotNull);
  });

  testWidgets('home e pagina dispositivo', (t) async {
    storage.value = jsonEncode([pc.toJson()]);
    await t.pumpWidget(HomeLhubApp(store: newStore()));
    await t.pumpAndSettle();
    expect(find.text('1 acceso su 1'), findsOneWidget);
    // CPU non leggibile: il numero grande diventa la RAM, senza barre "n/d".
    expect(find.text('42'), findsOneWidget);
    expect(find.text('% RAM'), findsOneWidget);
    expect(find.text('n/d'), findsNothing);
    expect(find.text('Perché no'), findsOneWidget);
    await t.tap(find.text('pc'));
    await t.pumpAndSettle();
    expect(find.textContaining('acceso da 1\u00a0g\u00a01\u00a0h'), findsOneWidget);
    await t.tap(find.text('Media'));
    await t.pumpAndSettle();
    expect(find.text('Perché no'), findsOneWidget);
    expect(find.text('Tizio'), findsOneWidget);
    expect(find.text('1:01'), findsOneWidget);
    await t.tap(find.byTooltip('Pausa'));
    await t.pumpAndSettle();
    expect(commands, ['POST action=toggle']);
    await t.tap(find.byTooltip('Successivo'));
    await t.pump();
    await t.pump();
    expect(find.text('Il lettore ha rifiutato il comando'), findsOneWidget);
    await t.tap(find.text('Notifiche'));
    await t.pumpAndSettle();
    expect(find.text('Ciao'), findsOneWidget);
    expect(find.text('Posta'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('eliminare le notifiche', (t) async {
    Map<String, Object> note(String title, {bool fixed = false}) =>
        {if (!fixed) 'id': 'id-$title', 'app': 'Posta', 'title': title, 'text': '', 'time': 1797949912375};
    var items = [note('Uno'), note('Due'), note('Tre'), note('Fissa', fixed: true)];
    final asked = <Object?>[];
    var fail = false;
    final store = DeviceStore(storage: storage, client: MockClient((r) async {
      if (r.url.path == '/m/notifications/dismiss') {
        final ids = (jsonDecode(r.body) as Map)['ids'] as List;
        asked.add(ids);
        if (fail) return http.Response('{"detail": "Non riuscito"}', 409);
        items = [for (final n in items) if (!ids.contains(n['id'])) n];
      }
      return http.Response(jsonEncode({'available': true, 'items': items}), 200);
    }));
    await t.pumpWidget(MaterialApp(
        theme: appTheme(presets.first),
        home: Scaffold(body: SingleChildScrollView(child: NotificationsPanel(store: store, device: pc)))));
    await t.pumpAndSettle();
    expect(find.byTooltip('Elimina'), findsNWidgets(3));

    fail = true;
    await t.tap(find.byTooltip('Elimina').first);
    await t.pumpAndSettle();
    expect(find.text('Non riuscito'), findsOneWidget);
    expect(find.text('Uno'), findsOneWidget);

    fail = false;
    await t.tap(find.byTooltip('Elimina').first);
    await t.pumpAndSettle();
    expect(find.text('Uno'), findsNothing);
    expect(store.stateOf(pc).notifications, 3);

    // Arrivata mentre si sceglie: non era tra quelle viste, e resta.
    await t.tap(find.text('Elimina tutte'));
    await t.pumpAndSettle();
    items = [note('Nuova'), ...items];
    await t.tap(find.text('Annulla'));
    await t.pumpAndSettle();
    expect(asked, hasLength(2));
    await t.tap(find.text('Elimina tutte'));
    await t.pumpAndSettle();
    await t.tap(find.text('Elimina'));
    await t.pumpAndSettle();
    expect(asked.last, ['id-Due', 'id-Tre']);
    expect(find.text('Nuova'), findsOneWidget);
    expect(find.text('Fissa'), findsOneWidget);
    expect(find.text('Elimina tutte'), findsNothing); // ne resta una sola da poter eliminare
    await t.pumpWidget(const SizedBox());
  });
}
