import Testing
import Foundation
@testable import Minimal

private func decodeStatus(_ text: String) throws -> Aria2Status {
    try JSONDecoder().decode(Aria2Status.self, from: Data(text.utf8))
}

private final class FinishCounter: @unchecked Sendable {
    var count = 0
}

struct DownloadTaskTests {
    @Test func activeStatusUpdatesProgressSpeedAndBytes() throws {
        let task = DownloadTask(url: URL(string: "https://example.com/file.zip")!)
        let status = try decodeStatus(
            #"{"gid":"g1","status":"active","totalLength":"1000","completedLength":"250","downloadSpeed":"500"}"#
        )

        let finished = task.apply(status)

        #expect(finished == false)
        #expect(task.progress == 0.25)
        #expect(task.totalBytes == 1000)
        #expect(task.completedBytes == 250)
        #expect(task.downloadSpeed == 500)
        #expect(task.isFinished == false)
    }

    @Test func progressNeverGoesBackwards() throws {
        let task = DownloadTask(url: URL(string: "https://example.com/file.zip")!)
        task.apply(try decodeStatus(#"{"gid":"g1","status":"active","totalLength":"1000","completedLength":"800"}"#))
        task.apply(try decodeStatus(#"{"gid":"g1","status":"waiting","totalLength":"1000","completedLength":"100"}"#))

        #expect(task.progress == 0.8)
    }

    @Test func completeStatusFinishesOnlyOnce() throws {
        let task = DownloadTask(url: URL(string: "https://example.com/file.zip")!)
        let counter = FinishCounter()
        task.onFinish = { counter.count += 1 }
        let complete = try decodeStatus(
            #"{"gid":"g1","status":"complete","totalLength":"1000","completedLength":"1000","downloadSpeed":"100"}"#
        )

        #expect(task.apply(complete))
        #expect(task.apply(complete))

        #expect(task.isFinished)
        #expect(task.progress == 1.0)
        #expect(task.downloadSpeed == 0)
        #expect(counter.count == 1)
    }

    @Test func errorStatusLogsAria2Message() throws {
        let task = DownloadTask(url: URL(string: "https://example.com/file.zip")!)
        let status = try decodeStatus(
            #"{"gid":"g1","status":"error","totalLength":"1000","completedLength":"10","errorCode":"3","errorMessage":"Resource not found"}"#
        )

        #expect(task.apply(status))
        #expect(task.isFinished)
        #expect(task.output.contains("Resource not found"))
    }

    @Test func removedStatusFinishes() throws {
        let task = DownloadTask(url: URL(string: "https://example.com/file.zip")!)
        let status = try decodeStatus(#"{"gid":"g1","status":"removed","totalLength":"1000","completedLength":"10"}"#)

        #expect(task.apply(status))
        #expect(task.isFinished)
        #expect(task.output.contains("Removed"))
    }
}
