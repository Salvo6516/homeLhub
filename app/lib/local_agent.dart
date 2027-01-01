// L'agent di questo dispositivo: configurazione, avvio e permessi.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:cryptography/dart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'connection.dart';
import 'devices.dart';
import 'phone.dart';
import 'storage.dart';

/// Come si usa l'app su questo dispositivo.
enum Mode {
  full('Completa', 'Controlli gli altri dispositivi e condividi questo.'),
  hub('Solo hub', 'Controlli gli altri. Questo non viene condiviso.'),
  agent('Solo agent', 'Condividi questo dispositivo e basta.');

  const Mode(this.title, this.detail);
  final String title, detail;
}

/// Un permesso che serve all'agent.
class Need {
  const Need(this.id, this.title, this.why);
  final String id, title, why;
}

/// Cio' che cambia da un sistema all'altro.
abstract interface class AgentHost {
  /// on, auto, name e, per ogni permesso, se e' concesso.
  Future<Map<String, dynamic>> state();
  Future<void> start();
  Future<void> stop();
  Future<void> setAuto(bool v);
  Future<void> ask(String need);
  Future<Directory> folder();
  List<Need> get needs;
  Future<Map<String, String>> sharedByDefault();

  /// Solo sui PC: parte prima dell'accesso.
  Future<void> setEarly(bool v);

  /// Un comando di homelhub_agent (cli.py). Torna cio' che stampa, o lancia [AgentError] con il motivo.
  Future<String> manage(List<String> args);

  /// Quando riparte, cosa fare se la porta e' occupata, cosa sapere mentre e' acceso.
  ({String auto, String busy, String on}) get words;
}

class AndroidHost implements AgentHost {
  const AndroidHost();
  static const _channel = MethodChannel('it.homelhub/agent');
  @override
  Future<Map<String, dynamic>> state() async => await _channel.invokeMapMethod<String, dynamic>('state') ?? {};
  @override
  Future<void> start() => _channel.invokeMethod('start');
  @override
  Future<void> stop() => _channel.invokeMethod('stop');
  @override
  Future<void> setAuto(bool v) => _channel.invokeMethod('auto', v);
  @override
  Future<void> ask(String need) => _channel.invokeMethod('ask', need);
  @override
  Future<Directory> folder() async => Directory('${(await getApplicationSupportDirectory()).path}/agent');
  @override
  List<Need> get needs => const [
        Need('files', 'Accesso ai file', 'Per mostrare le cartelle che scegli qui sotto'),
        Need('listener', 'Notifiche e lettore', 'Per vedere da altrove notifiche e musica di questo telefono'),
        Need('battery', 'Nessun risparmio energetico', 'Altrimenti a schermo spento Android ferma la condivisione'),
        Need('notices', 'Avviso di condivisione attiva', 'La notifica fissa che ricorda che il telefono è condiviso'),
      ];
  @override
  Future<Map<String, String>> sharedByDefault() async => const {'Download': '/storage/emulated/0/Download'};
  @override
  Future<void> setEarly(bool v) => throw UnsupportedError('Solo sui PC');
  @override
  Future<String> manage(List<String> args) async {
    try {
      return await _channel.invokeMethod<String>('manage', jsonEncode(args)) ?? '';
    } on PlatformException catch (e) {
      throw AgentError(e.message ?? e.code);
    }
  }
  @override
  get words => const (
        auto: 'Riparte da solo dopo un riavvio',
        busy: 'Scegline un\'altra in Collegamento.',
        on: '',
      );
}

/// Windows e Linux: l'agent sta accanto all'app ed e' un processo a parte. Lo comanda il suo service.py.
class DesktopHost implements AgentHost {
  DesktopHost(this.python, this.source);
  final String python, source;

  /// null se accanto all'app non c'e' (build di sviluppo su Windows).
  static DesktopHost? find() {
    final here = File(Platform.resolvedExecutable).parent.path;
    final source = '$here${Platform.pathSeparator}agent';
    final python = Platform.isWindows
        ? '$here\\python\\pythonw.exe'
        : Platform.environment['HOMELHUB_PYTHON'] ?? '/usr/bin/python3';
    final there = Directory('$source${Platform.pathSeparator}homelhub_agent').existsSync() && File(python).existsSync();
    return there ? DesktopHost(python, source) : null;
  }

  Future<Map<String, dynamic>> _call(String command, [bool? value]) async =>
      jsonDecode(await _run(['service', command, if (value != null) value ? 'on' : 'off'])) as Map<String, dynamic>;

  Future<String> _run(List<String> args) async {
    final r = await Process.run(python, ['-X', 'utf8', '-m', 'homelhub_agent', ...args],
        workingDirectory: source, stdoutEncoding: utf8, stderrEncoding: utf8);
    if (r.exitCode == 0) return '${r.stdout}';
    final why = '${r.stderr}'.trim().split('\n').last;
    throw AgentError(why.isEmpty ? 'codice ${r.exitCode}' : why);
  }

  @override
  Future<Map<String, dynamic>> state() => _call('status');
  @override
  Future<void> start() => _call('start');
  @override
  Future<void> stop() => _call('stop');
  @override
  Future<void> setAuto(bool v) => _call('auto', v);
  @override
  Future<void> setEarly(bool v) => _call('linger', v);
  @override
  Future<String> manage(List<String> args) => _run(args);
  @override
  Future<void> ask(String need) => _call(need);
  @override
  Future<Directory> folder() async => Directory('${(await state())['folder']}');
  @override
  List<Need> get needs => [
        if (Platform.isWindows)
          const Need('firewall', 'Firewall di Windows', 'Altrimenti può bloccare gli altri dispositivi. Serve l\'amministratore'),
      ];
  @override
  Future<Map<String, String>> sharedByDefault() async =>
      downloads(await getDownloadsDirectory(), Platform.environment['HOME']);

  /// Dove la cartella Download non e' impostata, Linux risponde con l'intera home: quella non si condivide da sola.
  static Map<String, String> downloads(Directory? dir, String? home) => {
        if (dir != null && dir.existsSync() && (home == null || dir.absolute.uri != Directory(home).absolute.uri))
          'Download': dir.path,
      };
  @override
  get words => (
        auto: 'Riparte da solo quando entri nel tuo ${Platform.isWindows ? 'account' : 'utente'}',
        busy: 'Scegline un\'altra in Collegamento.',
        on: ' Continua anche a finestra chiusa.',
      );
}

/// I moduli installati e quelli che si possono installare, con i profili per partire.
typedef Catalog = ({List<Map<String, dynamic>> modules, Map<String, ({String name, List<String> modules})> profiles, String profile});

/// Il motivo scritto dall'agent, da mostrare cosi' com'e'.
class AgentError implements Exception {
  const AgentError(this.message);
  final String message;
  @override
  String toString() => message;
}

enum Running { unknown, off, starting, on, failed }

class LocalAgent extends ChangeNotifier {
  LocalAgent(this.host, {Future<Map<String, dynamic>?> Function(Device)? probe,
      this.step = const Duration(milliseconds: 400)}) {
    _probe = probe ?? _info;
  }

  /// null dove l'agent non si gestisce dall'app.
  static LocalAgent? forPlatform() {
    final host = Platform.isAndroid ? const AndroidHost() : DesktopHost.find();
    return host == null ? null : LocalAgent(host);
  }

  final Duration step; // tra un controllo e l'altro mentre si accende: 40 in tutto
  static const deviceId = 'questo';
  final AgentHost host;
  late final Future<Map<String, dynamic>?> Function(Device) _probe;
  Map<String, dynamic> config = {};
  Map<String, dynamic> state = {};
  Map<String, dynamic>? info; // risposta di /info, se e' acceso
  List<({String name, String address})> networks = [];
  Running running = Running.unknown;
  String? problem;
  String? fingerprint;
  late File _file;
  bool _disposed = false;

  String get name => '${config['name'] ?? state['name'] ?? 'questo dispositivo'}';
  int get port => config['port'] is int ? config['port'] as int : 8000;
  String get token => '${config['token'] ?? ''}';
  bool get auto => state['auto'] == true;
  bool has(String need) => state[need] == true;
  List<String> get listen => [for (final x in config['listen'] as List? ?? const []) '$x'];
  bool get everywhere => listen.contains('0.0.0.0');
  Map<String, String> get folders =>
      {for (final e in (config['shared_dirs'] as Map? ?? const {}).entries) '${e.key}': '${e.value}'};
  List<String> get writable => [for (final x in config['writable_dirs'] as List? ?? const []) '$x'];

  /// Dove lo trovano gli altri.
  List<String> get reachable => everywhere
      ? [for (final n in networks) n.address]
      : [for (final a in listen) if (a != '127.0.0.1') a];
  bool get remoteInstall => config['remote_install'] == true;

  /// Mai condiviso: prima si sceglie cosa.
  bool get fresh => config['format'] != null && config['modules'] == null;
  List<Need> get missing => [for (final n in host.needs) if (!has(n.id)) n];

  /// Attivo prima che l'utente acceda? null dove non si sceglie.
  bool? get early => state['linger'] as bool?;

  /// L'app e' stata aggiornata ma gira ancora il codice di prima.
  bool get outdated => info != null && state['build'] != null && info!['build'] != state['build'];

  /// Questo dispositivo visto da se stesso.
  Device get device => Device(
      id: deviceId, name: name, host: '127.0.0.1', port: port, token: token, secure: true, fingerprint: fingerprint);

  void _tell() {
    if (!_disposed) notifyListeners();
  }

  static String _newToken() {
    final r = Random.secure();
    return base64Url.encode([for (var i = 0; i < 32; i++) r.nextInt(256)]).replaceAll('=', '');
  }

  Future<void> load() async {
    _file = File('${(await host.folder()).path}/config.json');
    state = await host.state();
    if (await _file.exists()) {
      await _read();
    } else {
      await _write({
        'token': _newToken(), 'name': '${state['name'] ?? 'dispositivo'}', 'listen': ['0.0.0.0'], 'port': 8000,
        'tls': 'required', 'shared_dirs': await host.sharedByDefault(), 'writable_dirs': <String>[], 'max_upload_mb': 500,
        'format': 2,
      });
    }
    await refresh();
  }

  Future<void> _read() async => config = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;

  Future<void> _write(Map<String, dynamic> next) async {
    final text = const JsonEncoder.withIndent('  ').convert(next);
    if (Platform.isLinux) {
      await FileStorage(_file.path).write(text); // contiene il token: solo per l'utente
    } else {
      await _file.parent.create(recursive: true);
      final tmp = File('${_file.path}.app');
      await tmp.writeAsString(text, flush: true);
      await tmp.rename(_file.path);
    }
    config = next;
  }

  Future<void> _readFingerprint() async {
    try {
      final pem = await File('${_file.parent.path}/cert.pem').readAsString();
      final der = base64Decode(pem.split('\n').where((l) => !l.startsWith('-')).join().replaceAll(RegExp(r'\s'), ''));
      fingerprint = [for (final b in const DartSha256().hashSync(der).bytes) b.toRadixString(16).padLeft(2, '0')].join();
    } catch (_) {
      fingerprint = null; // l'agent lo crea al primo avvio
    }
  }

  static Future<Map<String, dynamic>?> _info(Device d) async {
    final client = agentClient((_, _) => [?d.fingerprint]);
    try {
      final r = await client.get(d.uri('/info'), headers: d.headers).timeout(const Duration(seconds: 3));
      return r.statusCode == 200 ? jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic> : null;
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  /// Rilegge permessi e stato. In fila con avvii e modifiche: non deve cancellarne l'esito.
  Future<void> refresh() => _queue(() async {
        state = await host.state();
        await _read(); // un modulo puo' essere stato acceso da un altro dispositivo
        networks = await addresses();
        await _readFingerprint();
        info = fingerprint == null ? null : await _probe(device);
        running = info != null
            ? Running.on
            : state['on'] == true
                ? Running.failed
                : Running.off;
        problem = running == Running.failed ? problem ?? await _reason() : null;
        _tell();
      });

  /// Le ultime righe scritte dall'agent.
  Future<String> log() async {
    try {
      final text = await File('${_file.parent.path}/agent.log').readAsString();
      return text.length > 6000 ? text.substring(text.length - 6000) : text;
    } catch (_) {
      return '';
    }
  }

  Future<String> _reason() async {
    // Ogni avvio comincia con "---". Se l'ultimo non dice ancora com'e' andato, vale quello prima.
    var last = 'Non risponde. Guarda il registro.';
    for (final run in (await log()).split('\n--- ').reversed.take(2)) {
      final why = run.split('\n').where((l) => l.startsWith('Non posso') || l.startsWith('Connessione cifrata non'));
      if (why.isNotEmpty) last = why.last;
      if (why.isNotEmpty || run.contains('In ascolto')) break;
    }
    if (!last.contains('occupata')) return last;
    return 'La porta $port è già occupata. ${host.words.busy}';
  }

  Future<void> _work = Future.value();

  /// Una cosa alla volta; un errore non blocca le successive.
  Future<void> _queue(Future<void> Function() job) => _work = _work.catchError((_) {}).then((_) => job());

  Future<void> start() => _queue(_start);
  Future<void> restart() => _queue(() => _start(again: true));

  Future<void> _start({bool again = false}) async {
    running = Running.starting;
    problem = null;
    _tell();
    try {
      if (again) await _halt();
      await host.start();
      await _answer();
    } finally {
      state = await host.state();
      running = info != null ? Running.on : Running.failed;
      if (info == null) problem = await _reason();
      _tell();
    }
  }

  Future<void> _answer() async {
    // Se la porta e' di un programma che non risponde, ogni controllo dura fino alla scadenza.
    final since = Stopwatch()..start();
    for (var i = 0; i < 40 && info == null && since.elapsed < const Duration(seconds: 16); i++) {
      await Future<void>.delayed(step);
      await _readFingerprint();
      if (fingerprint != null) info = await _probe(device);
    }
    if (info != null) await _feed();
  }

  /// Aspetta che la porta sia libera davvero: un riavvio troppo svelto la troverebbe occupata.
  Future<void> _halt() async {
    await host.stop();
    for (var i = 0; info != null && i < 20 && await _probe(device) != null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    info = null;
  }

  Future<void> stop() => _queue(() async {
        await _halt();
        running = Running.off;
        problem = null;
        state = await host.state();
        if (Phone.supported && await Phone.target() == deviceId) await Phone.clear();
        _tell();
      });

  /// Notifiche e lettore di questo telefono vanno all'agent che gira qui.
  Future<void> _feed() async {
    if (Phone.supported) await Phone.use(device);
  }

  Future<void> setAuto(bool v) async {
    await host.setAuto(v);
    state = await host.state();
    _tell();
  }

  Future<void> setEarly(bool v) async {
    await host.setEarly(v);
    state = await host.state();
    _tell();
  }

  /// Salva e, se e' acceso, riavvia: l'agent legge la configurazione solo alla partenza.
  Future<void> change(Map<String, dynamic> changes) => _queue(() async {
        await _read();
        await _write({...config, ...changes});
        _tell();
        if (state['on'] == true) await _start(again: true);
      });

  Future<void> newToken() => change({'token': _newToken()});

  /// Lancia [AgentError] se dentro ci sono le chiavi del dispositivo: la regola e' in config.py.
  Future<void> addFolder(String path) async {
    await host.manage(['check-folder', path]);
    final base = path.split(RegExp(r'[/\\]')).where((x) => x.isNotEmpty).lastOrNull ?? 'Cartella';
    var name = base;
    for (var i = 2; folders.containsKey(name); i++) {
      name = '$base $i';
    }
    return change({'shared_dirs': {...folders, name: path}});
  }

  Future<void> removeFolder(String name) => change({
        'shared_dirs': {...folders}..remove(name),
        'writable_dirs': [for (final x in writable) if (x != name) x],
      });

  Future<void> setWritable(String name, bool v) =>
      change({'writable_dirs': [for (final x in writable) if (x != name) x, if (v) name]});

  /// Anche da spento: li elenca lo stesso programma. Da acceso si sa anche chi non e' partito.
  Future<Catalog> catalog() async {
    final r = jsonDecode(await host.manage(['modules', '--json'])) as Map<String, dynamic>;
    final running = {for (final m in (info?['modules'] as List? ?? const []).whereType<Map>()) m['id']: m};
    return (
      modules: [
        for (final m in (r['modules'] as List).cast<Map<String, dynamic>>())
          m['state'] == 'on' && running[m['id']]?['state'] == 'error'
              ? {...m, 'state': 'error', 'error': running[m['id']]!['error']}
              : m
      ],
      profiles: {
        for (final e in (r['profiles'] as Map).entries)
          '${e.key}': (name: '${e.value['name']}', modules: [for (final x in e.value['modules'] as List) '$x'])
      },
      profile: '${r['profile']}',
    );
  }

  /// Le impostazioni di un modulo, che si cambiano solo da qui. L'agent acceso se ne accorge da solo.
  Future<Map<String, dynamic>> configure(String module, Map<String, Object?>? action) async {
    final r = jsonDecode(await host.manage(['settings', '--json=${jsonEncode(action)}', '--', module])) as Map<String, dynamic>;
    return action == null ? r['page'] as Map<String, dynamic> : r; // come /page e /do
  }

  /// Un comando che cambia i moduli. Se e' acceso si riavvia: i moduli si leggono alla partenza.
  Future<void> manage(List<String> args) => _queue(() async {
        await host.manage(args);
        await _read();
        _tell();
        if (state['on'] == true) await _start(again: true);
      });

  // Reti interne al PC (container e macchine virtuali): da fuori non portano qui.
  static final _virtual = RegExp(r'^(docker|br-|veth|virbr|vmnet|vboxnet)|vEthernet|VirtualBox|VMware');

  /// Indirizzi IPv4 di questo dispositivo, con il nome della rete.
  static Future<List<({String name, String address})>> addresses() async => [
        for (final n in await NetworkInterface.list(type: InternetAddressType.IPv4))
          if (!_virtual.hasMatch(n.name)) for (final a in n.addresses) (name: n.name, address: a.address)
      ];

  /// Contenuto del codice QR, lo stesso di pairing.py.
  String pairing(String address) => Uri(scheme: 'homelhub', host: 'add', queryParameters: {
        'host': address, 'port': '$port', 'token': token, 'name': name, 'fp': ?fingerprint,
      }).toString();

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
