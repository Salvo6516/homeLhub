// From the readings of the agent to what is shown: measures, thresholds, mood and events.
import 'dart:math';
import 'l10n.dart';

enum Level { normal, warn, bad }

enum Kind { cpu, ram, gpu, vram, disk, temp, battery }

Level levelOf(Kind kind, num? v) {
  if (v == null) return Level.normal;
  if (kind == Kind.battery) return v <= 12 ? Level.bad : v <= 25 ? Level.warn : Level.normal;
  final (warn, bad) = switch (kind) {
    Kind.cpu => (75, 90),
    Kind.temp => (75, 85),
    _ => (80, 90),
  };
  return v >= bad ? Level.bad : v >= warn ? Level.warn : Level.normal;
}

String percent(num? v) => v == null ? 'n/d' : '${v.round()}%';

class Vital {
  const Vital(this.kind, this.label, this.value, {this.detail});
  final Kind kind;
  final String label;
  final num? value; // null = not readable on this system
  final String? detail;
  Level get level => levelOf(kind, value);
  String get text => kind == Kind.temp && value != null ? '${value!.round()}°' : percent(value);
}

/// A reading of /stats. Every field can be missing: it depends on the system.
class Vitals {
  Vitals(this.raw);
  final Map<String, dynamic> raw;

  Map _map(String k) => raw[k] is Map ? raw[k] as Map : const {};
  List<Map> _list(String k) => (raw[k] as List? ?? const []).whereType<Map>().toList();
  static num? _num(Object? v) => v is num ? v : null;

  Map get cpu => _map('cpu');
  num? get cpuUse => _num(cpu['usage_percent']);
  num? get cpuTemp => _num(cpu['temperature_c']);
  num? get ramUse => _num(_map('ram')['usage_percent']);
  num? get battery => _num(_map('battery')['percent']);
  bool get plugged => _map('battery')['plugged'] == true;
  bool get batteryLow => battery != null && battery! <= 12 && !plugged;
  String get os => '${_map('device')['os'] ?? ''}';
  num get uptime => _num(_map('device')['uptime_seconds']) ?? 0;
  List<num> get cores => (cpu['per_core_percent'] as List? ?? const []).whereType<num>().toList();

  /// Under 100 GB one decimal, above there is no need.
  static String _gb(num bytes) {
    final g = bytes / (1 << 30);
    return number(g, g < 100 ? 1 : 0).replaceAll(RegExp(r'[.,]0$'), '');
  }

  static String _of(Object? used, Object? total) => used is num && total is num ? tr('{used} of {total} GB', {'used': _gb(used), 'total': _gb(total)}) : '';

  Vital get _ram => Vital(Kind.ram, 'RAM', ramUse, detail: _of(_map('ram')['used_bytes'], _map('ram')['total_bytes']));

  /// The big number: the CPU, or the RAM where Android does not let us read the CPU.
  Vital get headline => cpuUse == null && ramUse != null ? _ram : Vital(Kind.cpu, 'CPU', cpuUse);

  /// Fixed bars of the home page. The disk is the fullest, the GPU the busiest.
  List<Vital> bars({required bool big}) {
    num? top(List<Map> l) => l.map((x) => _num(x['usage_percent'])).whereType<num>().fold<num?>(null, (a, b) => a == null ? b : max(a, b));
    final gpu = top(_list('gpus')), disk = top(_list('disks')), temp = cpuTemp;
    return [
      if (headline.kind != Kind.ram) _ram,
      if (big && gpu != null) Vital(Kind.gpu, 'GPU', gpu),
      if (disk != null) Vital(Kind.disk, tr('Disk'), disk),
      if (big && temp != null) Vital(Kind.temp, tr('Temp.'), temp),
    ];
  }

  /// Words that only take up room in the name of a graphics card.
  static final _brand = RegExp(r'NVIDIA|GeForce|AMD|Radeon|Intel|\(R\)|\(TM\)|Laptop GPU|Graphics', caseSensitive: false);

  /// All the measures, for the page of the device.
  List<Vital> get all => [
        if (headline.kind != Kind.ram) _ram,
        for (final g in _list('gpus')) ...[
          Vital(Kind.gpu, 'GPU', _num(g['usage_percent']),
              detail: ['${g['name'] ?? ''}'.replaceAll(_brand, '').trim(), if (g['temperature_c'] is num) '${(g['temperature_c'] as num).round()} °C']
                  .where((x) => x.isNotEmpty)
                  .join(', ')),
          if (g['vram_usage_percent'] is num)
            Vital(Kind.vram, 'VRAM', g['vram_usage_percent'] as num, detail: _of(g['vram_used_bytes'], g['vram_total_bytes'])),
        ],
        for (final d in _list('disks'))
          Vital(Kind.disk, tr('Disk {name}', {'name': d['mountpoint'] ?? ''}).trim(), _num(d['usage_percent']),
              detail: _of(d['used_bytes'], d['total_bytes'])),
        if (battery != null)
          Vital(Kind.battery, tr('Battery'), battery, detail: plugged ? tr('plugged in') : _left(_map('battery')['secs_left'])),
      ];

  static String? _left(Object? s) => s is num && s > 0 ? tr('about {n} h left', {'n': max(1, (s / 3600).round())}) : null;
}

/// An entry of "What happened today". It lives in memory: it tells what the app has seen since it was opened.
class Event {
  Event(this.device, this.text) : time = DateTime.now();
  final String device, text;
  final DateTime time;
}

/// Remembers the last readings of a device to draw the history and notice changes.
class Watch {
  static const length = 40; // one reading every 3 seconds: 2 minutes

  final List<double> history = [];
  bool strained = false; // CPU high for a while, not a spike
  bool hot = false; // the same for the temperature
  bool down = false;
  DateTime? downSince;
  int _hot = 0, _cool = 0, _burning = 0, _misses = 0;
  bool? _plugged;
  DateTime? _surprise, _plugIn;
  final Set<String> _told = {};
  int? _notes;

  static bool _within(DateTime? t, int seconds) => t != null && DateTime.now().difference(t).inSeconds < seconds;

  /// It just came back or a notification arrived: lasts as long as a round of readings.
  bool get surprised => _within(_surprise, 3);

  /// The cable was plugged in just now. A laptop that is always plugged in does not celebrate all day.
  bool get justPlugged => _plugged == true && _within(_plugIn, 60);

  /// [v] is missing if the device answers but gives no measures.
  List<String> online(Vitals? v) {
    final out = <String>[];
    if (down) {
      out.add(tr('is reachable again'));
      _surprise = DateTime.now();
    }
    down = false;
    downSince = null;
    _misses = 0;
    if (v == null) {
      history.clear();
      strained = hot = false;
      return out;
    }

    final h = v.headline.value;
    if (h != null) {
      history.add(h.toDouble());
      if (history.length > length) history.removeAt(0);
    }

    final cpu = v.cpuUse ?? 0;
    _hot = cpu >= 90 ? _hot + 1 : 0;
    _cool = cpu < 80 ? _cool + 1 : 0;
    if (!strained && _hot >= 5) {
      strained = true;
      out.add(tr('CPU above 90%'));
    } else if (strained && _cool >= 10) {
      strained = false;
    }

    // Ninety degrees, and it calms down below eighty-five: laptops often get there for a moment.
    final temp = v.cpuTemp ?? 0;
    _burning = temp >= (hot ? 85 : 90) ? _burning + 1 : 0;
    hot = hot ? _burning > 0 : _burning >= 5;

    if (_plugged == false && v.plugged) _plugIn = DateTime.now();
    if (v.battery != null) _plugged = v.plugged;

    // Told once; it starts over only when the value is well below the threshold again.
    void once(String key, bool on, bool off, String text) {
      if (on && _told.add(key)) out.add(text);
      if (off) _told.remove(key);
    }

    once('battery', v.batteryLow, v.plugged || (v.battery ?? 100) > 20, tr('battery at {n}%', {'n': v.battery?.round()}));
    for (final d in v.all.where((x) => x.kind == Kind.disk && x.value != null)) {
      once(d.label, d.value! >= 90, d.value! < 88, tr('{disk} is {percent} full', {'disk': d.label, 'percent': d.text}));
    }
    return out;
  }

  /// One empty round can happen: "does not answer" is said from the second.
  List<String> offline({required bool known}) {
    downSince ??= DateTime.now();
    history.clear();
    strained = hot = false;
    _hot = _burning = 0;
    if (++_misses < 2 || down) return const [];
    down = true;
    return known ? [tr('no longer answers')] : const [];
  }

  List<String> notifications(int? n) {
    final before = _notes;
    if (n != null) _notes = n;
    if (n == null || before == null || n <= before) return const [];
    _surprise = DateTime.now();
    return [n - before == 1 ? tr('one new notification') : tr('{n} new notifications', {'n': n - before})];
  }
}
