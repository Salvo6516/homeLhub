#!/usr/bin/env bash
# Run by build.sh in the container: builds the app and closes it in a single file.
set -euo pipefail

OUT=$1 APP=/tmp/build/app DIR=/tmp/AppDir
mkdir -p "$HOME" /tmp/build
tar -C /src --exclude=app/build --exclude=app/.dart_tool --exclude=ephemeral --exclude=.venv --exclude=__pycache__ \
    --exclude=app/android --exclude=app/.flutter-plugins-dependencies --exclude=agent_config.json --exclude='*.pem' \
    -cf - app agent LICENSE | tar -xf - -C /tmp/build

cd "$APP"
flutter build linux --release --build-name="$VERSION" --build-number="${VERSION##*.}" \
  --dart-define=HOMELHUB_BUILD="${VERSION##*.}"

cp -r build/linux/x64/release/bundle "$DIR"
python3 /tmp/build/agent/package.py --lib "$DIR/agent/lib"
# Only the libraries that may be missing on a desktop. GTK, glibc and graphics stay those of the system.
mkdir -p "$DIR/licenses"
for name in libfuse3.so.3 libsecret-1.so.0 libgcrypt.so.20 libgpg-error.so.0; do
  file=$(ldconfig -p | sed -n "s|.*$name (libc6,x86-64) => ||p")
  cp -L "$file" "$DIR/lib/$name"
  package=$(dpkg -S "*/$(basename "$(realpath "$file")")" | cut -d: -f1)
  cp "/usr/share/doc/$package/copyright" "$DIR/licenses/$package.txt"
done
# Every library looks for the others next to itself. The plugins would look in the folder they were built in.
for file in "$DIR"/lib/*_plugin.so "$DIR"/lib/*.so.*; do
  patchelf --set-rpath '$ORIGIN' "$file"
done
cp /tmp/build/LICENSE "$DIR/"
cp linux/arch/it.homelhub.app.desktop "$DIR/"
cp icon/homelhub.svg "$DIR/it.homelhub.app.svg"
ln -s it.homelhub.app.svg "$DIR/.DirIcon"
ln -s homelhub "$DIR/AppRun"
chmod -R u=rwX,go=rX "$DIR"

mksquashfs "$DIR" /tmp/app.squashfs -root-owned -noappend -quiet -no-progress -comp zstd -Xcompression-level 19 -b 1M
cat /opt/runtime /tmp/app.squashfs > "$OUT.tmp"
chmod 755 "$OUT.tmp"
mv "$OUT.tmp" "$OUT"
echo "AppImage $VERSION: $(du -h "$OUT" | cut -f1)"
