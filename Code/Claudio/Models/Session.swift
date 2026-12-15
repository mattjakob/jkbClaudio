import Foundation

struct SessionEntry: Identifiable, Sendable {
    let id: String
    let projectName: String
    let updatedAt: Date
    var model: String?
    var gitBranch: String?
    var permissionMode: String?
    var active = false
    var subagentCount = 0
    var process: ProcessStats?
}

struct ProcessStats: Sendable {
    let elapsedSeconds: Int
    let memoryMB: Double
    let cpuPercent: Double
}
