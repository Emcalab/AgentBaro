#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="AgentBaro"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
ICON_ICNS="$ROOT_DIR/Assets/AppIcon.icns"
ICON_SOURCE="$ROOT_DIR/Assets/AppIconSource.png"
ICON_PREVIEW="$ROOT_DIR/docs/screenshots/app-icon.png"
VERSION_FILE="$ROOT_DIR/VERSION"

if [[ ! -f "$VERSION_FILE" ]]; then
  echo "Error: VERSION file not found at $VERSION_FILE" >&2
  exit 1
fi

APP_VERSION="$(sed -n '1p' "$VERSION_FILE" | tr -d '[:space:]')"
APP_BUILD="$(sed -n '2p' "$VERSION_FILE" | tr -d '[:space:]')"

if [[ -z "$APP_VERSION" || -z "$APP_BUILD" ]]; then
  echo "Error: VERSION file must contain version on line 1 and build number on line 2" >&2
  exit 1
fi

# Verify AppMetadata.swift matches VERSION (single source of truth check)
if ! grep -q "version = \"$APP_VERSION\"" "$ROOT_DIR/Sources/UsageCore/AppMetadata.swift"; then
  echo "Error: Sources/UsageCore/AppMetadata.swift version does not match VERSION ($APP_VERSION)" >&2
  exit 1
fi
if ! grep -q "build = \"$APP_BUILD\"" "$ROOT_DIR/Sources/UsageCore/AppMetadata.swift"; then
  echo "Error: Sources/UsageCore/AppMetadata.swift build does not match VERSION ($APP_BUILD)" >&2
  exit 1
fi

BUILD_ARGS=(-c release --product "$APP_NAME")
if [[ "${UNIVERSAL:-0}" == "1" ]]; then
  BUILD_ARGS+=(--arch arm64 --arch x86_64)
fi
if [[ -n "${SWIFT_BUILD_FLAGS:-}" ]]; then
  # Split explicitly on whitespace without globbing (bash 3.2 safe)
  set -f
  # shellcheck disable=SC2206
  EXTRA_FLAGS=($SWIFT_BUILD_FLAGS)
  set +f
  if [[ ${#EXTRA_FLAGS[@]} -gt 0 ]]; then
    BUILD_ARGS+=("${EXTRA_FLAGS[@]}")
  fi
fi

echo "==> Building $APP_NAME v$APP_VERSION ($APP_BUILD)..."
cd "$ROOT_DIR"
swift build "${BUILD_ARGS[@]}"

BIN_DIR="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)"
BIN_PATH="$BIN_DIR/$APP_NAME"
if [[ ! -f "$BIN_PATH" ]]; then
  echo "Error: compiled binary not found at $BIN_PATH" >&2
  exit 1
fi

if [[ "${UNIVERSAL:-0}" == "1" ]]; then
  echo "==> Verifying universal binary slices (arm64 + x86_64)..."
  ARCHS="$(lipo -archs "$BIN_PATH")"
  for req in arm64 x86_64; do
    if [[ " $ARCHS " != *" $req "* ]]; then
      echo "Error: missing architecture slice '$req' in $BIN_PATH (got: $ARCHS)" >&2
      exit 1
    fi
  done
  echo "    Verified architectures: $ARCHS"
fi

if [[ ! -f "$ICON_ICNS" || "${FORCE_RENDER_ICON:-0}" == "1" ]]; then
  echo "==> Generating AppIcon.icns..."
  mkdir -p "$ROOT_DIR/Assets"
  if [[ -f "$ICON_SOURCE" ]]; then
    "$BIN_PATH" --render-icns "$ICON_ICNS" --source "$ICON_SOURCE" --preview "$ICON_PREVIEW"
  else
    "$BIN_PATH" --render-icns "$ICON_ICNS" --preview "$ICON_PREVIEW"
  fi
fi

echo "==> Packaging $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"
cp "$ICON_ICNS" "$RESOURCES_DIR/AppIcon.icns"

cat > "$CONTENTS_DIR/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>en</string>
        <string>ko</string>
        <string>ja</string>
        <string>zh</string>
    </array>
    <key>CFBundleExecutable</key>
    <string>AgentBaro</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>dev.agentbaro.AgentBaro</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>AgentBaro</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${APP_BUILD}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.developer-tools</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright © 2026 Emcalab. MIT License.</string>
</dict>
</plist>
EOF

if [[ -n "${DEVELOPER_ID_APPLICATION:-}" ]]; then
  echo "==> Signing with Developer ID (Hardened Runtime + Timestamp)..."
  codesign \
    --force \
    --options runtime \
    --timestamp \
    --sign "$DEVELOPER_ID_APPLICATION" \
    "$APP_BUNDLE"
  codesign --verify --strict --verbose=2 "$APP_BUNDLE"
else
  echo "==> Ad-hoc signing for local development (set DEVELOPER_ID_APPLICATION for distribution)..."
  codesign --force --sign - "$APP_BUNDLE"
  codesign --verify --strict "$APP_BUNDLE"
fi

echo "==> Done! App bundle created at:"
echo "$APP_BUNDLE"
