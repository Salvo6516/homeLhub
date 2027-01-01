// La pagina di un dispositivo: stessa struttura dell'iniziale, ma qui ogni campo e' una misura.
import 'dart:math';
import 'package:material_ui/material_ui.dart';
import 'device_form.dart';
import 'devices.dart';
import 'files_page.dart';
import 'marketplace.dart';
import 'module_page.dart';
import 'palette.dart';
import 'panels.dart';
import 'terminal_page.dart';
import 'trust.dart';
import 'ui/fields.dart';
import 'ui/face.dart';
import 'ui/kit.dart';
import 'ui/theme.dart';
import 'vitals.dart';

/// Avviso ed errore prendono il colore della palette, il resto tiene il suo.
Color? vividOf(AppPalette p, Level level) => switch (level) {
      Level.normal => null,
      Level.warn => p.legible(p.warn, from: p.surf, ratio: 2.2),
      Level.bad => p.legible(p.bad, from: p.surf, ratio: 2.2),
    };

/// Core, thread, frequenza e temperatura: solo cio' che il sistema lascia leggere.
String cpuDetails(Map cpu) {
  final cores = cpu['cores_physical'], threads = cpu['cores_logical'];
  final mhz = cpu['freq_mhz'], temperature = cpu['temperature_c'];
  return [
    if (cores is num) '$cores core',
    if (threads is num) '$threads thread',
    if (mhz is num) '${(mhz / 1000).toStringAsFixed(2)} GHz',
    if (temperature is num) '${temperature.round()} °C',
    if (cpu['estimated'] == true) 'uso stimato',
  ].join(' · ');
}

/// Un quadrato per ogni thread della CPU: piu' lavora, piu' e' acceso.
class CoreGrid extends StatefulWidget {
  const CoreGrid(this.values, {super.key});
  final List<num> values;

  static const _gap = 4.0, _max = 48.0;

  /// Dipende solo da quanti sono, mai dalla larghezza (niente LayoutBuilder: sta dentro un IntrinsicHeight).
  static int columns(int count) {
    final most = min(count, count > 64 ? 16 : 10);
    for (var c = most; c > 3; c--) {
      if (count % c == 0) return c; // righe piene, quando si puo'
    }
    return most;
  }

  @override
  State<CoreGrid> createState() => _CoreGridState();
}

class _CoreGridState extends State<CoreGrid> {
  int? _picked; // toccato, o sotto il puntatore

  @override
  Widget build(BuildContext context) {
    final p = context.pal, values = widget.values;
    final off = mix(p.surf, p.ink, .14), on = p.legible(p.accent, from: p.surf, ratio: 2.2);
    final bad = vividOf(p, Level.bad)!;
    var busiest = 0;
    for (final (i, v) in values.indexed) {
      if (v > values[busiest]) busiest = i;
    }
    final picked = _picked != null && _picked! < values.length ? _picked : null, shown = picked ?? busiest;
    final columns = CoreGrid.columns(values.length);
    Widget cell(int i) => i >= values.length
        ? const SizedBox.shrink()
        : MouseRegion(
            onEnter: (_) => setState(() => _picked = i),
            onExit: (_) => setState(() => _picked = null),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _picked = i),
              child: Padding(
                padding: const EdgeInsets.only(right: CoreGrid._gap, bottom: CoreGrid._gap),
                child: AspectRatio(
                  aspectRatio: 1,
                  child: AnimatedContainer(
                    duration: still(context) ? Duration.zero : const Duration(milliseconds: 500),
                    decoration: BoxDecoration(
                      color: levelOf(Kind.cpu, values[i]) == Level.bad
                          ? bad
                          : mix(off, on, (values[i] / 90).clamp(0, 1).toDouble()),
                      border: Border.all(color: i == picked ? p.ink : Colors.transparent, width: 2),
                    ),
                  ),
                ),
              ),
            ),
          );
    return Semantics(
      label: 'Uso di ogni core: ${values.map(percent).join(', ')}',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: columns * (CoreGrid._max + CoreGrid._gap)),
            child: Column(children: [
              for (var row = 0; row < values.length; row += columns)
                Row(children: [for (var i = row; i < row + columns; i++) Expanded(child: cell(i))]),
            ]),
          ),
          const SizedBox(height: 8),
          Text('${picked == null ? 'Il più attivo: core' : 'Core'} ${shown + 1}, ${percent(values[shown])}',
              style: typed(16, color: p.ink, bold: picked != null)),
        ]),
      ),
    );
  }
}

/// Una misura: numero grande, tacche e, se serve, una parola che spiega il colore.
class MeasureField extends StatelessWidget {
  const MeasureField(this.vital, {super.key, required this.tone});
  final Vital vital;
  final Color tone;

  @override
  Widget build(BuildContext context) {
    final p = context.pal, narrow = compact(context);
    final word = switch (vital.level) { Level.normal => '', Level.warn => 'attenzione', Level.bad => vital.kind == Kind.disk ? 'critico' : 'critica' };
    final vivid = vividOf(p, vital.level);
    return Container(
      constraints: const BoxConstraints(minHeight: 104),
      decoration: BoxDecoration(color: p.surf, border: Border(bottom: BorderSide(color: p.line))),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      child: MergeSemantics(
        child: Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // Se non ci stanno sulla stessa riga, il dettaglio va sotto.
          Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 10, children: [
            Text.rich(
                TextSpan(text: vital.label, children: [
                  if (word.isNotEmpty)
                    TextSpan(text: ' $word', style: typed(narrow ? 14 : 16, color: p.legible(vivid!, from: p.surf))),
                ]),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: typed(narrow ? 18 : 20, color: p.ink)),
            if ((vital.detail ?? '').isNotEmpty)
              Text(vital.detail!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: typed(narrow ? 14 : 15, color: p.ink, bold: false)),
          ]),
          const SizedBox(height: 10),
          Row(children: [
            SizedBox(
              width: 100,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Rolling(vital.value, style: typed(48, color: p.ink, height: 1).copyWith(letterSpacing: -3)),
                  if (vital.value != null)
                    Padding(padding: const EdgeInsets.only(left: 4, top: 2), child: Text('%', style: typed(20, color: p.ink))),
                ]),
              ),
            ),
            Expanded(
                child: SegBar(vital.value,
                    color: vivid ?? tone, off: mix(p.surf, p.ink, .12), height: narrow ? 30 : 34, segments: 24)),
          ]),
        ]),
      ),
    );
  }
}

class DevicePage extends StatefulWidget {
  const DevicePage({super.key, required this.store, required this.id});
  final DeviceStore store;
  final String id;
  @override
  State<DevicePage> createState() => _DevicePageState();
}

/// Si costruisce solo la pagina aperta, quindi solo lei interroga l'agent.
class _DevicePageState extends State<DevicePage> {
  String? _page; // null = quella di partenza
  static const _modules = '/moduli', _status = '/stato';

  void _edit(Device d) => Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => DeviceForm(store: widget.store, device: d)));

  Future<void> _more(List<DeviceModule> pages) async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.symmetric(vertical: 10), children: [
          for (final p in pages) ListTile(title: Text(p.name), onTap: () => Navigator.pop(c, p.id)),
        ]),
      ),
    );
    if (picked != null && mounted) setState(() => _page = picked);
  }

  Future<void> _secure(Device d) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final next = await establish(context, d);
      if (next == null || !next.secure) return;
      await widget.store.put(next);
      messenger.showSnackBar(const SnackBar(content: Text('Connessione cifrata attiva')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Operazione non riuscita: $e')));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.store,
        builder: (context, _) {
          final store = widget.store;
          final d = store.devices.where((x) => x.id == widget.id).firstOrNull;
          if (d == null) return const Scaffold(); // appena rimosso
          final s = store.stateOf(d);
          final base = context.pal;
          return Theme(
            // Da qui in giu' tutto prende il colore del dispositivo.
            data: _themed(base, base.device(d.color)),
            child: Builder(builder: (context) {
              final known = d.enabled && d.modules != null, pages = known ? d.pages : const <DeviceModule>[];
              // Su un telefono in basso ce ne stanno cinque, Moduli compresa: le altre dietro "Altro".
              final room = MediaQuery.sizeOf(context).width < 600 ? 4 : 8;
              final shown = pages.length > room ? pages.sublist(0, room - 1) : pages, more = pages.sublist(shown.length);
              // Si parte dalle misure. Se non risponde, da li' si vede il perche'.
              final first = pages.where((m) => m.id == d.provider('stats')).firstOrNull ?? (s.live ? pages.firstOrNull : null);
              final one = pages.where((m) => m.id == _page).firstOrNull ?? (_page == _modules ? null : first);
              final page = one?.id ?? (known && (s.live || _page == _modules) ? _modules : _status);
              final blocks = one?.blocks, only = blocks?.length == 1 ? blocks!.single['type'] : null;
              final here = one == null ? d : d.of(one.id);
              final counter = d.provider('notifications');
              return Scaffold(
                extendBody: only != 'files' && only != 'terminal',
                body: switch (only) {
                  _ when page == _status => _Status(store: store, device: d, state: s, onEdit: () => _edit(d), onSecure: () => _secure(d)),
                  _ when page == _modules => _Panel(
                      device: d,
                      state: s,
                      scroll: false,
                      onEdit: () => _edit(d),
                      child: ModulesView(
                          key: ValueKey(d.id),
                          source: RemoteModules(store, d),
                          onOpen: (id) async {
                            if (d.hidden.contains(id)) {
                              await store.arrange(d, order: d.order, hidden: [for (final x in d.hidden) if (x != id) x]);
                            }
                            if (mounted) setState(() => _page = id);
                          },
                          top: d.has('stats') || !s.live || !s.canSecure ? null : _SecureOffer(() => _secure(d)))),
                  'stats' when page == d.provider('stats') =>
                    _Status(store: store, device: d, state: s, onEdit: () => _edit(d), onSecure: () => _secure(d)),
                  'files' => FilesPage(key: ValueKey('${d.id}/$page'), store: store, device: here),
                  'terminal' => _Panel(
                      device: d, state: s, scroll: false, child: TerminalPanel(key: ValueKey('${d.id}/$page'), store: store, device: here)),
                  'media' => _Panel(device: d, state: s, child: MediaPanel(key: ValueKey(page), store: store, device: here)),
                  'notifications' =>
                    _Panel(device: d, state: s, child: NotificationsPanel(key: ValueKey(page), store: store, device: here)),
                  _ => _Panel(device: d, state: s, child: ModulePanel(key: ValueKey(page), store: store, device: d, id: page)),
                },
                bottomNavigationBar: !known
                    ? null
                    : Dock([
                        for (final m in shown)
                          DockItem(m.name, () => setState(() => _page = m.id),
                              selected: m.id == page, count: m.id == counter ? s.notifications ?? 0 : 0),
                        if (more.isNotEmpty)
                          DockItem(more.where((m) => m.id == page).firstOrNull?.name ?? 'Altro', () => _more(more),
                              selected: more.any((m) => m.id == page)),
                      ], first: DockItem('Moduli', () => setState(() => _page = _modules), selected: page == _modules)),
              );
            }),
          );
        },
      );

  // Il tema si ricostruisce solo quando cambiano palette o colore, non a ogni lettura.
  (AppPalette, Color)? _key;
  ThemeData? _theme;
  ThemeData _themed(AppPalette p, Color c) {
    if (_key != (p, c)) {
      _key = (p, c);
      _theme = appTheme(p.around(c));
    }
    return _theme!;
  }
}

class _Back extends StatelessWidget {
  const _Back(this.color);
  final Color color;
  @override
  Widget build(BuildContext context) => TextButton(
      style: TextButton.styleFrom(foregroundColor: color, padding: const EdgeInsets.only(right: 14), alignment: Alignment.centerLeft),
      onPressed: () => Navigator.of(context).maybePop(),
      child: Text('< casa', style: typed(18, color: color)));
}

class _Status extends StatelessWidget {
  const _Status({required this.store, required this.device, required this.state, required this.onEdit, required this.onSecure});
  final VoidCallback onSecure;
  final DeviceStore store;
  final Device device;
  final DeviceState state;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final p = context.pal, v = device.enabled ? state.vitals : null;
    final ink = fieldColors(p, device, state).ink;
    final facts = [
      if (v != null) cpuDetails(v.cpu),
      if (state.watch.strained) 'sotto sforzo',
      if (v != null && !device.secure) 'non cifrata',
      // Spazi fissi dentro ogni voce: si va a capo solo tra una e l'altra.
    ].where((x) => x.isNotEmpty).join(' · ').replaceAll(RegExp('(?<!·) (?!·)'), '\u00a0');
    final all = v?.all ?? const <Vital>[];
    final tones = p.tones(p.device(device.color), all.length);
    return LayoutBuilder(builder: (context, box) {
      final wide = !compact(context);
      final hero = DeviceField(
          device: device,
          state: state,
          big: true,
          minHeight: wide ? (box.maxHeight * .6).clamp(400.0, 620.0) : 0,
          top: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Flexible(child: FittedBox(fit: BoxFit.scaleDown, child: _Back(ink))),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: TextButton(
                    style: TextButton.styleFrom(foregroundColor: ink, padding: const EdgeInsets.only(left: 14)),
                    onPressed: onEdit,
                    child: Text('Modifica', style: typed(18, color: ink))),
              ),
            ),
          ]),
          side: Text(facts, style: typed(17, color: ink)),
      );
      final measures = [for (final (i, m) in all.indexed) MeasureField(m, tone: tones[i])];
      final cores = v != null && v.cores.length > 1
          ? Container(
              color: p.surf,
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Semantics(header: true, child: Text('Core', style: typed(19, color: p.ink))),
                CoreGrid(v.cores),
              ]),
            )
          : null;
      final log = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (state.live && state.canSecure)
          _SecureOffer(onSecure),
        if (state.live && (device.outdated || device.ahead))
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
            child: Text(
                device.outdated
                    ? 'Aggiorna HomeLhub su ${device.name}: la versione che c\'è lì non si capisce più con questa app.'
                    : 'Aggiorna questa app: su ${device.name} c\'è una versione più nuova.',
                style: typed(18, color: p.ink)),
          ),
        EventLog('Oggi qui', store: store, device: device),
      ]);
      return ColoredBox(
        color: fieldColors(p, device, state).back, // dietro la barra di stato del telefono
        child: SafeArea(
          bottom: false,
          child: ColoredBox(
            color: p.bg,
            child: SizedBox.expand(
              child: SingleChildScrollView(
                padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
                child: wide
                    ? FillView(height: box.maxHeight - MediaQuery.paddingOf(context).bottom, top:
                        IntrinsicHeight(
                          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            Expanded(flex: 155, child: hero),
                            if (measures.isNotEmpty)
                              Expanded(
                                flex: 100,
                                child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: [for (final m in measures) Expanded(child: m)]),
                              ),
                          ]),
                        ),
                        bottom: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          if (cores != null) Expanded(flex: 155, child: cores),
                          Expanded(flex: 100, child: log),
                        ]),
                      )
                    : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        IntrinsicHeight(child: hero),
                        ...measures,
                        ?cores,
                        log,
                      ]),
              ),
            ),
          ),
        ),
      );
    });
  }
}

class _SecureOffer extends StatelessWidget {
  const _SecureOffer(this.onSecure);
  final VoidCallback onSecure;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
        child: Wrap(spacing: 14, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text('Ora questo agent sa cifrare la connessione.', style: typed(16, color: context.pal.ink, bold: false)),
          OutlinedButton(onPressed: onSecure, child: const Text('Attiva')),
        ]),
      );
}

/// Una fascia col nome, poi il contenuto.
class _Panel extends StatelessWidget {
  const _Panel({required this.device, required this.state, required this.child, this.scroll = true, this.onEdit});
  final bool scroll; // falso se il contenuto scorre da se'
  final VoidCallback? onEdit;
  final Device device;
  final DeviceState state;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final (:back, :ink, :tape) = fieldColors(p, device, state);
    return Column(children: [
      ColoredBox(
        color: back,
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 10),
            child: Row(children: [
              _Back(ink),
              Expanded(
                  child: Align(
                      alignment: Alignment.centerLeft,
                      child: Tape(device.name, size: 22, color: tape, ink: back, tilt: -1.2))),
              if (onEdit != null)
                TextButton(
                    style: TextButton.styleFrom(foregroundColor: ink),
                    onPressed: onEdit,
                    child: Text('Modifica', style: typed(18, color: ink)))
              else
                Face(moodOf(device, state), size: 34, color: ink),
            ]),
          ),
        ),
      ),
      Expanded(
        child: !scroll
            ? child
            : SingleChildScrollView(
                padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
                child: child,
              ),
      ),
    ]);
  }
}
