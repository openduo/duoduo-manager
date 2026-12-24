import Foundation

@MainActor
@Observable
final class UpdateStore {
    var latestVersions: [String: String]
    var appLatestVersion: String?
    var supportsNativeKernel: Bool?

    init(
        latestVersions: [String: String] = [:],
        appLatestVersion: String? = nil,
        supportsNativeKernel: Bool? = nil
    ) {
        self.latestVersions = latestVersions
        self.appLatestVersion = appLatestVersion
        self.supportsNativeKernel = supportsNativeKernel
    }
}
