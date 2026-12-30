import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'backup_page.dart';
import 'device_form.dart';
import 'device_page.dart';
import 'devices.dart';
import 'look_page.dart';
import 'order_page.dart';
import 'phone.dart';
import 'phone_page.dart';
import 'settings.dart';
import 'ui/fields.dart';
import 'ui/icons.dart';
import 'ui/kit.dart';
import 'ui/theme.dart';
import 'updates.dart';
import 'palette.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    for (final (name, file) in const [('Courier Prime', 'CourierPrime'), ('Atkinson Hyperlegible', 'AtkinsonHyperlegible')]) {
      yield LicenseEntryWithLineBreaks([name], await rootBundle.loadString('fonts/$file-OFL.txt'));
    }
  });
  // Prima le preferenze: cosi' la prima schermata ha gia' i colori giusti.
  final settings = await Settings.open().catchError((_) => Settings());
  runApp(HomeLhubApp(store: DeviceStore(), settings: settings));
}

class HomeLhubApp extends StatefulWidget {
  const HomeLhubApp({super.key, required this.store, this.settings});
  final DeviceStore store;
  final Settings? settings;
  @override
  State<HomeLhubApp> createState() => _HomeLhubAppState();
}

class _HomeLhubAppState extends State<HomeLhubApp> {
  late final AppLifecycleListener _lifecycle;
  late final _settings = widget.settings ?? Settings();

  @override
  void initState() {
    super.initState();
    // In secondo piano non si interroga nessuno: risparmia batteria sui telefoni.
    _lifecycle = AppLifecycleListener(
        onShow: () {
          widget.store.start();
          Updates.check();
        },
        onHide: () {
          widget.store.stop();
          _settings.save();
        });
    Updates.check();
    widget.store.load().then((_) {
      if (mounted) widget.store.start();
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    widget.store.dispose();
    _settings.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _settings,
        builder: (context, _) => MaterialApp(
          title: 'HomeLhub',
          theme: appTheme(_settings.palette(_settings.slotFor(dark: false))),
          darkTheme: appTheme(_settings.palette(_settings.slotFor(dark: true))),
          home: HomePage(store: widget.store, settings: _settings),
        ),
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
                leading: const Px('down'),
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

/// Saluto, dispositivi accesi e orologio.
class Welcome extends StatelessWidget {
  const Welcome({super.key, required this.store});
  final DeviceStore store;

  @override
  Widget build(BuildContext context) => StreamBuilder(
        stream: Stream<void>.periodic(const Duration(seconds: 5)),
        builder: (context, _) {
          final now = DateTime.now(), p = context.pal;
          String two(int x) => x.toString().padLeft(2, '0');
          final greeting = now.hour >= 5 && now.hour < 13
              ? 'Buongiorno'
              : now.hour >= 13 && now.hour < 18
                  ? 'Buon pomeriggio'
                  : 'Buonasera';
          final online = store.devices.where((d) => d.enabled && store.stateOf(d).status == Status.online).length;
          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
            child: Row(children: [
              Expanded(
                child: Wrap(spacing: 16, crossAxisAlignment: WrapCrossAlignment.end, children: [
                  Text(greeting, style: typed(25, color: p.ink)),
                  if (store.devices.isNotEmpty) Text('$online ${online == 1 ? 'acceso' : 'accesi'} su ${store.devices.length}'),
                ]),
              ),
              Text('${two(now.hour)}:${two(now.minute)}', style: typed(30, color: p.ink)),
            ]),
          );
        },
      );
}

/// Chi sta nel campo grande: quello fissato, poi chi e' sotto sforzo, poi l'ultimo aperto.
Device featured(DeviceStore store, Settings settings) {
  final all = store.devices;
  bool online(Device d) => d.enabled && store.stateOf(d).vitals != null;
  return all.where((d) => d.id == settings.pinned).firstOrNull ??
      all.where((d) => online(d) && store.stateOf(d).watch.strained).firstOrNull ??
      all.where((d) => online(d) && d.id == settings.last).firstOrNull ??
      all.where(online).firstOrNull ??
      all.first;
}

class HomePage extends StatelessWidget {
  const HomePage({super.key, required this.store, required this.settings});
  final DeviceStore store;
  final Settings settings;

  void _open(BuildContext context, Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  void _device(BuildContext context, Device d) {
    settings.opened(d.id);
    _open(context, DevicePage(store: store, id: d.id));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([store, settings]),
        builder: (context, _) => Scaffold(
          extendBody: true,
          bottomNavigationBar: Dock([
            if (store.loaded && store.storageError == null)
              DockItem('Aggiungi', () => _open(context, DeviceForm(store: store)), selected: store.devices.isEmpty),
            DockItem('Aspetto', () => _open(context, LookPage(settings: settings))),
            if (store.devices.length > 1)
              DockItem('Riordina', () => _open(context, OrderPage(store: store, settings: settings))),
          ],
              trailing: PopupMenuButton<Widget>(
                tooltip: 'Altro',
                icon: Text('...', style: typed(24, color: context.pal.ink)),
                onSelected: (page) => _open(context, page),
                itemBuilder: (_) => [
                  PopupMenuItem(value: BackupPage(store: store), child: const Text('Esporta o importa')),
                  if (Phone.supported)
                    PopupMenuItem(value: PhonePage(store: store), child: const Text('Notifiche di questo telefono')),
                ],
              )),
          body: SafeArea(
            bottom: false,
            child: Column(children: [const UpdateBanner(), Welcome(store: store), Expanded(child: _body(context))]),
          ),
        ),
      );

  Widget _body(BuildContext context) {
    if (!store.loaded) return const SizedBox.shrink();
    if (store.storageError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Face(Mood.unsure, size: 64),
            const SizedBox(height: 20),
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
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Face(Mood.waiting, size: 72),
            SizedBox(height: 24),
            Text('Qui non abita ancora nessuno. Aggiungi il primo dispositivo con IP e token.', textAlign: TextAlign.center),
          ]),
        ),
      );
    }

    final p = context.pal;
    final first = featured(store, settings);
    final others = [for (final d in store.devices) if (d.id != first.id) d];
    final playing = [for (final d in store.devices) if (d.enabled && store.stateOf(d).playing) d];
    return LayoutBuilder(builder: (context, box) {
      final wide = !compact(context);
      final tall = wide ? (box.maxHeight * .66).clamp(400.0, 620.0) : 0.0;
      final hero = DeviceField(
          key: ValueKey(first.id),
          device: first, state: store.stateOf(first), big: true, minHeight: tall, onTap: () => _device(context, first));
      Widget small(Device d) => DeviceField(
          key: ValueKey(d.id), device: d, state: store.stateOf(d), onTap: () => _device(context, d));
      final log = EventLog('È successo oggi', store: store);
      final music = playing.isEmpty
          ? null
          : ColoredBox(
              color: p.high,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  for (final d in playing) NowPlaying(store: store, device: d),
                ]),
              ),
            );
      return SingleChildScrollView(
        padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
        child: wide
            ? FillView(
                height: box.maxHeight - MediaQuery.paddingOf(context).bottom,
                top: IntrinsicHeight(
                  child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Expanded(flex: 155, child: hero),
                    if (others.isNotEmpty)
                      Expanded(
                        flex: 100,
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          // Chi dorme occupa meno spazio di chi ha qualcosa da dire.
                          for (final d in others)
                            Expanded(flex: store.stateOf(d).vitals != null && d.enabled ? 2 : 1, child: small(d)),
                        ]),
                      ),
                  ]),
                ),
                bottom: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Expanded(flex: 155, child: log),
                  if (music != null) Expanded(flex: 100, child: music),
                ]),
              )
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                IntrinsicHeight(child: hero),
                for (final d in others) small(d),
                ?music,
                log,
              ]),
      );
    });
  }
}
