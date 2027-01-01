// The faces: typewritten eyes and mouth, plus a sign on the side that tells why.
import 'dart:async';
import 'dart:math';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'icons.dart';
import 'kit.dart';
import '../l10n.dart';
import 'theme.dart';

enum Mood {
  awake('awake'),
  music('playing music'),
  video('playing a video'),
  charging('charging'),
  sleepy('low battery'),
  weak('battery almost empty'),
  strained('under load'),
  hot('too hot'),
  surprise('something new'),
  laugh('laughing'),
  asleep('unreachable'),
  waiting('connecting'),
  unsure('to be checked');

  const Mood(this.label);
  final String label;
}

enum _Move { blink, twice, look, wink, only }

/// A gesture: how long it lasts and how long it rests afterwards, in milliseconds.
typedef _Gesture = (_Move, int, int);

List<_Gesture> _gestures(Mood m) => switch (m) {
      Mood.awake => const [
          (_Move.blink, 260, 3200), (_Move.look, 1700, 2600), (_Move.blink, 260, 2400),
          (_Move.twice, 520, 3000), (_Move.wink, 520, 2800),
        ],
      Mood.music => const [(_Move.only, 1500, 400)],
      Mood.video => const [(_Move.only, 3200, 900)],
      Mood.charging => const [(_Move.only, 1900, 500)],
      Mood.sleepy => const [(_Move.only, 3400, 900)],
      Mood.weak => const [(_Move.only, 2600, 2200)],
      Mood.strained => const [(_Move.only, 900, 500)],
      Mood.hot => const [(_Move.only, 1500, 500)],
      Mood.surprise => const [(_Move.only, 700, 900)],
      Mood.laugh => const [(_Move.only, 900, 0)],
      Mood.asleep => const [(_Move.only, 2800, 1800)],
      Mood.waiting => const [(_Move.only, 1000, 400)],
      Mood.unsure => const [(_Move.only, 1300, 2200)],
    };

/// With "reduce motion" it shows the moment that best explains the mood.
double _still(Mood m) => m == Mood.weak || m == Mood.charging ? .5 : 0;

class Face extends StatefulWidget {
  const Face(this.mood, {super.key, required this.size, this.color, this.ticklish = false});
  final Mood mood;
  final double size;
  final Color? color;
  final bool ticklish; // laughs if you tap it
  @override
  State<Face> createState() => _FaceState();
}

class _FaceState extends State<Face> {
  // Thirty frames per second, only during a gesture and without rebuilding anything: on a 120 Hz screen
  // a normal animation would make four times as many, for a face that is always there.
  static const _frame = Duration(milliseconds: 33);

  final _v = ValueNotifier(0.0); // from 0 to 1 within the gesture; at the ends it is the resting pose
  final _random = Random();
  Timer? _timer;
  int _step = 0, _laughs = 0;
  bool _calm = false;

  Mood get _mood => _laughs > 0 ? Mood.laugh : widget.mood;
  _Gesture get _gesture => _gestures(_mood)[_step % _gestures(_mood).length];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _calm = still(context);
    // Each one starts when it likes: they do not all blink together.
    _start(_random.nextInt(1500));
  }

  @override
  void didUpdateWidget(Face old) {
    super.didUpdateWidget(old);
    if (old.mood != widget.mood && _laughs == 0) {
      _step = 0;
      _start(0);
    }
  }

  void _start(int delay) {
    _timer?.cancel();
    _v.value = _calm ? _still(_mood) : 0;
    if (!_calm) _timer = Timer(Duration(milliseconds: delay), _play);
  }

  void _play() {
    final (_, length, rest) = _gesture;
    var at = 0;
    _timer = Timer.periodic(_frame, (t) {
      // App in the background or page covered: stay still where we are.
      if (!SchedulerBinding.instance.framesEnabled || !TickerMode.getValuesNotifier(context).value.enabled) return;
      at += _frame.inMilliseconds;
      if (at < length) {
        _v.value = at / length;
        return;
      }
      t.cancel();
      setState(() => _step = _laughs > 0 && --_laughs == 0 ? 0 : _step + 1); // the next gesture can be another one
      _v.value = 0;
      _timer = Timer(Duration(milliseconds: rest), _play);
    });
  }

  void _laugh() {
    setState(() {
      _laughs = 2;
      _step = 0;
    });
    _start(0);
    if (_calm) {
      _timer = Timer(const Duration(milliseconds: 1200), () {
        setState(() => _laughs = 0);
        _v.value = _still(_mood);
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _v.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? DefaultTextStyle.of(context).style.color ?? Colors.black;
    final face = Semantics(
      label: tr(widget.mood.label),
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size(widget.size * (_width + _slot(_mood)), widget.size),
          painter: _FacePainter(_mood, _gesture.$1, _v, widget.size, color),
        ),
      ),
    );
    return widget.ticklish ? GestureDetector(excludeFromSemantics: true, onTap: _laugh, child: face) : face;
  }
}

const _advance = .56, _width = _advance * 3; // in parts of the size, like all the measures below

/// Room next to the face for the note, the film, the z…
double _slot(Mood m) => switch (m) {
      Mood.music || Mood.video => .96,
      Mood.charging || Mood.hot => .88,
      Mood.strained => .58,
      Mood.asleep => 1.1,
      Mood.surprise => .56,
      _ => 0,
    };

class _Part {
  _Part(this.char);
  String char;
  double sx = 1, sy = 1, dx = 0, dy = 0;
  double? pupil;
}

typedef _Extra = ({String? px, double size, double x, double y, double alpha, double fill, int shift});

/// The pose of a mood at a given instant.
class _Pose {
  _Pose(Mood mood, _Move move, this.v) {
    switch (mood) {
      case Mood.awake:
        _awake(move);
      case Mood.music:
        _eyes('^');
        turn = sin(v * 2 * pi) * .09;
        dy = -.05 * sin(v * 2 * pi).abs();
        _rise('note', .5);
      case Mood.video:
        final d = _sides(.3);
        _eyes('o', (e) => e
          ..sx = 1.12
          ..sy = 1.12
          ..pupil = d * .085);
        mouth.sx = .8;
        _add('film', .66, shift: (v * 12).floor() % 12);
      case Mood.sleepy:
        // The eyelids come down slowly, then it wakes with a start.
        final lid = v < .68 ? 1 - _ease(_seg(0, .68)) : v < .76 ? _ease(_seg(.68, .76)) * 1.7 : 1.7 - .7 * _ease(_seg(.82, 1));
        final drop = 1 - min(1, lid);
        _eyes('•', (e) => e
          ..sy = .18 + .42 * lid
          ..sx = 1.1
          ..dy = .05 * drop);
        dy = .13 * drop - .05 * _bump(.68, .84);
        turn = .05 * drop;
      case Mood.weak:
        final yawn = _ease(_bump(.08, .8));
        _eyes('-', (e) => e.dy = -.07 * yawn);
        if (yawn > .12) {
          mouth
            ..char = 'o'
            ..sx = .7 + .4 * yawn
            ..sy = .4 + .95 * yawn
            ..dy = .02;
        }
        dy = -.05 * yawn + .12 * _bump(.8, 1);
        turn = -.05 * yawn;
      case Mood.charging:
        mouth
          ..char = 'u'
          ..dy = -.02;
        dy = -.05 * _bump(.8, 1);
        _add('bolt', .66, alpha: .28);
        _add('bolt', .66, fill: _ease(_seg(0, .8)));
      case Mood.strained:
        _eyes('>');
        right.char = '<';
        dx = sin(v * 8 * pi) * .03 * (1 - v * .5);
        // The drop runs down and disappears, then another one comes out at the top.
        v < .8
            ? _add('drop', .34, y: -.3 + .5 * _ease(_seg(.1, .75)), alpha: 1 - _seg(.6, .8))
            : _add('drop', .34, y: -.3, alpha: _seg(.8, 1));
      case Mood.hot:
        final puff = sin(v * 2 * pi);
        _eyes('>', (e) => e.dy = -.03 * puff);
        right.char = '<';
        mouth
          ..char = '~'
          ..dy = .1
          ..sx = 1 + .15 * puff;
        _rise('steam', .45);
      case Mood.surprise:
        final wide = 1 + .28 * _bump(0, 1);
        _eyes('o', (e) => e
          ..sx = wide
          ..sy = wide);
        mouth
          ..char = 'o'
          ..sx = .62
          ..sy = .62
          ..dy = .04;
        dy = -.2 * _bump(0, .6);
        _add(null, .9, x: -.1, y: -.1 * _bump(.1, .7)); // the exclamation mark
      case Mood.laugh:
        final ha = sin(v * 3 * pi);
        _eyes('>');
        right.char = '<';
        mouth
          ..char = 'u'
          ..sy = 1 + .35 * ha.abs();
        dy = -.11 * ha.abs();
        turn = .05 * ha;
      case Mood.asleep:
        _eyes('-');
        dy = .07 * sin(v * pi);
        for (var i = 0; i < 3; i++) {
          final q = (v + i / 3) % 1;
          _add(null, .34 + .36 * q, x: -.05 + .62 * q, y: .12 - .62 * q, alpha: min(1, q * 5) * (1 - ((q - .72) / .28).clamp(0, 1)));
        }
      case Mood.waiting:
        for (final (i, e) in [left, mouth, right].indexed) {
          e
            ..char = '.'
            ..dy = -.24 * _bump(i * .2, i * .2 + .45);
        }
      case Mood.unsure:
        _eyes('?');
        turn = .13 * sin(v * 2 * pi);
    }
  }

  final double v;
  final left = _Part('•'), mouth = _Part('_'), right = _Part('•');
  final extras = <_Extra>[];
  double turn = 0, dx = 0, dy = 0;

  double _seg(double a, double b) => ((v - a) / (b - a)).clamp(0.0, 1.0);
  double _bump(double a, double b) => max(0, sin(_seg(a, b) * pi));
  static double _ease(double x) => x * x * (3 - 2 * x);

  /// To one side and then the other, pausing a little.
  double _sides(double hold) => v < .5 ? -pow(_bump(0, .5), hold).toDouble() : pow(_bump(.5, 1), hold).toDouble();

  void _eyes(String char, [void Function(_Part)? also]) {
    for (final e in [left, right]) {
      e.char = char;
      also?.call(e);
    }
  }

  void _add(String? px, double size, {double x = 0, double y = 0, double alpha = 1, double fill = 1, int shift = 0}) =>
      extras.add((px: px, size: size, x: x, y: y, alpha: alpha.clamp(0, 1).toDouble(), fill: fill, shift: shift));

  /// Rises fading out, then a new one appears at the bottom.
  void _rise(String px, double height) => _add(px, .58,
      y: v < .8 ? -height * _ease(v / .8) : 0, alpha: v < .8 ? 1 - _ease(_seg(.35, .8)) : _seg(.8, 1));

  void _awake(_Move move) {
    switch (move) {
      case _Move.blink:
        left.sy = right.sy = 1 - .9 * sin(v * pi);
      case _Move.twice:
        left.sy = right.sy = 1 - .9 * sin(v * 2 * pi).abs();
      case _Move.look:
        final d = _sides(.35);
        left.dx = right.dx = d * .11;
        mouth.dx = d * .05;
      case _Move.wink:
        right.sy = 1 - .88 * pow(_bump(0, 1), .4);
        turn = .06 * sin(v * pi);
        mouth.dx = .04 * sin(v * pi);
      case _Move.only:
    }
  }
}

class _FacePainter extends CustomPainter {
  _FacePainter(this.mood, this.move, this.v, this.size, this.color) : super(repaint: v);
  final Mood mood;
  final _Move move;
  final ValueNotifier<double> v;
  final double size;
  final Color color;
  final _glyphs = <String, TextPainter>{};

  /// A character with its baseline at [at], centered horizontally or starting there.
  void _type(Canvas canvas, String char, double size, Offset at, {bool centered = true, double alpha = 1}) {
    TextPainter make() => TextPainter(
        text: TextSpan(text: char, style: typed(size, color: color.withValues(alpha: color.a * alpha), height: 1)),
        textDirection: TextDirection.ltr)
      ..layout();
    // The z change size all the time: keeping them aside would not help.
    final glyph = centered ? _glyphs[char] ??= make() : make();
    glyph.paint(canvas,
        at - Offset(centered ? glyph.width / 2 : 0, glyph.computeDistanceToActualBaseline(TextBaseline.alphabetic)));
    if (!centered) glyph.dispose();
  }

  @override
  void paint(Canvas canvas, Size _) {
    final pose = _Pose(mood, move, v.value), s = size, base = s * .78;
    canvas
      ..save()
      ..translate((_width / 2 + pose.dx) * s, base + (pose.dy - .25) * s)
      ..rotate(pose.turn)
      ..translate(-_width / 2 * s, .25 * s - base);
    for (final (i, part) in [pose.left, pose.mouth, pose.right].indexed) {
      canvas
        ..save()
        ..translate((_advance * (i + .5) + part.dx) * s, base + (part.dy - .28) * s)
        ..scale(part.sx, part.sy);
      _type(canvas, part.char, s, Offset(0, .28 * s));
      canvas.restore();
      if (part.pupil case final pupil?) {
        canvas.drawRect(
            Rect.fromCenter(center: Offset((_advance * (i + .5) + pupil) * s, base - .225 * s), width: .13 * s, height: .13 * s),
            Paint()..color = color);
      }
    }
    canvas.restore();
    for (final x in pose.extras) {
      if (x.alpha == 0) continue;
      if (x.px case final px?) {
        canvas
          ..save()
          ..translate((_width + .26 + x.x) * s, base + (x.y - .25 - x.size / 2) * s);
        paintPx(canvas, px, s * x.size, color.withValues(alpha: color.a * x.alpha), fill: x.fill, shift: x.shift);
        canvas.restore();
      } else {
        _type(canvas, mood == Mood.surprise ? '!' : 'z', s * x.size, Offset((_width + .2 + x.x) * s, base + x.y * s),
            centered: false, alpha: x.alpha);
      }
    }
  }

  @override
  bool shouldRepaint(_FacePainter o) => o.mood != mood || o.move != move || o.size != size || o.color != color;
}
