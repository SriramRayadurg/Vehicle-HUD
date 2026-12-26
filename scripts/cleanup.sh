#!/usr/bin/env bash
# =============================================================================
# Batch 6 — Windshield HUD workspace cleanup.
#
# DELETES (build intermediates & junk only):
#   build/  .dart_tool/  .idea/  *.iml  .flutter-plugins*  .packages
#   docs/frames/  palette.png  android/.gradle/  ios/Pods/  *.tmp  *.bak
#   .DS_Store  Thumbs.db
#
# PRESERVES (never touched):
#   lib/  test/  docs/ (all committed docs incl. images & storyboard;
#   docs/showcase.mp4|gif are deliverables)  scripts/  platform/  .github/
#   pubspec.yaml  pubspec.lock  analysis_options.yaml  .gitignore  README.md
#   WindshieldHUD-release.apk / .aab / .ipa (root installers)
#
# Usage:
#   bash scripts/cleanup.sh --dry-run   # list only, delete nothing
#   bash scripts/cleanup.sh             # actually delete
# =============================================================================
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

DRY_RUN=0
if [ "${1:-}" = "--dry-run" ]; then DRY_RUN=1; fi

removed=0

remove() {
  # $@ = paths (globs allowed)
  local shopt_saved=0
  shopt -s nullglob
  for pattern in "$@"; do
    for path in $pattern; do
      [ -e "$path" ] || continue
      if [ "$DRY_RUN" -eq 1 ]; then
        echo "WOULD REMOVE: $path"
      else
        rm -rf "$path"
        echo "removed: $path"
      fi
      removed=$((removed + 1))
    done
  done
  shopt -u nullglob
}

echo "==> cleanup $( [ "$DRY_RUN" -eq 1 ] && echo '(DRY RUN)' || echo '(live)' )"

# Build intermediates
remove build .dart_tool .idea '*.iml' .flutter-plugins .flutter-plugins-dependencies .packages
remove android/.gradle ios/Pods

# Showcase/temporary artifacts (docs/showcase.* and docs/images are KEPT)
remove docs/frames palette.png

# OS/editor junk anywhere in the tree
remove '**/.DS_Store' '**/Thumbs.db' '**/*.tmp' '**/*.bak'

echo "==> done: $removed item(s) $( [ "$DRY_RUN" -eq 1 ] && echo 'would be removed' || echo 'removed' )"
