import SwiftUI

struct SessionCard: View {
    let sessions: [SessionEntry]
    let provider: Provider

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Recent sessions").font(.headline)
            if sessions.isEmpty {
                Text("No recent sessions").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(sessions.prefix(5)) { entry in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: entry.active ? "bolt.fill" : "folder")
                            .foregroundStyle(entry.active ? provider.accent : .secondary)
                        Text(entry.projectName).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if entry.active {
                            Text("Active").font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text(entry.updatedAt, style: .relative).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    HStack(spacing: 10) {
                        if let model = entry.model { Text(model) }
                        if let branch = entry.gitBranch { Label(branch, systemImage: "arrow.triangle.branch") }
                        if let mode = entry.permissionMode { Label(mode, systemImage: "shield") }
                    }
                    .font(.caption).lineLimit(1).foregroundStyle(.secondary)
                    if let process = entry.process {
                        HStack(spacing: 8) {
                            Label("\(entry.subagentCount + 1)", systemImage: "person.2")
                            Label(runtime(process), systemImage: "timer")
                            Label("\(Int(process.memoryMB)) MB", systemImage: "memorychip")
                            Label("\(Int(process.cpuPercent))%", systemImage: "cpu")
                        }
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .card()
    }

    private func runtime(_ process: ProcessStats) -> String {
        Duration.seconds(process.elapsedSeconds).formatted(.units(allowed: [.days, .hours, .minutes, .seconds],
                                                                  width: .narrow, maximumUnitCount: 2))
    }
}
