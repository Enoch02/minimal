import Testing
import Foundation
@testable import Minimal

private final class SignalRecorder: @unchecked Sendable {
    var pids: [pid_t] = []
}

struct Aria2ProcessRegistryTests {
    @Test func terminatesOnlyTrackedProcesses() {
        let recorder = SignalRecorder()
        let registry = Aria2ProcessRegistry { recorder.pids.append($0) }

        registry.register(101)
        registry.register(202)
        registry.unregister(101)

        #expect(registry.trackedPIDs == [202])
        #expect(registry.terminateAll() == [202])
        #expect(recorder.pids == [202])
        #expect(registry.trackedPIDs.isEmpty)
    }

    @Test func terminatesEachProcessOnce() {
        let recorder = SignalRecorder()
        let registry = Aria2ProcessRegistry { recorder.pids.append($0) }

        registry.register(303)
        _ = registry.terminateAll()
        _ = registry.terminateAll()

        #expect(recorder.pids == [303])
    }

    @Test func ignoresInvalidProcessIdentifiers() {
        let recorder = SignalRecorder()
        let registry = Aria2ProcessRegistry { recorder.pids.append($0) }

        registry.register(0)
        registry.register(-1)

        #expect(registry.trackedPIDs.isEmpty)
        #expect(registry.terminateAll().isEmpty)
        #expect(recorder.pids.isEmpty)
    }
}
