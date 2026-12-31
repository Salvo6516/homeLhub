#!/usr/bin/env bash
# Compila l'APK e il pacchetto per i server sul PC Linux, e l'installer Windows sul PC Windows (via SSH).
# Il solo pacchetto per i server: python3 agent/package.py
# Dalla radice del repository:
#   WIN=utente@100.64.0.12 bash build.sh              solo build
#   WIN=utente@100.64.0.12 bash build.sh --publish    build e release su GitHub
set -euo pipefail

: "${WIN:?Imposta WIN=utente@IP del PC Windows}"
ROOT=$(git rev-parse --show-toplevel)
KEY=${HOMELHUB_KEYSTORE:-$HOME/homelhub.jks}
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
python3 windows/installer/runtime.py build/python-win
mkdir -p "$OUT"
cp build/app/outputs/flutter-apk/app-release.apk "$OUT/HomeLhub.apk"
python3 "$ROOT/agent/package.py" "$OUT/homelhub-agent.pyz" "1.0.$N"

echo "== Copia del codice sul PC Windows =="
ssh "$WIN" "if not exist homelhub-build mkdir homelhub-build & if exist homelhub-build\app\lib rmdir /s /q homelhub-build\app\lib & if exist homelhub-build\agent rmdir /s /q homelhub-build\agent"
tar -C "$ROOT" --exclude=app/build --exclude=app/.dart_tool --exclude=ephemeral \
    --exclude=app/.flutter-plugins-dependencies --exclude=app/android \
    --exclude=app/linux --exclude=__pycache__ -czf - app agent/homelhub_agent | ssh "$WIN" "tar -xzf - -C homelhub-build"
# Il Python dell'agent cambia di rado: si manda solo se il PC Windows ha un'altra versione
PYW='homelhub-build\app\build\python-win'
HAVE=$(ssh "$WIN" "if exist $PYW\homelhub-runtime.txt type $PYW\homelhub-runtime.txt" | tr -d '\r\n ')
if [ "$HAVE" != "$(cat build/python-win/homelhub-runtime.txt)" ]; then
  ssh "$WIN" "if exist $PYW rmdir /s /q $PYW"
  tar -C "$ROOT" --exclude=__pycache__ -czf - app/build/python-win | ssh "$WIN" "tar -xzf - -C homelhub-build"
fi

echo "== Build Windows =="
REL='build\windows\x64\runner\Release'
ssh "$WIN" "cd homelhub-build\app && flutter build windows $ARGS \
&& copy /Y %SystemRoot%\System32\msvcp140.dll $REL \
&& copy /Y %SystemRoot%\System32\vcruntime140.dll $REL \
&& copy /Y %SystemRoot%\System32\vcruntime140_1.dll $REL \
&& \"%LOCALAPPDATA%\Programs\Inno Setup 6\ISCC.exe\" /DAppVersion=1.0.$N windows\installer\homelhub.iss"
scp "$WIN:homelhub-build/app/build/installer/HomeLhub-Setup.exe" "$OUT/"

if [ "${1:-}" = "--publish" ]; then
  cd "$ROOT"
  [ -z "$(git status --porcelain --untracked-files=no)" ] || { echo "Fai prima commit delle modifiche"; exit 1; }
  gh release create "v1.0.$N" "$OUT/HomeLhub.apk" "$OUT/HomeLhub-Setup.exe" "$OUT/homelhub-agent.pyz" \
    --target "$(git rev-parse HEAD)" --title "HomeLhub 1.0.$N" --notes "Build locale"
fi
echo "Fatto: $OUT"
