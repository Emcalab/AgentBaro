#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="$ROOT_DIR/docs/screenshots"

BUILD_ARGS=(--product AgentBaro)
if [[ -n "${SWIFT_BUILD_FLAGS:-}" ]]; then
  set -f
  # shellcheck disable=SC2206
  EXTRA_FLAGS=($SWIFT_BUILD_FLAGS)
  set +f
  BUILD_ARGS+=("${EXTRA_FLAGS[@]}")
fi

echo "==> Building AgentBaro for screenshot rendering..."
cd "$ROOT_DIR"
swift build "${BUILD_ARGS[@]}"

BIN_DIR="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)"
BIN_PATH="$BIN_DIR/AgentBaro"
echo "==> Generating privacy-safe screenshots into $OUT_DIR..."
"$BIN_PATH" --render-screenshots "$OUT_DIR"
echo "==> Screenshots ready!"
