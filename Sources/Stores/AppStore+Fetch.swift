import Foundation

extension AppStore {
    private func resolvedDaemonVersion(statusVersion: String) async -> String {
        if !statusVersion.isEmpty {
            return statusVersion
        }
        return (try? await versionService.getInstalledVersion("@openduo/duoduo")) ?? ""
    }

    func executeCommand(
        activeOperation: CommandOperation? = nil,
        initialOutput: String = "",
        feedbackClearAfter: Duration = .seconds(4),
        _ operation: @escaping () async throws -> String
    ) {
        guard !command.isLoading else { return }
        command.isLoading = true
        command.activeOperation = activeOperation
        command.errorMessage = nil
        command.lastOutput = initialOutput
        command.upgradeTarget = nil

        Task { [weak self] in
            guard let self else { return }
            do {
                let output = try await operation()
                self.command.lastOutput = output
                self.command.upgradeTarget = nil
                await self.refreshRuntime()
                if !self.visibleSurfaces.isEmpty {
                    await self.fetchDashboardStatus()
                }
            } catch {
                self.command.errorMessage = error.localizedDescription
                self.command.upgradeTarget = nil
            }
            self.command.isLoading = false
            self.command.activeOperation = nil
            self.scheduleCommandFeedbackAutoClear(after: feedbackClearAfter)
            self.updateStatusBarIcon?()
        }
    }

    func refreshRuntime() async {
        reconfigureConnectionsIfNeeded()

        do {
            let newStatus = try await daemonService.getStatus()
            var updated = newStatus
            updated.version = await resolvedDaemonVersion(statusVersion: (try? await daemonService.getVersion()) ?? "")
            if runtime.status != updated {
                runtime.status = updated
                reconfigureConnectionsIfNeeded()
            }
            let resolvedConfig = DaemonConfig.load(status: updated)
            if runtime.daemonConfig != resolvedConfig {
                runtime.daemonConfig = resolvedConfig
                resolvedConfig.save()
                reconfigureConnectionsIfNeeded()
            }
        } catch {
            runtime.status = DaemonStatus.empty
            runtime.status.output = L10n.Error.prefix(error.localizedDescription)
        }

        var channelInfos: [ChannelInfo] = []
        for entry in ChannelRegistry.channels(feishuConfig: runtime.feishuConfig) {
            if let info = try? await channelService.getChannelStatus(entry.id) {
                channelInfos.append(info)
            }
        }
        if runtime.channels != channelInfos { runtime.channels = channelInfos }

        updateStatusBarIcon?()
    }

    func checkForUpdates() async {
        checkForSparkleUpdateSilently?()
        let supportsNative = await runtimeEnvironment.detectNativeKernelSupport()
        updates.supportsNativeKernel = supportsNative

        if let latest = try? await versionService.getNpmLatestVersion("@openduo/duoduo") {
            updates.latestVersions["daemon"] = DuoduoCompat.effectiveLatestVersion(
                forPackage: "@openduo/duoduo",
                rawLatest: latest,
                supportsNativeKernel: supportsNative
            )
        }

        for channel in runtime.channels {
            let pkg = ChannelRegistry.entry(for: channel.type, feishuConfig: runtime.feishuConfig)?.packageName
                ?? "@openduo/channel-\(channel.type)"
            if let latest = try? await versionService.getNpmLatestVersion(pkg) {
                updates.latestVersions[channel.type] = DuoduoCompat.effectiveLatestVersion(
                    forPackage: pkg,
                    rawLatest: latest,
                    supportsNativeKernel: supportsNative
                )
            }
        }
        updateStatusBarIcon?()
    }

    func fetchDashboardAll() async {
        async let _: Void = fetchDashboardStatus()
        async let _: Void = fetchDashboardEvents()
    }

    func fetchDashboardEvents() async {
        reconfigureConnectionsIfNeeded()
        guard let response = try? await rpc.spineTail(afterId: lastEventId, limit: 200) else { return }
        guard !response.events.isEmpty else { return }

        dashboard.events.append(contentsOf: response.events)
        for evt in response.events {
            if let key = evt.session_key, let ts = evt.ts {
                lastSeenBySession[key] = parseDate(ts)
            }
            lastEventId = evt.id
        }
        if dashboard.events.count > maxEvents {
            dashboard.events = Array(dashboard.events.dropFirst(dashboard.events.count - maxEvents))
        }
    }

    func fetchDashboardStatus() async {
        reconfigureConnectionsIfNeeded()
        async let statusReq = rpc.systemStatus()
        async let usageReq = rpc.usageTotals()
        async let jobsReq = rpc.jobList()

        guard let status = try? await statusReq else { return }
        dashboard.sessions = status.sessions
        if let allSessions = try? await sessionService.listAll() {
            dashboard.allSessions = allSessions
        } else {
            dashboard.allSessions = status.sessions.map(SessionRegistryEntry.fromActive)
        }
        dashboard.health = status.health
        dashboard.subconscious = status.subconscious
        dashboard.cadence = status.cadence

        if let usage = try? await usageReq {
            let totals = usage.totals
            dashboard.totalCost = totals.total_cost_usd ?? 0
            dashboard.totalTokens = (totals.total_input_tokens ?? 0) + (totals.total_output_tokens ?? 0) + (totals.total_cache_read_tokens ?? 0)
            dashboard.totalTools = totals.total_tool_calls ?? 0
            dashboard.cacheHitRate = Self.blendedCacheRate(totals: totals)
        }

        if let jobsResp = try? await jobsReq {
            dashboard.jobs = jobsResp.jobs
        }
    }

    func parseDate(_ s: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = formatter.date(from: s) { return d }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: s) ?? Date()
    }

    static func blendedCacheRate(totals: UsageTotals) -> Int? {
        totals.cache?.blendedHitRate()
    }
}
