---
description: Repository contribution and pull request workflow for AgentBaro
---

# Repository Workflow Rules

- Always develop new features, UI changes, and bug fixes on a dedicated feature branch (e.g. `feat/<name>` or `fix/<name>`) rather than committing directly to `main`.
- Open a GitHub Pull Request (`gh pr create`) for every feature or change, wait for checks/tests to pass, and merge via PR.
- Keep `en` (English) as the default UI language and update `L10n` entries across all supported languages (`en`, `ko`, `ja`, `zh`) whenever adding user-facing text.
- Never commit personal identifiers, local paths, real account credentials, or `.build/` / `dist/` artifacts.
