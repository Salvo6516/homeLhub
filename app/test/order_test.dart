import 'package:flutter_test/flutter_test.dart';
import 'package:homelhub/devices.dart';
import 'package:homelhub/storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _Memory implements DeviceStorage {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String v) async => value = v;
}

void main() {
  test('turned off ones and order', () async {
    var calls = 0;
    final store = DeviceStore(
        storage: _Memory(),
        client: MockClient((r) async {
          calls++;
          return http.Response('{}', 500);
        }));
    await store.put(Device(id: '1', name: 'a', host: 'a', token: 't'));
    await store.put(Device(id: '2', name: 'b', host: 'b', token: 't', enabled: false));
    expect(calls, 1);
    await store.move(1, -1);
    await store.load();
    expect([for (final d in store.devices) (d.id, d.enabled)], [('2', false), ('1', true)]);
  });
}
