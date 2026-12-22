// Elenco dei dispositivi e lettura periodica di /stats.
import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'storage.dart';
import 'transfers.dart';

class Device {
  Device({required this.id, required this.name, required this.host, this.port = 8000, required this.token});

  factory Device.fromJson(Map<String, dynamic> j) => Device(
      id: j['id'], name: j['name'], host: j['host'], port: j['port'] ?? 8000, token: j['token'] ?? '');

  final String id, name, host, token;
  final int port;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'host': host, 'port': port, 'token': token};

  Uri uri(String path, [Map<String, String>? query]) =>
      Uri(scheme: 'http', host: host, port: port, path: path, queryParameters: query);
  Map<String, String> get headers => {'Authorization': 'Bearer $token'};
}

class AgentException implements Exception {
  const AgentException(this.message);
  AgentException.fromResponse(int status, List<int> body) : message = agentDetail(status, body);
  final String message;
  @override
  String toString() => message;
}

enum Status { pending, online, auth, error, offline }

class DeviceState {
  Status status = Status.pending;
  String? detail;
  Map<String, dynamic>? stats;
  bool busy = false;
}

class DeviceStore extends ChangeNotifier {
  DeviceStore({http.Client? client, DeviceStorage? storage})
      : _client = client ?? http.Client(),
        storage = storage ?? DeviceStorage.forPlatform();

  static const interval = Duration(seconds: 3);
  static const timeout = Duration(seconds: 3);

  final http.Client _client;
  final DeviceStorage storage;
  late final transfers = Transfers(_client);
  final Map<String, DeviceState> _states = {};
  List<Device> devices = [];
  bool loaded = false;
  String? storageError;
  Timer? _timer;
  bool _disposed = false;

  DeviceState stateOf(Device d) => _states.putIfAbsent(d.id, DeviceState.new);

  Future<void> load() async {
    storageError = null;
    try {
      final raw = await storage.read();
      devices = [
        for (final j in jsonDecode(raw ?? '[]') as List) Device.fromJson(j as Map<String, dynamic>)
      ];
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
    final i = devices.indexWhere((x) => x.id == d.id);
    await _save(i < 0 ? [...devices, d] : ([...devices]..[i] = d));
    _states.remove(d.id);
    await poll(d);
  }

  Future<void> remove(Device d) async {
    await _save([for (final x in devices) if (x.id != d.id) x]);
    _states.remove(d.id);
  }

  void start() {
    _timer?.cancel();
    pollAll();
    _timer = Timer.periodic(interval, (_) => pollAll());
  }

  void stop() => _timer?.cancel();

  void pollAll() {
    for (final d in devices) {
      poll(d);
    }
  }

  Future<void> poll(Device d) async {
    final s = stateOf(d);
    if (s.busy) return;
    s.busy = true;
    try {
      final r = await _client.get(d.uri('/stats'), headers: d.headers).timeout(timeout);
      s.detail = null;
      if (r.statusCode == 200) {
        s.stats = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
        s.status = Status.online;
      } else if (r.statusCode == 401) {
        s.status = Status.auth;
      } else {
        s.status = Status.error;
        s.detail = 'HTTP ${r.statusCode}';
      }
    } on TimeoutException {
      s.status = Status.offline;
      s.detail = 'Nessuna risposta: Tailscale è attivo su entrambi?';
    } catch (e) {
      s.status = Status.offline;
      s.detail = '$e';
    } finally {
      s.busy = false;
    }
    _changed();
  }

  /// Richiesta singola all'agent (media, notifiche, elenchi). Lancia [AgentException] con un testo leggibile.
  Future<Object?> requestJson(Device d, String path,
      {bool post = false, Map<String, String>? query}) async {
    final uri = d.uri(path, query);
    final http.Response r;
    try {
      r = await (post ? _client.post(uri, headers: d.headers) : _client.get(uri, headers: d.headers))
          .timeout(const Duration(seconds: 5));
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

  Future<Map<String, dynamic>> request(Device d, String path,
      {bool post = false, Map<String, String>? query}) async {
    final body = await requestJson(d, path, post: post, query: query);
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
