# duoduo Env Reference

This document is a manual reference for `duoduo-manager`. The app only edits a small basic subset of env keys. If you need more, edit `~/.config/duoduo/.env` directly (or `~/.config/duoduo/feishu.<name>.env` for named Feishu instances) or extend the app later.

Version baseline:
- `@openduo/duoduo@0.10.0`
- `@openduo/channel-feishu@0.10.0`
- `@openduo/protocol@0.10.0`

## Managed By duoduo-manager

Daemon:
- `ALADUO_WORK_DIR`
- `ALADUO_PORT`
- `ALADUO_LOG_LEVEL`
- `ALADUO_PERMISSION_MODE`

(Pre-`v0.10.0` installs only: `ALADUO_DAEMON_HOST`, `ALADUO_REMOTE_PORT`, and `ALADUO_DAEMON_TOKEN` generated/rotated via `duoduo daemon token new [--force]`. Removed in `v0.10.0` when the native Rust kernel switched daemon management to the local unix socket only.)

Feishu:
- `FEISHU_APP_ID`
- `FEISHU_APP_SECRET`
- `FEISHU_DOMAIN`
- `FEISHU_DM_POLICY`
- `FEISHU_GROUP_POLICY`
- `FEISHU_REQUIRE_MENTION`
- `FEISHU_BOT_OWNER`
- `FEISHU_ALLOW_FROM`
- `FEISHU_ALLOW_GROUPS`

## Full Daemon Env Reference

- `ALADUO_WORK_DIR`
- `ALADUO_PORT`
- `ALADUO_DAEMON_SOCKET`
- `ALADUO_DEFAULT_RUNTIME` (`claude` | `codex` | `grok` | `agy` | `pi`)
- `ALADUO_LOG_LEVEL`
- `ALADUO_TELEMETRY_ENABLED`
- `ALADUO_PERMISSION_MODE`
- `ALADUO_SESSION_MAX_CONCURRENT_CHANNEL`
- `ALADUO_SESSION_MAX_CONCURRENT_JOB`
- `ALADUO_SESSION_IDLE_MS`
- `ALADUO_CADENCE_INTERVAL_MS`
- `ALADUO_META_MAX_QUIET_TICKS`
- `ALADUO_NOTIFY_UNCONSUMED_HOURS`
- `ALADUO_SPINE_INDEX_RETENTION_DAYS`
- `ALADUO_CODEX_SANDBOX` (set `danger-full-access` for Codex `send`/`ask` and `duoduo channel cli send`)
- `ALADUO_CLAUDE_AUTH_SOURCE`
- `CLAUDE_CODE_EXECUTABLE` (only overrides the packaged Claude Code `2.1.354` binary when explicitly set)

Experimental flags (default off):
- `ALADUO_EXP_MEMORY_CHECK`
- `ALADUO_EXP_MEMORY_FORGET`

Common runtime or path overrides you may also see:
- `ALADUO_HOME`
- `ALADUO_RUNTIME_DIR`
- `ALADUO_KERNEL_DIR`
- `ALADUO_BOOTSTRAP_DIR`
- `ALADUO_META_PROMPT_PATH`
- `ALADUO_DAEMON_URL`
- `DUODUO_NODE_BIN`

## Full Feishu Env Reference

- `FEISHU_APP_ID`
- `FEISHU_APP_SECRET`
- `FEISHU_DOMAIN` (`feishu` | `lark`)
- `FEISHU_LOCALE`
- `FEISHU_DM_POLICY` (`open` | `allowlist`)
- `FEISHU_GROUP_POLICY` (`open` | `allowlist` | `disabled`)
- `FEISHU_REQUIRE_MENTION`
- `FEISHU_BOT_OWNER`
- `FEISHU_ALLOW_FROM`
- `FEISHU_ALLOW_GROUPS`
- `FEISHU_GROUP_CMD_USERS`
- `FEISHU_RENDER_MODE` (`auto` | `raw` | `card`)
- `FEISHU_STREAMING_CARD`
- `FEISHU_REACTION_NOTIFICATIONS`
- `FEISHU_BOT_OPEN_ID`
- `FEISHU_LOG_LEVEL`
- `FEISHU_TEXT_CHUNK_LIMIT`
- `FEISHU_MESSAGE_CACHE_DIR`

## Removed Upstream Keys

Leftover values in `.env` are ignored by upstream, so nothing fails to parse, but they no longer have any effect:
- Removed in `v0.8.0`: `ALADUO_EXP_FEISHU_CARD_FOOTER`, `ALADUO_EXP_FEISHU_PROCESS_CARD`, `ALADUO_EXP_FEISHU_KEEP_PROCESS_CARD` (process card moved to `feishu.process_card` in channel config).
- Removed in `v0.9.1`: `FEISHU_GROUP_CONTEXT_REMINDER`, `FEISHU_CS_*` (control-plane mode), `ALADUO_LOG_LATENCY_STAGES`, `ALADUO_SESSION_HEARTBEAT_MS`, `ALADUO_AUTH_SOURCE`, `ALADUO_RUNTIME_LOCK_HEARTBEAT_MS`, `ALADUO_PULL_LIMIT`, `ALADUO_PULL_WAIT_MS`, `ALADUO_SUBSCRIBE_REPLAY_LIMIT`.
- Removed in `v0.10.0`: `ALADUO_LOG_RUNNER_TOOL_EVENTS`, `ALADUO_LOG_RUNNER_THOUGHT_CHUNKS`, `ALADUO_LOG_SESSION_LIFECYCLE`, `ALADUO_SDK_DEBUG`, `ALADUO_DAEMON_HOST`, `ALADUO_REMOTE_PORT`, and `duoduo daemon token new`. (`ALADUO_DAEMON_URL` and `ALADUO_DAEMON_TOKEN` remain client-side only for talking to pre-`0.10.0` daemons.)

## Notes

- `duoduo-manager` preserves any env keys outside the basic managed subset.
- Saving from the app will only update the keys listed in `Managed By duoduo-manager`.
- Named Feishu instances (`--instance <name>`) read only `~/.config/duoduo/feishu.<name>.env` (mode `0600`) and do not inherit `FEISHU_*` keys from `~/.config/duoduo/.env`.
- `v0.10.0` runtime changes to keep in mind:
  - Apple Silicon (`darwin-arm64`) only for the native Rust kernel; Intel Macs and Rosetta Node.js stay capped at `v0.9.1`.
  - Node.js 22+ is still required for the CLI and channel plugins.
  - On macOS, after restarting into the native kernel via `duoduo daemon restart`, if privacy grants (e.g. Full Disk Access / Accessibility) were given to Node rather than the app, grant them again.
  - Pi is no longer bundled; install the Pi CLI separately if using `ALADUO_DEFAULT_RUNTIME=pi`.
  - Packaged Claude Code `2.1.354` is used by default; `CLAUDE_CODE_EXECUTABLE` only overrides when explicitly set.
  - `ANTHROPIC_AUTH_TOKEN` paired with a custom `ANTHROPIC_BASE_URL` no longer sends `x-api-key`.
  - Codex `send`/`ask` and `duoduo channel cli send` require `ALADUO_CODEX_SANDBOX=danger-full-access`.
