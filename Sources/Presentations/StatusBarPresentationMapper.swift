import SwiftUI

@MainActor
struct StatusBarPresentationMapper {
    let store: AppStore

    func make(expandedEventIDs: Set<String>) -> StatusBarPresentationBundle {
        let recentEvents = Array(store.dashboard.events.suffix(6).reversed())
        let activeSessionCount = store.dashboard.sessions.filter { $0.status == "active" }.count
        let runningJobCount = store.dashboard.jobs.filter { store.isJobRunning($0.id) }.count
        let showRuntimeUpdate = store.hasDuoduoUpdate

        return StatusBarPresentationBundle(
            header: StatusHeaderPresentation(
                runtimeLive: store.runtime.status.isRunning,
                controlBusy: store.command.isLoading,
                eventCount: store.dashboard.events.count,
                showAppUpdate: store.hasAppUpdate,
                appVersion: store.updates.appLatestVersion ?? AppStore.currentVersion,
                showRuntimeUpdate: showRuntimeUpdate,
                isLoading: store.command.isLoading,
                currentVersion: AppStore.currentVersion
            ),
            topology: StatusTopologyPresentation(
                endpoint: topologyEndpoint,
                runtimeHost: nodeAddressValue,
                system: SharedPresentationFormatting.systemHealthSummary(store.dashboard.health),
                systemTint: systemHealthTint,
                load: "\(activeSessionCount) \(activeSessionCount == 1 ? "session" : "sessions") · \(runningJobCount) \(runningJobCount == 1 ? "job" : "jobs")",
                loadTint: activeSessionCount > 0 || runningJobCount > 0 ? OpenDuo.brandSoft : OpenDuo.textSecondary,
                subconsciousRows: subconsciousRows
            ),
            daemonCard: StatusServiceCardPresentation(
                icon: "server.rack",
                name: "Daemon",
                version: store.runtime.status.version,
                hasUpdate: store.hasUpdate(type: "daemon", installedVersion: store.runtime.status.version),
                latestVersion: store.effectiveLatestVersion(for: "daemon") ?? "0.4.7",
                pid: store.runtime.status.pid,
                isRunning: store.runtime.status.isRunning,
                isLoading: store.command.isLoading,
                isUpdating: isUpdating(.daemon)
            ),
            operations: operations,
            stream: StatusRuntimeStreamPresentation(
                hint: streamHint(recentEvents: recentEvents),
                recentEvents: recentEvents,
                expandedEventIDs: expandedEventIDs
            ),
            execution: StatusExecutionPresentation(
                hint: "active entities",
                sessionCaption: "\(activeSessionCount) active",
                jobCaption: "\(runningJobCount) running",
                sessionRows: sessionSummaryRows,
                jobRows: jobSummaryRows
            ),
            footer: StatusFooterPresentation(
                costValue: SharedPresentationFormatting.formatCost(store.dashboard.totalCost),
                tokenValue: SharedPresentationFormatting.formatTokens(store.dashboard.totalTokens),
                cacheValue: store.dashboard.cacheHitRate.map { "\($0)%" } ?? "--",
                toolsValue: SharedPresentationFormatting.formatTools(store.dashboard.totalTools),
                statusMessage: footerStatusMessage,
                statusIsError: footerStatusIsError
            ),
        )
    }

    private var operations: StatusOperationsPresentation {
        StatusOperationsPresentation(
            title: L10n.Status.actions,
            showConsoleAndQuota: DuoduoCompat.isNativeKernel(store.runtime.status.version),
            openConsoleTitle: L10n.Status.openConsole,
            usageQuotaTitle: L10n.Status.usageQuota,
            installSkillsTitle: L10n.Skills.install,
            isDisabled: store.command.isLoading
        )
    }

    func quotaPresentation(isLoading: Bool, quotaText: String, quotaError: String?) -> StatusQuotaPresentation {
        let errorText = quotaError.flatMap { $0.isEmpty ? nil : $0 }
        let bodyText: String
        let isError: Bool
        let isEmpty: Bool
        if let errorText {
            bodyText = errorText
            isError = true
            isEmpty = false
        } else if isLoading && quotaText.isEmpty {
            bodyText = L10n.Status.quotaLoading
            isError = false
            isEmpty = true
        } else if quotaText.isEmpty {
            bodyText = L10n.Status.quotaEmpty
            isError = false
            isEmpty = true
        } else {
            bodyText = quotaText
            isError = false
            isEmpty = false
        }
        return StatusQuotaPresentation(
            title: L10n.Status.quotaTitle,
            isLoading: isLoading,
            bodyText: bodyText,
            isError: isError,
            isEmpty: isEmpty,
            copyText: errorText ?? quotaText,
            copyTitle: L10n.Status.quotaCopy,
            refreshTitle: L10n.Status.quotaRefresh,
            closeTitle: L10n.Status.quotaClose
        )
    }

    func channelCard(for channel: ChannelInfo) -> StatusServiceCardPresentation {
        StatusServiceCardPresentation(
            icon: channelControlIcon(for: channel.type),
            name: channel.displayName,
            version: channel.version,
            hasUpdate: store.hasUpdate(type: channel.type, installedVersion: channel.version),
            latestVersion: store.effectiveLatestVersion(for: channel.type) ?? "0.3.1",
            pid: channel.pid,
            isRunning: channel.isRunning,
            isLoading: store.command.isLoading,
            isUpdating: isUpdating(.channel(channel.type))
        )
    }

    func installCard(for entry: ChannelEntry) -> StatusInstallCardPresentation {
        StatusInstallCardPresentation(
            iconName: channelControlIcon(for: entry.id),
            name: entry.displayName,
            packageName: entry.packageName,
            isLoading: store.command.isLoading,
            isBusy: false,
            actionTitle: L10n.Status.install
        )
    }

    private var nodeAddressValue: String {
        let host = store.runtime.daemonConfig.host
        // Pre-unix-socket: the host value describes the port the dashboard
        // talks to, so map loopback to "local runtime" and surface the rest.
        if !supportsUnixSocket {
            if host == "127.0.0.1" || host == "localhost" {
                return "local runtime"
            }
            return host
        }
        // Post-rework: the dashboard always talks to the local read-only
        // port (loopback) regardless of `ALADUO_DAEMON_HOST`, which now only
        // selects the optional remote listener. Label it accordingly so the
        // metric is not mistaken for the remote address (see #15).
        return "local runtime"
    }

    /// The "daemon endpoint" metric. On unix-socket builds the dashboard
    /// always reaches the loopback read-only port, so show that fixed value
    /// rather than the (possibly remote) configured URL (see #15).
    private var topologyEndpoint: String {
        guard supportsUnixSocket else {
            return store.runtime.daemonConfig.daemonURL
        }
        return "http://127.0.0.1:\(store.runtime.daemonConfig.port.isEmpty ? "20233" : store.runtime.daemonConfig.port)"
    }

    private var supportsUnixSocket: Bool {
        DuoduoCompat.meetsMinimum(
            installed: store.runtime.status.version,
            minimum: DuoduoCompat.minVersionForUnixSocket
        )
    }

    private var systemHealthTint: Color {
        if store.dashboard.health?.gateway == "down" || store.dashboard.health?.meta_session == "down" {
            return OpenDuo.alert
        }
        if store.dashboard.health?.gateway == "ok" {
            return OpenDuo.ok
        }
        return OpenDuo.attention
    }

    private var subconsciousRows: [SummaryRowData] {
        (store.dashboard.subconscious?.partitions ?? []).map { partition in
            SummaryRowData(
                title: partition.name,
                detail: partition.done ? "partition warm and ready" : "partition currently executing",
                state: partition.done ? "WARM" : "RUN",
                tint: partition.done ? OpenDuo.cyan200 : OpenDuo.attention
            )
        }
    }

    private var sessionSummaryRows: [SummaryRowData] {
        topSessions.map {
            SummaryRowData(
                title: $0.display_name ?? SharedPresentationFormatting.compactIdentifier($0.session_key),
                detail: SharedPresentationFormatting.sessionDetail($0),
                state: $0.status.uppercased(),
                tint: sessionTint($0)
            )
        }
    }

    private var jobSummaryRows: [SummaryRowData] {
        topJobs.map { job in
            let running = store.isJobRunning(job.id)
            return SummaryRowData(
                title: SharedPresentationFormatting.compactIdentifier(job.id),
                detail: SharedPresentationFormatting.jobDetail(job, running: running),
                state: running ? "RUN" : (job.state?.last_result ?? "idle").uppercased(),
                tint: jobTint(job, running: running)
            )
        }
    }

    private var topSessions: [SessionInfo] {
        let prioritized = store.dashboard.sessions.sorted {
            let lhsActive = $0.status == "active"
            let rhsActive = $1.status == "active"
            if lhsActive != rhsActive { return lhsActive && !rhsActive }
            return ($0.last_event_at ?? "") > ($1.last_event_at ?? "")
        }
        return Array(prioritized.prefix(4))
    }

    private var topJobs: [JobInfo] {
        let prioritized = store.dashboard.jobs.sorted { lhs, rhs in
            let lhsRunning = store.isJobRunning(lhs.id)
            let rhsRunning = store.isJobRunning(rhs.id)
            if lhsRunning != rhsRunning { return lhsRunning && !rhsRunning }
            return (lhs.state?.last_run_at ?? "") > (rhs.state?.last_run_at ?? "")
        }
        return Array(prioritized.prefix(4))
    }

    private func streamHint(recentEvents: [SpineEvent]) -> String {
        return recentEvents.isEmpty ? "waiting for activity" : "live event feed"
    }

    private var footerStatusMessage: String? {
        if let error = store.command.errorMessage, !error.isEmpty { return error }
        if !store.command.lastOutput.isEmpty { return store.command.lastOutput }
        return nil
    }

    private var footerStatusIsError: Bool {
        if let error = store.command.errorMessage {
            return !error.isEmpty
        }
        return false
    }

    private func sessionTint(_ session: SessionInfo) -> Color {
        switch session.status {
        case "active":
            return OpenDuo.ok
        case "error":
            return OpenDuo.alert
        case "ended":
            return OpenDuo.textMuted
        default:
            return OpenDuo.brandSoft
        }
    }

    private func jobTint(_ job: JobInfo, running: Bool) -> Color {
        if running { return OpenDuo.attention }
        switch job.state?.last_result {
        case "failure":
            return OpenDuo.alert
        case "success":
            return OpenDuo.brandSoft
        default:
            return OpenDuo.textMuted
        }
    }

    private func isUpdating(_ target: UpgradeTarget) -> Bool {
        store.command.activeOperation == .upgradeAll && store.command.upgradeTarget == target
    }

    private func channelControlIcon(for type: String) -> String {
        switch type {
        case "feishu":
            return "message.badge.waveform.fill"
        default:
            return "point.3.connected.trianglepath.dotted"
        }
    }
}
