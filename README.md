# Claudio

<img src="https://raw.githubusercontent.com/mattjakob/jkbClaudio/main/Code/logo_icon.png" alt="Claudio" width="128">

Claudio is a macOS 26+ menu bar monitor for Anthropic Claude Code and OpenAI Codex. Connect either provider or both. When both are connected, switch providers next to the settings button. Click the chart to switch which usage window appears in the menu bar. The popover shows reset countdowns, up to seven days of recorded history and a dashed projection of usage at the next reset.

## Set up

Install the app in a stable location before connecting Claude. Sign in through the provider you use. Both connections, activity details and notifications start off.

- **Claude** — Choose **Connect Claude** to add Claudio to the [Claude Code status line](https://code.claude.com/docs/en/statusline#rate-limit-usage). Review the settings path shown first. Claudio edits the user’s `settings.json` in `~/.claude` or the app’s `CLAUDE_CONFIG_DIR`. It follows symlinks and keeps an existing command and its output. After your next terminal response, supported plans report five-hour and weekly limits. Gateways may report a spend limit. Refresh rereads the last local update. Activity in other clients won’t appear until Claude Code supplies new data.
- **Codex** — Sign in with ChatGPT through Codex. Choose **Connect Codex** after reviewing the detected executable. Claudio uses the [Codex app-server](https://developers.openai.com/codex/app-server/) over standard input and output. It reads plan limits via `account/rateLimits/read`, including additional buckets and spending limits when provided. It respects `CODEX_HOME` in the app’s environment. The CLI needs to support the current app-server protocol.

The two meters represent subscription or gateway usage. They do not report organization API billing. Missing limits stay unavailable. Each provider keeps its own history. Opening the popover, approaching a reset, power constraints and recent activity affect refresh frequency.

## Privacy and permissions

- In **Settings**, opt into **Token and session details** separately for each provider. Claude reads local session registrations and project transcripts to count today’s tokens by model, plus process statistics for registered PIDs. Codex requests account token totals with `account/usage/read` and recent OpenAI thread metadata with `thread/list`. These totals cover different scopes. Session cards show up to five projects.
- **Usage alerts** requests notification permission only when you enable it. Alerts start after the first reading and apply to new threshold crossings.
- Claudio opens no listening port, controls no terminal and never reads or copies provider credentials. Provider tools handle their own authentication. The app runs with hardened runtime outside App Sandbox to use the installed CLI and local files.
- History and the Claude limit snapshot live in `~/Library/Application Support/Claudio`. The optional local token index lives in `~/Library/Caches/Claudio`. These files are owner-only. The app does not save prompts or thread previews.
- Disconnect Claude before moving or uninstalling Claudio to restore the previous status line. Disconnecting Codex stops polling without signing you out.

### Upgrading from the remote bridge

Quit the old version first. If you used the old bridge, review Claude settings for its former HTTP hooks on `127.0.0.1:19876` and remove only those entries. The old bot token may remain in Keychain under `com.claudio.telegram-bot`. Revoke it if unused. You can also review and remove the old Claudio credential copy at `~/.claude/widget-credentials.json` and revoke unused Accessibility or Automation permissions for Claudio. This version leaves these items untouched.

## Build and test

Use Swift 6.2 or later with a macOS 26+ SDK.

```bash
cd Code
swift test
swiftlint lint --strict Claudio Tests
./build.sh
open "$(swift build --show-bin-path)/Claudio.app"
```

The debug app is signed ad hoc. The maintainer’s `./build-release.sh` also signs, notarizes and publishes a release.
