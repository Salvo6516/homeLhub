// Before sending the token to a new address: who is on the other side?
import 'dart:async';
import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'connection.dart';
import 'devices.dart';
import 'l10n.dart';
import 'palette.dart';
import 'ui/theme.dart';

Future<bool> _ask(BuildContext context, String title, Widget content, String yes) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: content),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
          TextButton(onPressed: () => Navigator.pop(c, true), child: Text(yes)),
        ],
      ),
    ) ??
    false;

/// The device with its connection verified, or null if the user gives up.
/// [expected] is the fingerprint read from the QR code, [probe] is replaced in the tests.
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
        tr('No answer'),
        Text(tr(
            'Nobody answers at {host}, port {port}. Check that the agent is on and that this device is on the '
            'same network.\n\nYou can save it anyway: when it answers you will have to confirm it.', {'host': d.host, 'port': d.port})),
        tr('Save anyway'));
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
      await _refuse(context, tr(
          'This device should have an encrypted connection, but what answers at {host} does not use one. The '
          'token was not sent.', {'host': d.host}));
      return null;
    }
    final ok = await _ask(
        context,
        tr('Connection not encrypted'),
        Text(tr(
            'This agent does not encrypt: token, files and notifications travel in the clear.\n\nThat is fine '
            'only if the network is already encrypted, for example with Tailscale or WireGuard. Otherwise update '
            'the agent.')),
        tr('Continue'));
    return ok ? d.withConnection(secure: false) : null;
  }
  final fp = found.fingerprint;
  if (fp == null || fp == known) return d.withConnection(secure: true, fingerprint: fp);
  if (expected != null) {
    await _refuse(context, tr(
        'The fingerprint is not the one in the QR code: another device answers at {host}, or the code is old. '
        'The token was not sent.', {'host': d.host}));
    return null;
  }
  final changed = d.fingerprint != null, p = context.pal;
  final ok = await _ask(
      context,
      changed ? tr('Identity changed') : tr('Is it your device?'),
      Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(changed
            ? tr(
                'The fingerprint is no longer the saved one. This is normal only if you reinstalled the agent or '
                'made the certificate again.')
            : tr('The connection is encrypted. Compare this fingerprint with the one you see on the device:')),
        const SizedBox(height: 14),
        FittedBox(
            fit: BoxFit.scaleDown,
            child: SelectableText(prettyFingerprint(fp), style: typed(18, color: p.ink))),
        const SizedBox(height: 14),
        Text(tr('On the device the “qr” command of the agent shows it. If it is different, cancel.')),
      ]),
      tr('It matches'));
  return ok ? d.withConnection(secure: true, fingerprint: fp) : null;
}

Future<void> _refuse(BuildContext context, String text) => showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Do not connect')),
        content: Text(text),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Close')))],
      ),
    );
