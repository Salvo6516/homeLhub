// "Settings": everything that is not looking at the home.
import 'package:material_ui/material_ui.dart';
import 'appimage.dart';
import 'devices.dart';
import 'l10n.dart';
import 'list_page.dart';
import 'local_agent.dart';
import 'look_page.dart';
import 'settings.dart';
import 'this_device_page.dart';
import 'ui/kit.dart';
import 'updates.dart' show currentBuild;

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.store, required this.settings, this.agent});
  final DeviceStore store;
  final Settings settings;
  final LocalAgent? agent;

  Future<void> _open(BuildContext context, Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([store, settings]),
        builder: (context, _) => Scaffold(
          appBar: AppBar(title: Tape(tr('Settings'))),
          body: ListView(padding: const EdgeInsets.fromLTRB(18, 12, 18, 40), children: [
            if (agent case final a?)
              NavRow(tr('This device'), tr('How you use it and what you share'),
                  () => _open(context, ThisDevicePage(agent: a, settings: settings, store: store)))
            else if (AppImage.here != null) ...[
              ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('This device')),
                  subtitle: Text(tr('To share it Python 3.10 or later is needed: install it and open the app again'))),
              ?MenuRow.here(),
            ],
            NavRow(tr('Look'), tr('Colors and theme'), () => _open(context, LookPage(settings: settings))),
            NavRow(tr('Edit list'), tr('Add, rename, remove, reorder, export or import'),
                () => _open(context, ListPage(store: store, settings: settings))),
            LanguageRow(settings),
            NavRow(tr('Licenses'), tr('HomeLhub is free software, GPL 3 or later'),
                () => _open(context, LicensePage(
                    applicationName: 'HomeLhub',
                    applicationVersion: currentBuild == 0 ? null : '1.0.$currentBuild',
                    applicationLegalese: tr(
                        'Copyright (C) 2026-2027 Salvo6516\nGNU GPL 3 or later, without any warranty.\nThe code '
                        'is at github.com/Salvo6516/homeLhub')))),
          ]),
        ),
      );
}
