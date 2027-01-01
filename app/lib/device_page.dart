// The page of a device: same structure as the home page, but here every field is a measure.
import 'dart:math';
import 'package:material_ui/material_ui.dart';
import 'device_form.dart';
import 'devices.dart';
import 'files_page.dart';
import 'l10n.dart';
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

/// Warnings and errors take the palette color, the rest keeps its own.
Color? vividOf(AppPalette p, Level level) => switch (level) {
      Level.normal => null,
      Level.warn => p.legible(p.warn, from: p.surf, ratio: 2.2),
      Level.bad => p.legible(p.bad, from: p.surf, ratio: 2.2),
    };

/// Cores, threads, frequency and temperature: only what the system lets us read.
String cpuDetails(Map cpu) {
  final cores = cpu['cores_physical'], threads = cpu['cores_logical'];
  final mhz = cpu['freq_mhz'], temperature = cpu['temperature_c'];
  return [
    if (cores is num) tr('{n} cores', {'n': cores}),
    if (threads is num) tr('{n} threads', {'n': threads}),
    if (mhz is num) '${number(mhz / 1000, 2)} GHz',
    if (temperature is num) '${temperature.round()} °C',
    if (cpu['estimated'] == true) tr('estimated usage'),
  ].join(' · ');
}

/// One square per CPU thread: the harder it works, the brighter it is.
class CoreGrid extends StatefulWidget {
  const CoreGrid(this.values, {super.key});
  final List<num> values;

  static const _gap = 4.0, _max = 48.0;

  /// Depends only on how many there are, never on the width (no LayoutBuilder: it lives inside an IntrinsicHeight).
  static int columns(int count) {
    final most = min(count, count > 64 ? 16 : 10);
    for (var c = most; c > 3; c--) {
      if (count % c == 0) return c; // full rows, when possible
    }
    return most;
  }

  @override
  State<CoreGrid> createState() => _CoreGridState();
}

class _CoreGridState extends State<CoreGrid> {
  int? _picked; // tapped, or under the pointer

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
      label: tr('Usage of each core: {list}', {'list': values.map(percent).join(', ')}),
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
          Text(tr(picked == null ? 'Busiest: core {n}, {percent}' : 'Core {n}, {percent}', {'n': shown + 1, 'percent': percent(values[shown])}),
              style: typed(16, color: p.ink, bold: picked != null)),
        ]),
      ),
    );
  }
}

/// A measure: big number, notches and, if needed, a word that explains the color.
class MeasureField extends StatelessWidget {
  const MeasureField(this.vital, {super.key, required this.tone});
  final Vital vital;
  final Color tone;

  @override
  Widget build(BuildContext context) {
    final p = context.pal, narrow = compact(context);
    final word = switch (vital.level) { Level.normal => '', Level.warn => tr('warning'), Level.bad => tr('critical') };
    final vivid = vividOf(p, vital.level);
    return Container(
      constraints: const BoxConstraints(minHeight: 104),
      decoration: BoxDecoration(color: p.surf, border: Border(bottom: BorderSide(color: p.line))),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      child: MergeSemantics(
        child: Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // If they do not fit on the same line, the detail goes below.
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

/// Only the open page is built, so only that one queries the agent.
class _DevicePageState extends State<DevicePage> {
  String? _page; // null = the starting one
  static const _modules = '/modules', _status = '/status';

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
      messenger.showSnackBar(SnackBar(content: Text(tr('Encrypted connection turned on'))));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(tr('Something went wrong: {e}', {'e': e}))));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.store,
        builder: (context, _) {
          final store = widget.store;
          final d = store.devices.where((x) => x.id == widget.id).firstOrNull;
          if (d == null) return const Scaffold(); // just removed
          final s = store.stateOf(d);
          final base = context.pal;
          return Theme(
            // From here down everything takes the color of the device.
            data: _themed(base, base.device(d.color)),
            child: Builder(builder: (context) {
              final known = d.enabled && d.modules != null, pages = known ? d.pages : const <DeviceModule>[];
              // On a phone five fit at the bottom, Modules included: the others go behind "More".
              final room = MediaQuery.sizeOf(context).width < 600 ? 4 : 8;
              final shown = pages.length > room ? pages.sublist(0, room - 1) : pages, more = pages.sublist(shown.length);
              // Start from the measures. If it does not answer, that is where the reason shows.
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
                          DockItem(more.where((m) => m.id == page).firstOrNull?.name ?? tr('More'), () => _more(more),
                              selected: more.any((m) => m.id == page)),
                      ], first: DockItem(tr('Modules'), () => setState(() => _page = _modules), selected: page == _modules)),
              );
            }),
          );
        },
      );

  // The theme is rebuilt only when palette or color change, not at every reading.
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
      child: Text(tr('< home'), style: typed(18, color: color)));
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
      if (state.watch.strained) tr('under load'),
      if (v != null && !device.secure) tr('not encrypted'),
      // Non-breaking spaces inside each item: lines wrap only between one and the next.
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
                    child: Text(tr('Edit'), style: typed(18, color: ink))),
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
                Semantics(header: true, child: Text(tr('Cores'), style: typed(19, color: p.ink))),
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
                    ? tr('Update HomeLhub on {name}: the version there can no longer talk to this app.', {'name': device.name})
                    : tr('Update this app: {name} has a newer version.', {'name': device.name}),
                style: typed(18, color: p.ink)),
          ),
        EventLog(tr('Today here'), store: store, device: device),
      ]);
      return ColoredBox(
        color: fieldColors(p, device, state).back, // behind the status bar of the phone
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
          Text(tr('This agent can now encrypt the connection.'), style: typed(16, color: context.pal.ink, bold: false)),
          OutlinedButton(onPressed: onSecure, child: Text(tr('Encrypt now'))),
        ]),
      );
}

/// A band with the name, then the content.
class _Panel extends StatelessWidget {
  const _Panel({required this.device, required this.state, required this.child, this.scroll = true, this.onEdit});
  final bool scroll; // false if the content scrolls by itself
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
                    child: Text(tr('Edit'), style: typed(18, color: ink)))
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
