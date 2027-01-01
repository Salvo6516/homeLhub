// Il terminale di un dispositivo: prima come entrare, poi la riga di comando.
import 'dart:io';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xterm/xterm.dart';
import 'file_tools.dart' show askText;
import 'palette.dart';
import 'panels.dart';
import 'ssh.dart';
import 'ui/icons.dart';
import 'ui/kit.dart';
import 'ui/theme.dart';

const _theme = TerminalTheme(
  cursor: Color(0xFFE8825A), selection: Color(0x66E8825A), foreground: Color(0xFFF2E9DC), background: Color(0xFF1D1A18),
  black: Color(0xFF1D1A18), red: Color(0xFFE0685C), green: Color(0xFF8DB26A), yellow: Color(0xFFDDB45A),
  blue: Color(0xFF7AA3D4), magenta: Color(0xFFC68BC0), cyan: Color(0xFF6DB8B0), white: Color(0xFFD9CFC2),
  brightBlack: Color(0xFF8A8078), brightRed: Color(0xFFF08A7E), brightGreen: Color(0xFFABD08A), brightYellow: Color(0xFFF2CF7E),
  brightBlue: Color(0xFF9CC0EA), brightMagenta: Color(0xFFDEABD9), brightCyan: Color(0xFF90D4CC), brightWhite: Color(0xFFFFFFFF),
  searchHitBackground: Color(0xFFDDB45A), searchHitBackgroundCurrent: Color(0xFFE8825A), searchHitForeground: Color(0xFF1D1A18),
);

class TerminalPanel extends DevicePanel {
  const TerminalPanel({super.key, required super.store, required super.device});
  @override
  State<TerminalPanel> createState() => _TerminalPanelState();
}

class _TerminalPanelState extends State<TerminalPanel> {
  late final _session = widget.store.terminals.of(widget.device.id);
  final _user = TextEditingController(), _password = TextEditingController(), _port = TextEditingController();
  final _passphrase = TextEditingController(), _focus = FocusNode();
  SshLogin _login = const SshLogin();
  Map<String, dynamic>? _server; // cosa dice l'agent: porta, utente, impronte
  String _key = '';
  bool _ready = false, _remember = false;
  String? _wrong;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [_user, _password, _port, _passphrase]) {
      c.dispose();
    }
    _focus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    SshLogin? saved;
    try {
      saved = await widget.store.terminals.login(widget.device.id);
    } catch (_) {} // illeggibile: si riscrive a mano
    if (!mounted) return;
    setState(() {
      _login = saved ?? const SshLogin();
      _user.text = _login.user;
      _password.text = _login.password;
      _passphrase.text = _login.passphrase;
      _port.text = '${_login.port ?? ''}';
      _key = _login.key;
      _remember = _login.remember;
    });
    await _ask();
  }

  Future<void> _ask() async {
    Map<String, dynamic>? r;
    String? wrong;
    try {
      r = await widget.store.request(widget.device, widget.device.at('terminal', 'ssh'));
    } catch (e) {
      wrong = '$e'; // ci si puo' collegare lo stesso
    }
    if (!mounted) return;
    setState(() {
      _server = r;
      _wrong = wrong;
      _ready = true;
      if (_user.text.isEmpty) _user.text = '${r?['user'] ?? ''}';
      if (_port.text.isEmpty) _port.text = '${r?['port'] ?? 22}';
    });
  }

  Future<void> _pickKey() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final f = await openFile();
      if (f == null) return;
      if (await f.length() > 64 << 10) throw const FormatException();
      final text = await f.readAsString();
      if (!text.contains('PRIVATE KEY')) throw const FormatException();
      if (mounted) setState(() => _key = text);
    } on FormatException {
      messenger.showSnackBar(const SnackBar(content: Text('Non è una chiave privata. Di solito si chiama id_ed25519, senza .pub')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Il file non si legge: $e')));
    }
  }

  /// Chi risponde e' il server di questo dispositivo? Prima si chiede all'agent, che e' gia' verificato.
  Future<bool> _trust(String fingerprint) async {
    final known = _login.hostKey;
    final told = [for (final k in _server?['keys'] is List ? _server!['keys'] as List : const []) '$k'];
    if (fingerprint == known || (widget.device.secure && told.contains(fingerprint))) {
      _login = _login.trusting(fingerprint);
      return true;
    }
    if (!mounted) return false;
    final p = context.pal, alarm = known != null || (widget.device.secure && told.isNotEmpty);
    final ok = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: Text(alarm ? 'Il server SSH non è quello previsto' : 'È il tuo dispositivo?'),
            content: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(alarm
                    ? 'L\'impronta non corrisponde. È normale solo se hai reinstallato il sistema o il server SSH, o se questa porta '
                        'porta a un\'altra macchina. Altrimenti annulla: qualcuno potrebbe leggere la tua password.'
                    : 'È la prima volta che questa app vede il server SSH. Confronta l\'impronta con quella che mostra il dispositivo:'),
                const SizedBox(height: 14),
                SelectableText(fingerprint, style: typed(16, color: p.ink)),
                const SizedBox(height: 14),
                const SelectableText('Sul dispositivo:  ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub'),
              ]),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Annulla')),
              TextButton(onPressed: () => Navigator.pop(c, true), child: Text(alarm ? 'Mi fido lo stesso' : 'È uguale')),
            ],
          ),
        ) ??
        false;
    if (ok) _login = _login.trusting(fingerprint);
    return ok;
  }

  Future<String?> _question(String prompt, bool visible) async =>
      mounted ? askText(context, prompt.isEmpty ? 'Il server chiede' : prompt, 'Invia', secret: !visible) : null;

  Future<void> _enter() async {
    final port = int.tryParse(_port.text.trim());
    if (_user.text.trim().isEmpty || port == null || port < 1 || port > 65535) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Scrivi il nome utente e una porta tra 1 e 65535')));
      return;
    }
    FocusScope.of(context).unfocus();
    final store = widget.store, id = widget.device.id;
    _login = SshLogin(
        user: _user.text.trim(), port: port == _server?['port'] ? null : port, password: _password.text, key: _key,
        passphrase: _passphrase.text, remember: _remember, hostKey: _login.hostKey);
    await _session.open(widget.device.host, port, _login, trust: _trust, ask: _question);
    if (_session.link != Link.open) return;
    try {
      await store.terminals.save(id, _login);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Accesso non salvato: $e')));
    }
    if (!mounted) return;
    if (!_remember) {
      _password.clear();
      _passphrase.clear();
    }
    _focus.requestFocus();
  }

  Future<void> _forget() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final next = SshLogin(user: _login.user, port: _login.port, hostKey: _login.hostKey);
      await widget.store.terminals.save(widget.device.id, next);
      if (!mounted) return;
      setState(() {
        _login = next;
        _remember = false;
        _key = '';
        _password.clear();
        _passphrase.clear();
      });
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Operazione non riuscita: $e')));
    }
  }

  Widget _form(BuildContext context) {
    final p = context.pal, busy = _session.link == Link.connecting, r = _server;
    Widget gap(Widget w) => Padding(padding: const EdgeInsets.only(top: 12), child: w);
    return Material(
      color: p.bg,
      child: ListView(padding: const EdgeInsets.all(20), children: [
        Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (!_ready || busy) const LinearProgressIndicator(),
              Semantics(header: true, child: Text('Entra in ${widget.device.name}', style: typed(24, color: p.ink))),
              const SizedBox(height: 6),
              const Text('Con l\'utente e la password di quel dispositivo. Vanno dritti al suo server SSH, l\'agent non li vede.'),
              if (r?['running'] == false) ...[
                const SizedBox(height: 14),
                SelectableText('Il server SSH sembra spento. ${r?['help'] ?? ''}', style: TextStyle(color: p.legible(p.warn))),
                Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: _ask, child: const Text('Controlla di nuovo'))),
              ],
              if (_wrong != null) gap(Text(_wrong!, style: TextStyle(color: p.legible(p.bad)))),
              if (_session.error != null) gap(Text(_session.error!, style: TextStyle(color: p.legible(p.bad)))),
              gap(TextField(controller: _user, autocorrect: false, decoration: const InputDecoration(labelText: 'Nome utente'))),
              if (_key.isEmpty)
                gap(TextField(
                    controller: _password,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    onSubmitted: busy ? null : (_) => _enter(),
                    decoration: const InputDecoration(labelText: 'Password')))
              else ...[
                gap(Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 12, children: [
                  Text('Entri con una chiave', style: typed(18, color: p.ink)),
                  TextButton(onPressed: () => setState(() => _key = ''), child: const Text('Usa la password')),
                ])),
                if (_key.contains('ENCRYPTED') || _key.contains('OPENSSH'))
                  gap(TextField(
                      controller: _passphrase,
                      obscureText: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      onSubmitted: busy ? null : (_) => _enter(),
                      decoration: const InputDecoration(labelText: 'Password della chiave, se ne ha una'))),
              ],
              gap(TextField(
                  controller: _port,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(labelText: 'Porta'))),
              const SizedBox(height: 8),
              ToggleRow(
                  title: 'Ricorda',
                  detail: 'Chi usa questa app entrerà senza password',
                  value: _remember,
                  onChanged: (v) => setState(() => _remember = v)),
              const SizedBox(height: 12),
              Wrap(spacing: 12, runSpacing: 10, children: [
                FilledButton(onPressed: busy || !_ready ? null : _enter, child: Text(busy ? 'Mi collego…' : 'Entra')),
                if (busy) OutlinedButton(onPressed: _session.close, child: const Text('Annulla')),
                if (!busy && _key.isEmpty) OutlinedButton(onPressed: _pickKey, child: const Text('Usa una chiave')),
                if (!busy && _login.remember) OutlinedButton(onPressed: _forget, child: const Text('Dimentica accesso')),
              ]),
            ]),
          ),
        ),
      ]),
    );
  }

  // Ctrl+V e Ctrl+A servono a chi sta dall'altra parte: qui si copia e si incolla con Maiusc.
  static final _shortcuts = <ShortcutActivator, Intent>{
    const SingleActivator(LogicalKeyboardKey.keyC, control: true, shift: true): CopySelectionTextIntent.copy,
    const SingleActivator(LogicalKeyboardKey.keyV, control: true, shift: true): const PasteTextIntent(SelectionChangedCause.keyboard),
  };

  Future<void> _copy() async {
    final selection = _session.controller.selection, messenger = ScaffoldMessenger.of(context);
    if (selection == null) {
      messenger.showSnackBar(const SnackBar(content: Text('Prima seleziona il testo: trascina, o tieni premuto su una parola')));
      return;
    }
    await Clipboard.setData(ClipboardData(text: _session.terminal.buffer.getText(selection)));
    _session.controller.clearSelection();
  }

  Future<void> _paste() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (text != null && _session.link == Link.open) _session.terminal.paste(text);
  }

  Widget _shell(BuildContext context) {
    final t = _session.terminal, on = _session.link == Link.open, touch = Platform.isAndroid || compact(context);
    final back = _theme.background, ink = _theme.foreground;
    Widget key(String label, VoidCallback tap, {int? arrow, bool lit = false}) => Semantics(
          label: arrow == null ? null : label,
          selected: lit,
          child: TextButton(
              style: TextButton.styleFrom(
                  foregroundColor: lit ? back : ink,
                  backgroundColor: lit ? _theme.cursor : null,
                  minimumSize: const Size(44, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 10)),
              onPressed: tap,
              child: arrow == null
                  ? Text(label, style: typed(16, color: lit ? back : ink))
                  : RotatedBox(quarterTurns: arrow, child: Px('up', size: 20, color: ink))),
        );
    VoidCallback press(TerminalKey k) => () {
          t.keyInput(k, ctrl: _session.ctrl);
          if (_session.ctrl) _session.toggleCtrl();
        };
    return ColoredBox(
      color: back,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (!on)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
            child: Wrap(spacing: 14, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text('Collegamento chiuso.', style: typed(17, color: ink)),
              key('Entra di nuovo', () => _password.text.isEmpty && _key.isEmpty ? _session.close() : _enter()),
            ]),
          ),
        Expanded(
          child: TerminalView(t,
              key: ValueKey(t),
              controller: _session.controller,
              focusNode: _focus,
              autofocus: true,
              readOnly: !on,
              theme: _theme,
              padding: const EdgeInsets.all(8),
              textStyle: TerminalStyle(fontFamily: 'Courier Prime', fontSize: touch ? 13 : 15),
              shortcuts: _shortcuts,
              deleteDetection: Platform.isAndroid,
              keyboardType: TextInputType.visiblePassword, // niente suggerimenti ne' maiuscole automatiche
              onSecondaryTapUp: (_, _) => _session.controller.selection == null ? _paste() : _copy()),
        ),
        SizedBox(
          height: 48,
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 6), children: [
            if (touch && on) ...[
              key('Esc', press(TerminalKey.escape)),
              key('Tab', press(TerminalKey.tab)),
              key('Ctrl', _session.toggleCtrl, lit: _session.ctrl),
              key('Freccia su', press(TerminalKey.arrowUp), arrow: 0),
              key('Freccia giù', press(TerminalKey.arrowDown), arrow: 2),
              key('Freccia sinistra', press(TerminalKey.arrowLeft), arrow: 3),
              key('Freccia destra', press(TerminalKey.arrowRight), arrow: 1),
            ],
            key('Copia', _copy),
            if (on) key('Incolla', _paste),
            key('Chiudi', _session.close),
          ]),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: _session,
      builder: (context, _) => switch (_session.link) {
            Link.idle || Link.connecting => _form(context),
            _ => _shell(context),
          });
}
