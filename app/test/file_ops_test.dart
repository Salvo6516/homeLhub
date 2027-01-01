// Operations, search, previews and copying between devices.
import 'dart:convert';
import 'dart:io';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homelhub/devices.dart';
import 'package:homelhub/file_tools.dart';
import 'package:homelhub/files_page.dart';
import 'package:homelhub/transfers.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart' show IconButton, MaterialApp, TextFormField;

Map<String, Object?> item(String name, {bool dir = false, int size = 4, String? parent}) =>
    {'name': name, 'is_dir': dir, 'size': dir ? null : size, 'modified': 1.0, 'parent': ?parent};

void main() {
  setUp(() => FileClipboard.current.value = null);

  test('direct copy between devices and partial reading', () async {
    HttpOverrides.global = null;
    final server = await HttpServer.bind('127.0.0.1', 0);
    final client = http.Client(), store = DeviceStore(client: http.Client());
    addTearDown(() async {
      client.close();
      store.dispose();
      await server.close(force: true);
    });
    final data = List.generate(3000000, (i) => i % 251);
    final received = <String, List<int>>{};
    server.listen((r) async {
      final q = r.uri.queryParameters;
      if (r.method == 'GET') {
        expect(r.headers.value('authorization'), 'Bearer from');
        r.response.contentLength = data.length;
        r.response.add(data);
      } else {
        expect(r.headers.value('authorization'), 'Bearer to');
        final body = [await for (final c in r) ...c];
        expect(r.contentLength, body.length);
        if (q['name'] == 'no') {
          r.response.statusCode = 409;
          r.response.write('{"detail": "Exists"}');
        } else {
          received['${q['root']}/${q['path']}/${q['name']}'] = body;
          r.response.write('{}');
        }
      }
      await r.response.close().catchError((_) {}); // a partial read closes before the end
    });
    Device d(String token) => Device(id: token, name: token, host: '127.0.0.1', port: server.port, token: token);
    final t = Transfers(client);
    final ok = await t.relay(d('from'), 'R', 'x', d('to'), 'S', 'dir', 'è.bin', overwrite: false);
    expect(ok.error, isNull);
    expect(received['S/dir/è.bin'], data);
    final no = await t.relay(d('from'), 'R', 'x', d('to'), 'S', '', 'no', overwrite: false);
    expect((no.error, no.refused), ('Exists', true));

    final part = await store.readFile(d('from'), 'R', 'x', limit: 1000);
    expect((part.bytes.length, part.truncated), (1000, true));
    final whole = await store.readFile(d('from'), 'R', 'x', limit: data.length);
    expect((whole.bytes.length, whole.truncated), (data.length, false));
  });

  final calls = <String>[];
  DeviceStore fake({bool? writable = true}) => DeviceStore(
          client: MockClient((r) async {
        final q = r.url.queryParameters;
        if (r.method != 'GET') calls.add('${r.url.host} ${r.url.path} ${q.values.join('|')}');
        final Object body = switch (r.url.path) {
          '/m/files/roots' => [
              {'id': 'R', 'name': 'R', 'writable': ?writable}
            ],
          '/m/files/search' => {
              'items': [item('note.txt', parent: 'a'), item('note.txt', parent: 'b')],
              'truncated': true
            },
          '/m/files/trash' => {
              'items': [
                {'id': 'ab-12', 'name': 'via.txt', 'path': 'x/via.txt', 'is_dir': false, 'size': 4, 'deleted': 1.0}
              ]
            },
          '/m/files/download' => 'hello',
          '/m/files/list' when q['path'] == 'dir' => {
              'path': 'dir',
              'items': [item('in:1.txt'), item('dir', dir: true)]
            },
          '/m/files/list' when q['path'] == 'dir/dir' => {'path': 'dir', 'items': <Object>[]}, // goes round in circles
          '/m/files/list' => {
              'path': '',
              'items': r.url.host == 'b' ? <Object>[] : [item('dir', dir: true), item('one.txt')]
            },
          _ => <String, Object>{},
        };
        final bytes = utf8.encode(body is String ? body : jsonEncode(body));
        return http.Response.bytes(bytes, 200);
      }));
  Device dev(String host, [String type = 'linux']) =>
      Device(id: host, name: host, host: host, token: 't', type: type);
  Future<void> open(WidgetTester t, DeviceStore store, Device d) async {
    await t.pumpWidget(MaterialApp(home: FilesPage(key: ValueKey(d.id), store: store, device: d)));
    await t.pumpAndSettle();
  }

  Future<void> menu(WidgetTester t, String on, String voice) async {
    await t.tap(find.text(on).first, buttons: kSecondaryButton);
    await t.pumpAndSettle();
    await t.tap(find.text(voice).last);
    await t.pumpAndSettle();
  }

  Future<void> ctrl(WidgetTester t, LogicalKeyboardKey k) async {
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(k);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
  }

  testWidgets('rename, delete, cut and paste, trash', (t) async {
    calls.clear();
    final store = fake();
    await open(t, store, dev('a'));
    await menu(t, 'one.txt', 'Rename');
    await t.enterText(find.byType(TextFormField), 'two.txt');
    await t.tap(find.text('Rename').last);
    await t.pumpAndSettle();
    expect(calls, ['a /m/files/rename R|one.txt|two.txt']);

    await t.tap(find.text('one.txt'));
    await t.sendKeyEvent(LogicalKeyboardKey.delete);
    await t.pumpAndSettle();
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(calls.length, 1, reason: 'without confirming nothing is deleted');
    await menu(t, 'one.txt', 'Move to trash');
    await t.tap(find.text('Move to trash').last);
    await t.pumpAndSettle();
    expect(calls.last, 'a /m/files/delete R|one.txt');

    await ctrl(t, LogicalKeyboardKey.keyA);
    await ctrl(t, LogicalKeyboardKey.keyX);
    expect(find.text('Move here (2)'), findsOneWidget);
    await t.tap(find.byTooltip('Clear clipboard'));
    await menu(t, 'one.txt', 'Cut');
    await t.tap(find.text('dir'));
    await t.pump(const Duration(milliseconds: 50));
    await t.tap(find.text('dir'));
    await t.pumpAndSettle();
    await ctrl(t, LogicalKeyboardKey.keyV);
    expect(calls.last, 'a /m/files/move R|one.txt|R|dir');
    expect(FileClipboard.current.value, isNull);

    await t.tap(find.byTooltip('More'));
    await t.pumpAndSettle();
    await t.tap(find.text('Trash'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Restore'));
    await t.pumpAndSettle();
    expect(calls.last, 'a /m/files/trash/restore R|ab-12');
    final n = calls.length;
    await t.tap(find.text('Empty'));
    await t.pumpAndSettle();
    expect(calls.length, n, reason: 'emptying asks to confirm');
    await t.tap(find.text('Empty').last);
    await t.pumpAndSettle();
    expect(calls.last, 'a /m/files/trash/empty R');
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a file just downloaded opens from the panel and from the menu', (t) async {
    final opened = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('it.homelhub/files'), (c) async {
      opened.add('${c.method} ${c.arguments}');
      if (opened.length > 2) throw PlatformException(code: 'file', message: 'No app');
      return null;
    });
    final store = fake();
    await open(t, store, dev('a'));
    await t.tap(find.text('one.txt'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(find.text('Open the downloaded file'), findsNothing);
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
    store.transfers.items.add(Transfer(dev('a'), 'one.txt', 4, upload: false, source: 'R/one.txt')
      ..result = 'Saved'
      ..uri = 'content://x/1');
    await open(t, store, dev('b')); // opens the page again
    expect(find.text('Saved'), findsNothing);
    await open(t, store, dev('a'));
    await t.tap(find.text('Open'));
    await t.pumpAndSettle();
    await menu(t, 'one.txt', 'Open the downloaded file');
    expect(opened, ['open content://x/1', 'open content://x/1']);
    await t.tap(find.text('Open'));
    await t.pumpAndSettle();
    expect(find.text('No app'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('search and preview', (t) async {
    calls.clear();
    await open(t, fake(), dev('a'));
    await ctrl(t, LogicalKeyboardKey.keyF);
    await t.enterText(find.byType(TextFormField), 'note');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(find.text('2 results, partial list'), findsOneWidget);
    final b = find.text('note.txt   b', findRichText: true);
    await t.tap(b);
    await t.pump(const Duration(milliseconds: 50));
    expect(find.text('1 of 2 selected · 4 B'), findsOneWidget, reason: 'same name, another folder');
    await t.tap(b);
    await t.pump();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pumpAndSettle();
    expect(find.text('hello'), findsOneWidget);
    await t.tap(find.byTooltip('Close'));
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.delete);
    await t.pumpAndSettle();
    await t.tap(find.text('Move to trash'));
    await t.pumpAndSettle();
    expect(calls, ['a /m/files/delete R|b/note.txt']);
    await t.tap(find.byTooltip('Parent folder'));
    await t.pumpAndSettle();
    expect(find.text('one.txt'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('read-only and old agent', (t) async {
    IconButton button(String tip) => t.widget(find.ancestor(of: find.byTooltip(tip), matching: find.byType(IconButton)).first);
    calls.clear();
    await open(t, fake(writable: false), dev('a'));
    await t.tap(find.text('one.txt'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(find.text('Copy'), findsOneWidget);
    expect(find.text('Move to trash'), findsNothing);
    await t.tapAt(Offset.zero);
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.delete);
    await t.pumpAndSettle();
    expect(find.textContaining('read-only'), findsOneWidget);
    expect(find.byTooltip('Read-only'), findsOneWidget);
    expect(button('Search').onPressed, isNotNull);

    await open(t, fake(writable: null), dev('old'));
    expect(button('Search').onPressed, isNull);
    expect(calls, isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('paste a folder from another device', (t) async {
    calls.clear();
    final store = fake();
    await open(t, store, dev('a'));
    await t.tap(find.text('dir'));
    await ctrl(t, LogicalKeyboardKey.keyC);
    await open(t, store, dev('b', 'windows'));
    await t.tap(find.text('Paste here (1)'));
    await t.pumpAndSettle();
    expect(calls, ['b /m/files/mkdir R||dir', 'b /m/files/upload R|dir|in_1.txt|false']);
    expect(find.text('1 file copied from a'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('selection with the mouse rectangle', (t) async {
    final drags = <Object?>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('it.homelhub/drag'), (c) async {
      drags.add(c.arguments);
      return false;
    });
    final store = DeviceStore(
        client: MockClient((r) async => http.Response(
            jsonEncode(r.url.path == '/m/files/roots'
                ? [{'id': 'R', 'writable': true}]
                : {'path': '', 'items': [for (var i = 10; i < 90; i++) item('f$i', size: 1)]}),
            200)));
    await open(t, store, dev('a'));
    String status() => t.widget<Text>(find.textContaining('elected').last).data!;
    Future<TestGesture> press(Offset at) => t.startGesture(at, kind: PointerDeviceKind.mouse);

    // The computed boxes must match what is on screen.
    void same(Rect Function(int, double) cell, Type list) {
      final box = t.getRect(find.byType(list).last);
      for (final i in [0, 1, 7]) {
        final c = cell(i, box.width).shift(box.topLeft), text = t.getCenter(find.text('f${10 + i}', findRichText: true));
        expect(c.contains(text), isTrue, reason: '$list $i');
      }
    }

    same(gridCell, GridView);
    final area = t.getRect(find.byType(GridView));
    Rect cell(int i) => gridCell(i, area.width).shift(area.topLeft);
    var g = await press(cell(0).topLeft - const Offset(6, 6));
    await g.moveTo(cell(1).center);
    await t.pump();
    expect(find.byKey(const ValueKey('selection')), findsOneWidget);
    expect(status(), startsWith('2 of 80'));
    await g.up();
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('selection')), findsNothing);
    expect(status(), startsWith('2 of 80'), reason: 'the release is not a click');

    // Ctrl adds; from the empty side of a tile the file is not dragged.
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    g = await press(cell(2).topLeft + const Offset(3, 3));
    await g.moveBy(const Offset(12, 0));
    await g.up();
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
    expect(status(), startsWith('3 of 80'));
    expect(drags, isEmpty);

    // Beyond the edge the list scrolls and the selection goes on.
    g = await press(cell(0).topLeft - const Offset(6, 6));
    await g.moveTo(area.bottomRight + const Offset(-20, 60));
    for (var i = 0; i < 200; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(status(), startsWith('80 of 80'));
    await g.up();
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();

    await t.tap(find.byTooltip('Detail view'));
    await t.pumpAndSettle();
    await t.drag(find.byType(ListView).last, const Offset(0, 9000)); // back to the top
    await t.pumpAndSettle();
    same(rowCell, ListView);
    final rows = t.getRect(find.byType(ListView).last);
    g = await press(rowCell(1, rows.width).shift(rows.topLeft).center);
    await g.moveBy(const Offset(10, 64));
    await g.up();
    await t.pumpAndSettle();
    expect(status(), startsWith('3 of 80'));
    expect(drags, isEmpty);

    // From the name the file is still dragged.
    g = await press(t.getCenter(find.text('f10', findRichText: true)));
    await g.moveBy(const Offset(40, 0));
    await g.up();
    await t.pumpAndSettle();
    expect((drags.single as List).length, 1);
    await t.tap(find.byTooltip('Icon view'));
    await t.pumpWidget(const SizedBox());
  });
}
