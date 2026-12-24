import XCTest
@testable import DuoduoManager

final class DuoduoCompatTests: XCTestCase {
    func testMeetsMinimumWithReleaseAboveRC() {
        XCTAssertTrue(DuoduoCompat.meetsMinimum(installed: "0.5.0", minimum: "0.5.0-rc.1"))
    }

    func testMeetsMinimumRejectsOlderPrerelease() {
        XCTAssertFalse(DuoduoCompat.meetsMinimum(installed: "0.5.0-pre.22", minimum: "0.5.0-rc.1"))
    }

    func testMeetsMinimumUsesNumericOrderingWithinPrerelease() {
        XCTAssertTrue(DuoduoCompat.meetsMinimum(installed: "0.5.0-rc.10", minimum: "0.5.0-rc.2"))
        XCTAssertFalse(DuoduoCompat.meetsMinimum(installed: "0.5.0-rc.2", minimum: "0.5.0-rc.10"))
    }

    func testMeetsMinimumRejectsEmptyOrMalformedValues() {
        XCTAssertFalse(DuoduoCompat.meetsMinimum(installed: nil, minimum: "0.5.0-rc.1"))
        XCTAssertFalse(DuoduoCompat.meetsMinimum(installed: "", minimum: "0.5.0-rc.1"))
    }

    func testMinVersionForRestartReasonGatesBelowThreshold() {
        // The `--reason` flag on `daemon restart` shipped in v0.7.0; there
        // was no 0.6.x release that carried it (0.6.2 → 0.7.0). Older CLIs
        // reject it as an unknown argument. The gate must pass 0.7.0 and
        // reject everything older, including the never-released 0.6.3 (see #13).
        XCTAssertTrue(DuoduoCompat.meetsMinimum(
            installed: DuoduoCompat.minVersionForRestartReason,
            minimum: DuoduoCompat.minVersionForRestartReason
        ))
        XCTAssertTrue(DuoduoCompat.meetsMinimum(
            installed: "0.7.1",
            minimum: DuoduoCompat.minVersionForRestartReason
        ))
        XCTAssertFalse(DuoduoCompat.meetsMinimum(
            installed: "0.6.2",
            minimum: DuoduoCompat.minVersionForRestartReason
        ))
        XCTAssertFalse(DuoduoCompat.meetsMinimum(
            installed: "0.6.3",
            minimum: DuoduoCompat.minVersionForRestartReason
        ))
    }

    func testMinVersionForUnixSocketGatesBelowThreshold() {
        // The transport rework (unix socket + read-only TCP + remote
        // listener) shipped in v0.7.0; there was no 0.6.x release that
        // carried it (0.6.2 → 0.7.0). The gate must pass 0.7.0 and reject
        // everything older, including the never-released 0.6.3 (see #15).
        XCTAssertTrue(DuoduoCompat.meetsMinimum(
            installed: DuoduoCompat.minVersionForUnixSocket,
            minimum: DuoduoCompat.minVersionForUnixSocket
        ))
        XCTAssertTrue(DuoduoCompat.meetsMinimum(
            installed: "0.7.1",
            minimum: DuoduoCompat.minVersionForUnixSocket
        ))
        XCTAssertFalse(DuoduoCompat.meetsMinimum(
            installed: "0.6.2",
            minimum: DuoduoCompat.minVersionForUnixSocket
        ))
        XCTAssertFalse(DuoduoCompat.meetsMinimum(
            installed: "0.6.3",
            minimum: DuoduoCompat.minVersionForUnixSocket
        ))
    }

    func testRequiresV090BridgeUpgradeOnlyAcrossV080FloorIntoV091Plus() {
        XCTAssertTrue(DuoduoCompat.requiresV090BridgeUpgrade(installed: "0.6.0", target: "0.9.1"))
        XCTAssertTrue(DuoduoCompat.requiresV090BridgeUpgrade(installed: "0.7.1", target: "0.9.2"))
        XCTAssertTrue(DuoduoCompat.requiresV090BridgeUpgrade(installed: "0.7.1", target: "0.9.1-rc.1"))
        XCTAssertTrue(DuoduoCompat.requiresV090BridgeUpgrade(installed: "0.8.0-pre.1", target: "0.9.1"))
        XCTAssertFalse(DuoduoCompat.requiresV090BridgeUpgrade(installed: "0.8.0", target: "0.9.1"))
        XCTAssertFalse(DuoduoCompat.requiresV090BridgeUpgrade(installed: "0.8.10", target: "0.9.1"))
        XCTAssertFalse(DuoduoCompat.requiresV090BridgeUpgrade(installed: "0.6.0", target: "0.9.0"))
        XCTAssertFalse(DuoduoCompat.requiresV090BridgeUpgrade(installed: nil, target: "0.9.1"))
    }

    func testIsStrictlyOlderHandlesPrereleaseSuffixes() {
        XCTAssertTrue(DuoduoCompat.isStrictlyOlder("0.8.0-pre.1", than: "0.8.0"))
        XCTAssertFalse(DuoduoCompat.isStrictlyOlder("0.8.0", than: "0.8.0-pre.1"))
        XCTAssertFalse(DuoduoCompat.isStrictlyOlder("0.9.1", than: "0.9.1"))
        XCTAssertTrue(DuoduoCompat.isStrictlyOlder("0.9.0", than: "0.9.1-rc.1"))
    }

    func testChannelStatusParserIgnoresNamedInstancesForDefaultCard() {
        let output = """
        feishu: stopped
        package: @openduo/channel-feishu@0.9.1
        pid: n/a
        instance intl: running pid=54321
        """

        let info = ChannelService.parseChannelStatus("feishu", output)
        XCTAssertFalse(info.isRunning)
        XCTAssertEqual(info.version, "0.9.1")
        XCTAssertEqual(info.pid, "")
    }

    func testChannelStatusParserReadsRunningDefaultInstanceAndPrereleaseVersion() {
        let output = """
        feishu: running
        package: @openduo/channel-feishu@0.8.10-pre.1
        pid: 12345
        instance acme: stopped
        """

        let info = ChannelService.parseChannelStatus("feishu", output)
        XCTAssertTrue(info.isRunning)
        XCTAssertEqual(info.version, "0.8.10-pre.1")
        XCTAssertEqual(info.pid, "12345")
    }

    func testChannelNotInstalledRecognizesCurrentCliPhrasings() {
        XCTAssertTrue(ChannelService.isChannelNotInstalled("feishu not installed\n", channelType: "feishu"))
        XCTAssertTrue(ChannelService.isChannelNotInstalled("The feishu channel is not installed here.", channelType: "feishu"))
        XCTAssertTrue(ChannelService.isChannelNotInstalled("Channel plugin not installed: feishu", channelType: "feishu"))
        XCTAssertFalse(ChannelService.isChannelNotInstalled("feishu: stopped\npackage: @openduo/channel-feishu@0.9.1\n", channelType: "feishu"))
    }

    func testSessionAliasArgumentsAppendsMoveForMainOnV087Plus() {
        XCTAssertEqual(
            SessionService.aliasArguments(sessionKey: "lark:oc_1", name: "main", installedVersion: "0.8.7"),
            ["alias", "lark:oc_1", "main", "--move"]
        )
        XCTAssertEqual(
            SessionService.aliasArguments(sessionKey: "lark:oc_1", name: "main", installedVersion: "0.9.1"),
            ["alias", "lark:oc_1", "main", "--move"]
        )
        XCTAssertEqual(
            SessionService.aliasArguments(sessionKey: "lark:oc_1", name: "main", installedVersion: "0.8.6"),
            ["alias", "lark:oc_1", "main"]
        )
        XCTAssertEqual(
            SessionService.aliasArguments(sessionKey: "lark:oc_1", name: "Journal", installedVersion: "0.9.1"),
            ["alias", "lark:oc_1", "Journal"]
        )
        XCTAssertEqual(
            SessionService.aliasArguments(sessionKey: "lark:oc_1", name: "  ", installedVersion: "0.9.1"),
            ["alias", "lark:oc_1", "--clear"]
        )
    }

    func testMinVersionForNativeKernelAndIntelCompatibilityHelpers() {
        XCTAssertEqual(DuoduoCompat.minVersionForNativeKernel, "0.10.0")
        XCTAssertEqual(DuoduoCompat.lastIntelCompatibleVersion, "0.9.1")

        XCTAssertTrue(DuoduoCompat.isNativeKernel("0.10.0"))
        XCTAssertFalse(DuoduoCompat.isNativeKernel("0.9.1"))

        XCTAssertTrue(DuoduoCompat.supportsNativeKernel(isHostAppleSilicon: true, nodeArch: "arm64"))
        XCTAssertFalse(DuoduoCompat.supportsNativeKernel(isHostAppleSilicon: true, nodeArch: nil))
        XCTAssertFalse(DuoduoCompat.supportsNativeKernel(isHostAppleSilicon: true, nodeArch: ""))
        XCTAssertFalse(DuoduoCompat.supportsNativeKernel(isHostAppleSilicon: true, nodeArch: "x64"))
        XCTAssertFalse(DuoduoCompat.supportsNativeKernel(isHostAppleSilicon: false, nodeArch: "arm64"))

        XCTAssertEqual(DuoduoCompat.effectiveLatestVersion(rawLatest: "0.10.0", supportsNativeKernel: true), "0.10.0")
        XCTAssertEqual(DuoduoCompat.effectiveLatestVersion(rawLatest: "0.10.0", supportsNativeKernel: false), "0.9.1")
        XCTAssertEqual(DuoduoCompat.effectiveLatestVersion(rawLatest: "0.10.0-rc.1", supportsNativeKernel: false), "0.9.1")
        XCTAssertEqual(DuoduoCompat.effectiveLatestVersion(rawLatest: "0.9.0", supportsNativeKernel: false), "0.9.0")
        XCTAssertEqual(DuoduoCompat.effectiveLatestVersion(forPackage: "@openduo/duoduo", rawLatest: "0.10.0", supportsNativeKernel: false), "0.9.1")
        XCTAssertEqual(DuoduoCompat.effectiveLatestVersion(forPackage: "@openduo/channel-feishu", rawLatest: "0.10.0", supportsNativeKernel: false), "0.9.1")
        XCTAssertEqual(DuoduoCompat.effectiveLatestVersion(forPackage: "@openduo/channel-acp", rawLatest: "0.10.0", supportsNativeKernel: false), "0.10.0")

        XCTAssertEqual(DuoduoCompat.effectiveInstallPackageSpec("@openduo/duoduo", supportsNativeKernel: true), "@openduo/duoduo")
        XCTAssertEqual(DuoduoCompat.effectiveInstallPackageSpec("@openduo/duoduo", supportsNativeKernel: false), "@openduo/duoduo@0.9.1")
        XCTAssertEqual(DuoduoCompat.effectiveInstallPackageSpec("@openduo/channel-feishu", supportsNativeKernel: false), "@openduo/channel-feishu@0.9.1")
        XCTAssertEqual(DuoduoCompat.effectiveInstallPackageSpec("@openduo/channel-acp", supportsNativeKernel: false), "@openduo/channel-acp")
    }

    func testRequiresPostUpgradeRestartForNativeKernel() {
        XCTAssertTrue(DuoduoCompat.requiresPostUpgradeRestartForNativeKernel(installed: "0.9.1", target: "0.10.0"))
        XCTAssertTrue(DuoduoCompat.requiresPostUpgradeRestartForNativeKernel(installed: "0.9.1", target: "0.10.0-rc.1"))
        XCTAssertTrue(DuoduoCompat.requiresPostUpgradeRestartForNativeKernel(installed: "0.9.0", target: "0.10.2"))
        XCTAssertFalse(DuoduoCompat.requiresPostUpgradeRestartForNativeKernel(installed: "0.10.0", target: "0.10.1"))
        XCTAssertFalse(DuoduoCompat.requiresPostUpgradeRestartForNativeKernel(installed: "0.8.10", target: "0.9.1"))
        XCTAssertFalse(DuoduoCompat.requiresPostUpgradeRestartForNativeKernel(installed: nil, target: "0.10.0"))
    }
}
