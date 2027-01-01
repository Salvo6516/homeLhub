// Dalle letture dell'agent a cio' che si mostra: misure, soglie, umore e avvisi.
import 'dart:math';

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
  final num? value; // null = non leggibile su questo sistema
  final String? detail;
  Level get level => levelOf(kind, value);
  String get text => kind == Kind.temp && value != null ? '${value!.round()}°' : percent(value);
}

/// Una lettura di /stats. Ogni campo puo' mancare: dipende dal sistema.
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

  /// Sotto i 100 GB un decimale, oltre non serve.
  static String _gb(num bytes) {
    final g = bytes / (1 << 30);
    return g.toStringAsFixed(g < 100 ? 1 : 0).replaceAll('.', ',').replaceAll(',0', '');
  }

  static String _of(Object? used, Object? total) => used is num && total is num ? '${_gb(used)} di ${_gb(total)} GB' : '';

  Vital get _ram => Vital(Kind.ram, 'RAM', ramUse, detail: _of(_map('ram')['used_bytes'], _map('ram')['total_bytes']));

  /// Il numero grande: la CPU, o la RAM dove Android non lascia leggere la CPU.
  Vital get headline => cpuUse == null && ramUse != null ? _ram : Vital(Kind.cpu, 'CPU', cpuUse);

  /// Barre fisse della pagina iniziale. Il disco e' il piu' pieno, la GPU la piu' occupata.
  List<Vital> bars({required bool big}) {
    num? top(List<Map> l) => l.map((x) => _num(x['usage_percent'])).whereType<num>().fold<num?>(null, (a, b) => a == null ? b : max(a, b));
    final gpu = top(_list('gpus')), disk = top(_list('disks')), temp = cpuTemp;
    return [
      if (headline.kind != Kind.ram) _ram,
      if (big && gpu != null) Vital(Kind.gpu, 'GPU', gpu),
      if (disk != null) Vital(Kind.disk, 'Disco', disk),
      if (big && temp != null) Vital(Kind.temp, 'Temp.', temp),
    ];
  }

  /// Parole che nel nome della scheda video occupano solo posto.
  static final _brand = RegExp(r'NVIDIA|GeForce|AMD|Radeon|Intel|\(R\)|\(TM\)|Laptop GPU|Graphics', caseSensitive: false);

  /// Tutte le misure, per la pagina del dispositivo.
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
          Vital(Kind.disk, 'Disco ${d['mountpoint'] ?? ''}'.trim(), _num(d['usage_percent']),
              detail: _of(d['used_bytes'], d['total_bytes'])),
        if (battery != null)
          Vital(Kind.battery, 'Batteria', battery, detail: plugged ? 'collegata' : _left(_map('battery')['secs_left'])),
      ];

  static String? _left(Object? s) => s is num && s > 0 ? 'altre ${max(1, (s / 3600).round())} h circa' : null;
}

/// Un avviso di "È successo oggi". Vive in memoria: racconta cio' che l'app ha visto da quando e' aperta.
class Event {
  Event(this.device, this.text) : time = DateTime.now();
  final String device, text;
  final DateTime time;
}

/// Ricorda le ultime letture di un dispositivo per disegnare lo storico e accorgersi dei cambiamenti.
class Watch {
  static const length = 40; // una lettura ogni 3 secondi: 2 minuti

  final List<double> history = [];
  bool strained = false; // CPU alta da un po', non un picco
  bool hot = false; // lo stesso per la temperatura
  bool down = false;
  DateTime? downSince;
  int _hot = 0, _cool = 0, _burning = 0, _misses = 0;
  bool? _plugged;
  DateTime? _surprise, _plugIn;
  final Set<String> _told = {};
  int? _notes;

  static bool _within(DateTime? t, int seconds) => t != null && DateTime.now().difference(t).inSeconds < seconds;

  /// E' appena tornato o e' arrivata una notifica: dura quanto un giro di letture.
  bool get surprised => _within(_surprise, 3);

  /// Il cavo e' stato collegato adesso. Un portatile sempre attaccato non resta in festa tutto il giorno.
  bool get justPlugged => _plugged == true && _within(_plugIn, 60);

  /// [v] manca se il dispositivo risponde ma non da' misure.
  List<String> online(Vitals? v) {
    final out = <String>[];
    if (down) {
      out.add('è di nuovo raggiungibile');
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
      out.add('CPU oltre il 90%');
    } else if (strained && _cool >= 10) {
      strained = false;
    }

    // Novanta gradi, e si calma sotto gli ottantacinque: i portatili ci arrivano spesso per un attimo.
    final temp = v.cpuTemp ?? 0;
    _burning = temp >= (hot ? 85 : 90) ? _burning + 1 : 0;
    hot = hot ? _burning > 0 : _burning >= 5;

    if (_plugged == false && v.plugged) _plugIn = DateTime.now();
    if (v.battery != null) _plugged = v.plugged;

    // Si avvisa una volta; si ricomincia solo quando il valore e' tornato ben sotto la soglia.
    void once(String key, bool on, bool off, String text) {
      if (on && _told.add(key)) out.add(text);
      if (off) _told.remove(key);
    }

    once('battery', v.batteryLow, v.plugged || (v.battery ?? 100) > 20, 'batteria al ${v.battery?.round()}%');
    for (final d in v.all.where((x) => x.kind == Kind.disk && x.value != null)) {
      once(d.label, d.value! >= 90, d.value! < 88, '${d.label} pieno al ${d.text}');
    }
    return out;
  }

  /// Un giro a vuoto puo' capitare: "non risponde" si dice dal secondo.
  List<String> offline({required bool known}) {
    downSince ??= DateTime.now();
    history.clear();
    strained = hot = false;
    _hot = _burning = 0;
    if (++_misses < 2 || down) return const [];
    down = true;
    return known ? const ['non risponde più'] : const [];
  }

  List<String> notifications(int? n) {
    final before = _notes;
    if (n != null) _notes = n;
    if (n == null || before == null || n <= before) return const [];
    _surprise = DateTime.now();
    return [n - before == 1 ? 'una notifica nuova' : '${n - before} notifiche nuove'];
  }
}
