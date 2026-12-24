import Foundation

enum UpgradeTarget: Equatable, Sendable {
    case daemon
    case channel(String)
    case skills
}

struct UpgradeStepError: LocalizedError {
    let step: String
    let reason: String

    var errorDescription: String? {
        L10n.Upgrade.failedDuring(step, reason)
    }
}

struct UpgradeService: Sendable {
    private let versionService = VersionService()
    private let healthPollInterval: Duration
    private let maxHealthPollAttempts: Int
    private let runCommand: @Sendable (
        _ executable: String,
        _ arguments: [String],
        _ environment: [String: String]
    ) async throws -> String

    init(
        healthPollInterval: Duration = .milliseconds(500),
        maxHealthPollAttempts: Int = 30,
        runCommand: @escaping @Sendable (
            _ executable: String,
            _ arguments: [String],
            _ environment: [String: String]
        ) async throws -> String = { executable, arguments, environment in
            try await ShellService.run(
                executable,
                arguments: arguments,
                environment: environment
            )
        }
    ) {
        self.healthPollInterval = healthPollInterval
        self.maxHealthPollAttempts = max(1, maxHealthPollAttempts)
        self.runCommand = runCommand
    }

    func checkVersions() async throws -> [PackageVersion] {
        let installed = try await versionService.getInstalledVersion("@openduo/duoduo")
        let latest = try await versionService.getNpmLatestVersion("@openduo/duoduo")
        return [PackageVersion(
            name: "@openduo/duoduo",
            installedVersion: installed,
            latestVersion: latest,
            needsUpdate: installed != latest && installed != nil
        )]
    }

    /// `duoduo upgrade` reinstalls the package and restarts the daemon
    /// itself. The npm fallback only exists for CLIs too old to have the
    /// command — it updates the package but leaves any running daemon on
    /// the old code, so the caller must restart it (see `upgradeAll`).
    /// Pass `pinnedVersion` (e.g. `"0.9.0"`) to install an exact intermediate
    /// release instead of `latest`.
    private func upgradeDaemon(pinnedVersion: String? = nil) async throws -> (output: String, usedNpmFallback: Bool) {
        var upgradeArgs = ["upgrade"]
        let npmSpec: String
        if let pinnedVersion, !pinnedVersion.isEmpty {
            upgradeArgs.append(pinnedVersion)
            npmSpec = "@openduo/duoduo@\(pinnedVersion)"
        } else {
            npmSpec = "@openduo/duoduo"
        }

        do {
            let output = try await runCommand("duoduo", upgradeArgs, NodeRuntime.environment)
            return (output, false)
        } catch {
            let output = try await runCommand(
                "npm",
                ["install", "-g", npmSpec],
                NodeRuntime.environment
            )
            return (output, true)
        }
    }

    /// Update only components that have newer versions available.
    func upgradeAll(
        daemonInstalledVersion: String,
        channels: [ChannelInfo],
        latestVersions: [String: String],
        supportsNativeKernel: Bool = true,
        restartDaemon: (String?) async throws -> String,
        checkDaemonStatus: () async throws -> DaemonStatus = {
            DaemonStatus(isRunning: true, output: "healthy: yes")
        },
        stopChannel: (String) async throws -> String,
        syncChannel: (String) async throws -> String,
        startChannel: (String) async throws -> String,
        refreshSkills: () async throws -> String,
        onProgress: @escaping @Sendable (String, UpgradeTarget?) async -> Void
    ) async throws -> String {
        let effectiveDaemonLatest: String? = latestVersions["daemon"].map {
            DuoduoCompat.effectiveLatestVersion(
                rawLatest: $0,
                supportsNativeKernel: supportsNativeKernel
            )
        }
        let daemonNeedsUpdate: Bool = {
            guard let latest = effectiveDaemonLatest, !latest.isEmpty, !daemonInstalledVersion.isEmpty
            else { return false }
            return DuoduoCompat.isStrictlyOlder(daemonInstalledVersion, than: latest)
        }()

        let effectiveChannelTargets: [(channel: ChannelInfo, targetVersion: String)] = channels.compactMap { ch in
            guard let rawLatest = latestVersions[ch.type], !rawLatest.isEmpty, !ch.version.isEmpty
            else { return nil }
            let pkg = ChannelRegistry.entry(for: ch.type, feishuConfig: FeishuConfig())?.packageName
                ?? "@openduo/channel-\(ch.type)"
            let target = DuoduoCompat.effectiveLatestVersion(
                forPackage: pkg,
                rawLatest: rawLatest,
                supportsNativeKernel: supportsNativeKernel
            )
            guard DuoduoCompat.isStrictlyOlder(ch.version, than: target) else { return nil }
            return (ch, target)
        }
        let channelsToUpdate = effectiveChannelTargets.map(\.channel)

        guard daemonNeedsUpdate || !channelsToUpdate.isEmpty else { return "" }

        var completed: [String] = []
        var notes: [String] = []
        var stoppedChannelTypes: [String] = []

        do {
            for ch in channelsToUpdate where ch.isRunning {
                try await runStep(
                    L10n.Upgrade.stoppingChannel(ch.displayName),
                    target: .channel(ch.type),
                    onProgress: onProgress
                ) {
                    _ = try await stopChannel(ch.type)
                }
                stoppedChannelTypes.append(ch.type)
            }

            if daemonNeedsUpdate, let latest = effectiveDaemonLatest {
                var currentDaemonVersion = daemonInstalledVersion

                // v0.9.1 dropped one-shot boot migrations for installs < 0.8.0.
                // Step through 0.9.0 and confirm it reaches a healthy state
                // before continuing to 0.9.1+. Note that `duoduo upgrade 0.9.0`
                // on macOS already kickstarts a running/loaded LaunchAgent
                // asynchronously, so we only invoke `restartDaemon` when npm
                // fallback ran or `daemon status` reports no process alive —
                // never firing a second kickstart against a booting 0.9.0.
                if DuoduoCompat.requiresV090BridgeUpgrade(installed: currentDaemonVersion, target: latest) {
                    let bridge = DuoduoCompat.bridgeVersionForPreV080Upgrade
                    var bridgeUsedNpmFallback = false
                    try await runStep(
                        L10n.Upgrade.updatingDaemon(from: currentDaemonVersion, to: bridge),
                        target: .daemon,
                        onProgress: onProgress
                    ) {
                        let result = try await upgradeDaemon(pinnedVersion: bridge)
                        bridgeUsedNpmFallback = result.usedNpmFallback
                    }
                    try await runStep(
                        L10n.Upgrade.restartingDaemon,
                        target: .daemon,
                        onProgress: onProgress
                    ) {
                        try await ensureBridgeDaemonHealthy(
                            expectedVersion: bridge,
                            usedNpmFallback: bridgeUsedNpmFallback,
                            restartDaemon: restartDaemon,
                            checkDaemonStatus: checkDaemonStatus
                        )
                    }
                    currentDaemonVersion = bridge
                }

                // On Intel/Rosetta hosts, pin explicitly to the capped version
                // (e.g. `0.9.1`) so `duoduo upgrade` never pulls `0.10.0+`.
                let pinnedTarget: String? = supportsNativeKernel ? nil : latest
                let needsNativeKernelRestart = DuoduoCompat.requiresPostUpgradeRestartForNativeKernel(
                    installed: currentDaemonVersion,
                    target: latest
                )

                var usedNpmFallback = false
                try await runStep(
                    L10n.Upgrade.updatingDaemon(from: currentDaemonVersion, to: latest),
                    target: .daemon,
                    onProgress: onProgress
                ) {
                    let result = try await upgradeDaemon(pinnedVersion: pinnedTarget)
                    usedNpmFallback = result.usedNpmFallback
                }
                completed.append("duoduo \(daemonInstalledVersion) → \(latest)")

                // Restart once with the newly installed CLI when either:
                // 1) npm fallback ran (it does not reload the daemon), or
                // 2) we crossed from < 0.10.0 into 0.10.0+ — when a 0.9.x CLI
                //    runs `duoduo upgrade`, launchd stays on Node until
                //    `duoduo daemon restart` is run once with the 0.10.0+ CLI
                //    so launchd starts the native Rust kernel directly.
                if usedNpmFallback || needsNativeKernelRestart {
                    await onProgress(L10n.Upgrade.restartingDaemon, .daemon)
                    do {
                        _ = try await restartDaemon(latest)
                    } catch {
                        // The package did update; a failed restart is surfaced as
                        // a note (mirroring the CLI's own upgrade warning) rather
                        // than failing the whole upgrade.
                        notes.append(L10n.Upgrade.daemonRestartFailed(Self.shortReason(error)))
                    }
                }
            }

            for (ch, latest) in effectiveChannelTargets {
                let pkg = ChannelRegistry.entry(for: ch.type, feishuConfig: FeishuConfig())?.packageName
                    ?? "@openduo/channel-\(ch.type)"
                let syncSpec = DuoduoCompat.effectiveInstallPackageSpec(pkg, supportsNativeKernel: supportsNativeKernel)
                try await runStep(
                    L10n.Upgrade.updatingChannel(ch.displayName, from: ch.version, to: latest),
                    target: .channel(ch.type),
                    onProgress: onProgress
                ) {
                    _ = try await syncChannel(syncSpec)
                }
                completed.append("\(ch.displayName) \(ch.version) → \(latest)")
                if ch.isRunning {
                    try await runStep(
                        L10n.Upgrade.startingChannel(ch.displayName),
                        target: .channel(ch.type),
                        onProgress: onProgress
                    ) {
                        _ = try await startChannel(ch.type)
                    }
                    stoppedChannelTypes.removeAll { $0 == ch.type }
                }
            }
        } catch {
            // Best-effort recovery: if an upgrade step aborted after stopping
            // live channels, bring them back up rather than leaving them dead.
            for channelType in stoppedChannelTypes {
                _ = try? await startChannel(channelType)
            }
            throw error
        }

        var summary = L10n.Upgrade.updated(completed.joined(separator: ", "))
        if daemonNeedsUpdate {
            await onProgress(L10n.Upgrade.refreshingSkills, .skills)
            do {
                _ = try await refreshSkills()
            } catch {
                notes.append(L10n.Upgrade.skillsFailed)
            }
        }
        for note in notes {
            summary += " \(note)"
        }

        return summary
    }

    private func ensureBridgeDaemonHealthy(
        expectedVersion: String,
        usedNpmFallback: Bool,
        restartDaemon: (String?) async throws -> String,
        checkDaemonStatus: () async throws -> DaemonStatus
    ) async throws {
        var didTriggerRestart = false
        if usedNpmFallback {
            _ = try await restartDaemon(expectedVersion)
            didTriggerRestart = true
        }

        for attempt in 0..<maxHealthPollAttempts {
            let status = try await checkDaemonStatus()
            let versionMatches = status.version.isEmpty || status.version == expectedVersion
            if status.isEndpointHealthy && versionMatches {
                return
            }
            if !didTriggerRestart && !status.isRunning {
                _ = try await restartDaemon(expectedVersion)
                didTriggerRestart = true
                continue
            }
            if attempt + 1 < maxHealthPollAttempts {
                try await Task.sleep(for: healthPollInterval)
            }
        }

        throw ShellError.executionFailed(L10n.Onboard.errDaemonNotHealthy, exitCode: 1)
    }

    private func runStep(
        _ message: String,
        target: UpgradeTarget?,
        onProgress: @escaping @Sendable (String, UpgradeTarget?) async -> Void,
        operation: () async throws -> Void
    ) async throws {
        await onProgress(message, target)
        do {
            try await operation()
        } catch {
            throw UpgradeStepError(step: message, reason: Self.shortReason(error))
        }
    }

    static func shortReason(_ error: Error) -> String {
        let raw: String
        if case ShellError.executionFailed(let message, _) = error {
            raw = message
        } else {
            raw = error.localizedDescription
        }
        let line = raw
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if line.count <= 120 { return line }
        return String(line.prefix(117)) + "…"
    }
}
