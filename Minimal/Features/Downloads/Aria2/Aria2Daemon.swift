import Darwin
import Foundation

/// Owns one long-lived `aria2c` process that serves its JSON-RPC API on loopback.
///
/// One daemon per app is enough: every download is a GID inside that process, so
/// cancellation and progress become RPC calls instead of signal handling and
/// console scraping. `--stop-with-process` makes the daemon exit with the app.
@MainActor
final class Aria2Daemon {
    nonisolated init() {}

    static let executablePath = "/opt/homebrew/bin/aria2c"

    private(set) var client: Aria2RPCClient?

    /// Console output of the daemon, bounded so a long session cannot grow it without limit.
    var consoleLog: String {
        console.text
    }

    private let console = Aria2ConsoleLog()
    private var process: Process?
    private var outputPipe: Pipe?
    private var startup: Task<Aria2RPCClient, Error>?

    var isRunning: Bool {
        process?.isRunning ?? false
    }

    nonisolated static func launchArguments(port: UInt16, secret: String, parentPID: Int32) -> [String] {
        [
            "--no-conf=true",
            "--enable-rpc=true",
            "--rpc-listen-all=false",
            "--rpc-listen-port=\(port)",
            "--rpc-secret=\(secret)",
            "--summary-interval=0",
            "--console-log-level=warn",
            "--stop-with-process=\(parentPID)",
            "--continue=true",
        ]
    }

    /// Resolves a port that is free right now. The daemon binds it a few milliseconds
    /// later, so a retry in `start` covers the (rare) race against another process.
    nonisolated static func freeLoopbackPort() throws -> UInt16 {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else {
            throw Aria2RPCError.transport("Could not open a socket to find a free port")
        }
        defer { close(descriptor) }

        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr.s_addr = inet_addr("127.0.0.1")

        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                bind(descriptor, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else {
            throw Aria2RPCError.transport("Could not bind a loopback socket")
        }

        var resolved = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &resolved) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                getsockname(descriptor, sockaddrPointer, &length)
            }
        }
        guard named == 0, resolved.sin_port > 0 else {
            throw Aria2RPCError.transport("Could not read the assigned loopback port")
        }
        return UInt16(bigEndian: resolved.sin_port)
    }

    func start(timeout: Duration = .seconds(5)) async throws -> Aria2RPCClient {
        if let client, isRunning {
            return client
        }
        // `start` suspends while waiting for the RPC port, so a second caller can
        // arrive mid-launch. Sharing one task keeps a single process alive.
        if let startup {
            return try await startup.value
        }

        let startup = Task { @MainActor in
            try await self.launch(timeout: timeout)
        }
        self.startup = startup
        defer { self.startup = nil }
        return try await startup.value
    }

    private func launch(timeout: Duration) async throws -> Aria2RPCClient {
        let port = try Self.freeLoopbackPort()
        let secret = UUID().uuidString
        let process = Process()
        process.executableURL = URL(fileURLWithPath: Self.executablePath)
        process.arguments = Self.launchArguments(
            port: port,
            secret: secret,
            parentPID: ProcessInfo.processInfo.processIdentifier
        )

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        let console = self.console
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            console.append(String(decoding: data, as: UTF8.self))
        }

        do {
            try process.run()
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            throw Aria2RPCError.transport("Could not launch aria2c: \(error.localizedDescription)")
        }

        self.process = process
        self.outputPipe = pipe
        Aria2ProcessRegistry.shared.register(process.processIdentifier)

        let client = Aria2RPCClient(port: port, secret: secret)
        do {
            try await Self.waitUntilReady(client, timeout: timeout)
        } catch {
            stop()
            throw error
        }

        self.client = client
        return client
    }

    func stop() {
        startup?.cancel()
        startup = nil
        outputPipe?.fileHandleForReading.readabilityHandler = nil
        if let process {
            Aria2ProcessRegistry.shared.unregister(process.processIdentifier)
            process.terminate()
        }
        process = nil
        outputPipe = nil
        client = nil
    }

    private static func waitUntilReady(_ client: Aria2RPCClient, timeout: Duration) async throws {
        let deadline = ContinuousClock.now + timeout
        var lastError: Error = Aria2RPCError.transport("RPC server did not become ready")

        while ContinuousClock.now < deadline {
            try Task.checkCancellation()

            do {
                _ = try await client.version()
                return
            } catch {
                lastError = error
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
        throw lastError
    }
}

/// Process output is read on a background queue while the UI reads the buffer from the
/// main queue, so the buffer guards its own state instead of relying on queue affinity.
final class Aria2ConsoleLog: @unchecked Sendable {
    private let lock = NSLock()
    private let limit = 8_192
    private var buffer = ""

    var text: String {
        lock.lock()
        defer { lock.unlock() }
        return buffer
    }

    func append(_ chunk: String) {
        lock.lock()
        defer { lock.unlock() }
        buffer += chunk
        if buffer.utf8.count > limit {
            buffer = String(buffer.suffix(limit / 2))
        }
    }
}
