import Foundation

/// Single source of truth for compatibility constants tied to specific
/// upstream `@openduo/duoduo` capabilities. When a capability lands in a
/// new duoduo version, update the corresponding `min*` constant here —
/// no other file should hardcode these version numbers.
enum DuoduoCompat {
    /// Environment variable the upstream `bin/duoduo` wrapper reads to
    /// pin a specific Node.js binary, bypassing PATH-based resolution.
    /// See openduo/duoduo#50.
    static let nodeBinEnvVar = "DUODUO_NODE_BIN"

    /// Minimum installed duoduo version that accepts a `--reason` flag on
    /// `daemon restart`. Below this, passing the flag is a hard error
    /// (unknown argument), so callers must gate on this version before
    /// building the flag — see `DaemonService.restart(reason:)`.
    ///
    /// Shipped in v0.7.0 (no 0.6.x release carried it; 0.6.2 → 0.7.0).
    static let minVersionForRestartReason = "0.7.0"

    /// Minimum installed duoduo version with the daemon transport rework:
    /// the write surface (and `/ws`) moved to a unix socket; the TCP port
    /// (`127.0.0.1:20233`) became read-only; remote full access is opt-in
    /// and bearer-authenticated; `ALADUO_DAEMON_HOST` was redefined from
    /// "main port bind address" to "remote listener address selector",
    /// paired with `ALADUO_REMOTE_PORT` + `ALADUO_DAEMON_TOKEN` (see #15).
    ///
    /// Below this version a non-loopback `ALADUO_DAEMON_HOST` still selects
    /// the (then full-access) main port, so manager must not surface the
    /// new remote-access UI nor the non-loopback host warning before the
    /// gate passes. Shipped in v0.7.0 (no 0.6.x release carried it).
    static let minVersionForUnixSocket = "0.7.0"

    /// Minimum installed duoduo version that honors `DUODUO_NODE_BIN`.
    /// Below this, exporting the variable is a silent no-op (older
    /// wrappers ignore it), so injection is always backward-safe — but
    /// any feature that *depends* on the wrapper actually using it must
    /// gate on this version.
    ///
    /// Set to the first tagged 0.5.0 release candidate that includes
    /// the wrapper change merged in 0.5.0-pre.22.
    static let minVersionForNodeBinEnv = "0.5.0-rc.1"

    /// Minimum installed duoduo version that can upgrade directly to 0.9.1+.
    /// v0.9.1 dropped one-shot boot migrations for installs older than 0.8.0;
    /// hosts below this floor must upgrade to `bridgeVersionForPreV080Upgrade`
    /// (`0.9.0`) and boot the daemon once before moving to 0.9.1 or later.
    static let minVersionForDirectV091Upgrade = "0.8.0"

    /// First duoduo release that requires the `0.8.0` upgrade floor.
    static let firstVersionRequiringV080Floor = "0.9.1"

    /// Intermediate release used to run pre-0.8.0 one-shot boot migrations
    /// before continuing to 0.9.1+.
    static let bridgeVersionForPreV080Upgrade = "0.9.0"

    /// Minimum installed duoduo version that reserves the `main` session alias
    /// and accepts `--move` on `duoduo session alias <key> main --move`.
    static let minVersionForMainSessionMove = "0.8.7"

    /// First duoduo release backed by the native Rust daemon kernel.
    /// Ships only for Apple Silicon on macOS (`darwin-arm64`), removes the
    /// remote management listener (`ALADUO_DAEMON_HOST` / `ALADUO_REMOTE_PORT`
    /// / `duoduo daemon token new`), refuses archiving the `main` session, and
    /// adds `duoduo console` + `duoduo usage quota`.
    static let minVersionForNativeKernel = "0.10.0"

    /// Last duoduo (and paired Feishu channel) release supporting Intel Macs
    /// and Node.js running under Rosetta.
    static let lastIntelCompatibleVersion = "0.9.1"

    /// Packages whose v0.10.0+ releases must stay capped at
    /// `lastIntelCompatibleVersion` when the host/Node cannot run the native
    /// Apple Silicon kernel.
    private static let intelCappedPackages: Set<String> = [
        "@openduo/duoduo",
        "@openduo/channel-feishu"
    ]

    /// True when the current macOS host is Apple Silicon running natively
    /// (not Intel hardware and not a Rosetta-translated process).
    static var isHostAppleSilicon: Bool {
        #if os(macOS)
        var arm64Flag: Int32 = 0
        var arm64Size = MemoryLayout<Int32>.size
        let hasArm64 = sysctlbyname("hw.optional.arm64", &arm64Flag, &arm64Size, nil, 0) == 0 && arm64Flag == 1

        var translatedFlag: Int32 = 0
        var translatedSize = MemoryLayout<Int32>.size
        let isTranslated = sysctlbyname("sysctl.proc_translated", &translatedFlag, &translatedSize, nil, 0) == 0 && translatedFlag == 1

        return hasArm64 && !isTranslated
        #else
        return false
        #endif
    }

    /// True when `installedVersion` uses the v0.10.0+ native Rust kernel.
    static func isNativeKernel(_ installedVersion: String?) -> Bool {
        meetsMinimum(installed: installedVersion, minimum: minVersionForNativeKernel)
    }

    /// True when a `node` runtime on Apple Silicon reports `arm64`.
    /// Fails closed (`false`) when `nodeArch` is missing or empty so a failed
    /// arch probe cannot accidentally install v0.10.0+ under Rosetta.
    static func supportsNativeKernel(isHostAppleSilicon: Bool, nodeArch: String?) -> Bool {
        guard isHostAppleSilicon else { return false }
        guard let nodeArch = nodeArch?.trimmingCharacters(in: .whitespacesAndNewlines), !nodeArch.isEmpty else {
            return false
        }
        return nodeArch == "arm64"
    }

    /// Caps `rawLatest` at `lastIntelCompatibleVersion` on hosts/Node builds
    /// that cannot run the native v0.10.0+ kernel.
    static func effectiveLatestVersion(rawLatest: String, supportsNativeKernel: Bool) -> String {
        guard !supportsNativeKernel, !rawLatest.isEmpty else { return rawLatest }
        if meetsTriple(installed: rawLatest, minimum: minVersionForNativeKernel) {
            return lastIntelCompatibleVersion
        }
        return rawLatest
    }

    /// Package-aware wrapper around `effectiveLatestVersion(rawLatest:supportsNativeKernel:)`:
    /// only packages in `intelCappedPackages` are capped on Intel/Rosetta hosts.
    static func effectiveLatestVersion(
        forPackage packageName: String,
        rawLatest: String,
        supportsNativeKernel: Bool
    ) -> String {
        guard intelCappedPackages.contains(packageName) else { return rawLatest }
        return effectiveLatestVersion(rawLatest: rawLatest, supportsNativeKernel: supportsNativeKernel)
    }

    /// Returns the npm package spec to install on this host, pinning
    /// Intel-incompatible packages to `lastIntelCompatibleVersion` when needed.
    static func effectiveInstallPackageSpec(_ packageName: String, supportsNativeKernel: Bool) -> String {
        guard !supportsNativeKernel, intelCappedPackages.contains(packageName) else {
            return packageName
        }
        return "\(packageName)@\(lastIntelCompatibleVersion)"
    }

    /// True when upgrading directly from `installed` to `target` would cross
    /// the v0.9.1 migration floor (`< 0.8.0` → `>= 0.9.1`, including `0.9.1-*`
    /// pre-releases), requiring an intermediate install and daemon boot on
    /// `0.9.0` first.
    static func requiresV090BridgeUpgrade(installed: String?, target: String) -> Bool {
        guard let installed, !installed.isEmpty, !target.isEmpty else { return false }
        let isBelowFloor = !meetsMinimum(installed: installed, minimum: minVersionForDirectV091Upgrade)
        let targetsPostFloor = meetsTriple(installed: target, minimum: firstVersionRequiringV080Floor)
        return isBelowFloor && targetsPostFloor
    }

    /// True when crossing from `< 0.10.0` into `>= 0.10.0` (including `0.10.0-*`
    /// pre-releases). When a pre-0.10 CLI runs `duoduo upgrade`, launchd keeps
    /// starting the daemon via Node until `duoduo daemon restart` is run once
    /// with the newly installed 0.10.0+ CLI.
    static func requiresPostUpgradeRestartForNativeKernel(installed: String?, target: String) -> Bool {
        guard let installed, !installed.isEmpty, !target.isEmpty else { return false }
        let isBelowNative = !meetsMinimum(installed: installed, minimum: minVersionForNativeKernel)
        let targetsNative = meetsTriple(installed: target, minimum: minVersionForNativeKernel)
        return isBelowNative && targetsNative
    }

    /// Semver-aware `<` comparison that handles pre-release suffixes properly
    /// (e.g. `0.8.0-pre.1 < 0.8.0`, unlike `String.compare(..., options: .numeric)`).
    static func isStrictlyOlder(_ installed: String, than latest: String) -> Bool {
        guard !installed.isEmpty, !latest.isEmpty, installed != latest else { return false }
        return meetsMinimum(installed: latest, minimum: installed)
            && !meetsMinimum(installed: installed, minimum: latest)
    }

    /// Returns true if `installed` is at or above `minimum` under a
    /// simplified semver order: compare the numeric `MAJOR.MINOR.PATCH`
    /// triple first; if equal, a build with a pre-release suffix
    /// (e.g. `-pre.22`, `-rc.1`) is considered earlier than the same
    /// triple with no suffix; pre-release suffixes against each other
    /// are compared with numeric-aware string ordering — `String.compare`
    /// with `.numeric`, so `rc.10 > rc.2` and `pre.22 > pre.9` work
    /// correctly. Different pre-release prefixes (e.g. `pre.*` vs
    /// `rc.*`) fall back to alphabetical order, which happens to give
    /// the desired `pre < rc` ordering. Empty / unparseable inputs
    /// return false (assume too old).
    static func meetsMinimum(installed: String?, minimum: String) -> Bool {
        guard let installed, !installed.isEmpty else { return false }
        let lhs = parseVersion(installed)
        let rhs = parseVersion(minimum)
        if lhs.triple != rhs.triple {
            return lhs.triple.lexicographicallyPrecedes(rhs.triple) == false
        }
        switch (lhs.preRelease, rhs.preRelease) {
        case (nil, nil): return true
        case (nil, _?): return true   // released > any pre-release of same triple
        case (_?, nil): return false  // pre-release < released of same triple
        case let (l?, r?): return l.compare(r, options: .numeric) != .orderedAscending
        }
    }

    private static func meetsTriple(installed: String, minimum: String) -> Bool {
        let targetTriple = parseVersion(installed).triple
        let floorTriple = parseVersion(minimum).triple
        return !targetTriple.lexicographicallyPrecedes(floorTriple)
    }

    private static func parseVersion(_ raw: String) -> (triple: [Int], preRelease: String?) {
        let parts = raw.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let core = String(parts[0])
        let preRelease = parts.count > 1 ? String(parts[1]) : nil
        let triple = core.split(separator: ".").prefix(3).map { Int($0) ?? 0 }
        let padded = triple + Array(repeating: 0, count: max(0, 3 - triple.count))
        return (padded, preRelease)
    }
}
