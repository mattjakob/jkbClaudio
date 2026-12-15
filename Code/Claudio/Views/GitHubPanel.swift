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
                    RepositoryRow(activity: activity, owner: feed.owner, now: now)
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
            if let owner = feed.owner {
                Text("@\(owner)")
                    .font(.readout)
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if let date = monitor.lastUpdate {
                Text(ageText(since: date, now: now))
                    .font(.scaleLabel)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .help("Last check \(date.formatted())")
            }
            if feed.repositories.count > max(3, activeCount) {
                Button(expanded ? "Show less" : "Show all (\(feed.repositories.count))") {
                    expanded.toggle()
                }
                .panelAction()
                .fixedSize()
            }
        }
    }
}

private struct RepositoryRow: View {
    let activity: GitHubActivity
    let owner: String?
    let now: Date
    @State private var expanded = false

    private var title: String {
        guard let owner, activity.id.hasPrefix("\(owner)/") else { return activity.id }
        return String(activity.id.dropFirst(owner.count + 1))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if let url = URL(string: "https://github.com/\(activity.id)") {
                    Link(title, destination: url)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.primary)
                        .truncationMode(.middle)
                        .help(activity.id)
                }
                Spacer(minLength: 0)
                if let push = activity.push {
                    pushLink(push)
                }
            }
            let shown = expanded ? activity.runs : Array(activity.runs.prefix(1))
            ForEach(shown) { run in
                HStack(spacing: 6) {
                    workflowLink(run)
                    if run.id == shown.first?.id && activity.runs.count > 1 {
                        Button {
                            expanded.toggle()
                        } label: {
                            HStack(spacing: 3) {
                                if !expanded, let issue = activity.runs.dropFirst().first(where: { $0.state.failed }) {
                                    Image(systemName: issue.state.symbol)
                                        .foregroundStyle(.primary)
                                        .accessibilityLabel(issue.state.rawValue)
                                }
                                Text(expanded ? "Less" : "+\(activity.runs.count - 1)")
                            }
                        }
                        .font(.scaleLabel.weight(.medium))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .help(expanded ? "Collapse workflows" : "Show more workflows")
                    }
                }
            }
        }
        .lineLimit(1)
        .buttonStyle(.plain)
    }

    @ViewBuilder private func pushLink(_ push: GitHubPush) -> some View {
        if let url = URL(string: "https://github.com/\(activity.id)/commit/\(push.after)") {
            Link(destination: url) {
                HStack(spacing: 5) {
                    if push.activityType == "push" {
                        Image(systemName: "arrow.up.circle")
                    } else {
                        Text(push.verb)
                    }
                    Text(push.branch).truncationMode(.middle)
                    Text(push.after.prefix(7))
                        .foregroundStyle(.primary)
                    age(push.timestamp)
                }
                .font(.scaleLabel)
                .foregroundStyle(.secondary)
            }
            .help("\(push.verb) \(push.branch) · \(push.after.prefix(7)) · \(push.timestamp.formatted())")
            .accessibilityLabel("\(push.verb) \(push.branch) \(push.timestamp.formatted())")
        }
    }

    private func age(_ date: Date) -> some View {
        Text(ageText(since: date, now: now))
            .font(.scaleLabel)
            .foregroundStyle(.secondary)
            .fixedSize()
            .frame(minWidth: 48, alignment: .trailing)
    }

    @ViewBuilder private func workflowLink(_ run: GitHubRun) -> some View {
        if let url = URL(string: "https://github.com/\(activity.id)/actions/runs/\(run.id)") {
            Link(destination: url) {
                HStack(spacing: 5) {
                    Image(systemName: run.state.symbol)
                        .foregroundStyle(run.state.active || run.state.failed ? Color.primary : .secondary)
                        .frame(width: 12)
                    Text(run.title)
                        .truncationMode(.middle)
                    if let branch = run.headBranch, branch != activity.push?.branch {
                        Text(branch)
                            .font(.scaleLabel)
                            .foregroundStyle(.secondary)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                    Text(run.state.rawValue.uppercased())
                        .font(.scaleLabel.weight(.semibold))
                        .foregroundStyle(run.state.failed ? Color(nsColor: .windowBackgroundColor) : .primary)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(run.state.failed ? Color.primary : .clear, in: .rect(cornerRadius: 3))
                        .fixedSize()
                    age(run.updatedAt)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .help([run.title, run.headBranch, run.state.rawValue, run.updatedAt.formatted()]
                .compactMap { $0 }.joined(separator: " · "))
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
