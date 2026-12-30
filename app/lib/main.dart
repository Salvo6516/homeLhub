import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'appearance.dart';
import 'backup_page.dart';
import 'device_form.dart';
import 'device_page.dart';
import 'devices.dart';
import 'order_page.dart';
import 'phone.dart';
import 'phone_page.dart';
import 'updates.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(HomeLhubApp(store: DeviceStore()));
}

class HomeLhubApp extends StatefulWidget {
  const HomeLhubApp({super.key, required this.store});
  final DeviceStore store;
  @override
  State<HomeLhubApp> createState() => _HomeLhubAppState();
}

class _HomeLhubAppState extends State<HomeLhubApp> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // In secondo piano non si interroga nessuno: risparmia batteria sui telefoni.
    _lifecycle = AppLifecycleListener(
        onShow: () {
          widget.store.start();
          Updates.check();
        },
        onHide: widget.store.stop);
    Updates.check();
    widget.store.load().then((_) {
      if (mounted) widget.store.start();
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    widget.store.dispose();
    super.dispose();
  }

  ThemeData _theme(Brightness b) =>
      ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal, brightness: b));

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'HomeLhub',
        theme: _theme(Brightness.light),
        darkTheme: _theme(Brightness.dark),
        home: HomePage(store: widget.store),
      );
}

class UpdateBanner extends StatelessWidget {
  const UpdateBanner({super.key});

  Future<void> _download(BuildContext context, Update u) async {
    final messenger = ScaffoldMessenger.of(context);
    var opened = false;
    try {
      opened = await launchUrl(u.url, mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!opened) messenger.showSnackBar(SnackBar(content: Text('Non riesco ad aprire ${u.url}')));
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: Updates.available,
        builder: (context, u, _) => u == null
            ? const SizedBox.shrink()
            : MaterialBanner(
                leading: const Icon(Icons.system_update_alt),
                content: Text("È disponibile HomeLhub ${u.version}."
                    "${Platform.isLinux ? ' Aggiorna il repository e rilancia makepkg -si.' : ''}"),
                actions: [
                  TextButton(onPressed: () => Updates.available.value = null, child: const Text('Più tardi')),
                  TextButton(
                      onPressed: () => _download(context, u),
                      child: Text(Platform.isLinux ? 'Novità' : 'Scarica')),
                ]),
      );
}

/// Saluto, dispositivi online e orologio.
class Welcome extends StatelessWidget {
  const Welcome({super.key, required this.store});
  final DeviceStore store;

  @override
  Widget build(BuildContext context) => StreamBuilder(
        stream: Stream<void>.periodic(const Duration(seconds: 5)),
        builder: (context, _) {
          final now = DateTime.now(), text = Theme.of(context).textTheme;
          String two(int x) => x.toString().padLeft(2, '0');
          final greeting = now.hour >= 5 && now.hour < 13
              ? 'Buongiorno'
              : now.hour >= 13 && now.hour < 18
                  ? 'Buon pomeriggio'
                  : 'Buonasera';
          final online = store.devices
              .where((d) => d.enabled && store.stateOf(d).status == Status.online)
              .length;
          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(greeting, style: text.headlineSmall),
                  if (store.devices.isNotEmpty)
                    Text('$online di ${store.devices.length} online'),
                ]),
              ),
              Text('${two(now.hour)}:${two(now.minute)}', style: text.displaySmall),
            ]),
          );
        },
      );
}

bool _playing(DeviceState s) =>
    s.status == Status.online &&
    s.media?['available'] == true &&
    (s.media?['state'] == 'playing' || s.media?['state'] == 'paused');

class _MiniPlayer extends StatelessWidget {
  const _MiniPlayer(this.store, this.device, this.media);
  final DeviceStore store;
  final Device device;
  final Map<String, dynamic> media;

  Future<void> _toggle(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await store.toggle(device);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final playing = media['state'] == 'playing';
    final line = [media['title'] ?? 'Senza titolo', media['artist']].whereType<String>().join(' · ');
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(children: [
        const Icon(Icons.music_note, size: 20),
        const SizedBox(width: 8),
        Expanded(child: Text(line, maxLines: 1, overflow: TextOverflow.ellipsis)),
        IconButton(
            tooltip: playing ? 'Pausa' : 'Riproduci',
            visualDensity: VisualDensity.compact,
            onPressed: media['can']?['play_pause'] == true ? () => _toggle(context) : null,
            icon: Icon(playing ? Icons.pause : Icons.play_arrow)),
      ]),
    );
  }
}

class HomePage extends StatelessWidget {
  const HomePage({super.key, required this.store});
  final DeviceStore store;

  void _open(BuildContext context, Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: store,
        builder: (context, _) => Scaffold(
          appBar: AppBar(title: const Text('HomeLhub'), actions: [
            IconButton(
              tooltip: 'Esporta o importa',
              icon: const Icon(Icons.import_export),
              onPressed: () => _open(context, BackupPage(store: store)),
            ),
            if (store.devices.length > 1)
              IconButton(
                tooltip: 'Riordina',
                icon: const Icon(Icons.swap_vert),
                onPressed: () => _open(context, OrderPage(store: store)),
              ),
            if (Phone.supported)
              IconButton(
                tooltip: 'Notifiche di questo telefono',
                icon: const Icon(Icons.notifications_outlined),
                onPressed: () => _open(context, PhonePage(store: store)),
              ),
          ]),
          floatingActionButton: store.loaded && store.storageError == null
              ? FloatingActionButton.extended(
                  onPressed: () => _open(context, DeviceForm(store: store)),
                  icon: const Icon(Icons.add),
                  label: const Text('Aggiungi'))
              : null,
          body: Column(children: [const UpdateBanner(), Welcome(store: store), Expanded(child: _body(context))]),
        ),
      );

  Widget _body(BuildContext context) {
    if (!store.loaded) return const Center(child: CircularProgressIndicator());
    if (store.storageError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text("Non riesco a leggere l'elenco dei dispositivi salvato."),
            const SizedBox(height: 8),
            Text(store.storageError!, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 16),
            FilledButton(onPressed: store.load, child: const Text('Riprova')),
          ]),
        ),
      );
    }
    if (store.devices.isEmpty) {
      return const Center(child: Text('Nessun dispositivo. Aggiungi il primo con IP e token.'));
    }
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 420,
          mainAxisExtent: store.devices.any((d) => _playing(store.stateOf(d))) ? 256 : 190,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12),
      itemCount: store.devices.length,
      itemBuilder: (context, i) {
        final d = store.devices[i];
        final s = store.stateOf(d);
        final stats = s.status == Status.online ? s.stats : null;
        return Card(
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => _open(context, DevicePage(store: store, id: d.id)),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  DeviceAvatar(d),
                  const SizedBox(width: 12),
                  Expanded(
                      child: Text(d.name,
                          overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleMedium)),
                  if (stats != null && (s.notifications ?? 0) > 0) ...[
                    Badge(
                        label: Text('${s.notifications}'),
                        child: const Icon(Icons.notifications_outlined, size: 20)),
                    const SizedBox(width: 16),
                  ],
                  d.enabled ? StatusLabel(s.status) : const Text('disattivato'),
                ]),
                const SizedBox(height: 12),
                if (stats != null) ...[
                  Metric('CPU', stats['cpu']?['usage_percent']),
                  Metric('RAM', stats['ram']?['usage_percent']),
                  if (stats['battery']?['percent'] != null) Metric('Batteria', stats['battery']['percent']),
                  if (_playing(s)) _MiniPlayer(store, d, s.media!),
                ] else
                  Text(s.detail ?? d.host, maxLines: 3, overflow: TextOverflow.ellipsis),
              ]),
            ),
          ),
        );
      },
    );
  }
}
