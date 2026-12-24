#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="AgentBaro"
SRC_APP="$ROOT_DIR/dist/$APP_NAME.app"
DEST_APP="/Applications/$APP_NAME.app"
STAGED_APP="/Applications/.${APP_NAME}.app.new.$$"
BACKUP_APP="/Applications/.${APP_NAME}.app.prev.$$"

cleanup() {
  rm -rf "$STAGED_APP"
}
trap cleanup EXIT

if [[ ! -w /Applications ]]; then
  echo "Error: no write permission to /Applications. Run with appropriate privileges." >&2
  exit 1
fi

"$ROOT_DIR/scripts/build-app.sh"

echo "==> Staging $APP_NAME into /Applications..."
rm -rf "$STAGED_APP" "$BACKUP_APP"
ditto "$SRC_APP" "$STAGED_APP"
codesign --verify --strict "$STAGED_APP"

echo "==> Stopping existing $APP_NAME (if running)..."
osascript -e 'tell application id "dev.agentbaro.AgentBaro" to quit' >/dev/null 2>&1 || true
for _ in $(seq 1 20); do
  if ! pgrep -x "$APP_NAME" >/dev/null 2>&1; then
    break
  fi
  sleep 0.15
done
pkill -x "$APP_NAME" >/dev/null 2>&1 || true
for _ in $(seq 1 15); do
  if ! pgrep -x "$APP_NAME" >/dev/null 2>&1; then
    break
  fi
  sleep 0.15
done
pkill -9 -x "$APP_NAME" >/dev/null 2>&1 || true

echo "==> Installing to $DEST_APP (with rollback protection)..."
if [[ -d "$DEST_APP" ]]; then
  mv "$DEST_APP" "$BACKUP_APP"
fi

if mv "$STAGED_APP" "$DEST_APP"; then
  rm -rf "$BACKUP_APP"
else
  echo "Error: swap failed; restoring previous installation..." >&2
  if [[ -d "$BACKUP_APP" ]]; then
    mv "$BACKUP_APP" "$DEST_APP"
  fi
  rm -rf "$STAGED_APP"
  exit 1
fi

echo "==> Launching $DEST_APP..."
open "$DEST_APP"
echo "==> Installed! You can uninstall anytime by dragging /Applications/$APP_NAME.app to the Trash."
