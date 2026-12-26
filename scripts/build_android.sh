#!/usr/bin/env bash
# Batch 4 — Android release build (macOS/Linux/WSL).
# Produces ./WindshieldHUD-release.apk and ./WindshieldHUD-release.aab in the
# project root (never nested build folders).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

echo '==> flutter pub get'
flutter pub get

echo '==> flutter build apk --release'
flutter build apk --release

echo '==> flutter build appbundle --release'
flutter build appbundle --release

APK="build/app/outputs/flutter-apk/app-release.apk"
AAB="build/app/outputs/bundle/release/app-release.aab"
[ -f "$APK" ] || { echo "missing $APK"; exit 1; }
[ -f "$AAB" ] || { echo "missing $AAB"; exit 1; }

cp -f "$APK" WindshieldHUD-release.apk
cp -f "$AAB" WindshieldHUD-release.aab

echo '==> root installers:'
ls -lh WindshieldHUD-release.apk WindshieldHUD-release.aab
