// File manager: barra laterale, percorso cliccabile, vista a icone o dettagli, selezione, trascinamento.
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'devices.dart';
import 'drag_out.dart';
import 'file_tools.dart';
import 'palette.dart';
import 'phone.dart';
import 'transfers.dart';
import 'ui/kit.dart';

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
        parent = j['parent'] as String?,
        isDir = j['is_dir'] == true,
        size = (j['size'] as num?)?.toInt() ?? 0,
        modified = DateTime.fromMillisecondsSinceEpoch(((j['modified'] as num? ?? 0) * 1000).round());
  final String name;
  final bool isDir;
  final int size;
  final DateTime modified;
  final String? parent; // solo nei risultati di ricerca: la cartella che lo contiene

  /// Unico nell'elenco: tra i risultati di ricerca lo stesso nome puo' ripetersi.
  String get id => parent == null ? name : '$parent/$name';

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

/// Ogni famiglia di file ha un colore della palette: cambia con lei.
(IconData, Color) entryIcon(Entry e, AppPalette p) {
  final (icon, color) = e.isDir
      ? (Icons.folder, p.accent)
      : switch (e.ext) {
          'jpg' || 'jpeg' || 'png' || 'gif' || 'webp' || 'heic' || 'svg' || 'bmp' => (Icons.image, p.devices[0]),
          'mp4' || 'mkv' || 'avi' || 'mov' || 'webm' => (Icons.movie, p.devices[2]),
          'mp3' || 'flac' || 'wav' || 'ogg' || 'm4a' || 'opus' => (Icons.audio_file, p.devices[1]),
          'pdf' => (Icons.picture_as_pdf, p.bad),
          'zip' || 'rar' || '7z' || 'tar' || 'gz' || 'xz' || 'zst' => (Icons.folder_zip, p.warn),
          'txt' || 'md' || 'doc' || 'docx' || 'odt' => (Icons.description, p.devices[3]),
          'xls' || 'xlsx' || 'ods' || 'csv' => (Icons.table_chart, p.ok),
          'apk' => (Icons.android, p.ok),
          'exe' || 'msi' || 'appimage' || 'deb' => (Icons.apps, p.devices[3]),
          'py' || 'js' || 'json' || 'html' || 'css' || 'sh' || 'kt' || 'dart' || 'xml' || 'yml' => (Icons.code, p.devices[4]),
          _ => (Icons.insert_drive_file, p.dim),
        };
  return (icon, p.legible(color, ratio: 3));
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

/// Riquadri degli elementi rispetto all'inizio del contenuto. Si calcolano: quelli fuori vista non esistono.
Rect gridCell(int i, double width) {
  const pad = 12.0, gap = 4.0;
  final usable = width - 2 * pad, columns = max(1, (usable / (_cellWidth + gap)).ceil());
  final w = (usable - gap * (columns - 1)) / columns;
  return Rect.fromLTWH(pad + (i % columns) * (w + gap), pad + (i ~/ columns) * (_cellHeight + gap), w, _cellHeight);
}

const _cellWidth = 124.0, _cellHeight = 116.0;
double get _rowHeight => Phone.supported ? 48 : 32;
Rect rowCell(int i, double width) => Rect.fromLTWH(0, 4 + i * _rowHeight, width, _rowHeight);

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
  Map<String, bool?> _write = {}; // null: agent vecchio, senza permessi ne' operazioni
  String? _query; // ricerca in corso: _items sono i risultati
  bool _partial = false;
  int _working = 0; // operazioni in corso sull'agent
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

  // Rettangolo di selezione col mouse
  final _scroll = ScrollController();
  Offset? _bandFrom; // rispetto al contenuto: resta fermo mentre si scorre
  Offset _bandTo = Offset.zero; // rispetto all'area visibile
  Set<String> _bandBase = {}; // selezione da mantenere (Ctrl)
  bool _banding = false; // resta vero fino al clic dopo: il rilascio non e' un clic
  Timer? _bandScroll;

  bool _dragging = false;
  String? _dropFolder;
  final Map<String, GlobalKey> _folderKeys = {};

  Place? get _here => _at < 0 ? null : _history[_at];
  List<String> get _parts => _here == null || _here!.path.isEmpty ? [] : _here!.path.split('/');
  static String _join(String path, String name) => path.isEmpty ? name : '$path/$name';
  String _pathOf(Entry e) => _join(e.parent ?? _here!.path, e.name);
  bool get _modern => _write[_here?.root] != null;
  bool get _writable => _here != null && (_write[_here!.root] ?? true);

  @override
  void initState() {
    super.initState();
    _init();
    if (DragOut.supported) DragOut.clean().ignore();
  }

  @override
  void dispose() {
    _bandScroll?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- navigazione
  Future<void> _init() async {
    setState(() { _loading = true; _error = null; });
    try {
      await _loadRoots();
      if (!mounted) return;
      if (_roots.isEmpty) throw const AgentException('Nessuna cartella condivisa. Si scelgono sul dispositivo, in Cartelle');
      await _go((root: _roots.first, path: ''));
    } catch (e) {
      if (mounted) setState(() { _error = '$e'; _loading = false; });
    }
  }

  Future<void> _loadRoots() async {
    final r = await widget.store.requestJson(widget.device, widget.device.at('files', 'roots')) as List;
    if (!mounted) return;
    setState(() {
      _roots = [for (final x in r) x['id'] as String];
      _write = {for (final x in r) x['id'] as String: x['writable'] as bool?};
    });
  }

  /// Aggiornamento chiesto dall'utente: rilegge anche i permessi delle cartelle.
  void _reload() {
    if (_here != null) _loadRoots().ignore();
    _refresh();
  }

  Future<List<Entry>> _fetch(Place p) async {
    final r = await widget.store
        .request(widget.device, widget.device.at('files', 'list'), query: {'root': p.root, 'path': p.path});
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
        _query = null;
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

  void _refresh() {
    if (_here == null) {
      _init();
    } else if (_query != null) {
      _search(_query!);
    } else {
      _go(_here!, historyIndex: _at);
    }
  }

  Future<void> _askSearch() async {
    final q = await askText(context, 'Cerca in "${_parts.isEmpty ? _here!.root : _parts.last}"', 'Cerca',
        initial: _query ?? '');
    if (q != null && mounted) await _search(q);
  }

  Future<void> _search(String q) async {
    final my = ++_request, here = _here!;
    setState(() { _loading = true; _error = null; });
    try {
      final r = await widget.store.request(widget.device, widget.device.at('files', 'search'),
          query: {'root': here.root, 'path': here.path, 'q': q}, timeout: const Duration(seconds: 15));
      if (!mounted || my != _request) return;
      setState(() {
        _query = q;
        _partial = r['truncated'] == true;
        _items = sortEntries(
            [for (final j in r['items'] as List) Entry(j as Map<String, dynamic>)], _sort, _ascending);
        _selected.clear();
        _anchor = null;
        _folderKeys.clear();
        _loading = false;
      });
    } catch (e) {
      if (!mounted || my != _request) return;
      setState(() => _loading = false);
      _say('$e');
    }
  }

  void _closeSearch() => _go(_here!, historyIndex: _at);
  void _up() {
    if (_query != null) return _closeSearch();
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
    if (_banding) return;
    final now = DateTime.now();
    final doubled = _lastTap == e.id && now.difference(_lastTapAt) < kDoubleTapTimeout;
    _lastTap = doubled ? null : e.id;
    _lastTapAt = now;
    final keys = HardwareKeyboard.instance;
    final many = keys.isControlPressed || keys.isMetaPressed;
    if (Phone.supported) {
      if (_selected.isEmpty && (e.isDir || canPreview(e))) return _open(e);
      return setState(() => _selected.remove(e.id) || _selected.add(e.id));
    }
    if (doubled && !many && !keys.isShiftPressed) return _open(e);
    setState(() {
      if (keys.isShiftPressed && _anchor != null) {
        final a = _items.indexWhere((x) => x.id == _anchor), b = _items.indexOf(e);
        _selected
          ..clear()
          ..addAll(_items.sublist(a < b ? a : b, (a < b ? b : a) + 1).map((x) => x.id));
        return;
      }
      if (many) {
        _selected.remove(e.id) || _selected.add(e.id);
      } else {
        _selected
          ..clear()
          ..add(e.id);
      }
      _anchor = e.id;
    });
  }

  void _open(Entry e) {
    if (e.isDir) {
      _go((root: _here!.root, path: _pathOf(e)));
    } else if (canPreview(e)) {
      showDialog<void>(
          context: context,
          builder: (_) => PreviewDialog(
              store: widget.store,
              device: widget.device,
              root: _here!.root,
              path: _pathOf(e),
              entry: e,
              onDownload: () => _download([e])));
    } else {
      _download([e]);
    }
  }

  Iterable<Entry> get _selection => _items.where((e) => _selected.contains(e.id));

  void _openSelection() {
    final s = _selection.toList();
    if (s.length == 1) {
      _open(s.single);
    } else {
      _download(s);
    }
  }

  void _selectAll() => setState(() => _selected.addAll(_items.map((e) => e.id)));
  void _clear() => setState(_selected.clear);

  Future<void> _menu(Entry e, Offset at) async {
    if (!_selected.contains(e.id)) {
      setState(() { _selected..clear()..add(e.id); _anchor = e.id; });
    }
    final size = (Overlay.of(context).context.findRenderObject()! as RenderBox).size;
    final action = await showMenu<VoidCallback>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, size.width - at.dx, size.height - at.dy),
      items: _actions(),
    );
    if (mounted) action?.call();
  }

  /// Le stesse voci nel menu contestuale e, sul telefono, nella barra in basso.
  List<PopupMenuEntry<VoidCallback>> _actions() {
    final chosen = _selection.toList(), files = chosen.where((x) => !x.isDir).length;
    final edit = _modern && _writable;
    return [
      if (chosen.length == 1 && (chosen.single.isDir || canPreview(chosen.single)))
        PopupMenuItem(value: () => _open(chosen.single), child: const Text('Apri')),
      if (chosen.length == 1 && !chosen.single.isDir)
        if (_downloaded(chosen.single) case final t?)
          PopupMenuItem(value: () => _launch(t), child: const Text('Apri il file scaricato')),
      PopupMenuItem(
          enabled: files > 0,
          value: () => _download(chosen),
          child: Text(files > 1 ? 'Scarica $files file' : 'Scarica')),
      PopupMenuItem(value: () => _toClipboard(cut: false), child: const Text('Copia')),
      if (edit) ...[
        PopupMenuItem(value: () => _toClipboard(cut: true), child: const Text('Taglia')),
        if (chosen.length == 1) PopupMenuItem(value: _rename, child: const Text('Rinomina')),
        PopupMenuItem(value: _delete, child: const Text('Sposta nel cestino')),
      ],
      PopupMenuItem(value: _selectAll, child: const Text('Seleziona tutto')),
    ];
  }

  // ---------------------------------------------------------------- operazioni
  Future<void> _post(String path, Map<String, String> query) async {
    await widget.store.request(widget.device, widget.device.at('files', path), post: true, query: query, timeout: longTimeout);
  }

  /// Una alla volta: un errore su un elemento non ferma gli altri.
  Future<int> _each<T>(Iterable<T> items, String Function(T) name, Future<void> Function(T) work) async {
    final errors = <String>[];
    var done = 0;
    setState(() => _working++);
    for (final i in items) {
      try {
        await work(i);
        done++;
      } catch (e) {
        errors.add('"${name(i)}": $e');
      }
    }
    if (!mounted) return done;
    setState(() => _working--);
    if (errors.isNotEmpty) {
      _say(errors.length == 1 ? errors.single : '${errors.length} elementi non riusciti. ${errors.first}');
    }
    _refresh();
    return done;
  }

  bool get _canEdit {
    if (_here == null) return false;
    if (_modern && _writable) return true;
    _say(_modern ? _readOnly : "Per questa operazione va aggiornato l'agent di ${widget.device.name}");
    return false;
  }

  String get _readOnly => '"${_here!.root}" è in sola lettura: si cambia su ${widget.device.name}';

  Future<void> _rename() async {
    final chosen = _selection.toList(), root = _here!.root;
    if (chosen.length != 1 || !_canEdit) return;
    final e = chosen.single, path = _pathOf(e);
    final name = await askText(context, 'Rinomina', 'Rinomina', initial: e.name);
    if (name == null || name == e.name || !mounted) return;
    await _each([e], (e) => e.name, (e) => _post('rename', {'root': root, 'path': path, 'name': name}));
  }

  Future<void> _newFolder() async {
    final here = _here!;
    final name = await askText(context, 'Nuova cartella', 'Crea');
    if (name == null || !mounted) return;
    await _each([name], (n) => n, (n) async {
      if ((await _fetch(here)).any((e) => e.name.toLowerCase() == n.toLowerCase())) {
        throw const AgentException('Esiste già un elemento con questo nome');
      }
      await _mkdir(here, n);
    });
  }

  Future<void> _delete() async {
    final chosen = [for (final e in _selection) (name: e.name, path: _pathOf(e))], root = _here?.root;
    if (chosen.isEmpty || !_canEdit) return;
    final what = chosen.length == 1 ? '"${chosen.single.name}"' : '${chosen.length} elementi';
    if (!await confirm(context, 'Spostare nel cestino?',
        '$what: si può ripristinare dal cestino finché non lo svuoti.', 'Sposta nel cestino')) {
      return;
    }
    if (!mounted) return;
    await _each(chosen, (e) => e.name, (e) => _post('delete', {'root': root!, 'path': e.path}));
  }

  Future<void> _openTrash() async {
    await showDialog<void>(
        context: context,
        builder: (_) => TrashDialog(
            store: widget.store, device: widget.device, root: _here!.root, writable: _writable));
    if (mounted) _refresh();
  }

  void _toClipboard({required bool cut}) {
    final chosen = [for (final e in _selection) (path: _pathOf(e), entry: e)];
    if (chosen.isEmpty || (cut && !_canEdit)) return;
    FileClipboard.current.value = FileClipboard(widget.device, _here!.root, chosen, cut: cut);
    _clear(); // la barra in basso mostra subito "Incolla"
  }

  Future<void> _paste() async {
    final clip = FileClipboard.current.value, to = _here;
    if (clip == null || to == null) return;
    if (!_writable) return _say(_readOnly);
    if (clip.device.id != widget.device.id) return _pasteFrom(clip, to);
    if (!_canEdit) return;
    if (clip.cut) FileClipboard.current.value = null;
    await _each(clip.items, (i) => i.entry.name, (i) => _post(clip.cut ? 'move' : 'copy',
        {'root': clip.root, 'path': i.path, 'to_root': to.root, 'to_path': to.path}));
  }

  /// Linux accetta nomi che Windows e la memoria di Android rifiutano.
  String _nameHere(String name) => widget.device.type == 'linux'
      ? name
      : name.replaceAll(RegExp(r'[\\:*?"<>|\x00-\x1f]'), '_').replaceAll(RegExp(r'[. ]+$'), '_');

  /// Da un altro dispositivo. Gli originali restano sempre: meglio un doppione che un file perso.
  Future<void> _pasteFrom(FileClipboard clip, Place to) async {
    var done = 0, failed = 0;
    setState(() => _working++);

    /// Falso: inutile proseguire (annullato, o dispositivo irraggiungibile).
    Future<bool> file(String path, String name, Place at, bool overwrite) async {
      final t = await widget.store.transfers
          .relay(clip.device, clip.root, path, widget.device, at.root, at.path, name, overwrite: overwrite);
      if (t.error == null) {
        done++;
        widget.store.transfers.dismiss(t);
        return true;
      }
      failed++;
      return t.refused;
    }

    Future<bool> folder(String path, String name, Place at, bool overwrite, Set<String> above) async {
      final r = await widget.store
          .request(clip.device, clip.device.at('files', 'list'), query: {'root': clip.root, 'path': path});
      final real = r['path'] as String;
      if (above.contains(real)) return true; // collegamento a una cartella che la contiene
      await _mkdir(at, name);
      final inside = (root: at.root, path: _join(at.path, name));
      for (final e in [for (final j in r['items'] as List) Entry(j as Map<String, dynamic>)]) {
        final p = _join(path, e.name), n = _nameHere(e.name);
        try {
          final go = e.isDir
              ? await folder(p, n, inside, overwrite, {...above, real})
              : await file(p, n, inside, overwrite);
          if (!go) return false;
        } on AgentException {
          failed++; // sottocartella non leggibile o nome rifiutato
        }
      }
      return true;
    }

    var whole = true;
    String? error;
    try {
      final existing = {for (final e in await _fetch(to)) e.name.toLowerCase()};
      for (final i in clip.items) {
        final name = _nameHere(i.entry.name), clash = existing.contains(name.toLowerCase());
        if (clash && (!mounted || !await _confirmOverwrite(name, folder: i.entry.isDir))) continue;
        whole = i.entry.isDir
            ? await folder(i.path, name, to, clash, {})
            : await file(i.path, name, to, clash);
        if (!whole) break;
      }
    } catch (e) {
      error = '$e';
    }
    if (!mounted) return;
    setState(() => _working--);
    _say('$done file copiati da ${clip.device.name}'
        '${failed > 0 ? ', $failed non riusciti' : ''}${whole ? '' : '. Copia interrotta'}'
        '${error == null ? '' : '. $error'}'
        '${clip.cut && done > 0 ? '. Gli originali restano al loro posto' : ''}');
    if (_here == to) _refresh();
  }

  // ---------------------------------------------------------------- trasferimenti
  void _say(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _download(List<Entry> entries) async {
    final root = _here!.root;
    final files = entries.where((e) => !e.isDir).toList();
    if (files.length < entries.length) {
      _say(DragOut.supported
          ? 'Per scaricare una cartella trascinala fuori: qui scarico solo i file.'
          : 'Le cartelle non si possono scaricare: scarico solo i file.');
    }
    for (final f in [for (final f in files) (path: _pathOf(f), name: f.name, size: f.size)]) {
      await widget.store.transfers.download(widget.device, root, f.path, f.name, f.size);
    }
  }

  /// Lo scaricamento riuscito piu' recente di questo file.
  Transfer? _downloaded(Entry e) {
    final source = '${_here!.root}/${_pathOf(e)}';
    return widget.store.transfers.items
        .where((t) => t.canOpen && t.device.id == widget.device.id && t.source == source)
        .firstOrNull;
  }

  Future<void> _launch(Transfer t) async {
    try {
      await t.open();
    } catch (e) {
      if (mounted) _say('$e');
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

  /// Il trascinamento del file parte da icona e nome, o da tutto il riquadro se e' gia' selezionato.
  Widget _handle(Entry e, Widget child, {bool onlySelected = false}) => !DragOut.supported
      ? child
      : Listener(
          onPointerDown: (d) {
            if (d.kind != PointerDeviceKind.mouse || d.buttons != kPrimaryButton) return;
            if (!onlySelected || _selected.contains(e.id)) _pressedAt = d.position;
          },
          onPointerMove: (m) => _pointerMove(e, m),
          onPointerUp: (_) => _pressedAt = null,
          onPointerCancel: (_) => _pressedAt = null,
          child: child,
        );

  /// Trascinando da uno spazio vuoto si disegna il rettangolo di selezione.
  Widget _band(Rect Function(int, double) cell, Widget list) {
    if (Phone.supported) return list;
    return LayoutBuilder(builder: (context, box) {
      final size = box.biggest;
      final from = _banding && _bandFrom != null ? _bandFrom! - Offset(0, _scroll.offset) : null;
      return Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (d) {
          _banding = false;
          _bandFrom = null;
          // Gli ascoltatori dei file vengono prima: se uno ha preso il clic, si trascina quello.
          if (_pressedAt != null || d.kind != PointerDeviceKind.mouse || d.buttons != kPrimaryButton) return;
          if (d.localPosition.dx > size.width - 12) return; // barra di scorrimento
          final keys = HardwareKeyboard.instance;
          _bandBase = keys.isControlPressed || keys.isMetaPressed ? {..._selected} : {};
          _bandFrom = d.localPosition + Offset(0, _scroll.offset);
        },
        onPointerMove: (m) {
          if (_bandFrom == null) return;
          _bandTo = m.localPosition;
          if (!_banding && (_bandTo + Offset(0, _scroll.offset) - _bandFrom!).distance < 6) return;
          _banding = true;
          _bandSelect(cell, size);
          _bandScroll ??= Timer.periodic(const Duration(milliseconds: 16), (_) => _bandEdge(cell, size));
        },
        onPointerUp: (_) => _bandEnd(),
        onPointerCancel: (_) => _bandEnd(),
        child: Stack(children: [
          Positioned.fill(child: list),
          if (from != null)
            Positioned.fromRect(
              rect: Rect.fromPoints(from, _bandTo).intersect(Offset.zero & size),
              child: IgnorePointer(
                child: DecoratedBox(
                  key: const ValueKey('selezione'),
                  decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primary.withValues(alpha: .15),
                      border: Border.all(color: Theme.of(context).colorScheme.primary)),
                ),
              ),
            ),
        ]),
      );
    });
  }

  void _bandSelect(Rect Function(int, double) cell, Size size) {
    final area = Rect.fromPoints(_bandFrom!, _bandTo + Offset(0, _scroll.offset));
    setState(() {
      _selected
        ..clear()
        ..addAll(_bandBase)
        ..addAll([
          for (final (i, e) in _items.indexed)
            if (cell(i, size.width).overlaps(area)) e.id
        ]);
      _anchor = null;
    });
  }

  /// Vicino ai bordi, o oltre, l'elenco scorre: piu' ci si allontana, piu' va veloce.
  void _bandEdge(Rect Function(int, double) cell, Size size) {
    const edge = 24.0;
    final y = _bandTo.dy;
    final by = y < edge ? y - edge : y > size.height - edge ? y - size.height + edge : 0.0;
    if (by == 0 || !_scroll.hasClients) return;
    final p = _scroll.position;
    final to = (p.pixels + by.clamp(-80, 80) / 4).clamp(p.minScrollExtent, p.maxScrollExtent);
    if (to == p.pixels) return;
    _scroll.jumpTo(to);
    _bandSelect(cell, size);
  }

  void _bandEnd() {
    _bandScroll?.cancel();
    _bandScroll = null;
    if (_bandFrom != null) setState(() => _bandFrom = null);
  }

  void _pointerMove(Entry e, PointerMoveEvent m) {
    final from = _pressedAt;
    if (from == null || (m.position - from).distance < 8) return;
    _pressedAt = null;
    _dragOut(e);
  }

  Future<void> _dragOut(Entry e) async {
    if (!_selected.contains(e.id)) {
      setState(() { _selected..clear()..add(e.id); _anchor = e.id; });
    }
    final here = _here!;
    DragOut.onError = (text) {
      if (mounted) _say(text);
    };
    try {
      await DragOut.start([
        for (final f in _selection)
          RemoteFile(widget.store, widget.device, here.root, _pathOf(f), f.name, f.size,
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
    if (!_writable) return _say(_readOnly);
    final folder = _folderAt(d.globalPosition);
    final to = folder == null ? here : (root: here.root, path: _query == null ? _join(here.path, folder) : folder);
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
      await widget.store.request(widget.device, widget.device.at('files', 'mkdir'),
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
        canPop: !Phone.supported || (_parts.isEmpty && _query == null && _selected.isEmpty),
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          _selected.isEmpty ? _up() : _clear();
        },
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.backspace): _up,
            const SingleActivator(LogicalKeyboardKey.arrowUp, alt: true): _up,
            const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true): () => _step(-1),
            const SingleActivator(LogicalKeyboardKey.arrowRight, alt: true): () => _step(1),
            const SingleActivator(LogicalKeyboardKey.f5): _reload,
            const SingleActivator(LogicalKeyboardKey.f2): _rename,
            const SingleActivator(LogicalKeyboardKey.delete): _delete,
            const SingleActivator(LogicalKeyboardKey.keyC, control: true): () => _toClipboard(cut: false),
            const SingleActivator(LogicalKeyboardKey.keyX, control: true): () => _toClipboard(cut: true),
            const SingleActivator(LogicalKeyboardKey.keyV, control: true): _paste,
            const SingleActivator(LogicalKeyboardKey.keyF, control: true): () {
              if (_modern) _askSearch();
            },
            const SingleActivator(LogicalKeyboardKey.keyA, control: true): _selectAll,
            const SingleActivator(LogicalKeyboardKey.escape): _clear,
            const SingleActivator(LogicalKeyboardKey.enter): _openSelection,
          },
          child: Focus(
            autofocus: true,
            child: Scaffold(
              appBar: AppBar(
                  toolbarHeight: 52,
                  backgroundColor: context.pal.accent,
                  foregroundColor: context.pal.on(context.pal.accent),
                  title: Tape('File · ${widget.device.name}',
                      size: 18, color: context.pal.on(context.pal.accent), ink: context.pal.accent, tilt: -1.2)),
              body: LayoutBuilder(builder: (context, box) {
                final wide = box.maxWidth >= 700;
                return Column(children: [
                  _toolbar(wide),
                  SizedBox(height: 2, child: _loading || _working > 0 ? const LinearProgressIndicator() : null),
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
        _button('Cartella superiore', Icons.arrow_upward, _parts.isEmpty && _query == null ? null : _up),
        const SizedBox(width: 4),
        Expanded(child: _pathBar(wide)),
        const SizedBox(width: 4),
        _button(_grid ? 'Vista dettagli' : 'Vista a icone', _grid ? Icons.view_list : Icons.grid_view,
            () => setState(() => _grid = !_grid)),
        if (wide) _button('Cerca', Icons.search, _modern ? _askSearch : null),
        _button('Aggiorna', Icons.refresh, _reload),
        if (wide)
          FilledButton.tonalIcon(
              onPressed: ready && _writable ? _pick : null, icon: const Icon(Icons.upload, size: 18), label: const Text('Carica'))
        else
          _button('Carica', Icons.upload, ready && _writable ? _pick : null),
        PopupMenuButton<VoidCallback>(
          tooltip: 'Altro',
          enabled: ready,
          onSelected: (f) => f(),
          itemBuilder: (_) => [
            PopupMenuItem(enabled: _modern, value: _askSearch, child: const Text('Cerca')),
            PopupMenuItem(enabled: _writable, value: _newFolder, child: const Text('Nuova cartella')),
            PopupMenuItem(
                enabled: _writable && FileClipboard.current.value != null,
                value: _paste,
                child: const Text('Incolla')),
            PopupMenuItem(enabled: _modern, value: _openTrash, child: const Text('Cestino')),
          ],
        ),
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
      decoration: BoxDecoration(color: colors.surfaceContainerHigh),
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
                if (_query != null)
                  InputChip(
                      label: Text('Ricerca: $_query'),
                      visualDensity: VisualDensity.compact,
                      deleteButtonTooltipMessage: 'Chiudi la ricerca',
                      onDeleted: _closeSearch),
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
              selected: r == _here?.root,
              selectedTileColor: Theme.of(context).colorScheme.secondaryContainer,
              leading: const Icon(Icons.folder_shared, size: 20),
              title: Text(r, overflow: TextOverflow.ellipsis),
              trailing: _write[r] == false
                  ? const Tooltip(message: 'Sola lettura', child: Icon(Icons.lock_outline, size: 16))
                  : null,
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
                child: Chip(avatar: const Icon(Icons.upload), label: Text(_writable ? 'Rilascia per caricare in "$target"' : 'Cartella in sola lettura')),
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
          child: Text(_loading ? '' : _query != null ? 'Nessun risultato' : Phone.supported || !_writable ? 'Cartella vuota' : 'Cartella vuota. Trascina qui i file per caricarli.'));
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (!_banding) _clear(); // clic nello spazio vuoto
      },
      child: _grid && _query == null ? _gridView() : _detailsView(wide),
    );
  }

  Widget _tile(Entry e, Widget child) {
    final colors = Theme.of(context).colorScheme;
    final selected = _selected.contains(e.id);
    final tile = Semantics(
      selected: selected,
      child: Material(
        key: e.isDir ? _folderKeys.putIfAbsent(e.id, GlobalKey.new) : null,
        color: selected
            ? colors.secondaryContainer
            : _dropFolder == e.id
                ? colors.primaryContainer
                : Colors.transparent,
        child: InkWell(
          canRequestFocus: false, // la tastiera resta alla pagina
          onTap: () => _tap(e),
          onSecondaryTapUp: (d) => _menu(e, d.globalPosition),
          onLongPress: Phone.supported ? () => setState(() => _selected.add(e.id)) : null,
          child: child,
        ),
      ),
    );
    return _handle(e, tile, onlySelected: true);
  }

  Widget _picture(Entry e, Widget icon) => _modern && isImage(e)
      ? FileThumb(
          store: widget.store,
          device: widget.device,
          root: _here!.root,
          path: _pathOf(e),
          entry: e,
          size: 60,
          fallback: icon)
      : icon;

  Widget _gridView() => _band(gridCell, GridView.builder(
        controller: _scroll,
        padding: const EdgeInsets.all(12),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: _cellWidth, mainAxisExtent: _cellHeight, mainAxisSpacing: 4, crossAxisSpacing: 4),
        itemCount: _items.length,
        itemBuilder: (context, i) {
          final e = _items[i];
          final (icon, color) = entryIcon(e, context.pal);
          return Tooltip(
            message: e.isDir ? e.name : '${e.name}\n${fileSize(e.size)} · ${e.date}',
            waitDuration: const Duration(milliseconds: 700),
            child: _tile(
              e,
              Padding(
                padding: const EdgeInsets.all(6),
                child: Column(children: [
                  _handle(e, _picture(e, Icon(icon, size: 60, color: color))),
                  const SizedBox(height: 4),
                  _handle(
                      e,
                      Text(e.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodySmall)),
                ]),
              ),
            ),
          );
        },
      ));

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
        child: _band(rowCell, ListView.builder(
          controller: _scroll,
          itemExtent: _rowHeight,
          padding: const EdgeInsets.symmetric(vertical: 4),
          itemCount: _items.length,
          itemBuilder: (context, i) {
            final e = _items[i];
            final (icon, color) = entryIcon(e, context.pal);
            return _tile(
              e,
              _columns(
                  Row(children: [
                    _handle(e, Icon(icon, size: 20, color: color)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: _handle(
                            e,
                            Text.rich(
                                TextSpan(text: e.name, children: [
                                  if ((e.parent ?? '').isNotEmpty)
                                    TextSpan(text: '   ${e.parent}', style: small),
                                ]),
                                overflow: TextOverflow.ellipsis)),
                      ),
                    ),
                  ]),
                  Text(e.isDir ? '' : fileSize(e.size), style: small),
                  Text(e.type, style: small, overflow: TextOverflow.ellipsis),
                  Text(e.date, style: small),
                  wide),
            );
          },
        )),
      ),
    ]);
  }

  Widget _statusBar() {
    final chosen = _selection.toList(), files = chosen.where((e) => !e.isDir).toList();
    final bytes = files.fold<int>(0, (s, e) => s + e.size);
    final text = chosen.isEmpty
        ? '${_items.length} ${_query == null ? 'elementi' : _partial ? 'risultati, elenco parziale' : 'risultati'}'
        : '${chosen.length} di ${_items.length} selezionati${files.isEmpty ? '' : ' · ${fileSize(bytes)}'}';
    return SizedBox(
      height: 40,
      child: Row(children: [
        const SizedBox(width: 16),
        Expanded(
            child: Text(text, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall)),
        if (chosen.isEmpty && _writable)
          ValueListenableBuilder(
            valueListenable: FileClipboard.current,
            builder: (context, clip, _) => clip == null
                ? const SizedBox.shrink()
                : Row(children: [
                    TextButton.icon(
                        onPressed: _paste,
                        icon: const Icon(Icons.paste, size: 18),
                        label: Text('${clip.cut ? 'Sposta' : 'Incolla'} qui (${clip.items.length})')),
                    _button('Svuota appunti', Icons.close, () => FileClipboard.current.value = null),
                  ]),
          ),
        if (files.isNotEmpty)
          TextButton.icon(
              onPressed: () => _download(files),
              icon: const Icon(Icons.download, size: 18),
              label: const Text('Scarica')),
        if (chosen.isNotEmpty)
          PopupMenuButton<VoidCallback>(
              tooltip: 'Azioni', onSelected: (f) => f(), itemBuilder: (_) => _actions()),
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
          return Material(
            color: Theme.of(context).colorScheme.surfaceContainer,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 160),
              child: ListView(shrinkWrap: true, children: [for (final t in ts) _transfer(t)]),
            ),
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
      onTap: t.canOpen ? () => _launch(t) : null,
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (t.canOpen) TextButton(onPressed: () => _launch(t), child: const Text('Apri')),
        IconButton(
          tooltip: t.running ? 'Annulla' : 'Chiudi',
          icon: const Icon(Icons.close, size: 18),
          onPressed: () => t.running ? t.cancel() : widget.store.transfers.dismiss(t),
        ),
      ]),
    );
  }
}
