import 'dart:io';
import 'package:cryptography/cryptography.dart';
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'backup.dart';
import 'devices.dart';
import 'phone.dart';

const _name = 'homelhub-dispositivi.json';

class BackupPage extends StatefulWidget {
  const BackupPage({super.key, required this.store});
  final DeviceStore store;
  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  final _password = TextEditingController();
  bool _busy = false, _hidden = true;
  String? _message;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _run(Future<String?> Function(String password) action) async {
    final password = _password.text;
    if (password.length < 8) {
      return setState(() => _message = 'La password deve avere almeno 8 caratteri.');
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    String? message;
    try {
      message = await action(password);
    } on SecretBoxAuthenticationError {
      message = 'Password errata o file alterato.';
    } catch (e) {
      message = 'Non riuscito: $e';
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _message = message;
      });
    }
  }

  Future<String?> _export(String password) async {
    final text = await seal(widget.store.devices, password);
    if (Phone.supported) {
      final temp = File('${(await getTemporaryDirectory()).path}/$_name');
      await temp.writeAsString(text);
      try {
        return 'Salvato in Download: ${await Phone.saveDownload(temp.path, _name)}';
      } finally {
        await temp.delete();
      }
    }
    final to = await getSaveLocation(suggestedName: _name);
    if (to == null) return null;
    await File(to.path).writeAsString(text);
    return 'Salvato in ${to.path}';
  }

  Future<String?> _import(String password) async {
    String text;
    if (Phone.supported) {
      final picked = await Phone.pickFiles();
      if (picked.isEmpty) return null;
      try {
        text = await picked.first.file.readAsString();
      } finally {
        for (final f in picked) {
          await f.file.parent.delete(recursive: true);
        }
      }
    } else {
      final picked = await openFile();
      if (picked == null) return null;
      text = await picked.readAsString();
    }
    final (added, updated) = await widget.store.merge(await unseal(text, password));
    for (final d in widget.store.devices) {
      await Phone.sync(d);
    }
    return 'Aggiunti: $added. Aggiornati: $updated.';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Esporta o importa')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          const Text('Il file contiene i token ed è protetto da questa password. '
              'Se la dimentichi non si può recuperare.'),
          const SizedBox(height: 16),
          TextField(
            controller: _password,
            obscureText: _hidden,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: 'Password',
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                  tooltip: _hidden ? 'Mostra' : 'Nascondi',
                  icon: Icon(_hidden ? Icons.visibility : Icons.visibility_off),
                  onPressed: () => setState(() => _hidden = !_hidden)),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
              onPressed: _busy || widget.store.devices.isEmpty ? null : () => _run(_export),
              child: const Text('Esporta')),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: _busy ? null : () => _run(_import), child: const Text('Importa')),
          const SizedBox(height: 16),
          if (_busy) const LinearProgressIndicator(),
          if (_message != null) Text(_message!),
        ]),
      );
}
