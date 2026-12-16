import Foundation

// MARK: - Errors

enum Aria2RPCError: LocalizedError, Equatable {
    case transport(String)
    case invalidResponse(String)
    case rpc(code: Int, message: String)

    var errorDescription: String? {
        switch self {
        case .transport(let message):
            return "aria2 RPC transport failed: \(message)"
        case .invalidResponse(let detail):
            return "Unexpected aria2 RPC response: \(detail)"
        case .rpc(let code, let message):
            return "aria2 RPC error \(code): \(message)"
        }
    }
}

// MARK: - Status model

struct Aria2Status: Decodable, Equatable {
    enum State: String, Decodable {
        case active
        case waiting
        case paused
        case error
        case complete
        case removed
    }

    struct File: Decodable, Equatable {
        let path: String
        let length: UInt64
        let completedLength: UInt64

        private enum CodingKeys: String, CodingKey {
            case path
            case length
            case completedLength
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            path = (try container.decodeIfPresent(String.self, forKey: .path)) ?? ""
            length = Aria2Decoding.uint64(container, .length) ?? 0
            completedLength = Aria2Decoding.uint64(container, .completedLength) ?? 0
        }
    }

    let gid: String
    let status: State
    let totalLength: UInt64
    let completedLength: UInt64
    let downloadSpeed: UInt64
    let errorCode: Int?
    let errorMessage: String?
    let dir: String?
    let files: [File]

    var progress: Double {
        guard totalLength > 0 else { return 0 }
        return min(Double(completedLength) / Double(totalLength), 1)
    }

    private enum CodingKeys: String, CodingKey {
        case gid
        case status
        case totalLength
        case completedLength
        case downloadSpeed
        case errorCode
        case errorMessage
        case dir
        case files
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        gid = try container.decode(String.self, forKey: .gid)
        status = try container.decode(State.self, forKey: .status)
        totalLength = Aria2Decoding.uint64(container, .totalLength) ?? 0
        completedLength = Aria2Decoding.uint64(container, .completedLength) ?? 0
        downloadSpeed = Aria2Decoding.uint64(container, .downloadSpeed) ?? 0
        errorCode = Aria2Decoding.int(container, .errorCode)
        errorMessage = try container.decodeIfPresent(String.self, forKey: .errorMessage)
        dir = try container.decodeIfPresent(String.self, forKey: .dir)
        files = (try? container.decodeIfPresent([File].self, forKey: .files)) ?? []
    }
}

// aria2 sends lengths, speeds and numeric codes as JSON strings. Accept both forms
private enum Aria2Decoding {
    static func uint64<K: CodingKey>(_ container: KeyedDecodingContainer<K>, _ key: K) -> UInt64? {
        if let text = try? container.decodeIfPresent(String.self, forKey: key) {
            return UInt64(text)
        }
        return try? container.decodeIfPresent(UInt64.self, forKey: key)
    }

    static func int<K: CodingKey>(_ container: KeyedDecodingContainer<K>, _ key: K) -> Int? {
        if let text = try? container.decodeIfPresent(String.self, forKey: key) {
            return Int(text)
        }
        return try? container.decodeIfPresent(Int.self, forKey: key)
    }
}

// MARK: - Transport

protocol Aria2Transport: Sendable {
    func post(_ request: URLRequest) async throws -> Data
}

struct URLSessionAria2Transport: Aria2Transport {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func post(_ request: URLRequest) async throws -> Data {
        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw Aria2RPCError.transport("HTTP \(http.statusCode)")
            }
            return data
        } catch let error as Aria2RPCError {
            throw error
        } catch {
            throw Aria2RPCError.transport(error.localizedDescription)
        }
    }
}

// MARK: - Client

/// Minimal JSON-RPC client for the loopback API of a running `aria2c`.
final class Aria2RPCClient: Sendable {
    private struct Envelope<Result: Decodable>: Decodable {
        let result: Result?
        let error: Failure?

        struct Failure: Decodable {
            let code: Int
            let message: String
        }
    }

    private struct VersionPayload: Decodable {
        let version: String
    }

    private let port: UInt16
    private let secret: String
    private let transport: Aria2Transport

    init(port: UInt16, secret: String, transport: Aria2Transport = URLSessionAria2Transport()) {
        self.port = port
        self.secret = secret
        self.transport = transport
    }

    func version() async throws -> String {
        try await call("aria2.getVersion", params: [], as: VersionPayload.self).version
    }

    func addUri(_ uris: [String], options: [String: Any] = [:]) async throws -> String {
        try await call("aria2.addUri", params: [uris, options], as: String.self)
    }

    func tellStatus(_ gid: String) async throws -> Aria2Status {
        try await call("aria2.tellStatus", params: [gid], as: Aria2Status.self)
    }

    func remove(_ gid: String) async throws -> String {
        try await call("aria2.remove", params: [gid], as: String.self)
    }

    // MARK: - Plumbing

    private func call<Result: Decodable>(_ method: String, params: [Any], as type: Result.Type) async throws -> Result {
        guard let url = endpointURL() else {
            throw Aria2RPCError.invalidResponse("Endpoint URL is invalid")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 10
        request.httpBody = try body(method: method, params: params)

        let data = try await transport.post(request)

        let envelope: Envelope<Result>
        do {
            envelope = try JSONDecoder().decode(Envelope<Result>.self, from: data)
        } catch {
            throw Aria2RPCError.invalidResponse(error.localizedDescription)
        }

        if let failure = envelope.error {
            throw Aria2RPCError.rpc(code: failure.code, message: failure.message)
        }
        guard let result = envelope.result else {
            throw Aria2RPCError.invalidResponse("Missing result for \(method)")
        }
        return result
    }

    private func endpointURL() -> URL? {
        var components = URLComponents()
        components.scheme = "http"
        components.host = "127.0.0.1"
        components.port = Int(port)
        components.path = "/jsonrpc"
        return components.url
    }

    private func body(method: String, params: [Any]) throws -> Data {
        var fullParams: [Any] = []
        if !secret.isEmpty {
            fullParams.append("token:\(secret)")
        }
        fullParams.append(contentsOf: params)

        let payload: [String: Any] = [
            "jsonrpc": "2.0",
            "id": UUID().uuidString,
            "method": method,
            "params": fullParams,
        ]

        do {
            return try JSONSerialization.data(withJSONObject: payload)
        } catch {
            throw Aria2RPCError.invalidResponse(error.localizedDescription)
        }
    }
}
