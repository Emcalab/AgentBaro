#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="AgentBaro"
DIST_DIR="$ROOT_DIR/dist"
SRC_APP="$DIST_DIR/$APP_NAME.app"
DMG_STAGING="$DIST_DIR/dmg-staging"
VERSION_FILE="$ROOT_DIR/VERSION"

APP_VERSION="$(sed -n '1p' "$VERSION_FILE" | tr -d '[:space:]')"

# Fail-closed signing/notarization validation:
# Either BOTH DEVELOPER_ID_APPLICATION and NOTARY_PROFILE are set (distribution),
# or BOTH are empty (local ad-hoc build, rejected if RELEASE=1).
HAS_DEV_ID=0
HAS_NOTARY=0
[[ -n "${DEVELOPER_ID_APPLICATION:-}" ]] && HAS_DEV_ID=1
[[ -n "${NOTARY_PROFILE:-}" ]] && HAS_NOTARY=1

if [[ "$HAS_DEV_ID" -ne "$HAS_NOTARY" ]]; then
  echo "Error: DEVELOPER_ID_APPLICATION and NOTARY_PROFILE must either both be set or both be unset." >&2
  exit 1
fi
if [[ "${RELEASE:-0}" == "1" && "$HAS_DEV_ID" -eq 0 ]]; then
  echo "Error: RELEASE=1 requires both DEVELOPER_ID_APPLICATION and NOTARY_PROFILE." >&2
  exit 1
fi

if [[ "$HAS_DEV_ID" -eq 1 ]]; then
  DMG_PATH="$DIST_DIR/${APP_NAME}-${APP_VERSION}-macOS.dmg"
else
  DMG_PATH="$DIST_DIR/${APP_NAME}-${APP_VERSION}-macOS-adhoc.dmg"
fi

cleanup() {
  rm -rf "$DMG_STAGING" "$DIST_DIR/${APP_NAME}-notarize.zip"
}
trap cleanup EXIT

if [[ "${SKIP_CHECKS:-0}" != "1" ]]; then
  echo "==> Running deterministic self-checks (UsageCoreCheck) before packaging..."
  cd "$ROOT_DIR"
  CHECK_ARGS=(run -c release)
  if [[ -n "${SWIFT_BUILD_FLAGS:-}" ]]; then
    set -f
    # shellcheck disable=SC2206
    EXTRA_FLAGS=($SWIFT_BUILD_FLAGS)
    set +f
    if [[ ${#EXTRA_FLAGS[@]} -gt 0 ]]; then
      CHECK_ARGS+=("${EXTRA_FLAGS[@]}")
    fi
  fi
  CHECK_ARGS+=(UsageCoreCheck)
  swift "${CHECK_ARGS[@]}"
fi

"$ROOT_DIR/scripts/build-app.sh"

# If Developer ID + Notary profile are configured, notarize & staple the .app bundle first
if [[ -n "${DEVELOPER_ID_APPLICATION:-}" && -n "${NOTARY_PROFILE:-}" ]]; then
  echo "==> Notarizing $APP_NAME.app..."
  APP_ZIP="$DIST_DIR/${APP_NAME}-notarize.zip"
  ditto -c -k --keepParent "$SRC_APP" "$APP_ZIP"
  xcrun notarytool submit "$APP_ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$SRC_APP"
  xcrun stapler validate "$SRC_APP"
fi

echo "==> Creating drag-to-Applications DMG ($DMG_PATH)..."
rm -rf "$DMG_STAGING" "$DMG_PATH"
mkdir -p "$DMG_STAGING"
ditto "$SRC_APP" "$DMG_STAGING/$APP_NAME.app"
ln -s /Applications "$DMG_STAGING/Applications"

hdiutil create \
  -volname "$APP_NAME" \
  -srcfolder "$DMG_STAGING" \
  -format UDZO \
  "$DMG_PATH" >/dev/null

if [[ -n "${DEVELOPER_ID_APPLICATION:-}" ]]; then
  echo "==> Signing DMG with Developer ID..."
  codesign --force --timestamp --sign "$DEVELOPER_ID_APPLICATION" "$DMG_PATH"
  codesign --verify --verbose=2 "$DMG_PATH"
fi

if [[ -n "${DEVELOPER_ID_APPLICATION:-}" && -n "${NOTARY_PROFILE:-}" ]]; then
  echo "==> Notarizing and stapling DMG..."
  xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG_PATH"
  xcrun stapler validate "$DMG_PATH"
  spctl -a -vv -t exec "$SRC_APP"
  spctl -a -vv -t open --context context:primary-signature "$DMG_PATH"
fi

echo "==> Created installer DMG: $DMG_PATH"
