// Colore e icona di ogni dispositivo.
import 'package:material_ui/material_ui.dart';
import 'devices.dart';

/// Niente giallo, rosso e rosa: sono i colori degli avvisi.
const palette = [
  (Color(0xFF00897B), 'Verde acqua'),
  (Color(0xFF1E88E5), 'Azzurro'),
  (Color(0xFF8E5BD0), 'Viola'),
  (Color(0xFF43A047), 'Verde'),
  (Color(0xFF5C6BC0), 'Indaco'),
  (Color(0xFF0097A7), 'Ciano'),
  (Color(0xFF607D8B), 'Ardesia'),
  (Color(0xFF8D6E63), 'Marrone'),
];

class DeviceAvatar extends StatelessWidget {
  const DeviceAvatar(this.device, {super.key});
  final Device device;

  @override
  Widget build(BuildContext context) => CircleAvatar(
        radius: 16,
        backgroundColor: palette[(device.color ?? 0) % palette.length].$1,
        foregroundColor: Colors.white,
        child: Icon(
            switch (device.type) {
              'linux' => Icons.terminal,
              'windows' => Icons.desktop_windows,
              'android' => Icons.smartphone,
              _ => Icons.devices,
            },
            size: 18),
      );
}

class ColorPicker extends StatelessWidget {
  const ColorPicker({super.key, required this.selected, required this.onSelected});
  final int? selected; // null = scelto automaticamente
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Wrap(spacing: 4, children: [
          for (final (i, (color, name)) in palette.indexed)
            IconButton(
              tooltip: name,
              isSelected: selected == i,
              onPressed: () => onSelected(i),
              icon: Icon(selected == i ? Icons.check_circle : Icons.circle, color: color),
            ),
        ]),
      );
}
