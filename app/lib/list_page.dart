// "Edit list": who is at home, in what order, and the list to take elsewhere.
import 'package:material_ui/material_ui.dart';
import 'appearance.dart';
import 'backup_page.dart';
import 'device_form.dart';
import 'devices.dart';
import 'file_tools.dart' show askText;
import 'l10n.dart';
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
      messenger.showSnackBar(SnackBar(content: Text(tr('Something went wrong: {e}', {'e': e}))));
    }
  }

  Future<void> _rename(BuildContext context, Device d) async {
    final name = (await askText(context, tr('Rename'), tr('Rename'), initial: d.name))?.trim();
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
          tooltip: pinned ? tr('Unpin') : tr('Pin to the front'),
          isSelected: pinned,
          style: pinned ? IconButton.styleFrom(backgroundColor: accent, foregroundColor: context.pal.on(accent)) : null,
          icon: const Px('pin'),
          onPressed: () => settings.pin(pinned ? null : d.id)),
      IconButton(
          tooltip: tr('Up'),
          icon: const Px('up'),
          onPressed: i == 0 ? null : () => _try(context, () => store.move(i, -1))),
      IconButton(
          tooltip: tr('Down'),
          icon: const Px('down'),
          onPressed: i == store.devices.length - 1 ? null : () => _try(context, () => store.move(i, 1))),
      IconButton(tooltip: tr('Rename'), icon: const Px('edit'), onPressed: () => _rename(context, d)),
      IconButton(tooltip: tr('Remove'), icon: const Px('trash'), onPressed: () => _remove(context, d)),
    ]);
    final name = Text(d.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: typed(18, color: context.pal.ink));
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Row(children: [
        DeviceMark(d),
        const SizedBox(width: 16),
        Expanded(
          child: compact(context)
              // Five actions next to the name would leave it no room.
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
        appBar: AppBar(title: Tape(tr('Edit list'))),
        body: ListenableBuilder(
          listenable: Listenable.merge([store, settings]),
          builder: (context, _) => ListView(padding: const EdgeInsets.symmetric(vertical: 8), children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Text(store.devices.isEmpty ? tr('No devices yet.') : tr(
                  'The pin keeps a device always in the big field. Without it, that is the last one you opened, '
                  'or whoever is under load.')),
            ),
            for (final (i, d) in store.devices.indexed)
              _row(context, i, d),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                // With an unreadable list, adding would overwrite it.
                if (store.loaded && store.storageError == null)
                  FilledButton(
                      onPressed: () => _open(context, DeviceForm(store: store)),
                      child: Text(tr('Add a device'))),
                const SizedBox(height: 10),
                OutlinedButton(
                    onPressed: () => _open(context, BackupPage(store: store)), child: Text(tr('Export or import'))),
              ]),
            ),
          ]),
        ),
      );
}
