#!/usr/bin/env bash
# Builds HomeLhub-x86_64.AppImage, the app for every Linux, in a Docker container.
#   bash app/linux/appimage/build.sh [FILE] [VERSION]
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
OUT=$(realpath -m "${1:-$ROOT/app/build/dist/HomeLhub-x86_64.AppImage}")
VERSION=${2:-1.0.$(git -C "$ROOT" rev-list --count HEAD)}
# The same Flutter that builds the rest
FLUTTER=$(flutter --version | sed -n '1s/^Flutter \([0-9.]*\).*/\1/p')
docker info >/dev/null 2>&1 || { echo "Docker is not running: sudo systemctl start docker"; exit 1; }

mkdir -p "$(dirname "$OUT")"
docker build -t "homelhub-appimage:$FLUTTER" --build-arg "FLUTTER=$FLUTTER" "$HERE"
docker run --rm --user "$(id -u):$(id -g)" -e VERSION="$VERSION" \
  -v "$ROOT:/src:ro" -v "$(dirname "$OUT"):/out" "homelhub-appimage:$FLUTTER" \
  bash /src/app/linux/appimage/inside.sh "/out/$(basename "$OUT")"
