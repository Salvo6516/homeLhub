import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homelhub/backup.dart';
import 'package:homelhub/devices.dart';

void main() {
  test('encrypts, reads back and refuses the wrong password', () async {
    final file = await seal([Device(id: '1', name: 'pc', host: 'h', token: 'secret')], 'password-1');
    expect(file.contains('secret'), isFalse);
    expect((await unseal(file, 'password-1')).single.token, 'secret');
    await expectLater(unseal(file, 'password-2'), throwsA(isA<SecretBoxAuthenticationError>()));
  });
}
