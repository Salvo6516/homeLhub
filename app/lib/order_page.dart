import 'package:material_ui/material_ui.dart';
import 'appearance.dart';
import 'devices.dart';

class OrderPage extends StatelessWidget {
  const OrderPage({super.key, required this.store});
  final DeviceStore store;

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
        appBar: AppBar(title: const Text('Riordina')),
        body: ListenableBuilder(
          listenable: store,
          builder: (context, _) => ListView(children: [
            for (final (i, d) in store.devices.indexed)
              ListTile(
                leading: DeviceAvatar(d),
                title: Text(d.name),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                      tooltip: 'Su',
                      icon: const Icon(Icons.arrow_upward),
                      onPressed: i == 0 ? null : () => _move(context, i, -1)),
                  IconButton(
                      tooltip: 'Giù',
                      icon: const Icon(Icons.arrow_downward),
                      onPressed: i == store.devices.length - 1 ? null : () => _move(context, i, 1)),
                ]),
              ),
          ]),
        ),
      );
}
