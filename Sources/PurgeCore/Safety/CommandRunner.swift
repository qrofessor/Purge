import Foundation

public struct CommandOutput: Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public var succeeded: Bool { exitCode == 0 }

    public init(exitCode: Int32, stdout: String, stderr: String) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

public enum CommandRunner {
    /// Runs an executable directly without a shell, draining stdout and stderr concurrently
    /// to avoid pipe deadlocks on large output (e.g. `pkgutil --files`, `security dump-keychain`).
    public static func run(
        executable: String,
        arguments: [String],
        timeout: TimeInterval = 20
    ) -> CommandOutput {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = FileHandle.nullDevice

        let group = DispatchGroup()
        final class DataBox: @unchecked Sendable {
            var data = Data()
        }
        let outBox = DataBox()
        let errBox = DataBox()

        do {
            try process.run()
        } catch {
            return CommandOutput(exitCode: -1, stdout: "", stderr: error.localizedDescription)
        }

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            outBox.data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            errBox.data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        let waitSem = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            waitSem.signal()
        }

        let timedOut = waitSem.wait(timeout: .now() + timeout) == .timedOut
        if timedOut {
            process.terminate()
            _ = waitSem.wait(timeout: .now() + 2)
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
        }

        _ = group.wait(timeout: .now() + 3)

        let stdout = String(data: outBox.data, encoding: .utf8) ?? ""
        let stderr = timedOut ? "Command timed out after \(Int(timeout))s" : (String(data: errBox.data, encoding: .utf8) ?? "")
        return CommandOutput(exitCode: timedOut ? -2 : process.terminationStatus, stdout: stdout, stderr: stderr)
    }
}
