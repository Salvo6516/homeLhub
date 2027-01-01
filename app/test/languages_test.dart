// The main pages in both languages, narrow and wide: nothing goes past the edges, and no text is left in the other one.
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:homelhub/devices.dart';
import 'package:homelhub/l10n.dart';
import 'package:homelhub/l10n_it.dart';
import 'package:homelhub/local_agent.dart';
import 'package:homelhub/main.dart';
import 'package:homelhub/settings.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'app_test.dart' show MemoryStorage, media, notifications, stats;
import 'fakes.dart';
import 'local_agent_test.dart' show FakePc;

void main() {
  for (final lang in languages.keys) {
    for (final width in [340.0, 1000.0]) {
      testWidgets('pages in $lang at $width', (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = Size(width, 2600);
        addTearDown(t.view.reset);
        addTearDown(() => useLanguage(null));
        final dir = Directory.systemTemp.createTempSync('homelhub');
        addTearDown(() => dir.deleteSync(recursive: true));
        final asked = <String>{};
        final client = MockClient((r) async {
          asked.add(r.headers['Accept-Language']!);
          final body = switch (r.url.path) {
            '/info' => infoWith(['stats', 'files', 'media', 'notifications']),
            '/m/dashboard/stats' => stats,
            '/m/media/status' => media,
            '/m/notifications/list' => notifications,
            '/m/files/roots' => [{'id': 'D', 'name': 'D', 'writable': true}],
            '/m/files/list' => {'path': '', 'items': [{'name': 'a.txt', 'is_dir': false, 'size': 1, 'modified': 1}]},
            _ => null,
          };
          return http.Response(jsonEncode(body ?? {'detail': 'Not found'}), body == null ? 404 : 200);
        });
        Future<void> settle() async {
          for (var i = 0; i < 8; i++) {
            await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
            await t.pump(const Duration(milliseconds: 250));
          }
        }

        final settings = Settings()
          ..use(Mode.full)
          ..speak(lang);
        final store = DeviceStore(storage: MemoryStorage(), client: client);
        final pc = FakePc(dir)..on = true;
        final agent = (await t.runAsync(() async {
          await store.load();
          await store.put(Device(id: '1', name: 'nas', host: 'h', token: 't', secure: true));
          final a = LocalAgent(pc, probe: (_) async => {'build': 'new'}, step: const Duration(milliseconds: 5));
          await a.load();
          return a;
        }))!;
        await t.pumpWidget(HomeLhubApp(store: store, settings: settings, agent: agent));
        await settle();

        final other = {for (final e in italian.entries) if (e.key != e.value) lang == 'it' ? e.key : e.value}
          ..removeAll(lang == 'it' ? italian.values : italian.keys)
          ..remove('Download'); // it is also the name of the shared folder
        void check(String page) {
          expect(t.takeException(), isNull, reason: page);
          for (final w in t.widgetList<Text>(find.byType(Text))) {
            expect(other, isNot(contains(w.data)), reason: page);
          }
        }

        Future<void> open(String text, {bool back = true}) async {
          final f = find.text(tr(text), skipOffstage: false).last;
          await t.ensureVisible(f);
          await t.tap(f);
          await settle();
          check(text);
          if (!back) return;
          t.state<NavigatorState>(find.byType(Navigator).first).pop();
          await settle();
        }

        check('home');
        await open('Settings', back: false);
        for (final page in ['Look', 'Edit list', 'Licenses']) {
          await open(page);
        }
        await open('This device', back: false);
        for (final page in ['Folders', 'Connection', 'Modules', 'Log']) {
          await open(page);
        }
        t.state<NavigatorState>(find.byType(Navigator).first).popUntil((r) => r.isFirst);
        await settle();
        await t.tap(find.text('nas').first);
        await settle();
        check('device');
        for (final page in ['Modules', 'File', 'Media']) {
          await t.tap(find.text(page == 'Modules' ? tr(page) : page).last);
          await settle();
          check('device: $page');
        }
        expect(asked, {lang});
        store.stop();
        await t.pumpWidget(const SizedBox());
      });
    }
  }
}
