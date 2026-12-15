import Foundation

struct DaemonStatus: Sendable, Equatable {
    var isRunning: Bool = false
    var version: String = ""
    var pid: String = ""
    var output: String = ""
    var daemonConfigValues: [String: String] = [:]
    var lastUpdated: Date = .distantPast

    /// True when the daemon's HTTP `/healthz` check passed (`healthy: yes`),
    /// as opposed to a process that is merely alive while still booting.
    /// Falls back to `isRunning` when `output` was not populated (e.g. in fakes).
    var isEndpointHealthy: Bool {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return isRunning
        }
        return output.contains("healthy: yes")
    }

    static let empty = DaemonStatus()
}
