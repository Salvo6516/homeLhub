import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:homelhub/appimage.dart';
import 'package:homelhub/local_agent.dart';
import 'package:homelhub/settings.dart';
import 'package:homelhub/this_device_page.dart';
import 'package:homelhub/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late Directory dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('homelhub');
    Directory('${dir.path}/mounted').createSync();
    for (final (from, to) in [('linux/arch/it.homelhub.app.desktop', 'desktop'), ('icon/homelhub.svg', 'svg')]) {
      File(from).copySync('${dir.path}/mounted/it.homelhub.app.$to');
    }
  });
  tearDown(() => dir.deleteSync(recursive: true));
  AppImage at(String file) => AppImage(file, '${dir.path}/mounted', '${dir.path}/data');
  File entry() => File('${dir.path}/data/applications/it.homelhub.app.desktop');

  test('only if the program running is the one inside', () {
    const env = {'APPIMAGE': '/x/a.AppImage', 'APPDIR': '/tmp/.mount_a', 'HOME': '/h'};
    expect(AppImage.find(env, '/tmp/.mount_a/homelhub')?.data, '/h/.local/share');
    expect(AppImage.find({...env, 'XDG_DATA_HOME': '/d'}, '/tmp/.mount_a/homelhub')?.data, '/d');
    expect(AppImage.find(env, '/usr/lib/homelhub/homelhub'), isNull); // opened from another AppImage
    expect(AppImage.find(const {'HOME': '/h'}, '/usr/lib/homelhub/homelhub'), isNull);
  });

  test('entry of the menu: added, follows the file, removed', () {
    at('/x/a.AppImage').follow(); // never asked for: nothing is created
    expect(entry().existsSync(), isFalse);
    at('/x/a.AppImage').add();
    expect(entry().readAsStringSync(), contains('\nTryExec=/x/a.AppImage\nExec=env "/x/a.AppImage"\n'));
    at('/new place/b.AppImage').follow();
    expect(entry().readAsStringSync(), contains('\nTryExec=/new place/b.AppImage\nExec=env "/new place/b.AppImage"\n'));
    at('/new place/b.AppImage').remove();
    expect(Directory('${dir.path}/data').listSync(recursive: true).whereType<File>(), isEmpty);
  });

  test('an entry that is not ours is left alone', () {
    entry()
      ..createSync(recursive: true)
      ..writeAsStringSync('[Desktop Entry]\nExec=homelhub\n');
    final image = at('/x/a.AppImage')..follow();
    expect(image.inMenu, isFalse);
    expect(entry().readAsStringSync(), contains('Exec=homelhub'));
  });

  test('special characters in the path', () {
    expect(at(r'/a "b" 5% $c \d').entry('Exec=x\n'),
        'TryExec=/a "b" 5% \$c \\\\d\nExec=env "/a \\\\"b\\\\" 5%% \\\\\$c \\\\\\\\d"\nX-HomeLhub-AppImage=true\n');
  });

  test('the first Python that is recent enough', () {
    void python(String name, int code) {
      final f = File('${dir.path}/$name')..writeAsStringSync('#!/bin/sh\nexit $code\n');
      Process.runSync('chmod', ['+x', f.path]);
    }

    expect(DesktopHost.suitable(dir.path), isNull);
    python('python3', 1);
    expect(DesktopHost.suitable(dir.path), isNull);
    python('python3.11', 0);
    expect(DesktopHost.suitable(dir.path), '${dir.path}/python3.11');
    python('python3', 0);
    expect(DesktopHost.suitable(dir.path), '${dir.path}/python3');
  }, testOn: 'linux');

  testWidgets('the switch in "This device"', (t) async {
    final look = Settings();
    await t.pumpWidget(MaterialApp(
        theme: appTheme(look.palette(look.slotFor(dark: false))), home: Scaffold(body: MenuRow(at('/x/a.AppImage')))));
    await t.tap(find.text('In the applications menu'));
    await t.pump();
    expect(entry().existsSync(), isTrue);
    await t.tap(find.text('In the applications menu'));
    await t.pump();
    expect(entry().existsSync(), isFalse);
  });
}
