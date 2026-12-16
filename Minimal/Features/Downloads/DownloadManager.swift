import Foundation
import Combine
import SwiftUI

// All mutable state of DownloadTask and DownloadManager is touched on the main queue:
// tasks are appended, mutated and cancelled from main-thread call sites, and the
// polling loop hops back with `MainActor.run`.
open class DownloadTask: Identifiable, ObservableObject, @unchecked Sendable {
    public let id = UUID()
    let url: URL
    let filename: String
    @Published var output: String = ""
    @Published var isFinished: Bool = false
    @Published var progress: Double = 0.0
    @Published var downloadSpeed: UInt64 = 0
    @Published var totalBytes: UInt64 = 0
    @Published var completedBytes: UInt64 = 0

    /// RPC session that drives this download. The manager assigns it before `start`.
    var rpcClient: Aria2RPCClient?

    /// Called on the main queue once, when the download stops being tracked.
    var onFinish: (() -> Void)?

    private let pollInterval: Duration = .milliseconds(500)
    private let logLimit = 20_000
    private var pollTask: Task<Void, Never>?
    private var gid: String?
    private var isCancelled = false

    init(url: URL) {
        self.url = url
        self.filename = url.lastPathComponent.isEmpty ? url.absoluteString : url.lastPathComponent
    }

    func start(cookies: String, userAgent: String, referer: String, directory: String, maxConnections: Int = 1, split: Int = 5, minSplitSize: String = "1M") {
        guard let client = rpcClient else {
            fail(with: Aria2RPCError.transport("No aria2 session available"))
            return
        }

        let downloadOptions = Aria2DownloadOptions(
            directory: directory,
            maxConnectionsPerServer: maxConnections,
            split: split,
            minSplitSize: minSplitSize,
            cookie: cookies,
            referer: referer,
            userAgent: userAgent
        )
        let uri = url.absoluteString
        record("Submitting \(filename) to aria2.")

        pollTask = Task { [weak self] in
            guard let self else { return }
            do {
                let gid = try await client.addUri([uri], options: downloadOptions.rpcOptions)
                let cancelled = await MainActor.run { () -> Bool in
                    self.gid = gid
                    self.record("Queued as \(gid).")
                    return self.isCancelled
                }

                if cancelled {
                    _ = try? await client.remove(gid)
                    return
                }

                await self.track(client: client, gid: gid)
            } catch {
                await MainActor.run {
                    self.fail(with: error)
                }
            }
        }
    }

    func cancel() {
        isCancelled = true
        pollTask?.cancel()
        pollTask = nil
        record("Cancel requested.")

        guard let client = rpcClient, let gid else {
            finish()
            return
        }

        Task { [weak self] in
            guard let self else { return }
            _ = try? await client.remove(gid)
            await MainActor.run {
                self.finish()
            }
        }
    }

    func fail(with error: Error) {
        record("Failed: \(error.localizedDescription)")
        finish()
    }

    // MARK: - Tracking

    private func track(client: Aria2RPCClient, gid: String) async {
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: pollInterval)
            } catch {
                return
            }

            do {
                let status = try await client.tellStatus(gid)
                let finished = await MainActor.run { self.apply(status) }
                if finished {
                    return
                }
            } catch {
                await MainActor.run {
                    self.fail(with: error)
                }
                return
            }
        }
    }

    /// Returns true when aria2 will report nothing new for this download.
    @discardableResult
    func apply(_ status: Aria2Status) -> Bool {
        totalBytes = status.totalLength
        completedBytes = status.completedLength

        switch status.status {
        case .active, .waiting, .paused:
            progress = min(max(status.progress, progress), 1)
            downloadSpeed = status.downloadSpeed
            return false
        case .complete:
            progress = 1.0
            downloadSpeed = 0
            record("Completed: \(status.files.first?.path ?? filename)")
            finish()
            return true
        case .error:
            downloadSpeed = 0
            record("Failed: \(status.errorMessage ?? "aria2 error \(status.errorCode ?? 0)")")
            finish()
            return true
        case .removed:
            downloadSpeed = 0
            record("Removed from aria2.")
            finish()
            return true
        }
    }

    /// Single exit point so `onFinish` runs exactly once, on the main queue.
    private func finish() {
        guard !isFinished else { return }
        isFinished = true
        onFinish?()
    }

    private func record(_ line: String) {
        let time = Date().formatted(date: .omitted, time: .standard)
        output += "[\(time)] \(line)\n"
        if output.utf8.count > logLimit {
            output = String(output.suffix(logLimit / 2))
        }
    }
}

open class DownloadManager: ObservableObject, @unchecked Sendable {
    @Published var tasks: [DownloadTask] = []
    @Published var downloadToast: DownloadToast?

    private let daemon = Aria2Daemon()
    private let idleDelay: DispatchTimeInterval = .seconds(3)
    private var idleShutdown: DispatchWorkItem?
    private var toastDismissal: Task<Void, Never>?

    func addDownload(url: URL, cookies: String, userAgent: String, referer: String) {
        let defaults = UserDefaults.standard
        let askEachTime = defaults.bool(forKey: "askForDownloadLocation")

        var directory: String
        if askEachTime {
            let picked = Thread.isMainThread
                ? Self.pickDownloadDirectory()
                : DispatchQueue.main.sync { Self.pickDownloadDirectory() }
            guard let picked else { return }
            directory = picked
        } else {
            let savedPath = defaults.string(forKey: "defaultDownloadDirectory") ?? ""
			
			if savedPath.isEmpty {
				directory = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first!.path
			} else {
				directory = savedPath
			}
        }

        let maxConnections = defaults.integer(forKey: "aria2MaxConnectionsPerServer")
        let split = defaults.integer(forKey: "aria2SplitConnections")
        let minSplitSize = defaults.string(forKey: "aria2MinSplitSize") ?? "1M"

        let task = DownloadTask(url: url)
        task.onFinish = { [weak self] in
            self?.scheduleIdleShutdown()
        }

        let targetDirectory = directory
        Task { @MainActor in
            self.cancelIdleShutdown()
            self.tasks.append(task)

            do {
                let client = try await self.daemon.start()
                task.rpcClient = client
                task.start(
                    cookies: cookies,
                    userAgent: userAgent,
                    referer: referer,
                    directory: targetDirectory,
                    maxConnections: maxConnections,
                    split: split,
                    minSplitSize: minSplitSize
                )
                self.showToast(for: task)
            } catch {
                task.fail(with: error)
            }
        }
    }

    @MainActor
    private func showToast(for task: DownloadTask) {
        toastDismissal?.cancel()
        let toast = DownloadToast(message: "Started downloading \(task.filename)")
        downloadToast = toast
        toastDismissal = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled, let self, self.downloadToast?.id == toast.id else { return }
            self.downloadToast = nil
        }
    }

    private static func pickDownloadDirectory() -> String? {
        // The panel is main-actor isolated; both call sites are on the main thread by
        // the time this runs, so assert that instead of deferring the pick asynchronously.
        if Thread.isMainThread {
            return MainActor.assumeIsolated { presentDirectoryPanel() }
        }
        return DispatchQueue.main.sync {
            MainActor.assumeIsolated { presentDirectoryPanel() }
        }
    }

    @MainActor
    private static func presentDirectoryPanel() -> String? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.message = "Choose download destination"
        panel.prompt = "Select"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url.path
    }
    
    func cancelTask(_ task: DownloadTask) {
        task.cancel()
        tasks.removeAll { $0.id == task.id }
    }
    
    func cleanup(terminateAll: Bool) {
        if terminateAll {
            tasks.forEach { $0.cancel() }
            cancelIdleShutdown()
            Task { @MainActor in
                self.daemon.stop()
            }
        }
    }

    // MARK: - Daemon lifetime

    private func scheduleIdleShutdown() {
        idleShutdown?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.stopDaemonIfIdle()
        }
        idleShutdown = work
        DispatchQueue.main.asyncAfter(deadline: .now() + idleDelay, execute: work)
    }

    private func cancelIdleShutdown() {
        idleShutdown?.cancel()
        idleShutdown = nil
    }

    private func stopDaemonIfIdle() {
        idleShutdown = nil
        // Re-check on the main actor so a download added after the timer fired keeps
        // the daemon alive instead of being cancelled mid-launch.
        Task { @MainActor in
            guard !self.tasks.contains(where: { !$0.isFinished }) else { return }
            self.daemon.stop()
        }
    }
}
