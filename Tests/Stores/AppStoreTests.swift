import XCTest
@testable import DuoduoManager

@MainActor
final class AppStoreTests: XCTestCase {
    func testRestartChannelCombinesStopAndStartOutputs() async {
        let recorder = RecordingChannelService(daemonURL: "http://127.0.0.1:20233")
        recorder.stopResult = "stopped"
        recorder.startResult = "started"
        let store = makeStore(
            channelService: recorder,
            dashboardService: FakeDashboardRPCService(
                baseURL: "http://127.0.0.1:20233",
                systemStatusResponse: SystemStatus(sessions: [], health: HealthInfo(gateway: "ok", meta_session: "ok"), subconscious: nil, cadence: nil),
                usageTotalsResponse: UsageTotalsResponse(totals: UsageTotals(total_cost_usd: 0, total_input_tokens: 0, total_output_tokens: 0, total_cache_read_tokens: 0, total_tool_calls: 0, cache: nil)),
                jobListResponse: JobListResponse(jobs: []),
                spineTailResponse: SpineTailResponse(events: []),
                systemConfigResponse: SystemConfig(network: nil, sessions: nil, cadence: nil, transfer: nil, logging: nil, sdk: nil, paths: nil, subconscious: nil)
            )
        )

        store.restartChannel("feishu")
        await fulfillment(of: [loadingFinishedExpectation(for: store)], timeout: 2)

        XCTAssertEqual(recorder.stopCalls, ["feishu"])
        XCTAssertEqual(recorder.startCalls.map(\.type), ["feishu"])
        XCTAssertEqual(store.command.lastOutput, "stopped\nstarted")
    }

    func testNewDaemonTokenDispatchesToServiceWithForceFlag() async {
        let recorder = RecordingDaemonService(daemonURL: "http://127.0.0.1:20233")
        recorder.newTokenResult = "tok_abc\n"
        let store = makeStore(daemonService: recorder)

        store.newDaemonToken(force: true)
        await fulfillment(of: [loadingFinishedExpectation(for: store)], timeout: 2)

        XCTAssertEqual(recorder.newTokenCalls, [true])
        XCTAssertEqual(store.command.lastOutput, "tok_abc\n")
    }

    func testUpgradeAllDelegatesToUpgradeServiceWithRuntimeContext() async {
        let upgradeService = RecordingUpgradeService(output: "upgraded")
        let store = makeStore(
            daemonService: FakeDaemonService(
                daemonURL: "http://127.0.0.1:20233",
                status: DaemonStatus(isRunning: true, version: "", pid: "10", output: "", lastUpdated: .now),
                version: "0.4.8"
            ),
            upgradeService: upgradeService
        )
        store.runtime.status = DaemonStatus(isRunning: true, version: "0.4.8", pid: "10", output: "", lastUpdated: .now)
        store.runtime.channels = [
            ChannelInfo(type: "feishu", version: "0.1.0", isRunning: true, pid: "22")
        ]
        store.updates.latestVersions = ["daemon": "0.4.9", "feishu": "0.2.0"]

        store.upgradeAll()
        XCTAssertEqual(store.command.activeOperation, .upgradeAll)
        XCTAssertEqual(store.command.lastOutput, L10n.Status.updatingAll)
        await fulfillment(of: [loadingFinishedExpectation(for: store)], timeout: 2)

        XCTAssertEqual(upgradeService.recordedDaemonInstalledVersion, "0.4.8")
        XCTAssertEqual(upgradeService.recordedChannels.map(\.type), ["feishu"])
        XCTAssertEqual(upgradeService.recordedLatestVersions["daemon"], "0.4.9")
        XCTAssertEqual(store.command.lastOutput, "upgraded")
        XCTAssertNil(store.command.upgradeTarget)
    }

    func testApplyUpgradeProgressUpdatesStripAndTarget() {
        let store = makeStore()
        store.applyUpgradeProgress("Updating duoduo 0.8.0 → 0.8.1…", target: .daemon)
        XCTAssertEqual(store.command.lastOutput, "Updating duoduo 0.8.0 → 0.8.1…")
        XCTAssertEqual(store.command.upgradeTarget, .daemon)
    }

    func testFetchDashboardStatusPopulatesUsageJobsAndHealth() async {
        let jobs = JobListResponse(jobs: [
            JobInfo(
                id: "job-1",
                frontmatter: JobFrontmatter(cron: "*/5 * * * *", cwd_rel: "ops", runtime: "shell"),
                state: JobState(last_result: "ok", run_count: 3, last_run_at: "2026-04-21T00:00:00Z")
            )
        ])
        let usage = UsageTotalsResponse(
            totals: UsageTotals(
                total_cost_usd: 4.25,
                total_input_tokens: 100,
                total_output_tokens: 40,
                total_cache_read_tokens: 60,
                total_tool_calls: 7,
                cache: CacheBreakdown(
                    anthropic: CacheProtocolStats(cache_read_tokens: 60, cache_create_tokens: 40, fresh_input_tokens: 60),
                    codex: nil
                )
            )
        )
        let systemStatus = SystemStatus(
            sessions: [
                SessionInfo(
                    session_key: "session:1",
                    status: "active",
                    health: "ok",
                    last_event_at: nil,
                    created_at: nil,
                    last_error: nil,
                    cwd: "/tmp",
                    display_name: "Alpha"
                )
            ],
            health: HealthInfo(gateway: "ok", meta_session: "ok"),
            subconscious: SubconsciousInfo(partitions: [SubconsciousPartition(name: "primary", done: false)]),
            cadence: CadenceInfo(last_tick: "2026-04-21T00:00:00Z", interval_ms: 5000)
        )
        let store = AppStore(
            runtime: RuntimeStore(daemonConfig: DaemonConfig(), feishuConfig: FeishuConfig()),
            dashboard: DashboardStore(),
            updates: UpdateStore(),
            command: CommandStore(),
            dependencies: TestFactory.dependencies(systemStatus: systemStatus, usageTotals: usage, jobs: jobs)
        )

        await store.fetchDashboardStatus()

        XCTAssertEqual(store.dashboard.sessions.map(\.session_key), ["session:1"])
        XCTAssertEqual(store.dashboard.health?.gateway, "ok")
        XCTAssertEqual(store.dashboard.totalCost, 4.25)
        XCTAssertEqual(store.dashboard.totalTokens, 200)
        XCTAssertEqual(store.dashboard.totalTools, 7)
        XCTAssertEqual(store.dashboard.cacheHitRate, 38)
        XCTAssertEqual(store.dashboard.jobs.map(\.id), ["job-1"])
    }

    func testBlendedCacheRateIncludesGrokAgyAndPiProtocols() {
        let agyOnly = UsageTotals(
            total_cost_usd: 0,
            total_input_tokens: 100,
            total_output_tokens: 20,
            total_cache_read_tokens: 80,
            total_tool_calls: 2,
            cache: CacheBreakdown(
                agy: CacheProtocolStats(
                    cache_read_tokens: 80,
                    cache_create_tokens: 500,
                    fresh_input_tokens: 20
                )
            )
        )
        // Agy ignores cache_create in the denominator: 80 / (80 + 20) = 80%.
        XCTAssertEqual(AppStore.blendedCacheRate(totals: agyOnly), 80)

        let blended = UsageTotals(
            total_cost_usd: 1.0,
            total_input_tokens: 400,
            total_output_tokens: 100,
            total_cache_read_tokens: 250,
            total_tool_calls: 5,
            cache: CacheBreakdown(
                anthropic: CacheProtocolStats(cache_read_tokens: 50, cache_create_tokens: 25, fresh_input_tokens: 25),
                codex: CacheProtocolStats(cached_tokens: 60, input_tokens: 100),
                grok: CacheProtocolStats(cached_tokens: 40, input_tokens: 100),
                agy: CacheProtocolStats(cache_read_tokens: 70, cache_create_tokens: 999, fresh_input_tokens: 30),
                pi: CacheProtocolStats(cache_read_tokens: 30, cache_create_tokens: 20, fresh_input_tokens: 50)
            )
        )
        // Save = 50 + 60 + 40 + 70 + 30 = 250; Total = 100 + 100 + 100 + 100 + 100 = 500 -> 50%.
        XCTAssertEqual(AppStore.blendedCacheRate(totals: blended), 50)
    }

    func testFetchDashboardStatusPopulatesAllSessionsFromRegistry() async {
        let systemStatus = SystemStatus(
            sessions: [
                SessionInfo(
                    session_key: "session:active",
                    status: "active",
                    health: "ok",
                    last_event_at: "2026-04-21T00:00:00Z",
                    created_at: nil,
                    last_error: nil,
                    cwd: "/active",
                    display_name: "Active"
                )
            ],
            health: HealthInfo(gateway: "ok", meta_session: "ok"),
            subconscious: nil,
            cadence: nil
        )
        let registry = [
            SessionRegistryEntry(
                session_key: "session:archived",
                display_name: "Archived",
                kind: "agent",
                plane: "work",
                cwd: "/archived",
                last_event_at: "2026-04-20T00:00:00Z",
                source_channel_id: "feishu",
                last_error: nil,
                orphan: nil,
                runtime: nil,
                model: nil
            )
        ]
        let store = AppStore(
            runtime: RuntimeStore(daemonConfig: DaemonConfig(), feishuConfig: FeishuConfig()),
            dashboard: DashboardStore(),
            updates: UpdateStore(),
            command: CommandStore(),
            dependencies: TestFactory.dependencies(systemStatus: systemStatus, sessionRegistry: registry)
        )

        await store.fetchDashboardStatus()

        XCTAssertEqual(store.dashboard.sessions.map(\.session_key), ["session:active"])
        XCTAssertEqual(store.dashboard.allSessions.map(\.session_key), ["session:archived"])
    }

    func testFetchDashboardStatusFallsBackToActiveSessionsWhenRegistryFails() async {
        let systemStatus = SystemStatus(
            sessions: [
                SessionInfo(
                    session_key: "session:active",
                    status: "active",
                    health: "ok",
                    last_event_at: "2026-04-21T00:00:00Z",
                    created_at: nil,
                    last_error: nil,
                    cwd: "/active",
                    display_name: "Active"
                )
            ],
            health: HealthInfo(gateway: "ok", meta_session: "ok"),
            subconscious: nil,
            cadence: nil
        )
        let sessionService = FakeSessionService(daemonURL: "http://127.0.0.1:20233", listAllFails: true)
        let store = makeStore(
            dashboardService: FakeDashboardRPCService(
                baseURL: "http://127.0.0.1:20233",
                systemStatusResponse: systemStatus,
                usageTotalsResponse: UsageTotalsResponse(totals: UsageTotals(total_cost_usd: 0, total_input_tokens: 0, total_output_tokens: 0, total_cache_read_tokens: 0, total_tool_calls: 0, cache: nil)),
                jobListResponse: JobListResponse(jobs: []),
                spineTailResponse: SpineTailResponse(events: []),
                systemConfigResponse: SystemConfig(network: nil, sessions: nil, cadence: nil, transfer: nil, logging: nil, sdk: nil, paths: nil, subconscious: nil)
            ),
            sessionService: sessionService
        )

        await store.fetchDashboardStatus()

        XCTAssertEqual(store.dashboard.allSessions.map(\.session_key), ["session:active"])
        XCTAssertEqual(store.dashboard.allSessions.first?.display_name, "Active")
    }

    func testFetchDashboardEventsAppendsEventsAndTracksSessionTimestamps() async {
        let events = SpineTailResponse(events: [
            SpineEvent(id: "evt-1", type: "agent.tool_use", session_key: "session:1", ts: "2026-04-21T00:00:01Z", payload: nil),
            SpineEvent(id: "evt-2", type: "job.started", session_key: "job:sync", ts: "2026-04-21T00:00:02.123Z", payload: nil)
        ])
        let store = AppStore(
            runtime: RuntimeStore(daemonConfig: DaemonConfig(), feishuConfig: FeishuConfig()),
            dashboard: DashboardStore(),
            updates: UpdateStore(),
            command: CommandStore(),
            dependencies: TestFactory.dependencies(events: events)
        )

        await store.fetchDashboardEvents()

        XCTAssertEqual(store.dashboard.events.map(\.id), ["evt-1", "evt-2"])
        XCTAssertEqual(store.lastEventId, "evt-2")
        XCTAssertNotNil(store.lastSeenBySession["session:1"])
        XCTAssertNotNil(store.lastSeenBySession["job:sync"])
    }

    func testFetchConfigStoresSystemConfigResponse() async {
        let config = SystemConfig(
            network: ["port": makeConfigEntry(value: "20233", source: "env")],
            sessions: nil,
            cadence: nil,
            transfer: nil,
            logging: nil,
            sdk: nil,
            paths: nil,
            subconscious: nil
        )
        let store = AppStore(
            runtime: RuntimeStore(daemonConfig: DaemonConfig(), feishuConfig: FeishuConfig()),
            dashboard: DashboardStore(),
            updates: UpdateStore(),
            command: CommandStore(),
            dependencies: TestFactory.dependencies(config: config)
        )

        await store.fetchConfig()

        XCTAssertEqual(store.dashboard.config?.network?["port"]?.value, "20233")
    }

    func testExecuteCommandSuccessRefreshesRuntimeAndDashboard() async {
        let runtime = RuntimeStore(
            daemonConfig: DaemonConfig(workDir: "", daemonHost: "127.0.0.1", port: "20233", logLevel: "info", permissionMode: "default"),
            feishuConfig: FeishuConfig()
        )
        let dependencies = TestFactory.dependencies(
            daemonStatus: DaemonStatus(isRunning: true, version: "", pid: "11", output: "healthy", lastUpdated: .now),
            daemonVersion: "0.4.7",
            systemStatus: SystemStatus(
                sessions: [],
                health: HealthInfo(gateway: "ok", meta_session: "ok"),
                subconscious: nil,
                cadence: nil
            )
        )
        let store = AppStore(
            runtime: runtime,
            dashboard: DashboardStore(),
            updates: UpdateStore(),
            command: CommandStore(),
            dependencies: dependencies
        )
        store.visibleSurfaces = [.popover]

        store.executeCommand { "daemon restarted" }
        await fulfillment(of: [loadingFinishedExpectation(for: store)], timeout: 2)

        XCTAssertEqual(store.command.lastOutput, "daemon restarted")
        XCTAssertNil(store.command.errorMessage)
        XCTAssertTrue(store.runtime.status.isRunning)
        XCTAssertEqual(store.runtime.status.version, "0.4.7")
        XCTAssertEqual(store.dashboard.health?.gateway, "ok")
    }

    func testRefreshRuntimeFallsBackToInstalledDaemonVersionWhenStatusVersionMissing() async {
        let dependencies = AppStoreDependencies(
            versionService: FakeVersionService(installedVersions: ["@openduo/duoduo": "0.4.7"]),
            upgradeService: FakeUpgradeService(),
            runtimeEnvironment: FakeRuntimeEnvironment(),
            makeDaemonService: { url in
                FakeDaemonService(
                    daemonURL: url,
                    status: DaemonStatus(isRunning: true, version: "", pid: "11", output: "healthy: yes", lastUpdated: .now),
                    version: ""
                )
            },
            makeChannelService: { url in
                FakeChannelService(daemonURL: url)
            },
            makeDashboardRPCService: { url in
                FakeDashboardRPCService(
                    baseURL: url,
                    systemStatusResponse: SystemStatus(sessions: [], health: HealthInfo(gateway: "ok", meta_session: "ok"), subconscious: nil, cadence: nil),
                    usageTotalsResponse: UsageTotalsResponse(totals: UsageTotals(total_cost_usd: 0, total_input_tokens: 0, total_output_tokens: 0, total_cache_read_tokens: 0, total_tool_calls: 0, cache: nil)),
                    jobListResponse: JobListResponse(jobs: []),
                    spineTailResponse: SpineTailResponse(events: []),
                    systemConfigResponse: SystemConfig(network: nil, sessions: nil, cadence: nil, transfer: nil, logging: nil, sdk: nil, paths: nil, subconscious: nil)
                )
            },
            makeSessionService: { url in
                FakeSessionService(daemonURL: url)
            },
            makeSkillService: { FakeSkillService() }
        )
        let store = AppStore(
            runtime: RuntimeStore(daemonConfig: DaemonConfig(), feishuConfig: FeishuConfig()),
            dashboard: DashboardStore(),
            updates: UpdateStore(),
            command: CommandStore(),
            dependencies: dependencies
        )

        await store.refreshRuntime()

        XCTAssertEqual(store.runtime.status.version, "0.4.7")
        XCTAssertEqual(store.runtime.status.pid, "11")
        XCTAssertTrue(store.runtime.status.isRunning)
    }

    func testEnsureDuoduoInstalledIfNeededReportsMissingNode() async {
        let dependencies = TestFactory.dependencies(
            runtimeEnvironment: MutableRuntimeEnvironment(
                isDuoduoInstalled: false,
                hasBundledNode: false,
                hasSystemNode: false
            )
        )
        let store = AppStore(
            runtime: RuntimeStore(daemonConfig: DaemonConfig(), feishuConfig: FeishuConfig()),
            dashboard: DashboardStore(),
            updates: UpdateStore(),
            command: CommandStore(),
            dependencies: dependencies
        )

        await store.ensureDuoduoInstalledIfNeeded()

        XCTAssertEqual(store.command.errorMessage, L10n.Setup.systemNodeMissingTitle)
        XCTAssertEqual(store.command.lastOutput, L10n.Setup.systemNodeMissing)
        XCTAssertFalse(store.runtime.isSettingUp)
    }

    func testEnsureDuoduoInstalledIfNeededMarksSuccessAfterInstall() async {
        let runtimeEnvironment = MutableRuntimeEnvironment(
            isDuoduoInstalled: false,
            hasBundledNode: true,
            hasSystemNode: true,
            installResult: "installed"
        )
        let store = AppStore(
            runtime: RuntimeStore(daemonConfig: DaemonConfig(), feishuConfig: FeishuConfig()),
            dashboard: DashboardStore(),
            updates: UpdateStore(),
            command: CommandStore(),
            dependencies: TestFactory.dependencies(runtimeEnvironment: runtimeEnvironment)
        )

        await store.ensureDuoduoInstalledIfNeeded()

        XCTAssertTrue(runtimeEnvironment.installCallCount == 1)
        XCTAssertEqual(store.command.lastOutput, L10n.Setup.installSuccess)
        XCTAssertNil(store.command.errorMessage)
        XCTAssertFalse(store.runtime.isSettingUp)
    }

    func testEnsureDuoduoInstalledIfNeededAlsoRefreshesSkills() async {
        let skills = RecordingSkillService(output: "\n[skills] refreshed openduo/duoduo → ~/.claude/skills\n")
        let runtimeEnvironment = MutableRuntimeEnvironment(
            isDuoduoInstalled: false,
            hasBundledNode: true,
            hasSystemNode: true,
            installResult: "installed"
        )
        var dependencies = TestFactory.dependencies(runtimeEnvironment: runtimeEnvironment)
        dependencies.makeSkillService = { skills }
        let store = AppStore(
            runtime: RuntimeStore(daemonConfig: DaemonConfig(), feishuConfig: FeishuConfig()),
            dashboard: DashboardStore(),
            updates: UpdateStore(),
            command: CommandStore(),
            dependencies: dependencies
        )

        await store.ensureDuoduoInstalledIfNeeded()

        XCTAssertEqual(skills.refreshCount, 1)
        XCTAssertTrue(store.command.lastOutput.contains("~/.claude/skills"))
        XCTAssertNil(store.command.errorMessage)
    }

    func testEnsureDuoduoInstalledIfNeededSkillFailureIsNonFatal() async {
        struct Boom: LocalizedError {
            var errorDescription: String? { "npx failed" }
        }
        let skills = RecordingSkillService(error: Boom())
        let runtimeEnvironment = MutableRuntimeEnvironment(
            isDuoduoInstalled: false,
            hasBundledNode: true,
            hasSystemNode: true,
            installResult: "installed"
        )
        var dependencies = TestFactory.dependencies(runtimeEnvironment: runtimeEnvironment)
        dependencies.makeSkillService = { skills }
        let store = AppStore(
            runtime: RuntimeStore(daemonConfig: DaemonConfig(), feishuConfig: FeishuConfig()),
            dashboard: DashboardStore(),
            updates: UpdateStore(),
            command: CommandStore(),
            dependencies: dependencies
        )

        await store.ensureDuoduoInstalledIfNeeded()

        XCTAssertEqual(skills.refreshCount, 1)
        XCTAssertTrue(store.command.lastOutput.contains(L10n.Setup.installSuccess))
        XCTAssertTrue(store.command.lastOutput.contains("[skills] refresh failed (non-fatal): npx failed"))
        XCTAssertNil(store.command.errorMessage)
    }

    func testInstallSkillsDispatchesToSkillService() async {
        let skills = RecordingSkillService(output: "[skills] refreshed openduo/duoduo → ~/.claude/skills\n")
        let store = makeStore(skillService: skills)

        store.installSkills()
        XCTAssertEqual(store.command.activeOperation, .installSkills)
        await fulfillment(of: [loadingFinishedExpectation(for: store)], timeout: 2)

        XCTAssertEqual(skills.refreshCount, 1)
        XCTAssertEqual(store.command.lastOutput, L10n.Skills.installSuccess)
        XCTAssertNil(store.command.errorMessage)
        XCTAssertNil(store.command.activeOperation)
    }

    func testInstallSkillsSurfacesFailure() async {
        struct Boom: LocalizedError {
            var errorDescription: String? { "npx failed" }
        }
        let skills = RecordingSkillService(error: Boom())
        let store = makeStore(skillService: skills)

        store.installSkills()
        await fulfillment(of: [loadingFinishedExpectation(for: store)], timeout: 2)

        XCTAssertEqual(skills.refreshCount, 1)
        XCTAssertEqual(store.command.errorMessage, L10n.Skills.installFailed)
    }

    func testRefreshRuntimeUpdatesDaemonStatusAndChannels() async {
        let runtime = RuntimeStore(
            daemonConfig: DaemonConfig(workDir: "", daemonHost: "127.0.0.1", port: "20233", logLevel: "info", permissionMode: "default"),
            feishuConfig: FeishuConfig()
        )
        let channel = ChannelInfo(type: "feishu", version: "0.2.0", isRunning: true, pid: "22")
        let dependencies = TestFactory.dependencies(
            daemonStatus: DaemonStatus(isRunning: true, version: "", pid: "11", output: "healthy: yes", lastUpdated: .now),
            daemonVersion: "0.4.7",
            channelStatuses: ["feishu": channel]
        )
        let store = AppStore(runtime: runtime, dashboard: DashboardStore(), updates: UpdateStore(), command: CommandStore(), dependencies: dependencies)

        await store.refreshRuntime()

        XCTAssertTrue(store.runtime.status.isRunning)
        XCTAssertEqual(store.runtime.status.version, "0.4.7")
        XCTAssertEqual(store.runtime.status.pid, "11")
        XCTAssertEqual(store.runtime.channels.map(\.type), ["feishu"])
    }

    func testCheckForUpdatesPopulatesAppAndRuntimeVersions() async {
        let runtime = RuntimeStore(
            channels: [ChannelInfo(type: "feishu", version: "0.1.0", isRunning: true)],
            daemonConfig: DaemonConfig(),
            feishuConfig: FeishuConfig()
        )
        let dependencies = TestFactory.dependencies(
            latestVersions: ["@openduo/duoduo": "0.4.7", "@openduo/channel-feishu": "0.2.0"]
        )
        let store = AppStore(runtime: runtime, dashboard: DashboardStore(), updates: UpdateStore(), command: CommandStore(), dependencies: dependencies)

        await store.checkForUpdates()

        XCTAssertEqual(store.updates.latestVersions["daemon"], "0.4.7")
        XCTAssertEqual(store.updates.latestVersions["feishu"], "0.2.0")
    }

    func testCheckForUpdatesCapsDaemonAndFeishuWhenNativeKernelUnsupported() async {
        let runtime = RuntimeStore(
            channels: [
                ChannelInfo(type: "feishu", version: "0.9.0", isRunning: true),
                ChannelInfo(type: "acp", version: "0.8.5", isRunning: false)
            ],
            daemonConfig: DaemonConfig(),
            feishuConfig: FeishuConfig()
        )
        let dependencies = TestFactory.dependencies(
            latestVersions: [
                "@openduo/duoduo": "0.10.0",
                "@openduo/channel-feishu": "0.10.0",
                "@openduo/channel-acp": "0.10.0"
            ],
            runtimeEnvironment: FakeRuntimeEnvironment(
                supportsNativeKernel: true,
                detectedSupportsNativeKernel: false
            )
        )
        let store = AppStore(runtime: runtime, dashboard: DashboardStore(), updates: UpdateStore(), command: CommandStore(), dependencies: dependencies)

        await store.checkForUpdates()

        XCTAssertEqual(store.updates.latestVersions["daemon"], "0.9.1")
        XCTAssertEqual(store.updates.latestVersions["feishu"], "0.9.1")
        XCTAssertEqual(store.updates.latestVersions["acp"], "0.10.0")
    }

    func testFetchUsageQuotaDelegatesToDaemonService() async throws {
        let daemon = FakeDaemonService(
            daemonURL: "http://127.0.0.1:20233",
            usageQuotaResult: "Claude 5h: 12%\n"
        )
        let store = makeStore(daemonService: daemon)
        let output = try await store.fetchUsageQuota()
        XCTAssertEqual(output, "Claude 5h: 12%\n")
    }

    func testUpgradeChannelCapsPackageSpecWhenNativeKernelUnsupported() async {
        let channels = RecordingChannelService(daemonURL: "http://127.0.0.1:20233")
        let dependencies = AppStoreDependencies(
            versionService: FakeVersionService(),
            upgradeService: FakeUpgradeService(),
            runtimeEnvironment: FakeRuntimeEnvironment(
                supportsNativeKernel: true,
                detectedSupportsNativeKernel: false
            ),
            makeDaemonService: { FakeDaemonService(daemonURL: $0) },
            makeChannelService: { _ in channels },
            makeDashboardRPCService: {
                FakeDashboardRPCService(
                    baseURL: $0,
                    systemStatusResponse: SystemStatus(sessions: [], health: HealthInfo(gateway: "ok", meta_session: "ok"), subconscious: nil, cadence: nil),
                    usageTotalsResponse: UsageTotalsResponse(totals: UsageTotals(total_cost_usd: 0, total_input_tokens: 0, total_output_tokens: 0, total_cache_read_tokens: 0, total_tool_calls: 0, cache: nil)),
                    jobListResponse: JobListResponse(jobs: []),
                    spineTailResponse: SpineTailResponse(events: []),
                    systemConfigResponse: SystemConfig(network: nil, sessions: nil, cadence: nil, transfer: nil, logging: nil, sdk: nil, paths: nil, subconscious: nil)
                )
            },
            makeSessionService: { FakeSessionService(daemonURL: $0) },
            makeSkillService: { FakeSkillService() }
        )
        let store = AppStore(
            runtime: RuntimeStore(daemonConfig: DaemonConfig(), feishuConfig: FeishuConfig()),
            dashboard: DashboardStore(),
            updates: UpdateStore(),
            command: CommandStore(),
            dependencies: dependencies
        )

        store.upgradeChannel("feishu")
        await fulfillment(of: [loadingFinishedExpectation(for: store)], timeout: 2)

        XCTAssertEqual(channels.upgradeCalls.map(\.type), ["feishu"])
        XCTAssertEqual(channels.upgradeCalls.map(\.supportsNativeKernel), [false])
    }

    func testEffectiveDaemonURLUsesLoopbackOnNativeKernel() {
        var config = DaemonConfig()
        config.daemonHost = "10.0.0.5"
        config.port = "20233"

        let legacyStore = AppStore(
            runtime: RuntimeStore(
                status: DaemonStatus(isRunning: true, version: "0.9.1", pid: "1", output: "", lastUpdated: .now),
                daemonConfig: config,
                feishuConfig: FeishuConfig()
            ),
            dashboard: DashboardStore(),
            updates: UpdateStore(),
            command: CommandStore(),
            dependencies: TestFactory.dependencies()
        )
        XCTAssertEqual(legacyStore.effectiveDaemonURL, "http://10.0.0.5:20233")

        let nativeStore = AppStore(
            runtime: RuntimeStore(
                status: DaemonStatus(isRunning: true, version: "0.10.0", pid: "1", output: "", lastUpdated: .now),
                daemonConfig: config,
                feishuConfig: FeishuConfig()
            ),
            dashboard: DashboardStore(),
            updates: UpdateStore(),
            command: CommandStore(),
            dependencies: TestFactory.dependencies()
        )
        XCTAssertEqual(nativeStore.effectiveDaemonURL, "http://127.0.0.1:20233")
    }

    func testReconfigureConnectionsReplacesServicesAndClearsDashboardEventState() {
        let runtime = RuntimeStore(
            daemonConfig: DaemonConfig(workDir: "", daemonHost: "127.0.0.1", port: "20233", logLevel: "info", permissionMode: "default"),
            feishuConfig: FeishuConfig()
        )
        let store = AppStore(runtime: runtime, dashboard: DashboardStore(events: [SpineEvent(id: "evt-1", type: "agent.result", session_key: nil, ts: nil, payload: nil)]), updates: UpdateStore(), command: CommandStore(), dependencies: TestFactory.dependencies())
        store.lastEventId = "evt-1"
        store.lastSeenBySession["session-1"] = .now

        store.runtime.daemonConfig = DaemonConfig(workDir: "", daemonHost: "localhost", port: "3000", logLevel: "info", permissionMode: "default")
        store.reconfigureConnectionsIfNeeded()

        XCTAssertEqual(store.daemonService.daemonURL, "http://localhost:3000")
        XCTAssertEqual(store.channelService.daemonURL, "http://localhost:3000")
        XCTAssertEqual(store.rpc.baseURL, "http://localhost:3000")
        XCTAssertTrue(store.dashboard.events.isEmpty)
        XCTAssertNil(store.lastEventId)
        XCTAssertTrue(store.lastSeenBySession.isEmpty)
    }

    private func loadingFinishedExpectation(for store: AppStore) -> XCTestExpectation {
        let expectation = XCTestExpectation(description: "command finished")
        Task {
            while store.command.isLoading {
                try? await Task.sleep(for: .milliseconds(10))
            }
            expectation.fulfill()
        }
        return expectation
    }

    private func makeConfigEntry(value: String, source: String) -> ConfigEntry {
        let data = """
        {"value":"\(value)","source":"\(source)"}
        """.data(using: .utf8)!
        return try! JSONDecoder().decode(ConfigEntry.self, from: data)
    }

    private func makeStore(
        daemonService: any DaemonServicing = FakeDaemonService(daemonURL: "http://127.0.0.1:20233"),
        channelService: any ChannelServicing = FakeChannelService(daemonURL: "http://127.0.0.1:20233"),
        dashboardService: any DashboardRPCServicing = FakeDashboardRPCService(
            baseURL: "http://127.0.0.1:20233",
            systemStatusResponse: SystemStatus(sessions: [], health: HealthInfo(gateway: "ok", meta_session: "ok"), subconscious: nil, cadence: nil),
            usageTotalsResponse: UsageTotalsResponse(totals: UsageTotals(total_cost_usd: 0, total_input_tokens: 0, total_output_tokens: 0, total_cache_read_tokens: 0, total_tool_calls: 0, cache: nil)),
            jobListResponse: JobListResponse(jobs: []),
            spineTailResponse: SpineTailResponse(events: []),
            systemConfigResponse: SystemConfig(network: nil, sessions: nil, cadence: nil, transfer: nil, logging: nil, sdk: nil, paths: nil, subconscious: nil)
        ),
        upgradeService: any UpgradeServicing = FakeUpgradeService(),
        sessionService: any SessionServicing = FakeSessionService(daemonURL: "http://127.0.0.1:20233"),
        skillService: any SkillServicing = FakeSkillService()
    ) -> AppStore {
        let dependencies = AppStoreDependencies(
            versionService: FakeVersionService(),
            upgradeService: upgradeService,
            runtimeEnvironment: FakeRuntimeEnvironment(),
            makeDaemonService: { _ in daemonService },
            makeChannelService: { _ in channelService },
            makeDashboardRPCService: { _ in dashboardService },
            makeSessionService: { _ in sessionService },
            makeSkillService: { skillService }
        )
        return AppStore(
            runtime: RuntimeStore(daemonConfig: DaemonConfig(), feishuConfig: FeishuConfig()),
            dashboard: DashboardStore(),
            updates: UpdateStore(),
            command: CommandStore(),
            dependencies: dependencies
        )
    }
}

private final class MutableRuntimeEnvironment: RuntimeEnvironmentProviding, @unchecked Sendable {
    var isDuoduoInstalled: Bool
    let hasBundledNode: Bool
    let hasSystemNode: Bool
    let supportsNativeKernel: Bool
    let installResult: String
    private(set) var installCallCount = 0

    init(
        isDuoduoInstalled: Bool,
        hasBundledNode: Bool,
        hasSystemNode: Bool,
        supportsNativeKernel: Bool = true,
        installResult: String = ""
    ) {
        self.isDuoduoInstalled = isDuoduoInstalled
        self.hasBundledNode = hasBundledNode
        self.hasSystemNode = hasSystemNode
        self.supportsNativeKernel = supportsNativeKernel
        self.installResult = installResult
    }

    func detectNativeKernelSupport() async -> Bool { supportsNativeKernel }

    func installDuoduo() async throws -> String {
        installCallCount += 1
        isDuoduoInstalled = true
        return installResult
    }
}

private final class RecordingChannelService: ChannelServicing, @unchecked Sendable {
    let daemonURL: String
    var startResult = ""
    var stopResult = ""
    private(set) var startCalls: [(type: String, env: [String: String])] = []
    private(set) var stopCalls: [String] = []
    private(set) var upgradeCalls: [(type: String, supportsNativeKernel: Bool)] = []

    init(daemonURL: String) {
        self.daemonURL = daemonURL
    }

    func getChannelStatus(_ channelType: String) async throws -> ChannelInfo {
        ChannelInfo(type: channelType, version: "0.1.0", isRunning: true, pid: "1")
    }

    func startChannel(_ channelType: String, extraEnv: [String: String]) async throws -> String {
        startCalls.append((channelType, extraEnv))
        return startResult
    }

    func stopChannel(_ channelType: String) async throws -> String {
        stopCalls.append(channelType)
        return stopResult
    }

    func upgradeChannel(_ channelType: String, supportsNativeKernel: Bool) async throws -> String {
        upgradeCalls.append((channelType, supportsNativeKernel))
        return ""
    }
    func installChannel(_ packageName: String) async throws -> String { "" }
    func syncChannel(_ packageName: String) async throws -> String { "" }
}

private final class RecordingSkillService: SkillServicing, @unchecked Sendable {
    var output: String
    var error: Error?
    private(set) var refreshCount = 0

    init(output: String = "", error: Error? = nil) {
        self.output = output
        self.error = error
    }

    func refreshSkills() async throws -> String {
        refreshCount += 1
        if let error { throw error }
        return output
    }
}

private final class RecordingUpgradeService: UpgradeServicing, @unchecked Sendable {
    let output: String
    private(set) var recordedDaemonInstalledVersion: String?
    private(set) var recordedChannels: [ChannelInfo] = []
    private(set) var recordedLatestVersions: [String: String] = [:]

    init(output: String) {
        self.output = output
    }

    func upgradeAll(
        daemonInstalledVersion: String,
        channels: [ChannelInfo],
        latestVersions: [String : String],
        supportsNativeKernel: Bool,
        restartDaemon: (String?) async throws -> String,
        checkDaemonStatus: () async throws -> DaemonStatus,
        stopChannel: (String) async throws -> String,
        syncChannel: (String) async throws -> String,
        startChannel: (String) async throws -> String,
        refreshSkills: () async throws -> String,
        onProgress: @escaping @Sendable (String, UpgradeTarget?) async -> Void
    ) async throws -> String {
        recordedDaemonInstalledVersion = daemonInstalledVersion
        recordedChannels = channels
        recordedLatestVersions = latestVersions
        return output
    }
}

private final class RecordingDaemonService: DaemonServicing, @unchecked Sendable {
    let daemonURL: String
    var newTokenResult = ""
    private(set) var newTokenCalls: [Bool] = []

    init(daemonURL: String) {
        self.daemonURL = daemonURL
    }

    func getStatus() async throws -> DaemonStatus { .empty }
    func getVersion() async throws -> String { "" }
    func start(extraEnv: [String: String]) async throws -> String { "" }
    func stop() async throws -> String { "" }
    func restart(
        extraEnv: [String: String],
        reason: String?,
        installedVersion: String?
    ) async throws -> String { "" }
    func newDaemonToken(force: Bool) async throws -> String {
        newTokenCalls.append(force)
        return newTokenResult
    }
    func usageQuota() async throws -> String { "" }
}
