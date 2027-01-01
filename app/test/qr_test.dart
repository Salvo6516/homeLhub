import 'package:flutter_test/flutter_test.dart';
import 'package:homelhub/qr.dart';

void main() {
  test('pairing code', () {
    final p = parsePairing('homelhub://add?host=100.64.0.11&port=8000&token=a-b_c&name=my+pc');
    expect((p?.host, p?.port, p?.token, p?.name), ('100.64.0.11', 8000, 'a-b_c', 'my pc'));
    expect(p?.fingerprint, isNull); // agent from before encryption
    final fp = 'ab' * 32;
    expect(parsePairing('homelhub://add?host=h&port=8000&token=t&fp=${fp.toUpperCase()}')?.fingerprint, fp);
    expect(parsePairing('homelhub://add?host=h&port=8000&token=t&fp=abc'), isNull);
    expect(parsePairing('https://example.com'), isNull);
    expect(parsePairing('homelhub://add?host=x&port=0&token=t'), isNull);
    expect(parsePairing('homelhub://add?host=x&port=8000'), isNull);
  });
}
