import Foundation

extension AppStore {
    func scheduleCommandFeedbackAutoClear(after: Duration = .seconds(4)) {
        let outputSnapshot = command.lastOutput
        let errorSnapshot = command.errorMessage

        clearCommandFeedbackTask?.cancel()
        clearCommandFeedbackTask = Task { [weak self] in
            try? await Task.sleep(for: after)
            guard let self, !Task.isCancelled else { return }
            if self.command.lastOutput == outputSnapshot, self.command.errorMessage == errorSnapshot {
                self.clearOutput()
            }
            self.clearCommandFeedbackTask = nil
        }
    }

    func updateDaemonConfig(_ config: DaemonConfig) {
        runtime.daemonConfig = config
        reconfigureConnectionsIfNeeded()
        Task { await refreshVisibleContentNow() }
    }

    func updateFeishuConfig(_ config: FeishuConfig) {
        runtime.feishuConfig = config
        Task { await refreshVisibleContentNow() }
    }

    func refreshVisibleContentWithFeedback() {
        guard !command.isLoading else { return }
        command.isLoading = true
        command.errorMessage = nil
        command.lastOutput = ""

        Task { [weak self] in
            guard let self else { return }
            await self.refreshVisibleContentNow()
            self.command.isLoading = false
            self.scheduleCommandFeedbackAutoClear()
            self.updateStatusBarIcon?()
        }
    }

    func ensureDuoduoInstalledIfNeeded() async {
        guard !runtimeEnvironment.isDuoduoInstalled else { return }
        guard !runtime.isSettingUp else { return }
        guard runtimeEnvironment.hasBundledNode || runtimeEnvironment.hasSystemNode else {
            command.lastOutput = L10n.Setup.systemNodeMissing
            command.errorMessage = L10n.Setup.systemNodeMissingTitle
            return
        }

        runtime.isSettingUp = true
        command.lastOutput = L10n.Setup.installingDuoduo
        do {
            let output = try await runtimeEnvironment.installDuoduo()
            if runtimeEnvironment.isDuoduoInstalled {
                command.lastOutput = L10n.Setup.installSuccess
                do {
                    let skillsOutput = try await skillService.refreshSkills()
                    if !skillsOutput.isEmpty {
                        command.lastOutput += skillsOutput
                    }
                } catch {
                    command.lastOutput += "\n[skills] refresh failed (non-fatal): \(error.localizedDescription)\n"
                }
            } else {
                command.lastOutput = L10n.Setup.installFailed + "\n" + output
                command.errorMessage = L10n.Setup.installFailed
            }
        } catch {
            command.lastOutput = L10n.Error.prefix(error.localizedDescription)
            command.errorMessage = error.localizedDescription
        }
        runtime.isSettingUp = false
        scheduleCommandFeedbackAutoClear()
        updateStatusBarIcon?()
    }

    func startDaemon() { executeCommand { try await self.daemonService.start(extraEnv: [:]) } }
    func stopDaemon() { executeCommand { try await self.daemonService.stop() } }

    /// Manual restart from the menubar card. A deliberate human action —
    /// Manager knows this where the CLI cannot, so attribute it explicitly
    /// (see #13). `--reason` is dropped automatically on CLIs too old to
    /// accept it (see `DaemonService.restart(reason:installedVersion:)`).
    func restartDaemon() {
        executeCommand {
            try await self.daemonService.restart(
                extraEnv: [:],
                reason: "manual restart from duoduo-manager menubar",
                installedVersion: self.runtime.status.version
            )
        }
    }

    /// Generate a new remote-access bearer token via `duoduo daemon token
    /// new`. The token body lands in `command.lastOutput` (it is printed
    /// once to stdout); manager never persists it. Pass `force` to rotate.
    /// Available only on unix-socket builds (0.7.0+) — gate the caller on
    /// `DuoduoCompat.meetsMinimum(... minVersionForUnixSocket)` (see #15).
    func newDaemonToken(force: Bool = false) {
        executeCommand {
            try await self.daemonService.newDaemonToken(force: force)
        }
    }

    func startChannel(_ channelType: String) {
        executeCommand {
            try await self.channelService.startChannel(channelType, extraEnv: [:])
        }
    }

    func stopChannel(_ channelType: String) {
        executeCommand { try await self.channelService.stopChannel(channelType) }
    }

    func restartChannel(_ channelType: String) {
        executeCommand {
            let stopOutput = try await self.channelService.stopChannel(channelType)
            let startOutput = try await self.channelService.startChannel(channelType, extraEnv: [:])
            return stopOutput + "\n" + startOutput
        }
    }

    func upgradeChannel(_ channelType: String) {
        executeCommand {
            let supportsNative = await self.runtimeEnvironment.detectNativeKernelSupport()
            return try await self.channelService.upgradeChannel(channelType, supportsNativeKernel: supportsNative)
        }
    }

    func installChannel(packageName: String) {
        executeCommand {
            let supportsNative = await self.runtimeEnvironment.detectNativeKernelSupport()
            let spec = DuoduoCompat.effectiveInstallPackageSpec(
                packageName,
                supportsNativeKernel: supportsNative
            )
            return try await self.channelService.installChannel(spec)
        }
    }

    func fetchUsageQuota() async throws -> String {
        try await daemonService.usageQuota()
    }

    /// Manual install / refresh of the bundled `openduo/duoduo` skills into
    /// `~/.claude/skills`. Same command the upgrade flow runs after a daemon
    /// update; exposed here so an operator can recover without waiting for
    /// the next CLI bump.
    func installSkills() {
        executeCommand(
            activeOperation: .installSkills,
            initialOutput: L10n.Skills.installing
        ) {
            do {
                _ = try await self.skillService.refreshSkills()
                return L10n.Skills.installSuccess
            } catch {
                throw SkillInstallError()
            }
        }
    }

    func upgradeAll() {
        executeCommand(
            activeOperation: .upgradeAll,
            initialOutput: L10n.Status.updatingAll,
            feedbackClearAfter: .seconds(10)
        ) {
            let supportsNative = await self.runtimeEnvironment.detectNativeKernelSupport()
            let output = try await self.upgradeService.upgradeAll(
                daemonInstalledVersion: self.runtime.status.version,
                channels: self.runtime.channels,
                latestVersions: self.updates.latestVersions,
                supportsNativeKernel: supportsNative,
                // Reached on npm fallback, the 0.9.0 bridge boot check, or the
                // one-time post-upgrade restart into the native 0.10.0+ kernel.
                // Attribute the restart to manager (see #13); the closure
                // receives the just-installed version for the `--reason` gate.
                restartDaemon: { installedVersion in
                    try await self.daemonService.restart(
                        extraEnv: [:],
                        reason: "daemon upgrade in duoduo-manager",
                        installedVersion: installedVersion
                    )
                },
                checkDaemonStatus: {
                    var status = try await self.daemonService.getStatus()
                    if let version = try? await self.daemonService.getVersion(), !version.isEmpty {
                        status.version = version
                    }
                    return status
                },
                stopChannel: { type in try await self.channelService.stopChannel(type) },
                syncChannel: { pkg in try await self.channelService.syncChannel(pkg) },
                startChannel: { type in try await self.channelService.startChannel(type, extraEnv: [:]) },
                refreshSkills: { try await self.skillService.refreshSkills() },
                onProgress: { message, target in
                    await self.applyUpgradeProgress(message, target: target)
                }
            )
            return output.isEmpty ? L10n.Upgrade.allUpToDate : output
        }
    }

    func applyUpgradeProgress(_ message: String, target: UpgradeTarget?) {
        command.lastOutput = message
        command.upgradeTarget = target
    }

    func showConfigRequired() {
        command.errorMessage = L10n.Channel.feishuConfigRequired
        scheduleCommandFeedbackAutoClear()
    }

    func clearOutput() {
        clearCommandFeedbackTask?.cancel()
        clearCommandFeedbackTask = nil
        command.activeOperation = nil
        command.lastOutput = ""
        command.errorMessage = nil
        command.upgradeTarget = nil
    }

    func fetchConfig() async {
        dashboard.config = try? await rpc.systemConfig()
    }

    func aliasSession(_ sessionKey: String, name: String?) {
        executeCommand {
            let output = try await self.sessionService.alias(
                sessionKey: sessionKey,
                name: name,
                installedVersion: self.runtime.status.version
            )
            await self.fetchDashboardStatus()
            return output
        }
    }

    func notifySession(_ target: String, message: String) {
        executeCommand {
            let output = try await self.sessionService.notify(target: target, message: message, source: "duoduo-atc")
            await self.fetchDashboardStatus()
            return output
        }
    }

    func archiveSession(_ sessionKey: String) {
        executeCommand {
            let output = try await self.sessionService.archive(sessionKey: sessionKey)
            await self.fetchDashboardStatus()
            return output
        }
    }
}

private struct SkillInstallError: LocalizedError {
    var errorDescription: String? { L10n.Skills.installFailed }
}
