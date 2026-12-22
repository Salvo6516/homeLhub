// Prototipo Fase 8 n.1 (da buttare): una pagina per dispositivo che legge /stats.
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

const devices = {
  'pclinux': '100.64.0.11',
  'pcwindows': '100.64.0.12',
  'telefono1': '100.64.0.13',
  'telefono2': '100.64.0.14',
};

void main() => runApp(MaterialApp(
      title: 'HomeLhub',
      theme: ThemeData.dark(useMaterial3: true),
      home: DefaultTabController(
        length: devices.length,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('HomeLhub'),
            bottom: TabBar(tabs: [for (final n in devices.keys) Tab(text: n)]),
          ),
          body: TabBarView(children: [
            for (final d in devices.entries) DevicePage(d.key, d.value),
          ]),
        ),
      ),
    ));

class DevicePage extends StatefulWidget {
  const DevicePage(this.name, this.host, {super.key});
  final String name, host;
  @override
  State<DevicePage> createState() => _DevicePageState();
}

class _DevicePageState extends State<DevicePage> {
  String token = '';
  String status = 'connessione…';
  Map<String, dynamic>? data;
  Timer? timer;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      if (!mounted) return;
      token = p.getString('token.${widget.name}') ?? '';
      poll();
      timer = Timer.periodic(const Duration(seconds: 2), (_) => poll());
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Future<void> poll() async {
    if (busy) return;
    busy = true;
    try {
      final r = await http.get(Uri.parse('http://${widget.host}:8000/stats'),
          headers: {'Authorization': 'Bearer $token'}).timeout(const Duration(seconds: 3));
      if (r.statusCode == 200) {
        data = jsonDecode(utf8.decode(r.bodyBytes));
        status = 'online';
      } else {
        status = r.statusCode == 401 ? 'token richiesto' : 'errore ${r.statusCode}';
      }
    } catch (e) {
      status = 'offline: $e';
    }
    busy = false;
    if (mounted) setState(() {});
  }

  Future<void> saveToken(String v) async {
    token = v.trim();
    final p = await SharedPreferences.getInstance();
    await p.setString('token.${widget.name}', token);
    poll();
  }

  Widget metric(String label, num? v) => ListTile(
        title: Text('$label: ${v == null ? "n/d" : "${v.toStringAsFixed(0)}%"}'),
        subtitle: LinearProgressIndicator(value: (v ?? 0) / 100),
      );

  @override
  Widget build(BuildContext context) {
    final d = data;
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text(status),
      TextField(
          obscureText: true,
          decoration: const InputDecoration(labelText: 'Token (Invio per salvare)'),
          onSubmitted: saveToken),
      if (d != null) ...[
        metric('CPU', d['cpu']['usage_percent']),
        metric('RAM', d['ram']['usage_percent']),
        for (final g in d['gpus'] as List) ...[
          metric('GPU', g['usage_percent']),
          metric('VRAM', g['vram_usage_percent']),
        ],
        for (final k in d['disks'] as List)
          metric('ROM ${k['mountpoint']}', k['usage_percent']),
      ],
    ]);
  }
}
