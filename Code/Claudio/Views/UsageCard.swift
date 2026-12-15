import SwiftUI

func intervalText(_ seconds: TimeInterval) -> String {
    guard seconds >= 60 else { return "<1m" }
    let minutes = Int(seconds / 60)
    let hours = minutes / 60
    if hours >= 24 { return "\(hours / 24)d \(hours % 24)h" }
    if hours > 0 { return "\(hours)h \(minutes % 60)m" }
    return "\(minutes)m"
}

func ageText(since date: Date, now: Date) -> String {
    let seconds = now.timeIntervalSince(date)
    if seconds < 60 { return "now" }
    if seconds < 3600 { return "\(Int(seconds / 60))m ago" }
    if seconds < 86400 { return "\(Int(seconds / 3600))h ago" }
    if seconds < UsageWindow.week { return "\(Int(seconds / 86400))d ago" }
    return date.formatted(.dateTime.month(.abbreviated).day())
}

extension UsageWindow {
    var chartLabel: String {
        if duration == Self.fiveHours, !name.contains(" · ") { return "5 hours" }
        return name
    }
}

struct UsageCard: View {
    let monitor: ProviderMonitor
    let now: Date
    let pinned: Bool
    let pin: () -> Void
    @State private var expanded = false
    @State private var showAllWindows = false

    private var provider: Provider { monitor.provider }
    private var inlineDetail: String? {
        guard let details = monitor.snapshot?.details, details.count == 1,
              let text = details.first, text.count <= 10, monitor.focused != nil else { return nil }
        return text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            header
            if let message = monitor.errorMessage {
                PanelMessage(text: message)
            }
            if let message = monitor.observerError ?? monitor.historyError {
                PanelMessage(text: message)
            }
            if let snapshot = monitor.snapshot {
                content(snapshot)
            }
            if monitor.includeActivity {
                activity
            }
        }
        .dashboardPanel()
    }

    private var header: some View {
        HStack(spacing: 7) {
            Image(systemName: provider.symbol)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 18)
            Text(provider.name)
                .font(.panelTitle)
            if let focused = monitor.focused {
                Text("/")
                    .font(.readout)
                    .foregroundStyle(.tertiary)
                Text(focused.chartLabel)
                    .readoutLabel()
                    .lineLimit(1)
                    .help(focused.name)
            }
            if let inlineDetail {
                Text(inlineDetail)
                    .readoutLabel()
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(.primary.opacity(0.15)) }
            }
            Spacer(minLength: 0)
            if let timestamp = monitor.snapshot?.timestamp {
                Text(ageText(since: timestamp, now: now))
                    .font(.scaleLabel)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .help("Last reading \(timestamp.formatted())")
            } else if monitor.isLoading {
                ProgressView().controlSize(.mini)
            }
            if monitor.focused != nil {
                Button(action: pin) {
                    Image(systemName: pinned ? "pin.fill" : "pin")
                        .font(.caption)
                        .foregroundStyle(pinned ? Color.primary : .secondary)
                        .frame(width: 20, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(pinned ? "Shown in the menu bar" : "Show \(provider.name) in the menu bar")
                .accessibilityLabel("Show \(provider.name) in the menu bar")
                .accessibilityAddTraits(pinned ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private func content(_ snapshot: UsageSnapshot) -> some View {
        if let focused = monitor.focused {
            // A new reading may arrive between two minute ticks.
            let displayedAt = max(now, min(snapshot.timestamp, Date()))
            let timeline = UsageTimeline(window: focused, readings: monitor.readings,
                                         sample: snapshot.timestamp, now: displayedAt)
            UsageChartCard(window: focused, timeline: timeline, now: displayedAt)
                .id(focused.id)
            let others = snapshot.windows.filter { $0.id != focused.id }
            if !others.isEmpty {
                Divider()
                ForEach(showAllWindows ? others : Array(others.prefix(1))) { window in
                    Button {
                        monitor.selectedID = window.id
                    } label: {
                        UsageBar(window: window, now: now)
                    }
                    .buttonStyle(.plain)
                    .help("Show \(window.name) in the chart. The tick marks time elapsed.")
                    .accessibilityHint("Show this window in the chart")
                }
                if others.count > 1 {
                    Button(showAllWindows ? "Show fewer limits" : "Show all \(snapshot.windows.count) limits") {
                        showAllWindows.toggle()
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
        if !snapshot.details.isEmpty && inlineDetail == nil {
            Text(snapshot.details.joined(separator: " · "))
                .font(.scaleLabel)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var activity: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(spacing: 8) {
                if provider == .claude, monitor.localTokens.todayTotal.total > 0 {
                    TokenStatsCard(usage: monitor.localTokens)
                } else if let tokens = monitor.snapshot?.tokens,
                          tokens.today != nil || tokens.lifetime != nil || tokens.peakDay != nil {
                    AccountTokensCard(tokens: tokens)
                }
                if let issue = monitor.activityError { PanelMessage(text: issue) }
                SessionCard(sessions: monitor.sessions)
            }
            .padding(.top, 6)
        } label: {
            HStack {
                Text("Activity")
                if !monitor.sessions.isEmpty {
                    Text(monitor.sessions.count == 1 ? "1 session" : "\(monitor.sessions.count) sessions")
                }
                Spacer()
                if let total = provider == .claude ? monitor.localTokens.todayTotal.total
                    : monitor.snapshot?.tokens?.today, total > 0 {
                    Text("\(compactTokens(total)) tokens today")
                }
            }
            .font(.scaleLabel)
            .foregroundStyle(.secondary)
        }
    }
}

private struct UsageBar: View {
    let window: UsageWindow
    let now: Date

    var body: some View {
        let current = window.isCurrent(at: now)
        HStack(spacing: 8) {
            Text(window.chartLabel)
                .readoutLabel()
                .lineLimit(1)
                .frame(maxWidth: 84, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)
            Text(current ? window.percent : "—")
                .fontWeight(.semibold)
                .foregroundStyle(.primary)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Rectangle().fill(.primary.opacity(0.11))
                        .frame(height: 5)
                    if current {
                        Rectangle().fill(.primary.opacity(0.78))
                            .frame(width: proxy.size.width * window.utilization / 100, height: 5)
                    }
                    if let elapsed = window.elapsedFraction(at: now) {
                        Rectangle().fill(.primary)
                            .frame(width: 1.5, height: 11)
                            .padding(.horizontal, 1)
                            .background(Color(nsColor: .windowBackgroundColor))
                            .offset(x: (proxy.size.width - 3.5) * elapsed)
                    }
                }
                .frame(height: 5)
            }
            .frame(height: 5)
            if let reset = window.resetsAt {
                Text(current ? intervalText(reset.timeIntervalSince(now)) : "Expired")
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Reset \(reset.formatted())")
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.tertiary)
        }
        .font(.readout)
        .frame(minHeight: 16)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
