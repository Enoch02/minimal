import Foundation

/// Per-download aria2 options, kept as a value type so the mapping from app settings
/// to RPC keys can be tested without launching a daemon.
struct Aria2DownloadOptions: Equatable, Sendable {
    let directory: String
    let maxConnectionsPerServer: Int
    let split: Int
    let minSplitSize: String
    let cookie: String
    let referer: String
    let userAgent: String

    /// Keys understood by `aria2.addUri`. Empty credentials are omitted so aria2
    /// keeps its own defaults instead of receiving blank headers.
    var rpcOptions: [String: Any] {
        var options: [String: Any] = [
            "dir": directory,
            "max-connection-per-server": String(maxConnectionsPerServer),
            "split": String(split),
            "min-split-size": minSplitSize,
            "continue": "true",
        ]

        if !cookie.isEmpty {
            options["header"] = ["Cookie: \(cookie)"]
        }
        if !referer.isEmpty {
            options["referer"] = referer
        }
        if !userAgent.isEmpty {
            options["user-agent"] = userAgent
        }

        return options
    }
}
