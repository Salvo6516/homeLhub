// "This device": the whole agent is managed from here.
import 'dart:io';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';
import 'appimage.dart';
import 'connection.dart';
import 'devices.dart';
import 'device_form.dart' show validatePort;
import 'l10n.dart';
import 'local_agent.dart';
import 'look_page.dart';
import 'main.dart' show UpdateBanner;
import 'marketplace.dart';
import 'palette.dart';
import 'settings.dart';
import 'ui/icons.dart';
import 'ui/face.dart';
import 'ui/kit.dart';
import 'ui/theme.dart';

Future<void> _open(BuildContext context, Widget page) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

/// At the first opening: what is the app for here?
class ModePage extends StatelessWidget {
  const ModePage({super.key, required this.onChoose});
  final ValueChanged<Mode> onChoose;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(20), children: [
              Align(alignment: Alignment.centerLeft, child: Face(Mood.awake, size: 64, color: p.ink)),
              const SizedBox(height: 22),
              Text(tr('How do you use it here?'), style: typed(27, color: p.ink)),
              const SizedBox(height: 6),
              Text(tr('You can change your mind at any time, from “This device”.')),
              const SizedBox(height: 18),
              for (final (i, m) in Mode.values.indexed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Material(
                    color: p.device(i),
                    child: InkWell(
                      onTap: () => onChoose(m),
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(m.title, style: typed(22, color: p.on(p.device(i)))),
                          const SizedBox(height: 4),
                          Text(m.detail, style: TextStyle(color: p.on(p.device(i)))),
                        ]),
                      ),
                    ),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// What every page of the agent needs.
mixin _AgentActions<T extends StatefulWidget> on State<T> {
  LocalAgent get agent;
  bool get busy => agent.running == Running.starting;

  Future<void> run(Future<void> Function() work) async {
    try {
      await work();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Something went wrong: {e}', {'e': e}))));
    }
  }

  Future<void> share(bool on) => run(() async {
        if (!on) return agent.stop();
        if (agent.fresh) {
          final ready = await Navigator.of(context).push(MaterialPageRoute<bool>(builder: (_) => ProfilePage(agent: agent)));
          if (ready != true) return;
        }
        if (agent.missing.any((n) => n.id == 'notices')) await agent.host.ask('notices');
        await agent.start();
      });
}

/// Reads the state again when opened and when coming back from the system settings.
mixin _AgentWatch<T extends StatefulWidget> on _AgentActions<T> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => run(agent.refresh));
    run(agent.refresh);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }
}

Mood _mood(LocalAgent a) => switch (a.running) {
      Running.on => Mood.awake,
      Running.starting => Mood.waiting,
      Running.failed => Mood.unsure,
      _ => Mood.asleep,
    };

String _status(LocalAgent a) => switch (a.running) {
      Running.unknown => '',
      Running.off => tr('It is not shared.'),
      Running.starting => tr('Starting…'),
      Running.on => tr('Shared with whoever has the code.{more}', {'more': a.host.words.on}),
      Running.failed => tr('It did not start. {why}', {'why': a.problem ?? ''}),
    };

bool _wanted(LocalAgent a) => a.running != Running.off && a.running != Running.unknown;

String _missing(LocalAgent a) => switch (a.missing.length) {
      0 => tr('All granted'),
      1 => tr('One is missing: {title}', {'title': a.missing.single.title}),
      final n => tr('{n} are missing', {'n': n}),
    };

class _Page extends StatelessWidget {
  const _Page(this.title, this.agent, this.children);
  final String title;
  final LocalAgent agent;
  final List<Widget> Function(BuildContext) children;
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Tape(title)),
        body: ListenableBuilder(
          listenable: agent,
          builder: (context, _) =>
              ListView(padding: const EdgeInsets.fromLTRB(18, 12, 18, 40), children: children(context)),
        ),
      );
}

Widget _heading(BuildContext context, String title) => Padding(
      padding: const EdgeInsets.only(top: 28, bottom: 8),
      child: Semantics(header: true, child: Text(title, style: typed(21, color: context.pal.ink))),
    );

/// Home screen of "Agent only": it says what this device does, the rest is one tap away.
class AgentHome extends StatefulWidget {
  const AgentHome({super.key, required this.agent, required this.settings, required this.store});
  final LocalAgent agent;
  final Settings settings;
  final DeviceStore store;
  @override
  State<AgentHome> createState() => _AgentHomeState();
}

class _AgentHomeState extends State<AgentHome> with _AgentActions, _AgentWatch {
  @override
  LocalAgent get agent => widget.agent;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Column(children: [
            const UpdateBanner(),
            Expanded(
              child: ListenableBuilder(
                listenable: agent,
                builder: (context, _) {
                  final p = context.pal;
                  return Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 520),
                      child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(22), children: [
                        Align(alignment: Alignment.centerLeft, child: Tape(tr('Agent only'))),
                        const SizedBox(height: 34),
                        Align(alignment: Alignment.centerLeft, child: Face(_mood(agent), size: 84, color: p.ink)),
                        const SizedBox(height: 26),
                        Text(agent.name, style: typed(27, color: p.ink)),
                        const SizedBox(height: 4),
                        Text(_status(agent)),
                        const SizedBox(height: 4),
                        Text(tr('Here the app is only for this: you see and control it from the other devices.')),
                        const SizedBox(height: 18),
                        ToggleRow(
                            title: tr('Share'),
                            detail: agent.running == Running.on && agent.reachable.isNotEmpty
                                ? agent.reachable.join(', ')
                                : tr('Off, nobody can get in'),
                            value: _wanted(agent),
                            onChanged: busy ? (_) {} : share),
                        if (agent.missing.isNotEmpty)
                          NavRow(tr('Permissions'), _missing(agent), () => _open(context, PermissionsPage(agent: agent))),
                        const SizedBox(height: 16),
                        FilledButton(
                            onPressed: () => _open(context, ConnectPage(agent: agent)),
                            child: Text(tr('Connect a device'))),
                        const SizedBox(height: 10),
                        OutlinedButton(
                            onPressed: () => _open(
                                context, ThisDevicePage(agent: agent, settings: widget.settings, store: widget.store)),
                            child: Text(tr('Settings'))),
                      ]),
                    ),
                  );
                },
              ),
            ),
          ]),
        ),
      );
}

class ThisDevicePage extends StatefulWidget {
  const ThisDevicePage({super.key, required this.agent, required this.settings, required this.store});
  final LocalAgent agent;
  final Settings settings;
  final DeviceStore store;
  @override
  State<ThisDevicePage> createState() => _ThisDevicePageState();
}

class _ThisDevicePageState extends State<ThisDevicePage> with _AgentActions, _AgentWatch {
  @override
  LocalAgent get agent => widget.agent;

  Future<void> _chooseMode() async {
    final now = widget.settings.mode;
    final m = await showDialog<Mode>(
      context: context,
      builder: (c) => SimpleDialog(title: Text(tr('How do you use it here?')), children: [
        for (final m in Mode.values)
          ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
              title: Text(m.title),
              subtitle: Text(m.detail),
              selected: m == now,
              trailing: m == now ? const Px('check') : null,
              onTap: () => Navigator.pop(c, m)),
      ]),
    );
    if (m == null || m == now || !mounted) return;
    widget.settings.use(m);
    if (m == Mode.agent) Navigator.of(context).popUntil((r) => r.isFirst); // its home screen
    if (m == Mode.hub) await run(agent.stop);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([agent, widget.settings, widget.store]),
        builder: (context, _) {
          final p = context.pal, mode = widget.settings.mode ?? Mode.full;
          final listed = widget.store.devices.any((d) => d.token == agent.token);
          return Scaffold(
            appBar: AppBar(title: Tape(tr('This device'))),
            body: ListView(padding: const EdgeInsets.fromLTRB(18, 12, 18, 40), children: [
              ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('How you use it here: {mode}', {'mode': mode.title.toLowerCase()})),
                  subtitle: Text(mode.detail),
                  trailing: const Px('down'),
                  onTap: _chooseMode),
              if (mode != Mode.hub) ...[
                const SizedBox(height: 18),
                Row(children: [
                  Face(_mood(agent), size: 48, color: p.ink),
                  const SizedBox(width: 20),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(agent.name, style: typed(22, color: p.ink)),
                      Text(_status(agent)),
                    ]),
                  ),
                ]),
                const SizedBox(height: 12),
                ToggleRow(
                    title: tr('Share'),
                    detail: tr('Whoever has the code can see and use it'),
                    value: _wanted(agent),
                    onChanged: busy ? (_) {} : share),
                ToggleRow(
                    title: tr('Start at power on'),
                    detail: agent.host.words.auto,
                    value: agent.auto,
                    onChanged: (v) => run(() => agent.setAuto(v))),
                if (agent.early case final early? when agent.auto)
                  ToggleRow(
                      title: tr('Even before login'),
                      detail: tr('Starts with the computer, without waiting for someone to log in'),
                      value: early,
                      onChanged: (v) => run(() => agent.setEarly(v))),
                if (agent.running == Running.on && !listed && mode == Mode.full)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: OutlinedButton(
                        onPressed: () => run(() => widget.store.put(agent.device)),
                        child: Text(tr('Show it in my home too'))),
                  ),
                const SizedBox(height: 18),
                NavRow(tr('Connection'), tr('QR code, network, name and port'), () => _open(context, ConnectPage(agent: agent))),
                NavRow(tr('Folders'), agent.folders.isEmpty ? tr('None shared') : agent.folders.keys.join(', '),
                    () => _open(context, FoldersPage(agent: agent))),
                NavRow(tr('Modules'), tr('What whoever connects can see and do'), () => _open(context, ModulesPage(agent: agent))),
                if (agent.host.needs.isNotEmpty)
                  NavRow(tr('Permissions'), _missing(agent), () => _open(context, PermissionsPage(agent: agent))),
                NavRow(tr('Log'), tr('What the agent wrote, if something is wrong'), () => _open(context, LogPage(agent: agent))),
              ],
              ?MenuRow.here(),
              // In the other modes it is in the home screen.
              if (mode == Mode.agent) ...[
                NavRow(tr('Look'), tr('Colors and theme'), () => _open(context, LookPage(settings: widget.settings))),
                LanguageRow(widget.settings),
              ],
            ]),
          );
        },
      );
}

/// Only from an AppImage: whoever installs the app in another way finds it in the menu already.
class MenuRow extends StatefulWidget {
  const MenuRow(this.image, {super.key});
  final AppImage image;
  static Widget? here() => switch (AppImage.here) { final image? => MenuRow(image), null => null };
  @override
  State<MenuRow> createState() => _MenuRowState();
}

class _MenuRowState extends State<MenuRow> {
  late bool _there = widget.image.inMenu;

  void _set(bool v) {
    try {
      v ? widget.image.add() : widget.image.remove();
    } on FileSystemException catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${e.osError?.message ?? e.message}: ${e.path}')));
    }
    setState(() => _there = widget.image.inMenu);
  }

  @override
  Widget build(BuildContext context) => ToggleRow(
      title: tr('In the applications menu'),
      detail: tr('Opens this file: if you move it, open it once from its new place'),
      value: _there,
      onChanged: _set);
}

class PermissionsPage extends StatefulWidget {
  const PermissionsPage({super.key, required this.agent});
  final LocalAgent agent;
  @override
  State<PermissionsPage> createState() => _PermissionsPageState();
}

class _PermissionsPageState extends State<PermissionsPage> with _AgentActions {
  @override
  LocalAgent get agent => widget.agent;
  @override
  Widget build(BuildContext context) => _Page(tr('Permissions'), agent, (_) => [
        Text(agent.missing.isEmpty ? tr('Everything granted.') : tr('Tap the ones to grant: then the system asks you.')),
        const SizedBox(height: 10),
        for (final n in agent.host.needs)
          ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(n.title),
              subtitle: Text(agent.has(n.id) ? tr('Granted') : n.why),
              trailing: Px(agent.has(n.id) ? 'check' : 'open'),
              onTap: agent.has(n.id)
                  ? null
                  : () => run(() async {
                        await agent.host.ask(n.id);
                        await agent.refresh();
                      })),
      ]);
}

class FoldersPage extends StatefulWidget {
  const FoldersPage({super.key, required this.agent});
  final LocalAgent agent;
  @override
  State<FoldersPage> createState() => _FoldersPageState();
}

class _FoldersPageState extends State<FoldersPage> with _AgentActions {
  @override
  LocalAgent get agent => widget.agent;

  Future<void> _add() async {
    final path = Platform.isAndroid
        ? await Navigator.of(context).push(MaterialPageRoute<String>(builder: (_) => const FolderPage()))
        : await getDirectoryPath(confirmButtonText: tr('Share'));
    if (path != null) await run(() => agent.addFolder(path));
  }

  @override
  Widget build(BuildContext context) => _Page(tr('Folders'), agent, (_) => [
        Text(agent.folders.isEmpty
            ? tr('No shared folder.')
            : tr('The switch also allows uploading, renaming and deleting.')),
        const SizedBox(height: 10),
        for (final e in agent.folders.entries)
          Row(children: [
            Expanded(
              child: ToggleRow(
                  title: e.key,
                  detail: '${agent.writable.contains(e.key) ? tr('Can be changed') : tr('Read-only')}\n${e.value}',
                  value: agent.writable.contains(e.key),
                  onChanged: busy ? (_) {} : (v) => run(() => agent.setWritable(e.key, v))),
            ),
            IconButton(
                tooltip: tr('Stop sharing {name}', {'name': e.key}),
                onPressed: busy ? null : () => run(() => agent.removeFolder(e.key)),
                icon: const Px('trash')),
          ]),
        const SizedBox(height: 14),
        FilledButton(onPressed: busy ? null : _add, child: Text(tr('Add a folder'))),
      ]);
}

class _QrPainter extends CustomPainter {
  _QrPainter(String text) : image = QrImage(QrCode(payload: QrPayload.fromString(text)));
  final QrImage image;

  @override
  void paint(Canvas canvas, Size size) {
    // Always dark on light, whatever the palette: otherwise many cameras cannot read it.
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xffffffff));
    final n = image.moduleCount, cell = size.width / (n + 8);
    final ink = Paint()
      ..color = const Color(0xff000000)
      ..isAntiAlias = false;
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        if (image.isDark(y, x)) canvas.drawRect(Rect.fromLTWH((x + 4) * cell, (y + 4) * cell, cell + .3, cell + .3), ink);
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.image != image;
}

/// Everything needed to be found: QR code, data to type by hand, network, name, port.
class ConnectPage extends StatefulWidget {
  const ConnectPage({super.key, required this.agent});
  final LocalAgent agent;
  @override
  State<ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends State<ConnectPage> with _AgentActions {
  @override
  LocalAgent get agent => widget.agent;
  late final _name = TextEditingController(text: agent.name);
  late final _port = TextEditingController(text: '${agent.port}');
  String? _picked;
  bool _shown = false;

  @override
  void dispose() {
    _name.dispose();
    _port.dispose();
    super.dispose();
  }

  String? get _portError => validatePort(_port.text) ?? (int.parse(_port.text) < 1024 ? tr('From 1024 up') : null);
  bool get _changed => _name.text.trim() != agent.name || _port.text != '${agent.port}';

  Future<void> _renew() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Change the code?')),
        content: Text(tr('Whoever is already connected will not get in until you give them the new code.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
          TextButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Change'))),
        ],
      ),
    );
    if (yes == true) await run(agent.newToken);
  }

  List<Widget> _code(BuildContext context) {
    final all = agent.reachable, address = all.contains(_picked) ? _picked! : all.firstOrNull;
    if (agent.running == Running.starting) return [Text(tr('Starting…'))];
    if (agent.running != Running.on) {
      return [
        Text(tr('The code appears when sharing is on.')),
        const SizedBox(height: 12),
        FilledButton(onPressed: () => share(true), child: Text(tr('Turn on'))),
      ];
    }
    if (address == null) return [Text(tr('This device is not connected to any network.'))];
    Widget line(String label, String value, {Widget? trailing}) => ListTile(
        contentPadding: EdgeInsets.zero, title: Text(label), subtitle: SelectableText(value), trailing: trailing);
    return [
      Text(tr('On the other device open HomeLhub, go to Settings > Edit list, add a device and scan the code.')),
      const SizedBox(height: 14),
      if (all.length > 1) ...[
        Text(tr('The other device finds me at:')),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final x in all)
            ChoiceChip(label: Text(x), selected: x == address, onSelected: (_) => setState(() => _picked = x)),
        ]),
        const SizedBox(height: 16),
      ],
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 340),
          child: Semantics(
            label: tr('QR code to connect'),
            child: AspectRatio(aspectRatio: 1, child: CustomPaint(painter: _QrPainter(agent.pairing(address)))),
          ),
        ),
      ),
      const SizedBox(height: 10),
      Text(tr('It gives access to this device: do not photograph it and do not share it.')),
      _heading(context, tr('Without a camera')),
      line(tr('Address and port'), tr('{address}, port {port}', {'address': address, 'port': agent.port})),
      line(tr('Token'), _shown ? agent.token : '••••••••',
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            TextButton(onPressed: () => setState(() => _shown = !_shown), child: Text(_shown ? tr('Hide') : tr('Show'))),
            IconButton(
                tooltip: tr('Copy the token'),
                onPressed: () => Clipboard.setData(ClipboardData(text: agent.token)),
                icon: const Px('copy')),
          ])),
      if (agent.fingerprint != null)
        ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Fingerprint')),
            subtitle: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(prettyFingerprint(agent.fingerprint!), style: typed(17, color: context.pal.ink)))),
    ];
  }

  @override
  Widget build(BuildContext context) => _Page(tr('Connection'), agent, (context) => [
        ..._code(context),
        _heading(context, tr('Where others can get in from')),
        Wrap(spacing: 8, runSpacing: 8, children: [
          ChoiceChip(
              label: Text(tr('All networks')),
              selected: agent.everywhere,
              onSelected: busy ? null : (_) => run(() => agent.change({'listen': ['0.0.0.0']}))),
          for (final a in {
            for (final n in agent.networks) n.address,
            ...agent.listen.where((x) => x != '0.0.0.0' && x != '127.0.0.1'),
          })
            ChoiceChip(
                label: Text(tr('Only {address}', {'address': a})),
                selected: agent.listen.contains(a),
                // 127.0.0.1 too: that is how the app talks to the agent.
                onSelected: busy ? null : (_) => run(() => agent.change({'listen': [a, '127.0.0.1']}))),
        ]),
        _heading(context, tr('Name and port')),
        TextField(
            controller: _name, onChanged: (_) => setState(() {}), decoration: InputDecoration(labelText: tr('Name'))),
        const SizedBox(height: 12),
        TextField(
            controller: _port,
            onChanged: (_) => setState(() {}),
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: tr('Port'), errorText: _portError)),
        if (_changed)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: FilledButton(
                onPressed: busy || _portError != null || _name.text.trim().isEmpty
                    ? null
                    : () => run(() => agent.change({'name': _name.text.trim(), 'port': int.parse(_port.text)})),
                child: Text(tr('Save'))),
          ),
        _heading(context, tr('Access code')),
        Text(tr('Change it if someone saw it who should not have.')),
        const SizedBox(height: 10),
        OutlinedButton(onPressed: busy ? null : _renew, child: Text(tr('Change code'))),
      ]);
}

/// Choosing a folder of the phone. The Android picker does not allow Downloads or the whole storage.
class FolderPage extends StatefulWidget {
  const FolderPage({super.key, this.start = '/storage/emulated/0'});
  final String start;
  @override
  State<FolderPage> createState() => _FolderPageState();
}

class _FolderPageState extends State<FolderPage> {
  late String _path = widget.start;
  List<String> _names = [];
  String? _error;

  @override
  void initState() {
    super.initState();
    _go(widget.start);
  }

  Future<void> _go(String path) async {
    try {
      final names = [
        await for (final e in Directory(path).list(followLinks: false))
          if (e is Directory) e.path.split('/').last
      ]
        ..removeWhere((n) => n.startsWith('.'))
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      if (!mounted) return;
      setState(() {
        _path = path;
        _names = names;
        _error = null;
      });
    } catch (_) {
      if (mounted) setState(() => _error = tr('It cannot be read. Did you grant file access?'));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Tape(tr('Choose a folder'))),
        body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(padding: const EdgeInsets.fromLTRB(18, 10, 18, 6), child: Text(_error ?? _path)),
          Expanded(
            child: ListView(children: [
              if (_path != widget.start)
                ListTile(
                    leading: const Px('up'),
                    title: Text(tr('Parent folder')),
                    onTap: () => _go(_path.substring(0, _path.lastIndexOf('/')))),
              for (final n in _names) ListTile(title: Text(n), onTap: () => _go('$_path/$n')),
            ]),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: FilledButton(
                  onPressed: _error == null ? () => Navigator.pop(context, _path) : null,
                  child: Text(tr('Share this folder'))),
            ),
          ),
        ]),
      );
}

class LogPage extends StatelessWidget {
  const LogPage({super.key, required this.agent});
  final LocalAgent agent;
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Tape(tr('Log'))),
        body: FutureBuilder(
          future: agent.log(),
          builder: (context, s) => SingleChildScrollView(
            reverse: true,
            padding: const EdgeInsets.all(18),
            child: SizedBox(width: double.infinity, child: SelectableText((s.data ?? '').isEmpty ? tr('Still empty.') : s.data!)),
          ),
        ),
      );
}
