// Color and mark of each device.
import 'package:material_ui/material_ui.dart';
import 'devices.dart';
import 'l10n.dart';
import 'palette.dart';
import 'ui/icons.dart';
import 'ui/theme.dart';

class DeviceMark extends StatelessWidget {
  const DeviceMark(this.device, {super.key});
  final Device device;

  @override
  Widget build(BuildContext context) {
    final back = context.pal.device(device.color);
    return Container(
        width: 40, height: 40, color: back, alignment: Alignment.center,
        child: Px(Px.forType(device.type), color: context.pal.on(back)));
  }
}

/// The six palette colors, which follow the palette when it changes, or a free one in hex.
class ColorPicker extends StatefulWidget {
  const ColorPicker({super.key, required this.selected, required this.onSelected});
  final int? selected; // null = chosen automatically
  final ValueChanged<int> onSelected;
  @override
  State<ColorPicker> createState() => _ColorPickerState();
}

class _ColorPickerState extends State<ColorPicker> {
  late final bool _free = (widget.selected ?? 0) >= 0xFF000000;
  late final _hex = TextEditingController(text: _free ? hexOf(Color(widget.selected!)) : '');

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal, n = p.devices.length, now = widget.selected;
    final free = (now ?? 0) >= 0xFF000000;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr('Color'), style: typed(18, color: p.ink)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          for (final (i, c) in p.devices.indexed)
            Tooltip(
              message: tr('Palette color {i}', {'i': i + 1}),
              child: Semantics(
                button: true,
                selected: now != null && !free && now % n == i,
                child: Material(
                  color: c,
                  child: InkWell(
                    onTap: () {
                      _hex.clear();
                      widget.onSelected(i);
                    },
                    child: SizedBox.square(
                        dimension: 48,
                        child: now != null && !free && now % n == i
                            ? Center(child: Px('check', color: p.on(c)))
                            : null),
                  ),
                ),
              ),
            ),
          SizedBox(
            width: 190,
            child: TextField(
              controller: _hex,
              autocorrect: false,
              style: typed(18, color: p.ink),
              decoration: InputDecoration(
                  labelText: tr('Or a hex value'),
                  hintText: '#fe8019',
                  isDense: true,
                  prefixIcon: free
                      ? Padding(padding: const EdgeInsets.all(10), child: ColoredBox(color: Color(now!), child: const SizedBox.square(dimension: 24)))
                      : null),
              onChanged: (t) {
                final c = parseHex(t);
                if (c != null) widget.onSelected(c.toARGB32());
              },
            ),
          ),
        ]),
      ]),
    );
  }
}
