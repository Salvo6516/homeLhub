# App HomeLhub

App Flutter per Android, Windows e Linux. Presentazione e installazione: [README principale](../README.md).

```
flutter run -d linux              # prova in sviluppo
flutter analyze && flutter test   # controlli, gli stessi di GitHub
python3 icon/make_icon.py         # rigenera l'icona per ogni sistema
```

Codice nativo: `android/app/src/main/kotlin` (notifiche, media, file), `linux/runner` e `windows/runner` (trascinamento verso altri programmi).
