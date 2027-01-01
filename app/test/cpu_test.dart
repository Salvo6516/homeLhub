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

  test('griglia dei core: righe piene, quando si puo\'', () {
    for (final (count, columns) in [(2, 2), (4, 4), (6, 6), (8, 8), (12, 6), (13, 10), (16, 8), (20, 10), (24, 8), (128, 16)]) {
      expect(CoreGrid.columns(count), columns, reason: '$count');
    }
  });

  testWidgets('griglia dei core dentro un IntrinsicHeight, a ogni larghezza', (tester) async {
    for (final width in [200.0, 280.0, 900.0]) {
      for (final count in [2, 4, 8, 13, 20, 128]) {
        await tester.pumpWidget(MaterialApp(
            home: SingleChildScrollView(
                child: Center(child: SizedBox(width: width, child: IntrinsicHeight(child: CoreGrid(List.filled(count, 40))))))));
        expect(tester.takeException(), isNull, reason: '$count core in $width');
        final size = tester.getSize(find.byType(AnimatedContainer).first);
        expect(size.width, moreOrLessEquals(size.height, epsilon: .01));
      }
    }
  });

  testWidgets('core: quadrati che si accendono con l\'uso, e si legge il valore', (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: Center(child: SizedBox(width: 300, child: CoreGrid([0, 50, 95, 130]))))));
    await tester.pumpAndSettle();
    final cells = find.descendant(of: find.byType(CoreGrid), matching: find.byType(AnimatedContainer));
    final colors = [
      for (final e in cells.evaluate()) ((e.widget as AnimatedContainer).decoration as BoxDecoration).color
    ];
    expect(colors.take(3).toSet().length, 3);
    expect(colors[2], colors[3]); // oltre il 90% il colore critico
    expect(tester.getSize(cells.first), const Size(48, 48));
    expect(find.text('Il più attivo: core 4, 130%'), findsOneWidget);
    await tester.tap(cells.at(1));
    await tester.pump();
    expect(find.text('Core 2, 50%'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
