// Pannelli Multimedia e Notifiche: si aggiornano solo mentre sono sullo schermo.
import 'dart:async';
import 'dart:typed_data';
import 'package:material_ui/material_ui.dart';
import 'devices.dart';

abstract class DevicePanel extends StatefulWidget {
  const DevicePanel({super.key, required this.store, required this.device});
  final DeviceStore store;
  final Device device;
}

abstract class _PanelState<T extends DevicePanel> extends State<T> {
  String get path;
  Map<String, String>? get query => null;
  Duration get every;
  Widget content(BuildContext context, Map<String, dynamic> data);

  /// Permette a un pannello di mettere qualcosa dietro al contenuto.
  Widget frame(BuildContext context, Widget child) => child;

  Map<String, dynamic>? data;
  String? error;
  Timer? _timer;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    refresh();
    _timer = Timer.periodic(every, (_) {
      final s = WidgetsBinding.instance.lifecycleState;
      if (s != AppLifecycleState.hidden && s != AppLifecycleState.paused) refresh();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> refresh() async {
    if (_busy) return;
    _busy = true;
    try {
      final r = await widget.store.request(widget.device, path, query: query);
      if (mounted) setState(() { data = r; error = null; });
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(top: 16),
        clipBehavior: Clip.antiAlias,
        child: frame(
          context,
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (data != null) content(context, data!),
                  if (data == null && error == null) const LinearProgressIndicator(),
                  if (error != null)
                    Builder(
                        builder: (c) =>
                            Text(error!, style: TextStyle(color: Theme.of(c).colorScheme.error))),
                ]),
          ),
        ),
      );
}

String clock(num seconds) =>
    '${seconds ~/ 60}:${(seconds % 60).floor().toString().padLeft(2, '0')}';

class MediaPanel extends DevicePanel {
  const MediaPanel({super.key, required super.store, required super.device});
  @override
  State<MediaPanel> createState() => _MediaPanelState();
}

class _MediaPanelState extends _PanelState<MediaPanel> {
  double? _seek;
  String? _player; // null = sceglie l'agent

  @override
  Map<String, String>? get query => _player == null ? null : {'player': _player!};

  Future<void> _setPosition(double v) async {
    await _send('seek', v.round());
    if (mounted) setState(() => _seek = null);
  }

  double? _volume; // valore scelto col dito, finche' l'agent non lo conferma

  @override
  Widget frame(BuildContext context, Widget child) => CoverBackground(
      store: widget.store,
      device: widget.device,
      art: data?['available'] == true ? data!['art'] as String? : null,
      active: data?['available'] == true,
      child: child);

  @override
  String get path => '/media/status';
  @override
  Duration get every => const Duration(seconds: 2);

  Future<void> _send(String action, [int? value]) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await widget.store.request(widget.device, '/media/command',
          post: true, query: {'action': action, if (value != null) 'value': '$value', 'player': ?_player});
      await refresh();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _setVolume(double v) async {
    await _send('volume', v.round());
    if (mounted) setState(() => _volume = null);
  }

  @override
  Widget content(BuildContext context, Map<String, dynamic> s) {
    final text = Theme.of(context).textTheme;
    final can = s['can'] as Map? ?? {};
    final active = s['available'] == true, playing = s['state'] == 'playing';
    final length = s['length_s'] as num?, position = s['position_s'] as num? ?? 0;
    final subtitle = active
        ? [s['artist'], s['album']].whereType<String>().join(' · ')
        : '${s['reason'] ?? ''}';
    final volume = (_volume ?? (s['volume_percent'] as num? ?? 0)).clamp(0, 100).toDouble();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('Multimedia${s['player'] == null ? '' : ' · ${s['player']}'}', style: text.labelLarge),
      if ((s['players'] as List? ?? []).length > 1)
        Wrap(spacing: 8, children: [
          for (final p in (s['players'] as List).whereType<String>())
            ChoiceChip(
                label: Text(p.replaceAll(RegExp(r'\.(exe|instance.*)$', caseSensitive: false), '')),
                selected: p == s['player'],
                onSelected: (_) {
                  setState(() => _player = p);
                  refresh();
                }),
        ]),
      const SizedBox(height: 8),
      Text(active ? '${s['title'] ?? 'Senza titolo'}' : 'Nessun lettore attivo', style: text.titleMedium),
      if (subtitle.isNotEmpty) Text(subtitle),
      if (active && length != null && length > 0) ...[
        const SizedBox(height: 12),
        if (can['seek'] == true)
          Slider(
              max: length.toDouble(),
              value: (_seek ?? position).clamp(0, length).toDouble(),
              semanticFormatterCallback: clock,
              onChanged: (v) => setState(() => _seek = v),
              onChangeEnd: _setPosition)
        else
          LinearProgressIndicator(value: (position / length).clamp(0, 1).toDouble()),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [Text(clock(_seek ?? position)), Text(clock(length))]),
      ],
      if (can['play_pause'] == true || can['next'] == true || can['previous'] == true)
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          IconButton(
              tooltip: 'Precedente',
              onPressed: can['previous'] == true ? () => _send('previous') : null,
              icon: const Icon(Icons.skip_previous)),
          IconButton.filled(
              tooltip: playing ? 'Pausa' : 'Riproduci',
              onPressed: can['play_pause'] == true ? () => _send('toggle') : null,
              icon: Icon(playing ? Icons.pause : Icons.play_arrow)),
          IconButton(
              tooltip: 'Successivo',
              onPressed: can['next'] == true ? () => _send('next') : null,
              icon: const Icon(Icons.skip_next)),
        ]),
      if (can['volume'] == true)
        Row(children: [
          if (can['mute'] == true)
            IconButton(
                tooltip: s['muted'] == true ? 'Riattiva audio' : 'Disattiva audio',
                onPressed: () => _send('mute'),
                icon: Icon(s['muted'] == true ? Icons.volume_off : Icons.volume_up))
          else
            const Icon(Icons.volume_up),
          Expanded(
            child: Slider(
              max: 100,
              value: volume,
              label: 'Volume',
              onChanged: (v) => setState(() => _volume = v),
              onChangeEnd: _setVolume,
            ),
          ),
          Text('${volume.round()}%'),
        ]),
    ]);
  }
}

/// Copertina del brano come sfondo: si riscarica solo quando cambia la chiave.
class CoverBackground extends StatefulWidget {
  const CoverBackground(
      {super.key, required this.store, required this.device, this.art, this.active = false, required this.child});
  final Widget child;
  final bool active;
  final DeviceStore store;
  final Device device;
  final String? art;
  @override
  State<CoverBackground> createState() => _CoverBackgroundState();
}

class _CoverBackgroundState extends State<CoverBackground> {
  Uint8List? _bytes;
  String? _loaded;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(CoverBackground old) {
    super.didUpdateWidget(old);
    _load();
  }

  Future<void> _load() async {
    final art = widget.art;
    if (art == null || art == _loaded || _busy) return;
    _busy = true;
    try {
      final bytes = await widget.store.requestBytes(widget.device, '/media/art', query: {'key': art});
      if (mounted) setState(() { _bytes = bytes; _loaded = art; });
    } catch (_) {
      // Si riprova al prossimo aggiornamento del pannello.
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final bytes = widget.art == null ? null : _bytes;
    // Sulla copertina il testo deve restare leggibile: tema scuro e un velo nero.
    final theme = bytes == null
        ? Theme.of(context)
        : ThemeData(
            colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal, brightness: Brightness.dark));
    return Theme(
      data: theme,
      child: Material(
        type: MaterialType.transparency,
        child: Stack(fit: StackFit.passthrough, children: [
          Positioned.fill(
            child: bytes == null
                ? (widget.active
                    ? Align(
                        alignment: Alignment.topRight,
                        child: Icon(Icons.music_note,
                            size: 160, color: theme.colorScheme.primary.withValues(alpha: .15)))
                    : const SizedBox.shrink())
                : Image.memory(bytes,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    excludeFromSemantics: true,
                    errorBuilder: (_, _, _) => const SizedBox.shrink()),
          ),
          if (bytes != null)
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: .25),
                      Colors.black.withValues(alpha: .65),
                      Colors.black.withValues(alpha: .85),
                    ],
                    stops: const [0, .45, 1],
                  ),
                ),
              ),
            ),
          ConstrainedBox(
              constraints: BoxConstraints(minHeight: bytes == null ? 0 : 360),
              child: widget.child),
        ]),
      ),
    );
  }
}

String when(int ms, {DateTime? now}) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms), n = now ?? DateTime.now();
  String two(int x) => x.toString().padLeft(2, '0');
  final time = '${two(d.hour)}:${two(d.minute)}';
  final today = d.year == n.year && d.month == n.month && d.day == n.day;
  return today ? time : '${two(d.day)}/${two(d.month)} $time';
}

class NotificationsPanel extends DevicePanel {
  const NotificationsPanel({super.key, required super.store, required super.device});
  @override
  State<NotificationsPanel> createState() => _NotificationsPanelState();
}

class _NotificationsPanelState extends _PanelState<NotificationsPanel> {
  @override
  String get path => '/notifications';
  @override
  Duration get every => const Duration(seconds: 4);

  @override
  Widget content(BuildContext context, Map<String, dynamic> s) {
    final text = Theme.of(context).textTheme;
    final items = s['items'] as List? ?? [];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('Notifiche${items.isEmpty ? '' : ' · ${items.length}'}', style: text.labelLarge),
      const SizedBox(height: 8),
      if (s['available'] != true)
        Text('${s['reason'] ?? 'Notifiche non disponibili.'}')
      else if (items.isEmpty)
        const Text('Nessuna notifica.'),
      for (final n in items) ...[
        const Divider(),
        Row(children: [
          Expanded(child: Text('${n['app'] ?? ''}', style: text.labelMedium)),
          if (n['time'] is int) Text(when(n['time'] as int), style: text.labelMedium),
        ]),
        if ('${n['title'] ?? ''}'.isNotEmpty) Text('${n['title']}', style: text.titleSmall),
        if ('${n['text'] ?? ''}'.isNotEmpty) Text('${n['text']}'),
      ],
    ]);
  }
}
