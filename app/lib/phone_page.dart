import 'package:material_ui/material_ui.dart';
import 'devices.dart';
import 'phone.dart';
import 'ui/icons.dart';
import 'ui/kit.dart';

/// Quale dispositivo dell'elenco e' questo telefono: le sue notifiche vanno a quell'agent.
class PhonePage extends StatefulWidget {
  const PhonePage({super.key, required this.store});
  final DeviceStore store;
  @override
  State<PhonePage> createState() => _PhonePageState();
}

class _PhonePageState extends State<PhonePage> {
  Map<String, dynamic> _status = {};
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _refresh); // al ritorno dalle impostazioni
    _refresh();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final s = await Phone.status();
    if (mounted) setState(() => _status = s);
  }

  Future<void> _select(String? id) async {
    final d = widget.store.devices.where((x) => x.id == id).firstOrNull;
    d == null ? await Phone.clear() : await Phone.use(d);
    await _refresh();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Tape('Notifiche di questo telefono', size: 17)),
        body: ListView(children: [
          const ListTile(title: Text('Quale dispositivo è questo telefono?')),
          for (final (id, name) in [
            ('', 'Nessuno (non inviare)'),
            for (final d in widget.store.devices) (d.id, d.name),
          ])
            ListTile(
              leading: Icon((_status['id'] ?? '') == id
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked),
              title: Text(name),
              selected: (_status['id'] ?? '') == id,
              onTap: () => _select(id),
            ),
          const Divider(),
          ListTile(
            title: const Text('Accesso alle notifiche'),
            subtitle: Text(_status['enabled'] == true ? 'Concesso' : 'Da concedere nelle impostazioni'),
            trailing: const Px('open'),
            onTap: Phone.openSettings,
          ),
          ListTile(
            title: const Text('Ultimo invio'),
            subtitle: Text('${_status['last'] ?? 'nessuno'}'),
            trailing: IconButton(
                tooltip: 'Aggiorna', onPressed: _refresh, icon: const Px('refresh')),
          ),
        ]),
      );
}
