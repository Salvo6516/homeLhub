// Colors of the app: 10 roles plus 6 colors for the devices, all editable in hex.
import 'dart:convert';
import 'dart:math';
import 'package:material_ui/material_ui.dart';
import 'l10n.dart';

int _rgb(Color c) => c.toARGB32() & 0xFFFFFF;
String hexOf(Color c) => '#${_rgb(c).toRadixString(16).padLeft(6, '0')}';

/// Accepts #rgb and #rrggbb, with or without the hash.
Color? parseHex(String text) {
  var t = text.trim().replaceFirst('#', '');
  if (!RegExp(r'^([0-9a-fA-F]{3}|[0-9a-fA-F]{6})$').hasMatch(t)) return null;
  if (t.length == 3) t = t.split('').map((x) => '$x$x').join();
  return Color(0xFF000000 | int.parse(t, radix: 16));
}

/// WCAG contrast ratio: a text needs at least 4.5.
double contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (max(x, y) + .05) / (min(x, y) + .05);
}

Color mix(Color a, Color b, double t) => Color.lerp(a, b, t)!;

class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette(this.name, this.colors) : assert(colors.length == 16);

  final String name;
  final List<Color> colors;

  /// The name on screen: the saved one never changes, or the chosen palette would be lost.
  String get shown => _light.containsKey(name) ? tr(_light[name]!) : name;
  static const _light = {'Gruvbox chiaro': 'Gruvbox light', 'Solarized chiaro': 'Solarized light'};

  static const roles = [
    'Background', 'Surface', 'High surface', 'Text', 'Dim text', 'Lines', 'Accent', 'Ok',
    'Warning', 'Error', 'Device 1', 'Device 2', 'Device 3', 'Device 4',
    'Device 5', 'Device 6',
  ];

  Color get bg => colors[0];
  Color get surf => colors[1];
  Color get high => colors[2];
  Color get ink => colors[3];
  Color get dim => colors[4];
  Color get line => colors[5];
  Color get accent => colors[6];
  Color get ok => colors[7];
  Color get warn => colors[8];
  Color get bad => colors[9];
  List<Color> get devices => colors.sublist(10);
  bool get dark => bg.computeLuminance() < ink.computeLuminance();

  /// [value] is the `color` field of a device: position in the palette, or (from 0xFF000000 up)
  /// a free color that does not change with the palette.
  Color device(int? value) =>
      (value ?? 0) >= 0xFF000000 ? Color(value!) : devices[(value ?? 0) % devices.length];

  /// Text on a colored field: the dark or light tone of the palette, pushed only as much as needed to be readable.
  Color on(Color field) {
    final (low, up) = dark ? (bg, ink) : (ink, bg);
    for (var i = 0; ; i++) {
      final a = mix(low, const Color(0xFF000000), i / 10), b = mix(up, const Color(0xFFFFFFFF), i / 10);
      final best = contrast(field, a) >= contrast(field, b) ? a : b;
      if (i == 10 || contrast(field, best) >= 5) return best;
    }
  }

  /// [c] moved toward the text color until it stands out from [from].
  Color legible(Color c, {Color? from, double ratio = 4.5}) {
    final back = from ?? bg;
    for (var i = 0; i < 10; i++) {
      final x = mix(c, ink, i / 10);
      if (contrast(x, back) >= ratio) return x;
    }
    return ink;
  }

  /// Palette of a device page: backgrounds slightly tinted with its color, which also acts as accent.
  AppPalette around(Color device) {
    final h = _Lch.of(device).h;
    Color tint(Color c, double chroma) => _Lch(_Lch.of(c).l, chroma, h).color;
    return AppPalette(name, [
      tint(bg, .018), tint(surf, .026), tint(high, .032), ink, dim, line, device, ...colors.sublist(7),
    ]);
  }

  /// Hues near [device], with the same lightness, to tell the measures apart.
  /// Those similar to warning and error are used only if no others are left.
  List<Color> tones(Color device, int count) {
    final base = _Lch.of(device);
    final alarms = [_Lch.of(warn).h, _Lch.of(bad).h];
    double far(double a, double b) => (((a - b) % 360 + 540) % 360 - 180).abs();
    const turns = [0.0, 45.0, -45.0, 64.0, 96.0, -64.0, -96.0, 128.0];
    bool safe(double t) => t == 0 || alarms.every((x) => far(base.h + t, x) > 24);
    final all = [
      for (final t in [...turns.where(safe), ...turns.where((t) => !safe(t))])
        _Lch(base.l, base.c * (t == 0 ? 1 : .85), base.h + t).color,
    ];
    return [for (var i = 0; i < count; i++) legible(all[i % all.length], from: surf, ratio: 2.2)];
  }

  /// Hard to read pairs, with the color to fix.
  List<(String, int, double)> get problems => [
        for (final (text, back, label) in [
          (3, 0, tr('Text on background')), (3, 1, tr('Text on surface')), (3, 2, tr('Text on high surface')),
          (4, 0, tr('Dim text on background')),
        ])
          if (contrast(colors[text], colors[back]) < 4.5) (label, text, contrast(colors[text], colors[back])),
      ];

  /// Moves the texts toward white or black until they can be read. Leaves the other colors alone.
  AppPalette fixed() {
    var out = this;
    for (final (text, backs) in const [(3, [0, 1, 2]), (4, [0])]) {
      double worst(Color c) => backs.map((b) => contrast(c, colors[b])).reduce(min);
      if (worst(colors[text]) >= 4.5) continue;
      const white = Color(0xFFFFFFFF), black = Color(0xFF000000);
      final end = worst(white) >= worst(black) ? white : black;
      var c = colors[text];
      for (var i = 1; i <= 20 && worst(c) < 4.5; i++) {
        c = mix(colors[text], end, i / 20);
      }
      out = out.withColor(text, c);
    }
    return out;
  }

  AppPalette withColor(int i, Color c) => AppPalette(name, [...colors]..[i] = c);
  AppPalette named(String n) => AppPalette(n, colors);

  Map<String, dynamic> toJson() => {'name': name, 'colors': [for (final c in colors) hexOf(c)]};
  String get text => const JsonEncoder.withIndent('  ').convert(toJson());

  /// Null if it is not a valid palette: it can also come from the clipboard.
  static AppPalette? parse(Object? j) {
    try {
      if (j is String) j = jsonDecode(j);
      if (j is! Map || j['name'] is! String || j['colors'] is! List) return null;
      final name = (j['name'] as String).trim();
      final colors = [for (final c in j['colors'] as List) c is String ? parseHex(c) : null];
      if (name.isEmpty || name.length > 40 || colors.length != 16 || colors.contains(null)) return null;
      return AppPalette(name, colors.cast<Color>());
    } on FormatException {
      return null;
    }
  }

  @override
  AppPalette copyWith() => this;
  @override
  AppPalette lerp(AppPalette? other, double t) => other == null
      ? this
      : AppPalette(t < .5 ? name : other.name,
          [for (var i = 0; i < 16; i++) mix(colors[i], other.colors[i], t)]);

  // Compared by value: so the theme animates only when it really changes.
  @override
  bool operator ==(Object other) =>
      other is AppPalette && other.name == name && Iterable<int>.generate(16).every((i) => other.colors[i] == colors[i]);
  @override
  int get hashCode => Object.hash(name, Object.hashAll(colors));
}

extension PaletteOf on BuildContext {
  AppPalette get pal {
    Localizations.maybeLocaleOf(this); // whoever uses the colors is also drawn again when the language changes
    return Theme.of(this).extension<AppPalette>() ?? presets.first;
  }
}

AppPalette _preset(String name, String hex) =>
    AppPalette(name, [for (final h in hex.split(' ')) Color(0xFF000000 | int.parse(h, radix: 16))]);

/// Values taken from the official repositories of the palettes.
final presets = [
  _preset('Gruvbox', '282828 3c3836 504945 ebdbb2 bdae93 665c54 fe8019 b8bb26 fabd2f fb4934 8ec07c fe8019 d3869b 83a598 b8bb26 a89984'),
  _preset('Catppuccin Mocha', '1e1e2e 313244 45475a cdd6f4 a6adc8 585b70 fab387 a6e3a1 f9e2af f38ba8 94e2d5 fab387 cba6f7 89b4fa a6e3a1 f5c2e7'),
  _preset('Nord', '2e3440 3b4252 434c5e eceff4 d8dee9 4c566a d08770 a3be8c ebcb8b bf616a 88c0d0 d08770 b48ead a3be8c 81a1c1 8fbcbb'),
  _preset('Tokyo Night', '1a1b26 24283b 3b4261 c0caf5 a9b1d6 545c7e ff9e64 9ece6a e0af68 f7768e 73daca ff9e64 bb9af7 7aa2f7 9ece6a 7dcfff'),
  _preset('Dracula', '282a36 353849 44475a f8f8f2 bfc4dc 6272a4 ffb86c 50fa7b f1fa8c ff5555 8be9fd ffb86c ff79c6 bd93f9 50fa7b 6272a4'),
  _preset('Rosé Pine', '191724 1f1d2e 403d52 e0def4 908caa 524f67 f6c177 9ccfd8 f6c177 eb6f92 9ccfd8 ebbcba c4a7e7 31748f 95b1ac 908caa'),
  _preset('Gruvbox chiaro', 'fbf1c7 ebdbb2 d5c4a1 3c3836 665c54 bdae93 af3a03 79740e b57614 9d0006 427b58 af3a03 8f3f71 076678 79740e 7c6f64'),
  _preset('Catppuccin Latte', 'eff1f5 e6e9ef ccd0da 4c4f69 5c5f77 acb0be fe640b 40a02b df8e1d d20f39 179299 fe640b 8839ef 1e66f5 40a02b ea76cb'),
  _preset('Rosé Pine Dawn', 'faf4ed f2e9e1 dfdad9 464261 6a6684 cecacd d7827e 286983 ea9d34 b4637a 56949f d7827e 907aa9 286983 6d8f89 797593'),
  _preset('Solarized chiaro', 'fdf6e3 eee8d5 ded8c5 073642 586e75 93a1a1 cb4b16 859900 b58900 dc322f 2aa198 cb4b16 6c71c4 268bd2 859900 d33682'),
];

/// OKLCH: lightness, chroma and hue as the eye sees them.
class _Lch {
  const _Lch(this.l, this.c, this.h);

  factory _Lch.of(Color color) {
    double lin(double x) => x <= .04045 ? x / 12.92 : pow((x + .055) / 1.055, 2.4).toDouble();
    double root(double x) => pow(x, 1 / 3).toDouble();
    final r = lin(color.r), g = lin(color.g), b = lin(color.b);
    final l = root(.4122214708 * r + .5363325363 * g + .0514459929 * b);
    final m = root(.2119034982 * r + .6806995451 * g + .1073969566 * b);
    final s = root(.0883024619 * r + .2817188376 * g + .6299787005 * b);
    final a = 1.9779984951 * l - 2.428592205 * m + .4505937099 * s;
    final q = .0259040371 * l + .7827717662 * m - .808675766 * s;
    return _Lch(.2104542553 * l + .793617785 * m - .0040720468 * s, sqrt(a * a + q * q), atan2(q, a) * 180 / pi);
  }

  final double l, c, h;

  /// If the color does not exist on a screen, reduce the chroma without changing lightness or hue.
  Color get color {
    double cube(double x) => x * x * x;
    double gamma(double x) => x <= .0031308 ? 12.92 * x : 1.055 * pow(x, 1 / 2.4) - .055;
    for (var chroma = c; ; chroma -= .004) {
      final k = max(0.0, chroma), a = k * cos(h * pi / 180), b = k * sin(h * pi / 180);
      final x = cube(l + .3963377774 * a + .2158037573 * b);
      final y = cube(l - .1055613458 * a - .0638541728 * b);
      final z = cube(l - .0894841775 * a - 1.291485548 * b);
      final rgb = [
        4.0767416621 * x - 3.3077115913 * y + .2309699292 * z,
        -1.2684380046 * x + 2.6097574011 * y - .3413193965 * z,
        -.0041960863 * x - .7034186147 * y + 1.707614701 * z,
      ];
      if (k == 0 || rgb.every((v) => v >= -.001 && v <= 1.001)) {
        final [r, g, n] = [for (final v in rgb) (gamma(v.clamp(0, 1).toDouble()) * 255).round()];
        return Color.fromARGB(255, r, g, n);
      }
    }
  }
}
