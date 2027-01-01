#!/usr/bin/env bash
# Builds the APK, the AppImage (in Docker) and the package for servers on this Linux PC, and the installer on a
# Windows PC (over SSH). Alone: python3 agent/package.py, bash app/linux/appimage/build.sh
# From the root of the repository:
#   WIN=user@address bash build.sh              build only
#   WIN=user@address bash build.sh --publish    build and release on GitHub
# It builds in folders with a neutral name: compiled programs contain the path they were born in, and the
# home would have the name of the user in it.
set -euo pipefail

: "${WIN:?Set WIN=user@address of the Windows PC}"
ROOT=$(git rev-parse --show-toplevel)
KEY=${HOMELHUB_KEYSTORE:-$HOME/homelhub.jks}
WORK=/var/tmp/homelhub-build
# What would stop the build halfway is checked right away
if [ "${1:-}" = "--publish" ] && [ -n "$(git -C "$ROOT" status --porcelain --untracked-files=no)" ]; then
  echo "Commit the changes first"; exit 1
fi
docker info >/dev/null 2>&1 || { echo "Docker is not running: sudo systemctl start docker"; exit 1; }
[ -f "$KEY" ] || { echo "Signing key not found: $KEY"; exit 1; }
if [ -z "${HOMELHUB_KEYSTORE_PASSWORD:-}" ]; then
  read -rsp "Password of the key: " HOMELHUB_KEYSTORE_PASSWORD; echo
fi
export HOMELHUB_KEYSTORE="$KEY" HOMELHUB_KEYSTORE_PASSWORD

N=$(git -C "$ROOT" rev-list --count HEAD)
ARGS="--release --build-name=1.0.$N --build-number=$N --dart-define=HOMELHUB_BUILD=$N"
OUT="$ROOT/app/build/dist"

echo "== Copying the code =="
mkdir -p -m 700 "$WORK"
[ -O "$WORK" ] && [ ! -L "$WORK" ] || { echo "$WORK is not yours"; exit 1; }
mkdir -p "$WORK/app" "$OUT"
# Only the results of the earlier builds stay, which save time
find "$WORK" -mindepth 1 -maxdepth 1 ! -name app -exec rm -rf {} +
find "$WORK/app" -mindepth 1 -maxdepth 1 ! -name build ! -name .dart_tool -exec rm -rf {} +
tar -C "$ROOT" --exclude=app/build --exclude=app/.dart_tool --exclude=ephemeral --exclude=.gradle \
    --exclude=local.properties --exclude=.flutter-plugins-dependencies --exclude=.venv --exclude=__pycache__ \
    -cf - app agent LICENSE | tar -xf - -C "$WORK"

echo "== Checks and APK =="
cd "$WORK/app"
flutter analyze
flutter test
flutter build apk $ARGS
python3 windows/installer/runtime.py build/python-win
cp build/app/outputs/flutter-apk/app-release.apk "$OUT/HomeLhub.apk"
python3 "$WORK/agent/package.py" "$OUT/homelhub-agent.pyz" "1.0.$N"

echo "== AppImage =="
# What is inside the container cannot know the path of the home
bash "$WORK/app/linux/appimage/build.sh" "$OUT/HomeLhub-x86_64.AppImage" "1.0.$N"
for f in HomeLhub.apk homelhub-agent.pyz; do
  if [ "$(unzip -p "$OUT/$f" | grep -acF "$HOME/")" != 0 ]; then
    echo "$f contains the path of your home: do not publish it"; exit 1
  fi
done

echo "== Copying the code to the Windows PC =="
BASE='C:\Users\Public\homelhub-build'
ssh "$WIN" "if not exist $BASE mkdir $BASE & if exist $BASE\app\lib rmdir /s /q $BASE\app\lib & if exist $BASE\agent rmdir /s /q $BASE\agent"
tar -C "$WORK" --exclude=app/build --exclude=app/.dart_tool --exclude=ephemeral \
    --exclude=app/.flutter-plugins-dependencies --exclude=app/android \
    --exclude=app/linux --exclude=__pycache__ -czf - app agent/homelhub_agent | ssh "$WIN" "tar -xzf - -C $BASE"
# The Python of the agent rarely changes: it is sent only if the Windows PC has another version
PYW="$BASE\\app\\build\\python-win"
HAVE=$(ssh "$WIN" "if exist $PYW\homelhub-runtime.txt type $PYW\homelhub-runtime.txt" | tr -d '\r\n ')
if [ "$HAVE" != "$(cat build/python-win/homelhub-runtime.txt)" ]; then
  ssh "$WIN" "if exist $PYW rmdir /s /q $PYW"
  tar -C "$WORK" --exclude=__pycache__ -czf - app/build/python-win | ssh "$WIN" "tar -xzf - -C $BASE"
fi

echo "== Windows build =="
REL='build\windows\x64\runner\Release'
ssh "$WIN" "set \"PUB_CACHE=$BASE\pub-cache\"&& cd /d $BASE\app && flutter build windows $ARGS \
&& copy /Y %SystemRoot%\System32\msvcp140.dll $REL \
&& copy /Y %SystemRoot%\System32\vcruntime140.dll $REL \
&& copy /Y %SystemRoot%\System32\vcruntime140_1.dll $REL \
&& \"%LOCALAPPDATA%\Programs\Inno Setup 6\ISCC.exe\" /DAppVersion=1.0.$N windows\installer\homelhub.iss"
# Only a warning: here the programs are checked before the installer compresses them
ssh "$WIN" "findstr /s /m /i /r /c:\"Users.%USERNAME%\" $BASE\app\\$REL\*.exe $BASE\app\\$REL\*.dll $BASE\app\\$REL\*.so && echo WARNING: these files contain the path of your home" || true
scp "$WIN:C:/Users/Public/homelhub-build/app/build/installer/HomeLhub-Setup.exe" "$OUT/"

if [ "${1:-}" = "--publish" ]; then
  cd "$ROOT"
  gh release create "v1.0.$N" "$OUT/HomeLhub.apk" "$OUT/HomeLhub-Setup.exe" "$OUT/HomeLhub-x86_64.AppImage" "$OUT/homelhub-agent.pyz" \
    --target "$(git rev-parse HEAD)" --title "HomeLhub 1.0.$N" --notes "Android: HomeLhub.apk. Windows: HomeLhub-Setup.exe. Linux: HomeLhub-x86_64.AppImage. Linux servers: homelhub-agent.pyz. Arch Linux: see app/linux/arch/PKGBUILD."
fi
echo "Done: $OUT"
