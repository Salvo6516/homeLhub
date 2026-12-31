// "Modifica lista": chi c'e' in casa, in che ordine, e l'elenco da portare altrove.
import 'package:material_ui/material_ui.dart';
import 'appearance.dart';
import 'backup_page.dart';
import 'device_form.dart';
import 'devices.dart';
import 'file_tools.dart' show askText;
import 'palette.dart';
import 'settings.dart';
import 'ui/icons.dart';
import 'ui/kit.dart';
import 'ui/theme.dart';

class ListPage extends StatelessWidget {
  const ListPage({super.key, required this.store, required this.settings});
  final DeviceStore store;
  final Settings settings;

  void _open(BuildContext context, Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  Future<void> _try(BuildContext context, Future<void> Function() work) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await work();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Operazione non riuscita: $e')));
    }
  }

  Future<void> _rename(BuildContext context, Device d) async {
    final name = (await askText(context, 'Rinomina', 'Rinomina', initial: d.name))?.trim();
    if (name == null || name.isEmpty || name == d.name || !context.mounted) return;
    await _try(context, () => store.rename(d.id, name));
  }

  Future<void> _remove(BuildContext context, Device d) async {
    if (!await confirmRemoval(context, d) || !context.mounted) return;
    await _try(context, () async {
      await removeDevice(store, d);
      if (settings.pinned == d.id) settings.pin(null);
    });
  }

  Widget _row(BuildContext context, int i, Device d) {
    final pinned = settings.pinned == d.id, accent = context.pal.accent;
    final actions = Row(mainAxisSize: MainAxisSize.min, children: [
      IconButton(
          tooltip: pinned ? 'Togli la puntina' : 'Tieni in primo piano',
          isSelected: pinned,
          style: pinned ? IconButton.styleFrom(backgroundColor: accent, foregroundColor: context.pal.on(accent)) : null,
          icon: const Px('pin'),
          onPressed: () => settings.pin(pinned ? null : d.id)),
      IconButton(
          tooltip: 'Su',
          icon: const Px('up'),
          onPressed: i == 0 ? null : () => _try(context, () => store.move(i, -1))),
      IconButton(
          tooltip: 'Giù',
          icon: const Px('down'),
          onPressed: i == store.devices.length - 1 ? null : () => _try(context, () => store.move(i, 1))),
      IconButton(tooltip: 'Rinomina', icon: const Px('edit'), onPressed: () => _rename(context, d)),
      IconButton(tooltip: 'Togli', icon: const Px('trash'), onPressed: () => _remove(context, d)),
    ]);
    final name = Text(d.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: typed(18, color: context.pal.ink));
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Row(children: [
        DeviceMark(d),
        const SizedBox(width: 16),
        Expanded(
          child: compact(context)
              // Cinque azioni accanto al nome non gli lascerebbero posto.
              ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  name,
                  Transform.translate(offset: const Offset(-12, 0), child: actions),
                ])
              : Row(children: [Expanded(child: name), actions]),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Tape('Modifica lista')),
        body: ListenableBuilder(
          listenable: Listenable.merge([store, settings]),
          builder: (context, _) => ListView(padding: const EdgeInsets.symmetric(vertical: 8), children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Text(store.devices.isEmpty ? 'Ancora nessun dispositivo.' : 'La puntina tiene un dispositivo sempre nel campo grande. '
                  "Senza, ci va l'ultimo che hai aperto, o chi è sotto sforzo."),
            ),
            for (final (i, d) in store.devices.indexed)
              _row(context, i, d),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                // Con un elenco illeggibile, aggiungere lo sovrascriverebbe.
                if (store.loaded && store.storageError == null)
                  FilledButton(
                      onPressed: () => _open(context, DeviceForm(store: store)),
                      child: const Text('Aggiungi un dispositivo')),
                const SizedBox(height: 10),
                OutlinedButton(
                    onPressed: () => _open(context, BackupPage(store: store)), child: const Text('Esporta o importa')),
              ]),
            ),
          ]),
        ),
      );
}
