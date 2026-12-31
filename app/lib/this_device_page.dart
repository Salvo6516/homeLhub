// "Questo dispositivo": tutto l'agent si gestisce da qui.
import 'dart:io';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';
import 'connection.dart';
import 'devices.dart';
import 'device_form.dart' show validatePort;
import 'local_agent.dart';
import 'look_page.dart';
import 'main.dart' show UpdateBanner;
import 'palette.dart';
import 'settings.dart';
import 'ui/icons.dart';
import 'ui/kit.dart';
import 'ui/theme.dart';

Future<void> _open(BuildContext context, Widget page) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

/// Alla prima apertura: a cosa serve l'app qui?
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
              Text('Come lo usi qui?', style: typed(27, color: p.ink)),
              const SizedBox(height: 6),
              const Text('Puoi cambiare idea quando vuoi, da «Questo dispositivo».'),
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

/// Cio' che serve a ogni pagina dell'agent.
mixin _AgentActions<T extends StatefulWidget> on State<T> {
  LocalAgent get agent;
  bool get busy => agent.running == Running.starting;

  Future<void> run(Future<void> Function() work) async {
    try {
      await work();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Operazione non riuscita: $e')));
    }
  }

  Future<void> share(bool on) => run(() async {
        if (!on) return agent.stop();
        if (agent.missing.any((n) => n.id == 'notices')) await agent.host.ask('notices');
        await agent.start();
      });
}

/// Rilegge lo stato all'apertura e al ritorno dalle impostazioni di sistema.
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
      Running.off => 'Non è condiviso.',
      Running.starting => 'Si sta accendendo…',
      Running.on => 'Condiviso con chi ha il codice.${a.host.words.on}',
      Running.failed => 'Non è partito. ${a.problem ?? ''}',
    };

bool _wanted(LocalAgent a) => a.running != Running.off && a.running != Running.unknown;

String _missing(LocalAgent a) => switch (a.missing.length) {
      0 => 'Tutti concessi',
      1 => 'Ne manca uno: ${a.missing.single.title}',
      final n => 'Ne mancano $n',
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

/// Schermata iniziale di "Solo agent": dice cosa fa questo dispositivo, il resto e' a un tocco.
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
                        const Align(alignment: Alignment.centerLeft, child: Tape('Solo agent')),
                        const SizedBox(height: 34),
                        Align(alignment: Alignment.centerLeft, child: Face(_mood(agent), size: 84, color: p.ink)),
                        const SizedBox(height: 26),
                        Text(agent.name, style: typed(27, color: p.ink)),
                        const SizedBox(height: 4),
                        Text(_status(agent)),
                        const SizedBox(height: 4),
                        const Text('Qui l\'app serve solo a questo: lo vedi e lo controlli dagli altri dispositivi.'),
                        const SizedBox(height: 18),
                        ToggleRow(
                            title: 'Condividi',
                            detail: agent.running == Running.on && agent.reachable.isNotEmpty
                                ? agent.reachable.join(', ')
                                : 'Spento, nessuno può entrare',
                            value: _wanted(agent),
                            onChanged: busy ? (_) {} : share),
                        if (agent.missing.isNotEmpty)
                          NavRow('Permessi', _missing(agent), () => _open(context, PermissionsPage(agent: agent))),
                        const SizedBox(height: 16),
                        FilledButton(
                            onPressed: () => _open(context, ConnectPage(agent: agent)),
                            child: const Text('Collega un dispositivo')),
                        const SizedBox(height: 10),
                        OutlinedButton(
                            onPressed: () => _open(
                                context, ThisDevicePage(agent: agent, settings: widget.settings, store: widget.store)),
                            child: const Text('Impostazioni')),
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
      builder: (c) => SimpleDialog(title: const Text('Come lo usi qui?'), children: [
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
    if (m == Mode.agent) Navigator.of(context).popUntil((r) => r.isFirst); // la sua schermata iniziale
    if (m == Mode.hub) await run(agent.stop);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([agent, widget.settings, widget.store]),
        builder: (context, _) {
          final p = context.pal, mode = widget.settings.mode ?? Mode.full;
          final listed = widget.store.devices.any((d) => d.token == agent.token);
          final on = agent.modules.where((m) => m.on).length;
          return Scaffold(
            appBar: AppBar(title: const Tape('Questo dispositivo')),
            body: ListView(padding: const EdgeInsets.fromLTRB(18, 12, 18, 40), children: [
              ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('Come lo usi qui: ${mode.title.toLowerCase()}'),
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
                if (agent.old case final old?) _OldAgent(old, busy ? null : () => run(agent.takeover)),
                ToggleRow(
                    title: 'Condividi',
                    detail: 'Chi ha il codice può vederlo e usarlo',
                    value: _wanted(agent),
                    onChanged: busy ? (_) {} : share),
                ToggleRow(
                    title: "Avvia all'accensione",
                    detail: agent.host.words.auto,
                    value: agent.auto,
                    onChanged: (v) => run(() => agent.setAuto(v))),
                if (agent.early case final early? when agent.auto)
                  ToggleRow(
                      title: 'Anche prima di entrare',
                      detail: 'Parte con il computer, senza aspettare che qualcuno acceda',
                      value: early,
                      onChanged: (v) => run(() => agent.setEarly(v))),
                if (agent.running == Running.on && !listed && mode == Mode.full)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: OutlinedButton(
                        onPressed: () => run(() => widget.store.put(agent.device)),
                        child: const Text('Mostralo anche nella mia casa')),
                  ),
                const SizedBox(height: 18),
                NavRow('Collegamento', 'Codice QR, rete, nome e porta', () => _open(context, ConnectPage(agent: agent))),
                NavRow('Cartelle', agent.folders.isEmpty ? 'Nessuna condivisa' : agent.folders.keys.join(', '),
                    () => _open(context, FoldersPage(agent: agent))),
                NavRow('Moduli', '$on accesi su ${agent.modules.length}', () => _open(context, ModulesPage(agent: agent))),
                if (agent.host.needs.isNotEmpty)
                  NavRow('Permessi', _missing(agent), () => _open(context, PermissionsPage(agent: agent))),
                NavRow('Registro', 'Cosa ha scritto l\'agent, se qualcosa non va', () => _open(context, LogPage(agent: agent))),
              ],
              // Negli altri modi sta nella schermata iniziale.
              if (mode == Mode.agent)
                NavRow('Aspetto', 'Colori e tema', () => _open(context, LookPage(settings: widget.settings))),
            ]),
          );
        },
      );
}

/// C'e' ancora l'agent installato a mano: si puo' passare a questo senza ricollegare nessuno.
class _OldAgent extends StatelessWidget {
  const _OldAgent(this.old, this.onTake);
  final ({String folder, bool active, int port}) old;
  final VoidCallback? onTake;

  @override
  Widget build(BuildContext context) {
    final p = context.pal, back = p.device(1), ink = p.on(back);
    return Container(
      margin: const EdgeInsets.only(top: 8, bottom: 12),
      padding: const EdgeInsets.all(18),
      color: back,
      child: DefaultTextStyle.merge(
        style: TextStyle(color: ink),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Qui c\'è già un agent', style: typed(20, color: ink)),
          const SizedBox(height: 6),
          Text('L\'hai installato a mano in ${old.folder}${old.active ? ' ed è acceso' : ''}. L\'app può prenderne il posto: '
              'tiene lo stesso codice e le stesse cartelle, quindi chi è già collegato non deve rifare nulla.'),
          const SizedBox(height: 14),
          FilledButton(onPressed: onTake, child: const Text('Passa a quello dell\'app')),
          if (old.active) ...[
            const SizedBox(height: 8),
            const Text('Per fermare quello di prima il sistema ti chiede l\'autorizzazione.'),
          ],
        ]),
      ),
    );
  }
}

class ModulesPage extends StatefulWidget {
  const ModulesPage({super.key, required this.agent});
  final LocalAgent agent;
  @override
  State<ModulesPage> createState() => _ModulesPageState();
}

class _ModulesPageState extends State<ModulesPage> with _AgentActions {
  @override
  LocalAgent get agent => widget.agent;
  @override
  Widget build(BuildContext context) => _Page('Moduli', agent, (_) => [
        const Text('Cosa possono vedere e usare gli altri dispositivi. Quelli spenti spariscono dalle loro app.'),
        const SizedBox(height: 10),
        for (final m in agent.modules)
          ToggleRow(
              title: m.name,
              detail: m.error ?? m.detail,
              value: m.on,
              onChanged: busy ? (_) {} : (v) => run(() => agent.setModule(m.id, v))),
      ]);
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
  Widget build(BuildContext context) => _Page('Permessi', agent, (_) => [
        Text(agent.missing.isEmpty ? 'Tutto concesso.' : 'Tocca quelli da concedere: poi te lo chiede il sistema.'),
        const SizedBox(height: 10),
        for (final n in agent.host.needs)
          ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(n.title),
              subtitle: Text(agent.has(n.id) ? 'Concesso' : n.why),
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
        : await getDirectoryPath(confirmButtonText: 'Condividi');
    if (path != null) await run(() => agent.addFolder(path));
  }

  @override
  Widget build(BuildContext context) => _Page('Cartelle', agent, (_) => [
        Text(agent.folders.isEmpty
            ? 'Nessuna cartella condivisa.'
            : 'L\'interruttore permette anche di caricare, rinominare ed eliminare.'),
        const SizedBox(height: 10),
        for (final e in agent.folders.entries)
          Row(children: [
            Expanded(
              child: ToggleRow(
                  title: e.key,
                  detail: '${agent.writable.contains(e.key) ? 'Si può modificare' : 'Sola lettura'}\n${e.value}',
                  value: agent.writable.contains(e.key),
                  onChanged: busy ? (_) {} : (v) => run(() => agent.setWritable(e.key, v))),
            ),
            IconButton(
                tooltip: 'Non condividere ${e.key}',
                onPressed: busy ? null : () => run(() => agent.removeFolder(e.key)),
                icon: const Px('trash')),
          ]),
        const SizedBox(height: 14),
        FilledButton(onPressed: busy ? null : _add, child: const Text('Aggiungi una cartella')),
      ]);
}

class _QrPainter extends CustomPainter {
  _QrPainter(String text) : image = QrImage(QrCode(payload: QrPayload.fromString(text)));
  final QrImage image;

  @override
  void paint(Canvas canvas, Size size) {
    // Sempre scuro su chiaro, qualunque sia la palette: altrimenti molte fotocamere non lo leggono.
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

/// Tutto cio' che serve per farsi trovare: codice QR, dati a mano, rete, nome, porta.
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

  String? get _portError => validatePort(_port.text) ?? (int.parse(_port.text) < 1024 ? 'Da 1024 in su' : null);
  bool get _changed => _name.text.trim() != agent.name || _port.text != '${agent.port}';

  Future<void> _renew() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Cambiare il codice?'),
        content: const Text('Chi è già collegato non potrà più entrare finché non gli dai il codice nuovo.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Annulla')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Cambia')),
        ],
      ),
    );
    if (yes == true) await run(agent.newToken);
  }

  List<Widget> _code(BuildContext context) {
    final all = agent.reachable, address = all.contains(_picked) ? _picked! : all.firstOrNull;
    if (agent.running == Running.starting) return const [Text('Si sta accendendo…')];
    if (agent.running != Running.on) {
      return [
        const Text('Il codice compare quando la condivisione è accesa.'),
        const SizedBox(height: 12),
        FilledButton(onPressed: () => share(true), child: const Text('Accendi')),
      ];
    }
    if (address == null) return const [Text('Questo dispositivo non è collegato a nessuna rete.')];
    Widget line(String label, String value, {Widget? trailing}) => ListTile(
        contentPadding: EdgeInsets.zero, title: Text(label), subtitle: SelectableText(value), trailing: trailing);
    return [
      const Text('Sull\'altro dispositivo apri HomeLhub, vai in Impostazioni > Modifica lista, aggiungi un dispositivo e inquadra il codice.'),
      const SizedBox(height: 14),
      if (all.length > 1) ...[
        const Text('L\'altro dispositivo mi trova a:'),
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
            label: 'Codice QR per collegarsi',
            child: AspectRatio(aspectRatio: 1, child: CustomPaint(painter: _QrPainter(agent.pairing(address)))),
          ),
        ),
      ),
      const SizedBox(height: 10),
      const Text('Dà accesso a questo dispositivo: non fotografarlo e non condividerlo.'),
      _heading(context, 'Senza fotocamera'),
      line('Indirizzo e porta', '$address, porta ${agent.port}'),
      line('Token', _shown ? agent.token : '••••••••',
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            TextButton(onPressed: () => setState(() => _shown = !_shown), child: Text(_shown ? 'Nascondi' : 'Mostra')),
            IconButton(
                tooltip: 'Copia il token',
                onPressed: () => Clipboard.setData(ClipboardData(text: agent.token)),
                icon: const Px('copy')),
          ])),
      if (agent.fingerprint != null)
        ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Impronta'),
            subtitle: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(prettyFingerprint(agent.fingerprint!), style: typed(17, color: context.pal.ink)))),
    ];
  }

  @override
  Widget build(BuildContext context) => _Page('Collegamento', agent, (context) => [
        ..._code(context),
        _heading(context, 'Da dove si può entrare'),
        Wrap(spacing: 8, runSpacing: 8, children: [
          ChoiceChip(
              label: const Text('Tutte le reti'),
              selected: agent.everywhere,
              onSelected: busy ? null : (_) => run(() => agent.change({'listen': ['0.0.0.0']}))),
          for (final a in {
            for (final n in agent.networks) n.address,
            ...agent.listen.where((x) => x != '0.0.0.0' && x != '127.0.0.1'),
          })
            ChoiceChip(
                label: Text('Solo $a'),
                selected: agent.listen.contains(a),
                // Anche 127.0.0.1: da li' l'app parla con l'agent.
                onSelected: busy ? null : (_) => run(() => agent.change({'listen': [a, '127.0.0.1']}))),
        ]),
        _heading(context, 'Nome e porta'),
        TextField(
            controller: _name, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Nome')),
        const SizedBox(height: 12),
        TextField(
            controller: _port,
            onChanged: (_) => setState(() {}),
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: 'Porta', errorText: _portError)),
        if (_changed)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: FilledButton(
                onPressed: busy || _portError != null || _name.text.trim().isEmpty
                    ? null
                    : () => run(() => agent.change({'name': _name.text.trim(), 'port': int.parse(_port.text)})),
                child: const Text('Salva')),
          ),
        _heading(context, 'Codice di accesso'),
        const Text('Cambialo se l\'ha visto chi non doveva.'),
        const SizedBox(height: 10),
        OutlinedButton(onPressed: busy ? null : _renew, child: const Text('Cambia codice')),
      ]);
}

/// Scelta di una cartella del telefono. Il selettore di Android non permette Download ne' la memoria intera.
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
      if (mounted) setState(() => _error = 'Non leggibile. Hai concesso l\'accesso ai file?');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Tape('Scegli una cartella')),
        body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(padding: const EdgeInsets.fromLTRB(18, 10, 18, 6), child: Text(_error ?? _path)),
          Expanded(
            child: ListView(children: [
              if (_path != widget.start)
                ListTile(
                    leading: const Px('up'),
                    title: const Text('Cartella superiore'),
                    onTap: () => _go(_path.substring(0, _path.lastIndexOf('/')))),
              for (final n in _names) ListTile(title: Text(n), onTap: () => _go('$_path/$n')),
            ]),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: FilledButton(
                  onPressed: _error == null ? () => Navigator.pop(context, _path) : null,
                  child: const Text('Condividi questa cartella')),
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
        appBar: AppBar(title: const Tape('Registro')),
        body: FutureBuilder(
          future: agent.log(),
          builder: (context, s) => SingleChildScrollView(
            reverse: true,
            padding: const EdgeInsets.all(18),
            child: SizedBox(width: double.infinity, child: SelectableText((s.data ?? '').isEmpty ? 'Ancora vuoto.' : s.data!)),
          ),
        ),
      );
}
