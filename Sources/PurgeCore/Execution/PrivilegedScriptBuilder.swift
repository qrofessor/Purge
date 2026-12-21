import Foundation

public struct PrivilegedOperationResult: Sendable {
    public let succeeded: Bool
    public let itemStatuses: [String: (ok: Bool, message: String)]
    public let rawOutput: String
    public let errorMessage: String?

    public init(
        succeeded: Bool,
        itemStatuses: [String: (ok: Bool, message: String)],
        rawOutput: String,
        errorMessage: String? = nil
    ) {
        self.succeeded = succeeded
        self.itemStatuses = itemStatuses
        self.rawOutput = rawOutput
        self.errorMessage = errorMessage
    }
}

public enum PrivilegedScriptBuilder {
    public static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    public static func isValidPackageID(_ pkgID: String) -> Bool {
        guard !pkgID.isEmpty, pkgID.count <= 255 else { return false }
        return pkgID.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*$"#, options: .regularExpression) != nil
    }

    /// Generates a self-contained, path-validated POSIX shell script for ONE batched admin prompt.
    /// Returns nil if there are no valid privileged items to execute.
    public static func buildScript(
        items: [ArtifactItem],
        safety: PathSafety,
        uid: UInt32
    ) throws -> String? {
        let actionable = items.filter { !$0.isReadOnly && $0.kind != .keychainItem }
        guard !actionable.isEmpty else { return nil }

        var lines: [String] = [
            "set -u",
            "is_safe_path() {",
            "  p=\"$1\"",
            "  case \"$p\" in",
            "    ''|*/../*|*/..|/System|/System/*|/bin|/bin/*|/sbin|/sbin/*|/usr/bin|/usr/bin/*|/usr/sbin|/usr/sbin/*|/usr/lib|/usr/lib/*|/Library|/Applications|/Library/SystemExtensions|/Library/SystemExtensions/*|/Library/Apple|/Library/Apple/*|/Library/LaunchDaemons|/Library/LaunchAgents|/Library/PrivilegedHelperTools|'/Library/Application Support'|/Library/Caches|/Library/Preferences|/private/var/db/receipts|/usr/local/bin|/opt/homebrew/bin)",
            "      return 1 ;;",
            "    /*)",
            "      return 0 ;;",
            "    *)",
            "      return 1 ;;",
            "  esac",
            "}"
        ]

        // Order: 1. bootout system daemons/agents, 2. delete files/symlinks/bundles, 3. forget pkg receipts.
        let ordered = actionable.sorted { lhs, rhs in
            orderRank(lhs.kind) < orderRank(rhs.kind)
        }

        for item in ordered {
            let quotedID = shellQuote(item.id)
            if item.kind == .receipt {
                guard let pkgID = item.pkgID, isValidPackageID(pkgID) else {
                    throw NSError(
                        domain: "Purge.PrivilegedScriptBuilder",
                        code: 2,
                        userInfo: [NSLocalizedDescriptionKey: "Invalid package receipt ID refused: \(item.pkgID ?? "<nil>")"]
                    )
                }
                let qPkg = shellQuote(pkgID)
                lines.append("if out=$(/usr/sbin/pkgutil --forget \(qPkg) 2>&1); then printf 'OK|%s\\n' \(quotedID); else printf 'FAIL|%s|%s\\n' \(quotedID) \"$(printf '%s' \"$out\" | tr '\\n|' '  ')\"; fi")
                continue
            }

            let verdict = safety.validateDeletion(path: item.path)
            guard verdict.isAllowed else {
                if case let .denied(reason) = verdict {
                    throw NSError(
                        domain: "Purge.PrivilegedScriptBuilder",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "Refused unsafe privileged path \(item.path): \(reason)"]
                    )
                }
                continue
            }

            let qPath = shellQuote(item.path)

            if item.kind == .launchDaemon {
                lines.append("/bin/launchctl bootout system \(qPath) >/dev/null 2>&1 || /bin/launchctl unload -w \(qPath) >/dev/null 2>&1 || true")
            } else if item.kind == .launchAgent && item.scope == .system {
                lines.append("/bin/launchctl bootout gui/\(uid) \(qPath) >/dev/null 2>&1 || /bin/launchctl unload -w \(qPath) >/dev/null 2>&1 || true")
            }

            lines.append("p=\(qPath)")
            lines.append("if ! is_safe_path \"$p\"; then")
            lines.append("  printf 'FAIL|%s|Refused unsafe path\\n' \(quotedID)")
            lines.append("elif [ -L \"$p\" ]; then")
            lines.append("  if out=$(/bin/rm -f -- \"$p\" 2>&1); then printf 'OK|%s\\n' \(quotedID); else printf 'FAIL|%s|%s\\n' \(quotedID) \"$(printf '%s' \"$out\" | tr '\\n|' '  ')\"; fi")
            lines.append("elif [ ! -e \"$p\" ]; then")
            lines.append("  printf 'OK|%s|already_gone\\n' \(quotedID)")
            lines.append("else")
            lines.append("  /usr/bin/chflags -R nouchg -- \"$p\" >/dev/null 2>&1 || true")
            lines.append("  if out=$(/bin/rm -rf -- \"$p\" 2>&1); then printf 'OK|%s\\n' \(quotedID); else printf 'FAIL|%s|%s\\n' \(quotedID) \"$(printf '%s' \"$out\" | tr '\\n|' '  ')\"; fi")
            lines.append("fi")
        }

        return lines.joined(separator: "\n")
    }

    private static func orderRank(_ kind: ArtifactKind) -> Int {
        switch kind {
        case .launchDaemon, .launchAgent: return 0
        case .privilegedHelper: return 1
        case .appBundle: return 2
        case .receipt: return 4
        default: return 3
        }
    }

    public static func parseOutput(_ stdout: String) -> [String: (ok: Bool, message: String)] {
        var statuses: [String: (ok: Bool, message: String)] = [:]
        for rawLine in stdout.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            if line.hasPrefix("OK|") {
                let parts = line.components(separatedBy: "|")
                if parts.count >= 2 {
                    let msg = parts.count >= 3 ? parts.dropFirst(2).joined(separator: "|") : "Removed"
                    statuses[parts[1]] = (true, msg)
                }
            } else if line.hasPrefix("FAIL|") {
                let parts = line.components(separatedBy: "|")
                if parts.count >= 2 {
                    let msg = parts.count >= 3 ? parts.dropFirst(2).joined(separator: "|") : "Failed"
                    statuses[parts[1]] = (false, msg)
                }
            }
        }
        return statuses
    }

    /// Executes the validated script via ONE standard macOS administrator prompt.
    /// Uses `on run argv` so the shell payload is never re-parsed by AppleScript string quoting
    /// and never written to a user-writable temp file (prevents TOCTOU races).
    public static func executeWithAdminPrivileges(script: String) -> PrivilegedOperationResult {
        let appleScript = """
        on run argv
            return do shell script (item 1 of argv) with administrator privileges
        end run
        """

        let output = CommandRunner.run(
            executable: "/usr/bin/osascript",
            arguments: ["-e", appleScript, "--", script],
            timeout: 120
        )

        if !output.succeeded {
            let cancelled = output.stderr.contains("-128") || output.stderr.localizedCaseInsensitiveContains("user canceled")
            let msg = cancelled ? "Administrator authentication cancelled by user." : output.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return PrivilegedOperationResult(
                succeeded: false,
                itemStatuses: parseOutput(output.stdout),
                rawOutput: output.stdout,
                errorMessage: msg.isEmpty ? "Elevated cleanup failed (exit \(output.exitCode))." : msg
            )
        }

        let statuses = parseOutput(output.stdout)
        return PrivilegedOperationResult(
            succeeded: true,
            itemStatuses: statuses,
            rawOutput: output.stdout,
            errorMessage: nil
        )
    }
}
