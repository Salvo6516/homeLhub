// The module pages: the agent sends blocks (see ui.py), here they take the look of the app.
import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'device_page.dart' show MeasureField, vividOf;
import 'devices.dart';
import 'file_tools.dart' show confirm;
import 'files_page.dart';
import 'l10n.dart';
import 'palette.dart';
import 'panels.dart';
import 'terminal_page.dart';
import 'ui/kit.dart';
import 'ui/theme.dart';
import 'vitals.dart' show Level, Vitals;

String? _text(Object? v) => v == null || '$v'.isEmpty ? null : '$v';
Level _level(Object? v) => switch (v) { 'warn' => Level.warn, 'bad' => Level.bad, _ => Level.normal };
List<Map> _maps(Object? v) => [...(v is List ? v : const []).whereType<Map>()];

/// Who a page talks to: null to read it, {action, value, fields} for an action.
typedef Talk = Future<Map<String, dynamic>> Function(Map<String, Object?>? action);

class ModulePanel extends StatefulWidget {
  ModulePanel({super.key, required DeviceStore this.store, required Device this.device, required this.id})
      : talk = ((a) => a == null
            ? store.request(device, '/m/$id/page', timeout: const Duration(seconds: 10))
            : store.request(device, '/m/$id/do', post: true, timeout: const Duration(seconds: 30), body: a));

  /// The settings of a module of this device, which never go through the network.
  const ModulePanel.local({super.key, required this.id, required this.talk}) : store = null, device = null;
  final DeviceStore? store;
  final Device? device;
  final String id;
  final Talk talk;
  @override
  State<ModulePanel> createState() => _ModulePanelState();
}

class _ModulePanelState extends State<ModulePanel> {
  List<Map>? _blocks;
  String? _error;
  Timer? _timer;
  bool _working = false; // an action is running: the buttons wait
  int _turn = 0; // a reading started before an action does not erase its outcome
  final _fields = <String, ({TextEditingController text, FocusNode focus})>{};
  final _given = <String, String>{}; // the last value sent by the agent, so as not to erase what is being typed

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _timer?.cancel();
    for (final f in _fields.values) {
      f.text.dispose();
      f.focus.dispose();
    }
    super.dispose();
  }

  void _show(Map page, {bool reset = false}) {
    _blocks = _maps(page['blocks']);
    _error = null;
    for (final b in _blocks!.where((b) => b['type'] == 'field')) {
      final id = '${b['id']}', value = '${b['value'] ?? ''}';
      final f = _fields.putIfAbsent(id, () => (text: TextEditingController(), focus: FocusNode()));
      if (reset || (_given[id] != value && !f.focus.hasFocus)) {
        f.text.text = value;
        _given[id] = value;
      }
    }
    _again(page['refresh']);
  }

  void _again([Object? seconds]) {
    _timer?.cancel();
    _timer = Timer(Duration(seconds: seconds is num ? seconds.clamp(1, 3600).round() : 5), _load);
  }

  Future<void> _load() async {
    final life = WidgetsBinding.instance.lifecycleState;
    if (_working || life == AppLifecycleState.hidden || life == AppLifecycleState.paused) return _again();
    final turn = ++_turn;
    try {
      final r = await widget.talk(null);
      if (mounted && turn == _turn) setState(() => _show(r));
    } catch (e) {
      if (!mounted || turn != _turn) return;
      setState(() => _error = '$e');
      _again();
    }
  }

  /// [form]: a button of the page, which takes what is in the fields. Those of a list do not.
  Future<void> _do(Map b, Object? value, {bool form = false}) async {
    final question = _text(b['confirm']);
    if (question != null && !await confirm(context, '${b['label']}', question, '${b['label']}')) return;
    if (!mounted || _working) return;
    _turn++;
    setState(() => _working = true);
    final messenger = ScaffoldMessenger.of(context);
    String? said;
    try {
      final r = await widget.talk(
          {'action': b['action'], 'value': value, 'fields': {for (final f in _fields.entries) f.key: f.value.text.text}});
      said = _text(r['message']);
      if (mounted) {
        if (form) FocusScope.of(context).unfocus();
        setState(() {
          if (r['page'] case final Map page) _show(page, reset: form);
        });
      }
    } catch (e) {
      said = '$e';
      _again();
    } finally {
      if (mounted) setState(() => _working = false);
    }
    if (said == null) return;
    messenger
      ..clearSnackBars() // the last outcome counts, not the queue
      ..showSnackBar(SnackBar(content: Text(said)));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal, blocks = _blocks;
    return ColoredBox(
      color: p.bg,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (_error != null)
                Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
              if (blocks == null && _error == null) const LinearProgressIndicator(),
              if (blocks != null) ..._layout(blocks),
            ]),
          ),
        ),
      ),
    );
  }

  /// Buttons and values next to each other share a line, as long as there is room.
  List<Widget> _layout(List<Map> blocks) {
    final out = <Widget>[];
    for (var i = 0; i < blocks.length; i++) {
      final type = blocks[i]['type'];
      if (type == 'button' || type == 'value') {
        final row = [for (var j = i; j < blocks.length && blocks[j]['type'] == type; j++) blocks[j]];
        i += row.length - 1;
        out.add(Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Wrap(
              spacing: type == 'value' ? 32 : 12,
              runSpacing: 10,
              children: [for (final b in row) type == 'value' ? _Value(b) : _button(b)]),
        ));
      } else if (_block(blocks[i]) case final w?) {
        out.add(w);
      }
    }
    return out;
  }

  Widget _button(Map b, {bool small = false}) {
    final press = _working ? null : () => _do(b, b['value'], form: !small);
    return small
        ? TextButton(onPressed: press, child: Text('${b['label']}'))
        : FilledButton(onPressed: press, child: Text('${b['label']}'));
  }

  Widget? _block(Map b) {
    final p = context.pal, label = '${b['label'] ?? ''}';
    if ((widget.store, widget.device?.of(widget.id)) case (final store?, final here?)) {
      switch (b['type']) {
        case 'stats':
          return _Stats(store: store, device: here);
        case 'media':
          return MediaPanel(store: store, device: here);
        case 'notifications':
          return NotificationsPanel(store: store, device: here);
        case 'files':
          return SizedBox(height: 560, child: FilesPage(store: store, device: here));
        case 'terminal':
          return SizedBox(height: 480, child: TerminalPanel(store: store, device: here));
      }
    }
    switch (b['type']) {
      case 'title':
        return Padding(
            padding: const EdgeInsets.only(top: 22, bottom: 6),
            child: Semantics(header: true, child: Text('${b['text']}', style: typed(21, color: p.ink))));
      case 'text':
        return Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: SelectableText('${b['text']}', style: b['mono'] == true ? typed(15, color: p.ink, bold: false) : null));
      case 'bar':
        final n = b['value'] is num ? b['value'] as num : null;
        return MergeSemantics(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Wrap(alignment: WrapAlignment.spaceBetween, spacing: 12, children: [
                Text('$label${n == null ? '' : ' ${n.round()}%'}', style: typed(18, color: p.ink)),
                if (_text(b['detail']) case final d?) Text(d, style: typed(15, color: p.ink, bold: false)),
              ]),
              const SizedBox(height: 8),
              SegBar(n,
                  color: vividOf(p, _level(b['level'])) ?? p.legible(p.accent, from: p.bg, ratio: 2.2),
                  off: mix(p.bg, p.ink, .12), height: 28, segments: 30),
            ]),
          ),
        );
      case 'list':
        final items = _maps(b['items']);
        if (items.isEmpty) {
          return Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Text(_text(b['empty']) ?? tr(
              'Nothing to show.')));
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final i in items) _item(i)]);
      case 'field':
        final f = _fields['${b['id']}'];
        return f == null
            ? null
            : Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: TextField(
                    controller: f.text,
                    focusNode: f.focus,
                    obscureText: b['secret'] == true,
                    autocorrect: false,
                    enableSuggestions: b['secret'] != true,
                    decoration: InputDecoration(labelText: label, hintText: _text(b['hint']))));
      case 'switch':
        return ToggleRow(
            title: label,
            detail: '${b['detail'] ?? ''}',
            value: b['on'] == true,
            onChanged: _working ? (_) {} : (v) => _do(b, v));
      case 'choice':
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: typed(18, color: p.ink)),
            const SizedBox(height: 8),
            Wrap(spacing: 10, runSpacing: 8, children: [
              for (final o in _maps(b['options']))
                Semantics(
                  selected: o['value'] == b['value'],
                  child: o['value'] == b['value']
                      ? FilledButton(onPressed: () {}, child: Text('${o['label']}'))
                      : OutlinedButton(onPressed: _working ? null : () => _do(b, o['value']), child: Text('${o['label']}')),
                ),
            ]),
          ]),
        );
    }
    return null; // from a newer version
  }

  Widget _item(Map i) {
    final p = context.pal, vivid = vividOf(p, _level(i['level'])), buttons = _maps(i['buttons']);
    return Container(
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.line))),
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 12, children: [
        Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text('${i['title']}', style: typed(18, color: p.ink)),
          if (_text(i['detail']) case final d?)
            Text(d, style: TextStyle(color: p.legible(vivid ?? p.dim))),
        ]),
        if (buttons.isNotEmpty) Wrap(spacing: 2, children: [for (final b in buttons) _button(b, small: true)]),
      ]),
    );
  }
}

class _Value extends StatelessWidget {
  const _Value(this.b);
  final Map b;
  @override
  Widget build(BuildContext context) {
    final p = context.pal, vivid = vividOf(p, _level(b['level']));
    return MergeSemantics(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text('${b['label'] ?? ''}', style: typed(16, color: p.ink)),
        Text.rich(TextSpan(
            text: '${b['value']}',
            style: typed(36, color: vivid == null ? p.ink : p.legible(vivid)),
            children: [if (_text(b['unit']) case final u?) TextSpan(text: ' $u', style: typed(18, color: p.ink))])),
        if (_text(b['detail']) case final d?) Text(d, style: TextStyle(color: p.legible(p.dim))),
      ]),
    );
  }
}

/// The measures inside the page of a module.
class _Stats extends DevicePanel {
  const _Stats({required super.store, required super.device});
  @override
  State<_Stats> createState() => _StatsState();
}

class _StatsState extends PanelState<_Stats> {
  @override
  String get path => widget.device.at('stats', 'stats');
  @override
  Duration get every => const Duration(seconds: 3);
  @override
  Widget content(BuildContext context, Map<String, dynamic> data) {
    final p = context.pal, v = Vitals(data), all = [v.headline, ...v.all], tones = p.tones(p.accent, all.length);
    return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final (i, m) in all.indexed) MeasureField(m, tone: tones[i])]);
  }
}
