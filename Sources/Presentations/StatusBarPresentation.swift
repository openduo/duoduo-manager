import SwiftUI

struct SummaryRowData {
    let title: String
    let detail: String
    let state: String
    let tint: Color
}

struct StatusBarPresentationBundle {
    let header: StatusHeaderPresentation
    let topology: StatusTopologyPresentation
    let daemonCard: StatusServiceCardPresentation
    let operations: StatusOperationsPresentation
    let stream: StatusRuntimeStreamPresentation
    let execution: StatusExecutionPresentation
    let footer: StatusFooterPresentation
}

struct StatusOperationsPresentation {
    let title: String
    let showConsoleAndQuota: Bool
    let openConsoleTitle: String
    let usageQuotaTitle: String
    let installSkillsTitle: String
    let isDisabled: Bool
}

struct StatusQuotaPresentation {
    let title: String
    let isLoading: Bool
    let bodyText: String
    let isError: Bool
    let isEmpty: Bool
    let copyText: String
    let copyTitle: String
    let refreshTitle: String
    let closeTitle: String
}

struct StatusHeaderPresentation {
    let runtimeLive: Bool
    let controlBusy: Bool
    let eventCount: Int
    let showAppUpdate: Bool
    let appVersion: String
    let showRuntimeUpdate: Bool
    let isLoading: Bool
    let currentVersion: String
}

struct StatusTopologyPresentation {
    let endpoint: String
    let runtimeHost: String
    let system: String
    let systemTint: Color
    let load: String
    let loadTint: Color
    let subconsciousRows: [SummaryRowData]
}

struct StatusServiceCardPresentation {
    let icon: String
    let name: String
    let version: String
    let hasUpdate: Bool
    let latestVersion: String
    let pid: String
    let isRunning: Bool
    let isLoading: Bool
    let isUpdating: Bool
}

struct StatusInstallCardPresentation {
    let iconName: String
    let name: String
    let packageName: String
    let isLoading: Bool
    let isBusy: Bool
    let actionTitle: String
}

struct StatusRuntimeStreamPresentation {
    let hint: String
    let recentEvents: [SpineEvent]
    let expandedEventIDs: Set<String>
}

struct StatusExecutionPresentation {
    let hint: String
    let sessionCaption: String
    let jobCaption: String
    let sessionRows: [SummaryRowData]
    let jobRows: [SummaryRowData]
}

struct StatusFooterPresentation {
    let costValue: String
    let tokenValue: String
    let cacheValue: String
    let toolsValue: String
    let statusMessage: String?
    let statusIsError: Bool
}
