import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homelhub/backup.dart';
import 'package:homelhub/devices.dart';

void main() {
  test('cifra, rilegge e rifiuta la password errata', () async {
    final file = await seal([Device(id: '1', name: 'pc', host: 'h', token: 'segreto')], 'password-1');
    expect(file.contains('segreto'), isFalse);
    expect((await unseal(file, 'password-1')).single.token, 'segreto');
    await expectLater(unseal(file, 'password-2'), throwsA(isA<SecretBoxAuthenticationError>()));
  });
}
