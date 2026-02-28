#!/usr/bin/env bash
set -euo pipefail

# One-click app display name updater for Flutter.
# Targets: iOS, Android, macOS, Windows, Web
# Note: does NOT change Dart package name in pubspec.yaml (must be ASCII + impacts imports).

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="三国卧龙传"
COMPANY=""

usage() {
  cat <<EOF
Usage:
  $(basename "$0") --name "三国卧龙传"

Options:
  --name NAME   New app display name (system-visible name across platforms)
  --company ID  Windows only: CompanyName/LegalCopyright org (e.g. com.yourcompany)
  -h, --help    Show help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --name)
      shift
      if [[ ${1:-} == "" ]]; then
        echo "[error] --name requires a value" >&2
        usage >&2
        exit 2
      fi
      APP_NAME="$1"
      shift
      ;;
    --company)
      shift
      if [[ ${1:-} == "" ]]; then
        echo "[error] --company requires a value" >&2
        usage >&2
        exit 2
      fi
      COMPANY="$1"
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "[error] unknown arg: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

cd "$ROOT_DIR"

echo "[info] Updating app display name -> $APP_NAME"
if [[ "$COMPANY" == "" ]]; then
  python3 "$ROOT_DIR/tool/update_app_name.py" --root "$ROOT_DIR" --name "$APP_NAME"
else
  python3 "$ROOT_DIR/tool/update_app_name.py" --root "$ROOT_DIR" --name "$APP_NAME" --company "$COMPANY"
fi

echo "[done] You may need to rebuild each platform target to see changes."
