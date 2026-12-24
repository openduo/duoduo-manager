import Foundation

struct ChannelService: Sendable {
    let daemonURL: String

    init(daemonURL: String) {
        self.daemonURL = daemonURL
    }

    private var env: [String: String] {
        var merged = NodeRuntime.duoduoSpawnEnv
        merged["ALADUO_DAEMON_URL"] = daemonURL
        merged["ALADUO_LOG_LEVEL"] = "debug"
        return merged
    }

    // MARK: - Channel Commands

    func getChannelStatus(_ channelType: String) async throws -> ChannelInfo {
        let output = try await runDuoduo(["channel", channelType, "status"])
        if Self.isChannelNotInstalled(output, channelType: channelType) {
            throw ShellError.executionFailed(output, exitCode: 0)
        }
        return Self.parseChannelStatus(channelType, output)
    }

    func startChannel(_ channelType: String, extraEnv: [String: String] = [:]) async throws -> String {
        var merged = env
        extraEnv.forEach { merged[$0] = $1 }
        return try await runDuoduo(["channel", channelType, "start"], environment: merged)
    }

    func stopChannel(_ channelType: String) async throws -> String {
        try await runDuoduo(["channel", channelType, "stop"])
    }

    func upgradeChannel(_ channelType: String, supportsNativeKernel: Bool = NodeRuntime.supportsNativeKernelHost) async throws -> String {
        let packageName =
            ChannelRegistry.entry(for: channelType, feishuConfig: FeishuConfig())?.packageName
            ?? "@openduo/channel-\(channelType)"
        let packageSpec = DuoduoCompat.effectiveInstallPackageSpec(
            packageName,
            supportsNativeKernel: supportsNativeKernel
        )
        var output = try await runDuoduo(["channel", "install", packageSpec])
        output += try await runDuoduo(["channel", channelType, "stop"])
        output += try await runDuoduo(["channel", channelType, "start"], environment: [:])
        return output
    }

    func installChannel(_ packageName: String) async throws -> String {
        try await runDuoduo(["channel", "install", packageName])
    }

    func syncChannel(_ packageName: String) async throws -> String {
        try await runDuoduo(["channel", "install", packageName])
    }

    // MARK: - Private

    private func runDuoduo(_ arguments: [String], environment: [String: String] = [:]) async throws -> String {
        try await ShellService.run(
            NodeRuntime.duoduoPath,
            arguments: arguments,
            environment: env.merging(environment) { _, new in new }
        )
    }

    static func parseChannelStatus(_ channelType: String, _ output: String) -> ChannelInfo {
        var info = ChannelInfo(type: channelType, version: "", isRunning: false)
        let lines = output
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        // From duoduo v0.8.7, `duoduo channel feishu status` appends one
        // `instance <name>: running|stopped [pid=<n>]` line per named instance
        // after the default instance's block. Filter those out so a running
        // named instance never makes a stopped default instance look running.
        let defaultInstanceLines = lines.filter { !$0.lowercased().hasPrefix("instance ") }
        let headerPrefix = "\(channelType.lowercased()):"
        if let statusLine = defaultInstanceLines.first(where: { $0.lowercased().hasPrefix(headerPrefix) }) {
            let statusValue = statusLine
                .dropFirst(headerPrefix.count)
                .trimmingCharacters(in: .whitespaces)
                .lowercased()
            info.isRunning = statusValue == "running" || statusValue.hasPrefix("running ")
        } else {
            info.isRunning = defaultInstanceLines.contains { $0.lowercased().contains("running") }
        }

        let defaultOutput = defaultInstanceLines.joined(separator: "\n")
        if let versionRange = defaultOutput.range(
            of: "@openduo/channel-\(channelType)@([A-Za-z0-9.+-]+)",
            options: .regularExpression
        ) {
            let versionString = String(defaultOutput[versionRange])
            if let versionNum = versionString.components(separatedBy: "@").last {
                info.version = versionNum
            }
        }

        for line in defaultInstanceLines {
            if let pidRange = line.range(of: "^pid:\\s*([0-9]+)$", options: .regularExpression) {
                let raw = String(line[pidRange])
                let digits = raw.replacingOccurrences(of: "^pid:\\s*", with: "", options: .regularExpression)
                info.pid = digits
                break
            }
        }

        return info
    }

    static func isChannelNotInstalled(_ output: String, channelType: String) -> Bool {
        let lower = output.lowercased()
        let type = channelType.lowercased()
        return lower.contains("(no channel plugins installed)")
            || lower.contains("\(type): not installed")
            || lower.contains("\(type) not installed")
            || lower.contains("channel not installed")
            || lower.contains("channel is not installed")
            || lower.contains("channel plugin not installed")
    }
}
