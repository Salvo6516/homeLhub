// Elenco dei dispositivi e lettura periodica di /stats.
import 'dart:async';
import 'dart:convert';
import 'dart:io' show TlsException;
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'connection.dart';
import 'storage.dart';
import 'transfers.dart';
import 'vitals.dart';

class Device {
  Device({required this.id, required this.name, required this.host, this.port = 8000, required this.token,
      this.secure = false, this.fingerprint, this.type, this.color, this.features, this.enabled = true});

  factory Device.fromJson(Map<String, dynamic> j) => Device(
      id: j['id'], name: j['name'], host: j['host'], port: j['port'] ?? 8000, token: j['token'] ?? '',
      secure: j['secure'] == true, fingerprint: j['fingerprint'],
      type: j['type'], color: j['color'], features: (j['features'] as List?)?.cast<String>(), enabled: j['enabled'] ?? true);

  final String id, name, host, token;
  final int port;
  final bool secure; // false = agent di prima della cifratura
  final String? fingerprint; // del certificato; null se lo riconosce il sistema
  final String? type; // linux, windows, android: lo dice l'agent
  final int? color; // posizione nella palette, o colore libero da 0xFF000000 in su
  final List<String>? features;
  final bool enabled;

  /// Un agent vecchio non dichiara nulla: si mostra tutto, come prima.
  bool has(String feature) => features?.contains(feature) ?? true;

  Device copyWith({String? type, int? color, List<String>? features}) => Device(
      id: id, name: name, host: host, port: port, token: token, secure: secure, fingerprint: fingerprint,
      type: type ?? this.type, color: color ?? this.color, features: features ?? this.features, enabled: enabled);

  Device withConnection({required bool secure, String? fingerprint}) =>
      Device.fromJson({...toJson(), 'secure': secure, 'fingerprint': fingerprint});

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'host': host, 'port': port, 'token': token,
        'secure': secure, 'fingerprint': fingerprint,
        'type': type, 'color': color, 'features': features, 'enabled': enabled};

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
}

class DeviceStore extends ChangeNotifier {
  DeviceStore({http.Client? client, DeviceStorage? storage})
      : storage = storage ?? DeviceStorage.forPlatform() {
    _client = client ?? agentClient(_pinsOf);
  }

  static const interval = Duration(seconds: 3);
  static const timeout = Duration(seconds: 3);

  late final http.Client _client;
  final DeviceStorage storage;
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
        if (devices[i].color == null) devices[i] = devices[i].copyWith(color: i);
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
      d = d.copyWith(color: free);
    }
    final i = devices.indexWhere((x) => x.id == d.id);
    await _save(i < 0 ? [...devices, d] : ([...devices]..[i] = d));
    _states.remove(d.id);
    await poll(d);
  }

  /// Solo il nome: lo stato resta quello che e'.
  Future<void> rename(String id, String name) => _save([
        for (final x in devices) x.id == id ? Device.fromJson({...x.toJson(), 'name': name}) : x
      ]);

  Future<void> remove(Device d) async {
    await _save([for (final x in devices) if (x.id != d.id) x]);
    _states.remove(d.id);
    _events.removeWhere((e) => e.device == d.id);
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
    try {
      // Dopo un errore si richiede anche cosa sa fare: i moduli possono essere cambiati.
      final measures = (devices.where((x) => x.id == d.id).firstOrNull ?? d).has('stats');
      final r = await _client.get(d.uri(measures ? '/stats' : '/info'), headers: d.headers).timeout(timeout);
      s.detail = null;
      if (r.statusCode == 200) {
        final body = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
        s.stats = measures ? body : null;
        s.status = Status.online;
      } else if (measures && r.statusCode == 404) {
        s.stats = null; // modulo spento da poco: lo dira' /info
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
    if (s.status == Status.online && !s.described) await _describe(d, s);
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
    if (!now.has('notifications') || s.polls++ % 5 != 0) return;
    try {
      final r = await request(now, '/notifications');
      s.notifications = r['available'] == true ? (r['items'] as List? ?? []).length : null;
      _tell(d, s.watch.notifications(s.notifications));
    } catch (_) {
      s.notifications = null;
    }
    _changed();
  }

  /// Brano in corso per la pagina iniziale: un giro su due (circa 6 s).
  Future<void> _media(Device d, DeviceState s, {bool now = false}) async {
    final current = devices.where((x) => x.id == d.id).firstOrNull ?? d;
    if (s.status != Status.online) {
      s.media = null;
      return;
    }
    if (!current.has('media') || (!now && s.mediaPolls++ % 2 != 0)) return;
    try {
      s.media = await request(current, '/media/status');
    } catch (_) {
      s.media = null;
    }
    _changed();
  }

  Future<void> toggle(Device d) async {
    await request(d, '/media/command', post: true, query: {'action': 'toggle'});
    await _media(d, stateOf(d), now: true);
  }

  /// Una volta per avvio: che dispositivo e' e cosa sa fare.
  Future<void> _describe(Device d, DeviceState s) async {
    s.described = true;
    try {
      final r = await request(d, '/info');
      s.canSecure = !d.secure && r['tls'] is Map && (r['tls'] as Map)['fingerprint'] != null;
      final features = r['features'];
      if (features is! List) return;
      final next = [
        for (final x in devices)
          x.id == d.id ? x.copyWith(type: '${r['type']}', features: features.whereType<String>().toList()) : x
      ];
      if (jsonEncode(next) != jsonEncode(devices)) await _save(next);
    } catch (e) {
      // "Non trovato" = agent vecchio. Negli altri casi si riprova.
      s.described = const {'Not Found', 'Non trovato'}.contains('$e');
    }
  }

  /// Richiesta singola all'agent (media, notifiche, elenchi). Lancia [AgentException] con un testo leggibile.
  Future<Object?> requestJson(Device d, String path,
      {bool post = false, Map<String, String>? query, Duration timeout = const Duration(seconds: 5)}) async {
    final uri = d.uri(path, query);
    final http.Response r;
    try {
      r = await (post ? _client.post(uri, headers: d.headers) : _client.get(uri, headers: d.headers))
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
        .send(http.Request('GET', d.uri('/files/download', {'root': root, 'path': path}))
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
      {bool post = false, Map<String, String>? query, Duration timeout = const Duration(seconds: 5)}) async {
    final body = await requestJson(d, path, post: post, query: query, timeout: timeout);
    if (body is Map<String, dynamic>) return body;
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
    _client.close();
    super.dispose();
  }
}
