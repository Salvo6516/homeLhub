// Look: ready-made and own palettes, every color in hex, with immediate effect.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'file_tools.dart';
import 'l10n.dart';
import 'palette.dart';
import 'settings.dart';
import 'ui/face.dart';
import 'ui/kit.dart';
import 'ui/icons.dart';
import 'ui/theme.dart';
import 'vitals.dart';

/// Opens the choice of the language. In "Settings" and, in "Agent only", in "This device".
class LanguageRow extends StatelessWidget {
  const LanguageRow(this.settings, {super.key});
  final Settings settings;

  static const _auto = 'auto';

  Future<void> _choose(BuildContext context) async {
    final now = settings.language ?? _auto;
    final chosen = await showDialog<String>(
      context: context,
      builder: (c) => SimpleDialog(title: Text(tr('Language')), children: [
        for (final (id, name) in [(_auto, tr('Automatic')), for (final l in languages.entries) (l.key, l.value)])
          ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
              title: Text(name),
              subtitle: id == _auto ? Text(tr('The one of this device, or English if it is not here.')) : null,
              selected: id == now,
              trailing: id == now ? const Px('check') : null,
              onTap: () => Navigator.pop(c, id)),
      ]),
    );
    if (chosen != null) settings.speak(chosen == _auto ? null : chosen);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: settings,
      builder: (context, _) =>
          NavRow(tr('Language'), languages[settings.language] ?? tr('Automatic'), () => _choose(context)));
}

class LookPage extends StatefulWidget {
  const LookPage({super.key, required this.settings});
  final Settings settings;
  @override
  State<LookPage> createState() => _LookPageState();
}

class _LookPageState extends State<LookPage> {
  Slot? _slot; // null: the one visible now
  final List<(Slot, String, AppPalette)> _undo = [];
  int _epoch = 0; // changes when the fields must be rewritten from scratch

  Settings get _s => widget.settings;
  void _say(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  void _set(Slot slot, AppPalette next, {bool step = true}) {
    if (step) _remember(slot);
    _s.edit(slot, next);
  }

  void _remember(Slot slot) {
    final now = _s.palette(slot);
    _undo.add((slot, now.name, now));
    if (_undo.length > 100) _undo.removeAt(0);
  }

  void _back() {
    final (slot, name, before) = _undo.removeLast();
    if (presets.any((p) => p.name == name)) {
      _s.choose(slot, name);
    } else if (_s.custom.any((p) => p.name == name)) {
      _s.choose(slot, name);
      _s.edit(slot, before);
    } else {
      _s.add(slot, before);
    }
    setState(() => _epoch++);
  }

  Future<void> _paste(Slot slot) async {
    final p = AppPalette.parse((await Clipboard.getData(Clipboard.kTextPlain))?.text);
    if (!mounted) return;
    if (p == null) return _say(tr('There is no valid palette in the clipboard.'));
    _remember(slot);
    _s.add(slot, p);
    setState(() => _epoch++);
  }

  Future<void> _rename(AppPalette p) async {
    final name = await askText(context, tr('Palette name'), tr('Rename'), initial: p.name);
    if (name != null) _s.rename(p, name);
  }

  Future<void> _pick(Slot slot, int i) async {
    _remember(slot);
    await showDialog<void>(
      context: context,
      builder: (_) => ListenableBuilder(
        listenable: _s,
        builder: (context, _) => Theme(
          data: appTheme(_s.palette(slot)),
          child: _Mixer(
              title: tr(AppPalette.roles[i]),
              color: _s.palette(slot).colors[i],
              onChanged: (c) => _set(slot, _s.palette(slot).withColor(i, c), step: false)),
        ),
      ),
    );
    if (mounted) setState(() => _epoch++);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _s,
        builder: (context, _) {
          final seen = _s.slotFor(dark: MediaQuery.platformBrightnessOf(context) == Brightness.dark);
          final slot = !_s.followSystem ? Slot.single : _slot ?? seen;
          final p = _s.palette(slot);
          return Theme(
            data: appTheme(p), // the page is the preview, even of the palette not in use now
            child: Builder(builder: (context) => _page(context, slot, p)),
          );
        },
      );

  Widget _page(BuildContext context, Slot slot, AppPalette p) {
    final problems = p.problems, mine = _s.isCustom(p);
    return Scaffold(
      appBar: AppBar(title: Tape(tr('Look')), actions: [
        IconButton(tooltip: tr('Undo change'), onPressed: _undo.isEmpty ? null : _back, icon: const Px('undo')),
        const SizedBox(width: 8),
      ]),
      body: ListView(padding: EdgeInsets.fromLTRB(16, 8, 16, 24 + MediaQuery.paddingOf(context).bottom), children: [
        _Sample(p),
        const SizedBox(height: 12),
        ToggleRow(
          title: tr('Follow the system'),
          detail: tr('One palette for the light theme and one for the dark'),
          value: _s.followSystem,
          onChanged: (v) {
            // Whoever stops following the system keeps the colors in front of them.
            if (!v) _s.choose(Slot.single, p.name);
            _s.follow(v);
          },
        ),
        if (_s.followSystem)
          Wrap(spacing: 8, children: [
            for (final (x, name) in [(Slot.dark, tr('Dark theme')), (Slot.light, tr('Light theme'))])
              ChoiceChip(label: Text(name), selected: x == slot, onSelected: (_) => setState(() { _slot = x; _epoch++; })),
          ]),
        const SizedBox(height: 20),
        _title(tr('Palette')),
        Wrap(spacing: 10, runSpacing: 10, children: [
          for (final x in _s.palettes)
            _Swatch(x, selected: x.name == p.name, onTap: () {
              _s.choose(slot, x.name);
              setState(() => _epoch++);
            }),
        ]),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: p.text));
                if (mounted) _say(tr('Palette copied as text.'));
              },
              child: Text(tr('Copy'))),
          OutlinedButton(onPressed: () => _paste(slot), child: Text(tr('Paste'))),
          if (mine) ...[
            OutlinedButton(onPressed: () => _rename(p), child: Text(tr('Rename'))),
            OutlinedButton(
                onPressed: () {
                  _remember(slot);
                  _s.remove(p);
                  setState(() => _epoch++);
                },
                child: Text(tr('Delete'))),
          ],
        ]),
        const SizedBox(height: 24),
        _title(tr('Colors')),
        Text(mine
            ? tr('Type a hex value or tap the color: it changes right away.')
            : tr(
                'Type a hex value or tap the color. The first change makes a copy of your own, {name} stays as '
                'it is.', {'name': p.shown})),
        const SizedBox(height: 12),
        if (problems.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(14),
            color: p.high,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('Hard to read'), style: typed(18, color: p.legible(p.ink, from: p.high))),
              for (final (name, _, ratio) in problems)
                Text(tr('{name}: {ratio}:1, it needs at least {min}:1', {'name': name, 'ratio': number(ratio, 1), 'min': number(4.5, 1)}),
                    style: TextStyle(color: p.on(p.high))),
              const SizedBox(height: 10),
              FilledButton(
                  onPressed: () {
                    _set(slot, p.fixed());
                    setState(() => _epoch++);
                  },
                  child: Text(tr('Fix the texts'))),
            ]),
          ),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 260, mainAxisExtent: 72, mainAxisSpacing: 10, crossAxisSpacing: 10),
          itemCount: AppPalette.roles.length,
          itemBuilder: (context, i) => _ColorField(
              key: ValueKey((slot, i, _epoch)),
              label: tr(AppPalette.roles[i]),
              color: p.colors[i],
              onPick: () => _pick(slot, i),
              onChanged: (c) => _set(slot, _s.palette(slot).withColor(i, c))),
        ),
      ]),
    );
  }

  Widget _title(String t) => Padding(
      padding: const EdgeInsets.only(bottom: 10), child: Semantics(header: true, child: Text(t, style: typed(20))));
}

/// Two fake fields: you see at once how name, numbers and bars will look.
class _Sample extends StatelessWidget {
  const _Sample(this.p);
  final AppPalette p;

  Widget _field(Color back, String name, Mood mood, num value) => Expanded(
        child: Container(
          color: back,
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(
                  child: Align(
                      alignment: Alignment.centerLeft, child: Tape(name, size: 17, color: p.on(back), ink: back))),
              Face(mood, size: 24, color: p.on(back)),
            ]),
            const SizedBox(height: 14),
            Text(percent(value), style: typed(38, color: p.on(back), height: 1)),
            const SizedBox(height: 6),
            SegBar(value, color: p.on(back), off: mix(back, p.on(back), .2), height: 13, segments: 16),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: Row(children: [
          _field(p.devices[0], tr('one'), Mood.awake, 34),
          _field(p.devices[1], tr('two'), Mood.music, 72),
        ]),
      );
}

class _Swatch extends StatelessWidget {
  const _Swatch(this.p, {required this.selected, required this.onTap});
  final AppPalette p;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: selected,
        child: Material(
          color: p.bg,
          shape: Border.all(width: 3, color: selected ? context.pal.ink : p.line),
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                for (final c in p.devices.take(4)) Container(width: 11, height: 24, color: c),
                const SizedBox(width: 10),
                Flexible(child: Text(p.shown, style: typed(16, color: p.legible(p.ink)))),
              ]),
            ),
          ),
        ),
      );
}

class _ColorField extends StatefulWidget {
  const _ColorField({super.key, required this.label, required this.color, required this.onPick, required this.onChanged});
  final String label;
  final Color color;
  final VoidCallback onPick;
  final ValueChanged<Color> onChanged;
  @override
  State<_ColorField> createState() => _ColorFieldState();
}

class _ColorFieldState extends State<_ColorField> {
  late final _text = TextEditingController(text: hexOf(widget.color));
  bool _wrong = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _typed(String t) {
    final c = parseHex(t);
    setState(() => _wrong = c == null);
    if (c != null && c != widget.color) widget.onChanged(c);
  }

  @override
  Widget build(BuildContext context) => Row(children: [
        Tooltip(
          message: tr('Adjust {label}', {'label': widget.label}),
          child: Material(
            color: widget.color,
            shape: Border.all(color: context.pal.line, width: 2),
            child: InkWell(onTap: widget.onPick, child: const SizedBox(width: 56, height: 56)),
          ),
        ),
        Expanded(
          child: TextField(
            controller: _text,
            onChanged: _typed,
            autocorrect: false,
            enableSuggestions: false,
            maxLength: 7,
            style: typed(18, color: context.pal.ink),
            decoration: InputDecoration(
                labelText: widget.label, counterText: '', errorText: _wrong ? tr('Example: #fe8019') : null, isDense: true),
          ),
        ),
      ]);
}

/// Hue, saturation and lightness with three sliders.
class _Mixer extends StatefulWidget {
  const _Mixer({required this.title, required this.color, required this.onChanged});
  final String title;
  final Color color;
  final ValueChanged<Color> onChanged;
  @override
  State<_Mixer> createState() => _MixerState();
}

class _MixerState extends State<_Mixer> {
  // Kept here: worked out from the color, a gray would lose its hue.
  late HSLColor _hsl = HSLColor.fromColor(widget.color);

  void _set(HSLColor c) {
    setState(() => _hsl = c);
    widget.onChanged(c.toColor());
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: SizedBox(
          width: 360,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              height: 72,
              alignment: Alignment.center,
              color: _hsl.toColor(),
              child: Text(hexOf(_hsl.toColor()), style: typed(22, color: context.pal.on(_hsl.toColor()))),
            ),
            for (final (name, value, end, apply) in <(String, double, double, HSLColor Function(double))>[
              (tr('Hue'), _hsl.hue, 360, _hsl.withHue),
              (tr('Saturation'), _hsl.saturation, 1, _hsl.withSaturation),
              (tr('Lightness'), _hsl.lightness, 1, _hsl.withLightness),
            ])
              Row(children: [
                SizedBox(width: 100, child: Text(name)),
                Expanded(
                    child: Slider(
                        value: value.clamp(0, end).toDouble(),
                        max: end,
                        semanticFormatterCallback: (v) => '$name ${(v / end * 100).round()}%',
                        onChanged: (v) => _set(apply(v)))),
              ]),
          ]),
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(context), child: Text(tr('Done')))],
      );
}
