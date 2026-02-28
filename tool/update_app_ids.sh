#!/usr/bin/env bash
set -euo pipefail

# One-click app identifier updater for Flutter.
# Targets:
# - Android: namespace + applicationId + Kotlin package directory
# - iOS/macOS: PRODUCT_BUNDLE_IDENTIFIER in Runner.xcodeproj
#
# WARNING: Changing IDs affects signing, deep links, push, Firebase, upgrades.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ID=""
DRY_RUN=false

usage() {
  cat <<EOF
Usage:
  $(basename "$0") --id com.example.sanguo [--dry-run]

Options:
  --id ID        Reverse-domain identifier used across platforms.
  --dry-run      Print what would change without writing.
  -h, --help     Show help.

Examples:
  $(basename "$0") --id com.yourcompany.sanguowolong
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --id)
      shift
      if [[ ${1:-} == "" ]]; then
        echo "[error] --id requires a value" >&2
        usage >&2
        exit 2
      fi
      ID="$1"
      shift
      ;;
    --dry-run)
      DRY_RUN=true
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

if [[ "$ID" == "" ]]; then
  echo "[error] --id is required" >&2
  usage >&2
  exit 2
fi

cd "$ROOT_DIR"

echo "[info] Updating app identifiers -> $ID"
if [[ "$DRY_RUN" == "true" ]]; then
  python3 "$ROOT_DIR/tool/update_app_ids.py" --root "$ROOT_DIR" --id "$ID" --dry-run
else
  python3 "$ROOT_DIR/tool/update_app_ids.py" --root "$ROOT_DIR" --id "$ID"
fi

echo "[done] Rebuild each platform target to apply changes."
