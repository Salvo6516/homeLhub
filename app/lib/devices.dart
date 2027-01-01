// Elenco dei dispositivi e lettura periodica di cio' che mostra la pagina iniziale.
import 'dart:async';
import 'dart:convert';
import 'dart:io' show TlsException;
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'connection.dart';
import 'ssh.dart';
import 'storage.dart';
import 'transfers.dart';
import 'vitals.dart';

/// Un modulo acceso su un dispositivo, come serve all'app: i dettagli li chiede la pagina Moduli.
class DeviceModule {
  const DeviceModule(this.id, this.name, {this.description = '', this.provides = const [], this.page = false, this.blocks});
  factory DeviceModule.fromJson(Map j) => DeviceModule('${j['id']}', '${j['name']}',
      description: '${j['description'] ?? ''}',
      provides: [for (final x in j['provides'] is List ? j['provides'] as List : const []) '$x'],
      page: j['page'] == true || j['page'] is List,
      blocks: j['page'] is List ? [...(j['page'] as List).whereType<Map>()] : null);

  final String id, name, description;
  final List<String> provides; // stats, media, notifications, files: cio' che usa anche la pagina iniziale
  final bool page;
  final List<Map>? blocks; // la pagina, se non cambia mai

  Map<String, dynamic> toJson() =>
      {'id': id, 'name': name, 'description': description, 'provides': provides, 'page': blocks ?? page};
}

/// L'agent cambia insieme all'app: vedi API in homelhub_agent/__init__.py.
const agentApi = 2;

class Device {
  Device({required this.id, required this.name, required this.host, this.port = 8000, required this.token,
      this.secure = false, this.fingerprint, this.type, this.color, this.api, this.modules,
      this.order = const [], this.hidden = const [], this.enabled = true, this.module});

  factory Device.fromJson(Map<String, dynamic> j) => Device(
      id: j['id'], name: j['name'], host: j['host'], port: j['port'] ?? 8000, token: j['token'] ?? '',
      secure: j['secure'] == true, fingerprint: j['fingerprint'],
      type: j['type'], color: j['color'], api: j['api'],
      modules: (j['modules'] as List?)?.whereType<Map>().map(DeviceModule.fromJson).toList(),
      order: [...?(j['order'] as List?)?.whereType<String>()], hidden: [...?(j['hidden'] as List?)?.whereType<String>()],
      enabled: j['enabled'] ?? true);

  final String id, name, host, token;
  final int port;
  final bool secure; // false = agent di prima della cifratura
  final String? fingerprint; // del certificato; null se lo riconosce il sistema
  final String? type; // linux, windows, android: lo dice l'agent
  final int? color; // posizione nella palette, o colore libero da 0xFF000000 in su
  final int? api; // null = non ha ancora risposto
  final List<DeviceModule>? modules; // quelli accesi, nell'ordine consigliato dal dispositivo
  final List<String> order, hidden; // cosa mostrare qui: un modulo nuovo compare da solo, in fondo
  final bool enabled;
  final String? module; // a quale modulo parlano i pannelli; non si salva

  /// L'agent e' piu' vecchio dell'app: parla con altri percorsi.
  bool get outdated => api != null && api! < agentApi;

  /// E' l'app a essere rimasta indietro.
  bool get ahead => api != null && api! > agentApi;

  List<DeviceModule> get ordered {
    final all = [for (final m in modules ?? const <DeviceModule>[]) if (m.page) m];
    int at(DeviceModule m) => order.contains(m.id) ? order.indexOf(m.id) : order.length + all.indexOf(m);
    return [...all]..sort((a, b) => at(a).compareTo(at(b)));
  }

  List<DeviceModule> get pages => [for (final m in ordered) if (!hidden.contains(m.id)) m];

  /// Il primo modulo che lo sa fare.
  String? provider(String what) => modules?.where((m) => m.provides.contains(what)).firstOrNull?.id;
  bool has(String what) => provider(what) != null;

  Device of(String module) => Device(
      id: id, name: name, host: host, port: port, token: token, secure: secure, fingerprint: fingerprint, type: type,
      color: color, api: api, modules: modules, order: order, hidden: hidden, enabled: enabled, module: module);

  /// Un percorso del modulo scelto con [of], o del primo che offre [what].
  String at(String what, String path) => '/m/${module ?? provider(what) ?? what}/$path';

  Device withConnection({required bool secure, String? fingerprint}) =>
      Device.fromJson({...toJson(), 'secure': secure, 'fingerprint': fingerprint});

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'host': host, 'port': port, 'token': token,
        'secure': secure, 'fingerprint': fingerprint, 'type': type, 'color': color, 'api': api,
        'modules': modules?.map((m) => m.toJson()).toList(), 'order': order, 'hidden': hidden, 'enabled': enabled};

  Uri uri(String path, [Map<String, String>? query]) =>
      Uri(scheme: secure ? 'https' : 'http', host: host, port: port, path: path, queryParameters: query);
  Map<String, String> get headers => {'Authorization': 'Bearer $token'};
}

class AgentException implements Exception {
  const AgentException(this.message);
  AgentException.fromResponse(int status, List<int> body) : message = agentDetail(status, body);
  final String message;
  @override
  String toString() => message;
}

/// Per copie e spostamenti: l'agent risponde solo a lavoro finito.
const longTimeout = Duration(minutes: 30);

enum Status { pending, online, auth, identity, error, offline }

class DeviceState {
  Status status = Status.pending;
  String? detail;
  Map<String, dynamic>? stats;
  bool busy = false;
  int rounds = 0;
  bool described = false;
  bool canSecure = false; // non cifrata, ma l'agent saprebbe farlo
  int? notifications; // null = non note
  int polls = 0;
  Map<String, dynamic>? media;
  int mediaPolls = 0;
  bool seen = false; // ha risposto almeno una volta da quando l'app e' aperta
  final watch = Watch();

  /// Risponde. Senza il modulo dello stato non ha misure, ma e' acceso lo stesso.
  bool get live => status == Status.online;
  Vitals? get vitals => status == Status.online && stats != null ? Vitals(stats!) : null;
  bool get playing =>
      status == Status.online &&
      media?['available'] == true &&
      (media?['state'] == 'playing' || media?['state'] == 'paused');
  /// Un agent di prima non lo dice: si pensa alla musica.
  bool get video => media?['kind'] == 'video';
}

class DeviceStore extends ChangeNotifier {
  DeviceStore({http.Client? client, DeviceStorage? storage})
      : storage = storage ?? DeviceStorage.forPlatform(),
        // Con un elenco scelto da chi chiama (i test) gli accessi restano in memoria.
        terminals = Terminals(storage == null ? DeviceStorage.forPlatform('ssh') : null) {
    _client = client ?? agentClient(_pinsOf);
  }

  static const interval = Duration(seconds: 3);
  static const timeout = Duration(seconds: 3);

  late final http.Client _client;
  final DeviceStorage storage;
  final Terminals terminals;
  late final transfers = Transfers(_client);
  final Map<String, DeviceState> _states = {};
  List<Device> devices = [];
  final List<Event> _events = [];
  bool loaded = false;
  String? storageError;
  Timer? _timer;
  bool _disposed = false;

  Iterable<String> _pinsOf(String host, int port) => [
        for (final d in devices)
          if (d.port == port && d.host.toLowerCase() == host.toLowerCase()) ?d.fingerprint
      ];

  DeviceState stateOf(Device d) => _states.putIfAbsent(d.id, DeviceState.new);

  /// Avvisi di oggi, dal piu' recente.
  List<Event> eventsOf([String? id]) {
    final now = DateTime.now();
    return [
      for (final e in _events.reversed)
        if (e.time.day == now.day && now.difference(e.time).inHours < 24 && (id == null || e.device == id)) e
    ];
  }

  void _tell(Device d, List<String> texts) {
    if (!devices.any((x) => x.id == d.id)) return; // tolto nel frattempo
    _events.addAll([for (final t in texts) Event(d.id, t)]);
    if (_events.length > 60) _events.removeRange(0, _events.length - 60);
  }

  Future<void> load() async {
    storageError = null;
    try {
      final raw = await storage.read();
      devices = [
        for (final j in jsonDecode(raw ?? '[]') as List) Device.fromJson(j as Map<String, dynamic>)
      ];
      // Elenco salvato prima della Fase 10: colori in ordine, token invariati.
      for (var i = 0; i < devices.length; i++) {
        if (devices[i].color == null) devices[i] = Device.fromJson({...devices[i].toJson(), 'color': i});
      }
    } catch (e) {
      storageError = '$e';
    }
    loaded = true;
    _changed();
  }

  /// Prima scrive, poi aggiorna l'elenco: se il salvataggio fallisce non cambia nulla.
  Future<void> _save(List<Device> next) async {
    if (storageError != null) throw StateError('Elenco dei dispositivi non leggibile');
    await storage.write(jsonEncode([for (final d in next) d.toJson()]));
    devices = next;
    _changed();
  }

  Future<void> put(Device d) async {
    if (d.color == null) {
      var free = 0;
      while (devices.any((x) => x.color == free)) {
        free++;
      }
      d = Device.fromJson({...d.toJson(), 'color': free});
    }
    final i = devices.indexWhere((x) => x.id == d.id);
    await _save(i < 0 ? [...devices, d] : ([...devices]..[i] = d));
    _states.remove(d.id);
    await poll(d);
  }

  /// Solo questi campi: lo stato resta quello che e'.
  Future<void> _edit(String id, Map<String, dynamic> changes) async {
    final next = [for (final x in devices) x.id == id ? Device.fromJson({...x.toJson(), ...changes}) : x];
    if (jsonEncode(next) != jsonEncode(devices)) await _save(next);
  }

  Future<void> rename(String id, String name) => _edit(id, {'name': name});

  /// Cosa mostrare qui dei suoi moduli, e in che ordine.
  Future<void> arrange(Device d, {required List<String> order, required List<String> hidden}) =>
      _edit(d.id, {'order': order, 'hidden': hidden});

  Future<void> remove(Device d) async {
    await _save([for (final x in devices) if (x.id != d.id) x]);
    _states.remove(d.id);
    _events.removeWhere((e) => e.device == d.id);
    await terminals.forget(d.id).catchError((_) {});
  }

  void start() {
    _timer?.cancel();
    _tick = 0;
    pollAll();
    _timer = Timer.periodic(interval, (_) => pollAll());
  }

  void stop() => _timer?.cancel();

  int _tick = 0;

  /// Chi e' offline si ricontrolla un giro su cinque (circa 15 s).
  void pollAll() {
    final all = _tick++ % 5 == 0;
    for (final d in devices) {
      if (all || stateOf(d).status != Status.offline) poll(d);
    }
  }

  /// Importazione: stesso IP e porta = stesso dispositivo, che viene aggiornato.
  Future<(int, int)> merge(List<Device> incoming) async {
    final next = [...devices];
    var added = 0, updated = 0;
    for (final d in incoming) {
      var i = next.indexWhere((x) => x.token == d.token);
      if (i < 0) i = next.indexWhere((x) => x.host == d.host && x.port == d.port);
      final id = i >= 0
          ? next[i].id
          : next.any((x) => x.id == d.id)
              ? '${d.id}-${next.length}'
              : d.id;
      var device = Device.fromJson({...d.toJson(), 'id': id});
      // Un'esportazione vecchia non deve togliere la cifratura gia' attiva.
      if (i >= 0 && next[i].secure && !d.secure && next[i].host == d.host && next[i].port == d.port) {
        device = device.withConnection(secure: true, fingerprint: next[i].fingerprint);
      }
      if (i >= 0) {
        next[i] = device;
        updated++;
      } else {
        next.add(device);
        added++;
      }
    }
    await _save(next);
    _states.clear();
    pollAll();
    return (added, updated);
  }

  Future<void> move(int index, int by) async {
    final to = index + by;
    if (to < 0 || to >= devices.length) return;
    final next = [...devices];
    next.insert(to, next.removeAt(index));
    await _save(next);
  }

  Future<void> poll(Device d) async {
    final s = stateOf(d);
    if (!d.enabled || s.busy) return;
    s.busy = true;
    String? asked; // il modulo a cui si chiedono le misure
    try {
      // Dopo un errore si richiede anche cosa sa fare: i moduli possono essere cambiati.
      final now = devices.where((x) => x.id == d.id).firstOrNull ?? d, measures = now.has('stats') && !now.outdated;
      if (measures) asked = now.provider('stats');
      final r = await _client.get(d.uri(measures ? now.at('stats', 'stats') : '/info'), headers: d.headers).timeout(timeout);
      s.detail = null;
      if (r.statusCode == 200) {
        final body = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
        s.stats = measures ? body : null;
        s.status = Status.online;
      } else if (r.statusCode == 404) {
        s.stats = null; // modulo spento da poco, o agent di prima: lo dira' /info
        s.status = Status.online;
        s.described = false;
      } else if (r.statusCode == 401) {
        s.status = Status.auth;
      } else {
        s.status = Status.error;
        s.canSecure = r.statusCode == 426;
        s.detail = s.canSecure ? 'accetta solo connessioni cifrate' : 'HTTP ${r.statusCode}';
      }
    } on TimeoutException {
      s.status = Status.offline;
      s.detail = 'Nessuna risposta: i due dispositivi sono sulla stessa rete?';
    } on IdentityException {
      s.status = Status.identity;
    } on TlsException {
      s.status = Status.identity;
    } catch (e) {
      s.status = Status.offline;
      s.detail = '$e';
    } finally {
      s.busy = false;
    }
    final v = s.vitals;
    if (s.live) {
      _tell(d, s.watch.online(v));
      s.seen = true;
    } else {
      s.described = false;
    }
    if (s.status == Status.offline) {
      _tell(d, s.watch.offline(known: s.seen));
    }
    _changed();
    // Ogni tanto si richiede: dal dispositivo possono aver acceso o spento un modulo.
    if (++s.rounds % 20 == 0) s.described = false;
    if (s.status == Status.online && !s.described) {
      await _describe(d, s);
      // Appena saputo che ha le misure: si chiedono subito, senza aspettare il prossimo giro.
      final now = devices.where((x) => x.id == d.id).firstOrNull;
      if (s.stats == null && s.described && now != null && !now.outdated && now.provider('stats') != asked) return poll(d);
    }
    await _count(d, s);
    await _media(d, s);
  }

  /// Contatore delle notifiche: un giro su cinque (circa 15 s).
  Future<void> _count(Device d, DeviceState s) async {
    final now = devices.where((x) => x.id == d.id).firstOrNull ?? d;
    if (s.status != Status.online) {
      s.notifications = null;
      return;
    }
    if (!now.has('notifications')) s.notifications = null;
    if (!now.has('notifications') || s.polls++ % 5 != 0) return;
    try {
      final r = await request(now, now.at('notifications', 'list'));
      s.notifications = r['available'] == true ? (r['items'] as List? ?? []).length : null;
      _tell(d, s.watch.notifications(s.notifications));
    } catch (_) {
      s.notifications = null;
    }
    _changed();
  }

  /// Le toglie anche dal dispositivo. Torna cio' che resta, come /list.
  Future<Map<String, dynamic>> dismiss(Device d, List<String> ids) async {
    final r = await request(d, d.at('notifications', 'dismiss'),
        post: true, body: {'ids': ids}, timeout: const Duration(seconds: 15));
    stateOf(d).notifications = (r['items'] as List? ?? []).length;
    _changed();
    return r;
  }

  /// Brano in corso per la pagina iniziale: un giro su due (circa 6 s).
  Future<void> _media(Device d, DeviceState s, {bool now = false}) async {
    final current = devices.where((x) => x.id == d.id).firstOrNull ?? d;
    if (s.status != Status.online) {
      s.media = null;
      return;
    }
    if (!current.has('media')) s.media = null;
    if (!current.has('media') || (!now && s.mediaPolls++ % 2 != 0)) return;
    try {
      s.media = await request(current, current.at('media', 'status'));
    } catch (_) {
      s.media = null;
    }
    _changed();
  }

  Future<void> toggle(Device d) async {
    await request(d, d.at('media', 'command'), post: true, query: {'action': 'toggle'});
    await _media(d, stateOf(d), now: true);
  }

  /// Una volta per avvio: che dispositivo e' e cosa sa fare.
  Future<void> _describe(Device d, DeviceState s) async {
    s.described = true;
    try {
      await learn(d, await request(d, '/info'));
    } catch (e) {
      // "Non trovato" = agent di prima dei moduli. Negli altri casi si riprova.
      s.described = const {'Not Found', 'Non trovato'}.contains('$e');
      if (s.described) await _edit(d.id, {'api': 0, 'modules': null}).catchError((_) {});
    }
  }

  /// Ricorda cosa sa fare, da una risposta di /info.
  Future<void> learn(Device d, Map<String, dynamic> r) async {
    final s = stateOf(d);
    s.canSecure = !d.secure && r['tls'] is Map && (r['tls'] as Map)['fingerprint'] != null;
    final api = r['api'] is int ? r['api'] as int : 1;
    await _edit(d.id, {
      'type': '${r['type']}',
      'api': api,
      'modules': api < agentApi
          ? null
          : [
              for (final m in (r['modules'] as List? ?? const []).whereType<Map>())
                if (m['state'] == 'on') DeviceModule.fromJson(m).toJson()
            ],
    });
  }

  /// Richiesta singola all'agent (media, notifiche, elenchi). Lancia [AgentException] con un testo leggibile.
  Future<Object?> requestJson(Device d, String path,
      {bool post = false, Map<String, String>? query, Object? body, Duration timeout = const Duration(seconds: 5)}) async {
    final uri = d.uri(path, query);
    final http.Response r;
    try {
      r = await (post ? _client.post(uri, headers: d.headers, body: body == null ? null : jsonEncode(body)) : _client.get(uri, headers: d.headers))
          .timeout(timeout);
    } on TimeoutException {
      throw const AgentException('Il dispositivo non risponde');
    } catch (e) {
      throw AgentException('Connessione non riuscita: $e');
    }
    if (r.statusCode != 200) throw AgentException.fromResponse(r.statusCode, r.bodyBytes);
    try {
      return jsonDecode(utf8.decode(r.bodyBytes));
    } on FormatException {
      throw const AgentException("Risposta non valida dall'agent");
    }
  }

  Future<Uint8List> requestBytes(Device d, String path, {Map<String, String>? query}) async {
    final r = await _client.get(d.uri(path, query), headers: d.headers).timeout(const Duration(seconds: 8));
    if (r.statusCode != 200) throw AgentException.fromResponse(r.statusCode, r.bodyBytes);
    return r.bodyBytes;
  }

  /// Legge un file in memoria fino a [limit] byte, poi chiude la connessione.
  Future<({Uint8List bytes, bool truncated})> readFile(Device d, String root, String path,
      {required int limit}) async {
    const wait = Duration(seconds: 15);
    final r = await _client
        .send(http.Request('GET', d.uri(d.at('files', 'download'), {'root': root, 'path': path}))
          ..headers.addAll(d.headers))
        .timeout(wait);
    if (r.statusCode != 200) throw AgentException.fromResponse(r.statusCode, await r.stream.toBytes());
    final out = BytesBuilder(copy: false);
    await for (final chunk in r.stream.timeout(wait)) {
      out.add(chunk);
      if (out.length > limit) {
        return (bytes: Uint8List.sublistView(out.takeBytes(), 0, limit), truncated: true);
      }
    }
    return (bytes: out.takeBytes(), truncated: false);
  }

  Future<Map<String, dynamic>> request(Device d, String path,
      {bool post = false, Map<String, String>? query, Object? body, Duration timeout = const Duration(seconds: 5)}) async {
    final r = await requestJson(d, path, post: post, query: query, body: body, timeout: timeout);
    if (r is Map<String, dynamic>) return r;
    throw const AgentException("Risposta non valida dall'agent");
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    transfers.dispose();
    terminals.dispose();
    _client.close();
    super.dispose();
  }
}
