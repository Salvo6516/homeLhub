// Moduli installati e Marketplace: la stessa pagina per questo dispositivo e per gli altri.
import 'dart:io';
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'devices.dart';
import 'file_tools.dart' show confirm;
import 'local_agent.dart';
import 'module_page.dart';
import 'palette.dart';
import 'ui/icons.dart';
import 'ui/kit.dart';
import 'ui/theme.dart';

/// Un modulo come lo racconta l'agent (Module.describe in loader.py).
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
  String get category => _s('category').isEmpty ? 'Altro' : _s('category');
  String get author => _s('author').isNotEmpty ? _s('author') : custom ? 'autore sconosciuto' : 'HomeLhub';
  List<String> get can => _l('can');
  List<String> get needs => _l('needs');
  List<String> get systems => _l('systems');
  bool get installed => j['installed'] == true;
  bool get custom => j['custom'] == true; // non viene dal catalogo, o e' stato modificato
  bool get settings => j['settings'] == true; // ha qualcosa che si decide solo dal dispositivo
  bool get hasData => j['data'] == true;
  bool get hasPage => j['page'] is List || j['page'] == true;
  String get state => _s('state');
  bool get on => state == 'on' || state == 'error'; // in errore: acceso, ma non parte
  String? get error => j['error'] as String?;
  String? get why => j['why'] as String?; // perche' qui non funziona

  String get word => !installed
      ? ''
      : switch (state) { 'on' => 'acceso', 'error' => 'errore', 'unsupported' => 'non adatto', _ => 'spento' };

  bool matches(String query) {
    final text = '$name $description $details $category'.toLowerCase();
    return query.toLowerCase().split(' ').every(text.contains);
  }
}

typedef Listing = ({List<ModuleInfo> modules, bool remoteInstall});

/// Chi elenca i moduli ed esegue i comandi: on, off, install, uninstall.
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

/// Un altro dispositivo, o questo visto dalla sua casa.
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

const _warning = 'È un programma: può leggere e modificare tutto ciò che puoi tu su questo dispositivo. '
    'Accendilo solo se sai da dove viene.';

class ModulesView extends StatefulWidget {
  const ModulesView({super.key, required this.source, this.onOpen, this.onSettings, this.top, this.bottom});
  final ModuleSource source;
  final void Function(String id)? onOpen;
  final void Function(ModuleInfo m)? onSettings;
  final Widget? top; // sopra le due schede
  final Widget? bottom; // in fondo agli installati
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

  /// Un comando non riuscito si racconta in basso e lascia l'elenco com'e'.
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
    if (action == 'on' && m.custom && !await confirm(context, 'Accendere ${m.name}?', _warning, 'Accendi')) return;
    if (!mounted) return;
    if (action == 'off' && !widget.source.local &&
        !await confirm(context, 'Spegnere ${m.name}?', 'Sparisce per tutti quelli che usano $name.', 'Spegni')) {
      return;
    }
    if (action == 'uninstall') {
      if (!mounted) return;
      final answer = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('Disinstallare ${m.name}?'),
          content: Text('Sparisce per tutti quelli che usano $name.'
              '${m.hasData ? ' I dati che ha salvato possono restare, se pensi di reinstallarlo.' : ''}'
              '${m.custom ? ' Non è nel marketplace: per riaverlo servirà la cartella o il file zip.' : ''}'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Annulla')),
            if (m.hasData) TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Cancella anche i dati')),
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Disinstalla')),
          ],
        ),
      );
      if (answer == null) return;
      data = answer;
    }
    if (!mounted) return;
    final done = await _ask(() => widget.source.act(m.id, action, data: data));
    if (!done || !mounted) return;
    // La scheda resta aperta: un modulo appena installato si vede li', acceso.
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
    // Prima cio' che si puo' installare, poi cio' che c'e' gia', in fondo cio' che qui non funziona.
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
          decoration: const InputDecoration(labelText: 'Cerca un modulo')),
      const SizedBox(height: 10),
      Wrap(spacing: 8, runSpacing: 6, children: [
        ChoiceChip(label: const Text('Tutti'), selected: _category == null, onSelected: (_) => setState(() => _category = null)),
        for (final c in categories)
          ChoiceChip(label: Text(c), selected: _category == c, onSelected: (_) => setState(() => _category = _category == c ? null : c)),
      ]),
    ];
  }

  Widget _row(ModuleInfo m, {required bool selected}) {
    final p = context.pal, back = selected ? p.high : p.bg, ink = p.legible(p.ink, from: back), dim = p.legible(p.dim, from: back);
    final word = m.why != null ? 'non adatto' : _market && m.installed ? 'installato' : m.word;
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
            _tab('Installati', !_market, () => _show(false)),
            _tab('Marketplace', _market, () => _show(true)),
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
            OutlinedButton(onPressed: _busy ? null : reload, child: const Text('Riprova')),
          ]),
        ),
      if (_busy) const LinearProgressIndicator() else const SizedBox(height: 4),
      if (shown.isNotEmpty) Container(height: 1, color: p.line),
      for (final m in shown) _row(m, selected: m.id == selected?.id),
      if (_all != null && shown.isEmpty)
        Padding(
            padding: const EdgeInsets.all(14),
            child: Text(_market ? 'Nessun modulo trovato.' : 'Ancora nessun modulo. Li trovi nel marketplace.')),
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
          // Largo: elenco da una parte, il modulo scelto dall'altra.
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
              ? ListView(key: const ValueKey('elenco'), primary: false, padding: EdgeInsets.only(bottom: end), children: _list(null))
              : ListView(key: ValueKey(one.id), primary: false, padding: EdgeInsets.fromLTRB(18, 8, 18, end), children: [
                  Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                          style: TextButton.styleFrom(padding: const EdgeInsets.only(right: 14)),
                          onPressed: () => setState(() => _picked = null),
                          child: Text(_market ? '< marketplace' : '< installati', style: typed(18, color: p.ink)))),
                  const SizedBox(height: 8),
                  if (_busy) const LinearProgressIndicator() else const SizedBox(height: 4),
                  _detail(one),
                ]),
        );
      }),
    );
  }
}

/// La scheda di un modulo.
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
    final mine = source.local || !m.custom; // si puo' comandare da qui?
    Widget heading(String t) => Padding(
        padding: const EdgeInsets.only(top: 22, bottom: 6),
        child: Semantics(header: true, child: Text(t, style: typed(19, color: p.ink))));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(header: true, child: Text(m.name, style: typed(34, color: p.ink))),
      const SizedBox(height: 4),
      Text([m.category, if (m.version.isNotEmpty) 'versione ${m.version}', 'di ${m.author}'].join(' · '),
          style: TextStyle(color: p.legible(p.dim))),
      const SizedBox(height: 14),
      Text(m.description, style: typed(18, color: p.ink, bold: false)),
      if (m.details.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Text(m.details)),
      const SizedBox(height: 18),
      if (m.why != null)
        Text('Qui non può funzionare. ${m.why}.', style: TextStyle(color: p.legible(p.bad)))
      else if (m.error != null)
        Text('Non è partito. ${m.error}', style: TextStyle(color: p.legible(p.bad))),
      if (!m.installed && m.why == null)
        canInstall
            ? Align(
                alignment: Alignment.centerLeft,
                child: FilledButton(onPressed: busy ? null : () => onAct('install'), child: const Text('Installa')))
            : Text('Da qui non puoi installarlo: ${source.name} non lo permette. Per cambiare idea, su quel dispositivo apri Moduli e '
                'accendi «Installare a distanza».'),
      if (m.installed) ...[
        if (m.why == null && mine)
          ToggleRow(
              title: 'Acceso',
              detail: 'Da spento sparisce dalle app, ma resta installato',
              value: m.on,
              onChanged: busy ? (_) {} : (v) => onAct(v ? 'on' : 'off')),
        if (!mine) Text('L\'ha aggiunto chi usa ${source.name}: per sicurezza si gestisce solo da lì. Adesso è ${m.word}.'),
        const SizedBox(height: 12),
        Wrap(spacing: 12, runSpacing: 10, children: [
          if (onOpen != null && m.state == 'on' && m.hasPage) FilledButton(onPressed: onOpen, child: const Text('Apri')),
          if (onSettings != null && m.state == 'on' && m.settings)
            FilledButton(onPressed: onSettings, child: const Text('Imposta')),
          if (m.error != null && mine && m.state == 'error')
            FilledButton(onPressed: busy ? null : () => onAct('on'), child: const Text('Riprova')),
          if (mine && canInstall)
            OutlinedButton(onPressed: busy ? null : () => onAct('uninstall'), child: const Text('Disinstalla')),
        ]),
      ],
      if (m.can.isNotEmpty) ...[
        heading('Cosa può fare'),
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
      heading('Dove funziona'),
      Text([m.systems.join(', '), if (m.needs.isNotEmpty) 'Serve ${m.needs.join(', ')}'].join('. ')),
    ]);
  }
}

/// I moduli di questo dispositivo: gli stessi, piu' cio' che si decide solo da qui.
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
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Operazione non riuscita: $e')));
    }
  }

  Future<void> _add(Future<String?> Function() pick) async {
    final path = await pick();
    if (path != null) await _run(() => widget.agent.manage(['add', '--', path]));
  }

  Future<void> _remote(bool on) async {
    if (on &&
        !await confirm(context, 'Installare a distanza?',
            'Chi ha il codice di questo dispositivo potrà installare e togliere i moduli del marketplace, senza passare da qui.',
            'Permetti')) {
      return;
    }
    await _run(() => widget.agent.change({'remote_install': on}));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Tape('Moduli')),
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
                      title: 'Installare a distanza',
                      detail: 'Chi ha il codice può installare e togliere i moduli del marketplace',
                      value: widget.agent.remoteInstall,
                      onChanged: busy ? (_) {} : _remote),
                  if (Platform.isLinux || Platform.isWindows) ...[
                    const SizedBox(height: 18),
                    Text('Aggiungi un modulo tuo', style: typed(19, color: context.pal.ink)),
                    const SizedBox(height: 4),
                    const Text('Scritto da te o da altri. Resta spento finché non lo accendi qui.'),
                    const SizedBox(height: 12),
                    Wrap(spacing: 12, runSpacing: 10, children: [
                      OutlinedButton(onPressed: busy ? null : () => _add(getDirectoryPath), child: const Text('Da una cartella')),
                      OutlinedButton(
                          onPressed: busy
                              ? null
                              : () => _add(() async =>
                                  (await openFile(acceptedTypeGroups: const [XTypeGroup(label: 'zip', extensions: ['zip'])]))?.path),
                          child: const Text('Da un file zip')),
                    ]),
                  ],
                ]),
              );
            },
          ),
        ),
      );
}

/// Prima volta: che dispositivo e' questo, e cosa puo' fare chi si collega. Torna true quando i moduli sono pronti.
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
      messenger.showSnackBar(SnackBar(content: Text('Operazione non riuscita: $e')));
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal, all = _all;
    return Scaffold(
      appBar: AppBar(title: const Tape('Cosa condividi')),
      body: ListView(padding: const EdgeInsets.fromLTRB(18, 12, 18, 40), children: [
        if (_error != null) ...[
          Text(_error!, style: TextStyle(color: p.legible(p.bad))),
          const SizedBox(height: 10),
          OutlinedButton(onPressed: _load, child: const Text('Riprova')),
        ] else if (all == null)
          const LinearProgressIndicator()
        else ...[
          Text('Che dispositivo è?', style: typed(21, color: p.ink)),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final e in all.profiles.entries)
              ChoiceChip(label: Text(e.value.name), selected: e.key == _profile, onSelected: (_) => _use(e.key)),
          ]),
          const SizedBox(height: 22),
          const Text('Questi sono i moduli consigliati. Cambiali come vuoi: gli altri restano nel marketplace.'),
          const SizedBox(height: 8),
          for (final m in _modules)
            ToggleRow(
                title: m.name,
                detail: m.description,
                value: _on.contains(m.id),
                onChanged: (v) => setState(() => v ? _on.add(m.id) : _on.remove(m.id))),
          const SizedBox(height: 18),
          FilledButton(onPressed: _busy ? null : _done, child: const Text('Installa e condividi')),
        ],
      ]),
    );
  }
}

/// Cosa mostrare di un dispositivo in questa app, e in che ordine. Sul dispositivo non cambia nulla.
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
              messenger.showSnackBar(SnackBar(content: Text('Operazione non riuscita: $e')));
            }
          }

          void move(int i, int by) {
            final ids = [for (final m in all) m.id];
            ids.insert(i + by, ids.removeAt(i));
            save(order: ids);
          }

          return Scaffold(
            appBar: AppBar(title: const Tape('Cosa vuoi vedere')),
            body: ListView(padding: const EdgeInsets.fromLTRB(18, 12, 18, 40), children: [
              Text('I moduli installati su ${d.name}. La scelta vale solo in questa app: il dispositivo resta com\'è.'),
              const SizedBox(height: 10),
              for (final (i, m) in all.indexed)
                Row(children: [
                  IconButton(tooltip: '${m.name} su', onPressed: i == 0 ? null : () => move(i, -1), icon: const Px('up')),
                  IconButton(
                      tooltip: '${m.name} giù', onPressed: i == all.length - 1 ? null : () => move(i, 1), icon: const Px('down')),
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
              if (all.isEmpty) const Text('Nessun modulo acceso.'),
              const SizedBox(height: 18),
              FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Fatto')),
            ]),
          );
        },
      );
}
