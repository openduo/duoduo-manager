import XCTest
@testable import DuoduoManager

final class DashboardModelsTests: XCTestCase {
    func testRPCResponseDecodesResultPayload() throws {
        let data = """
        {
          "jsonrpc": "2.0",
          "id": 1,
          "result": {
            "jobs": [
              { "id": "job-1", "frontmatter": { "cron": "*/5 * * * *" }, "state": { "last_result": "success" } }
            ]
          }
        }
        """.data(using: .utf8)!

        let response = try JSONDecoder().decode(RPCResponse<JobListResponse>.self, from: data)

        XCTAssertEqual(response.jsonrpc, "2.0")
        XCTAssertEqual(response.id, 1)
        XCTAssertNil(response.error)
        XCTAssertEqual(response.result?.jobs.map(\.id), ["job-1"])
        XCTAssertEqual(response.result?.jobs.first?.state?.last_result, "success")
    }

    func testConfigEntryDecodesStringIntAndBoolValues() throws {
        let stringEntry = try decodeConfigEntry(#"{"value":"debug","source":"env"}"#)
        let intEntry = try decodeConfigEntry(#"{"value":20233,"source":"env"}"#)
        let boolEntry = try decodeConfigEntry(#"{"value":true,"source":"default"}"#)

        XCTAssertEqual(stringEntry.value, "debug")
        XCTAssertEqual(intEntry.value, "20233")
        XCTAssertEqual(boolEntry.value, "true")
    }

    func testBuildDotEnvMapsKnownGroupsAndSkipsRemovedOrUnsetValues() throws {
        let config = SystemConfig(
            network: [
                "port": try decodeConfigEntry(#"{"value":20233,"source":"env"}"#),
                "daemon_host": try decodeConfigEntry(#"{"value":"0.0.0.0","source":"env"}"#)
            ],
            sessions: nil,
            cadence: nil,
            transfer: [
                "notify_unconsumed_hours": try decodeConfigEntry(#"{"value":1,"source":"default"}"#)
            ],
            logging: [
                "log_level": try decodeConfigEntry(#"{"value":"info","source":"env"}"#),
                "telemetry_enabled": try decodeConfigEntry(#"{"value":false,"source":"env"}"#),
                "log_runner_tool_events": try decodeConfigEntry(#"{"value":true,"source":"env"}"#),
                "log_runner_thought_chunks": try decodeConfigEntry(#"{"value":true,"source":"env"}"#),
                "log_session_lifecycle": try decodeConfigEntry(#"{"value":true,"source":"env"}"#),
                "sdk_debug": try decodeConfigEntry(#"{"value":true,"source":"env"}"#)
            ],
            sdk: [
                "base_url": try decodeConfigEntry(#"{"value":"https://example.com","source":"env"}"#),
                "model_sonnet": try decodeConfigEntry(#"{"value":"glm-5","source":"env"}"#)
            ],
            paths: [
                "work_dir": try decodeConfigEntry(#"{"value":"/tmp/work","source":"env"}"#),
                "kernel_dir": try decodeConfigEntry(#"{"value":"/tmp/kernel","source":"default"}"#)
            ],
            subconscious: nil
        )

        let dotenv = config.buildDotEnv()

        XCTAssertTrue(dotenv.contains("ALADUO_PORT=20233"))
        XCTAssertTrue(dotenv.contains("ALADUO_NOTIFY_UNCONSUMED_HOURS=1"))
        XCTAssertTrue(dotenv.contains("ALADUO_LOG_LEVEL=info"))
        XCTAssertTrue(dotenv.contains("ALADUO_TELEMETRY_ENABLED=false"))
        XCTAssertTrue(dotenv.contains("ANTHROPIC_BASE_URL=https://example.com"))
        XCTAssertTrue(dotenv.contains("ANTHROPIC_DEFAULT_SONNET=glm-5"))
        XCTAssertTrue(dotenv.contains("ALADUO_WORK_DIR=/tmp/work"))
        XCTAssertTrue(dotenv.contains("ALADUO_KERNEL_DIR=/tmp/kernel"))
        XCTAssertFalse(dotenv.contains("ALADUO_DAEMON_HOST"))
        XCTAssertFalse(dotenv.contains("ALADUO_LOG_RUNNER_TOOL_EVENTS"))
        XCTAssertFalse(dotenv.contains("ALADUO_LOG_RUNNER_THOUGHT_CHUNKS"))
        XCTAssertFalse(dotenv.contains("ALADUO_LOG_SESSION_LIFECYCLE"))
        XCTAssertFalse(dotenv.contains("ALADUO_SDK_DEBUG"))
    }

    func testSessionInfoDecodesAgentRuntime() throws {
        let session = try JSONDecoder().decode(SessionInfo.self, from: Data(#"""
        {
          "session_key": "feishu:oc_1",
          "status": "active",
          "health": "ok",
          "last_event_at": null,
          "created_at": null,
          "last_error": null,
          "cwd": "/tmp",
          "display_name": "Ada",
          "runtime": "grok"
        }
        """#.utf8))

        XCTAssertEqual(session.runtime, "grok")
        XCTAssertNil(session.model)
        XCTAssertEqual(SessionRegistryEntry.fromActive(session).runtime, "grok")
        XCTAssertNil(SessionRegistryEntry.fromActive(session).model)
    }

    func testSessionInfoDecodesServedAndPendingModel() throws {
        let session = try JSONDecoder().decode(SessionInfo.self, from: Data(#"""
        {
          "session_key": "feishu:oc_1",
          "status": "active",
          "health": "ok",
          "last_event_at": null,
          "created_at": null,
          "last_error": null,
          "cwd": "/tmp",
          "display_name": "Ada",
          "runtime": "codex",
          "model": { "served": "gpt-5.6-sol", "pending": "gpt-5.4" }
        }
        """#.utf8))

        XCTAssertEqual(session.model?.served, "gpt-5.6-sol")
        XCTAssertEqual(session.model?.pending, "gpt-5.4")
        XCTAssertEqual(SessionRegistryEntry.fromActive(session).model?.served, "gpt-5.6-sol")
    }

    func testSessionInfoDecodesNullModelFields() throws {
        let session = try JSONDecoder().decode(SessionInfo.self, from: Data(#"""
        {
          "session_key": "feishu:oc_1",
          "status": "idle",
          "health": "ok",
          "last_event_at": null,
          "created_at": null,
          "cwd": null,
          "display_name": null,
          "runtime": "claude",
          "model": { "served": null, "pending": null }
        }
        """#.utf8))

        XCTAssertNil(session.model?.served)
        XCTAssertNil(session.model?.pending)
        XCTAssertNil(SharedPresentationFormatting.sessionModelCaption(session.model))
    }

    func testSessionInfoDecodesWhenRuntimeIsAbsent() throws {
        let session = try JSONDecoder().decode(SessionInfo.self, from: Data(#"""
        {
          "session_key": "feishu:oc_1",
          "status": "idle",
          "health": "ok",
          "last_event_at": null,
          "created_at": null,
          "cwd": null,
          "display_name": null
        }
        """#.utf8))

        XCTAssertNil(session.runtime)
    }

    func testSessionRegistryEntryDecodesOptionalRuntime() throws {
        let withRuntime = try JSONDecoder().decode(SessionRegistryEntry.self, from: Data(#"""
        {
          "session_key": "stdio:default",
          "display_name": "stdio",
          "kind": "channel",
          "runtime": "codex"
        }
        """#.utf8))
        let withoutRuntime = try JSONDecoder().decode(SessionRegistryEntry.self, from: Data(#"""
        {
          "session_key": "stdio:default",
          "kind": "channel"
        }
        """#.utf8))

        XCTAssertEqual(withRuntime.runtime, "codex")
        XCTAssertNil(withoutRuntime.runtime)
    }

    func testPartitionConfigRequiresCooldownTicksToBeScheduled() throws {
        let scheduled = try JSONDecoder().decode(PartitionConfig.self, from: Data(#"""
        { "name": "intuition-weaver", "enabled": true, "cooldown_ticks": 4, "max_duration_ms": 60000 }
        """#.utf8))
        let missingCooldown = try JSONDecoder().decode(PartitionConfig.self, from: Data(#"""
        { "name": "legacy-part", "enabled": true, "max_duration_ms": 60000 }
        """#.utf8))
        let zeroCooldown = try JSONDecoder().decode(PartitionConfig.self, from: Data(#"""
        { "name": "zero-part", "enabled": true, "cooldown_ticks": 0, "max_duration_ms": 60000 }
        """#.utf8))
        let disabled = try JSONDecoder().decode(PartitionConfig.self, from: Data(#"""
        { "name": "disabled-part", "enabled": false, "cooldown_ticks": 4, "max_duration_ms": 60000 }
        """#.utf8))

        XCTAssertTrue(scheduled.isScheduled)
        XCTAssertFalse(missingCooldown.isScheduled)
        XCTAssertFalse(zeroCooldown.isScheduled)
        XCTAssertFalse(disabled.isScheduled)
    }

    func testSessionRegistryEntryDecodesMainRoleFields() throws {
        let entry = try JSONDecoder().decode(SessionRegistryEntry.self, from: Data(#"""
        {
          "session_key": "lark:oc_main",
          "display_name": "main",
          "kind": "channel",
          "runtime": "agy",
          "main": "held",
          "main_since": "2026-12-01T00:00:00Z"
        }
        """#.utf8))

        XCTAssertEqual(entry.runtime, "agy")
        XCTAssertEqual(entry.main, .held)
        XCTAssertEqual(entry.main_since, "2026-12-01T00:00:00Z")
        XCTAssertEqual(SharedPresentationFormatting.mainSessionBadge(entry.main), "[main]")
        XCTAssertEqual(SharedPresentationFormatting.mainSessionBadge(.candidate), "[main?]")
        XCTAssertNotNil(SharedPresentationFormatting.mainSessionSinceCaption(role: entry.main, since: entry.main_since))
        XCTAssertNil(SharedPresentationFormatting.mainSessionSinceCaption(role: .candidate, since: entry.main_since))
    }

    func testChannelSentPayloadSummarizesTextOrAttachments() throws {
        let textEvent = try JSONDecoder().decode(SpineEvent.self, from: Data(#"""
        {
          "id": "evt-1",
          "type": "channel.sent",
          "session_key": "lark:oc_1",
          "ts": "2026-12-14T00:00:00Z",
          "payload": { "text": "hello group" }
        }
        """#.utf8))
        let fileEvent = try JSONDecoder().decode(SpineEvent.self, from: Data(#"""
        {
          "id": "evt-2",
          "type": "channel.sent",
          "session_key": "lark:oc_1",
          "ts": "2026-12-14T00:00:01Z",
          "payload": { "attachments": [{ "name": "report.pdf" }, { "name": "chart.png" }] }
        }
        """#.utf8))

        XCTAssertEqual(textEvent.payload?.sentSummaryText, "hello group")
        XCTAssertEqual(fileEvent.payload?.sentSummaryText, "[file: report.pdf, chart.png]")
    }

    private func decodeConfigEntry(_ json: String) throws -> ConfigEntry {
        try JSONDecoder().decode(ConfigEntry.self, from: Data(json.utf8))
    }
}
