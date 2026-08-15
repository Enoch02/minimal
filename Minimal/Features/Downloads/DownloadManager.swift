import Foundation
import Combine
import SwiftUI

open class DownloadTask: Identifiable, ObservableObject {
	public let id = UUID()
    let url: URL
    let filename: String
    @Published var output: String = ""
    @Published var isFinished: Bool = false
    @Published var progress: Double = 0.0
    
    var process: Process?
    private var outputPipe: Pipe?
    private var fullOutput: String = ""
    private var progressRegex: NSRegularExpression = {
        try! NSRegularExpression(pattern: "(?:\\(|\\s|^)(\\d+)%")
    }()
    
    init(url: URL) {
        self.url = url
        self.filename = url.lastPathComponent.isEmpty ? url.absoluteString : url.lastPathComponent
    }
    
    private func parseProgress(from output: String) -> Double {
        let tail = String(output.suffix(1000))
        let range = NSRange(location: 0, length: tail.utf16.count)
        let matches = progressRegex.matches(in: tail, range: range)
        guard let lastMatch = matches.last,
              let valueRange = Range(lastMatch.range(at: 1), in: tail),
              let percentage = Double(tail[valueRange]) else {
            return self.progress
        }
        return percentage / 100.0
    }
    
    func start(cookies: String, userAgent: String, referer: String, directory: String, maxConnections: Int = 1, split: Int = 5, minSplitSize: String = "1M") {
        let process = Process()
        self.process = process
        process.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/aria2c")
        
        process.arguments = [
            "--dir=\(directory)",
            "--max-connection-per-server=\(maxConnections)",
            "--split=\(split)",
            "--min-split-size=\(minSplitSize)",
            "--continue=true",
            "--header=Cookie: \(cookies)",
            "--header=Referer: \(referer)",
            "--header=User-Agent: \(userAgent)",
            url.absoluteString
        ]
        
        let pipe = Pipe()
        self.outputPipe = pipe
        process.standardOutput = pipe
        process.standardError = pipe
        
        let fileHandle = pipe.fileHandleForReading
        fileHandle.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            if let str = String(data: data, encoding: .utf8) {
                DispatchQueue.main.async {
                    self?.fullOutput += str
                    self?.output = self?.fullOutput ?? str
                    self?.progress = self?.parseProgress(from: self?.fullOutput ?? str) ?? 0.0
                }
            }
        }
        
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                self?.isFinished = true
                self?.progress = 1.0
            }
        }
        
        do {
            try process.run()
        } catch {
            output += "Failed to launch: \(error.localizedDescription)"
            isFinished = true
        }
    }
    
    func cancel() {
        process?.terminate()
    }
}

open class DownloadManager: ObservableObject {
    @Published var tasks: [DownloadTask] = []
    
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
        DispatchQueue.main.async {
            self.tasks.append(task)
            task.start(
                cookies: cookies,
                userAgent: userAgent,
                referer: referer,
                directory: directory,
                maxConnections: maxConnections,
                split: split,
                minSplitSize: minSplitSize
            )
        }
    }

    private static func pickDownloadDirectory() -> String? {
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
        }
    }
}
