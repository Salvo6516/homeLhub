import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'appimage.dart';
import 'device_form.dart';
import 'device_page.dart';
import 'devices.dart';
import 'l10n.dart';
import 'local_agent.dart';
import 'phone.dart';
import 'settings.dart';
import 'settings_page.dart';
import 'this_device_page.dart';
import 'ui/fields.dart';
import 'ui/icons.dart';
import 'ui/face.dart';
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
  // Preferences first: so the first screen already has the right colors.
  final settings = await Settings.open().catchError((_) => Settings());
  runApp(HomeLhubApp(store: DeviceStore(), settings: settings, agent: LocalAgent.forPlatform()));
}

class HomeLhubApp extends StatefulWidget {
  const HomeLhubApp({super.key, required this.store, this.settings, this.agent});
  final DeviceStore store;
  final Settings? settings;
  final LocalAgent? agent;
  @override
  State<HomeLhubApp> createState() => _HomeLhubAppState();
}

class _HomeLhubAppState extends State<HomeLhubApp> {
  late final AppLifecycleListener _lifecycle;
  late final _settings = widget.settings ?? Settings();

  @override
  void initState() {
    super.initState();
    _settings.addListener(_speak);
    // In the background nobody is queried: it saves battery on phones.
    _lifecycle = AppLifecycleListener(
        onShow: () {
          _poll();
          Updates.check();
          // The language of the system may have changed in the meantime.
          if (_settings.language == null) setState(() => useLanguage(null));
          _speak();
        },
        onHide: () {
          widget.store.stop();
          _settings.save();
        });
    Updates.check();
    try {
      AppImage.here?.follow();
    } on FileSystemException catch (e) {
      debugPrint('Menu: $e');
    }
    widget.store.load().then((_) => _poll());
    Phone.forgetOthers(LocalAgent.deviceId).catchError((Object e) => debugPrint('Phone: $e'));
    widget.agent?.addListener(_follow);
    // When the app opens, an agent that should be on and no longer is starts again.
    widget.agent?.load().then((_) {
      final a = widget.agent!;
      if (!mounted || _settings.mode == Mode.hub) return null;
      if (a.outdated) return a.restart();
      if (a.running == Running.failed) return a.start();
    }).catchError((Object e) => debugPrint('Agent: $e'));
  }

  /// Port or code changed in "This device": at home they apply right away.
  void _follow() {
    final a = widget.agent!;
    final d = widget.store.devices.where((x) => x.id == LocalAgent.deviceId).firstOrNull;
    if (d == null || a.running != Running.on) return;
    if (d.port == a.port && d.token == a.token && d.fingerprint == a.fingerprint) return;
    widget.store
        .put(Device.fromJson({...d.toJson(), 'port': a.port, 'token': a.token, 'fingerprint': a.fingerprint}))
        .catchError((Object e) => debugPrint('Home: $e'));
  }

  /// "Agent only" does not query the other devices.
  void _poll() {
    if (!mounted) return;
    _settings.mode == Mode.agent ? widget.store.stop() : widget.store.start();
  }

  void _choose(Mode m) {
    _settings.use(m);
    _poll();
    if (m == Mode.full) {
      _nav.currentState?.push(MaterialPageRoute<void>(
          builder: (_) => ThisDevicePage(agent: widget.agent!, settings: _settings, store: widget.store)));
    }
  }

  String _spoken = language;

  /// Another language: the names of the modules come from the devices.
  void _speak() {
    if (_spoken == language) return;
    _spoken = language;
    widget.store.askAgain();
  }

  final _nav = GlobalKey<NavigatorState>();
  Mode? _polled;

  Widget _home() {
    final agent = widget.agent, mode = _settings.mode;
    if (_polled != mode) {
      _polled = mode;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (widget.store.loaded) _poll();
      });
    }
    if (agent != null && mode == null) return ModePage(onChoose: _choose);
    if (agent != null && mode == Mode.agent) {
      return AgentHome(agent: agent, settings: _settings, store: widget.store);
    }
    return HomePage(store: widget.store, settings: _settings, agent: agent);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    widget.store.dispose();
    widget.agent?.removeListener(_follow);
    widget.agent?.dispose();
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
          navigatorKey: _nav,
          locale: Locale(language),
          supportedLocales: [for (final l in languages.keys) Locale(l)],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: _home(),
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
    if (!opened) messenger.showSnackBar(SnackBar(content: Text(tr('Cannot open {url}', {'url': u.url}))));
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: Updates.available,
        builder: (context, u, _) => u == null
            ? const SizedBox.shrink()
            : MaterialBanner(
                leading: const Px('down'),
                content: Text([
                  tr('HomeLhub {version} is available.', {'version': u.version}),
                  if (Platform.isLinux) tr('Update the repository and run makepkg -si again.'),
                ].join(' ')),
                actions: [
                  TextButton(onPressed: () => Updates.available.value = null, child: Text(tr('Later'))),
                  TextButton(
                      onPressed: () => _download(context, u),
                      child: Text(Platform.isLinux ? tr("What's new") : tr('Download'))),
                ]),
      );
}

/// Greeting, devices that are on and clock.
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
              ? tr('Good morning')
              : now.hour >= 13 && now.hour < 18
                  ? tr('Good afternoon')
                  : tr('Good evening');
          final online = store.devices.where((d) => d.enabled && store.stateOf(d).status == Status.online).length;
          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
            child: Row(children: [
              Expanded(
                child: Wrap(spacing: 16, crossAxisAlignment: WrapCrossAlignment.end, children: [
                  Text(greeting, style: typed(25, color: p.ink)),
                  if (store.devices.isNotEmpty) Text(tr(online == 1 ? '{n} of {total} is on' : '{n} of {total} are on', {'n': online, 'total': store.devices.length})),
                ]),
              ),
              Text('${two(now.hour)}:${two(now.minute)}', style: typed(30, color: p.ink)),
            ]),
          );
        },
      );
}

/// Who goes in the big field: the pinned one, then whoever is under load, then the last one opened.
Device featured(DeviceStore store, Settings settings) {
  final all = store.devices;
  bool online(Device d) => d.enabled && store.stateOf(d).live;
  return all.where((d) => d.id == settings.pinned).firstOrNull ??
      all.where((d) => online(d) && store.stateOf(d).watch.strained).firstOrNull ??
      all.where((d) => online(d) && d.id == settings.last).firstOrNull ??
      all.where(online).firstOrNull ??
      all.first;
}

class HomePage extends StatelessWidget {
  const HomePage({super.key, required this.store, required this.settings, this.agent});
  final LocalAgent? agent;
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
            DockItem(tr('Settings'), () => _open(context, SettingsPage(store: store, settings: settings, agent: agent)),
                icon: 'gear'),
          ]),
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
            Text(tr('The saved device list cannot be read.')),
            const SizedBox(height: 8),
            Text(store.storageError!, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 16),
            FilledButton(onPressed: store.load, child: Text(tr('Try again'))),
          ]),
        ),
      );
    }
    if (store.devices.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Face(Mood.waiting, size: 72),
            const SizedBox(height: 24),
            Text(tr('Nobody lives here yet.'), textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton(
                onPressed: () => _open(context, DeviceForm(store: store)), child: Text(tr('Add the first device'))),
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
      final log = EventLog(tr('What happened today'), store: store);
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
                          // Whoever sleeps takes less room than whoever has something to say.
                          for (final d in others)
                            Expanded(flex: store.stateOf(d).live && d.enabled ? 2 : 1, child: small(d)),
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
