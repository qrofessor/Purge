import Foundation

public enum ArtifactKind: String, CaseIterable, Codable, Sendable {
    case appBundle = "App Bundle"
    case applicationSupport = "Application Support"
    case caches = "Caches"
    case containers = "Sandbox Container"
    case groupContainers = "Group Container"
    case daemonContainers = "Daemon Container"
    case applicationScripts = "Application Scripts"
    case preferences = "Preferences"
    case byHostPreferences = "ByHost Preferences"
    case httpStorages = "HTTP Storage"
    case webKit = "WebKit Data"
    case cookies = "Cookies"
    case logs = "Logs"
    case crashReports = "Crash Reports"
    case savedState = "Saved State"
    case launchAgent = "Launch Agent"
    case launchDaemon = "Launch Daemon"
    case privilegedHelper = "Privileged Helper"
    case preferencePane = "Preference Pane"
    case plugIn = "Plug-In"
    case inputMethod = "Input Method"
    case quickLook = "QuickLook Plugin"
    case spotlight = "Spotlight Importer"
    case screenSaver = "Screen Saver"
    case service = "Service"
    case framework = "Framework"
    case systemExtension = "System / Kernel Extension"
    case font = "Font"
    case tempCache = "Temp / Darwin Cache"
    case cliSymlink = "CLI Symlink"
    case dotfile = "Dotfile / Config"
    case receipt = "Installer Receipt"
    case keychainItem = "Keychain Entry"
    case other = "Other"

    public var section: ArtifactSection {
        switch self {
        case .appBundle:
            return .appBundle
        case .launchAgent, .launchDaemon, .privilegedHelper:
            return .backgroundServices
        case .receipt, .cliSymlink:
            return .receiptsAndLinks
        case .dotfile, .font:
            return .optionalExtras
        case .keychainItem:
            return .keychain
        case .systemExtension:
            return .readOnlyWarnings
        default:
            return .appData
        }
    }
}

public enum ArtifactSection: String, CaseIterable, Identifiable, Sendable {
    case appBundle = "App Bundle"
    case backgroundServices = "Background Services & Helpers"
    case userData = "User Data & Containers"
    case appData = "App Data & Preferences"
    case systemData = "System Files (Admin Required)"
    case receiptsAndLinks = "Receipts & CLI Links"
    case optionalExtras = "Optional / Low Confidence"
    case keychain = "Keychain Entries (Opt-In)"
    case readOnlyWarnings = "System Extensions & Read-Only"

    public var id: String { rawValue }
}

public enum ArtifactScope: String, Codable, Sendable {
    case user
    case system
}

public enum MatchConfidence: Int, Comparable, Codable, Sendable {
    case low = 0
    case medium = 1
    case high = 2

    public static func < (lhs: MatchConfidence, rhs: MatchConfidence) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var label: String {
        switch self {
        case .high: return "Exact"
        case .medium: return "Likely"
        case .low: return "Low / Review"
        }
    }
}

public struct KeychainItemRef: Hashable, Codable, Sendable {
    public enum ItemClass: String, Codable, Sendable {
        case genericPassword = "genp"
        case internetPassword = "inet"
    }

    public let itemClass: ItemClass
    public let serviceOrServer: String?
    public let account: String?
    public let label: String?

    public init(itemClass: ItemClass, serviceOrServer: String?, account: String?, label: String?) {
        self.itemClass = itemClass
        self.serviceOrServer = serviceOrServer
        self.account = account
        self.label = label
    }

    public var displayTitle: String {
        let primary = label ?? serviceOrServer ?? "Keychain item"
        if let account, !account.isEmpty {
            return "\(primary) (\(account))"
        }
        return primary
    }
}

public struct ArtifactItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let path: String
    public let kind: ArtifactKind
    public let scope: ArtifactScope
    public let matchReason: String
    public let confidence: MatchConfidence
    public let requiresAdmin: Bool
    public let isSymlink: Bool
    public let symlinkTarget: String?
    public let isDirectory: Bool
    public let sizeBytes: Int64?
    public let isSelectedByDefault: Bool
    public let isReadOnly: Bool
    public let readOnlyNote: String?
    public let launchdLabel: String?
    public let pkgID: String?
    public let keychainRef: KeychainItemRef?
    public let sharedSiblings: [String]

    public init(
        id: String? = nil,
        path: String,
        kind: ArtifactKind,
        scope: ArtifactScope,
        matchReason: String,
        confidence: MatchConfidence,
        requiresAdmin: Bool = false,
        isSymlink: Bool = false,
        symlinkTarget: String? = nil,
        isDirectory: Bool = false,
        sizeBytes: Int64? = nil,
        isSelectedByDefault: Bool? = nil,
        isReadOnly: Bool = false,
        readOnlyNote: String? = nil,
        launchdLabel: String? = nil,
        pkgID: String? = nil,
        keychainRef: KeychainItemRef? = nil,
        sharedSiblings: [String] = []
    ) {
        self.id = id ?? "\(kind.rawValue):\(path):\(pkgID ?? ""):\(keychainRef?.displayTitle ?? "")"
        self.path = path
        self.kind = kind
        self.scope = scope
        self.matchReason = matchReason
        self.confidence = confidence
        self.requiresAdmin = requiresAdmin
        self.isSymlink = isSymlink
        self.symlinkTarget = symlinkTarget
        self.isDirectory = isDirectory
        self.sizeBytes = sizeBytes
        if let explicit = isSelectedByDefault {
            self.isSelectedByDefault = isReadOnly ? false : explicit
        } else {
            self.isSelectedByDefault = !isReadOnly && confidence != .low && kind != .keychainItem
        }
        self.isReadOnly = isReadOnly
        self.readOnlyNote = readOnlyNote
        self.launchdLabel = launchdLabel
        self.pkgID = pkgID
        self.keychainRef = keychainRef
        self.sharedSiblings = sharedSiblings
    }

    public var displayName: String {
        if let keychainRef {
            return keychainRef.displayTitle
        }
        if kind == .receipt, let pkgID {
            return pkgID
        }
        return (path as NSString).lastPathComponent
    }

    public var displaySection: ArtifactSection {
        if isReadOnly || kind == .systemExtension {
            return .readOnlyWarnings
        }
        if kind == .appBundle {
            return .appBundle
        }
        if kind == .launchAgent || kind == .launchDaemon || kind == .privilegedHelper {
            return .backgroundServices
        }
        if kind == .receipt || kind == .cliSymlink {
            return .receiptsAndLinks
        }
        if kind == .keychainItem {
            return .keychain
        }
        if confidence == .low || kind == .dotfile || kind == .font {
            return .optionalExtras
        }
        if scope == .system || requiresAdmin {
            return .systemData
        }
        return .userData
    }

    public func withSize(_ newSize: Int64?) -> ArtifactItem {
        ArtifactItem(
            id: id,
            path: path,
            kind: kind,
            scope: scope,
            matchReason: matchReason,
            confidence: confidence,
            requiresAdmin: requiresAdmin,
            isSymlink: isSymlink,
            symlinkTarget: symlinkTarget,
            isDirectory: isDirectory,
            sizeBytes: newSize,
            isSelectedByDefault: isSelectedByDefault,
            isReadOnly: isReadOnly,
            readOnlyNote: readOnlyNote,
            launchdLabel: launchdLabel,
            pkgID: pkgID,
            keychainRef: keychainRef,
            sharedSiblings: sharedSiblings
        )
    }
}

public struct RunningProcessInfo: Identifiable, Hashable, Sendable {
    public let pid: Int32
    public let name: String
    public let executablePath: String?
    public let isGUIApp: Bool

    public var id: Int32 { pid }

    public init(pid: Int32, name: String, executablePath: String?, isGUIApp: Bool) {
        self.pid = pid
        self.name = name
        self.executablePath = executablePath
        self.isGUIApp = isGUIApp
    }
}

public struct LoginItemInfo: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let path: String?

    public init(name: String, path: String?) {
        self.id = "\(name)::\(path ?? "")"
        self.name = name
        self.path = path
    }
}

public struct SystemExtensionInfo: Identifiable, Hashable, Sendable {
    public let id: String
    public let identifier: String
    public let teamID: String?
    public let state: String
    public let rawLine: String

    public init(identifier: String, teamID: String?, state: String, rawLine: String) {
        self.id = "\(teamID ?? ""):\(identifier)"
        self.identifier = identifier
        self.teamID = teamID
        self.state = state
        self.rawLine = rawLine
    }
}

public struct OrphanGroup: Identifiable, Hashable, Sendable {
    public let id: String
    public let inferredName: String
    public let inferredBundleID: String
    public let items: [ArtifactItem]

    public var totalSizeBytes: Int64 {
        items.reduce(0) { $0 + ($1.sizeBytes ?? 0) }
    }

    public init(inferredName: String, inferredBundleID: String, items: [ArtifactItem]) {
        self.id = inferredBundleID
        self.inferredName = inferredName
        self.inferredBundleID = inferredBundleID
        self.items = items
    }
}
