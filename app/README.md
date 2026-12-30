# App HomeLhub

App Flutter per Android, Windows e Linux. Presentazione e installazione: [README principale](../README.md).

```
flutter run -d linux              # prova in sviluppo
flutter analyze && flutter test   # controlli, gli stessi di GitHub
python3 icon/make_icon.py         # rigenera l'icona per ogni sistema
```

Aspetto: `lib/palette.dart` (palette pronte e calcolo dei colori), `lib/settings.dart` (preferenze), `lib/ui/` (tema, componenti e icone). I caratteri in `fonts/` hanno licenza OFL, inclusa nella cartella.

Codice nativo: `android/app/src/main/kotlin` (notifiche, media, file), `linux/runner` e `windows/runner` (trascinamento verso altri programmi).
