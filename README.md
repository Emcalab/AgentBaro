<p align="center">
  <img src="docs/screenshots/app-icon.png" width="112" alt="AgentBaro App Icon" />
</p>

<h1 align="center">AgentBaro</h1>

<p align="center">
  A lightweight native macOS menu bar barometer for your AI coding CLI quotas (<strong>Claude</strong>, <strong>Codex</strong>, <strong>Antigravity</strong>).
</p>

## Screenshots

<table>
  <tr>
    <td align="center"><strong>Connected Dashboard (Dark)</strong></td>
    <td align="center"><strong>Login / Install Guides (Light)</strong></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/dashboard-dark.png" width="340" alt="AgentBaro dark mode dashboard" /></td>
    <td><img src="docs/screenshots/dashboard-onboarding.png" width="340" alt="AgentBaro light mode login and install guides" /></td>
  </tr>
</table>

> All screenshots are rendered automatically from the live SwiftUI views using synthetic demo data (no personal account info).

## Features

- **Native macOS Menu Bar UX**
  - **Left-click** the menu bar icon to inspect each agent's usage, reset countdowns, credits, and login status.
  - **Drag to resize** from the bottom-right grip, bottom edge, or bottom-left corner (size is remembered automatically; double-click to reset).
  - **Right-click** the menu bar icon for **Update Now**, **Refresh Interval**, **Language** (`English` default, `한국어`, `日本語`, `中文`), **Launch at Login**, and **Reset Window Size**.
- **Self-Contained App (Easy Install & Clean Uninstall)**
  - Installs cleanly as `/Applications/AgentBaro.app` with a custom macOS app icon.
  - Runs on an in-app timer (**30 minutes** by default; configurable: 10m / 30m / 60m / Manual) — **no separate `cron` or `launchd` daemon** left behind when you quit or delete the app.
  - Uses native macOS `SMAppService` for optional Launch at Login.
- **CLI-First Authentication**
  - Claude Code is launched in a dedicated empty folder (`~/Library/Application Support/AgentBaro/ClaudeWorkspace`); on first run AgentBaro accepts Claude Code's folder-trust prompt for that folder only.
  - Relies on your local CLI login sessions (`claude`, `codex`, `agy`) — no passwords or browser cookies stored.
  - Shows clear install/login guides with one-click copy and Terminal launch when a CLI is not installed or signed in.

## Requirements

- macOS 14.0+ (Apple Silicon or Intel)
- Swift 5.9+ (to build from source)
- One or more supported CLIs installed and signed in (`claude`, `codex`, `agy`)

## Install & Uninstall

### Install to `/Applications` (Recommended)

```bash
./scripts/install-app.sh
```

This builds `AgentBaro.app`, installs it into `/Applications/AgentBaro.app`, and launches it automatically. You can launch it anytime from Spotlight (`AgentBaro`) or `/Applications`.

### Build Drag-and-Drop DMG Installer

```bash
./scripts/package-dmg.sh
```

Creates `dist/AgentBaro.dmg` containing `AgentBaro.app` and an `Applications` shortcut for drag-and-drop installation.

### Uninstall

1. Right-click the menu bar icon and choose **Quit AgentBaro**.
2. Drag `/Applications/AgentBaro.app` to the **Trash**.

*(Optional: remove cached usage snapshot at `~/Library/Application Support/AgentBaro`.)*

## Development

```bash
# Run built-in parser and cache self-tests
swift run UsageCoreCheck

# Probe live local CLI status
swift run UsageCoreCheck --live
# (last Claude PTY screen + raw bytes: ~/Library/Application Support/AgentBaro/debug/claude-last.txt)

# Build release .app bundle only
./scripts/build-app.sh

# Regenerate privacy-safe Retina screenshots
./scripts/generate-screenshots.sh
```

## License

Released under the [MIT License](LICENSE) — Copyright © 2026 Emcalab.
