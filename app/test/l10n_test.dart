// The Italian translations: none missing, none left over, and the same {values} on both sides.
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:homelhub/l10n.dart';
import 'package:homelhub/l10n_it.dart';
import 'package:homelhub/local_agent.dart';
import 'package:homelhub/palette.dart';
import 'package:homelhub/settings.dart';
import 'package:homelhub/ui/face.dart';

final _literal = RegExp(r"'((?:\\.|[^'\\\n])*)'" r'|"((?:\\.|[^"\\\n])*)"');
String _plain(String s) => s.replaceAll(r'\n', '\n').replaceAllMapped(RegExp(r'\\(.)'), (m) => m[1]!);

/// The literals at the start of [code], adjacent ones joined as Dart does.
(String, int)? _text(String code, int at) {
  var out = '', end = at, any = false;
  for (;;) {
    final gap = RegExp(r'\s*').matchAsPrefix(code, end)!.end;
    final m = _literal.matchAsPrefix(code, gap);
    if (m == null) return any ? (out, end) : null;
    out += _plain(m[1] ?? m[2]!);
    end = m.end;
    any = true;
  }
}

void main() {
  tearDown(() => useLanguage(null));
  final native = [
    for (final dir in ['android/app/src/main/kotlin', 'linux/runner', 'windows/runner'])
      for (final f in Directory(dir).listSync(recursive: true).whereType<File>())
        if (RegExp(r'\.(kt|cc|cpp)$').hasMatch(f.path)) f.readAsStringSync()
  ];
  final files = [
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>())
      if (f.path.endsWith('.dart') && !f.path.contains('l10n')) f.readAsStringSync()
  ];

  test('every text has its translation', () {
    final missing = <String>{};
    for (final code in files) {
      for (final m in RegExp(r'(?<![\w.])tr\(').allMatches(code)) {
        // tr('text'), or tr(condition ? 'one' : 'other')
        final end = code.indexOf(RegExp(r'[,)]\s*(\{|[,);\]}]|$)'), m.end);
        var texts = [?_text(code, m.end)?.$1];
        if (texts.isEmpty) {
          texts = [for (final x in RegExp(r"[?:] '").allMatches(code.substring(m.end, end))) ?_text(code, m.end + x.start + 2)?.$1];
        }
        missing.addAll(texts.where((t) => !italian.containsKey(t)));
      }
    }
    missing.addAll([
      ...AppPalette.roles,
      for (final m in Mood.values) m.label,
    ].where((t) => !italian.containsKey(t)));
    expect(missing, isEmpty);
    useLanguage('it');
    for (final m in Mode.values) {
      expect(italian.values, containsAll([m.title, m.detail]));
    }
    for (final n in [...const AndroidHost().needs, ...DesktopHost('', '').needs]) {
      expect(italian.values, containsAll([n.why]));
    }
  });

  test('no translation is left over, and the values match', () {
    final used = <String>{};
    for (final code in [...files, ...native]) {
      for (var i = 0; i < code.length; i++) {
        if (code[i] != "'" && code[i] != '"') continue;
        if (_text(code, i) case (final t, _)?) used.add(t);
      }
    }
    expect(italian.keys.where((k) => !used.contains(k)), isEmpty);
    Set<String> values(String s) => {for (final m in RegExp(r'\{(\w+)\}').allMatches(s)) m[1]!};
    for (final e in italian.entries) {
      expect(values(e.value), values(e.key), reason: e.key);
    }
  });

  test('chosen language, numbers and names', () {
    expect((language, tr('Cancel'), number(1.5, 1)), ('en', 'Cancel', '1.5'));
    useLanguage('it');
    expect((tr('Cancel'), number(1.5, 1)), ('Annulla', '1,5'));
    expect(tr('Remove {name}?', {'name': '{x} {name}'}), 'Togliere {x} {name}?'); // the values are not read again
    useLanguage('xx');
    expect(language, 'en');
    // The saved names of the palettes do not change with the language.
    final light = presets.firstWhere((p) => p.name == 'Gruvbox chiaro');
    expect(light.shown, 'Gruvbox light');
    useLanguage('it');
    expect(light.shown, 'Gruvbox chiaro');
  });

  test('the language is saved, and a wrong one is ignored', () async {
    final dir = Directory.systemTemp.createTempSync('homelhub');
    addTearDown(() => dir.deleteSync(recursive: true));
    final s = Settings(path: '${dir.path}/settings.json')..speak('it');
    await s.save();
    useLanguage(null);
    final again = Settings(path: s.path);
    await again.load();
    expect((again.language, language), ('it', 'it'));
    File(s.path!).writeAsStringSync('{"language": "xx"}');
    final wrong = Settings(path: s.path);
    await wrong.load();
    expect((wrong.language, language), (null, 'en'));
  });
}
