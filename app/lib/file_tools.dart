// Appunti, anteprime, miniature e cestino del file manager.
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'devices.dart';
import 'files_page.dart';

/// Elementi copiati o tagliati: restano anche passando a un altro dispositivo.
class FileClipboard {
  const FileClipboard(this.device, this.root, this.items, {required this.cut});
  final Device device;
  final String root;
  final List<({String path, Entry entry})> items;
  final bool cut;

  static final current = ValueNotifier<FileClipboard?>(null);
}

const _images = {'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp'};
const _texts = {
  'txt', 'md', 'log', 'csv', 'json', 'xml', 'yml', 'yaml', 'ini', 'conf', 'cfg', 'toml', //
  'py', 'js', 'ts', 'html', 'css', 'sh', 'bat', 'ps1', 'kt', 'dart', 'java', 'c', 'h', 'cpp', 'rs', 'go', 'sql'
};
bool isImage(Entry e) => !e.isDir && _images.contains(e.ext);
bool canPreview(Entry e) => isImage(e) || (!e.isDir && _texts.contains(e.ext));

/// Chiede un testo; null se si annulla o si lascia vuoto.
Future<String?> askText(BuildContext context, String title, String action, {String initial = '', bool secret = false}) {
  var value = initial;
  return showDialog<String>(
    context: context,
    builder: (c) {
      void done() => Navigator.pop(c, value.trim().isEmpty ? null : value.trim());
      return AlertDialog(
        title: Text(title),
        content: TextFormField(
            autofocus: true,
            initialValue: initial,
            obscureText: secret,
            onChanged: (v) => value = v,
            onFieldSubmitted: (_) => done()),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Annulla')),
          TextButton(onPressed: done, child: Text(action)),
        ],
      );
    },
  );
}

Future<bool> confirm(BuildContext context, String title, String text, String action) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Annulla')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: Text(action)),
        ],
      ),
    ) ??
    false;

// ------------------------------------------------------------------ miniature
class FileThumb extends StatefulWidget {
  FileThumb({required this.store, required this.device, required this.root, required this.path,
      required Entry entry, required this.size, required this.fallback})
      : id = '${device.id}|$root|$path|${entry.size}|${entry.modified.microsecondsSinceEpoch}',
        super(key: ValueKey('${device.id}|$root|$path|${entry.modified.microsecondsSinceEpoch}|${entry.size}'));
  final DeviceStore store;
  final Device device;
  final String root, path, id;
  final double size;
  final Widget fallback;
  @override
  State<FileThumb> createState() => _ThumbState();
}

class _ThumbState extends State<FileThumb> {
  static final _cache = <String, Uint8List?>{}; // null = l'agent non la sa fare
  static final _waiting = Queue<_ThumbState>();
  static int _active = 0;

  @override
  void initState() {
    super.initState();
    if (_cache.containsKey(widget.id)) return;
    _waiting.addLast(this);
    _next();
  }

  /// Poche alla volta: una cartella di foto non deve occupare tutto il telefono.
  static void _next() {
    while (_active < 4 && _waiting.isNotEmpty) {
      _active++;
      _waiting.removeFirst()._load().whenComplete(() {
        _active--;
        _next();
      });
    }
  }

  Future<void> _load() async {
    final w = widget;
    try {
      _cache[w.id] = await w.store
          .requestBytes(w.device, w.device.at('files', 'thumb'), query: {'root': w.root, 'path': w.path});
    } on AgentException {
      _cache[w.id] = null;
    } catch (_) {
      return; // rete: si riprova riaprendo la cartella
    }
    if (_cache.length > 400) _cache.remove(_cache.keys.first);
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _waiting.remove(this); // gia' fuori vista: inutile scaricarla
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _cache[widget.id];
    if (bytes == null) return widget.fallback;
    return ClipRect(
      child: Image.memory(bytes,
          width: widget.size,
          height: widget.size,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          excludeFromSemantics: true,
          errorBuilder: (_, _, _) => widget.fallback),
    );
  }
}

// ------------------------------------------------------------------ anteprima
class PreviewDialog extends StatefulWidget {
  const PreviewDialog({super.key, required this.store, required this.device, required this.root,
      required this.path, required this.entry, required this.onDownload});
  final DeviceStore store;
  final Device device;
  final String root, path;
  final Entry entry;
  final VoidCallback onDownload;
  @override
  State<PreviewDialog> createState() => _PreviewDialogState();
}

class _PreviewDialogState extends State<PreviewDialog> {
  static const _maxImage = 30 * 1024 * 1024, _maxText = 256 * 1024;
  late final _content = _load();

  Future<({Uint8List bytes, bool truncated})> _load() async {
    final image = isImage(widget.entry);
    final r = await widget.store
        .readFile(widget.device, widget.root, widget.path, limit: image ? _maxImage : _maxText);
    if (image && r.truncated) {
      throw const AgentException("Immagine troppo grande per l'anteprima: scaricala.");
    }
    return r;
  }

  @override
  Widget build(BuildContext context) => Dialog(
        clipBehavior: Clip.antiAlias,
        insetPadding: const EdgeInsets.all(16),
        child: Column(children: [
          Row(children: [
            const SizedBox(width: 16),
            Expanded(child: Text(widget.entry.name, overflow: TextOverflow.ellipsis)),
            IconButton(
                tooltip: 'Scarica',
                icon: const Icon(Icons.download),
                onPressed: () {
                  Navigator.pop(context);
                  widget.onDownload();
                }),
            IconButton(
                tooltip: 'Chiudi', icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
          ]),
          const Divider(height: 1),
          Expanded(
            child: FutureBuilder(
              future: _content,
              builder: (context, s) {
                if (s.hasError) return _message('${s.error}');
                final r = s.data;
                if (r == null) return const Center(child: CircularProgressIndicator());
                if (isImage(widget.entry)) {
                  return InteractiveViewer(
                    maxScale: 8,
                    child: SizedBox.expand(
                      child: Image.memory(r.bytes,
                          fit: BoxFit.contain,
                          semanticLabel: widget.entry.name,
                          errorBuilder: (_, _, _) => _message('Immagine non leggibile')),
                    ),
                  );
                }
                return SizedBox.expand(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: SelectableText(
                        utf8.decode(r.bytes, allowMalformed: true) +
                            (r.truncated ? '\n\n[Anteprima dei primi 256 KB]' : ''),
                        style: const TextStyle(fontFamily: 'monospace', fontSize: 13)),
                  ),
                );
              },
            ),
          ),
        ]),
      );

  Widget _message(String text) =>
      Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(text, textAlign: TextAlign.center)));
}

// ------------------------------------------------------------------ cestino
class TrashDialog extends StatefulWidget {
  const TrashDialog(
      {super.key, required this.store, required this.device, required this.root, required this.writable});
  final DeviceStore store;
  final Device device;
  final String root;
  final bool writable;
  @override
  State<TrashDialog> createState() => _TrashDialogState();
}

class _TrashDialogState extends State<TrashDialog> {
  List<Map<String, dynamic>>? _items;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _run(() async {});
  }

  Future<void> _post(String path, [Map<String, String> query = const {}]) => widget.store.request(
      widget.device, widget.device.at('files', path), post: true, query: {'root': widget.root, ...query}, timeout: longTimeout);

  /// Esegue, poi rilegge l'elenco.
  Future<void> _run(Future<void> Function() work) async {
    setState(() { _busy = true; _error = null; });
    String? error;
    try {
      await work();
    } catch (e) {
      error = '$e';
    }
    try {
      final r = await widget.store.request(widget.device, widget.device.at('files', 'trash'), query: {'root': widget.root});
      _items = (r['items'] as List).cast<Map<String, dynamic>>();
    } catch (e) {
      error ??= '$e';
    }
    if (mounted) setState(() { _busy = false; _error = error; });
  }

  Future<void> _empty() async {
    if (await confirm(context, 'Svuotare il cestino?',
        'Gli elementi verranno eliminati definitivamente da ${widget.device.name}.', 'Svuota')) {
      if (mounted) await _run(() => _post('trash/empty'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _items ?? const [];
    return AlertDialog(
      title: Text('Cestino · ${widget.root}'),
      content: SizedBox(
        width: 480,
        height: 360,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(height: 2, child: _busy ? const LinearProgressIndicator() : null),
          if (_error != null)
            Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          Expanded(
            child: _items != null && items.isEmpty
                ? const Center(child: Text('Il cestino è vuoto'))
                : ListView(children: [
                    for (final i in items)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(i['is_dir'] == true ? Icons.folder : Icons.insert_drive_file),
                        title: Text('${i['name']}', overflow: TextOverflow.ellipsis),
                        subtitle: Text(
                            '${i['path']}${i['size'] == null ? '' : ' · ${fileSize(i['size'] as num)}'}',
                            overflow: TextOverflow.ellipsis),
                        trailing: IconButton(
                            tooltip: 'Ripristina',
                            icon: const Icon(Icons.restore_from_trash),
                            onPressed: _busy || !widget.writable
                                ? null
                                : () => _run(() => _post('trash/restore', {'id': '${i['id']}'}))),
                      ),
                  ]),
          ),
        ]),
      ),
      actions: [
        TextButton(
            onPressed: _busy || items.isEmpty || !widget.writable ? null : _empty, child: const Text('Svuota')),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Chiudi')),
      ],
    );
  }
}
