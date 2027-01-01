// Color fields: every device has one, big or small. Plus events and player.
import 'package:material_ui/material_ui.dart';
import '../devices.dart';
import '../l10n.dart';
import '../palette.dart';
import '../vitals.dart';
import 'face.dart';
import 'kit.dart';
import 'theme.dart';

/// Only one at a time: the most urgent wins. Surprise and plugged cable last briefly, then the previous one is back.
Mood moodOf(Device d, DeviceState s) {
  if (!d.enabled) return Mood.asleep;
  final v = s.vitals, w = s.watch;
  final playing = s.playing && s.media?['state'] == 'playing' ? (s.video ? Mood.video : Mood.music) : null;
  if (v == null) {
    return switch (s.status) {
      Status.online => w.surprised ? Mood.surprise : playing ?? Mood.awake,
      Status.pending => Mood.waiting,
      Status.offline => Mood.asleep,
      _ => Mood.unsure,
    };
  }
  if (w.surprised) return Mood.surprise;
  if (w.hot) return Mood.hot;
  if (w.strained) return Mood.strained;
  if (v.batteryLow) return Mood.weak;
  if (playing != null) return playing;
  if (!v.plugged && levelOf(Kind.battery, v.battery) != Level.normal) return Mood.sleepy;
  return w.justPlugged ? Mood.charging : Mood.awake;
}

String ago(DateTime t) {
  final m = DateTime.now().difference(t).inMinutes;
  if (m < 1) return tr('a few seconds');
  if (m < 60) return m == 1 ? tr('a minute') : tr('{n} minutes', {'n': m});
  return m < 120 ? tr('an hour') : tr('{n} hours', {'n': m ~/ 60});
}

/// Why a device shows no data. Empty if it is online.
String trouble(Device d, DeviceState s) => !d.enabled
    ? tr('turned off')
    : switch (s.status) {
        Status.online => d.outdated ? tr('needs an update') : d.ahead ? tr('newer than this app') : '',
        Status.pending => tr('connecting…'),
        Status.auth => tr('wrong token'),
        Status.identity => tr('identity to confirm'),
        Status.error => tr('error: {detail}', {'detail': s.detail ?? tr('unknown')}),
        Status.offline => s.seen && s.watch.downSince != null
            ? tr('no answer for {time}', {'time': ago(s.watch.downSince!)})
            : tr('no answer'),
      };

String uptime(num s) {
  final d = Duration(seconds: s.round());
  return [if (d.inDays > 0) tr('{n} d', {'n': d.inDays}), '${d.inHours % 24} h', if (d.inDays == 0) '${d.inMinutes % 60} min'].join(' ');
}

/// Colors of a field: those of the device, or the surface if it does not answer.
({Color back, Color ink, Color tape}) fieldColors(AppPalette p, Device d, DeviceState s) {
  if (!s.live || !d.enabled) {
    return (back: p.surf, ink: p.legible(p.dim, from: p.surf), tape: p.legible(p.dim, from: p.surf));
  }
  final back = p.device(d.color);
  return (back: back, ink: p.on(back), tape: p.on(back));
}

/// Label, value and notches on one line.
class BarRow extends StatelessWidget {
  const BarRow(this.vital, {super.key, required this.ink, required this.back, this.small = false});
  final Vital vital;
  final Color ink, back;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context); // the columns grow with the text
    return MergeSemantics(
        child: Row(children: [
          SizedBox(width: scale.scale(50), child: Text(vital.label, maxLines: 1, style: TextStyle(color: ink))),
          Expanded(child: SegBar(vital.value, color: ink, off: mix(back, ink, .2), height: small ? 13 : 18, segments: small ? 14 : 20)),
          SizedBox(
              width: scale.scale(48),
              child: Align(
                  alignment: Alignment.centerRight,
                  child: Rolling(vital.value, suffix: vital.kind == Kind.temp ? '°' : '%', style: typed(small ? 16 : 18, color: ink)))),
        ]),
      );
  }
}

class DeviceField extends StatelessWidget {
  const DeviceField(
      {super.key, required this.device, required this.state, this.big = false, this.onTap, this.top, this.side, this.minHeight = 0});
  final Device device;
  final DeviceState state;
  final bool big;
  final double minHeight;
  final VoidCallback? onTap;
  final Widget? top; // above the name
  final Widget? side; // next to the number, in place of the fixed bars

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width, p = context.pal, narrow = compact(context);
    final v = device.enabled ? state.vitals : null;
    final (:back, :ink, :tape) = fieldColors(p, device, state);
    // The face always leaves room for the name (no LayoutBuilder: it lives inside an IntrinsicHeight).
    final face = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: width * (narrow ? .36 : big ? .22 : .12)),
      child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.topRight,
          child: Face(moodOf(device, state), size: big ? (narrow ? 46 : 104) : 32, color: ink, ticklish: onTap == null)),
    );
    final name = Wrap(spacing: 14, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
      Tape(device.name, size: big ? (narrow ? 26 : 32) : 19, color: tape, ink: back, tilt: big ? -1.6 : 0),
      if (v?.battery != null)
        FittedBox(fit: BoxFit.scaleDown, child: BatteryMark(v!.battery!, plugged: v.plugged, color: ink)),
    ]);
    final bars = [
      for (final b in v?.bars(big: big) ?? const <Vital>[])
        Padding(padding: EdgeInsets.only(top: big ? 9 : 6), child: BarRow(b, ink: ink, back: back, small: !big)),
    ];
    Widget number(double size) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          // Already huge: it does not grow further with the system's larger text.
          MediaQuery.withNoTextScaling(
              child: Rolling(v!.headline.value,
                  style: typed(size, color: ink, height: .74).copyWith(letterSpacing: -size * .07))),
          SizedBox(height: big ? 8 : 4),
          Text('% ${v.headline.label}', style: typed(big ? 24 : 15, color: ink)),
        ]);
    final sick = trouble(device, state);
    final pad = big ? (narrow ? 18.0 : 26.0) : 18.0;

    final content = big
        ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: EdgeInsets.fromLTRB(pad, top == null ? pad : 6, pad, 0),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                ?top,
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      name,
                      const SizedBox(height: 10),
                      Text(
                          v == null
                              ? (sick.isEmpty ? tr('on') : sick)
                              : [
                                  if (v.os.isNotEmpty) v.os,
                                  if (v.uptime > 0) tr('on for {time}', {'time': uptime(v.uptime).replaceAll(' ', '\u00a0')}),
                                ].join(', '),
                          style: typed(16, color: ink, bold: false)),
                    ]),
                  ),
                  const SizedBox(width: 12),
                  face,
                ]),
              ]),
            ),
            const Spacer(),
            const SizedBox(height: 36),
            if (v != null) ...[
              Padding(
                padding: EdgeInsets.symmetric(horizontal: pad),
                child: narrow
                    ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        number(112),
                        const SizedBox(height: 6),
                        side ?? Column(children: bars),
                      ])
                    : Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                        number(158),
                        const SizedBox(width: 32),
                        Expanded(child: side ?? Column(mainAxisSize: MainAxisSize.min, children: bars)),
                      ]),
              ),
              const SizedBox(height: 18),
              Skyline(state.watch.history,
                  height: 92, color: state.watch.strained ? mix(back, p.bad, .75) : mix(back, ink, .28)),
            ] else
              Padding(
                padding: EdgeInsets.all(pad),
                child: Text(
                    !device.enabled
                        ? tr('To turn it back on open it and press Edit.')
                        : state.status == Status.auth
                            ? tr('Open it and fix the token from Edit.')
                            : state.status == Status.identity
                                ? tr(
                                    'The certificate is not the saved one: nothing was sent to it. Open it, '
                                    'press Edit and then Save to check it.')
                            : state.status == Status.error && state.canSecure
                            ? tr('Open it, press Edit and then Save to turn on encryption.')
                            : state.status == Status.offline
                                ? (state.detail ?? '')
                                : '',
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: ink)),
              ),
          ])
        : Padding(
            padding: EdgeInsets.symmetric(horizontal: pad, vertical: 15),
            child: Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: name), const SizedBox(width: 10), face]),
              const SizedBox(height: 12),
              if (v == null)
                Text(sick.isEmpty ? tr('on') : sick, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: ink))
              else
                Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  SizedBox(width: 82, child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.bottomLeft, child: number(52))),
                  Expanded(child: Column(mainAxisSize: MainAxisSize.min, children: bars)),
                ]),
            ]),
          );

    return AnimatedContainer(
      duration: still(context) ? Duration.zero : const Duration(milliseconds: 350),
      color: back,
      constraints: BoxConstraints(minHeight: minHeight),
      child: Material(
        type: MaterialType.transparency,
        child: onTap == null
            ? content
            : Semantics(button: true, child: InkWell(onTap: onTap, child: content)),
      ),
    );
  }
}

/// "What happened today": the events, each with the tag of its device.
class EventLog extends StatelessWidget {
  const EventLog(this.title, {super.key, required this.store, this.device, this.limit = 6});
  final String title;
  final DeviceStore store;
  final Device? device;
  final int limit;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    String two(int x) => x.toString().padLeft(2, '0');
    final events = store.eventsOf(device?.id).take(limit).toList();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(header: true, child: Text(title, style: typed(19, color: p.ink))),
        const SizedBox(height: 8),
        if (events.isEmpty)
          Text(tr('Nothing to report since you opened the app.'), style: TextStyle(color: p.legible(p.dim))),
        for (final e in events)
          if (store.devices.where((d) => d.id == e.device).firstOrNull case final d?)
            Container(
              decoration: BoxDecoration(border: Border(top: BorderSide(color: p.line))),
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(
                    width: 58,
                    child: Text('${two(e.time.hour)}:${two(e.time.minute)}',
                        style: typed(16, color: p.legible(p.dim), bold: false))),
                if (device == null)
                  Flexible(
                    child: Container(
                      margin: const EdgeInsets.only(right: 10),
                      padding: const EdgeInsets.fromLTRB(7, 2, 7, 0),
                      color: p.device(d.color),
                      child: Text(d.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: typed(16, color: p.on(p.device(d.color)))),
                    ),
                  ),
                Expanded(flex: 2, child: Text(e.text, style: typed(16, color: p.ink, bold: false))),
              ]),
            ),
      ]),
    );
  }
}

/// What is playing now, with the button to stop it.
class NowPlaying extends StatelessWidget {
  const NowPlaying({super.key, required this.store, required this.device});
  final DeviceStore store;
  final Device device;

  Future<void> _toggle(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await store.toggle(device);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal, media = store.stateOf(device).media ?? const {};
    final playing = media['state'] == 'playing', ink = p.legible(p.ink, from: p.high);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(children: [
        PushKey(playing ? 'pause' : 'play',
            tooltip: playing ? tr('Pause') : tr('Play'),
            onPressed: media['can']?['play_pause'] == true ? () => _toggle(context) : null),
        const SizedBox(width: 16),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${media['title'] ?? tr('Untitled')}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: typed(18, color: ink)),
            Text([media['artist'], tr('on {name}', {'name': device.name})].whereType<String>().join(', '),
                maxLines: 1, overflow: TextOverflow.ellipsis, style: typed(16, color: ink, bold: false)),
          ]),
        ),
      ]),
    );
  }
}
