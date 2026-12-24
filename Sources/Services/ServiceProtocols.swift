import Foundation

protocol DaemonServicing: Sendable {
    var daemonURL: String { get }
    func getStatus() async throws -> DaemonStatus
    func getVersion() async throws -> String
    func start(extraEnv: [String: String]) async throws -> String
    func stop() async throws -> String
    func restart(
        extraEnv: [String: String],
        reason: String?,
        installedVersion: String?
    ) async throws -> String
    func newDaemonToken(force: Bool) async throws -> String
    func usageQuota() async throws -> String
}

protocol ChannelServicing: Sendable {
    var daemonURL: String { get }
    func getChannelStatus(_ channelType: String) async throws -> ChannelInfo
    func startChannel(_ channelType: String, extraEnv: [String: String]) async throws -> String
    func stopChannel(_ channelType: String) async throws -> String
    func upgradeChannel(_ channelType: String, supportsNativeKernel: Bool) async throws -> String
    func installChannel(_ packageName: String) async throws -> String
    func syncChannel(_ packageName: String) async throws -> String
}

protocol DashboardRPCServicing: Sendable {
    var baseURL: String { get }
    func systemStatus() async throws -> SystemStatus
    func usageTotals() async throws -> UsageTotalsResponse
    func jobList() async throws -> JobListResponse
    func spineTail(afterId: String?, limit: Int) async throws -> SpineTailResponse
    func systemConfig() async throws -> SystemConfig
}

protocol SessionServicing: Sendable {
    var daemonURL: String { get }
    func listAll() async throws -> [SessionRegistryEntry]
    func alias(sessionKey: String, name: String?, installedVersion: String?) async throws -> String
    func notify(target: String, message: String, source: String) async throws -> String
    func archive(sessionKey: String) async throws -> String
}

protocol VersionServicing: Sendable {
    func getInstalledVersion(_ pkg: String) async throws -> String?
    func getNpmLatestVersion(_ pkg: String) async throws -> String
}

protocol UpgradeServicing: Sendable {
    func upgradeAll(
        daemonInstalledVersion: String,
        channels: [ChannelInfo],
        latestVersions: [String: String],
        supportsNativeKernel: Bool,
        restartDaemon: (String?) async throws -> String,
        checkDaemonStatus: () async throws -> DaemonStatus,
        stopChannel: (String) async throws -> String,
        syncChannel: (String) async throws -> String,
        startChannel: (String) async throws -> String,
        refreshSkills: () async throws -> String,
        onProgress: @escaping @Sendable (String, UpgradeTarget?) async -> Void
    ) async throws -> String
}

protocol SkillServicing: Sendable {
    func refreshSkills() async throws -> String
}

protocol RuntimeEnvironmentProviding: Sendable {
    var isDuoduoInstalled: Bool { get }
    var hasBundledNode: Bool { get }
    var hasSystemNode: Bool { get }
    var supportsNativeKernel: Bool { get }
    func detectNativeKernelSupport() async -> Bool
    func installDuoduo() async throws -> String
}

struct LiveRuntimeEnvironment: RuntimeEnvironmentProviding {
    var isDuoduoInstalled: Bool { NodeRuntime.isDuoduoInstalled }
    var hasBundledNode: Bool { NodeRuntime.hasBundledNode }
    var hasSystemNode: Bool { NodeRuntime.hasSystemNode }
    var supportsNativeKernel: Bool { NodeRuntime.supportsNativeKernelHost }

    func detectNativeKernelSupport() async -> Bool {
        await NodeRuntime.detectNativeKernelSupport()
    }

    func installDuoduo() async throws -> String {
        try await NodeRuntime.installDuoduo()
    }
}

extension DaemonService: DaemonServicing {}
extension ChannelService: ChannelServicing {}
extension DashboardRPCService: DashboardRPCServicing {}
extension SessionService: SessionServicing {}
extension VersionService: VersionServicing {}
extension UpgradeService: UpgradeServicing {}
extension SkillService: SkillServicing {}
