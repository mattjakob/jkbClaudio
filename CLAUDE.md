# Claudio

Native macOS 26+ menu bar usage monitor for Claude Code and Codex. Swift 6.2, Swift Package Manager, SwiftUI, Charts and AppKit.

## Architecture

- `ClaudioApp.swift` starts the menu bar app. Invoking the executable with `--claude-status` handles a bounded status-line payload on stdin and exits without starting the UI.
- `AppViewModel` owns one main-actor `ProviderMonitor` per provider. Each has its own refresh task, selection, settings, errors and seven-day `UsageHistoryService`. `RefreshPolicy` adapts to activity and power constraints.
- `ClaudeSettings` edits the user status line only on connect or disconnect. Preserve existing commands, symlinks and unrelated JSON. `ClaudeStatus` captures only rate limits. `ClaudeStatusObserver` watches the private snapshot directory.
- `CodexClient` launches the chosen CLI over stdio, performs the initialization handshake and requests account limits. Optional activity uses account usage and a current-account thread list. Keep requests read-only and bound time, input size and child lifetime. `RefreshGates` persists Codex cooldowns.
- Optional Claude activity comes from `TokenScanner` and `SessionService`. Restrict process statistics to registered PIDs. Avoid persisting prompts, credentials, raw status-line input and thread previews.
- `NotificationService` requests permission only from the alerts switch. The app has no network listener or terminal automation permissions.

## Commands

Run from `Code/`.

| Command | Purpose |
|---------|---------|
| `swift build` | Compile |
| `swift test` | Run Swift Testing suites |
| `swiftlint lint --strict Claudio Tests` | Lint app and tests |
| `./build.sh` | Bundle a hardened, ad-hoc signed debug app in SwiftPM’s output directory |
| `./build-release.sh [x.y.z]` | Sign, notarize and publish a GitHub release |
