// Componenti dell'app: etichetta, faccina, barrette, storico, batteria, tasto e barra delle pagine.
import 'dart:async';
import 'dart:math';
import 'dart:ui' show ImageFilter;
import 'package:material_ui/material_ui.dart';
import '../palette.dart';
import '../vitals.dart';
import 'icons.dart';
import 'theme.dart';

/// Una colonna sola: finestra stretta, o testo cosi' grande che due colonne non basterebbero.
bool compact(BuildContext context) =>
    MediaQuery.sizeOf(context).width < 760 * max(1, MediaQuery.textScalerOf(context).scale(16) / 16);

bool still(BuildContext context) => MediaQuery.maybeDisableAnimationsOf(context) ?? false;
Duration _motion(BuildContext context, int ms) => still(context) ? Duration.zero : Duration(milliseconds: ms);

/// Bordo tagliato di una striscia da etichettatrice.
class _Cut extends CustomClipper<Path> {
  const _Cut();
  @override
  Path getClip(Size s) {
    const d = 4.0;
    return Path()
      ..moveTo(0, 0)
      ..lineTo(s.width, 0)
      ..lineTo(s.width - d, s.height * .25)
      ..lineTo(s.width, s.height * .5)
      ..lineTo(s.width - d, s.height * .75)
      ..lineTo(s.width, s.height)
      ..lineTo(0, s.height)
      ..lineTo(d, s.height * .75)
      ..lineTo(0, s.height * .5)
      ..lineTo(d, s.height * .25)
      ..close();
  }

  @override
  bool shouldReclip(_Cut old) => false;
}

/// Il nome di qualcosa: un dispositivo, una pagina.
class Tape extends StatelessWidget {
  const Tape(this.text, {super.key, this.size = 20, this.color, this.ink, this.tilt = 0});
  final String text;
  final double size, tilt;
  final Color? color, ink;

  @override
  Widget build(BuildContext context) {
    final back = color ?? context.pal.ink;
    return Transform.rotate(
      angle: tilt * pi / 180,
      child: ClipPath(
        clipper: const _Cut(),
        child: ColoredBox(
          color: back,
          child: Padding(
            padding: EdgeInsets.fromLTRB(size * .55, size * .32, size * .55, size * .18),
            child: Text(text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: typed(size, color: ink ?? context.pal.on(back))),
          ),
        ),
      ),
    );
  }
}

enum Mood {
  awake('attivo'),
  music('suona musica'),
  strained('sotto sforzo'),
  weak('batteria quasi scarica'),
  asleep('non raggiungibile'),
  waiting('connessione in corso'),
  unsure('da controllare');

  const Mood(this.label);
  final String label;
}

/// Un segno di carattere, non un personaggio: occhi e bocca battuti a macchina.
class Face extends StatefulWidget {
  const Face(this.mood, {super.key, required this.size, this.color});
  final Mood mood;
  final double size;
  final Color? color;
  @override
  State<Face> createState() => _FaceState();
}

class _FaceState extends State<Face> with SingleTickerProviderStateMixin {
  late final _move = AnimationController(vsync: this, duration: const Duration(milliseconds: 480));
  Timer? _timer;
  int _ticks = Random().nextInt(5); // non battono tutte le ciglia insieme

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Brevi scatti ogni tanto invece di un'animazione continua: costa quasi nulla alla batteria.
    _timer?.cancel();
    _timer = still(context) ? null : Timer.periodic(const Duration(milliseconds: 1100), (_) => _tick());
  }

  void _tick() {
    if (!TickerMode.getValuesNotifier(context).value.enabled) return;
    _ticks++;
    final every = switch (widget.mood) {
      Mood.music || Mood.strained => 1,
      Mood.asleep || Mood.weak => 2,
      Mood.awake => 5,
      _ => 0,
    };
    if (every > 0 && _ticks % every == 0) _move.forward(from: 0);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _move.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? DefaultTextStyle.of(context).style.color, size = widget.size;
    final (left, right) = switch (widget.mood) {
      Mood.awake => ('•', '•'),
      Mood.music => ('^', '^'),
      Mood.strained => ('>', '<'),
      Mood.weak => (';', ';'),
      Mood.asleep => ('-', '-'),
      Mood.waiting => ('.', '.'),
      Mood.unsure => ('?', '?'),
    };
    final style = typed(size, color: color, height: 1).copyWith(letterSpacing: -size * .04);
    Widget glyph(String s) => Text(s, style: style, textScaler: TextScaler.noScaling);
    return Semantics(
      label: widget.mood.label,
      child: ExcludeSemantics(
        child: AnimatedBuilder(
          animation: _move,
          builder: (context, _) {
            final v = _move.value, wave = sin(v * pi);
            Widget eye(String s) => widget.mood == Mood.awake
                ? Transform.scale(scaleY: 1 - .9 * wave, child: glyph(s))
                : glyph(s);
            final face = Row(mainAxisSize: MainAxisSize.min, children: [
              eye(left), glyph('_'), eye(right),
              if (widget.mood == Mood.music) ...[SizedBox(width: size * .3), Px('note', size: size * .6, color: color)],
              if (widget.mood == Mood.asleep) Text(' z', style: typed(size * .7, color: color, height: 1), textScaler: TextScaler.noScaling),
            ]);
            return switch (widget.mood) {
              Mood.music => Transform.rotate(angle: sin(v * 2 * pi) * .09, child: face),
              Mood.strained => Transform.translate(offset: Offset(sin(v * 8 * pi) * size * .03, 0), child: face),
              Mood.asleep || Mood.weak => Transform.translate(offset: Offset(0, wave * size * .08), child: face),
              _ => face,
            };
          },
        ),
      ),
    );
  }
}

/// Un valore a tacche. Il numero accanto lo dice gia' a parole: per lo screen reader questa e' decorazione.
class SegBar extends StatelessWidget {
  const SegBar(this.value, {super.key, required this.color, required this.off, this.height = 16, this.segments = 20});
  final num? value;
  final Color color, off;
  final double height;
  final int segments;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(end: (value ?? 0).clamp(0, 100).toDouble()),
        duration: _motion(context, 700),
        curve: Curves.easeOutCubic,
        builder: (context, v, _) =>
            CustomPaint(size: Size(double.infinity, height), painter: _Segments(v, segments, color, off)),
      );
}

class _Segments extends CustomPainter {
  const _Segments(this.value, this.count, this.color, this.off);
  final double value;
  final int count;
  final Color color, off;

  @override
  void paint(Canvas canvas, Size size) {
    // Nei posti stretti meno tacche, mai tacche illeggibili.
    final n = min(count, max(4, size.width ~/ 7)), step = (size.width + 3) / n;
    final lit = value * n / 100;
    for (var i = 0; i < n; i++) {
      canvas.drawRect(Rect.fromLTWH(i * step, 0, step - 3, size.height),
          Paint()..color = Color.lerp(off, color, (lit - i + .5).floorToDouble().clamp(0, 1))!);
    }
  }

  @override
  bool shouldRepaint(_Segments o) => o.value != value || o.color != color || o.off != off || o.count != count;
}

/// Gli ultimi due minuti come profilo di una collina: entra da destra e scorre.
class Skyline extends StatelessWidget {
  const Skyline(this.values, {super.key, required this.color, this.height = 92});
  final List<double> values;
  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
      child: CustomPaint(size: Size(double.infinity, height), painter: _Skyline([...values], color)));
}

class _Skyline extends CustomPainter {
  const _Skyline(this.values, this.color);
  final List<double> values;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    final step = size.width / (Watch.length - 1), start = size.width - (values.length - 1) * step;
    final path = Path()..moveTo(start, size.height);
    for (final (i, v) in values.indexed) {
      path.lineTo(start + i * step, size.height - 2 - v.clamp(0, 100) / 100 * (size.height - 2));
    }
    canvas.drawPath(path..lineTo(size.width, size.height)..close(), Paint()..color = color);
  }

  @override
  bool shouldRepaint(_Skyline o) => o.color != color || !_same(o.values, values);
  static bool _same(List<double> a, List<double> b) =>
      a.length == b.length && Iterable<int>.generate(a.length).every((i) => a[i] == b[i]);
}

/// Un numero che scorre dal valore di prima a quello nuovo.
class Rolling extends StatelessWidget {
  const Rolling(this.value, {super.key, required this.style, this.suffix = ''});
  final num? value;
  final TextStyle style;
  final String suffix;

  @override
  Widget build(BuildContext context) => value == null
      ? Text('n/d', style: style, maxLines: 1)
      : TweenAnimationBuilder<double>(
          tween: Tween(end: value!.toDouble()),
          duration: _motion(context, 600),
          builder: (context, v, _) => Text('${v.round()}$suffix', style: style, maxLines: 1, softWrap: false));
}

class BatteryMark extends StatelessWidget {
  const BatteryMark(this.percent, {super.key, this.plugged = false, required this.color});
  final num percent;
  final bool plugged;
  final Color color;

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Batteria ${percent.round()}%${plugged ? ', collegata' : ''}',
        excludeSemantics: true,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          CustomPaint(size: const Size(37, 17), painter: _Battery(percent / 100, color)),
          const SizedBox(width: 7),
          if (plugged) Padding(padding: const EdgeInsets.only(right: 3), child: Px('bolt', size: 17, color: color)),
          Text('${percent.round()}%', style: typed(16, color: color)),
        ]),
      );
}

class _Battery extends CustomPainter {
  const _Battery(this.level, this.color);
  final double level;
  final Color color;
  @override
  void paint(Canvas canvas, Size s) {
    final p = Paint()..color = color;
    canvas
      ..drawRect(Rect.fromLTWH(1, 1, s.width - 5, s.height - 2),
          Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = 2)
      ..drawRect(Rect.fromLTWH(s.width - 3, 5, 3, s.height - 10), p)
      ..drawRect(Rect.fromLTWH(4, 4, (s.width - 11) * level.clamp(0, 1), s.height - 8), p);
  }

  @override
  bool shouldRepaint(_Battery o) => o.level != level || o.color != color;
}

/// Tasto con spessore: affonda quando lo si preme.
class PushKey extends StatefulWidget {
  const PushKey(this.icon, {super.key, required this.tooltip, required this.onPressed, this.color, this.width = 52, this.height = 46});
  final String icon, tooltip;
  final VoidCallback? onPressed;
  final Color? color;
  final double width, height;
  @override
  State<PushKey> createState() => _PushKeyState();
}

class _PushKeyState extends State<PushKey> {
  static const _depth = 5.0;
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final p = context.pal, on = widget.onPressed != null;
    final top = on ? widget.color ?? p.ink : mix(p.surf, p.ink, .16);
    final low = _down || !on;
    return Tooltip(
      message: widget.tooltip,
      child: Semantics(
        button: true,
        enabled: on,
        label: widget.tooltip,
        child: SizedBox(
          width: widget.width,
          height: widget.height + _depth,
          child: Stack(children: [
            Positioned(
                left: 0, right: 0, bottom: 0, height: widget.height,
                child: ColoredBox(color: mix(top, const Color(0xFF000000), .4))),
            AnimatedPositioned(
              duration: _motion(context, 70),
              left: 0, right: 0, height: widget.height,
              top: low ? _depth : 0,
              child: Material(
                color: top,
                child: InkWell(
                  onTap: widget.onPressed,
                  onHighlightChanged: (v) => setState(() => _down = v),
                  child: Center(child: Px(widget.icon, color: on ? p.on(top) : p.legible(p.dim, from: top, ratio: 3))),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class DockItem {
  const DockItem(this.label, this.onTap, {this.selected = false, this.count = 0, this.icon});
  final String label;
  final String? icon;
  final VoidCallback onTap;
  final bool selected;
  final int count;
}

/// Barra delle pagine: strisce da etichettatrice, quella aperta e' incollata un po' storta.
class Dock extends StatelessWidget {
  const Dock(this.items, {super.key, this.first, this.trailing});
  final DockItem? first; // staccata dalle altre
  final List<DockItem> items;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final narrow = MediaQuery.sizeOf(context).width < 600;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: ColoredBox(
          color: p.high.withValues(alpha: .8),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: narrow ? 6 : 22, vertical: 8),
              child: Row(children: [
                Expanded(
                  child: Row(
                    mainAxisAlignment: narrow && trailing == null ? MainAxisAlignment.center : MainAxisAlignment.start,
                    // Una accanto all'altra, quante che siano. Spazio in proporzione al nome: su un telefono stretto si stringono tutte allo stesso modo.
                    children: [
                      if (first case final f?) ...[
                        Flexible(flex: f.label.length + 3, child: _Strip(f, narrow)),
                        if (items.isNotEmpty)
                          Container(
                              width: 2,
                              height: 30,
                              margin: EdgeInsets.symmetric(horizontal: narrow ? 4 : 9),
                              color: p.legible(p.dim, from: p.high, ratio: 2)),
                      ],
                      for (final i in items)
                        Flexible(flex: i.label.length + 3 + (i.count > 0 ? 3 : 0), child: _Strip(i, narrow)),
                    ],
                  ),
                ),
                ?trailing,
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _Strip extends StatefulWidget {
  const _Strip(this.item, this.narrow);
  final DockItem item;
  final bool narrow;
  @override
  State<_Strip> createState() => _StripState();
}

class _StripState extends State<_Strip> {
  bool _over = false; // puntatore sopra, oppure tastiera

  @override
  Widget build(BuildContext context) {
    final p = context.pal, i = widget.item;
    final back = i.selected ? p.accent : p.bg;
    return MergeSemantics(
      child: Semantics(
        button: true,
        selected: i.selected,
        child: InkWell(
          onTap: i.onTap,
          onHover: (v) => setState(() => _over = v),
          onFocusChange: (v) => setState(() => _over = v),
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: widget.narrow ? 3 : 7, vertical: 2),
            child: AnimatedSlide(
              duration: _motion(context, 140),
              offset: Offset(0, _over && !i.selected ? -.08 : 0),
              child: AnimatedRotation(
                duration: _motion(context, 180),
                turns: i.selected ? -2.5 / 360 : 0,
                child: ClipPath(
                  clipper: const _Cut(),
                  child: AnimatedContainer(
                    duration: _motion(context, 180),
                    color: back,
                    height: 46,
                    padding: EdgeInsets.symmetric(horizontal: widget.narrow ? 9 : 18),
                    child: Center(
                      widthFactor: 1,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          if (i.icon case final icon?)
                            Padding(padding: const EdgeInsets.only(right: 9), child: Px(icon, size: 20, color: p.on(back))),
                          Text(i.label, style: typed(widget.narrow ? 15 : 18, color: p.on(back))),
                          if (i.count > 0)
                            Padding(
                              padding: const EdgeInsets.only(left: 6),
                              child: Container(
                                color: p.on(back),
                                padding: const EdgeInsets.fromLTRB(5, 3, 5, 1),
                                child: Text('${i.count}', style: typed(13, color: back)),
                              ),
                            ),
                        ]),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Due fasce che riempiono almeno la finestra: quella sotto si prende lo spazio che avanza.
class FillView extends StatelessWidget {
  const FillView({super.key, required this.height, required this.top, required this.bottom});
  final double height;
  final Widget top, bottom;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: BoxConstraints(minHeight: max(0, height)),
        child: IntrinsicHeight(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [top, Expanded(child: bottom)]),
        ),
      );
}

/// Interruttore: un blocco che scatta da una parte all'altra.
class ToggleRow extends StatelessWidget {
  const ToggleRow({super.key, required this.title, required this.detail, required this.value, required this.onChanged});
  final String title, detail;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.pal, back = value ? p.accent : p.surf;
    return MergeSemantics(
      child: Semantics(
        toggled: value,
        child: InkWell(
          onTap: () => onChanged(!value),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: typed(18, color: p.ink)),
                  Text(detail, style: TextStyle(color: p.legible(p.dim))),
                ]),
              ),
              const SizedBox(width: 16),
              AnimatedContainer(
                duration: _motion(context, 120),
                width: 66,
                height: 34,
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(color: back, border: Border.all(color: p.legible(p.dim), width: 2)),
                alignment: value ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(width: 26, color: value ? p.on(back) : p.legible(p.dim, from: back)),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Porta a un'altra pagina: nome e, sotto, come stanno le cose adesso.
class NavRow extends StatelessWidget {
  const NavRow(this.title, this.detail, this.onTap, {super.key});
  final String title, detail;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      subtitle: Text(detail, maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: Text('>', style: typed(22, color: context.pal.ink), semanticsLabel: ''),
      onTap: onTap);
}
