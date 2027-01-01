// Installed modules and Marketplace: the same page for this device and for the others.
import 'dart:io';
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'devices.dart';
import 'file_tools.dart' show confirm;
import 'l10n.dart';
import 'local_agent.dart';
import 'module_page.dart';
import 'palette.dart';
import 'ui/icons.dart';
import 'ui/kit.dart';
import 'ui/theme.dart';

/// A module as the agent describes it (Module.describe in loader.py).
class ModuleInfo {
  ModuleInfo(this.j);
  final Map j;
  String _s(String k) => '${j[k] ?? ''}';
  List<String> _l(String k) => [for (final x in j[k] is List ? j[k] as List : const []) '$x'];

  String get id => _s('id');
  String get name => _s('name');
  String get description => _s('description');
  String get details => _s('details');
  String get version => _s('version');
  String get category => _s('category').isEmpty ? tr('Other') : _s('category');
  String get author => _s('author').isNotEmpty ? _s('author') : custom ? tr('unknown author') : 'HomeLhub';
  List<String> get can => _l('can');
  List<String> get needs => _l('needs');
  List<String> get systems => _l('systems');
  bool get installed => j['installed'] == true;
  bool get custom => j['custom'] == true; // it does not come from the catalog, or it was modified
  bool get settings => j['settings'] == true; // it has something that is decided only on the device
  bool get hasData => j['data'] == true;
  bool get hasPage => j['page'] is List || j['page'] == true;
  String get state => _s('state');
  bool get on => state == 'on' || state == 'error'; // in error: on, but it does not start
  String? get error => j['error'] as String?;
  String? get why => j['why'] as String?; // why it does not work here

  String get word => !installed
      ? ''
      : switch (state) { 'on' => tr('on'), 'error' => tr('error'), 'unsupported' => tr('not suitable'), _ => tr('off') };

  bool matches(String query) {
    final text = '$name $description $details $category'.toLowerCase();
    return query.toLowerCase().split(' ').every(text.contains);
  }
}

typedef Listing = ({List<ModuleInfo> modules, bool remoteInstall});

/// Lists the modules and runs the commands: on, off, install, uninstall.
abstract interface class ModuleSource {
  String get name;
  bool get local;
  Future<Listing> list();
  Future<Listing> act(String id, String action, {bool data = false});
}

Listing _listing(Map<String, dynamic> r, {bool? remote}) => (
      modules: [for (final m in (r['modules'] as List? ?? const []).whereType<Map>()) ModuleInfo(m)],
      remoteInstall: remote ?? r['remote_install'] == true
    );

/// Another device, or this one seen from its own home.
class RemoteModules implements ModuleSource {
  RemoteModules(this.store, this.device);
  final DeviceStore store;
  final Device device;
  @override
  String get name => device.name;
  @override
  bool get local => false;

  @override
  Future<Listing> list() async => _listing(await store.request(device, '/modules'));

  @override
  Future<Listing> act(String id, String action, {bool data = false}) async {
    final r = await store.request(device, '/modules',
        post: true, body: {'id': id, 'action': action, 'data': data}, timeout: const Duration(seconds: 20));
    await store.learn(device, r);
    return _listing(r);
  }
}

class LocalModules implements ModuleSource {
  LocalModules(this.agent);
  final LocalAgent agent;
  @override
  String get name => agent.name;
  @override
  bool get local => true;
  @override
  Future<Listing> list() async => _listing({'modules': (await agent.catalog()).modules}, remote: agent.remoteInstall);

  @override
  Future<Listing> act(String id, String action, {bool data = false}) async {
    await agent.manage([
      switch (action) { 'on' => 'enable', 'off' => 'disable', 'uninstall' => 'remove', _ => action },
      if (data) '--data',
      '--',
      id,
    ]);
    return list();
  }
}

String get _warning => tr(
    'It is a program: it can read and change everything you can on this device. Turn it on only if you know '
    'where it comes from.');

class ModulesView extends StatefulWidget {
  const ModulesView({super.key, required this.source, this.onOpen, this.onSettings, this.top, this.bottom});
  final ModuleSource source;
  final void Function(String id)? onOpen;
  final void Function(ModuleInfo m)? onSettings;
  final Widget? top; // above the two tabs
  final Widget? bottom; // below the installed ones
  @override
  State<ModulesView> createState() => ModulesViewState();
}

class ModulesViewState extends State<ModulesView> {
  Listing? _all;
  String? _error;
  bool _busy = false, _market = false;
  String _query = '';
  String? _category, _picked;
  final _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    reload();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> reload() => _ask(widget.source.list);

  /// A failed command is reported at the bottom and leaves the list as it is.
  Future<bool> _ask(Future<Listing> Function() request) async {
    if (_busy) return false;
    setState(() => _busy = true);
    String? wrong;
    try {
      _all = await request();
      _error = null;
    } catch (e) {
      wrong = '$e';
    }
    if (!mounted) return false;
    setState(() {
      _busy = false;
      if (_all == null) _error = wrong;
    });
    if (wrong != null && _all != null) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(wrong)));
    }
    return wrong == null;
  }

  Future<void> _act(ModuleInfo m, String action) async {
    final name = widget.source.name;
    var data = false;
    if (action == 'on' && m.custom && !await confirm(context, tr('Turn on {name}?', {'name': m.name}), _warning, tr('Turn on'))) return;
    if (!mounted) return;
    if (action == 'off' && !widget.source.local &&
        !await confirm(context, tr('Turn off {name}?', {'name': m.name}), tr('It disappears for everyone who uses {name}.', {'name': name}), tr('Turn off'))) {
      return;
    }
    if (action == 'uninstall') {
      if (!mounted) return;
      final answer = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(tr('Uninstall {name}?', {'name': m.name})),
          content: Text([
            tr('It disappears for everyone who uses {name}.', {'name': name}),
            if (m.hasData) tr('The data it saved can stay, if you think you will reinstall it.'),
            if (m.custom)
              tr('It is not in the marketplace: to have it back you will need the folder or the zip file.'),
          ].join(' ')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Cancel'))),
            if (m.hasData) TextButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Delete its data too'))),
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Uninstall'))),
          ],
        ),
      );
      if (answer == null) return;
      data = answer;
    }
    if (!mounted) return;
    final done = await _ask(() => widget.source.act(m.id, action, data: data));
    if (!done || !mounted) return;
    // The sheet stays open: a module just installed is seen there, turned on.
    if (action == 'install') setState(() => _market = false);
    if (action == 'uninstall') setState(() => _picked = null);
  }

  void _show(bool market) => setState(() {
        _market = market;
        _picked = null;
      });

  List<ModuleInfo> get _shown {
    final all = _all?.modules ?? const <ModuleInfo>[];
    if (!_market) return [for (final m in all) if (m.installed) m];
    final found = [
      for (final m in all)
        if ((_category == null || m.category == _category) && m.matches(_query.trim())) m
    ];
    // First what can be installed, then what is already here, at the bottom what does not work here.
    int rank(ModuleInfo m) => m.installed ? 1 : m.why != null ? 2 : 0;
    return [for (var r = 0; r < 3; r++) ...found.where((m) => rank(m) == r)];
  }

  Widget _tab(String label, bool on, VoidCallback tap) => Semantics(
      selected: on,
      child: on ? FilledButton(onPressed: tap, child: Text(label)) : OutlinedButton(onPressed: tap, child: Text(label)));

  List<Widget> _filters() {
    final categories = {for (final m in _all!.modules) m.category}.toList()..sort();
    return [
      const SizedBox(height: 14),
      TextField(
          controller: _search,
          onChanged: (v) => setState(() => _query = v),
          decoration: InputDecoration(labelText: tr('Search a module'))),
      const SizedBox(height: 10),
      Wrap(spacing: 8, runSpacing: 6, children: [
        ChoiceChip(label: Text(tr('All')), selected: _category == null, onSelected: (_) => setState(() => _category = null)),
        for (final c in categories)
          ChoiceChip(label: Text(c), selected: _category == c, onSelected: (_) => setState(() => _category = _category == c ? null : c)),
      ]),
    ];
  }

  Widget _row(ModuleInfo m, {required bool selected}) {
    final p = context.pal, back = selected ? p.high : p.bg, ink = p.legible(p.ink, from: back), dim = p.legible(p.dim, from: back);
    final word = m.why != null ? tr('not suitable') : _market && m.installed ? tr('installed') : m.word;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: back,
        child: InkWell(
          onTap: () => setState(() => _picked = m.id),
          child: Container(
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.line))),
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 10, children: [
                Text(m.name, style: typed(19, color: ink)),
                if (word.isNotEmpty)
                  Text(word, style: typed(15, color: m.error != null ? p.legible(p.bad, from: back) : dim, bold: false)),
              ]),
              const SizedBox(height: 2),
              Text(m.why ?? m.description, style: TextStyle(color: dim)),
            ]),
          ),
        ),
      ),
    );
  }

  List<Widget> _list(ModuleInfo? selected) {
    final shown = _shown, p = context.pal;
    return [
      ?widget.top,
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 16, 14, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Wrap(spacing: 10, runSpacing: 8, children: [
            _tab(tr('Installed'), !_market, () => _show(false)),
            _tab(tr('Marketplace'), _market, () => _show(true)),
          ]),
          if (_market && _all != null) ..._filters(),
        ]),
      ),
      if (_error != null)
        Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_error!, style: TextStyle(color: p.legible(p.bad))),
            const SizedBox(height: 10),
            OutlinedButton(onPressed: _busy ? null : reload, child: Text(tr('Try again'))),
          ]),
        ),
      if (_busy) const LinearProgressIndicator() else const SizedBox(height: 4),
      if (shown.isNotEmpty) Container(height: 1, color: p.line),
      for (final m in shown) _row(m, selected: m.id == selected?.id),
      if (_all != null && shown.isEmpty)
        Padding(
            padding: const EdgeInsets.all(14),
            child: Text(_market ? tr('No module found.') : tr('No modules yet. You will find them in the marketplace.'))),
      if (!_market && _all != null) ?widget.bottom,
    ];
  }

  Widget _detail(ModuleInfo m) => _Detail(
      module: m,
      source: widget.source,
      canInstall: widget.source.local || _all!.remoteInstall,
      busy: _busy,
      onOpen: widget.onOpen == null ? null : () => widget.onOpen!(m.id),
      onSettings: widget.onSettings == null ? null : () => widget.onSettings!(m),
      onAct: (a) => _act(m, a));

  @override
  Widget build(BuildContext context) {
    final p = context.pal, end = MediaQuery.paddingOf(context).bottom + 24;
    return Material(
      color: p.bg,
      child: LayoutBuilder(builder: (context, box) {
        if (box.maxWidth >= 760) {
          // Wide: list on one side, the chosen module on the other.
          final shown = _shown, one = shown.where((m) => m.id == _picked).firstOrNull ?? shown.firstOrNull;
          return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SizedBox(
                width: (box.maxWidth * .36).clamp(320, 460),
                child: ListView(primary: false, padding: EdgeInsets.only(bottom: end), children: _list(one))),
            Container(width: 1, color: p.line),
            Expanded(
              child: one == null
                  ? const SizedBox.shrink()
                  : ListView(
                      key: ValueKey(one.id),
                      primary: false,
                      padding: EdgeInsets.fromLTRB(28, 26, 28, end),
                      children: [
                          Align(
                              alignment: Alignment.topLeft,
                              child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 680), child: _detail(one))),
                        ]),
            ),
          ]);
        }
        final one = (_all?.modules ?? const <ModuleInfo>[]).where((m) => m.id == _picked).firstOrNull;
        return PopScope(
          canPop: one == null,
          onPopInvokedWithResult: (done, _) {
            if (!done) setState(() => _picked = null);
          },
          child: one == null
              ? ListView(key: const ValueKey('list'), primary: false, padding: EdgeInsets.only(bottom: end), children: _list(null))
              : ListView(key: ValueKey(one.id), primary: false, padding: EdgeInsets.fromLTRB(18, 8, 18, end), children: [
                  Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                          style: TextButton.styleFrom(padding: const EdgeInsets.only(right: 14)),
                          onPressed: () => setState(() => _picked = null),
                          child: Text(_market ? tr('< marketplace') : tr('< installed'), style: typed(18, color: p.ink)))),
                  const SizedBox(height: 8),
                  if (_busy) const LinearProgressIndicator() else const SizedBox(height: 4),
                  _detail(one),
                ]),
        );
      }),
    );
  }
}

/// The sheet of a module.
class _Detail extends StatelessWidget {
  const _Detail(
      {required this.module, required this.source, required this.canInstall, required this.busy, this.onOpen, this.onSettings,
      required this.onAct});
  final ModuleInfo module;
  final ModuleSource source;
  final bool canInstall, busy;
  final VoidCallback? onOpen, onSettings;
  final void Function(String action) onAct;

  @override
  Widget build(BuildContext context) {
    final p = context.pal, m = module;
    final mine = source.local || !m.custom; // can it be controlled from here?
    Widget heading(String t) => Padding(
        padding: const EdgeInsets.only(top: 22, bottom: 6),
        child: Semantics(header: true, child: Text(t, style: typed(19, color: p.ink))));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(header: true, child: Text(m.name, style: typed(34, color: p.ink))),
      const SizedBox(height: 4),
      Text([m.category, if (m.version.isNotEmpty) tr('version {version}', {'version': m.version}), tr('by {author}', {'author': m.author})].join(' · '),
          style: TextStyle(color: p.legible(p.dim))),
      const SizedBox(height: 14),
      Text(m.description, style: typed(18, color: p.ink, bold: false)),
      if (m.details.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Text(m.details)),
      const SizedBox(height: 18),
      if (m.why != null)
        Text(tr('It cannot work here. {why}.', {'why': m.why}), style: TextStyle(color: p.legible(p.bad)))
      else if (m.error != null)
        Text(tr('It did not start. {error}', {'error': m.error}), style: TextStyle(color: p.legible(p.bad))),
      if (!m.installed && m.why == null)
        canInstall
            ? Align(
                alignment: Alignment.centerLeft,
                child: FilledButton(onPressed: busy ? null : () => onAct('install'), child: Text(tr('Install'))))
            : Text(tr(
                'You cannot install it from here: {name} does not allow it. To change that, open Modules on that '
                'device and turn on “Remote install”.', {'name': source.name})),
      if (m.installed) ...[
        if (m.why == null && mine)
          ToggleRow(
              title: tr('On'),
              detail: tr('When off it disappears from the apps, but stays installed'),
              value: m.on,
              onChanged: busy ? (_) {} : (v) => onAct(v ? 'on' : 'off')),
        if (!mine) Text(tr(
            'It was added by whoever uses {name}: for safety it is managed only from there. Right now it is '
            '{word}.', {'name': source.name, 'word': m.word})),
        const SizedBox(height: 12),
        Wrap(spacing: 12, runSpacing: 10, children: [
          if (onOpen != null && m.state == 'on' && m.hasPage) FilledButton(onPressed: onOpen, child: Text(tr('Open'))),
          if (onSettings != null && m.state == 'on' && m.settings)
            FilledButton(onPressed: onSettings, child: Text(tr('Set up'))),
          if (m.error != null && mine && m.state == 'error')
            FilledButton(onPressed: busy ? null : () => onAct('on'), child: Text(tr('Try again'))),
          if (mine && canInstall)
            OutlinedButton(onPressed: busy ? null : () => onAct('uninstall'), child: Text(tr('Uninstall'))),
        ]),
      ],
      if (m.can.isNotEmpty) ...[
        heading(tr('What it can do')),
        for (final x in m.can)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(
                  padding: const EdgeInsets.only(top: 7, right: 10), child: Container(width: 7, height: 7, color: p.legible(p.accent))),
              Expanded(child: Text(x)),
            ]),
          ),
      ],
      heading(tr('Where it works')),
      Text([m.systems.join(', '), if (m.needs.isNotEmpty) tr('Needs {list}', {'list': m.needs.join(', ')})].join('. ')),
    ]);
  }
}

/// The modules of this device: the same ones, plus what is decided only from here.
class ModulesPage extends StatefulWidget {
  const ModulesPage({super.key, required this.agent});
  final LocalAgent agent;
  @override
  State<ModulesPage> createState() => _ModulesPageState();
}

class _ModulesPageState extends State<ModulesPage> {
  final _view = GlobalKey<ModulesViewState>();
  late final _source = LocalModules(widget.agent);

  Future<void> _run(Future<void> Function() work) async {
    try {
      await work();
      await _view.currentState?.reload();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Something went wrong: {e}', {'e': e}))));
    }
  }

  Future<void> _add(Future<String?> Function() pick) async {
    final path = await pick();
    if (path != null) await _run(() => widget.agent.manage(['add', '--', path]));
  }

  Future<void> _remote(bool on) async {
    if (on &&
        !await confirm(context, tr('Allow remote install?'),
            tr(
                'Whoever has the code of this device will be able to install and remove the marketplace modules, '
                'without coming here.'),
            tr('Allow'))) {
      return;
    }
    await _run(() => widget.agent.change({'remote_install': on}));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Tape(tr('Modules'))),
        body: ModulesView(
          key: _view,
          source: _source,
          onSettings: (m) => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => Scaffold(
                  appBar: AppBar(title: Tape(m.name)),
                  body: SingleChildScrollView(child: ModulePanel.local(id: m.id, talk: (a) => widget.agent.configure(m.id, a)))))),
          bottom: ListenableBuilder(
            listenable: widget.agent,
            builder: (context, _) {
              final busy = widget.agent.running == Running.starting;
              return Padding(
                padding: const EdgeInsets.fromLTRB(14, 20, 14, 0),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  ToggleRow(
                      title: tr('Remote install'),
                      detail: tr('Whoever has the code can install and remove the marketplace modules'),
                      value: widget.agent.remoteInstall,
                      onChanged: busy ? (_) {} : _remote),
                  if (Platform.isLinux || Platform.isWindows) ...[
                    const SizedBox(height: 18),
                    Text(tr('Add a module of your own'), style: typed(19, color: context.pal.ink)),
                    const SizedBox(height: 4),
                    Text(tr('Written by you or by others. It stays off until you turn it on here.')),
                    const SizedBox(height: 12),
                    Wrap(spacing: 12, runSpacing: 10, children: [
                      OutlinedButton(onPressed: busy ? null : () => _add(getDirectoryPath), child: Text(tr('From a folder'))),
                      OutlinedButton(
                          onPressed: busy
                              ? null
                              : () => _add(() async =>
                                  (await openFile(acceptedTypeGroups: const [XTypeGroup(label: 'zip', extensions: ['zip'])]))?.path),
                          child: Text(tr('From a zip file'))),
                    ]),
                  ],
                ]),
              );
            },
          ),
        ),
      );
}

/// First time: what device this is, and what whoever connects can do. Returns true when the modules are ready.
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key, required this.agent});
  final LocalAgent agent;
  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  Catalog? _all;
  String? _error;
  String _profile = '';
  Set<String> _on = {};
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final all = await widget.agent.catalog();
      if (!mounted) return;
      setState(() => _all = all);
      _use(all.profile);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  List<ModuleInfo> get _modules => [
        for (final m in _all!.modules)
          if (ModuleInfo(m) case final x when x.why == null && !x.custom) x
      ];

  void _use(String id) => setState(() {
        _profile = id;
        _on = {...?_all!.profiles[id]?.modules}.intersection({for (final m in _modules) m.id});
      });

  Future<void> _done() async {
    setState(() => _busy = true);
    final nav = Navigator.of(context), messenger = ScaffoldMessenger.of(context);
    try {
      await widget.agent.manage(['setup', if (_on.isEmpty) '--none', '--', _profile, for (final m in _modules) if (_on.contains(m.id)) m.id]);
      nav.pop(true);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(tr('Something went wrong: {e}', {'e': e}))));
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal, all = _all;
    return Scaffold(
      appBar: AppBar(title: Tape(tr('What to share'))),
      body: ListView(padding: const EdgeInsets.fromLTRB(18, 12, 18, 40), children: [
        if (_error != null) ...[
          Text(_error!, style: TextStyle(color: p.legible(p.bad))),
          const SizedBox(height: 10),
          OutlinedButton(onPressed: _load, child: Text(tr('Try again'))),
        ] else if (all == null)
          const LinearProgressIndicator()
        else ...[
          Text(tr('What device is it?'), style: typed(21, color: p.ink)),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final e in all.profiles.entries)
              ChoiceChip(label: Text(e.value.name), selected: e.key == _profile, onSelected: (_) => _use(e.key)),
          ]),
          const SizedBox(height: 22),
          Text(tr('These are the recommended modules. Change them as you like: the others stay in the marketplace.')),
          const SizedBox(height: 8),
          for (final m in _modules)
            ToggleRow(
                title: m.name,
                detail: m.description,
                value: _on.contains(m.id),
                onChanged: (v) => setState(() => v ? _on.add(m.id) : _on.remove(m.id))),
          const SizedBox(height: 18),
          FilledButton(onPressed: _busy ? null : _done, child: Text(tr('Install and share'))),
        ],
      ]),
    );
  }
}

/// What to show of a device in this app, and in what order. Nothing changes on the device.
class ShownPage extends StatelessWidget {
  const ShownPage({super.key, required this.store, required this.id});
  final DeviceStore store;
  final String id;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final d = store.devices.where((x) => x.id == id).firstOrNull;
          if (d == null) return const Scaffold();
          final all = d.ordered;
          Future<void> save({List<String>? order, List<String>? hidden}) async {
            final messenger = ScaffoldMessenger.of(context);
            try {
              await store.arrange(d, order: order ?? d.order, hidden: hidden ?? d.hidden);
            } catch (e) {
              messenger.showSnackBar(SnackBar(content: Text(tr('Something went wrong: {e}', {'e': e}))));
            }
          }

          void move(int i, int by) {
            final ids = [for (final m in all) m.id];
            ids.insert(i + by, ids.removeAt(i));
            save(order: ids);
          }

          return Scaffold(
            appBar: AppBar(title: Tape(tr('What you want to see'))),
            body: ListView(padding: const EdgeInsets.fromLTRB(18, 12, 18, 40), children: [
              Text(tr(
                  'The modules installed on {name}. The choice applies only to this app: the device stays as it '
                  'is.', {'name': d.name})),
              const SizedBox(height: 10),
              for (final (i, m) in all.indexed)
                Row(children: [
                  IconButton(tooltip: tr('{name} up', {'name': m.name}), onPressed: i == 0 ? null : () => move(i, -1), icon: const Px('up')),
                  IconButton(
                      tooltip: tr('{name} down', {'name': m.name}), onPressed: i == all.length - 1 ? null : () => move(i, 1), icon: const Px('down')),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ToggleRow(
                        title: m.name,
                        detail: m.description,
                        value: !d.hidden.contains(m.id),
                        onChanged: (v) =>
                            save(hidden: [for (final x in d.hidden) if (x != m.id) x, if (!v) m.id])),
                  ),
                ]),
              if (all.isEmpty) Text(tr('No module turned on.')),
              const SizedBox(height: 18),
              FilledButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('Done'))),
            ]),
          );
        },
      );
}
