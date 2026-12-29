import 'package:material_ui/material_ui.dart';
import 'appearance.dart';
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

/// Core, thread, frequenza e temperatura: solo cio' che il sistema lascia leggere.
String cpuDetails(Map cpu) {
  final cores = cpu['cores_physical'], threads = cpu['cores_logical'];
  final mhz = cpu['freq_mhz'], temperature = cpu['temperature_c'];
  return [
    if (cores is num) '$cores core',
    if (threads is num) '$threads thread',
    if (mhz is num) '${(mhz / 1000).toStringAsFixed(2)} GHz',
    if (temperature is num) '${temperature.round()} °C',
  ].join(' · ');
}

/// Una colonnina per ogni thread della CPU.
class CoreBars extends StatelessWidget {
  const CoreBars(this.values, {super.key});
  final List<num> values;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Semantics(
      label: 'Uso di ogni core: ${values.map((v) => '${v.round()}%').join(', ')}',
      child: Container(
        height: 36,
        margin: const EdgeInsets.only(top: 2, bottom: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final v in values)
            Expanded(
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 1),
                color: c.secondaryContainer,
                alignment: Alignment.bottomCenter,
                child: FractionallySizedBox(
                  heightFactor: (v / 100).clamp(0, 1).toDouble(),
                  child: ColoredBox(color: c.primary, child: const SizedBox.expand()),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

String gb(Object? bytes) => bytes is num ? '${(bytes / (1 << 30)).toStringAsFixed(1)} GB' : 'n/d';

String uptime(num s) {
  final d = Duration(seconds: s.round());
  return [if (d.inDays > 0) '${d.inDays} g', '${d.inHours % 24} h', '${d.inMinutes % 60} min'].join(' ');
}

class DevicePage extends StatefulWidget {
  const DevicePage({super.key, required this.store, required this.id});
  final DeviceStore store;
  final String id;
  @override
  State<DevicePage> createState() => _DevicePageState();
}

/// Barra in basso sul telefono, menu laterale su PC. Si costruisce solo la pagina
/// aperta, quindi solo lei interroga l'agent.
class _DevicePageState extends State<DevicePage> {
  String _page = 'dashboard';

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.store,
        builder: (context, _) {
          final store = widget.store;
          final d = store.devices.where((x) => x.id == widget.id).firstOrNull;
          if (d == null) return const Scaffold(); // appena rimosso
          final s = store.stateOf(d);
          final pages = [
            ('dashboard', 'Dashboard', Icons.speed),
            if (d.enabled && d.has('media')) ('media', 'Media', Icons.play_circle_outline),
            if (d.enabled && d.has('files')) ('files', 'File', Icons.folder_outlined),
            if (d.enabled && d.has('notifications'))
              ('notifications', 'Notifiche', Icons.notifications_outlined),
          ];
          final index = pages.indexWhere((p) => p.$1 == _page).clamp(0, pages.length - 1);
          final page = pages[index].$1;
          final wide = MediaQuery.sizeOf(context).width >= 700;
          final nav = pages.length > 1;
          void select(int i) => setState(() => _page = pages[i].$1);
          Widget icon((String, String, IconData) p) =>
              p.$1 == 'notifications' && (s.notifications ?? 0) > 0
                  ? Badge(label: Text('${s.notifications}'), child: Icon(p.$3))
                  : Icon(p.$3);

          final body = switch (page) {
            'files' => FilesPage(key: ValueKey(d.id), store: store, device: d),
            'media' => ListView(
                key: const ValueKey('media'),
                padding: const EdgeInsets.all(16),
                children: [MediaPanel(store: store, device: d)]),
            'notifications' => ListView(
                key: const ValueKey('notifications'),
                padding: const EdgeInsets.all(16),
                children: [NotificationsPanel(store: store, device: d)]),
            _ => ListView(
                key: const ValueKey('dashboard'),
                padding: const EdgeInsets.all(16),
                children: [
                  if (!d.enabled) const Text('Disattivato: riattivalo da Modifica.'),
                  if (s.detail != null) Text(s.detail!),
                  if (s.status == Status.auth)
                    const Text('Token mancante o errato: correggilo da Modifica.'),
                  if (s.status == Status.online) ..._stats(s.stats!),
                ]),
          };

          return Scaffold(
            // La pagina File ha gia' la sua barra in alto.
            appBar: page == 'files'
                ? null
                : AppBar(title: Row(children: [
                    DeviceAvatar(d),
                    const SizedBox(width: 12),
                    Flexible(child: Text(d.name, overflow: TextOverflow.ellipsis)),
                  ]), actions: [
                    Center(child: d.enabled ? StatusLabel(s.status) : const Text('disattivato')),
                    IconButton(
                      tooltip: 'Modifica',
                      icon: const Icon(Icons.edit_outlined),
                      onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                          builder: (_) => DeviceForm(store: store, device: d))),
                    ),
                  ]),
            body: wide && nav
                ? Row(children: [
                    SafeArea(
                      child: NavigationRail(
                        selectedIndex: index,
                        onDestinationSelected: select,
                        labelType: NavigationRailLabelType.all,
                        destinations: [
                          for (final p in pages)
                            NavigationRailDestination(icon: icon(p), label: Text(p.$2)),
                        ],
                      ),
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(child: body),
                  ])
                : body,
            bottomNavigationBar: wide || !nav
                ? null
                : NavigationBar(
                    selectedIndex: index,
                    onDestinationSelected: select,
                    destinations: [
                      for (final p in pages) NavigationDestination(icon: icon(p), label: p.$2),
                    ],
                  ),
          );
        },
      );
}

  List<Widget> _stats(Map<String, dynamic> t) {
    final cpu = t['cpu'] as Map? ?? {}, details = cpuDetails(cpu);
    final cores = (cpu['per_core_percent'] as List? ?? []).whereType<num>().toList();
    final ram = t['ram'], bat = t['battery'], dev = t['device'];
    return [
      if (dev != null) Text('${dev['os']} · acceso da ${uptime(dev['uptime_seconds'] ?? 0)}'),
      const SizedBox(height: 12),
      Metric('CPU', cpu['usage_percent']),
      if (cores.length > 1) CoreBars(cores),
      if (details.isNotEmpty) Text(details),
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
