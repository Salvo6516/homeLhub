#!/usr/bin/env bash
# Compila l'APK sul PC Linux e l'installer Windows sul PC Windows (via SSH).
# Dalla radice del repository:
#   WIN=utente@100.64.0.12 bash build.sh              solo build
#   WIN=utente@100.64.0.12 bash build.sh --publish    build e release su GitHub
set -euo pipefail

: "${WIN:?Imposta WIN=utente@IP del PC Windows}"
ROOT=$(git rev-parse --show-toplevel)
KEY=${HOMELHUB_KEYSTORE:-$HOME/.homelhub/homelhub.jks}
[ -f "$KEY" ] || { echo "Chiave di firma non trovata: $KEY"; exit 1; }
if [ -z "${HOMELHUB_KEYSTORE_PASSWORD:-}" ]; then
  read -rsp "Password della chiave: " HOMELHUB_KEYSTORE_PASSWORD; echo
fi
export HOMELHUB_KEYSTORE="$KEY" HOMELHUB_KEYSTORE_PASSWORD

N=$(git -C "$ROOT" rev-list --count HEAD)
ARGS="--release --build-name=1.0.$N --build-number=$N --dart-define=HOMELHUB_BUILD=$N"
OUT="$ROOT/app/build/dist"

echo "== Controlli e APK =="
cd "$ROOT/app"
flutter analyze
flutter test
flutter build apk $ARGS
mkdir -p "$OUT"
cp build/app/outputs/flutter-apk/app-release.apk "$OUT/HomeLhub.apk"

echo "== Copia del codice sul PC Windows =="
ssh "$WIN" "if not exist homelhub-build mkdir homelhub-build & if exist homelhub-build\app\lib rmdir /s /q homelhub-build\app\lib"
tar -C "$ROOT" --exclude=app/build --exclude=app/.dart_tool --exclude=ephemeral \
    --exclude=app/.flutter-plugins-dependencies --exclude=app/android \
    --exclude=app/linux -czf - app | ssh "$WIN" "tar -xzf - -C homelhub-build"

echo "== Build Windows =="
REL='build\windows\x64\runner\Release'
ssh "$WIN" "cd homelhub-build\app && flutter build windows $ARGS \
&& copy /Y %SystemRoot%\System32\msvcp140.dll $REL \
&& copy /Y %SystemRoot%\System32\vcruntime140.dll $REL \
&& copy /Y %SystemRoot%\System32\vcruntime140_1.dll $REL \
&& \"%ProgramFiles(x86)%\Inno Setup 6\ISCC.exe\" /DAppVersion=1.0.$N windows\installer\homelhub.iss"
scp "$WIN:homelhub-build/app/build/installer/HomeLhub-Setup.exe" "$OUT/"

if [ "${1:-}" = "--publish" ]; then
  cd "$ROOT"
  [ -z "$(git status --porcelain --untracked-files=no)" ] || { echo "Fai prima commit delle modifiche"; exit 1; }
  gh release create "v1.0.$N" "$OUT/HomeLhub.apk" "$OUT/HomeLhub-Setup.exe" \
    --target "$(git rev-parse HEAD)" --title "HomeLhub 1.0.$N" --notes "Build locale"
fi
echo "Fatto: $OUT"
