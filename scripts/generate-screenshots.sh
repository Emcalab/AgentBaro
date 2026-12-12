#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="$ROOT_DIR/docs/screenshots"

echo "==> Building AgentBaro for screenshot rendering..."
cd "$ROOT_DIR"
swift build ${SWIFT_BUILD_FLAGS:-} --product AgentBaro

BIN_PATH="$ROOT_DIR/.build/debug/AgentBaro"
echo "==> Generating privacy-safe screenshots into $OUT_DIR..."
"$BIN_PATH" --render-screenshots "$OUT_DIR"
echo "==> Screenshots ready!"
