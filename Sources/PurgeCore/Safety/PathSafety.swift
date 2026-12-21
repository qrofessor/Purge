import Foundation

public struct PathSafety: Sendable {
    public let homeDirectory: String
    public let protectedPaths: Set<String>
    public let forbiddenPrefixes: [String]
    public let protectedAppBundles: Set<String>

    public init(
        homeDirectory: String,
        currentAppBundlePath: String? = Bundle.main.bundlePath.hasSuffix(".app") ? Bundle.main.bundlePath : nil,
        otherInstalledAppPaths: Set<String> = []
    ) {
        let normalizedHome = Self.normalizePath(homeDirectory)
        self.homeDirectory = normalizedHome

        var exact: Set<String> = [
            "/",
            "/System",
            "/Applications",
            "/Applications/Utilities",
            "/Library",
            "/Users",
            "/Volumes",
            "/private",
            "/private/var",
            "/private/var/db",
            "/private/var/db/receipts",
            "/private/var/folders",
            "/private/tmp",
            "/var",
            "/tmp",
            "/usr",
            "/usr/local",
            "/usr/local/bin",
            "/opt",
            "/opt/homebrew",
            "/opt/homebrew/bin",
            "/opt/homebrew/Caskroom",
            "/Library/Application Support",
            "/Library/Application Support/CrashReporter",
            "/Library/Caches",
            "/Library/Preferences",
            "/Library/LaunchAgents",
            "/Library/LaunchDaemons",
            "/Library/PrivilegedHelperTools",
            "/Library/PreferencePanes",
            "/Library/Internet Plug-Ins",
            "/Library/Audio",
            "/Library/Audio/Plug-Ins",
            "/Library/QuickLook",
            "/Library/Spotlight",
            "/Library/Screen Savers",
            "/Library/Services",
            "/Library/Frameworks",
            "/Library/Extensions",
            "/Library/StagedExtensions",
            "/Library/SystemExtensions",
            "/Library/Logs",
            "/Library/Logs/DiagnosticReports",
            normalizedHome,
            "\(normalizedHome)/Applications",
            "\(normalizedHome)/Desktop",
            "\(normalizedHome)/Documents",
            "\(normalizedHome)/Downloads",
            "\(normalizedHome)/Library",
            "\(normalizedHome)/Library/Application Support",
            "\(normalizedHome)/Library/Application Support/CrashReporter",
            "\(normalizedHome)/Library/Caches",
            "\(normalizedHome)/Library/Containers",
            "\(normalizedHome)/Library/Group Containers",
            "\(normalizedHome)/Library/Daemon Containers",
            "\(normalizedHome)/Library/Application Scripts",
            "\(normalizedHome)/Library/Preferences",
            "\(normalizedHome)/Library/Preferences/ByHost",
            "\(normalizedHome)/Library/HTTPStorages",
            "\(normalizedHome)/Library/WebKit",
            "\(normalizedHome)/Library/Cookies",
            "\(normalizedHome)/Library/Logs",
            "\(normalizedHome)/Library/Logs/DiagnosticReports",
            "\(normalizedHome)/Library/Saved Application State",
            "\(normalizedHome)/Library/LaunchAgents",
            "\(normalizedHome)/Library/PreferencePanes",
            "\(normalizedHome)/Library/Internet Plug-Ins",
            "\(normalizedHome)/Library/Audio",
            "\(normalizedHome)/Library/Audio/Plug-Ins",
            "\(normalizedHome)/Library/Input Methods",
            "\(normalizedHome)/Library/QuickLook",
            "\(normalizedHome)/Library/Spotlight",
            "\(normalizedHome)/Library/Screen Savers",
            "\(normalizedHome)/Library/Services",
            "\(normalizedHome)/Library/Frameworks",
            "\(normalizedHome)/Library/ColorPickers",
            "\(normalizedHome)/Library/Spelling",
            "\(normalizedHome)/Library/Fonts",
            "\(normalizedHome)/.config",
            "\(normalizedHome)/.local",
            "\(normalizedHome)/.local/share",
            "\(normalizedHome)/.cache"
        ]

        if let currentAppBundlePath, !currentAppBundlePath.isEmpty {
            exact.insert(Self.normalizePath(currentAppBundlePath))
        }

        self.protectedPaths = exact
        self.forbiddenPrefixes = [
            "/System/",
            "/bin/",
            "/sbin/",
            "/usr/bin/",
            "/usr/sbin/",
            "/usr/lib/",
            "/usr/libexec/",
            "/usr/share/",
            "/Library/SystemExtensions/",
            "/Library/Apple/"
        ]
        self.protectedAppBundles = Set(otherInstalledAppPaths.map(Self.normalizePath))
    }

    public enum SafetyVerdict: Equatable, Sendable {
        case allowed
        case denied(String)

        public var isAllowed: Bool {
            if case .allowed = self { return true }
            return false
        }
    }

    public static func normalizePath(_ rawPath: String) -> String {
        guard !rawPath.isEmpty else { return "" }
        var normalized = (rawPath as NSString).standardizingPath
        while normalized.count > 1 && normalized.hasSuffix("/") {
            normalized.removeLast()
        }
        return normalized
    }

    /// Canonicalizes macOS symlink aliases (`/var` -> `/private/var`, `/tmp` -> `/private/tmp`)
    /// without resolving a symlink at the leaf itself.
    public static func canonicalPrefixComparePath(_ rawPath: String) -> String {
        var path = normalizePath(rawPath)
        if path == "/var" { return "/private/var" }
        if path.hasPrefix("/var/") { path = "/private" + path }
        if path == "/tmp" { return "/private/tmp" }
        if path.hasPrefix("/tmp/") { path = "/private" + path }
        if path == "/etc" { return "/private/etc" }
        if path.hasPrefix("/etc/") { path = "/private" + path }
        return path
    }

    public func isAppleBundle(bundleID: String?, bundleURL: URL) -> Bool {
        let path = Self.canonicalPrefixComparePath(bundleURL.path)
        if path.hasPrefix("/System/") { return true }
        if let bundleID, bundleID.lowercased().hasPrefix("com.apple.") {
            return true
        }
        return false
    }

    public func isSelfBundle(_ bundleURL: URL, currentBundleID: String? = Bundle.main.bundleIdentifier, currentBundlePath: String = Bundle.main.bundlePath) -> Bool {
        let target = Self.canonicalPrefixComparePath(bundleURL.path)
        let current = Self.canonicalPrefixComparePath(currentBundlePath)
        if current.hasSuffix(".app") && target == current { return true }
        if currentBundleID == "local.purge.app" && target.hasSuffix("/Purge.app") { return true }
        return false
    }

    public func validateDeletion(path rawPath: String, allowProtectedAppSelf: Bool = false) -> SafetyVerdict {
        guard !rawPath.isEmpty else {
            return .denied("Empty path is forbidden.")
        }
        guard rawPath.hasPrefix("/") else {
            return .denied("Relative path is forbidden.")
        }
        guard !rawPath.contains("\0") else {
            return .denied("Path contains null byte.")
        }

        // Reject explicit traversal segments before normalization hides them.
        let rawSegments = rawPath.split(separator: "/")
        if rawSegments.contains("..") {
            return .denied("Path traversal segment '..' is forbidden.")
        }

        let normalized = Self.canonicalPrefixComparePath(rawPath)
        let rawNormalized = Self.normalizePath(rawPath)

        if protectedPaths.contains(rawNormalized) || protectedPaths.contains(normalized) {
            return .denied("Protected system or parent directory cannot be deleted.")
        }

        // Also compare canonicalized versions of protectedPaths.
        for protected in protectedPaths {
            let canonicalProtected = Self.canonicalPrefixComparePath(protected)
            if normalized == canonicalProtected {
                return .denied("Protected directory cannot be deleted.")
            }
        }

        for prefix in forbiddenPrefixes {
            let trimmed = String(prefix.dropLast())
            if normalized == trimmed || normalized.hasPrefix(prefix) {
                return .denied("System-protected path under \(trimmed) cannot be deleted.")
            }
        }

        // Never delete a directory that contains another installed app bundle (or Purge itself).
        if !allowProtectedAppSelf {
            let candidatePrefix = normalized + "/"
            for protectedPath in protectedPaths where protectedPath.hasSuffix(".app") {
                let cp = Self.canonicalPrefixComparePath(protectedPath)
                if normalized == cp || cp.hasPrefix(candidatePrefix) {
                    return .denied("Purge cannot delete itself or a parent folder containing it.")
                }
            }
            for otherApp in protectedAppBundles {
                let oa = Self.canonicalPrefixComparePath(otherApp)
                if oa.hasPrefix(candidatePrefix) {
                    return .denied("Path contains another installed app bundle (\(URL(fileURLWithPath: otherApp).lastPathComponent)).")
                }
            }
        }

        // Require reasonable depth for safety (no top-level /Foo deletions).
        let depth = normalized.split(separator: "/").count
        if depth < 2 {
            return .denied("Top-level root path cannot be deleted.")
        }

        return .allowed
    }

    public static func resolvedSymlinkTarget(symlinkPath: String, rawTarget: String) -> String {
        if rawTarget.hasPrefix("/") {
            return canonicalPrefixComparePath(rawTarget)
        }
        let parent = (symlinkPath as NSString).deletingLastPathComponent
        let joined = (parent as NSString).appendingPathComponent(rawTarget)
        return canonicalPrefixComparePath(joined)
    }
}
