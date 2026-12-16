import Testing
import Foundation
@testable import Minimal

// Returns canned JSON so the RPC client can be exercised without a daemon or network.
// Every test drives one transport sequentially, so the mutable request log is safe here.
private final class StubTransport: Aria2Transport, @unchecked Sendable {
    private let response: Result<Data, Error>
    private(set) var lastRequest: URLRequest?

    init(respondingWith data: Data) {
        self.response = .success(data)
    }

    init(failingWith error: Error) {
        self.response = .failure(error)
    }

    func post(_ request: URLRequest) async throws -> Data {
        lastRequest = request
        return try response.get()
    }
}

private func requestObject(_ request: URLRequest?) -> [String: Any] {
    guard let body = request?.httpBody,
          let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
        return [:]
    }
    return object
}

private func json(_ text: String) -> Data {
    Data(text.utf8)
}

private let activeStatus = """
{"id":"1","jsonrpc":"2.0","result":{"gid":"2089b05ecca3d829","status":"active",\
"totalLength":"1048576","completedLength":"524288","downloadSpeed":"102400",\
"dir":"/Users/example/Downloads","files":[{"index":"1","path":"/Users/example/Downloads/file.zip",\
"length":"1048576","completedLength":"524288","selected":"true"}]}}
"""

struct Aria2RPCTests {
    @Test func tellStatusSendsSecretAndGid() async throws {
        let transport = StubTransport(respondingWith: json(activeStatus))
        let client = Aria2RPCClient(port: 60_800, secret: "s3cret", transport: transport)

        _ = try await client.tellStatus("2089b05ecca3d829")

        let request = transport.lastRequest
        #expect(request?.httpMethod == "POST")
        #expect(request?.url?.scheme == "http")
        #expect(request?.url?.host == "127.0.0.1")
        #expect(request?.url?.port == 60_800)
        #expect(request?.url?.path == "/jsonrpc")

        let body = requestObject(request)
        #expect(body["method"] as? String == "aria2.tellStatus")
        #expect(body["jsonrpc"] as? String == "2.0")
        let params = body["params"] as? [Any]
        #expect(params?.count == 2)
        #expect(params?.first as? String == "token:s3cret")
        #expect(params?.last as? String == "2089b05ecca3d829")
    }

    @Test func tellStatusDecodesStringEncodedLengths() async throws {
        let transport = StubTransport(respondingWith: json(activeStatus))
        let client = Aria2RPCClient(port: 60_800, secret: "s3cret", transport: transport)

        let status = try await client.tellStatus("2089b05ecca3d829")

        #expect(status.status == .active)
        #expect(status.totalLength == 1_048_576)
        #expect(status.completedLength == 524_288)
        #expect(status.downloadSpeed == 102_400)
        #expect(status.progress == 0.5)
        #expect(status.dir == "/Users/example/Downloads")
        #expect(status.files.count == 1)
        #expect(status.files.first?.length == 1_048_576)
    }

    @Test func requestOmitsTokenWhenSecretIsEmpty() async throws {
        let transport = StubTransport(respondingWith: json(activeStatus))
        let client = Aria2RPCClient(port: 60_800, secret: "", transport: transport)

        _ = try await client.tellStatus("abc123")

        let params = requestObject(transport.lastRequest)["params"] as? [Any]
        #expect(params?.count == 1)
        #expect(params?.first as? String == "abc123")
    }

    @Test func addUriEncodesOptions() async throws {
        let transport = StubTransport(respondingWith: json(#"{"id":"1","jsonrpc":"2.0","result":"d2703803b52216d1"}"#))
        let client = Aria2RPCClient(port: 60_800, secret: "s3cret", transport: transport)

        let gid = try await client.addUri(
            ["https://example.com/file.zip"],
            options: ["dir": "/tmp", "split": "5"]
        )

        #expect(gid == "d2703803b52216d1")
        let params = requestObject(transport.lastRequest)["params"] as? [Any]
        #expect(params?.count == 3)
        #expect(params?[1] as? [String] == ["https://example.com/file.zip"])
        let options = params?[2] as? [String: Any]
        #expect(options?["dir"] as? String == "/tmp")
        #expect(options?["split"] as? String == "5")
    }

    @Test func downloadOptionsMapToRPCOptions() {
        let options = Aria2DownloadOptions(
            directory: "/Users/example/Downloads",
            maxConnectionsPerServer: 4,
            split: 8,
            minSplitSize: "2M",
            cookie: "session=abc123",
            referer: "https://example.com/page",
            userAgent: "Mozilla/5.0"
        )

        let rpc = options.rpcOptions
        #expect(rpc["dir"] as? String == "/Users/example/Downloads")
        #expect(rpc["max-connection-per-server"] as? String == "4")
        #expect(rpc["split"] as? String == "8")
        #expect(rpc["min-split-size"] as? String == "2M")
        #expect(rpc["continue"] as? String == "true")
        #expect(rpc["header"] as? [String] == ["Cookie: session=abc123"])
        #expect(rpc["referer"] as? String == "https://example.com/page")
        #expect(rpc["user-agent"] as? String == "Mozilla/5.0")
    }

    @Test func downloadOptionsOmitEmptyCredentials() {
        let options = Aria2DownloadOptions(
            directory: "/tmp",
            maxConnectionsPerServer: 1,
            split: 5,
            minSplitSize: "1M",
            cookie: "",
            referer: "",
            userAgent: ""
        )

        let rpc = options.rpcOptions
        #expect(rpc["header"] == nil)
        #expect(rpc["referer"] == nil)
        #expect(rpc["user-agent"] == nil)
    }

    @Test func startWithoutSessionFailsGracefully() {
        let task = DownloadTask(url: URL(string: "https://example.com/file.zip")!)

        task.start(cookies: "", userAgent: "", referer: "", directory: "/tmp")

        #expect(task.isFinished)
        #expect(task.output.contains("No aria2 session"))
    }

    @Test func rpcErrorIsSurfaced() async throws {
        let transport = StubTransport(
            respondingWith: json(#"{"id":"1","jsonrpc":"2.0","error":{"code":1,"message":"GID abc is not found"}}"#)
        )
        let client = Aria2RPCClient(port: 60_800, secret: "s3cret", transport: transport)

        do {
            _ = try await client.tellStatus("abc")
            Issue.record("Expected an RPC error")
        } catch let error as Aria2RPCError {
            #expect(error == .rpc(code: 1, message: "GID abc is not found"))
        }
    }

    @Test func transportErrorIsPropagated() async throws {
        let transport = StubTransport(failingWith: Aria2RPCError.transport("connection refused"))
        let client = Aria2RPCClient(port: 60_800, secret: "s3cret", transport: transport)

        await #expect(throws: Aria2RPCError.self) {
            _ = try await client.version()
        }
    }

    @Test func malformedResponseIsRejected() async throws {
        let transport = StubTransport(respondingWith: json("not json"))
        let client = Aria2RPCClient(port: 60_800, secret: "s3cret", transport: transport)

        await #expect(throws: Aria2RPCError.self) {
            _ = try await client.version()
        }
    }

    @Test func progressIsZeroWithoutTotalLength() throws {
        let status = try JSONDecoder().decode(
            Aria2Status.self,
            from: json(#"{"gid":"a","status":"active","totalLength":"0","completedLength":"0"}"#)
        )
        #expect(status.progress == 0)
    }

    @Test func completeStatusReportsFullProgress() throws {
        let status = try JSONDecoder().decode(
            Aria2Status.self,
            from: json(#"{"gid":"a","status":"complete","totalLength":"100","completedLength":"100"}"#)
        )
        #expect(status.status == .complete)
        #expect(status.progress == 1.0)
    }

    @Test func launchArgumentsEnableLoopbackRPC() {
        let arguments = Aria2Daemon.launchArguments(port: 61_234, secret: "token", parentPID: 42)

        #expect(arguments.contains("--enable-rpc=true"))
        #expect(arguments.contains("--rpc-listen-port=61234"))
        #expect(arguments.contains("--rpc-secret=token"))
        #expect(arguments.contains("--rpc-listen-all=false"))
        #expect(arguments.contains("--stop-with-process=42"))
        #expect(arguments.contains("--no-conf=true"))
        #expect(arguments.contains("--summary-interval=0"))
    }

    @Test func freeLoopbackPortIsInUserRange() throws {
        let port = try Aria2Daemon.freeLoopbackPort()
        #expect(port >= 1024)
    }
}
