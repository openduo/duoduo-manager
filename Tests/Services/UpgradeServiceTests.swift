import Foundation
import XCTest
@testable import DuoduoManager

final class UpgradeServiceTests: XCTestCase {
    func testDaemonUpgradeFallsBackToNpmInstallWhenCliUpgradeFails() async throws {
        let recorder = CommandRecorder(results: [
            .failure(ShellError.executionFailed("unknown command upgrade", exitCode: 1)),
            .success("npm upgraded\n")
        ])
        let restarts = RestartRecorder()
        let service = UpgradeService(runCommand: recorder.runner)

        let output = try await service.upgradeAll(
            daemonInstalledVersion: "0.2.5",
            channels: [],
            latestVersions: ["daemon": "0.4.6"],
            restartDaemon: restarts.handler,
            stopChannel: { _ in "" },
            syncChannel: { _ in "" },
            startChannel: { _ in "" },
            refreshSkills: { "" }
        )

        XCTAssertEqual(output, L10n.Upgrade.updated("duoduo 0.2.5 → 0.4.6"))
        XCTAssertEqual(recorder.commands.map(\.executable), ["duoduo", "npm"])
        XCTAssertEqual(recorder.commands.map(\.arguments), [
            ["upgrade"],
            ["install", "-g", "@openduo/duoduo"]
        ])
        // `npm install` reloads nothing, so the fallback always restarts —
        // matching `duoduo upgrade`, which restarts unconditionally (a
        // stopped daemon gets started by the restart command itself).
        XCTAssertEqual(restarts.calls, ["0.4.6"])
    }

    func testNpmFallbackRestartFailureIsNonFatal() async throws {
        let recorder = CommandRecorder(results: [
            .failure(ShellError.executionFailed("unknown command upgrade", exitCode: 1)),
            .success("npm upgraded\n")
        ])
        let service = UpgradeService(runCommand: recorder.runner)

        let output = try await service.upgradeAll(
            daemonInstalledVersion: "0.2.5",
            channels: [],
            latestVersions: ["daemon": "0.4.6"],
            restartDaemon: { _ in
                throw ShellError.executionFailed("rpc_shutdown_failed\nnoise", exitCode: 1)
            },
            stopChannel: { _ in "" },
            syncChannel: { _ in "" },
            startChannel: { _ in "" },
            refreshSkills: { "" }
        )

        // The package did update; the failed restart becomes a summary note
        // instead of failing the whole upgrade — mirrors the CLI's own
        // "installed but restart failed" warning.
        XCTAssertEqual(
            output,
            L10n.Upgrade.updated("duoduo 0.2.5 → 0.4.6") + " "
                + L10n.Upgrade.daemonRestartFailed("rpc_shutdown_failed")
        )
    }

    func testNpmFallbackRestartReportsProgress() async throws {
        let recorder = CommandRecorder(results: [
            .failure(ShellError.executionFailed("unknown command upgrade", exitCode: 1)),
            .success("npm upgraded\n")
        ])
        let service = UpgradeService(runCommand: recorder.runner)
        let progress = ProgressRecorder()

        _ = try await service.upgradeAll(
            daemonInstalledVersion: "0.2.5",
            channels: [],
            latestVersions: ["daemon": "0.4.6"],
            restartDaemon: { _ in "restarted\n" },
            stopChannel: { _ in "" },
            syncChannel: { _ in "" },
            startChannel: { _ in "" },
            refreshSkills: { "" },
            onProgress: { message, target in
                progress.record(message, target)
            }
        )

        XCTAssertEqual(progress.messages, [
            L10n.Upgrade.updatingDaemon(from: "0.2.5", to: "0.4.6"),
            L10n.Upgrade.restartingDaemon,
            L10n.Upgrade.refreshingSkills
        ])
        XCTAssertEqual(progress.targets, [.daemon, .daemon, .skills])
    }

    func testDaemonUpgradeUsesCliUpgradeWhenAvailable() async throws {
        let recorder = CommandRecorder(results: [
            .success("cli upgraded\n")
        ])
        let service = UpgradeService(runCommand: recorder.runner)

        let output = try await service.upgradeAll(
            daemonInstalledVersion: "0.4.5",
            channels: [],
            latestVersions: ["daemon": "0.4.6"],
            stopChannel: { _ in "" },
            syncChannel: { _ in "" },
            startChannel: { _ in "" },
            refreshSkills: { "" }
        )

        XCTAssertEqual(output, L10n.Upgrade.updated("duoduo 0.4.5 → 0.4.6"))
        XCTAssertEqual(recorder.commands.map(\.executable), ["duoduo"])
        XCTAssertEqual(recorder.commands.map(\.arguments), [["upgrade"]])
    }

    func testDaemonUpgradeDoesNotRestartDaemonSecondTime() async throws {
        // Regression guard for #13: `duoduo upgrade` already restarts the
        // daemon internally, so Manager must not call restart again (it would
        // kill any in-flight turn a second time, without a reason).
        let recorder = CommandRecorder(results: [.success("cli upgraded\n")])
        let restarts = RestartRecorder()
        let service = UpgradeService(runCommand: recorder.runner)

        _ = try await service.upgradeAll(
            daemonInstalledVersion: "0.4.5",
            channels: [],
            latestVersions: ["daemon": "0.4.6"],
            restartDaemon: restarts.handler,
            stopChannel: { _ in "" },
            syncChannel: { _ in "" },
            startChannel: { _ in "" },
            refreshSkills: { "" }
        )

        // Only the `duoduo upgrade` command — no `daemon restart` on top of
        // the one the CLI already performed internally.
        XCTAssertEqual(recorder.commands.map(\.executable), ["duoduo"])
        XCTAssertEqual(recorder.commands.map(\.arguments), [["upgrade"]])
        XCTAssertEqual(restarts.calls, [])
    }

    func testSkillsRefreshRunsWhenDaemonUpdates() async throws {
        let recorder = CommandRecorder(results: [.success("cli upgraded\n")])
        let service = UpgradeService(runCommand: recorder.runner)
        let skillsRecorder = CallRecorder()

        let output = try await service.upgradeAll(
            daemonInstalledVersion: "0.4.5",
            channels: [],
            latestVersions: ["daemon": "0.4.6"],
            stopChannel: { _ in "" },
            syncChannel: { _ in "" },
            startChannel: { _ in "" },
            refreshSkills: {
                skillsRecorder.record()
                return "[skills] refreshed\n"
            }
        )

        XCTAssertEqual(skillsRecorder.count, 1)
        XCTAssertEqual(output, L10n.Upgrade.updated("duoduo 0.4.5 → 0.4.6"))
    }

    func testSkillsRefreshSkippedWhenDaemonUpToDate() async throws {
        let recorder = CommandRecorder(results: [.success("channel synced\n")])
        let service = UpgradeService(runCommand: recorder.runner)
        let skillsRecorder = CallRecorder()

        let channel = ChannelInfo(type: "feishu", version: "0.1.0", isRunning: false)
        let output = try await service.upgradeAll(
            daemonInstalledVersion: "0.4.6",
            channels: [channel],
            latestVersions: ["daemon": "0.4.6", "feishu": "0.2.0"],
            stopChannel: { _ in "" },
            syncChannel: { _ in "channel synced\n" },
            startChannel: { _ in "" },
            refreshSkills: {
                skillsRecorder.record()
                return "[skills] refreshed\n"
            }
        )

        // Daemon was already current, so skills must NOT refresh.
        XCTAssertEqual(skillsRecorder.count, 0)
        XCTAssertEqual(output, L10n.Upgrade.updated("\(channel.displayName) 0.1.0 → 0.2.0"))
    }

    func testSkillsRefreshFailureDoesNotAbort() async throws {
        struct Boom: LocalizedError {
            var errorDescription: String? { "boom" }
        }
        let recorder = CommandRecorder(results: [.success("cli upgraded\n")])
        let service = UpgradeService(runCommand: recorder.runner)

        let output = try await service.upgradeAll(
            daemonInstalledVersion: "0.4.5",
            channels: [],
            latestVersions: ["daemon": "0.4.6"],
            stopChannel: { _ in "" },
            syncChannel: { _ in "" },
            startChannel: { _ in "" },
            refreshSkills: { throw Boom() }
        )

        // Throwing refreshSkills is swallowed; daemon upgrade result survives
        // with a non-fatal note so the operator can see the skill miss.
        XCTAssertEqual(
            output,
            L10n.Upgrade.updated("duoduo 0.4.5 → 0.4.6") + " " + L10n.Upgrade.skillsFailed
        )
    }

    func testUpgradeReportsProgressAndStopsChannelsBeforeDaemon() async throws {
        let recorder = CommandRecorder(results: [.success("cli upgraded\n")])
        let service = UpgradeService(runCommand: recorder.runner)
        let progress = ProgressRecorder()
        let channel = ChannelInfo(type: "feishu", version: "0.1.0", isRunning: true, pid: "22")

        let output = try await service.upgradeAll(
            daemonInstalledVersion: "0.4.5",
            channels: [channel],
            latestVersions: ["daemon": "0.4.6", "feishu": "0.2.0"],
            restartDaemon: { _ in "restarted\n" },
            stopChannel: { _ in "stopped" },
            syncChannel: { _ in "synced" },
            startChannel: { _ in "started" },
            refreshSkills: { "skills" },
            onProgress: { message, target in
                progress.record(message, target)
            }
        )

        XCTAssertEqual(progress.messages, [
            L10n.Upgrade.stoppingChannel(channel.displayName),
            L10n.Upgrade.updatingDaemon(from: "0.4.5", to: "0.4.6"),
            L10n.Upgrade.updatingChannel(channel.displayName, from: "0.1.0", to: "0.2.0"),
            L10n.Upgrade.startingChannel(channel.displayName),
            L10n.Upgrade.refreshingSkills
        ])
        XCTAssertEqual(progress.targets, [
            .channel("feishu"),
            .daemon,
            .channel("feishu"),
            .channel("feishu"),
            .skills
        ])
        XCTAssertEqual(
            output,
            L10n.Upgrade.updated("duoduo 0.4.5 → 0.4.6, \(channel.displayName) 0.1.0 → 0.2.0")
        )
    }

    func testUpgradeFailureKeepsTheStepInTheError() async throws {
        struct Boom: LocalizedError {
            var errorDescription: String? { "npm 404\nmore noise" }
        }
        let recorder = CommandRecorder(results: [
            .failure(Boom()),
            .failure(Boom())
        ])
        let service = UpgradeService(runCommand: recorder.runner)

        do {
            _ = try await service.upgradeAll(
                daemonInstalledVersion: "0.4.5",
                channels: [],
                latestVersions: ["daemon": "0.4.6"],
                stopChannel: { _ in "" },
                syncChannel: { _ in "" },
                startChannel: { _ in "" },
                refreshSkills: { "" }
            )
            XCTFail("expected throw")
        } catch let error as UpgradeStepError {
            XCTAssertEqual(error.step, L10n.Upgrade.updatingDaemon(from: "0.4.5", to: "0.4.6"))
            XCTAssertEqual(error.reason, "npm 404")
            XCTAssertEqual(
                error.localizedDescription,
                L10n.Upgrade.failedDuring(error.step, "npm 404")
            )
        }
    }

    func testShortReasonTakesFirstLineAndTruncates() {
        let error = ShellError.executionFailed("first line\nsecond line", exitCode: 1)
        XCTAssertEqual(UpgradeService.shortReason(error), "first line")
    }

    func testPreV080UpgradeToV091StepsThroughV090AndBootsOnce() async throws {
        let recorder = CommandRecorder(results: [
            .failure(ShellError.executionFailed("unknown command upgrade", exitCode: 1)),
            .success("npm installed 0.9.0\n"),
            .success("cli upgraded to 0.9.1\n")
        ])
        let restarts = RestartRecorder()
        let progress = ProgressRecorder()
        let service = UpgradeService(healthPollInterval: .zero, maxHealthPollAttempts: 3, runCommand: recorder.runner)

        let output = try await service.upgradeAll(
            daemonInstalledVersion: "0.6.0",
            channels: [],
            latestVersions: ["daemon": "0.9.1"],
            restartDaemon: restarts.handler,
            checkDaemonStatus: {
                DaemonStatus(isRunning: true, version: "0.9.0", output: "healthy: yes\npid_alive: yes")
            },
            stopChannel: { _ in "" },
            syncChannel: { _ in "" },
            startChannel: { _ in "" },
            refreshSkills: { "" },
            onProgress: { message, target in
                progress.record(message, target)
            }
        )

        XCTAssertEqual(output, L10n.Upgrade.updated("duoduo 0.6.0 → 0.9.1"))
        XCTAssertEqual(recorder.commands.map(\.executable), ["duoduo", "npm", "duoduo"])
        XCTAssertEqual(recorder.commands.map(\.arguments), [
            ["upgrade", "0.9.0"],
            ["install", "-g", "@openduo/duoduo@0.9.0"],
            ["upgrade"]
        ])
        XCTAssertEqual(restarts.calls, ["0.9.0"])
        XCTAssertEqual(progress.messages, [
            L10n.Upgrade.updatingDaemon(from: "0.6.0", to: "0.9.0"),
            L10n.Upgrade.restartingDaemon,
            L10n.Upgrade.updatingDaemon(from: "0.9.0", to: "0.9.1"),
            L10n.Upgrade.refreshingSkills
        ])
    }

    func testPreV080CliBridgePollsBootingDaemonWithoutSecondKickstart() async throws {
        let recorder = CommandRecorder(results: [
            .success("cli upgraded to 0.9.0 (kickstarted)\n"),
            .success("cli upgraded to 0.9.1\n")
        ])
        let restarts = RestartRecorder()
        let statuses = StatusSequence([
            // Poll 1: 0.9.0 process is alive and running boot migrations, /healthz not ready yet
            DaemonStatus(isRunning: true, version: "0.9.0", output: "healthy: no\npid_alive: yes"),
            // Poll 2: migrations finished, /healthz is healthy
            DaemonStatus(isRunning: true, version: "0.9.0", output: "healthy: yes\npid_alive: yes")
        ])
        let service = UpgradeService(healthPollInterval: .zero, maxHealthPollAttempts: 3, runCommand: recorder.runner)

        let output = try await service.upgradeAll(
            daemonInstalledVersion: "0.6.0",
            channels: [],
            latestVersions: ["daemon": "0.9.1"],
            restartDaemon: restarts.handler,
            checkDaemonStatus: statuses.next,
            stopChannel: { _ in "" },
            syncChannel: { _ in "" },
            startChannel: { _ in "" },
            refreshSkills: { "" },
            onProgress: { _, _ in }
        )

        XCTAssertEqual(output, L10n.Upgrade.updated("duoduo 0.6.0 → 0.9.1"))
        // Must NOT fire `daemon restart` on top of `duoduo upgrade 0.9.0`'s kickstart.
        XCTAssertEqual(restarts.calls, [])
        XCTAssertEqual(statuses.callCount, 2)
    }

    func testPreV080CliBridgeStartsStoppedDaemonOnceAndWaitsForHealth() async throws {
        let recorder = CommandRecorder(results: [
            .success("cli upgraded to 0.9.0 (daemon was stopped)\n"),
            .success("cli upgraded to 0.9.1\n")
        ])
        let restarts = RestartRecorder()
        let statuses = StatusSequence([
            DaemonStatus(isRunning: false, version: "0.9.0", output: "healthy: no\npid_alive: no"),
            DaemonStatus(isRunning: true, version: "0.9.0", output: "healthy: yes\npid_alive: yes")
        ])
        let service = UpgradeService(healthPollInterval: .zero, maxHealthPollAttempts: 3, runCommand: recorder.runner)

        _ = try await service.upgradeAll(
            daemonInstalledVersion: "0.7.1",
            channels: [],
            latestVersions: ["daemon": "0.9.1"],
            restartDaemon: restarts.handler,
            checkDaemonStatus: statuses.next,
            stopChannel: { _ in "" },
            syncChannel: { _ in "" },
            startChannel: { _ in "" },
            refreshSkills: { "" },
            onProgress: { _, _ in }
        )

        XCTAssertEqual(restarts.calls, ["0.9.0"])
    }

    func testPreV080UpgradeAbortsBeforeV091AndRestartsStoppedChannelsWhenV090NeverBecomesHealthy() async {
        let recorder = CommandRecorder(results: [
            .success("cli upgraded to 0.9.0\n")
        ])
        let service = UpgradeService(healthPollInterval: .zero, maxHealthPollAttempts: 2, runCommand: recorder.runner)
        let channelStarts = CallRecorder()
        let channel = ChannelInfo(type: "feishu", version: "0.8.0", isRunning: true, pid: "99")

        do {
            _ = try await service.upgradeAll(
                daemonInstalledVersion: "0.7.1",
                channels: [channel],
                latestVersions: ["daemon": "0.9.1", "feishu": "0.9.1"],
                restartDaemon: { _ in "restarted\n" },
                checkDaemonStatus: {
                    DaemonStatus(isRunning: true, version: "0.9.0", output: "healthy: no\npid_alive: yes")
                },
                stopChannel: { _ in "stopped" },
                syncChannel: { _ in "" },
                startChannel: { _ in
                    channelStarts.record()
                    return "recovered"
                },
                refreshSkills: { "" },
                onProgress: { _, _ in }
            )
            XCTFail("expected throw before installing 0.9.1")
        } catch let error as UpgradeStepError {
            XCTAssertEqual(error.step, L10n.Upgrade.restartingDaemon)
            XCTAssertEqual(error.reason, L10n.Onboard.errDaemonNotHealthy)
            XCTAssertEqual(recorder.commands.map(\.arguments), [["upgrade", "0.9.0"]])
            XCTAssertEqual(channelStarts.count, 1)
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testV080AndNewerUpgradeDirectlyToV091WithoutBridge() async throws {
        let recorder = CommandRecorder(results: [
            .success("cli upgraded to 0.9.1\n")
        ])
        let restarts = RestartRecorder()
        let service = UpgradeService(runCommand: recorder.runner)

        let output = try await service.upgradeAll(
            daemonInstalledVersion: "0.8.0",
            channels: [],
            latestVersions: ["daemon": "0.9.1"],
            restartDaemon: restarts.handler,
            stopChannel: { _ in "" },
            syncChannel: { _ in "" },
            startChannel: { _ in "" },
            refreshSkills: { "" }
        )

        XCTAssertEqual(output, L10n.Upgrade.updated("duoduo 0.8.0 → 0.9.1"))
        XCTAssertEqual(recorder.commands.map(\.arguments), [["upgrade"]])
        XCTAssertEqual(restarts.calls, [])
    }

    func testUpgradeFromV091ToV0100RestartsOnceWithNewCli() async throws {
        let recorder = CommandRecorder(results: [
            .success("cli upgraded to 0.10.0\n")
        ])
        let restarts = RestartRecorder()
        let service = UpgradeService(runCommand: recorder.runner)

        let output = try await service.upgradeAll(
            daemonInstalledVersion: "0.9.1",
            channels: [],
            latestVersions: ["daemon": "0.10.0"],
            restartDaemon: restarts.handler,
            stopChannel: { _ in "" },
            syncChannel: { _ in "" },
            startChannel: { _ in "" },
            refreshSkills: { "" }
        )

        XCTAssertEqual(output, L10n.Upgrade.updated("duoduo 0.9.1 → 0.10.0"))
        XCTAssertEqual(recorder.commands.map(\.arguments), [["upgrade"]])
        XCTAssertEqual(restarts.calls, ["0.10.0"])
    }

    func testUpgradeFromV091ToV0100ViaNpmFallbackRestartsOnlyOnce() async throws {
        let recorder = CommandRecorder(results: [
            .failure(ShellError.executionFailed("cli failed", exitCode: 1)),
            .success("npm upgraded to 0.10.0\n")
        ])
        let restarts = RestartRecorder()
        let service = UpgradeService(runCommand: recorder.runner)

        let output = try await service.upgradeAll(
            daemonInstalledVersion: "0.9.1",
            channels: [],
            latestVersions: ["daemon": "0.10.0"],
            restartDaemon: restarts.handler,
            stopChannel: { _ in "" },
            syncChannel: { _ in "" },
            startChannel: { _ in "" },
            refreshSkills: { "" }
        )

        XCTAssertEqual(output, L10n.Upgrade.updated("duoduo 0.9.1 → 0.10.0"))
        XCTAssertEqual(recorder.commands.map(\.executable), ["duoduo", "npm"])
        XCTAssertEqual(restarts.calls, ["0.10.0"])
    }

    func testUpgradeFromPreV080ToV0100BridgesV090ThenRestartsOnceForNativeKernel() async throws {
        let recorder = CommandRecorder(results: [
            .success("cli upgraded to 0.9.0\n"),
            .success("cli upgraded to 0.10.0\n")
        ])
        let restarts = RestartRecorder()
        let service = UpgradeService(healthPollInterval: .zero, maxHealthPollAttempts: 2, runCommand: recorder.runner)

        let output = try await service.upgradeAll(
            daemonInstalledVersion: "0.6.0",
            channels: [],
            latestVersions: ["daemon": "0.10.0"],
            restartDaemon: restarts.handler,
            checkDaemonStatus: {
                DaemonStatus(isRunning: true, version: "0.9.0", output: "healthy: yes\npid_alive: yes")
            },
            stopChannel: { _ in "" },
            syncChannel: { _ in "" },
            startChannel: { _ in "" },
            refreshSkills: { "" },
            onProgress: { _, _ in }
        )

        XCTAssertEqual(output, L10n.Upgrade.updated("duoduo 0.6.0 → 0.10.0"))
        XCTAssertEqual(recorder.commands.map(\.arguments), [["upgrade", "0.9.0"], ["upgrade"]])
        XCTAssertEqual(restarts.calls, ["0.10.0"])
    }

    func testUpgradeCapsAtV091WhenNativeKernelUnsupported() async throws {
        let recorder = CommandRecorder(results: [
            .success("cli upgraded to 0.9.1\n")
        ])
        let restarts = RestartRecorder()
        let syncedPackages = StringRecorder()
        let service = UpgradeService(runCommand: recorder.runner)
        let feishu = ChannelInfo(type: "feishu", version: "0.8.10", isRunning: false)

        let output = try await service.upgradeAll(
            daemonInstalledVersion: "0.8.10",
            channels: [feishu],
            latestVersions: ["daemon": "0.10.0", "feishu": "0.10.0"],
            supportsNativeKernel: false,
            restartDaemon: restarts.handler,
            stopChannel: { _ in "" },
            syncChannel: { pkg in
                syncedPackages.record(pkg)
                return "synced"
            },
            startChannel: { _ in "" },
            refreshSkills: { "" }
        )

        XCTAssertEqual(output, L10n.Upgrade.updated("duoduo 0.8.10 → 0.9.1, \(feishu.displayName) 0.8.10 → 0.9.1"))
        XCTAssertEqual(recorder.commands.map(\.arguments), [["upgrade", "0.9.1"]])
        XCTAssertEqual(syncedPackages.values, ["@openduo/channel-feishu@0.9.1"])
        XCTAssertEqual(restarts.calls, [])
    }

    func testUpgradeSkipsV091ToV0100WhenNativeKernelUnsupported() async throws {
        let recorder = CommandRecorder(results: [])
        let service = UpgradeService(runCommand: recorder.runner)
        let feishu = ChannelInfo(type: "feishu", version: "0.9.1", isRunning: false)

        let output = try await service.upgradeAll(
            daemonInstalledVersion: "0.9.1",
            channels: [feishu],
            latestVersions: ["daemon": "0.10.0", "feishu": "0.10.0"],
            supportsNativeKernel: false,
            stopChannel: { _ in "" },
            syncChannel: { _ in "" },
            startChannel: { _ in "" },
            refreshSkills: { "" }
        )

        XCTAssertEqual(output, "")
        XCTAssertTrue(recorder.commands.isEmpty)
    }

    func testUpgradeWithinV010SeriesDoesNotTriggerExtraRestart() async throws {
        let recorder = CommandRecorder(results: [
            .success("cli upgraded to 0.10.1\n")
        ])
        let restarts = RestartRecorder()
        let service = UpgradeService(runCommand: recorder.runner)

        let output = try await service.upgradeAll(
            daemonInstalledVersion: "0.10.0",
            channels: [],
            latestVersions: ["daemon": "0.10.1"],
            restartDaemon: restarts.handler,
            stopChannel: { _ in "" },
            syncChannel: { _ in "" },
            startChannel: { _ in "" },
            refreshSkills: { "" }
        )

        XCTAssertEqual(output, L10n.Upgrade.updated("duoduo 0.10.0 → 0.10.1"))
        XCTAssertEqual(recorder.commands.map(\.arguments), [["upgrade"]])
        XCTAssertEqual(restarts.calls, [])
    }
}

private final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [(String, UpgradeTarget?)] = []

    var messages: [String] {
        lock.withLock { recorded.map(\.0) }
    }

    var targets: [UpgradeTarget?] {
        lock.withLock { recorded.map(\.1) }
    }

    func record(_ message: String, _ target: UpgradeTarget?) {
        lock.withLock { recorded.append((message, target)) }
    }
}

private extension UpgradeService {
    func upgradeAll(
        daemonInstalledVersion: String,
        channels: [ChannelInfo],
        latestVersions: [String: String],
        supportsNativeKernel: Bool = true,
        restartDaemon: @escaping (String?) async throws -> String = { _ in "" },
        stopChannel: @escaping (String) async throws -> String,
        syncChannel: @escaping (String) async throws -> String,
        startChannel: @escaping (String) async throws -> String,
        refreshSkills: @escaping () async throws -> String
    ) async throws -> String {
        try await upgradeAll(
            daemonInstalledVersion: daemonInstalledVersion,
            channels: channels,
            latestVersions: latestVersions,
            supportsNativeKernel: supportsNativeKernel,
            restartDaemon: restartDaemon,
            stopChannel: stopChannel,
            syncChannel: syncChannel,
            startChannel: startChannel,
            refreshSkills: refreshSkills,
            onProgress: { _, _ in }
        )
    }
}

private final class StringRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []

    var values: [String] {
        lock.withLock { recorded }
    }

    func record(_ value: String) {
        lock.withLock { recorded.append(value) }
    }
}

private final class RestartRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recordedVersions: [String?] = []

    var calls: [String?] {
        lock.withLock { recordedVersions }
    }

    var handler: (String?) async throws -> String {
        { version in
            self.lock.withLock { self.recordedVersions.append(version) }
            return "restarted\n"
        }
    }
}

private final class CommandRecorder: @unchecked Sendable {
    struct Command {
        let executable: String
        let arguments: [String]
    }

    enum Result {
        case success(String)
        case failure(Error)
    }

    private let lock = NSLock()
    private var pendingResults: [Result]
    private var recordedCommands: [Command] = []

    init(results: [Result]) {
        pendingResults = results
    }

    var commands: [Command] {
        lock.withLock { recordedCommands }
    }

    var runner: @Sendable (String, [String], [String: String]) async throws -> String {
        { executable, arguments, environment in
            try await self.run(executable, arguments, environment)
        }
    }

    func run(
        _ executable: String,
        _ arguments: [String],
        _ environment: [String: String]
    ) async throws -> String {
        let result = lock.withLock {
            recordedCommands.append(Command(executable: executable, arguments: arguments))
            return pendingResults.removeFirst()
        }

        switch result {
        case .success(let output):
            return output
        case .failure(let error):
            throw error
        }
    }
}

private final class CallRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recordedCount = 0

    var count: Int {
        lock.withLock { recordedCount }
    }

    func record() {
        lock.withLock {
            recordedCount += 1
        }
    }
}

private final class StatusSequence: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [DaemonStatus]
    private(set) var callCount = 0

    init(_ items: [DaemonStatus]) {
        self.items = items
    }

    func next() -> DaemonStatus {
        lock.withLock {
            callCount += 1
            if items.count > 1 {
                return items.removeFirst()
            }
            return items.first ?? .empty
        }
    }
}
