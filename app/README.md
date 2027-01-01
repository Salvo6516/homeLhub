# HomeLhub app

Flutter app for Android, Windows and Linux. Presentation and installation: [main README](../README.md).

```
flutter run -d linux              # try it while developing
flutter analyze && flutter test   # checks, the same as on GitHub
python3 icon/make_icon.py         # makes the icon again for every system
```

Look: `lib/palette.dart` (ready-made palettes and color math), `lib/settings.dart` (preferences), `lib/ui/` (theme, components and icons). The fonts in `fonts/` have the OFL license, included in the folder.

Texts: the code contains the English ones, inside `tr('...')`. The Italian ones are in `lib/l10n_it.dart`, and `test/l10n_test.dart` says which are missing.

Native code: `android/app/src/main/kotlin` (notifications, media, files), `linux/runner` and `windows/runner` (dragging to other programs).
