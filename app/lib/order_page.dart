import 'package:material_ui/material_ui.dart';
import 'appearance.dart';
import 'devices.dart';
import 'palette.dart';
import 'settings.dart';
import 'ui/icons.dart';
import 'ui/kit.dart';

class OrderPage extends StatelessWidget {
  const OrderPage({super.key, required this.store, required this.settings});
  final DeviceStore store;
  final Settings settings;

  Future<void> _move(BuildContext context, int i, int by) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await store.move(i, by);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Ordine non salvato: $e')));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Tape('Riordina')),
        body: ListenableBuilder(
          listenable: Listenable.merge([store, settings]),
          builder: (context, _) => ListView(padding: const EdgeInsets.symmetric(vertical: 8), children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Text('La puntina tiene un dispositivo sempre nel campo grande. '
                  "Senza, ci va l'ultimo che hai aperto, o chi è sotto sforzo."),
            ),
            for (final (i, d) in store.devices.indexed)
              ListTile(
                leading: DeviceMark(d),
                title: Text(d.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                      tooltip: settings.pinned == d.id ? 'Togli la puntina' : 'Tieni in primo piano',
                      isSelected: settings.pinned == d.id,
                      style: settings.pinned == d.id
                          ? IconButton.styleFrom(backgroundColor: context.pal.accent, foregroundColor: context.pal.on(context.pal.accent))
                          : null,
                      icon: const Px('pin'),
                      onPressed: () => settings.pin(settings.pinned == d.id ? null : d.id)),
                  IconButton(
                      tooltip: 'Su', icon: const Px('up'), onPressed: i == 0 ? null : () => _move(context, i, -1)),
                  IconButton(
                      tooltip: 'Giù',
                      icon: const Px('down'),
                      onPressed: i == store.devices.length - 1 ? null : () => _move(context, i, 1)),
                ]),
              ),
          ]),
        ),
      );
}
