// The agent of this device: configuration, start and permissions.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:cryptography/dart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'appimage.dart';
import 'connection.dart';
import 'devices.dart';
import 'l10n.dart';
import 'phone.dart';
import 'storage.dart';

/// How the app is used on this device.
enum Mode {
  full('Full', 'You control the other devices and share this one.'),
  hub('Hub only', 'You control the others. This one is not shared.'),
  agent('Agent only', 'You just share this device.');

  const Mode(this._title, this._detail);
  final String _title, _detail;
  String get title => tr(_title);
  String get detail => tr(_detail);
}

/// A permission the agent needs.
class Need {
  const Need(this.id, this._title, this._why);
  final String id, _title, _why;
  String get title => tr(_title);
  String get why => tr(_why);
}

/// What changes from one system to another.
abstract interface class AgentHost {
  /// on, auto, name and, for each permission, whether it is granted.
  Future<Map<String, dynamic>> state();
  Future<void> start();
  Future<void> stop();
  Future<void> setAuto(bool v);
  Future<void> ask(String need);
  Future<Directory> folder();
  List<Need> get needs;
  Future<Map<String, String>> sharedByDefault();

  /// PCs only: starts before login.
  Future<void> setEarly(bool v);

  /// A homelhub_agent command (cli.py). Returns what it prints, or throws [AgentError] with the reason.
  Future<String> manage(List<String> args);

  /// When it starts again, what to do if the port is taken, what to know while it is on.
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
        Need('files', 'File access', 'To show the folders you choose below'),
        Need('listener', 'Notifications and player', 'To see notifications and music of this phone from elsewhere'),
        Need('battery', 'No battery saving', 'Otherwise Android stops sharing when the screen is off'),
        Need('notices', 'Sharing notice', 'The fixed notification that reminds you the phone is shared'),
      ];
  @override
  Future<Map<String, String>> sharedByDefault() async => const {'Download': '/storage/emulated/0/Download'};
  @override
  Future<void> setEarly(bool v) => throw UnsupportedError('PCs only');
  @override
  Future<String> manage(List<String> args) async {
    try {
      return await _channel.invokeMethod<String>('manage', jsonEncode(['--lang', language, ...args])) ?? '';
    } on PlatformException catch (e) {
      throw AgentError(e.message ?? e.code);
    }
  }
  @override
  get words => (
        auto: tr('Starts again by itself after a reboot'),
        busy: tr('Choose another one in Connection.'),
        on: '',
      );
}

/// Windows and Linux: the agent sits next to the app and is a separate process. Its service.py runs it.
class DesktopHost implements AgentHost {
  DesktopHost(this.python, this.source);
  final String python, source;

  /// null if it is not next to the app (development builds on Windows).
  static DesktopHost? find() {
    final here = File(Platform.resolvedExecutable).parent.path;
    final source = '$here${Platform.pathSeparator}agent';
    if (!Directory('$source${Platform.pathSeparator}homelhub_agent').existsSync()) return null;
    final python = Platform.isWindows
        ? '$here\\python\\pythonw.exe'
        : Platform.environment['HOMELHUB_PYTHON'] ?? (AppImage.here == null ? '/usr/bin/python3' : suitable('/usr/bin'));
    return python != null && File(python).existsSync() ? DesktopHost(python, source) : null;
  }

  /// An AppImage finds the Python of the system, whatever it is. The agent needs 3.10 or later.
  static String? suitable(String folder) {
    for (final name in ['python3', for (var i = 20; i >= 10; i--) 'python3.$i']) {
      if (!File('$folder/$name').existsSync()) continue;
      final r = Process.runSync('$folder/$name', ['-c', 'import sys; sys.exit(sys.version_info < (3, 10))']);
      if (r.exitCode == 0) return '$folder/$name';
    }
    return null;
  }

  Future<Map<String, dynamic>> _call(String command, [bool? value]) async =>
      jsonDecode(await _run(['service', command, if (value != null) value ? 'on' : 'off'])) as Map<String, dynamic>;

  Future<String> _run(List<String> args) async {
    args = ['--lang', language, ...args];
    final r = await Process.run(python, ['-X', 'utf8', '-m', 'homelhub_agent', ...args],
        workingDirectory: source, stdoutEncoding: utf8, stderrEncoding: utf8);
    if (r.exitCode == 0) return '${r.stdout}';
    final why = '${r.stderr}'.trim().split('\n').last;
    throw AgentError(why.isEmpty ? tr('code {n}', {'n': r.exitCode}) : why);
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
          const Need('firewall', 'Windows Firewall', 'Otherwise it may block the other devices. It needs the administrator'),
      ];
  @override
  Future<Map<String, String>> sharedByDefault() async =>
      downloads(await getDownloadsDirectory(), Platform.environment['HOME']);

  /// Where the Downloads folder is not set, Linux answers with the whole home: that is never shared by itself.
  static Map<String, String> downloads(Directory? dir, String? home) => {
        if (dir != null && dir.existsSync() && (home == null || dir.absolute.uri != Directory(home).absolute.uri))
          'Download': dir.path,
      };
  @override
  get words => (
        auto: tr('Starts again by itself when you log in'),
        busy: tr('Choose another one in Connection.'),
        on: tr(' It goes on with the window closed too.'),
      );
}

/// The installed modules and the ones that can be installed, with the profiles to start from.
typedef Catalog = ({List<Map<String, dynamic>> modules, Map<String, ({String name, List<String> modules})> profiles, String profile});

/// The reason written by the agent, to show as it is.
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

  /// null where the agent is not managed from the app.
  static LocalAgent? forPlatform() {
    final host = Platform.isAndroid ? const AndroidHost() : DesktopHost.find();
    return host == null ? null : LocalAgent(host);
  }

  final Duration step; // between one check and the next while it starts: 40 in all
  static const deviceId = 'questo';
  final AgentHost host;
  late final Future<Map<String, dynamic>?> Function(Device) _probe;
  Map<String, dynamic> config = {};
  Map<String, dynamic> state = {};
  Map<String, dynamic>? info; // the /info answer, if it is on
  List<({String name, String address})> networks = [];
  Running running = Running.unknown;
  String? problem;
  String? fingerprint;
  late File _file;
  bool _disposed = false;

  String get name => '${config['name'] ?? state['name'] ?? tr('this device')}';
  int get port => config['port'] is int ? config['port'] as int : 8000;
  String get token => '${config['token'] ?? ''}';
  bool get auto => state['auto'] == true;
  bool has(String need) => state[need] == true;
  List<String> get listen => [for (final x in config['listen'] as List? ?? const []) '$x'];
  bool get everywhere => listen.contains('0.0.0.0');
  Map<String, String> get folders =>
      {for (final e in (config['shared_dirs'] as Map? ?? const {}).entries) '${e.key}': '${e.value}'};
  List<String> get writable => [for (final x in config['writable_dirs'] as List? ?? const []) '$x'];

  /// Where the others find it.
  List<String> get reachable => everywhere
      ? [for (final n in networks) n.address]
      : [for (final a in listen) if (a != '127.0.0.1') a];
  bool get remoteInstall => config['remote_install'] == true;

  /// Never shared: first choose what.
  bool get fresh => config['format'] != null && config['modules'] == null;
  List<Need> get missing => [for (final n in host.needs) if (!has(n.id)) n];

  /// Active before the user logs in? null where it cannot be chosen.
  bool? get early => state['linger'] as bool?;

  /// The app was updated but the previous code is still running.
  bool get outdated => info != null && state['build'] != null && info!['build'] != state['build'];

  /// This device as seen by itself.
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
        'token': _newToken(), 'name': '${state['name'] ?? 'device'}', 'listen': ['0.0.0.0'], 'port': 8000,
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
      await FileStorage(_file.path).write(text); // it contains the token: for the user only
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
      fingerprint = null; // the agent creates it at the first start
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

  /// Reads permissions and state again. In line with starts and changes: it must not erase their outcome.
  Future<void> refresh() => _queue(() async {
        state = await host.state();
        await _read(); // a module may have been turned on from another device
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

  /// The last lines written by the agent.
  Future<String> log() async {
    try {
      final text = await File('${_file.parent.path}/agent.log').readAsString();
      return text.length > 6000 ? text.substring(text.length - 6000) : text;
    } catch (_) {
      return '';
    }
  }

  Future<String> _reason() async {
    // Every start begins with "---". If the last one does not say yet how it went, the one before counts.
    var last = tr('It does not answer. Look at the log.');
    for (final run in (await log()).split('\n--- ').reversed.take(2)) {
      final why = run.split('\n').where((l) => l.startsWith('Cannot listen') || l.startsWith('Encrypted connection not'));
      if (why.isNotEmpty) last = why.last;
      if (why.isNotEmpty || run.contains('Listening on')) break;
    }
    if (!last.contains('already in use')) return last;
    return tr('Port {port} is already taken. {advice}', {'port': port, 'advice': host.words.busy});
  }

  Future<void> _work = Future.value();

  /// One thing at a time; an error does not block the next ones.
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
    // If the port belongs to a program that does not answer, every check lasts until the timeout.
    final since = Stopwatch()..start();
    for (var i = 0; i < 40 && info == null && since.elapsed < const Duration(seconds: 16); i++) {
      await Future<void>.delayed(step);
      await _readFingerprint();
      if (fingerprint != null) info = await _probe(device);
    }
    if (info != null) await _feed();
  }

  /// Waits until the port is really free: a restart that is too quick would find it taken.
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

  /// Notifications and player of this phone go to the agent running here.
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

  /// Saves and, if it is on, restarts: the agent reads the configuration only when it starts.
  Future<void> change(Map<String, dynamic> changes) => _queue(() async {
        await _read();
        await _write({...config, ...changes});
        _tell();
        if (state['on'] == true) await _start(again: true);
      });

  Future<void> newToken() => change({'token': _newToken()});

  /// Throws [AgentError] if the keys of the device are inside: the rule is in config.py.
  Future<void> addFolder(String path) async {
    await host.manage(['check-folder', path]);
    final base = path.split(RegExp(r'[/\\]')).where((x) => x.isNotEmpty).lastOrNull ?? tr('Folder');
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

  /// Even when off: the same program lists them. When on, we also know which ones did not start.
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

  /// The settings of a module, which can be changed only from here. A running agent notices by itself.
  Future<Map<String, dynamic>> configure(String module, Map<String, Object?>? action) async {
    final r = jsonDecode(await host.manage(['settings', '--json=${jsonEncode(action)}', '--', module])) as Map<String, dynamic>;
    return action == null ? r['page'] as Map<String, dynamic> : r; // like /page and /do
  }

  /// A command that changes the modules. If it is on it restarts: modules are read at the start.
  Future<void> manage(List<String> args) => _queue(() async {
        await host.manage(args);
        await _read();
        _tell();
        if (state['on'] == true) await _start(again: true);
      });

  // Networks internal to the PC (containers and virtual machines): from outside they do not lead here.
  static final _virtual = RegExp(r'^(docker|br-|veth|virbr|vmnet|vboxnet)|vEthernet|VirtualBox|VMware');

  /// IPv4 addresses of this device, with the name of the network.
  static Future<List<({String name, String address})>> addresses() async => [
        for (final n in await NetworkInterface.list(type: InternetAddressType.IPv4))
          if (!_virtual.hasMatch(n.name)) for (final a in n.addresses) (name: n.name, address: a.address)
      ];

  /// Content of the QR code, the same as pairing.py.
  String pairing(String address) => Uri(scheme: 'homelhub', host: 'add', queryParameters: {
        'host': address, 'port': '$port', 'token': token, 'name': name, 'fp': ?fingerprint,
      }).toString();

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
