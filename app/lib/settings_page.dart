// "Impostazioni": tutto cio' che non e' guardare la casa.
import 'package:material_ui/material_ui.dart';
import 'devices.dart';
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
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Tape('Impostazioni')),
        body: ListenableBuilder(
          listenable: Listenable.merge([store, settings]),
          builder: (context, _) => ListView(padding: const EdgeInsets.fromLTRB(18, 12, 18, 40), children: [
            if (agent case final a?)
              NavRow('Questo dispositivo', 'Come lo usi e cosa condividi',
                  () => _open(context, ThisDevicePage(agent: a, settings: settings, store: store))),
            NavRow('Aspetto', 'Colori e tema', () => _open(context, LookPage(settings: settings))),
            NavRow('Modifica lista', 'Aggiungi, rinomina, togli, riordina, esporta o importa',
                () => _open(context, ListPage(store: store, settings: settings))),
            NavRow('Licenze', 'HomeLhub è software libero, GPL 3 o successiva',
                () => _open(context, const LicensePage(
                    applicationName: 'HomeLhub',
                    applicationVersion: currentBuild == 0 ? null : '1.0.$currentBuild',
                    applicationLegalese: 'Copyright (C) 2026-2027 Salvo6516\nGNU GPL 3 o successiva, senza alcuna garanzia.\n'
                        'Il codice è su github.com/Salvo6516/homeLhub'))),
          ]),
        ),
      );
}
