#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
QA_OUT="${1:-$ROOT_DIR/.qa-artifacts}"
mkdir -p "$QA_OUT"

BUILD_FLAGS=()
if [[ -n "${SWIFT_BUILD_FLAGS:-}" ]]; then
  set -f
  # shellcheck disable=SC2206
  BUILD_FLAGS=($SWIFT_BUILD_FLAGS)
  set +f
fi

cd "$ROOT_DIR"

echo "============================================"
echo " AgentBaro Automated 4-Gate QA Suite"
echo "============================================"

echo ""
echo "[Gate 1/4] Deterministic & Adversarial Regression + Fake-CLI E2E Suite"
swift run ${BUILD_FLAGS[@]+"${BUILD_FLAGS[@]}"} UsageCoreCheck | tee "$QA_OUT/gate1-usagecorecheck.log"

echo ""
echo "[Gate 2/4] Release App Bundle Build & Signature Verification"
"$ROOT_DIR/scripts/build-app.sh" | tee "$QA_OUT/gate2-build.log"
codesign --verify --strict --verbose=2 "$ROOT_DIR/dist/AgentBaro.app"

echo ""
echo "[Gate 3/4] Static PII & Secret Hygiene Scan"
if grep -rnE '(/Users/[a-zA-Z0-9._-]+/|/home/[a-zA-Z0-9._-]+/|@gmail\.com|sk-[A-Za-z0-9]{16,})' \
  "$ROOT_DIR/Sources" "$ROOT_DIR/scripts" "$ROOT_DIR/README.md" "$ROOT_DIR/Package.swift" "$ROOT_DIR/VERSION"; then
  echo "FAIL: Potential PII or secret found in repository sources!" >&2
  exit 1
else
  echo "PASS: Zero PII/secret patterns found in Sources, scripts, README, Package.swift, VERSION."
fi

echo ""
echo "[Gate 4/4] Multi-Language (en/ko/ja/zh) x Theme x Edge-State Visual QA Matrix"
if [[ "${SKIP_VISUAL_QA:-0}" == "1" ]]; then
  echo "SKIP: Visual matrix skipped (SKIP_VISUAL_QA=1, e.g. headless CI without WindowServer)."
else
  rm -rf "$QA_OUT/screenshots"
  "$ROOT_DIR/dist/AgentBaro.app/Contents/MacOS/AgentBaro" --qa-render "$QA_OUT/screenshots"
  PNG_COUNT="$(find "$QA_OUT/screenshots" -name '*.png' | wc -l | tr -d ' ')"
  if [[ "$PNG_COUNT" -lt 12 ]]; then
    echo "FAIL: Expected at least 12 QA screenshots (4 langs x 3 modes), got $PNG_COUNT" >&2
    exit 1
  fi
  echo "PASS: Rendered $PNG_COUNT visual QA screenshots into $QA_OUT/screenshots"
fi

echo ""
echo "============================================"
echo " ALL AUTOMATED QA GATES PASSED"
echo "============================================"
