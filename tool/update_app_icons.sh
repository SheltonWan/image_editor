#!/usr/bin/env bash
set -euo pipefail

# One-click app icon generator for Flutter.
# Targets: iOS, Android, macOS, Windows, Web
# Source: logo.png (project root)

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

LOGO_PATH="$ROOT_DIR/logo.png"
REFRESH_MACOS_DOCK=false

usage() {
  cat <<EOF
Usage:
  $(basename "$0") [--logo /path/to/logo.png] [--refresh-macos-dock]

Options:
  --logo PATH             Use PATH as source logo (will be copied to $ROOT_DIR/logo.png)
  --refresh-macos-dock    Restart Dock after generation (helps macOS icon cache refresh)
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --logo)
      shift
      if [[ ${1:-} == "" ]]; then
        echo "[error] --logo requires a path" >&2
        usage >&2
        exit 2
      fi
      LOGO_PATH="$1"
      shift
      ;;
    --refresh-macos-dock)
      REFRESH_MACOS_DOCK=true
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      # Backward-compatible: allow first positional arg as logo path
      LOGO_PATH="$1"
      shift
      ;;
  esac
done

if [[ ! -f "$LOGO_PATH" ]]; then
  echo "[error] logo not found: $LOGO_PATH" >&2
  usage >&2
  exit 1
fi

cd "$ROOT_DIR"

# Ensure config points to the expected logo filename.
# We keep pubspec config using 'logo.png' (root), so copy if a custom path is provided.
if [[ "$LOGO_PATH" != "$ROOT_DIR/logo.png" ]]; then
  echo "[info] Copying $LOGO_PATH -> $ROOT_DIR/logo.png"
  cp -f "$LOGO_PATH" "$ROOT_DIR/logo.png"
fi

echo "[info] Running flutter pub get"
flutter pub get

echo "[info] Generating icons (ios/android/macos/windows/web) from logo.png"
# Prefer dart run for deterministic execution.
dart run flutter_launcher_icons

if [[ "$REFRESH_MACOS_DOCK" == "true" ]] && [[ "$(uname -s)" == "Darwin" ]]; then
  echo "[info] Restarting Dock to refresh icon cache"
  killall Dock >/dev/null 2>&1 || true
fi

echo "[done] Icons updated. You may want to rebuild each platform target."
