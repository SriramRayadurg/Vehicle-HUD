#!/usr/bin/env bash
# Batch 4 — iOS release build (macOS + Xcode required).
# Produces ./WindshieldHUD-release.ipa in the PROJECT ROOT via
# xcodebuild archive + export (export destination = repository root).
#
# Requirements:
#  * macOS with Xcode 15+ and a valid Apple Developer signing identity
#  * ios/ shell generated once:  flutter create . --platforms=ios
#  * platform/ios reference files copied in (see platform/ios/README.md)
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

echo '==> flutter pub get'
flutter pub get

echo '==> flutter build ios --release --no-codesign'
flutter build ios --release --no-codesign

ARCHIVE="$ROOT/build/ios/archive/Runner.xcarchive"
EXPORT_DIR="$ROOT/build/ios/export"

echo '==> xcodebuild archive'
xcodebuild -workspace ios/Runner.xcworkspace \
  -scheme Runner \
  -configuration Release \
  -archivePath "$ARCHIVE" \
  archive

echo '==> xcodebuild -exportArchive (destination: project root)'
rm -rf "$EXPORT_DIR"
xcodebuild -exportArchive \
  -archivePath "$ARCHIVE" \
  -exportOptionsPlist "$ROOT/scripts/ExportOptions.plist" \
  -exportPath "$EXPORT_DIR"

# Move the IPA to the project root (spec: installer lives in ./, not nested).
IPA="$(find "$EXPORT_DIR" -name '*.ipa' | head -n 1)"
[ -n "$IPA" ] || { echo 'no IPA produced'; exit 1; }
cp -f "$IPA" "$ROOT/WindshieldHUD-release.ipa"

echo '==> root installer:'
ls -lh "$ROOT/WindshieldHUD-release.ipa"
