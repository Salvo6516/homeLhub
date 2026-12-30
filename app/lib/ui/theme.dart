// Tema dell'app a partire dalla palette: spigoli vivi, testi da macchina da scrivere, tasti con spessore.
import 'package:material_ui/material_ui.dart';
import '../palette.dart';

const typewriter = 'Courier Prime';

TextStyle typed(double size, {Color? color, bool bold = true, double height = 1.15}) => TextStyle(
    fontFamily: typewriter,
    fontSize: size,
    height: height,
    color: color,
    fontWeight: bold ? FontWeight.w700 : FontWeight.w400);

const _square = RoundedRectangleBorder();

/// Spessore del tasto: una fascia in basso che sparisce quando lo si preme.
Widget _depth(BuildContext context, Set<WidgetState> states, Widget? child) => DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: Border(
            bottom: BorderSide(
                color: states.contains(WidgetState.pressed) || states.contains(WidgetState.disabled)
                    ? Colors.transparent
                    : Colors.black.withValues(alpha: .32),
                width: 4)),
      ),
      child: child,
    );

ThemeData appTheme(AppPalette p) {
  final scheme = ColorScheme(
    brightness: p.dark ? Brightness.dark : Brightness.light,
    primary: p.accent,
    onPrimary: p.on(p.accent),
    primaryContainer: mix(p.surf, p.accent, .28),
    onPrimaryContainer: p.legible(p.ink, from: mix(p.surf, p.accent, .28)),
    secondary: p.ink,
    onSecondary: p.bg,
    secondaryContainer: mix(p.surf, p.accent, .28),
    onSecondaryContainer: p.legible(p.ink, from: mix(p.surf, p.accent, .28)),
    error: p.legible(p.bad),
    onError: p.on(p.legible(p.bad)),
    surface: p.bg,
    onSurface: p.ink,
    onSurfaceVariant: p.legible(p.dim),
    surfaceContainerLowest: p.bg,
    surfaceContainerLow: p.surf,
    surfaceContainer: p.surf,
    surfaceContainerHigh: p.high,
    surfaceContainerHighest: p.high,
    outline: p.legible(p.dim),
    outlineVariant: p.line,
    inverseSurface: p.ink,
    onInverseSurface: p.bg,
    inversePrimary: p.accent,
    surfaceTint: Colors.transparent,
  );
  final base = ThemeData(
      colorScheme: scheme, fontFamily: 'Atkinson', scaffoldBackgroundColor: p.bg, extensions: [p]);
  final t = base.textTheme;
  final label = typed(16);
  ButtonStyle button(Color back, Color front) => ButtonStyle(
      shape: const WidgetStatePropertyAll(_square),
      textStyle: WidgetStatePropertyAll(label),
      minimumSize: const WidgetStatePropertyAll(Size(64, 48)),
      elevation: const WidgetStatePropertyAll(0),
      backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? p.surf : back),
      foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? scheme.onSurfaceVariant : front),
      backgroundBuilder: _depth);

  return base.copyWith(
    textTheme: t.copyWith(
      displaySmall: t.displaySmall?.merge(typed(34)),
      headlineSmall: t.headlineSmall?.merge(typed(26)),
      titleLarge: t.titleLarge?.merge(typed(22)),
      titleMedium: t.titleMedium?.merge(typed(19)),
      titleSmall: t.titleSmall?.merge(typed(17)),
      labelLarge: t.labelLarge?.merge(label),
      labelMedium: t.labelMedium?.merge(typed(14)),
      labelSmall: t.labelSmall?.merge(typed(13)),
      bodyMedium: t.bodyMedium?.copyWith(fontSize: 15),
      bodySmall: t.bodySmall?.copyWith(fontSize: 13),
    ),
    appBarTheme: AppBarTheme(
        backgroundColor: p.bg,
        foregroundColor: p.ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleSpacing: 12,
        titleTextStyle: typed(20, color: p.ink)),
    filledButtonTheme: FilledButtonThemeData(style: button(p.ink, p.on(p.ink))),
    outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
            shape: _square,
            minimumSize: const Size(64, 48),
            textStyle: label,
            foregroundColor: p.ink,
            side: BorderSide(color: scheme.outline, width: 2))),
    textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(shape: _square, textStyle: label, foregroundColor: p.ink)),
    iconButtonTheme: IconButtonThemeData(style: IconButton.styleFrom(shape: _square)),
    dialogTheme: DialogThemeData(
        backgroundColor: p.surf, shape: _square, titleTextStyle: typed(22, color: p.ink)),
    popupMenuTheme: PopupMenuThemeData(
        color: p.high, shape: _square, elevation: 6, labelTextStyle: WidgetStatePropertyAll(typed(16, color: p.ink))),
    snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: p.ink,
        shape: _square,
        contentTextStyle: typed(16, color: p.on(p.ink))),
    bannerTheme: MaterialBannerThemeData(backgroundColor: p.high, dividerColor: Colors.transparent),
    inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: p.surf,
        border: UnderlineInputBorder(borderRadius: BorderRadius.zero, borderSide: BorderSide(color: scheme.outline, width: 2)),
        enabledBorder:
            UnderlineInputBorder(borderRadius: BorderRadius.zero, borderSide: BorderSide(color: scheme.outline, width: 2)),
        focusedBorder:
            UnderlineInputBorder(borderRadius: BorderRadius.zero, borderSide: BorderSide(color: p.accent, width: 4))),
    chipTheme: base.chipTheme.copyWith(
        shape: _square,
        side: BorderSide.none,
        showCheckmark: false,
        backgroundColor: p.high,
        selectedColor: p.accent,
        // Dipende dallo stato il colore, non lo stile intero: le Chip risolvono solo quello.
        labelStyle: typed(15,
            color: WidgetStateColor.resolveWith(
                (s) => s.contains(WidgetState.selected) ? p.on(p.accent) : p.legible(p.ink, from: p.high)))),
    sliderTheme: SliderThemeData(
        trackHeight: 10,
        trackShape: const RectangularSliderTrackShape(),
        thumbShape: const _Block(),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 20),
        activeTrackColor: p.legible(p.accent, ratio: 3),
        inactiveTrackColor: mix(p.bg, p.ink, .18),
        thumbColor: p.ink),
    switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? p.on(p.accent) : scheme.outline),
        trackColor:
            WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.accent : p.surf),
        trackOutlineColor: WidgetStatePropertyAll(scheme.outline)),
    progressIndicatorTheme: ProgressIndicatorThemeData(
        color: p.legible(p.accent, ratio: 3), linearTrackColor: mix(p.bg, p.ink, .14), linearMinHeight: 6),
    tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(color: p.ink), textStyle: typed(14, color: p.on(p.ink))),
    dividerTheme: DividerThemeData(color: p.line, space: 1, thickness: 1),
    listTileTheme: ListTileThemeData(selectedColor: p.ink, selectedTileColor: scheme.primaryContainer, titleTextStyle: typed(17, color: p.ink)),
    badgeTheme: BadgeThemeData(backgroundColor: p.accent, textColor: p.on(p.accent)),
  );
}

/// Cursore: un tasto rettangolare.
class _Block extends SliderComponentShape {
  const _Block();
  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => const Size(12, 28);
  @override
  void paint(PaintingContext context, Offset center,
          {required Animation<double> activationAnimation,
          required Animation<double> enableAnimation,
          required bool isDiscrete,
          required TextPainter labelPainter,
          required RenderBox parentBox,
          required SliderThemeData sliderTheme,
          required TextDirection textDirection,
          required double value,
          required double textScaleFactor,
          required Size sizeWithOverflow}) =>
      context.canvas.drawRect(
          Rect.fromCenter(center: center, width: 12, height: 28), Paint()..color = sliderTheme.thumbColor!);
}
