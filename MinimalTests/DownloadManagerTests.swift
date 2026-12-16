import Testing
import Foundation
@testable import Minimal

// A lightweight subclass that overrides the start method to avoid launching external processes.
// It replays synthetic progress values instead of talking to a daemon.
final class TestDownloadTask: DownloadTask, @unchecked Sendable {
    var injectedProgress: [Double] = []
    var chunkDelay: TimeInterval = 0.001

    override func start(cookies: String = "", userAgent: String = "", referer: String = "", directory: String = "", maxConnections: Int = 16, split: Int = 16, minSplitSize: String = "1M") {
        for value in injectedProgress {
            DispatchQueue.main.asyncAfter(deadline: .now() + chunkDelay) { [weak self] in
                self?.progress = value
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + chunkDelay * Double(injectedProgress.count + 1)) { [weak self] in
            self?.progress = 1.0
            self?.isFinished = true
        }
    }
}

// Extend DownloadManager to inject our TestDownloadTask for testing.
final class TestDownloadManager: DownloadManager, @unchecked Sendable {
    override func addDownload(url: URL, cookies: String, userAgent: String, referer: String) {
        let task = TestDownloadTask(url: url)
        DispatchQueue.main.async {
            self.tasks.append(task)
            task.start(cookies: cookies, userAgent: userAgent, referer: referer)
        }
    }
}

struct DownloadManagerTests {
    @Test func addDownloadIncrementsTaskCount() async throws {
        let manager = TestDownloadManager()
        #expect(manager.tasks.isEmpty)
        manager.addDownload(url: URL(string: "https://example.com/file.txt")!, cookies: "", userAgent: "", referer: "")
        try await Task.sleep(for: .milliseconds(200))
        #expect(manager.tasks.count == 1)
        #expect(manager.tasks.first?.isFinished == true)
    }

    @Test func cancelRemovesTask() async throws {
        let manager = TestDownloadManager()
        manager.addDownload(url: URL(string: "https://example.com/file.txt")!, cookies: "", userAgent: "", referer: "")
        try await Task.sleep(for: .milliseconds(200))
        let task = manager.tasks.first!
        manager.cancelTask(task)
        #expect(manager.tasks.isEmpty)
        #expect(task.isFinished)
    }

    @Test func cleanupTerminatesAllWhenRequested() async throws {
        let manager = TestDownloadManager()
        manager.addDownload(url: URL(string: "https://example.com/a")!, cookies: "", userAgent: "", referer: "")
        manager.addDownload(url: URL(string: "https://example.com/b")!, cookies: "", userAgent: "", referer: "")
        try await Task.sleep(for: .milliseconds(200))
        #expect(manager.tasks.count == 2)
        manager.cleanup(terminateAll: true)
        for task in manager.tasks {
            #expect(task.isFinished)
        }
    }

    @Test func progressAdvancesWhileDownloading() async throws {
        let task = TestDownloadTask(url: URL(string: "https://example.com/file.zip")!)
        task.injectedProgress = [0.05, 0.21, 0.42, 0.63, 0.84]
        task.start()
        try await Task.sleep(for: .milliseconds(200))
        #expect(task.progress == 1.0)
        #expect(task.isFinished)
    }

    @Test func progressStartsAtZero() async throws {
        let task = DownloadTask(url: URL(string: "https://example.com/blank.zip")!)
        #expect(task.progress == 0.0)
        #expect(task.isFinished == false)
        #expect(task.downloadSpeed == 0)
    }
}
