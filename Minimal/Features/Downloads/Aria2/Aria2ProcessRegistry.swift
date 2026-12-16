import Darwin
import Foundation

/// Tracks the `aria2c` children this app spawned, so quitting can terminate exactly
/// those processes instead of every `aria2c` running on the machine.
final class Aria2ProcessRegistry: @unchecked Sendable {
    static let shared = Aria2ProcessRegistry()

    private let lock = NSLock()
    private let sendSignal: @Sendable (pid_t) -> Void
    private var pids: Set<pid_t> = []

    init(sendSignal: @escaping @Sendable (pid_t) -> Void = { Darwin.kill($0, SIGTERM) }) {
        self.sendSignal = sendSignal
    }

    var trackedPIDs: [pid_t] {
        lock.lock()
        defer { lock.unlock() }
        return pids.sorted()
    }

    func register(_ pid: pid_t) {
        guard pid > 0 else { return }
        lock.lock()
        defer { lock.unlock() }
        pids.insert(pid)
    }

    func unregister(_ pid: pid_t) {
        lock.lock()
        defer { lock.unlock() }
        pids.remove(pid)
    }

    @discardableResult
    func terminateAll() -> [pid_t] {
        lock.lock()
        let targets = pids.sorted()
        pids.removeAll()
        lock.unlock()

        targets.forEach(sendSignal)
        return targets
    }
}
