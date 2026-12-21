import Foundation

public enum HomebrewDetector {
    /// Returns a map from canonical app bundle path (and lowercase `.app` filename fallback) to cask token.
    /// Scans Caskroom metadata directly on disk so startup stays instantaneous without spawning `brew`.
    public static func detectInstalledCasks(
        caskrooms: [String] = ["/opt/homebrew/Caskroom", "/usr/local/Caskroom"],
        useBrewCLI: Bool = true
    ) -> [String: String] {
        var result: [String: String] = [:]

        // Prefer authoritative `brew info --cask --json=v2 --installed` when brew is installed.
        if useBrewCLI {
            let brewPaths = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
            if let brewBin = brewPaths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
                let output = CommandRunner.run(
                    executable: brewBin,
                    arguments: ["info", "--cask", "--json=v2", "--installed"],
                    timeout: 15
                )
                if output.succeeded,
                   let data = output.stdout.data(using: .utf8),
                   let parsed = parseBrewJSON(data) {
                    return parsed
                }
            }
        }

        // Fast offline fallback inspecting Caskroom directory metadata.
        let fm = FileManager.default
        for room in caskrooms where fm.fileExists(atPath: room) {
            guard let casks = try? fm.contentsOfDirectory(atPath: room) else { continue }
            for cask in casks where !cask.hasPrefix(".") {
                let caskPath = (room as NSString).appendingPathComponent(cask)
                guard let versions = try? fm.contentsOfDirectory(atPath: caskPath) else { continue }
                for version in versions where !version.hasPrefix(".") && version != ".metadata" {
                    let versionPath = (caskPath as NSString).appendingPathComponent(version)
                    guard let entries = try? fm.contentsOfDirectory(atPath: versionPath) else { continue }
                    for entry in entries where entry.hasSuffix(".app") {
                        let stdAppPath = PathSafety.canonicalPrefixComparePath("/Applications/\(entry)")
                        result[stdAppPath] = cask
                        result[entry.lowercased()] = cask
                    }
                }
            }
        }

        return result
    }

    static func parseBrewJSON(_ data: Data) -> [String: String]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let casks = root["casks"] as? [[String: Any]] else {
            return nil
        }

        var map: [String: String] = [:]
        for cask in casks {
            guard let token = cask["token"] as? String else { continue }
            let artifacts = cask["artifacts"] as? [[String: Any]] ?? []
            for artifact in artifacts {
                if let appList = artifact["app"] as? [Any] {
                    for entry in appList {
                        if let appName = entry as? String, appName.hasSuffix(".app") {
                            let stdPath = PathSafety.canonicalPrefixComparePath("/Applications/\(appName)")
                            map[stdPath] = token
                            map[appName.lowercased()] = token
                        }
                    }
                }
            }
        }
        return map
    }

    public static func brewExecutablePath() -> String? {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
            .first(where: { FileManager.default.isExecutableFile(atPath: $0) })
    }
}
