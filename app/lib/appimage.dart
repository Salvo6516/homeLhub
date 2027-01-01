// What changes when the app comes from an AppImage, the single file for every Linux: nobody installs it, so the entry in
// the applications menu has to be added from here.
import 'dart:io';

class AppImage {
  const AppImage(this.file, this.mounted, this.data);

  /// null if the app was installed in another way.
  static final AppImage? here = find(Platform.environment, Platform.resolvedExecutable);

  final String file; // the one that was downloaded
  final String mounted; // its content, which exists only while the app is open
  final String data; // ~/.local/share

  /// A program launched from another AppImage inherits its variables: the content must be the one running.
  static AppImage? find(Map<String, String> env, String program) {
    final file = env['APPIMAGE'] ?? '', mounted = env['APPDIR'] ?? '', home = env['HOME'] ?? '';
    if (file.isEmpty || mounted.isEmpty || home.isEmpty || File(program).parent.path != mounted) return null;
    final data = env['XDG_DATA_HOME'] ?? '';
    return AppImage(file, mounted, data.isEmpty ? '$home/.local/share' : data);
  }

  static const _id = 'it.homelhub.app', _mark = 'X-HomeLhub-AppImage=true';
  File get _entry => File('$data/applications/$_id.desktop');
  File get _icon => File('$data/icons/hicolor/scalable/apps/$_id.svg');

  bool get inMenu {
    try {
      return _entry.readAsStringSync().contains(_mark);
    } on FileSystemException {
      return false;
    }
  }

  /// The menu entry. It disappears by itself if the file is deleted (TryExec). With env because GNOME does not start a
  /// program with a % in its path.
  String entry(String original) {
    String value(String s) => s.replaceAll(r'\', r'\\'); // as every text of these files
    final quoted = file.replaceAllMapped(RegExp(r'[\\"`$]'), (m) => '\\${m[0]}').replaceAll('%', '%%');
    return original.replaceFirstMapped(RegExp(r'^Exec=.*$', multiLine: true),
        (_) => 'TryExec=${value(file)}\nExec=env "${value(quoted)}"\n$_mark');
  }

  void add() {
    final text = entry(File('$mounted/$_id.desktop').readAsStringSync());
    _icon.parent.createSync(recursive: true);
    File('$mounted/$_id.svg').copySync(_icon.path);
    _entry.parent.createSync(recursive: true);
    _entry.writeAsStringSync(text);
  }

  void remove() {
    for (final f in [_entry, _icon]) {
      if (f.existsSync()) f.deleteSync();
    }
  }

  /// The file was moved, or replaced by a newer one with another name.
  void follow() {
    if (inMenu) add();
  }
}
