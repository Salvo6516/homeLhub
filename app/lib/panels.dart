// Media and Notifications panels: they refresh only while they are on screen.
import 'dart:async';
import 'dart:typed_data';
import 'package:material_ui/material_ui.dart';
import 'devices.dart';
import 'file_tools.dart' show confirm;
import 'l10n.dart';
import 'palette.dart';
import 'ui/icons.dart';
import 'ui/face.dart';
import 'ui/kit.dart';
import 'ui/theme.dart';

abstract class DevicePanel extends StatefulWidget {
  const DevicePanel({super.key, required this.store, required this.device});
  final DeviceStore store;
  final Device device;
}

abstract class PanelState<T extends DevicePanel> extends State<T> {
  String get path;
  Map<String, String>? get query => null;
  Duration get every;
  Widget content(BuildContext context, Map<String, dynamic> data);

  /// Lets a panel put something behind the content.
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
  Widget build(BuildContext context) => ColoredBox(
        color: context.pal.bg,
        child: frame(
          context,
          Padding(
            padding: const EdgeInsets.all(20),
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

class _MediaPanelState extends PanelState<MediaPanel> {
  double? _seek;
  String? _player; // null = the agent chooses

  @override
  Map<String, String>? get query => _player == null ? null : {'player': _player!};

  Future<void> _setPosition(double v) async {
    await _send('seek', v.round());
    if (mounted) setState(() => _seek = null);
  }

  double? _volume; // value chosen with the finger, until the agent confirms it

  @override
  Widget frame(BuildContext context, Widget child) => CoverBackground(
      store: widget.store,
      device: widget.device,
      art: data?['available'] == true ? data!['art'] as String? : null,
      active: data?['available'] == true,
      video: data?['kind'] == 'video',
      child: child);

  @override
  String get path => widget.device.at('media', 'status');
  @override
  Duration get every => const Duration(seconds: 2);

  Future<void> _send(String action, [int? value]) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await widget.store.request(widget.device, widget.device.at('media', 'command'),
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
    final can = s['can'] as Map? ?? {};
    final active = s['available'] == true, playing = s['state'] == 'playing';
    final length = s['length_s'] as num?, position = s['position_s'] as num? ?? 0;
    final subtitle = active
        ? [s['artist'], s['album']].whereType<String>().join(' · ')
        : '${s['reason'] ?? ''}';
    final volume = (_volume ?? (s['volume_percent'] as num? ?? 0)).clamp(0, 100).toDouble();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(tr('Media{player}', {'player': s['player'] == null ? '' : ' · ${s['player']}'}), style: typed(16)),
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
      Text(active ? '${s['title'] ?? tr('Untitled')}' : tr('No active player'), style: typed(28)),
      if (subtitle.isNotEmpty) Text(subtitle, style: typed(17, bold: false)),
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
            children: [Text(clock(_seek ?? position), style: typed(16)), Text(clock(length), style: typed(16))]),
      ],
      if (can['play_pause'] == true || can['next'] == true || can['previous'] == true)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            PushKey('previous',
                tooltip: tr('Previous'), onPressed: can['previous'] == true ? () => _send('previous') : null),
            const SizedBox(width: 12),
            PushKey(playing ? 'pause' : 'play',
                tooltip: playing ? tr('Pause') : tr('Play'),
                width: 84,
                height: 58,
                color: context.pal.accent,
                onPressed: can['play_pause'] == true ? () => _send('toggle') : null),
            const SizedBox(width: 12),
            PushKey('next', tooltip: tr('Next'), onPressed: can['next'] == true ? () => _send('next') : null),
          ]),
        ),
      if (can['volume'] == true)
        Row(children: [
          if (can['mute'] == true)
            IconButton(
                tooltip: s['muted'] == true ? tr('Unmute') : tr('Mute'),
                onPressed: () => _send('mute'),
                icon: Px(s['muted'] == true ? 'mute' : 'volume'))
          else
            const Padding(padding: EdgeInsets.all(12), child: Px('volume')),
          Expanded(
            child: Slider(
              max: 100,
              value: volume,
              label: tr('Volume'),
              onChanged: (v) => setState(() => _volume = v),
              onChangeEnd: _setVolume,
            ),
          ),
          SizedBox(width: 54, child: Text('${volume.round()}%', textAlign: TextAlign.right, style: typed(17))),
        ]),
    ]);
  }
}

/// Track cover as background: downloaded again only when the key changes.
class CoverBackground extends StatefulWidget {
  const CoverBackground(
      {super.key, required this.store, required this.device, this.art, this.active = false, this.video = false, required this.child});
  final Widget child;
  final bool active, video;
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
      final bytes = await widget.store.requestBytes(widget.device, widget.device.at('media', 'art'), query: {'key': art});
      if (mounted) setState(() { _bytes = bytes; _loaded = art; });
    } catch (_) {
      // Try again at the next refresh of the panel.
    } finally {
      _busy = false;
    }
  }

  (AppPalette, ThemeData)? _cover;
  ThemeData _onCover(AppPalette p) {
    if (_cover?.$1 != p) {
      const black = Color(0xFF000000), white = Color(0xFFFFFAF0);
      final theme = appTheme(AppPalette(p.name, [black, mix(black, white, .16), mix(black, white, .24), white,
          mix(black, white, .8), mix(black, white, .4), ...p.colors.sublist(6)]));
      _cover = (p, theme.copyWith(
          sliderTheme: theme.sliderTheme.copyWith(inactiveTrackColor: white.withValues(alpha: .35))));
    }
    return _cover!.$2;
  }

  @override
  Widget build(BuildContext context) {
    final bytes = widget.art == null ? null : _bytes;
    // On the cover the text must stay readable: light on a black veil, with the accent of the device.
    final p = context.pal, theme = bytes == null ? Theme.of(context) : _onCover(p);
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
                        child: Px(widget.video ? 'film' : 'note', size: 170, color: mix(p.bg, p.accent, .22)))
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
              constraints: BoxConstraints(minHeight: bytes == null ? 0 : 460),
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

class _NotificationsPanelState extends PanelState<NotificationsPanel> {
  @override
  String get path => widget.device.at('notifications', 'list');
  @override
  Duration get every => const Duration(seconds: 4);

  final _gone = <String>{}; // already deleted, even if a reading in progress still contains them

  /// An older agent gives no id, and neither do some fixed Android notifications: those cannot be deleted.
  static String? _id(Object? n) => n is Map && n['id'] is String ? n['id'] as String : null;

  Future<void> _dismiss(List<String> ids) async {
    setState(() => _gone.addAll(ids));
    try {
      final r = await widget.store.dismiss(widget.device, ids);
      if (mounted) setState(() => data = r);
    } catch (e) {
      if (!mounted) return;
      setState(() => _gone.removeAll(ids));
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _dismissAll(List<String> ids) async {
    if (await confirm(context, tr('Delete all notifications?'),
            tr('They disappear from {name} too.', {'name': widget.device.name}), tr('Delete')) &&
        mounted) {
      await _dismiss(ids);
    }
  }

  @override
  Widget content(BuildContext context, Map<String, dynamic> s) {
    final text = Theme.of(context).textTheme;
    final items = [for (final n in s['items'] as List? ?? []) if (!_gone.contains(_id(n))) n];
    final ids = [for (final n in items) ?_id(n)];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text(tr('Notifications{count}', {'count': items.isEmpty ? '' : ' · ${items.length}'}), style: typed(24)),
        if (ids.length > 1) TextButton(
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              onPressed: () => _dismissAll(ids),
              child: Text(tr('Delete all'))),
      ]),
      const SizedBox(height: 12),
      if (s['available'] != true)
        Text('${s['reason'] ?? tr('Notifications not available.')}')
      else if (items.isEmpty)
        Column(children: [
          SizedBox(height: 40),
          Face(Mood.awake, size: 56),
          SizedBox(height: 16),
          Text(tr('No notifications.')),
        ]),
      for (final n in items) ...[
        const Divider(),
        SizedBox(height: _id(n) == null ? 12 : 0), // the button already has its own space
        Row(children: [
          Expanded(
              child: Align(
                  alignment: Alignment.centerLeft,
                  child: Tape('${n['app'] ?? ''}', size: 14, color: context.pal.accent))),
          const SizedBox(width: 10),
          if (n['time'] is int) Text(when(n['time'] as int), style: typed(15, bold: false)),
          if (_id(n) case final id?)
            IconButton(tooltip: tr('Delete'), icon: const Px('close', size: 16), onPressed: () => _dismiss([id])),
        ]),
        const SizedBox(height: 6),
        if ('${n['title'] ?? ''}'.isNotEmpty) Text('${n['title']}', style: text.titleSmall),
        if ('${n['text'] ?? ''}'.isNotEmpty) Text('${n['text']}'),
        const SizedBox(height: 12),
      ],
    ]);
  }
}
