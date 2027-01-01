// Transfers against a local HTTP server, navigation with fake answers.
import 'dart:io';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homelhub/devices.dart';
import 'package:homelhub/drag_out.dart';
import 'package:homelhub/files_page.dart';
import 'package:homelhub/transfers.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart' show MaterialApp;

void main() {
  test('names and sizes', () {
    expect(safeName('../../etc/passwd'), '_.._etc_passwd');
    expect(safeName(r'a\b:c?.txt'), 'a_b_c_.txt');
    expect(safeName('..'), 'file');
    expect(fileSize(500), '500 B');
    expect(fileSize(1536), '1.5 KB');
    expect(fileSize(5 * 1024 * 1024 * 1024), '5.0 GB');
  });

  test('download and upload', () async {
    HttpOverrides.global = null; // flutter_test blocks the network: here the local one is needed
    final dir = await Directory.systemTemp.createTemp('homelhub');
    final server = await HttpServer.bind('127.0.0.1', 0);
    final client = http.Client();
    addTearDown(() async {
      client.close();
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final data = List.generate(300000, (i) => i % 251);
    var received = <int>[];
    server.listen((r) async {
      if (r.uri.path == '/m/files/download') {
        if (r.uri.queryParameters['path'] == 'missing') {
          r.response.statusCode = 404;
          r.response.write('{"detail": "File not found"}');
        } else if (r.uri.queryParameters['path'] == 'stuck') {
          r.response.bufferOutput = false;
          r.response.contentLength = 100;
          r.response.add([1]);
          await r.response.flush();
          return; // stays pending: needed for cancelling
        } else {
          r.response.contentLength = data.length;
          r.response.add(data);
        }
      } else {
        expect(r.uri.queryParameters['name'], 'è uno & due.bin');
        expect(r.headers.value('authorization'), 'Bearer t');
        received = [await for (final c in r) ...c];
        expect(r.contentLength, received.length);
        r.response.write('{"name": "x", "size": 1}');
      }
      await r.response.close();
    });
    final d = Device(id: '1', name: 'pc', host: '127.0.0.1', port: server.port, token: 't');
    final t = Transfers(client, downloadDir: dir);

    await t.download(d, 'R', 'a/photo.jpg', 'photo.jpg', null);
    await t.download(d, 'R', 'a/photo.jpg', 'photo.jpg', null);
    expect(t.items.map((x) => x.error), [null, null]);
    expect(await File('${dir.path}/photo.jpg').readAsBytes(), data);
    expect(await File('${dir.path}/photo (1).jpg').exists(), isTrue);
    expect(t.items.map((x) => (x.canOpen, x.source)), [(true, 'R/a/photo.jpg'), (true, 'R/a/photo.jpg')]);
    await File('${dir.path}/photo (1).jpg').delete();
    await expectLater(t.items.first.open(), throwsA(isA<AgentException>())); // cancelled in the meantime

    await t.download(d, 'R', 'missing', 'missing', null);
    expect(t.items.first.error, 'File not found');
    expect(t.items.first.canOpen, isFalse);

    final stuck = t.download(d, 'R', 'stuck', 'stuck', null);
    while (t.items.first.done == 0) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    t.items.first.cancel();
    await stuck.timeout(const Duration(seconds: 5));
    expect(t.items.first.error, 'Cancelled');

    await t.upload(d, 'R', '', File('${dir.path}/photo.jpg'), 'è uno & due.bin', overwrite: false);
    expect(t.items.first.error, isNull);
    expect(received, data);
    expect(dir.listSync().where((f) => f.path.endsWith('.part')), isEmpty);
  });

  test('sorting: folders always first', () {
    Entry e(String n, bool dir, int size) => Entry({'name': n, 'is_dir': dir, 'size': size, 'modified': 1.0});
    final items = [e('b.txt', false, 1), e('Zeta', true, 0), e('A.txt', false, 9)];
    expect(sortEntries(items, SortBy.name, true).map((x) => x.name), ['Zeta', 'A.txt', 'b.txt']);
    expect(sortEntries(items, SortBy.size, true).map((x) => x.name), ['Zeta', 'b.txt', 'A.txt']);
    expect(sortEntries(items, SortBy.size, false).map((x) => x.name), ['Zeta', 'A.txt', 'b.txt']);
  });

  testWidgets('file manager: navigation, selection, dragging', (t) async {
    final uploads = <String>[];
    final store = DeviceStore(
        client: MockClient.streaming((r, body) async {
      final path = r.url.queryParameters['path'];
      if (r.method == 'PUT') {
        await body.drain<void>(); // before: whoever waits for the list must not find it half read
        uploads.add('$path/${r.url.queryParameters['name']}');
      }
      if (r.url.path == '/m/files/mkdir') uploads.add('mkdir $path/${r.url.queryParameters['name']}');
      final reply = switch (r.url.path) {
        '/m/files/roots' => '[{"id": "Download", "name": "Download"}]',
        '/m/files/upload' || '/m/files/mkdir' => '{"name": "x", "size": 1}',
        _ when path == 'photos' =>
          '{"path": "photos", "items": [{"name": "sea.jpg", "is_dir": false, "size": 2048, "modified": 1.0}, '
                '{"name": "sun.jpg", "is_dir": false, "size": 1024, "modified": 1.0}]}',
        _ => '{"path": "", "items": [{"name": "photos", "is_dir": true, "size": null, "modified": 1.0}]}',
      };
      return http.StreamedResponse(Stream.value(reply.codeUnits), 200);
    }));
    final d = Device(id: '1', name: 'pc', host: 'x', token: 't');
    await t.pumpWidget(MaterialApp(home: FilesPage(store: store, device: d)));
    await t.pumpAndSettle();

    // Drop on the folder: as GTK does, "exited" comes before the files.
    final dir = await t.runAsync(() => Directory.systemTemp.createTemp('homelhub'));
    final sub = Directory('${dir!.path}/trip/day 1')..createSync(recursive: true);
    File('${sub.path}/a.jpg').writeAsStringSync('a');
    Link('${sub.path}/loop').createSync('..');
    final file = File('${dir.path}/è mio.txt')..writeAsStringSync('hello');
    addTearDown(() => dir.deleteSync(recursive: true));
    Future<void> native(String method, Object? args) => t.binding.defaultBinaryMessenger.handlePlatformMessage(
        'desktop_drop', const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)), (_) {});
    final at = t.getCenter(find.text('photos'));
    await native('updated', [at.dx, at.dy]);
    await t.pump();
    expect(find.text('Drop to upload to "photos"'), findsOneWidget);
    await native('exited', null);
    await t.runAsync(() async {
      await native('performOperation_linux', ['${file.uri}\r\n${sub.parent.uri}\r\nsmb://elsewhere/x\r\n', [at.dx, at.dy]]);
      for (var i = 0; i < 100 && uploads.length < 4; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await t.pumpAndSettle();
    expect(uploads, ['photos/è mio.txt', 'mkdir photos/trip', 'mkdir photos/trip/day 1', 'photos/trip/day 1/a.jpg']);
    expect(find.textContaining('1 item skipped'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
    expect(find.text('"trip": 1 file uploaded'), findsOneWidget);

    // One click selects, two open.
    await t.tap(find.text('photos'));
    await t.pump();
    expect(find.text('1 of 1 selected'), findsOneWidget);
    await t.tap(find.text('photos'));
    await t.pumpAndSettle();
    expect(find.text('sea.jpg'), findsOneWidget);
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyA);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    expect(find.text('2 of 2 selected · 3.0 KB'), findsOneWidget);
    await t.tap(find.byTooltip('Detail view'));
    await t.pumpAndSettle();
    expect(find.text('JPG file'), findsNWidgets(2));
    await t.tap(find.byTooltip('Back'));
    await t.pumpAndSettle();
    expect(find.text('sea.jpg'), findsNothing);
    await t.tap(find.byTooltip('Forward'));
    await t.pumpAndSettle();
    expect(find.text('sea.jpg'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('dragging to other apps', (t) async {
    final cache = (await t.runAsync(() => Directory.systemTemp.createTemp('homelhub')))!;
    addTearDown(() => cache.deleteSync(recursive: true));
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), (_) async => cache.path);
    final calls = <MethodCall>[];
    String? content; // read when "local" arrives, then after the download is done
    messenger.setMockMethodCallHandler(const MethodChannel('it.homelhub/drag'), (c) async {
      calls.add(c);
      return c.method == 'start' ? true : null;
    });
    var downloads = 0;
    final store = DeviceStore(
        client: MockClient((r) async => switch (r.url.path) {
              '/m/files/roots' => http.Response('[{"id": "R"}]', 200),
              '/m/files/download' =>
                downloads++ == 0 ? http.Response('{"detail": "No"}', 403) : http.Response('data!', 200),
              _ => http.Response(
                  '{"items": [{"name": "a b.txt", "is_dir": false, "size": 5, "modified": 1.0}]}', 200),
            }));
    await t.pumpWidget(MaterialApp(
        home: FilesPage(store: store, device: Device(id: '1', name: 'pc', host: 'x', token: 't'))));
    await t.pumpAndSettle();
    final g = await t.startGesture(t.getCenter(find.text('a b.txt')), kind: PointerDeviceKind.mouse);
    await g.moveBy(const Offset(40, 0));
    await g.up();
    await t.pump();
    final file = (calls.single.arguments as List).single as Map;
    expect((file['name'], file['size'], file['mtime']), ('a b.txt', 5, 1));
    expect(downloads, 0, reason: 'it is downloaded only when someone reads');
    expect(DragOut.active, isTrue);

    Future<String> need(int gen) async {
      final n = calls.length;
      await t.runAsync(() async {
        await messenger.handlePlatformMessage('it.homelhub/drag',
            const StandardMethodCodec().encodeMethodCall(MethodCall('need', {'id': file['id'], 'gen': gen})), (_) {});
        for (var i = 0; i < 100 && calls.length == n; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
        final p = (calls.last.arguments as Map)['path'] as String?;
        if (p != null && File(p).existsSync()) content = File(p).readAsStringSync();
      });
      expect((calls.last.arguments as Map)['gen'], gen);
      return calls.last.method;
    }

    expect(await need(0), 'failed'); // the agent refuses: whoever copies gets an error
    expect(await need(1), 'local');
    expect(await need(2), 'local'); // from the cache
    expect(content, 'data!');
    expect(downloads, 2);

    // Folder with a link to itself: "self" opens, but looks empty.
    messenger.setMockMethodCallHandler(const MethodChannel('it.homelhub/drag'), (c) async {
      calls.add(c);
      return c.method == 'start' ? true : null;
    });
    final tree = DeviceStore(
        client: MockClient((r) async => http.Response(
            '{"path": "photos", "items": [{"name": "self", "is_dir": true, "size": null, "modified": 1.0}, '
                '{"name": "../x", "is_dir": false, "size": 1, "modified": 1.0}]}',
            200)));
    await DragOut.start([
      RemoteFile(tree, Device(id: '2', name: 'pc', host: 'x', token: 't'), 'R', 'photos', 'photos', 0,
          DateTime(2026), isDir: true)
    ]);
    Future<List> list(Object? id) async {
      await messenger.handlePlatformMessage('it.homelhub/drag',
          const StandardMethodCodec().encodeMethodCall(MethodCall('list', {'id': id, 'gen': 0})), (_) {});
      await t.pump();
      expect(calls.last.method, 'listing');
      return (calls.last.arguments as Map)['items'] as List;
    }

    final inside = await list(((calls.last.arguments as List).single as Map)['id']);
    expect(inside.map((x) => (x as Map)['name']), ['self']);
    expect(await list((inside.single as Map)['id']), isEmpty);
    await t.pumpWidget(const SizedBox());
  });
}
