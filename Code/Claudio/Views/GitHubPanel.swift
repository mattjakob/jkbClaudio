import SwiftUI

struct GitHubPanel: View {
    let monitor: GitHubMonitor
    let now: Date
    @State private var expanded = false

    private var feed: GitHubFeed { monitor.feed }
    private var activeCount: Int { feed.repositories.filter(\.active).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if let message = monitor.errorMessage ?? feed.issue {
                PanelMessage(text: message)
            }
            if !feed.repositories.isEmpty {
                let visible = expanded ? feed.repositories : Array(feed.repositories.prefix(max(3, activeCount)))
                ForEach(visible) { activity in
                    RepositoryRow(activity: activity, now: now)
                    if activity.id != visible.last?.id {
                        Divider()
                    }
                }
            } else if monitor.errorMessage == nil && feed.issue == nil {
                Text(monitor.isLoading ? "Checking repositories…" : "No pushes or workflows yet")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .dashboardPanel()
    }

    private var header: some View {
        HStack(spacing: 7) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 18)
            Text("GitHub")
                .font(.panelTitle)
                .help(monitor.lastUpdate.map { "Last check \($0.formatted())" } ?? "GitHub")
            if let owner = feed.owner {
                Text("@\(owner)")
                    .font(.readout)
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if feed.repositories.count > max(3, activeCount) {
                Button {
                    expanded.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Text("\(feed.repositories.count) repos")
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    }
                    .font(.scaleLabel.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(height: 20)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .fixedSize()
                .accessibilityLabel(expanded ? "Show fewer repositories"
                    : "Show all \(feed.repositories.count) repositories")
            }
        }
    }
}

private struct RepositoryRow: View {
    let activity: GitHubActivity
    let now: Date

    private var repositoryURL: String { "https://github.com/\(activity.id)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let url = URL(string: repositoryURL), let name = activity.id.split(separator: "/").last {
                    Link(String(name), destination: url)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.primary)
                        .truncationMode(.middle)
                        .help(activity.id)
                }
                if let commit = activity.commit, let title = commit.title,
                   GitHubCommit.isValidSHA(commit.sha), let url = URL(string: "\(repositoryURL)/commit/\(commit.sha)") {
                    separator
                    Link(destination: url) {
                        Text(verbatim: title)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .help("\(title)\n\(activity.id) · \(commit.sha.prefix(7))")
                }
            }
            if let event = activity.latestEvent, let url = URL(string: repositoryURL + event.path) {
                Link(destination: url) {
                    HStack(spacing: 6) {
                        Text(event.name)
                            .readoutLabel()
                        separator
                        HStack(spacing: 4) {
                            Image(systemName: event.state.symbol)
                                .accessibilityHidden(true)
                            Text(event.state.summary.uppercased())
                                .fontWeight(.semibold)
                        }
                        .foregroundStyle(event.state.active || event.state.failed ? Color.primary : .secondary)
                        Spacer(minLength: 0)
                        Text(event.age(at: now))
                            .foregroundStyle(.secondary)
                    }
                    .font(.scaleLabel)
                    .contentShape(Rectangle())
                }
                .help(event.detail)
            }
        }
        .lineLimit(1)
        .buttonStyle(.plain)
    }

    private var separator: some View {
        Text("/")
            .font(.readout)
            .foregroundStyle(.tertiary)
            .fixedSize()
            .accessibilityHidden(true)
    }
}

private extension GitHubEvent {
    func age(at now: Date) -> String {
        if now.timeIntervalSince(date) < UsageWindow.week { return ageText(since: date, now: now) }
        return date.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated))
    }

    var name: String {
        switch self {
        case .commit: "Commit"
        case .action: "Action"
        }
    }

    var path: String {
        switch self {
        case .commit(let push): "/commit/\(push.after)"
        case .action(let run): "/actions/runs/\(run.id)"
        }
    }

    var detail: String {
        switch self {
        case .commit(let push):
            "\(push.verb) \(push.branch) · \(push.after.prefix(7)) · \(date.formatted())"
        case .action(let run):
            [run.title, run.headBranch, run.state.rawValue, date.formatted()].compactMap { $0 }.joined(separator: " · ")
        }
    }
}

private extension RunState {
    var symbol: String {
        switch self {
        case .success: "checkmark.circle"
        case .failure, .timedOut: "xmark.circle.fill"
        case .running: "play.circle.fill"
        case .waiting, .queued: "clock"
        case .actionRequired: "exclamationmark.circle.fill"
        case .cancelled: "slash.circle"
        case .skipped: "forward.end.circle"
        case .neutral: "minus.circle"
        case .unknown: "questionmark.circle"
        }
    }
}
