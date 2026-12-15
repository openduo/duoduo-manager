import Foundation

// MARK: - RPC Wrapper

struct RPCResponse<T: Decodable>: Decodable {
    let jsonrpc: String
    let id: Int?
    let result: T?
    let error: RPCError?
}

struct RPCError: Decodable {
    let code: Int
    let message: String
}

// MARK: - system.status

struct SystemStatus: Decodable, Sendable {
    let sessions: [SessionInfo]
    let health: HealthInfo
    let subconscious: SubconsciousInfo?
    let cadence: CadenceInfo?
}

/// Decodes a JSON value that may be a plain string or an object with a `message` key.
/// Handles breaking changes where a field evolves from `String?` to `{message: String, at: String}?`.
struct FlexibleString: Decodable, Sendable {
    let value: String?

    init(from decoder: Decoder) throws {
        if let str = try? decoder.singleValueContainer().decode(String.self) {
            value = str
        } else if let obj = try? decoder.singleValueContainer().decode(MessageObject.self) {
            value = obj.message
        } else {
            value = nil
        }
    }

    private struct MessageObject: Decodable { let message: String }
}

struct SessionInfo: Decodable, Sendable, Identifiable {
    var id: String { session_key }
    let session_key: String
    let status: String
    let health: String?
    let last_event_at: String?
    let created_at: String?
    let last_error: FlexibleString?
    let cwd: String?
    let display_name: String?
    let runtime: String?
    /// `system.status` 0.8.1+: last served model and a stored `/model` that
    /// has not reached the runtime yet. Absent on older daemons.
    let model: SessionModelInfo?

    var lastErrorText: String? { last_error?.value }

    init(
        session_key: String,
        status: String,
        health: String?,
        last_event_at: String?,
        created_at: String?,
        last_error: FlexibleString?,
        cwd: String?,
        display_name: String?,
        runtime: String? = nil,
        model: SessionModelInfo? = nil
    ) {
        self.session_key = session_key
        self.status = status
        self.health = health
        self.last_event_at = last_event_at
        self.created_at = created_at
        self.last_error = last_error
        self.cwd = cwd
        self.display_name = display_name
        self.runtime = runtime
        self.model = model
    }
}

/// `system.status` sessions[].model (duoduo 0.8.1+, optional).
struct SessionModelInfo: Decodable, Sendable {
    let served: String?
    let pending: String?
}

// MARK: - duoduo session list

enum MainSessionRole: String, Decodable, Sendable, Equatable {
    case held
    case candidate
}

struct SessionRegistryEntry: Decodable, Sendable, Identifiable {
    var id: String { session_key }
    let session_key: String
    let display_name: String?
    let kind: String?
    let plane: String?
    let cwd: String?
    let last_event_at: String?
    let source_channel_id: String?
    let last_error: FlexibleString?
    let orphan: Bool?
    let runtime: String?
    let model: SessionModelInfo?
    /// Main-session role status (`held` | `candidate`, duoduo 0.8.7+).
    let main: MainSessionRole?
    let main_since: String?

    var lastErrorText: String? { last_error?.value }

    init(
        session_key: String,
        display_name: String?,
        kind: String?,
        plane: String?,
        cwd: String?,
        last_event_at: String?,
        source_channel_id: String?,
        last_error: FlexibleString?,
        orphan: Bool?,
        runtime: String? = nil,
        model: SessionModelInfo? = nil,
        main: MainSessionRole? = nil,
        main_since: String? = nil
    ) {
        self.session_key = session_key
        self.display_name = display_name
        self.kind = kind
        self.plane = plane
        self.cwd = cwd
        self.last_event_at = last_event_at
        self.source_channel_id = source_channel_id
        self.last_error = last_error
        self.orphan = orphan
        self.runtime = runtime
        self.model = model
        self.main = main
        self.main_since = main_since
    }

    static func fromActive(_ session: SessionInfo) -> SessionRegistryEntry {
        SessionRegistryEntry(
            session_key: session.session_key,
            display_name: session.display_name,
            kind: nil,
            plane: nil,
            cwd: session.cwd,
            last_event_at: session.last_event_at,
            source_channel_id: nil,
            last_error: session.last_error,
            orphan: nil,
            runtime: session.runtime,
            model: session.model,
            main: nil,
            main_since: nil
        )
    }
}

struct HealthInfo: Decodable, Sendable {
    let gateway: String
    let meta_session: String
}

struct SubconsciousInfo: Decodable, Sendable {
    let partitions: [SubconsciousPartition]
}

struct SubconsciousPartition: Decodable, Sendable, Identifiable {
    var id: String { name }
    let name: String
    let done: Bool
}

struct CadenceInfo: Decodable, Sendable {
    let last_tick: String?
    let interval_ms: Int
}

// MARK: - usage.get (mode: "totals")

struct UsageTotalsResponse: Decodable, Sendable {
    let totals: UsageTotals
}

struct UsageTotals: Decodable, Sendable {
    let total_cost_usd: Double?
    let total_input_tokens: Int?
    let total_output_tokens: Int?
    let total_cache_read_tokens: Int?
    let total_tool_calls: Int?
    let cache: CacheBreakdown?
}

struct CacheBreakdown: Decodable, Sendable {
    let anthropic: CacheProtocolStats?
    let codex: CacheProtocolStats?
    let grok: CacheProtocolStats?
    let agy: CacheProtocolStats?
    let pi: CacheProtocolStats?

    init(
        anthropic: CacheProtocolStats? = nil,
        codex: CacheProtocolStats? = nil,
        grok: CacheProtocolStats? = nil,
        agy: CacheProtocolStats? = nil,
        pi: CacheProtocolStats? = nil
    ) {
        self.anthropic = anthropic
        self.codex = codex
        self.grok = grok
        self.agy = agy
        self.pi = pi
    }

    /// Per-protocol blended prompt-cache hit rate:
    /// - Anthropic & Pi: `cache_read / (cache_read + cache_create + fresh_input)`
    /// - Codex & Grok: `cached_tokens / input_tokens`
    /// - Agy: `cache_read / (cache_read + fresh_input)` (`cache_create` is not summed)
    func blendedHitRate() -> Int? {
        let ant = anthropic ?? CacheProtocolStats()
        let cdn = codex ?? CacheProtocolStats()
        let grk = grok ?? CacheProtocolStats()
        let agyStats = agy ?? CacheProtocolStats()
        let piStats = pi ?? CacheProtocolStats()

        let agyTotal = (agyStats.cache_read_tokens ?? 0) + (agyStats.fresh_input_tokens ?? 0)
        let blendedSave = (ant.cache_read_tokens ?? 0)
            + (cdn.cached_tokens ?? 0)
            + (grk.cached_tokens ?? 0)
            + (agyStats.cache_read_tokens ?? 0)
            + (piStats.cache_read_tokens ?? 0)
        let blendedTotal = ant.anthropicStyleTotal
            + (cdn.input_tokens ?? 0)
            + (grk.input_tokens ?? 0)
            + agyTotal
            + piStats.anthropicStyleTotal

        guard blendedTotal > 0 else { return nil }
        return Int(round(Double(blendedSave) / Double(blendedTotal) * 100))
    }
}

struct CacheProtocolStats: Decodable, Sendable {
    let cache_read_tokens: Int?
    let cache_create_tokens: Int?
    let fresh_input_tokens: Int?
    let cached_tokens: Int?
    let input_tokens: Int?

    var anthropicStyleTotal: Int {
        (cache_read_tokens ?? 0) + (cache_create_tokens ?? 0) + (fresh_input_tokens ?? 0)
    }

    init(
        cache_read_tokens: Int? = nil,
        cache_create_tokens: Int? = nil,
        fresh_input_tokens: Int? = nil,
        cached_tokens: Int? = nil,
        input_tokens: Int? = nil
    ) {
        self.cache_read_tokens = cache_read_tokens
        self.cache_create_tokens = cache_create_tokens
        self.fresh_input_tokens = fresh_input_tokens
        self.cached_tokens = cached_tokens
        self.input_tokens = input_tokens
    }
}

// MARK: - job.list

struct JobListResponse: Decodable, Sendable {
    let jobs: [JobInfo]
}

struct JobInfo: Decodable, Sendable, Identifiable {
    let id: String
    let frontmatter: JobFrontmatter?
    let state: JobState?
}

struct JobFrontmatter: Decodable, Sendable {
    let cron: String?
    let cwd_rel: String?
    let runtime: String?
}

struct JobState: Decodable, Sendable {
    let last_result: String?
    let run_count: Int?
    let last_run_at: String?
}

// MARK: - spine.tail

struct SpineTailResponse: Decodable, Sendable {
    let events: [SpineEvent]
}

struct SpineEvent: Codable, Sendable, Identifiable {
    let id: String
    let type: String
    let session_key: String?
    let ts: String?
    let payload: EventPayload?
}

// MARK: - Event Payload

/// All fields optional to support different event types
struct EventPayload: Codable, Sendable {
    // agent.tool_use
    let tool_name: String?
    let input_summary: String?

    // agent.tool_result
    let is_error: Bool?
    let summary: String?

    // agent.result / agent.error / channel.sent
    let text: String?
    let partition: String?
    let attachments: [EventAttachment]?

    // route.deliver
    let source_session_key: String?
    let payload: DeliverPayload?

    // job events
    let job_id: String?
    let cron: String?
    let error: String?

    // source (meta events)
    let source: EventSource?

    /// Summary text for `channel.sent` events (`duoduo channel feishu send`):
    /// uses `text` when non-empty, falling back to `[file: ...]` for file sends.
    var sentSummaryText: String {
        if let text, !text.isEmpty {
            return text
        }
        let names = (attachments ?? [])
            .compactMap { $0.name?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return names.isEmpty ? "" : "[file: \(names.joined(separator: ", "))]"
    }
}

struct EventAttachment: Codable, Sendable {
    let name: String?
}

struct EventSource: Codable, Sendable {
    let kind: String?
    let name: String?
}

struct DeliverPayload: Codable, Sendable {
    let notify_content: String?
    let text: String?
}

// MARK: - system.config

struct SystemConfig: Decodable, Sendable {
    let network: [String: ConfigEntry]?
    let sessions: [String: ConfigEntry]?
    let cadence: [String: ConfigEntry]?
    let transfer: [String: ConfigEntry]?
    let logging: [String: ConfigEntry]?
    let sdk: [String: ConfigEntry]?
    let paths: [String: ConfigEntry]?
    let subconscious: SubconsciousConfig?
}

struct ConfigEntry: Decodable, Sendable {
    let value: String?
    let source: String?

    private enum CodingKeys: String, CodingKey { case value, source }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        source = try container.decodeIfPresent(String.self, forKey: .source)
        // value is heterogeneous: Int, Bool, String, or null
        let single = try? container.superDecoder(forKey: .value).singleValueContainer()
        if let v = try? single?.decode(String.self) { value = v }
        else if let v = try? single?.decode(Int.self) { value = String(v) }
        else if let v = try? single?.decode(Bool.self) { value = String(v) }
        else { value = nil }
    }
}

struct SubconsciousConfig: Decodable, Sendable {
    let partitions: [PartitionConfig]?
}

struct PartitionConfig: Decodable, Sendable, Identifiable {
    var id: String { name }
    let name: String
    let enabled: Bool
    let cooldown_ticks: Int?
    let max_duration_ms: Int?

    /// From duoduo v0.9.1, a partition without a positive `cooldown_ticks`
    /// is skipped by the scheduler even when `enabled` is true.
    var isScheduled: Bool {
        enabled && (cooldown_ticks ?? 0) > 0
    }
}

// MARK: - Config Metadata

enum ConfigMeta {
    static let groupOrder = ["network", "sessions", "cadence", "transfer", "logging", "sdk", "paths"]

    static let groupLabels: [String: String] = [
        "network": "Network", "sessions": "Sessions", "cadence": "Cadence",
        "transfer": "Transfer", "logging": "Logging", "sdk": "SDK & Models", "paths": "Paths",
        "subconscious": "Subconscious"
    ]

    static let msKeys: Set<String> = [
        "idle_ms", "interval_ms", "max_duration_ms"
    ]

    private static let envNames: [String: String] = [
        "port": "ALADUO_PORT", "daemon_host": "ALADUO_DAEMON_HOST",
        "max_concurrent_channel": "ALADUO_SESSION_MAX_CONCURRENT_CHANNEL", "max_concurrent_job": "ALADUO_SESSION_MAX_CONCURRENT_JOB",
        "idle_ms": "ALADUO_SESSION_IDLE_MS",
        "interval_ms": "ALADUO_CADENCE_INTERVAL_MS", "meta_max_quiet_ticks": "ALADUO_META_MAX_QUIET_TICKS",
        "notify_unconsumed_hours": "ALADUO_NOTIFY_UNCONSUMED_HOURS",
        "log_level": "ALADUO_LOG_LEVEL", "sdk_debug": "ALADUO_SDK_DEBUG", "log_session_lifecycle": "ALADUO_LOG_SESSION_LIFECYCLE",
        "log_runner_tool_events": "ALADUO_LOG_RUNNER_TOOL_EVENTS", "log_runner_thought_chunks": "ALADUO_LOG_RUNNER_THOUGHT_CHUNKS",
        "telemetry_enabled": "ALADUO_TELEMETRY_ENABLED",
        "permission_mode": "ALADUO_PERMISSION_MODE",
        "work_dir": "ALADUO_WORK_DIR", "kernel_dir": "ALADUO_KERNEL_DIR",
        "bootstrap_dir": "ALADUO_BOOTSTRAP_DIR", "meta_prompt_path": "ALADUO_META_PROMPT_PATH"
    ]

    static func resolveEnvName(group: String, key: String) -> String {
        if group == "sdk" {
            if let name = envNames[key] { return name }
            if key.hasPrefix("model_") { return "ANTHROPIC_DEFAULT_" + key.dropFirst(6).uppercased() }
            if key == "base_url" { return "ANTHROPIC_BASE_URL" }
            return key.uppercased()
        }
        return envNames[key] ?? ""
    }
}

// MARK: - SystemConfig Extensions

extension SystemConfig {
    func entries(for group: String) -> [String: ConfigEntry]? {
        switch group {
        case "network": return network
        case "sessions": return sessions
        case "cadence": return cadence
        case "transfer": return transfer
        case "logging": return logging
        case "sdk": return sdk
        case "paths": return paths
        default: return nil
        }
    }

    func buildDotEnv() -> String {
        var lines = ["# duoduo daemon configuration", "# Generated from system.config at \(ISO8601DateFormatter().string(from: Date()))", ""]
        for group in ConfigMeta.groupOrder {
            guard let entries = entries(for: group) else { continue }
            var groupLines: [String] = []
            for (key, entry) in entries.sorted(by: { $0.key < $1.key }) {
                let envName = ConfigMeta.resolveEnvName(group: group, key: key)
                guard !envName.isEmpty, entry.source != "unset", let val = entry.value else { continue }
                groupLines.append("\(envName)=\(val)")
            }
            if !groupLines.isEmpty {
                lines.append("# \(ConfigMeta.groupLabels[group] ?? group)")
                lines.append(contentsOf: groupLines)
                lines.append("")
            }
        }
        return lines.joined(separator: "\n")
    }
}
