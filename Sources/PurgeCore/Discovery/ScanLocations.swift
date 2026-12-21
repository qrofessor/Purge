import Foundation

public struct ScanLocation: Sendable {
    public let path: String
    public let kind: ArtifactKind
    public let scope: ArtifactScope
    public let requiresAdmin: Bool
    public let supportsVendorSubscan: Bool
    public let alwaysLowConfidence: Bool
    public let readOnly: Bool
    public let readOnlyNote: String?

    public init(
        path: String,
        kind: ArtifactKind,
        scope: ArtifactScope,
        requiresAdmin: Bool = false,
        supportsVendorSubscan: Bool = false,
        alwaysLowConfidence: Bool = false,
        readOnly: Bool = false,
        readOnlyNote: String? = nil
    ) {
        self.path = path
        self.kind = kind
        self.scope = scope
        self.requiresAdmin = requiresAdmin
        self.supportsVendorSubscan = supportsVendorSubscan
        self.alwaysLowConfidence = alwaysLowConfidence
        self.readOnly = readOnly
        self.readOnlyNote = readOnlyNote
    }
}

public enum ScanLocations {
    public static func all(
        homeDirectory: String,
        darwinCacheDirectory: String?,
        darwinTempDirectory: String?,
        includeDotfiles: Bool = true
    ) -> [ScanLocation] {
        let home = PathSafety.normalizePath(homeDirectory)
        let lib = "\(home)/Library"

        var locations: [ScanLocation] = [
            // User Library
            ScanLocation(path: "\(lib)/Application Support", kind: .applicationSupport, scope: .user, supportsVendorSubscan: true),
            ScanLocation(path: "\(lib)/Caches", kind: .caches, scope: .user, supportsVendorSubscan: true),
            ScanLocation(path: "\(lib)/Containers", kind: .containers, scope: .user),
            ScanLocation(path: "\(lib)/Group Containers", kind: .groupContainers, scope: .user),
            ScanLocation(path: "\(lib)/Daemon Containers", kind: .daemonContainers, scope: .user),
            ScanLocation(path: "\(lib)/Application Scripts", kind: .applicationScripts, scope: .user),
            ScanLocation(path: "\(lib)/Preferences", kind: .preferences, scope: .user),
            ScanLocation(path: "\(lib)/Preferences/ByHost", kind: .byHostPreferences, scope: .user),
            ScanLocation(path: "\(lib)/HTTPStorages", kind: .httpStorages, scope: .user),
            ScanLocation(path: "\(lib)/WebKit", kind: .webKit, scope: .user),
            ScanLocation(path: "\(lib)/Cookies", kind: .cookies, scope: .user),
            ScanLocation(path: "\(lib)/Logs", kind: .logs, scope: .user, supportsVendorSubscan: true),
            ScanLocation(path: "\(lib)/Logs/DiagnosticReports", kind: .crashReports, scope: .user),
            ScanLocation(path: "\(lib)/Application Support/CrashReporter", kind: .crashReports, scope: .user),
            ScanLocation(path: "\(lib)/Saved Application State", kind: .savedState, scope: .user),
            ScanLocation(path: "\(lib)/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments", kind: .other, scope: .user),
            ScanLocation(path: "\(lib)/PreferencePanes", kind: .preferencePane, scope: .user),
            ScanLocation(path: "\(lib)/Internet Plug-Ins", kind: .plugIn, scope: .user),
            ScanLocation(path: "\(lib)/Audio/Plug-Ins", kind: .plugIn, scope: .user, supportsVendorSubscan: true),
            ScanLocation(path: "\(lib)/Input Methods", kind: .inputMethod, scope: .user),
            ScanLocation(path: "\(lib)/QuickLook", kind: .quickLook, scope: .user),
            ScanLocation(path: "\(lib)/Spotlight", kind: .spotlight, scope: .user),
            ScanLocation(path: "\(lib)/Screen Savers", kind: .screenSaver, scope: .user),
            ScanLocation(path: "\(lib)/Services", kind: .service, scope: .user),
            ScanLocation(path: "\(lib)/Frameworks", kind: .framework, scope: .user),
            ScanLocation(path: "\(lib)/ColorPickers", kind: .other, scope: .user),
            ScanLocation(path: "\(lib)/Spelling", kind: .other, scope: .user),
            ScanLocation(path: "\(lib)/Fonts", kind: .font, scope: .user, alwaysLowConfidence: true),

            // System Library (requires admin)
            ScanLocation(path: "/Library/Application Support", kind: .applicationSupport, scope: .system, requiresAdmin: true, supportsVendorSubscan: true),
            ScanLocation(path: "/Library/Caches", kind: .caches, scope: .system, requiresAdmin: true, supportsVendorSubscan: true),
            ScanLocation(path: "/Library/Preferences", kind: .preferences, scope: .system, requiresAdmin: true),
            ScanLocation(path: "/Library/PrivilegedHelperTools", kind: .privilegedHelper, scope: .system, requiresAdmin: true),
            ScanLocation(path: "/Library/PreferencePanes", kind: .preferencePane, scope: .system, requiresAdmin: true),
            ScanLocation(path: "/Library/Internet Plug-Ins", kind: .plugIn, scope: .system, requiresAdmin: true),
            ScanLocation(path: "/Library/Audio/Plug-Ins", kind: .plugIn, scope: .system, requiresAdmin: true, supportsVendorSubscan: true),
            ScanLocation(path: "/Library/QuickLook", kind: .quickLook, scope: .system, requiresAdmin: true),
            ScanLocation(path: "/Library/Spotlight", kind: .spotlight, scope: .system, requiresAdmin: true),
            ScanLocation(path: "/Library/Screen Savers", kind: .screenSaver, scope: .system, requiresAdmin: true),
            ScanLocation(path: "/Library/Services", kind: .service, scope: .system, requiresAdmin: true),
            ScanLocation(path: "/Library/Frameworks", kind: .framework, scope: .system, requiresAdmin: true),
            ScanLocation(path: "/Library/Application Support/CrashReporter", kind: .crashReports, scope: .system, requiresAdmin: true),
            ScanLocation(path: "/Library/Logs", kind: .logs, scope: .system, requiresAdmin: true, supportsVendorSubscan: true),
            ScanLocation(path: "/Library/Logs/DiagnosticReports", kind: .crashReports, scope: .system, requiresAdmin: true),
            ScanLocation(
                path: "/Library/Extensions",
                kind: .systemExtension,
                scope: .system,
                requiresAdmin: true,
                readOnly: true,
                readOnlyNote: "Kernel/System extension — remove via the app's official uninstaller or macOS recovery guidance."
            ),
            ScanLocation(
                path: "/Library/StagedExtensions",
                kind: .systemExtension,
                scope: .system,
                requiresAdmin: true,
                readOnly: true,
                readOnlyNote: "SIP-managed staged extension — cleaned automatically by macOS."
            )
        ]

        if let darwinCacheDirectory, !darwinCacheDirectory.isEmpty {
            locations.append(ScanLocation(path: darwinCacheDirectory, kind: .tempCache, scope: .user))
        }
        if let darwinTempDirectory, !darwinTempDirectory.isEmpty {
            locations.append(ScanLocation(path: darwinTempDirectory, kind: .tempCache, scope: .user))
        }
        locations.append(ScanLocation(path: "/private/tmp", kind: .tempCache, scope: .user, alwaysLowConfidence: true))

        if includeDotfiles {
            locations.append(ScanLocation(path: "\(home)/.config", kind: .dotfile, scope: .user, alwaysLowConfidence: true))
            locations.append(ScanLocation(path: "\(home)/.local/share", kind: .dotfile, scope: .user, alwaysLowConfidence: true))
            locations.append(ScanLocation(path: "\(home)/.cache", kind: .dotfile, scope: .user, alwaysLowConfidence: true))
        }

        return locations
    }

    public static func launchdDirectories(homeDirectory: String) -> [(path: String, kind: ArtifactKind, scope: ArtifactScope, requiresAdmin: Bool)] {
        let home = PathSafety.normalizePath(homeDirectory)
        return [
            ("\(home)/Library/LaunchAgents", .launchAgent, .user, false),
            ("/Library/LaunchAgents", .launchAgent, .system, true),
            ("/Library/LaunchDaemons", .launchDaemon, .system, true)
        ]
    }

    public static var cliBinDirectories: [String] {
        [
            "/usr/local/bin",
            "/opt/homebrew/bin"
        ]
    }
}
