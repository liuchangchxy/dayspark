#!/usr/bin/env bash
# Reproducible DaySpark Web build with self-hosted CanvasKit and Workbox SW.
# Pass additional flags (for example --base-href=/dayspark/) after script name.
set -euo pipefail
cd "$(dirname "$0")/.."

FLUTTER="${FLUTTER:-flutter}"
OUT_DIR="build/web"

if [ ! -d "tool/web_sw/node_modules/workbox-build" ]; then
  echo "Installing Workbox SW generator dependencies..."
  (cd tool/web_sw && npm ci)
fi

"$FLUTTER" build web --release --no-web-resources-cdn "$@"
node tool/build_web_sw.mjs --dir "$OUT_DIR"
