import 'dart:convert';
import 'dart:io';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homelhub/device_form.dart';
import 'package:homelhub/devices.dart';
import 'package:homelhub/main.dart';
import 'package:homelhub/storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const stats = {
  'device': {'os': 'Linux', 'uptime_seconds': 90000},
  'cpu': {'usage_percent': null}, // come su Android quando non e' leggibile
  'ram': {'usage_percent': 42.4},
  'gpus': [],
  'disks': [],
  'battery': {'present': false},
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

  DeviceStore newStore() => DeviceStore(
      storage: storage,
      client: MockClient((r) async => r.headers['Authorization'] == 'Bearer giusto'
          ? http.Response(jsonEncode(stats), 200)
          : http.Response('{}', 401)));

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

  test('validazione', () {
    expect(validateHost('100.64.0.11'), isNull);
    expect(validateHost('pclinux.tail.ts.net'), isNull);
    expect(validateHost('http://100.64.0.11'), isNotNull);
    expect(validateHost('100.64.0.11:8000'), isNotNull);
    expect(validatePort('70000'), isNotNull);
  });

  testWidgets('home e pagina dispositivo', (t) async {
    storage.value = jsonEncode([pc.toJson()]);
    await t.pumpWidget(HomeLhubApp(store: newStore()));
    await t.pumpAndSettle();
    expect(find.text('online'), findsOneWidget);
    expect(find.text('42%'), findsOneWidget);
    expect(find.text('n/d'), findsOneWidget);
    await t.tap(find.text('pc'));
    await t.pumpAndSettle();
    expect(find.textContaining('acceso da 1 g 1 h'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}
