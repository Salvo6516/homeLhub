import 'dart:io' show InternetAddress, InternetAddressType;
import 'package:material_ui/material_ui.dart';
import 'appearance.dart';
import 'connection.dart';
import 'devices.dart';
import 'file_tools.dart' show confirm;
import 'local_agent.dart' show LocalAgent;
import 'phone.dart';
import 'qr.dart';
import 'trust.dart';
import 'ui/icons.dart';
import 'ui/kit.dart';

String? validateHost(String? v) =>
    RegExp(r'^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$').hasMatch(v?.trim() ?? '') ||
            InternetAddress.tryParse(v?.trim() ?? '')?.type == InternetAddressType.IPv6
        ? null
        : 'Solo IP o nome, senza http:// né porta';

String? validatePort(String? v) {
  final p = int.tryParse(v?.trim() ?? '');
  return p != null && p > 0 && p < 65536 ? null : 'Porta non valida';
}

String? validateRequired(String? v) => (v?.trim() ?? '').isEmpty ? 'Obbligatorio' : null;

Future<bool> confirmRemoval(BuildContext context, Device d) =>
    confirm(context, 'Togliere ${d.name}?', 'Per aggiungerlo di nuovo servirà il token.', 'Togli');

Future<void> removeDevice(DeviceStore store, Device d) async {
  // Quello di questo telefono lo gestisce "Questo dispositivo": tolto dalla casa, resta condiviso.
  if (d.id != LocalAgent.deviceId) await Phone.sync(d, removed: true);
  await store.remove(d);
}

class DeviceForm extends StatefulWidget {
  const DeviceForm({super.key, required this.store, this.device});
  final DeviceStore store;
  final Device? device;
  @override
  State<DeviceForm> createState() => _DeviceFormState();
}

class _DeviceFormState extends State<DeviceForm> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.device?.name);
  late final _host = TextEditingController(text: widget.device?.host);
  late final _port = TextEditingController(text: '${widget.device?.port ?? 8000}');
  late final _token = TextEditingController(text: widget.device?.token);
  bool _busy = false;
  ({String host, int port, String? fingerprint})? _scanned;
  late int? _color = widget.device?.color;
  late bool _enabled = widget.device?.enabled ?? true;

  @override
  void dispose() {
    for (final c in [_name, _host, _port, _token]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action, {bool toHome = false}) async {
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      toHome ? nav.popUntil((r) => r.isFirst) : nav.pop();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Operazione non riuscita: $e')));
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _scan() async {
    final p = await Navigator.of(context)
        .push(MaterialPageRoute<Pairing>(builder: (_) => const ScanPage()));
    if (p == null || !mounted) return;
    if (_name.text.trim().isEmpty) _name.text = p.name;
    _host.text = p.host;
    _port.text = '${p.port}';
    _token.text = p.token;
    _scanned = (host: p.host, port: p.port, fingerprint: p.fingerprint);
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final old = widget.device;
    var d = Device(
      id: widget.device?.id ?? DateTime.now().microsecondsSinceEpoch.toString(),
      name: _name.text.trim(),
      host: _host.text.trim(),
      port: int.parse(_port.text.trim()),
      token: _token.text.trim(),
      color: _color,
      enabled: _enabled,
      type: widget.device?.type,
      features: widget.device?.features,
      secure: old?.secure ?? true,
      fingerprint: old?.fingerprint,
    );
    // Indirizzo nuovo, o connessione da migliorare o da riconfermare: prima si guarda chi c'e'.
    final same = old != null && old.host == d.host && old.port == d.port;
    if (d.enabled && (!same || !old.secure || widget.store.stateOf(old).status == Status.identity || _scanned != null)) {
      final s = _scanned;
      setState(() => _busy = true);
      Device? checked;
      try {
        checked = await establish(context, d,
            expected: s != null && s.host == d.host && s.port == d.port ? s.fingerprint : null);
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Controllo non riuscito: $e')));
      }
      if (!mounted) return;
      setState(() => _busy = false);
      if (checked == null) return;
      d = checked;
    }
    await _run(() async {
      await widget.store.put(d);
      await Phone.sync(d);
    });
  }

  Future<void> _remove() async {
    final d = widget.device!;
    if (!await confirmRemoval(context, d) || !mounted) return;
    await _run(() => removeDevice(widget.store, d), toHome: true);
  }

  Widget _field(String label, TextEditingController c, String? Function(String?) validator,
          {bool secret = false, TextInputType? keyboard}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: TextFormField(
          controller: c,
          validator: validator,
          obscureText: secret,
          autocorrect: false,
          enableSuggestions: !secret,
          keyboardType: keyboard,
          decoration: InputDecoration(labelText: label),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Tape(widget.device == null ? 'Nuovo dispositivo' : 'Modifica'),
          actions: [
            if (widget.device != null)
              IconButton(
                  tooltip: 'Togli',
                  onPressed: _busy ? null : _remove,
                  icon: const Px('trash')),
          ],
        ),
        body: Form(
          key: _form,
          child: ListView(padding: const EdgeInsets.all(16), children: [
            if (Phone.supported)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: OutlinedButton.icon(
                    onPressed: _busy ? null : _scan,
                    icon: const Icon(Icons.qr_code_scanner),
                    label: const Text('Inquadra il codice QR')),
              ),
            _field('Nome', _name, validateRequired),
            _field('Indirizzo IP o nome', _host, validateHost),
            _field('Porta', _port, validatePort, keyboard: TextInputType.number),
            _field('Token', _token, validateRequired, secret: true),
            if (widget.device case final d?)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                    !d.secure
                        ? 'Connessione non cifrata. Premi Salva per controllare se si può attivare.'
                        : d.fingerprint == null
                            ? 'Connessione cifrata, con un certificato riconosciuto.'
                            : 'Connessione cifrata. Impronta:\n${prettyFingerprint(d.fingerprint!)}'),
              ),
            ToggleRow(
              title: 'Attivo',
              detail: "Se spento, l'app non lo interroga",
              value: _enabled,
              onChanged: (v) => setState(() => _enabled = v),
            ),
            ColorPicker(selected: _color, onSelected: (c) => setState(() => _color = c)),
            FilledButton(onPressed: _busy ? null : _save, child: const Text('Salva')),
          ]),
        ),
      );
}
