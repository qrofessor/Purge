import Foundation

public enum FullDiskAccessStatus: String, Sendable {
    case granted
    case limited
    case unknown

    public var systemSettingsURL: URL {
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
    }
}

public enum FullDiskAccessChecker {
    /// Non-invasive probe to check whether protected user directories are readable.
    /// Does not modify any files or attempt to bypass TCC.
    public static func check(homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path) -> FullDiskAccessStatus {
        let fm = FileManager.default
        let probePaths = [
            "\(homeDirectory)/Library/Application Support/com.apple.TCC",
            "\(homeDirectory)/Library/Safari",
            "\(homeDirectory)/Library/Mail",
            "\(homeDirectory)/Library/Daemon Containers"
        ]

        var sawReadable = false
        var sawDenied = false

        for path in probePaths where fm.fileExists(atPath: path) {
            do {
                _ = try fm.contentsOfDirectory(atPath: path)
                sawReadable = true
            } catch let error as NSError {
                if error.domain == NSCocoaErrorDomain && (error.code == NSFileReadNoPermissionError || error.code == 257) {
                    sawDenied = true
                } else if error.domain == NSPOSIXErrorDomain && (error.code == Int(EPERM) || error.code == Int(EACCES)) {
                    sawDenied = true
                }
            }
        }

        if sawDenied {
            return .limited
        }
        if sawReadable {
            return .granted
        }
        return .unknown
    }
}
