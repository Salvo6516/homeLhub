// File manager: barra laterale, percorso cliccabile, vista a icone o dettagli, selezione, trascinamento.
import 'dart:io';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'devices.dart';
import 'drag_out.dart';
import 'phone.dart';
import 'transfers.dart';

String fileSize(num b) {
  if (b < 1024) return '$b B';
  const units = ['KB', 'MB', 'GB', 'TB'];
  var v = b / 1024, i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v.toStringAsFixed(v < 10 ? 1 : 0)} ${units[i]}';
}

class Entry {
  Entry(Map<String, dynamic> j)
      : name = j['name'] as String,
        isDir = j['is_dir'] == true,
        size = (j['size'] as num?)?.toInt() ?? 0,
        modified = DateTime.fromMillisecondsSinceEpoch(((j['modified'] as num? ?? 0) * 1000).round());
  final String name;
  final bool isDir;
  final int size;
  final DateTime modified;

  String get ext {
    final dot = name.lastIndexOf('.');
    return isDir || dot <= 0 ? '' : name.substring(dot + 1).toLowerCase();
  }

  String get type => isDir ? 'Cartella' : ext.isEmpty ? 'File' : 'File ${ext.toUpperCase()}';
  String get date {
    String two(int x) => x.toString().padLeft(2, '0');
    return '${two(modified.day)}/${two(modified.month)}/${modified.year} ${two(modified.hour)}:${two(modified.minute)}';
  }
}

(IconData, Color) entryIcon(Entry e) {
  if (e.isDir) return (Icons.folder, const Color(0xFFE8B339));
  return switch (e.ext) {
    'jpg' || 'jpeg' || 'png' || 'gif' || 'webp' || 'heic' || 'svg' || 'bmp' => (Icons.image, const Color(0xFF3FA66B)),
    'mp4' || 'mkv' || 'avi' || 'mov' || 'webm' => (Icons.movie, const Color(0xFF9A6BD0)),
    'mp3' || 'flac' || 'wav' || 'ogg' || 'm4a' || 'opus' => (Icons.audio_file, const Color(0xFFD0608F)),
    'pdf' => (Icons.picture_as_pdf, const Color(0xFFD9534F)),
    'zip' || 'rar' || '7z' || 'tar' || 'gz' || 'xz' || 'zst' => (Icons.folder_zip, const Color(0xFFB08850)),
    'txt' || 'md' || 'doc' || 'docx' || 'odt' => (Icons.description, const Color(0xFF4C8BD6)),
    'xls' || 'xlsx' || 'ods' || 'csv' => (Icons.table_chart, const Color(0xFF3FA66B)),
    'apk' => (Icons.android, const Color(0xFF3FA66B)),
    'exe' || 'msi' || 'appimage' || 'deb' => (Icons.apps, const Color(0xFF4C8BD6)),
    'py' || 'js' || 'json' || 'html' || 'css' || 'sh' || 'kt' || 'dart' || 'xml' || 'yml' => (Icons.code, const Color(0xFF7B8794)),
    _ => (Icons.insert_drive_file, const Color(0xFF8A94A0)),
  };
}

enum SortBy { name, size, type, modified }

/// Le cartelle restano sempre prima dei file, come in Esplora file e Nautilus.
List<Entry> sortEntries(List<Entry> items, SortBy by, bool ascending) {
  int byName(Entry a, Entry b) => a.name.toLowerCase().compareTo(b.name.toLowerCase());
  return [...items]..sort((a, b) {
      if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
      final c = switch (by) {
        SortBy.name => 0,
        SortBy.size => a.size.compareTo(b.size),
        SortBy.type => a.type.compareTo(b.type),
        SortBy.modified => a.modified.compareTo(b.modified),
      };
      final r = c != 0 ? c : byName(a, b);
      return ascending ? r : -r;
    });
}

typedef Place = ({String root, String path});
typedef LocalFile = ({File file, String name});

class FilesPage extends StatefulWidget {
  const FilesPage({super.key, required this.store, required this.device});
  final DeviceStore store;
  final Device device;
  @override
  State<FilesPage> createState() => _FilesPageState();
}

class _FilesPageState extends State<FilesPage> {
  static bool _grid = true; // resta com'era tra un dispositivo e l'altro

  List<String> _roots = [];
  final List<Place> _history = [];
  int _at = -1;
  List<Entry> _items = [];
  SortBy _sort = SortBy.name;
  bool _ascending = true;
  final Set<String> _selected = {};
  String? _anchor; // inizio dell'intervallo con Maiusc
  String? _error;
  bool _loading = true;
  int _request = 0; // una risposta lenta non deve coprire una cartella aperta dopo

  String? _lastTap;
  DateTime _lastTapAt = DateTime(0);

  bool _dragging = false;
  String? _dropFolder;
  final Map<String, GlobalKey> _folderKeys = {};

  Place? get _here => _at < 0 ? null : _history[_at];
  List<String> get _parts => _here == null || _here!.path.isEmpty ? [] : _here!.path.split('/');
  static String _join(String path, String name) => path.isEmpty ? name : '$path/$name';

  @override
  void initState() {
    super.initState();
    _init();
    if (DragOut.supported) DragOut.clean().ignore();
  }

  // ---------------------------------------------------------------- navigazione
  Future<void> _init() async {
    setState(() { _loading = true; _error = null; });
    try {
      final r = await widget.store.requestJson(widget.device, '/files/roots') as List;
      if (!mounted) return;
      _roots = [for (final x in r) x['id'] as String];
      if (_roots.isEmpty) throw const AgentException('Nessuna cartella condivisa in agent_config.json');
      await _go((root: _roots.first, path: ''));
    } catch (e) {
      if (mounted) setState(() { _error = '$e'; _loading = false; });
    }
  }

  Future<List<Entry>> _fetch(Place p) async {
    final r = await widget.store
        .request(widget.device, '/files/list', query: {'root': p.root, 'path': p.path});
    return [for (final j in r['items'] as List) Entry(j as Map<String, dynamic>)];
  }

  /// [historyIndex]: spostamento con indietro/avanti o aggiornamento, senza aggiungere una tappa.
  Future<void> _go(Place p, {int? historyIndex}) async {
    final my = ++_request;
    setState(() { _loading = true; _error = null; });
    try {
      final items = await _fetch(p);
      if (!mounted || my != _request) return;
      setState(() {
        if (historyIndex != null) {
          _at = historyIndex;
        } else if (p != _here) {
          _history.removeRange(_at + 1, _history.length);
          _history.add(p);
          _at++;
        }
        _items = sortEntries(items, _sort, _ascending);
        _selected.clear();
        _anchor = null;
        _folderKeys.clear();
        _loading = false;
      });
    } catch (e) {
      if (mounted && my == _request) setState(() { _error = '$e'; _loading = false; });
    }
  }

  void _step(int by) {
    final i = _at + by;
    if (i >= 0 && i < _history.length) _go(_history[i], historyIndex: i);
  }

  void _refresh() => _here == null ? _init() : _go(_here!, historyIndex: _at);
  void _up() {
    if (_parts.isNotEmpty) _crumb(_parts.length - 1);
  }

  void _crumb(int depth) => _go((root: _here!.root, path: _parts.take(depth).join('/')));

  void _sortBy(SortBy by) => setState(() {
        _ascending = _sort == by ? !_ascending : true;
        _sort = by;
        _items = sortEntries(_items, _sort, _ascending);
      });

  // ---------------------------------------------------------------- selezione
  void _tap(Entry e) {
    final now = DateTime.now();
    final doubled = _lastTap == e.name && now.difference(_lastTapAt) < kDoubleTapTimeout;
    _lastTap = doubled ? null : e.name;
    _lastTapAt = now;
    final keys = HardwareKeyboard.instance;
    final many = keys.isControlPressed || keys.isMetaPressed;
    if (Phone.supported) {
      if (e.isDir) return _open(e);
      return setState(() => _selected.remove(e.name) || _selected.add(e.name));
    }
    if (doubled && !many && !keys.isShiftPressed) return _open(e);
    setState(() {
      if (keys.isShiftPressed && _anchor != null) {
        final a = _items.indexWhere((x) => x.name == _anchor), b = _items.indexOf(e);
        _selected
          ..clear()
          ..addAll(_items.sublist(a < b ? a : b, (a < b ? b : a) + 1).map((x) => x.name));
        return;
      }
      if (many) {
        _selected.remove(e.name) || _selected.add(e.name);
      } else {
        _selected
          ..clear()
          ..add(e.name);
      }
      _anchor = e.name;
    });
  }

  void _open(Entry e) {
    if (e.isDir) {
      _go((root: _here!.root, path: _join(_here!.path, e.name)));
    } else {
      _download([e]);
    }
  }

  Iterable<Entry> get _selection => _items.where((e) => _selected.contains(e.name));

  void _openSelection() {
    final s = _selection.toList();
    if (s.length == 1) {
      _open(s.single);
    } else {
      _download(s);
    }
  }

  void _selectAll() => setState(() => _selected.addAll(_items.map((e) => e.name)));
  void _clear() => setState(_selected.clear);

  Future<void> _menu(Entry e, Offset at) async {
    if (!_selected.contains(e.name)) {
      setState(() { _selected..clear()..add(e.name); _anchor = e.name; });
    }
    final files = _selection.where((x) => !x.isDir).length;
    final size = (Overlay.of(context).context.findRenderObject()! as RenderBox).size;
    final action = await showMenu<VoidCallback>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, size.width - at.dx, size.height - at.dy),
      items: [
        if (e.isDir) PopupMenuItem(value: () => _open(e), child: const Text('Apri')),
        PopupMenuItem(
            enabled: files > 0,
            value: () => _download(_selection.toList()),
            child: Text(files > 1 ? 'Scarica $files file' : 'Scarica')),
        PopupMenuItem(value: _selectAll, child: const Text('Seleziona tutto')),
      ],
    );
    action?.call();
  }

  // ---------------------------------------------------------------- trasferimenti
  void _say(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _download(List<Entry> entries) async {
    final here = _here!, files = entries.where((e) => !e.isDir).toList();
    if (files.length < entries.length) {
      _say(DragOut.supported
          ? 'Per scaricare una cartella trascinala fuori: qui scarico solo i file.'
          : 'Le cartelle non si possono scaricare: scarico solo i file.');
    }
    for (final f in files) {
      await widget.store.transfers
          .download(widget.device, here.root, _join(here.path, f.name), f.name, f.size);
    }
  }

  Future<bool> _confirmOverwrite(String name, {bool folder = false}) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(folder ? 'Unire le cartelle?' : 'Sovrascrivere?'),
          content: Text(folder
              ? '"$name" esiste già: i file con lo stesso nome verranno sostituiti.'
              : '"$name" esiste già in questa cartella.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Salta')),
            TextButton(onPressed: () => Navigator.pop(c, true), child: Text(folder ? 'Unisci' : 'Sovrascrivi')),
          ],
        ),
      ) ??
      false;

  Future<void> _uploadTo(Place to, List<LocalFile> files) async {
    if (files.isEmpty) return;
    final existing = {for (final e in await _fetch(to)) e.name.toLowerCase()};
    for (final f in files) {
      final clash = existing.contains(f.name.toLowerCase());
      if (clash && (!mounted || !await _confirmOverwrite(f.name))) continue;
      await widget.store.transfers
          .upload(widget.device, to.root, to.path, f.file, f.name, overwrite: clash);
    }
    if (mounted && _here == to) _refresh();
  }

  Future<void> _pick() async {
    final to = _here!;
    var files = <LocalFile>[];
    try {
      files = Phone.supported
          ? await Phone.pickFiles()
          : [for (final f in await openFiles()) (file: File(f.path), name: f.name)];
      await _uploadTo(to, files);
    } catch (e) {
      if (mounted) _say('$e');
    } finally {
      if (Phone.supported) {
        for (final f in files) {
          await f.file.parent.delete(recursive: true); // copia temporanea fatta dal selettore
        }
      }
    }
  }

  Offset? _pressedAt;

  void _pointerMove(Entry e, PointerMoveEvent m) {
    final from = _pressedAt;
    if (from == null || (m.position - from).distance < 8) return;
    _pressedAt = null;
    _dragOut(e);
  }

  Future<void> _dragOut(Entry e) async {
    if (!_selected.contains(e.name)) {
      setState(() { _selected..clear()..add(e.name); _anchor = e.name; });
    }
    final here = _here!;
    DragOut.onError = (text) {
      if (mounted) _say(text);
    };
    try {
      await DragOut.start([
        for (final f in _selection)
          RemoteFile(widget.store, widget.device, here.root, _join(here.path, f.name), f.name, f.size,
              f.modified, isDir: f.isDir)
      ]);
    } on PlatformException catch (error) {
      if (mounted) _say(error.message ?? 'Trascinamento non riuscito');
    }
  }

  /// Su GTK "uscita" arriva prima del rilascio: la cartella si ricava dalla posizione, non dallo stato.
  String? _folderAt(Offset global) {
    for (final k in _folderKeys.entries) {
      final box = k.value.currentContext?.findRenderObject() as RenderBox?;
      if (box != null && box.attached && box.paintBounds.contains(box.globalToLocal(global))) return k.key;
    }
    return null;
  }

  Future<void> _dropped(DropDoneDetails d) async {
    final here = _here;
    if (here == null || DragOut.active) return;
    final folder = _folderAt(d.globalPosition);
    final to = folder == null ? here : (root: here.root, path: _join(here.path, folder));
    try {
      final files = <LocalFile>[], folders = <Directory>[];
      var skipped = 0;
      for (final f in d.files) {
        if (await FileSystemEntity.isFile(f.path)) {
          files.add((file: File(f.path), name: f.path.split(Platform.pathSeparator).last));
        } else if (await FileSystemEntity.isDirectory(f.path)) {
          folders.add(Directory(f.path));
        } else {
          skipped++;
        }
      }
      if (skipped > 0 && mounted) _say('$skipped elementi ignorati: non sono file di questo computer.');
      await _uploadTo(to, files);
      for (final d in folders) {
        await _uploadFolder(to, d);
      }
    } catch (e) {
      if (mounted) _say('$e');
    }
  }

  static String _lastPart(String path) =>
      path.split(Platform.pathSeparator).lastWhere((p) => p.isNotEmpty);

  Future<void> _mkdir(Place at, String name) async {
    try {
      await widget.store.request(widget.device, '/files/mkdir',
          post: true, query: {'root': at.root, 'path': at.path, 'name': name});
    } on AgentException catch (e) {
      if (const {'Not Found', 'Non trovato', 'Method Not Allowed'}.contains(e.message)) {
        throw AgentException("Per ricevere cartelle va aggiornato l'agent di ${widget.device.name}");
      }
      rethrow;
    }
  }

  Future<void> _uploadFolder(Place to, Directory source) async {
    final name = _lastPart(source.path);
    final clash = (await _fetch(to)).any((e) => e.name.toLowerCase() == name.toLowerCase());
    if (clash && (!mounted || !await _confirmOverwrite(name, folder: true))) return;
    var done = 0, failed = 0;

    /// Falso: inutile proseguire (annullato, o dispositivo irraggiungibile).
    Future<bool> walk(Place at, Directory dir) async {
      final name = _lastPart(dir.path);
      await _mkdir(at, name);
      final inside = (root: at.root, path: _join(at.path, name));
      // I collegamenti si saltano: potrebbero portare fuori dalla cartella o girare in tondo.
      final entries = await dir.list(followLinks: false).toList()
        ..sort((a, b) => a.path.compareTo(b.path));
      for (final e in entries) {
        if (e is Directory && !await walk(inside, e)) return false;
        if (e is! File) continue;
        final t = await widget.store.transfers
            .upload(widget.device, inside.root, inside.path, e, _lastPart(e.path), overwrite: clash);
        if (t.error == null) {
          done++;
          widget.store.transfers.dismiss(t);
        } else {
          failed++;
          if (!t.refused) return false;
        }
      }
      return true;
    }

    final whole = await walk(to, source);
    if (!mounted) return;
    _say('"$name": $done file caricati${failed > 0 ? ', $failed non riusciti' : ''}'
        '${whole ? '' : '. Caricamento interrotto'}');
    if (_here == to) _refresh();
  }

  // ---------------------------------------------------------------- interfaccia
  @override
  Widget build(BuildContext context) => PopScope(
        // Il tasto indietro del telefono risale di una cartella; su PC c'e' la barra.
        canPop: !Phone.supported || _parts.isEmpty,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _up();
        },
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.backspace): _up,
            const SingleActivator(LogicalKeyboardKey.arrowUp, alt: true): _up,
            const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true): () => _step(-1),
            const SingleActivator(LogicalKeyboardKey.arrowRight, alt: true): () => _step(1),
            const SingleActivator(LogicalKeyboardKey.f5): _refresh,
            const SingleActivator(LogicalKeyboardKey.keyA, control: true): _selectAll,
            const SingleActivator(LogicalKeyboardKey.escape): _clear,
            const SingleActivator(LogicalKeyboardKey.enter): _openSelection,
          },
          child: Focus(
            autofocus: true,
            child: Scaffold(
              appBar: AppBar(title: Text('File · ${widget.device.name}'), toolbarHeight: 48),
              body: LayoutBuilder(builder: (context, box) {
                final wide = box.maxWidth >= 700;
                return Column(children: [
                  _toolbar(wide),
                  SizedBox(height: 2, child: _loading ? const LinearProgressIndicator() : null),
                  const Divider(height: 1),
                  Expanded(
                    child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      if (wide) ...[_sidebar(), const VerticalDivider(width: 1)],
                      Expanded(child: _dropArea(_pane(wide))),
                    ]),
                  ),
                  _transfers(),
                  const Divider(height: 1),
                  _statusBar(),
                ]);
              }),
            ),
          ),
        ),
      );

  Widget _button(String tip, IconData icon, VoidCallback? onPressed) =>
      IconButton(tooltip: tip, icon: Icon(icon, size: 20), visualDensity: VisualDensity.compact, onPressed: onPressed);

  Widget _toolbar(bool wide) {
    final ready = _here != null;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(children: [
        if (wide) ...[
          _button('Indietro', Icons.arrow_back, _at > 0 ? () => _step(-1) : null),
          _button('Avanti', Icons.arrow_forward, _at < _history.length - 1 ? () => _step(1) : null),
        ],
        _button('Cartella superiore', Icons.arrow_upward, _parts.isEmpty ? null : _up),
        const SizedBox(width: 4),
        Expanded(child: _pathBar(wide)),
        const SizedBox(width: 4),
        _button(_grid ? 'Vista dettagli' : 'Vista a icone', _grid ? Icons.view_list : Icons.grid_view,
            () => setState(() => _grid = !_grid)),
        _button('Aggiorna', Icons.refresh, _refresh),
        if (wide)
          FilledButton.tonalIcon(
              onPressed: ready ? _pick : null, icon: const Icon(Icons.upload, size: 18), label: const Text('Carica'))
        else
          _button('Carica', Icons.upload, ready ? _pick : null),
      ]),
    );
  }

  Widget _pathBar(bool wide) {
    final colors = Theme.of(context).colorScheme;
    Widget crumb(String text, int depth) => TextButton(
          style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 32),
              foregroundColor: depth == _parts.length ? colors.onSurface : colors.onSurfaceVariant),
          onPressed: () => _crumb(depth),
          child: Text(text),
        );
    return Container(
      height: 36,
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(color: colors.surfaceContainerHigh, borderRadius: BorderRadius.circular(8)),
      child: _here == null
          ? null
          : SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              reverse: true, // percorsi lunghi: si vede la fine
              child: Row(children: [
                if (!wide && _roots.length > 1)
                  PopupMenuButton<String>(
                    tooltip: 'Cartelle condivise',
                    icon: const Icon(Icons.folder_shared, size: 18),
                    onSelected: (r) => _go((root: r, path: '')),
                    itemBuilder: (_) => [for (final r in _roots) PopupMenuItem(value: r, child: Text(r))],
                  ),
                crumb(_here!.root, 0),
                for (final (i, p) in _parts.indexed) ...[
                  Icon(Icons.chevron_right, size: 16, color: colors.outline),
                  crumb(p, i + 1),
                ],
              ]),
            ),
    );
  }

  Widget _sidebar() => SizedBox(
        width: 200,
        child: ListView(padding: const EdgeInsets.all(8), children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
            child: Text('Cartelle condivise', style: Theme.of(context).textTheme.labelMedium),
          ),
          for (final r in _roots)
            ListTile(
              dense: true,
              visualDensity: VisualDensity.compact,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              selected: r == _here?.root,
              selectedTileColor: Theme.of(context).colorScheme.secondaryContainer,
              leading: const Icon(Icons.folder_shared, size: 20),
              title: Text(r, overflow: TextOverflow.ellipsis),
              onTap: () => _go((root: r, path: '')),
            ),
        ]),
      );

  Widget _dropArea(Widget child) {
    if (Phone.supported) return child;
    final colors = Theme.of(context).colorScheme;
    final target = _dropFolder ?? (_parts.isEmpty ? _here?.root : _parts.last);
    void hover(DropEventDetails d) {
      if (DragOut.active) return;
      final f = _folderAt(d.globalPosition);
      if (!_dragging || f != _dropFolder) setState(() { _dragging = true; _dropFolder = f; });
    }

    return DropTarget(
      // Una finestra di dialogo sopra la pagina non deve lasciar passare i file.
      enable: _here != null && (ModalRoute.of(context)?.isCurrent ?? true),
      onDragEntered: hover,
      onDragUpdated: hover,
      onDragExited: (_) => setState(() { _dragging = false; _dropFolder = null; }),
      onDragDone: _dropped,
      child: Stack(children: [
        Positioned.fill(child: child),
        if (_dragging)
          Positioned.fill(
            child: IgnorePointer(
              child: Container(
                alignment: Alignment.bottomCenter,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: .08),
                    border: Border.all(color: colors.primary, width: 2)),
                child: Chip(avatar: const Icon(Icons.upload), label: Text('Rilascia per caricare in "$target"')),
              ),
            ),
          ),
      ]),
    );
  }

  Widget _pane(bool wide) {
    if (_error != null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          const SizedBox(height: 12),
          OutlinedButton(onPressed: _refresh, child: const Text('Riprova')),
        ]),
      );
    }
    if (_items.isEmpty) {
      return Center(
          child: Text(_loading ? '' : Phone.supported ? 'Cartella vuota' : 'Cartella vuota. Trascina qui i file per caricarli.'));
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _clear, // clic nello spazio vuoto
      child: _grid ? _gridView() : _detailsView(wide),
    );
  }

  Widget _tile(Entry e, Widget child) {
    final colors = Theme.of(context).colorScheme;
    final selected = _selected.contains(e.name);
    final tile = Semantics(
      selected: selected,
      child: Material(
        key: e.isDir ? _folderKeys.putIfAbsent(e.name, GlobalKey.new) : null,
        color: selected
            ? colors.secondaryContainer
            : _dropFolder == e.name
                ? colors.primaryContainer
                : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          canRequestFocus: false, // la tastiera resta alla pagina
          onTap: () => _tap(e),
          onSecondaryTapUp: (d) => _menu(e, d.globalPosition),
          onLongPress: Phone.supported ? () => setState(() => _selected.add(e.name)) : null,
          child: child,
        ),
      ),
    );
    if (!DragOut.supported) return tile;
    return Listener(
      onPointerDown: (d) => _pressedAt =
          d.kind == PointerDeviceKind.mouse && d.buttons == kPrimaryButton ? d.position : null,
      onPointerMove: (m) => _pointerMove(e, m),
      onPointerUp: (_) => _pressedAt = null,
      onPointerCancel: (_) => _pressedAt = null,
      child: tile,
    );
  }

  Widget _gridView() => GridView.builder(
        padding: const EdgeInsets.all(12),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 124, mainAxisExtent: 116, mainAxisSpacing: 4, crossAxisSpacing: 4),
        itemCount: _items.length,
        itemBuilder: (context, i) {
          final e = _items[i];
          final (icon, color) = entryIcon(e);
          return Tooltip(
            message: e.isDir ? e.name : '${e.name}\n${fileSize(e.size)} · ${e.date}',
            waitDuration: const Duration(milliseconds: 700),
            child: _tile(
              e,
              Padding(
                padding: const EdgeInsets.all(6),
                child: Column(children: [
                  Icon(icon, size: 60, color: color),
                  const SizedBox(height: 4),
                  Text(e.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall),
                ]),
              ),
            ),
          );
        },
      );

  Widget _columns(Widget name, Widget size, Widget type, Widget modified, bool wide) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(children: [
          Expanded(child: name),
          SizedBox(width: 90, child: Align(alignment: Alignment.centerRight, child: size)),
          if (wide) ...[
            const SizedBox(width: 24),
            SizedBox(width: 110, child: type),
            SizedBox(width: 150, child: modified),
          ],
        ]),
      );

  Widget _detailsView(bool wide) {
    final small = Theme.of(context).textTheme.bodySmall;
    Widget header(String text, SortBy by) => InkWell(
          onTap: () => _sortBy(by),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Flexible(
                  child: Text(text,
                      overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.labelMedium)),
              if (_sort == by) Icon(_ascending ? Icons.arrow_drop_up : Icons.arrow_drop_down, size: 18),
            ]),
          ),
        );
    return Column(children: [
      _columns(header('Nome', SortBy.name), header('Dimensione', SortBy.size), header('Tipo', SortBy.type),
          header('Ultima modifica', SortBy.modified), wide),
      const Divider(height: 1),
      Expanded(
        child: ListView.builder(
          itemExtent: Phone.supported ? 48 : 32,
          padding: const EdgeInsets.symmetric(vertical: 4),
          itemCount: _items.length,
          itemBuilder: (context, i) {
            final e = _items[i];
            final (icon, color) = entryIcon(e);
            return _tile(
              e,
              _columns(
                  Row(children: [
                    Icon(icon, size: 20, color: color),
                    const SizedBox(width: 10),
                    Expanded(child: Text(e.name, overflow: TextOverflow.ellipsis)),
                  ]),
                  Text(e.isDir ? '' : fileSize(e.size), style: small),
                  Text(e.type, style: small, overflow: TextOverflow.ellipsis),
                  Text(e.date, style: small),
                  wide),
            );
          },
        ),
      ),
    ]);
  }

  Widget _statusBar() {
    final chosen = _selection.toList(), files = chosen.where((e) => !e.isDir).toList();
    final bytes = files.fold<int>(0, (s, e) => s + e.size);
    final text = chosen.isEmpty
        ? '${_items.length} elementi'
        : '${chosen.length} di ${_items.length} selezionati${files.isEmpty ? '' : ' · ${fileSize(bytes)}'}';
    return SizedBox(
      height: 40,
      child: Row(children: [
        const SizedBox(width: 16),
        Expanded(child: Text(text, style: Theme.of(context).textTheme.bodySmall)),
        if (files.isNotEmpty)
          TextButton.icon(
              onPressed: () => _download(files),
              icon: const Icon(Icons.download, size: 18),
              label: const Text('Scarica')),
        const SizedBox(width: 8),
      ]),
    );
  }

  Widget _transfers() => ListenableBuilder(
        listenable: widget.store.transfers,
        builder: (context, _) {
          final ts = [
            for (final t in widget.store.transfers.items)
              if (t.device.id == widget.device.id) t
          ];
          if (ts.isEmpty) return const SizedBox.shrink();
          return Container(
            constraints: const BoxConstraints(maxHeight: 160),
            color: Theme.of(context).colorScheme.surfaceContainer,
            child: ListView(shrinkWrap: true, children: [for (final t in ts) _transfer(t)]),
          );
        },
      );

  Widget _transfer(Transfer t) {
    final total = t.total;
    return ListTile(
      dense: true,
      visualDensity: VisualDensity.compact,
      leading: Icon(
          t.error != null
              ? Icons.error_outline
              : t.running
                  ? (t.upload ? Icons.upload : Icons.download)
                  : Icons.check,
          size: 20),
      title: Text(t.name, overflow: TextOverflow.ellipsis),
      subtitle: t.running
          ? Row(children: [
              Expanded(
                child: LinearProgressIndicator(
                    value: total == null || total == 0 ? null : (t.done / total).clamp(0, 1).toDouble()),
              ),
              const SizedBox(width: 12),
              Text(fileSize(t.done) + (total == null ? '' : ' / ${fileSize(total)}')),
            ])
          : Text(t.error ?? t.result!, overflow: TextOverflow.ellipsis),
      trailing: IconButton(
        tooltip: t.running ? 'Annulla' : 'Chiudi',
        icon: const Icon(Icons.close, size: 18),
        onPressed: () => t.running ? t.cancel() : widget.store.transfers.dismiss(t),
      ),
    );
  }
}
