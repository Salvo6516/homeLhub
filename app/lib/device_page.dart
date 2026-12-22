import 'package:material_ui/material_ui.dart';
import 'device_form.dart';
import 'devices.dart';
import 'files_page.dart';
import 'panels.dart';

class StatusLabel extends StatelessWidget {
  const StatusLabel(this.status, {super.key});
  final Status status;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final (text, color) = switch (status) {
      Status.pending => ('connessione…', c.outline),
      Status.online => ('online', c.primary),
      Status.auth => ('token errato', c.error),
      Status.error => ('errore', c.error),
      Status.offline => ('offline', c.outline),
    };
    return Text(text, style: TextStyle(color: color));
  }
}

class Metric extends StatelessWidget {
  const Metric(this.label, this.value, {super.key, this.detail});
  final String label;
  final Object? value; // null = non leggibile su questo sistema
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final v = value is num ? value as num : null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(label, overflow: TextOverflow.ellipsis)),
          Text([?detail, v == null ? 'n/d' : '${v.round()}%'].join(' · ')),
        ]),
        const SizedBox(height: 4),
        LinearProgressIndicator(value: ((v ?? 0) / 100).clamp(0, 1).toDouble()),
      ]),
    );
  }
}

String gb(Object? bytes) => bytes is num ? '${(bytes / (1 << 30)).toStringAsFixed(1)} GB' : 'n/d';

String uptime(num s) {
  final d = Duration(seconds: s.round());
  return [if (d.inDays > 0) '${d.inDays} g', '${d.inHours % 24} h', '${d.inMinutes % 60} min'].join(' ');
}

class DevicePage extends StatelessWidget {
  const DevicePage({super.key, required this.store, required this.id});
  final DeviceStore store;
  final String id;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final d = store.devices.where((x) => x.id == id).firstOrNull;
          if (d == null) return const Scaffold(); // appena rimosso
          final s = store.stateOf(d);
          return Scaffold(
            appBar: AppBar(title: Text(d.name), actions: [
              Center(child: StatusLabel(s.status)),
              IconButton(
                tooltip: 'Modifica',
                icon: const Icon(Icons.edit_outlined),
                onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => DeviceForm(store: store, device: d))),
              ),
            ]),
            body: ListView(padding: const EdgeInsets.all(16), children: [
              if (s.detail != null) Text(s.detail!),
              if (s.status == Status.auth) const Text('Token mancante o errato: correggilo da Modifica.'),
              if (s.status == Status.online) ...[
                ..._stats(s.stats!),
                Card(
                  margin: const EdgeInsets.only(top: 16),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    leading: const Icon(Icons.folder_outlined),
                    title: const Text('File'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(builder: (_) => FilesPage(store: store, device: d))),
                  ),
                ),
                MediaPanel(store: store, device: d),
                NotificationsPanel(store: store, device: d),
              ],
            ]),
          );
        },
      );

  List<Widget> _stats(Map<String, dynamic> t) {
    final ram = t['ram'], bat = t['battery'], dev = t['device'];
    return [
      if (dev != null) Text('${dev['os']} · acceso da ${uptime(dev['uptime_seconds'] ?? 0)}'),
      const SizedBox(height: 12),
      Metric('CPU', t['cpu']?['usage_percent'],
          detail: t['cpu']?['temperature_c'] is num ? '${(t['cpu']['temperature_c'] as num).round()} °C' : null),
      Metric('RAM', ram?['usage_percent']),
      for (final g in t['gpus'] as List? ?? []) ...[
        Metric('GPU ${g['name'] ?? ''}', g['usage_percent']),
        Metric('VRAM', g['vram_usage_percent'],
            detail: '${gb(g['vram_used_bytes'])} / ${gb(g['vram_total_bytes'])}'),
      ],
      for (final k in t['disks'] as List? ?? [])
        Metric('Disco ${k['mountpoint']}', k['usage_percent'],
            detail: '${gb(k['used_bytes'])} / ${gb(k['total_bytes'])}'),
      if (bat?['percent'] != null)
        Metric('Batteria', bat['percent'], detail: bat['plugged'] == true ? 'collegata' : null),
    ];
  }
}
