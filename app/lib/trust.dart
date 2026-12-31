// Prima di mandare il token a un indirizzo nuovo: chi c'e' dall'altra parte?
import 'dart:async';
import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'connection.dart';
import 'devices.dart';
import 'palette.dart';
import 'ui/theme.dart';

Future<bool> _ask(BuildContext context, String title, Widget content, String yes) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: content),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Annulla')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: Text(yes)),
        ],
      ),
    ) ??
    false;

/// Il dispositivo con la connessione verificata, o null se l'utente rinuncia.
/// [expected] e' l'impronta letta dal codice QR, [probe] si sostituisce nei test.
Future<Device?> establish(BuildContext context, Device d,
    {String? expected, Future<Probe> Function(String, int) probe = Probe.at}) async {
  final Probe found;
  try {
    found = await probe(d.host, d.port);
  } catch (e) {
    if (e is! SocketException && e is! TimeoutException) rethrow;
    if (!context.mounted) return null;
    final ok = await _ask(
        context,
        'Non risponde',
        Text('A ${d.host}, porta ${d.port}, non risponde nessuno. Controlla che l\'agent sia acceso e che '
            'questo dispositivo sia sulla stessa rete.\n\nPuoi salvarlo comunque: quando risponderà dovrai confermarlo.'),
        'Salva comunque');
    if (!ok) return null;
    return expected != null
        ? d.withConnection(secure: true, fingerprint: expected)
        : d.fingerprint != null || !d.secure
            ? d
            : d.withConnection(secure: true);
  }
  if (!context.mounted) return null;
  final known = expected ?? d.fingerprint;
  if (!found.secure) {
    if (known != null) {
      await _refuse(context, 'Questo dispositivo dovrebbe avere una connessione cifrata, ma a '
          '${d.host} risponde qualcosa che non la usa. Il token non è stato inviato.');
      return null;
    }
    final ok = await _ask(
        context,
        'Connessione non cifrata',
        const Text("Questo agent non cifra: token, file e notifiche viaggiano in chiaro.\n\nVa bene solo se la rete "
            "è già cifrata, per esempio con Tailscale o WireGuard. Altrimenti aggiorna l'agent."),
        'Continua');
    return ok ? d.withConnection(secure: false) : null;
  }
  final fp = found.fingerprint;
  if (fp == null || fp == known) return d.withConnection(secure: true, fingerprint: fp);
  if (expected != null) {
    await _refuse(context, "L'impronta non è quella del codice QR: a ${d.host} risponde un altro dispositivo, "
        'oppure il codice è vecchio. Il token non è stato inviato.');
    return null;
  }
  final changed = d.fingerprint != null, p = context.pal;
  final ok = await _ask(
      context,
      changed ? 'Identità cambiata' : 'È il tuo dispositivo?',
      Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(changed
            ? "L'impronta non è più quella salvata. È normale solo se hai reinstallato l'agent o rifatto il certificato."
            : 'La connessione è cifrata. Confronta questa impronta con quella che vedi sul dispositivo:'),
        const SizedBox(height: 14),
        FittedBox(
            fit: BoxFit.scaleDown,
            child: SelectableText(prettyFingerprint(fp), style: typed(18, color: p.ink))),
        const SizedBox(height: 14),
        const Text("Sul dispositivo la mostra il comando «qr» dell'agent. Se è diversa, annulla."),
      ]),
      'È uguale');
  return ok ? d.withConnection(secure: true, fingerprint: fp) : null;
}

Future<void> _refuse(BuildContext context, String text) => showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Non mi collego'),
        content: Text(text),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Chiudi'))],
      ),
    );
