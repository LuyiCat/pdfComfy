#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEVICE="${IPAD_SIMULATOR:-iPad Pro 11-inch (M5)}"
DERIVED_DATA="${DERIVED_DATA:-/tmp/pdfcraft-dd}"

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "xcodegen is required: brew install xcodegen" >&2
  exit 1
fi

xcodegen generate --spec "$ROOT/project.yml" --project "$ROOT"
xcodebuild test \
  -project "$ROOT/PDFCraft.xcodeproj" \
  -scheme PDFCraft \
  -destination "platform=iOS Simulator,name=$DEVICE" \
  -derivedDataPath "$DERIVED_DATA" \
  CODE_SIGNING_ALLOWED=NO
