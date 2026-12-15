# Claudio

<img src="https://raw.githubusercontent.com/mattjakob/jkbClaudio/main/Code/logo_icon.png" alt="Claudio" width="128">

Claudio is a macOS 26+ menu bar monitor for Claude Code, Codex and GitHub. Connected providers appear together above GitHub activity. Pin the provider you want in the menu bar. Click a smaller meter to chart that limit. Each provider remembers its own selection.

The solid line shows recorded usage. Hover to inspect a reading. The vertical rule marks the current time, and the tick on a smaller meter shows how much of that window has elapsed. The dashed line estimates usage at reset from the average rate since the window started. If that rate would exhaust the quota sooner, the line stops at 100% and the shaded region shows the time until reset. Estimates are hidden for early, stale or incomplete readings.

## Set up

Install the app in a stable location before connecting Claude. Sign in through the provider you use. Connections, activity details and notifications start off.

- **Claude** — Choose **Connect Claude** to add Claudio to the [Claude Code status line](https://code.claude.com/docs/en/statusline#rate-limit-usage). Review the settings path shown first. Claudio edits the user’s `settings.json` in `~/.claude` or the app’s `CLAUDE_CONFIG_DIR`. It follows symlinks and keeps an existing command and its output. After your next terminal response, supported plans report five-hour and weekly limits. Gateways may report a spend limit. Refresh rereads the last local update. Activity in other clients won’t appear until Claude Code supplies new data.
- **Codex** — Sign in with ChatGPT through Codex. Choose **Connect Codex** after reviewing the detected executable. Claudio uses the [Codex app-server](https://developers.openai.com/codex/app-server/) over standard input and output. It reads plan limits via `account/rateLimits/read`, including additional buckets and spending limits when provided. It respects `CODEX_HOME` in the app’s environment. The CLI needs to support the current app-server protocol.

The two meters represent subscription or gateway usage. They do not report organization API billing. Missing limits stay unavailable. Each provider keeps its own history. Opening the popover, approaching a reset, power constraints and recent activity affect refresh frequency.

## GitHub

Sign in to github.com with [GitHub CLI](https://cli.github.com/). Under **Settings → GitHub**, choose what to watch and select **Connect GitHub**. Use **Apply changes** to change the selection later.

- **My repositories** follows the active CLI account, including accessible private repositories it owns.
- **Public account** takes a GitHub username and follows its public repositories.
- **Selected repositories** accepts up to eight comma-separated owner/repository names. Use this for organization projects or specific builds you want checked every cycle.

The account views use the 100 most recently pushed repositories, excluding archived and disabled entries. Claudio checks the six most recent for push details at startup and detects changes to the list on later checks. Active workflows and recent pushes get faster checks. Other repositories rotate through checks for manual and scheduled runs. These checks are periodic, so a short run may first appear as completed. Claudio uses the latest ten activities and ten workflow runs per checked repository.

Each row shows the repository and latest commit title, then the most recent event, its status and age. Click the title to open the commit or the event to open the corresponding commit or workflow run. Hover for details. The menu bar still shows active workflows when a newer event takes their place in the panel.

## Privacy and permissions

- In **Settings**, opt into **Token and session details** separately for each provider. Claude reads local session registrations and project transcripts to count today’s tokens by model, plus process statistics for registered PIDs. Codex requests account token totals with `account/usage/read` and recent OpenAI thread metadata with `thread/list`. These totals cover different scopes. Session cards show up to five projects.
- **Usage alerts** requests notification permission only when you enable it. Alerts start after the first reading and apply to new threshold crossings.
- Claudio opens no listening port, controls no terminal and never reads or copies provider credentials. Provider tools handle their own authentication. The app runs with hardened runtime outside App Sandbox to use the installed CLI and local files.
- GitHub uses authenticated, read-only requests through the selected CLI. Claudio saves the CLI path, your repository selection and rate-limit deadlines. Activity, commit titles and HTTP validators stay in memory. Disconnecting stops polling without signing out of GitHub.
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
