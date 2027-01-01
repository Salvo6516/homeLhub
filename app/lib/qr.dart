// Pairing with the QR code shown by the agent.
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'connection.dart';
import 'l10n.dart';
import 'ui/kit.dart';

typedef Pairing = ({String name, String host, int port, String token, String? fingerprint});

/// null if the code is not from HomeLhub or is incomplete.
Pairing? parsePairing(String? text) {
  final u = Uri.tryParse(text ?? '');
  if (u == null || u.scheme != 'homelhub' || u.host != 'add') return null;
  final q = u.queryParameters;
  final host = q['host'] ?? '', token = q['token'] ?? '';
  final port = int.tryParse(q['port'] ?? '');
  if (!RegExp(r'^[A-Za-z0-9.:-]+$').hasMatch(host) || token.isEmpty) return null;
  if (port == null || port < 1 || port > 65535) return null;
  // Present but unreadable: better to refuse than to ignore it.
  final fp = cleanFingerprint(q['fp']);
  if (q['fp'] != null && fp == null) return null;
  return (name: q['name'] ?? '', host: host, port: port, token: token, fingerprint: fp);
}

class ScanPage extends StatefulWidget {
  const ScanPage({super.key});
  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> {
  bool _done = false; // the camera reads the same code several times

  void _detect(BarcodeCapture capture) {
    for (final code in capture.barcodes) {
      final p = parsePairing(code.rawValue);
      if (p != null && !_done && mounted) {
        _done = true;
        Navigator.of(context).pop(p);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Tape(tr('Scan the QR code'))),
        body: MobileScanner(
          onDetect: _detect,
          errorBuilder: (context, error) => Center(
              child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(tr('Camera not available. Check the permission in the Android settings.')),
          )),
        ),
      );
}
