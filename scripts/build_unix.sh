#!/usr/bin/env bash
# Builds the Python engine and the Flutter app for macOS or Linux and puts the engine beside the app.
set -euo pipefail
cd "$(dirname "$0")/.."

( cd backend
  python3 -m pip install --upgrade pyinstaller
  python3 -m PyInstaller --noconfirm --onefile --name sfo_backend \
    --paths . --add-data "sfo/categories.json:sfo" server.py )

cd app
flutter pub get
case "$(uname -s)" in
  Darwin)
    flutter build macos --release
    OUT="$(ls -d build/macos/Build/Products/Release/*.app | head -1)/Contents/MacOS" ;;
  Linux)
    flutter build linux --release
    OUT="build/linux/x64/release/bundle" ;;
  *) echo "Unsupported OS"; exit 1 ;;
esac
mkdir -p "$OUT/backend"
cp ../backend/dist/sfo_backend "$OUT/backend/sfo_backend"
echo "Done: $OUT"
