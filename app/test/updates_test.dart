import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:homelhub/updates.dart';

void main() {
  const base = 'https://github.com/Salvo6516/homeLhub/releases';
  Map<String, Object> release(String tag, {String host = base}) => {
        'tag_name': tag,
        'html_url': '$host/tag/$tag',
        'assets': [
          {'name': 'HomeLhub.apk', 'browser_download_url': '$host/download/$tag/HomeLhub.apk'}
        ],
      };

  test('segnala solo le versioni piu nuove', () {
    expect(Update.parse(release('v1.0.60'), build: 59)?.version, '1.0.60');
    expect(Update.parse(release('v1.0.100'), build: 99), isNotNull);
    expect(Update.parse(release('v1.0.60'), build: 60), isNull);
    expect(Update.parse(release('v1.0.60'), build: 61), isNull);
  });

  test('sceglie il file del sistema, altrimenti la pagina', () {
    expect('${Update.parse(release('v1.0.60'), build: 1, asset: 'HomeLhub.apk')?.url}',
        '$base/download/v1.0.60/HomeLhub.apk');
    expect('${Update.parse(release('v1.0.60'), build: 1)?.url}', '$base/tag/v1.0.60');
  });

  test('ignora risposte strane e indirizzi estranei', () {
    expect(Update.parse(release('v1.0.60', host: 'https://example.com'), build: 1), isNull);
    expect(Update.parse(release('prova'), build: 1), isNull);
    expect(Update.parse({'message': 'Not Found'}, build: 1), isNull);
    expect(Update.parse(null, build: 1), isNull);
  });

  test("la licenza mostrata dall'app e' quella della repo", () {
    expect(File('LICENSE').readAsStringSync(), File('../LICENSE').readAsStringSync());
  });
}
