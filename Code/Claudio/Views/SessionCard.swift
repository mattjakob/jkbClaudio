import SwiftUI

struct SessionRow: View {
    let session: SessionEntry

    private var statusText: String {
        if session.active { return "active" }
        let idle = Int(Date().timeIntervalSince(session.updatedAt))
        return "\(formatDuration(max(idle, 60))) idle"
    }

    private var modelShort: String? {
        guard let model = session.model else { return nil }
        guard model.hasPrefix("claude-") else { return model }
        let parts = model.replacingOccurrences(of: "claude-", with: "")
            .components(separatedBy: "-")
        guard parts.count >= 2 else { return model }
        let name = parts[0].prefix(1).uppercased() + parts[0].dropFirst()
        let version = parts[1...].joined(separator: ".")
        return "\(name) \(version)"
    }

    private var permissionLabel: String? {
        guard let mode = session.permissionMode else { return nil }
        switch mode {
        case "bypassPermissions": return "Bypass"
        case "default": return "Default"
        case "plan": return "Plan"
        default: return mode.prefix(1).uppercased() + mode.dropFirst()
        }
    }

    private func formatDuration(_ seconds: Int) -> String {
        if seconds >= 86400 {
            let days = seconds / 86400
            let hours = (seconds % 86400) / 3600
            return "\(days)d \(hours)h"
        }
        if seconds >= 3600 {
            let hours = seconds / 3600
            let minutes = (seconds % 3600) / 60
            return "\(hours)h \(minutes)m"
        }
        let minutes = seconds / 60
        return "\(minutes)m"
    }

    private func formatMemory(_ megabytes: Double) -> String {
        if megabytes >= 1024 {
            return String(format: "%.1f GB", megabytes / 1024)
        }
        return String(format: "%.0f MB", megabytes)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(session.projectName)
                    .font(.callout)
                    .fontWeight(.medium)
                    .foregroundStyle(session.active ? Color.widgetActive : .secondary)
                Spacer()
                Text(statusText)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            HStack(spacing: 8) {
                if let model = modelShort {
                    Label(model, systemImage: "apple.terminal")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if let perm = permissionLabel {
                    Label(perm, systemImage: "shield.lefthalf.filled")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if let branch = session.gitBranch {
                    Label(branch, systemImage: "arrow.triangle.branch")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            if session.process != nil {
                if session.subagentCount > 0 {
                    Label("\(session.subagentCount + 1) agents", systemImage: "sparkles.square.filled.on.square")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Label("1 agent", systemImage: "sparkles")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            if let process = session.process, process.elapsedSeconds > 0 {
                HStack(spacing: 8) {
                    Label(formatDuration(process.elapsedSeconds), systemImage: "timer")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Label(formatMemory(process.memoryMB), systemImage: "memorychip")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Label(String(format: "%.0f%%", process.cpuPercent), systemImage: "gauge.low")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(6)
    }
}

struct SessionCard: View {
    let sessions: [SessionEntry]

    var body: some View {
        let displayed = Array(sessions.prefix(5))
        VStack(alignment: .leading, spacing: 4) {
            Text("Sessions")
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)

            if displayed.isEmpty {
                Text("No recent sessions")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            } else {
                ForEach(displayed) { session in
                    SessionRow(session: session)
                }
            }
        }
        .padding(10)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 12))
    }
}
