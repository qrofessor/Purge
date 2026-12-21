import Foundation
import AppKit
import Darwin

public struct ProcessTerminationResult: Sendable {
    public let terminatedPIDs: [Int32]
    public let forceKilledPIDs: [Int32]
    public let failedPIDs: [(Int32, String)]

    public init(
        terminatedPIDs: [Int32] = [],
        forceKilledPIDs: [Int32] = [],
        failedPIDs: [(Int32, String)] = []
    ) {
        self.terminatedPIDs = terminatedPIDs
        self.forceKilledPIDs = forceKilledPIDs
        self.failedPIDs = failedPIDs
    }
}

public enum ProcessTerminator {
    public static func terminateProcesses(
        _ processes: [RunningProcessInfo],
        gracePeriod: TimeInterval = 3.0,
        dryRun: Bool = false
    ) -> ProcessTerminationResult {
        guard !processes.isEmpty else { return ProcessTerminationResult() }
        if dryRun {
            return ProcessTerminationResult(terminatedPIDs: processes.map(\.pid))
        }

        let selfPID = getpid()
        let targets = processes.filter { $0.pid != selfPID && $0.pid > 1 }
        var terminated: [Int32] = []
        var forceKilled: [Int32] = []
        var failed: [(Int32, String)] = []

        // Step 1: Graceful terminate
        for proc in targets {
            if let running = NSRunningApplication(processIdentifier: proc.pid) {
                _ = running.terminate()
            } else {
                _ = kill(proc.pid, SIGTERM)
            }
        }

        // Step 2: Poll up to gracePeriod
        let deadline = Date().addingTimeInterval(gracePeriod)
        var remaining = targets.map(\.pid)
        while !remaining.isEmpty && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.15)
            remaining = remaining.filter { isProcessAlive($0) }
        }

        let remainingSet = Set(remaining)
        for proc in targets where !remainingSet.contains(proc.pid) {
            terminated.append(proc.pid)
        }

        // Step 3: Force terminate stragglers
        if !remaining.isEmpty {
            for pid in remaining {
                if let running = NSRunningApplication(processIdentifier: pid) {
                    _ = running.forceTerminate()
                }
                if isProcessAlive(pid) {
                    let res = kill(pid, SIGKILL)
                    if res != 0 && errno != ESRCH {
                        failed.append((pid, String(cString: strerror(errno))))
                    }
                }
            }
            Thread.sleep(forTimeInterval: 0.35)
            for pid in remaining where !failed.contains(where: { $0.0 == pid }) {
                if isProcessAlive(pid) {
                    failed.append((pid, "Process still running after SIGKILL"))
                } else {
                    forceKilled.append(pid)
                }
            }
        }

        return ProcessTerminationResult(
            terminatedPIDs: terminated,
            forceKilledPIDs: forceKilled,
            failedPIDs: failed
        )
    }

    public static func isProcessAlive(_ pid: Int32) -> Bool {
        if pid <= 1 { return false }
        let res = kill(pid, 0)
        return res == 0 || errno == EPERM
    }
}
