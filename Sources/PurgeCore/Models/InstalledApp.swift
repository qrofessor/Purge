import Foundation

public struct InstalledApp: Identifiable, Hashable, Sendable {
    public let id: String
    public let bundleURL: URL
    public let name: String
    public let cfBundleName: String?
    public let bundleID: String?
    public let teamID: String?
    public let version: String?
    public let buildVersion: String?
    public let executableName: String?
    public let executableURL: URL?
    public let appGroups: [String]
    public let keychainGroups: [String]
    public let sizeBytes: Int64?
    public let lastUsedDate: Date?
    public let installDate: Date?
    public let isRunning: Bool
    public let isAppleApp: Bool
    public let isSystemProtected: Bool
    public let isExternalDrop: Bool
    public let homebrewCask: String?

    public init(
        bundleURL: URL,
        name: String,
        cfBundleName: String? = nil,
        bundleID: String? = nil,
        teamID: String? = nil,
        version: String? = nil,
        buildVersion: String? = nil,
        executableName: String? = nil,
        executableURL: URL? = nil,
        appGroups: [String] = [],
        keychainGroups: [String] = [],
        sizeBytes: Int64? = nil,
        lastUsedDate: Date? = nil,
        installDate: Date? = nil,
        isRunning: Bool = false,
        isAppleApp: Bool = false,
        isSystemProtected: Bool = false,
        isExternalDrop: Bool = false,
        homebrewCask: String? = nil
    ) {
        let standardized = bundleURL.standardizedFileURL
        self.id = standardized.path
        self.bundleURL = standardized
        self.name = name
        self.cfBundleName = cfBundleName
        self.bundleID = bundleID
        self.teamID = teamID
        self.version = version
        self.buildVersion = buildVersion
        self.executableName = executableName
        self.executableURL = executableURL
        self.appGroups = appGroups
        self.keychainGroups = keychainGroups
        self.sizeBytes = sizeBytes
        self.lastUsedDate = lastUsedDate
        self.installDate = installDate
        self.isRunning = isRunning
        self.isAppleApp = isAppleApp
        self.isSystemProtected = isSystemProtected
        self.isExternalDrop = isExternalDrop
        self.homebrewCask = homebrewCask
    }

    public var displayVersion: String {
        switch (version, buildVersion) {
        case let (v?, b?) where !v.isEmpty && !b.isEmpty && v != b:
            return "\(v) (\(b))"
        case let (v?, _) where !v.isEmpty:
            return v
        case let (_, b?) where !b.isEmpty:
            return "Build \(b)"
        default:
            return "Unknown version"
        }
    }

    public var vendorPrefix: String? {
        guard let bundleID else { return nil }
        let parts = bundleID.lowercased().split(separator: ".").map(String.init)
        guard parts.count >= 3 else { return nil }
        let genericTLDs: Set<String> = ["com", "org", "net", "io", "dev", "app", "co", "me", "de", "uk", "fr", "nl", "ch", "se", "au", "ca", "jp", "cn", "ru", "eu", "ai", "sh"]
        guard genericTLDs.contains(parts[0]) else { return nil }
        let vendor = parts[1]
        guard vendor.count >= 3 else { return nil }
        let ignoredVendors: Set<String> = ["apple", "app", "mac", "desktop", "client", "software", "apps", "local", "example", "test", "homebrew", "github"]
        guard !ignoredVendors.contains(vendor) else { return nil }
        return "\(parts[0]).\(vendor)"
    }

    public var isUninstallBlocked: Bool {
        isAppleApp || isSystemProtected
    }

    public func withSize(_ newSize: Int64?) -> InstalledApp {
        InstalledApp(
            bundleURL: bundleURL,
            name: name,
            cfBundleName: cfBundleName,
            bundleID: bundleID,
            teamID: teamID,
            version: version,
            buildVersion: buildVersion,
            executableName: executableName,
            executableURL: executableURL,
            appGroups: appGroups,
            keychainGroups: keychainGroups,
            sizeBytes: newSize,
            lastUsedDate: lastUsedDate,
            installDate: installDate,
            isRunning: isRunning,
            isAppleApp: isAppleApp,
            isSystemProtected: isSystemProtected,
            isExternalDrop: isExternalDrop,
            homebrewCask: homebrewCask
        )
    }

    public func withRunning(_ running: Bool) -> InstalledApp {
        InstalledApp(
            bundleURL: bundleURL,
            name: name,
            cfBundleName: cfBundleName,
            bundleID: bundleID,
            teamID: teamID,
            version: version,
            buildVersion: buildVersion,
            executableName: executableName,
            executableURL: executableURL,
            appGroups: appGroups,
            keychainGroups: keychainGroups,
            sizeBytes: sizeBytes,
            lastUsedDate: lastUsedDate,
            installDate: installDate,
            isRunning: running,
            isAppleApp: isAppleApp,
            isSystemProtected: isSystemProtected,
            isExternalDrop: isExternalDrop,
            homebrewCask: homebrewCask
        )
    }

    public func withHomebrewCask(_ cask: String?) -> InstalledApp {
        InstalledApp(
            bundleURL: bundleURL,
            name: name,
            cfBundleName: cfBundleName,
            bundleID: bundleID,
            teamID: teamID,
            version: version,
            buildVersion: buildVersion,
            executableName: executableName,
            executableURL: executableURL,
            appGroups: appGroups,
            keychainGroups: keychainGroups,
            sizeBytes: sizeBytes,
            lastUsedDate: lastUsedDate,
            installDate: installDate,
            isRunning: isRunning,
            isAppleApp: isAppleApp,
            isSystemProtected: isSystemProtected,
            isExternalDrop: isExternalDrop,
            homebrewCask: cask
        )
    }
}
