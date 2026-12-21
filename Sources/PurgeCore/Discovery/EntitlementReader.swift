import Foundation
import Security

public struct CodeSigningMetadata: Sendable {
    public let teamID: String?
    public let appGroups: [String]
    public let keychainGroups: [String]

    public init(teamID: String? = nil, appGroups: [String] = [], keychainGroups: [String] = []) {
        self.teamID = teamID
        self.appGroups = appGroups
        self.keychainGroups = keychainGroups
    }
}

public enum EntitlementReader {
    public static func read(bundleURL: URL) -> CodeSigningMetadata {
        var staticCode: SecStaticCode?
        let createStatus = SecStaticCodeCreateWithPath(bundleURL as CFURL, SecCSFlags(), &staticCode)
        guard createStatus == errSecSuccess, let code = staticCode else {
            return CodeSigningMetadata()
        }

        var infoCF: CFDictionary?
        let infoFlags = SecCSFlags(rawValue: kSecCSSigningInformation)
        let copyStatus = SecCodeCopySigningInformation(code, infoFlags, &infoCF)
        guard copyStatus == errSecSuccess, let info = infoCF as? [String: Any] else {
            return CodeSigningMetadata()
        }

        let teamID = info[kSecCodeInfoTeamIdentifier as String] as? String
        let entitlements = info[kSecCodeInfoEntitlementsDict as String] as? [String: Any] ?? [:]

        let appGroups = (entitlements["com.apple.security.application-groups"] as? [String]) ?? []
        let keychainGroups = (entitlements["keychain-access-groups"] as? [String]) ?? []

        return CodeSigningMetadata(
            teamID: teamID,
            appGroups: appGroups,
            keychainGroups: keychainGroups
        )
    }
}
