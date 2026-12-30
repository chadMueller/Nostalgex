import Foundation
import Network

/// One response from `LoopbackJSONServer`: hold `delayMs`, then send `body` as JSON.
struct LoopbackReply {
    let delayMs: Int
    let body: Any
    /// The HTTP status: a failing server can answer 500 with a JSON body.
    var status: Int = 200
}

/// A minimal HTTP/1.1 server on 127.0.0.1 for tests that load a library through a backend's
/// REAL network code: one request per connection, then close. `route` gets the path and the
/// query and returns the reply, or nil for a 404. Every request's path and query is kept in
/// `requests`, in arrival order, and its headers (names lowercased) in `requestHeaders`.
final class LoopbackJSONServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "loopback-json-server", attributes: .concurrent)
    private let route: @Sendable (String, [String: String]) -> LoopbackReply?
    private let lock = NSLock()
    private var log: [(path: String, query: [String: String])] = []
    private var headerLog: [(path: String, headers: [String: String])] = []
    private(set) var port: UInt16 = 0

    init(route: @escaping @Sendable (String, [String: String]) -> LoopbackReply?) throws {
        self.route = route
        // Loopback only: nothing off this machine can reach it, and no firewall prompt.
        let params = NWParameters.tcp
        params.requiredInterfaceType = .loopback
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: params)
    }

    var url: String { "http://127.0.0.1:\(port)" }

    var requests: [(path: String, query: [String: String])] {
        lock.lock()
        defer { lock.unlock() }
        return log
    }

    /// Each request's path and headers, in arrival order. Header names are lowercased.
    var requestHeaders: [(path: String, headers: [String: String])] {
        lock.lock()
        defer { lock.unlock() }
        return headerLog
    }

    func start() async throws {
        listener.newConnectionHandler = { [weak self] conn in self?.serve(conn) }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            var resumed = false
            listener.stateUpdateHandler = { state in
                guard !resumed else { return }
                switch state {
                case .ready: resumed = true; cont.resume()
                case .failed(let e): resumed = true; cont.resume(throwing: e)
                default: break
                }
            }
            listener.start(queue: queue)
        }
        port = listener.port?.rawValue ?? 0
    }

    func stop() { listener.cancel() }

    private func serve(_ conn: NWConnection) {
        conn.start(queue: queue)
        read(conn, buffer: Data())
    }

    private func read(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, done, error in
            guard let self else { return }
            var buf = buffer
            if let data { buf.append(data) }
            if let end = buf.range(of: Data("\r\n\r\n".utf8)) {
                self.respond(conn, head: String(decoding: buf[..<end.lowerBound], as: UTF8.self))
            } else if done || error != nil {
                conn.cancel()
            } else {
                self.read(conn, buffer: buf)
            }
        }
    }

    private func respond(_ conn: NWConnection, head: String) {
        let target = head.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
        let comps = URLComponents(string: "http://x\(target)")
        var query: [String: String] = [:]
        for q in comps?.queryItems ?? [] { query[q.name] = q.value ?? "" }
        let path = comps?.path ?? target
        var headers: [String: String] = [:]
        for line in head.components(separatedBy: "\r\n").dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        lock.lock()
        log.append((path, query))
        headerLog.append((path, headers))
        lock.unlock()
        let reply = route(path, query)
        let body = (try? JSONSerialization.data(withJSONObject: reply?.body ?? [:])) ?? Data()
        let status = reply.map { $0.status == 200 ? "200 OK" : "\($0.status) Error" } ?? "404 Not Found"
        var out = Data("HTTP/1.1 \(status)\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8)
        out.append(body)
        queue.asyncAfter(deadline: .now() + .milliseconds(reply?.delayMs ?? 0)) {
            conn.send(content: out, completion: .contentProcessed { _ in conn.cancel() })
        }
    }
}
