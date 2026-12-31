// Preferenze dell'app: palette e dispositivo in primo piano. Nessun token qui dentro.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'local_agent.dart' show Mode;
import 'palette.dart';
import 'storage.dart';

enum Slot { single, dark, light }

class Settings extends ChangeNotifier {
  /// Senza [path] le preferenze restano in memoria.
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
  String? pinned; // dispositivo sempre in primo piano
  String? last; // ultimo aperto
  Mode? mode; // null finche' non si sceglie

  List<AppPalette> get palettes => [...presets, ...custom];
  bool isCustom(AppPalette p) => custom.any((x) => x.name == p.name);
  AppPalette palette(Slot slot) => palettes.firstWhere((p) => p.name == chosen[slot],
      orElse: () => slot == Slot.light ? presets[6] : presets.first);
  Slot slotFor({required bool dark}) => !followSystem ? Slot.single : dark ? Slot.dark : Slot.light;

  /// File mancante o rovinato: valori predefiniti, l'app parte comunque.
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
      mode = Mode.values.where((m) => m.name == j['mode']).firstOrNull;
    } catch (_) {}
    notifyListeners();
  }

  Timer? _later;
  bool _dirty = false;

  void _changed() {
    notifyListeners();
    if (path == null) return;
    // Mentre si trascina un cursore il colore cambia di continuo: si scrive a cose ferme.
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
    });
    // Una scrittura alla volta, poi rename: mai un file a meta'.
    return _writing = _writing.then((_) async {
      try {
        final tmp = File('$path.tmp');
        await tmp.parent.create(recursive: true);
        await tmp.writeAsString(text, flush: true);
        await tmp.rename(path!);
      } catch (e) {
        debugPrint('Preferenze non salvate: $e');
      }
    });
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

  /// Le palette pronte non si toccano: la prima modifica ne crea una copia.
  AppPalette edit(Slot slot, AppPalette next) {
    final now = palette(slot);
    if (isCustom(now)) {
      next = next.named(now.name);
      custom = [for (final p in custom) p.name == now.name ? next : p];
    } else {
      next = next.named(_free('${now.name} mia'));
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
