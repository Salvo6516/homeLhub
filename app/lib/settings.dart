// App preferences: palette, language and featured device. No tokens in here.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'l10n.dart';
import 'local_agent.dart' show Mode;
import 'palette.dart';
import 'storage.dart';

enum Slot { single, dark, light }

class Settings extends ChangeNotifier {
  /// Without [path] the preferences stay in memory.
  Settings({this.path});

  static Future<Settings> open() async {
    final dir = Platform.isLinux
        ? File(FileStorage.defaultPath()).parent.path
        : (await getApplicationSupportDirectory()).path;
    final s = Settings(path: '$dir/settings.json');
    await s.load();
    return s;
  }

  final String? path;
  bool followSystem = true;
  final Map<Slot, String> chosen = {
    Slot.single: 'Gruvbox', Slot.dark: 'Gruvbox', Slot.light: 'Gruvbox chiaro',
  };
  List<AppPalette> custom = [];
  String? pinned; // device always in the big field
  String? last; // last one opened
  Mode? mode; // null until it is chosen
  String? language; // null = the one of the system

  List<AppPalette> get palettes => [...presets, ...custom];
  bool isCustom(AppPalette p) => custom.any((x) => x.name == p.name);
  AppPalette palette(Slot slot) => palettes.firstWhere((p) => p.name == chosen[slot],
      orElse: () => slot == Slot.light ? presets[6] : presets.first);
  Slot slotFor({required bool dark}) => !followSystem ? Slot.single : dark ? Slot.dark : Slot.light;

  /// Missing or damaged file: default values, the app starts anyway.
  Future<void> load() async {
    try {
      final f = File(path!);
      if (!await f.exists()) return;
      final j = jsonDecode(await f.readAsString());
      if (j is! Map) return;
      if (j['follow_system'] is bool) followSystem = j['follow_system'];
      if (j['palettes'] is List) {
        custom = [for (final p in j['palettes'] as List) ?AppPalette.parse(p)]
          ..removeWhere((p) => presets.any((x) => x.name == p.name));
      }
      for (final s in Slot.values) {
        if (j[s.name] is String) chosen[s] = j[s.name];
      }
      if (j['pinned'] is String) pinned = j['pinned'];
      if (j['last'] is String) last = j['last'];
      if (languages.containsKey(j['language'])) language = j['language'];
      mode = Mode.values.where((m) => m.name == j['mode']).firstOrNull;
    } catch (_) {}
    useLanguage(language);
    notifyListeners();
  }

  Timer? _later;
  bool _dirty = false;

  void _changed() {
    notifyListeners();
    if (path == null) return;
    // While a slider is dragged the color keeps changing: write when things are still.
    _dirty = true;
    _later?.cancel();
    _later = Timer(const Duration(milliseconds: 400), save);
  }

  Future<void> _writing = Future.value();

  Future<void> save() {
    _later?.cancel();
    if (path == null || !_dirty) return _writing;
    _dirty = false;
    final text = jsonEncode({
      'follow_system': followSystem,
      for (final s in Slot.values) s.name: chosen[s],
      'palettes': [for (final p in custom) p.toJson()],
      'pinned': ?pinned,
      'last': ?last,
      'mode': ?mode?.name,
      'language': ?language,
    });
    // One write at a time, then rename: never half a file.
    return _writing = _writing.then((_) async {
      try {
        final tmp = File('$path.tmp');
        await tmp.parent.create(recursive: true);
        await tmp.writeAsString(text, flush: true);
        await tmp.rename(path!);
      } catch (e) {
        debugPrint('Preferences not saved: $e');
      }
    });
  }

  void speak(String? v) {
    language = v;
    useLanguage(v);
    _changed();
  }

  void follow(bool v) {
    followSystem = v;
    _changed();
  }

  void choose(Slot slot, String name) {
    chosen[slot] = name;
    _changed();
  }

  String _free(String base) {
    var name = base;
    for (var i = 2; palettes.any((p) => p.name == name); i++) {
      name = '$base $i';
    }
    return name;
  }

  /// Ready-made palettes are never touched: the first change makes a copy.
  AppPalette edit(Slot slot, AppPalette next) {
    final now = palette(slot);
    if (isCustom(now)) {
      next = next.named(now.name);
      custom = [for (final p in custom) p.name == now.name ? next : p];
    } else {
      next = next.named(_free(tr('{name} (mine)', {'name': now.shown})));
      custom = [...custom, next];
    }
    chosen[slot] = next.name;
    _changed();
    return next;
  }

  void add(Slot slot, AppPalette p) {
    p = p.named(_free(p.name));
    custom = [...custom, p];
    chosen[slot] = p.name;
    _changed();
  }

  void rename(AppPalette p, String name) {
    name = name.trim();
    if (name.isEmpty || name == p.name || !isCustom(p)) return;
    name = _free(name.length > 36 ? name.substring(0, 36) : name);
    custom = [for (final x in custom) x.name == p.name ? x.named(name) : x];
    chosen.updateAll((_, v) => v == p.name ? name : v);
    _changed();
  }

  void remove(AppPalette p) {
    custom = [for (final x in custom) if (x.name != p.name) x];
    chosen.updateAll((s, v) => v == p.name ? (s == Slot.light ? presets[6].name : presets.first.name) : v);
    _changed();
  }

  void pin(String? id) {
    pinned = id;
    _changed();
  }

  void use(Mode m) {
    mode = m;
    _changed();
  }

  void opened(String id) {
    if (last == id) return;
    last = id;
    _changed();
  }

  @override
  void dispose() {
    save();
    super.dispose();
  }
}
