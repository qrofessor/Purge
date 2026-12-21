import Foundation

public enum LaunchdManager {
    public static func bootoutUserAgent(plistPath: String, uid: UInt32 = getuid()) -> CommandOutput {
        let domainTarget = "gui/\(uid)"
        let primary = CommandRunner.run(
            executable: "/bin/launchctl",
            arguments: ["bootout", domainTarget, plistPath],
            timeout: 8
        )
        if primary.succeeded {
            return primary
        }
        // Fall back to legacy unload if domain target rejects it
        return CommandRunner.run(
            executable: "/bin/launchctl",
            arguments: ["unload", "-w", plistPath],
            timeout: 8
        )
    }

    public static func removeLegacyLoginItem(name: String) -> CommandOutput {
        let script = """
        on run argv
            set targetName to item 1 of argv
            tell application "System Events"
                if exists login item targetName then
                    delete login item targetName
                    return "removed"
                end if
            end tell
            return "not_found"
        end run
        """
        return CommandRunner.run(
            executable: "/usr/bin/osascript",
            arguments: ["-e", script, "--", name],
            timeout: 6
        )
    }
}
