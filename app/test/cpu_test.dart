import 'package:flutter_test/flutter_test.dart';
import 'package:homelhub/device_page.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('dettagli CPU: mostra solo quelli leggibili', () {
    expect(cpuDetails({'cores_physical': 14, 'cores_logical': 20, 'freq_mhz': 1718, 'temperature_c': 60.0}),
        '14 core · 20 thread · 1.72 GHz · 60 °C');
    expect(cpuDetails({'cores_physical': null, 'cores_logical': 8, 'freq_mhz': null}), '8 thread');
    expect(cpuDetails({}), '');
  });

  testWidgets('colonnine dei core: altezza proporzionale, valori fuori scala', (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: Center(child: SizedBox(width: 300, child: CoreBars([0, 50, 100, 130]))))));
    final bars = find.descendant(of: find.byType(CoreBars), matching: find.byType(FractionallySizedBox));
    expect([for (final e in bars.evaluate()) (e.widget as FractionallySizedBox).heightFactor], [0, .5, 1, 1]);
    expect(tester.takeException(), isNull);
  });
}
