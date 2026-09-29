import Foundation
import Network

/// The same server, reachable at a URL.
///
/// Streamable HTTP, which is the transport an agent platform can use when it cannot spawn
/// a process on this Mac: one endpoint that takes a POSTed JSON-RPC message and answers
/// with one. Hosted platforms, n8n, Zapier and anything else that only knows how to make a
/// request can reach it; stdio cannot serve any of them.
///
/// Bound to the loopback address unless told otherwise, so it is not on the network by
/// accident. Reaching it from elsewhere is a tunnel the user sets up deliberately.
public final class MurmurMCPHTTP: @unchecked Sendable {
    private let server: MurmurMCPServer
    private let port: NWEndpoint.Port
    private let onlyLoopback: Bool
    /// Required in the Authorization header, always. There is no unprotected mode.
    private let token: String
    private var listener: NWListener?

    public init(server: MurmurMCPServer, port: UInt16, token: String, onlyLoopback: Bool = true) {
        self.server = server
        self.port = NWEndpoint.Port(rawValue: port) ?? 8787
        self.onlyLoopback = onlyLoopback
        self.token = token
    }

    public func start() throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        // Loopback only, by interface rather than by pinning the local endpoint: pinning
        // it and naming a port at the same time is rejected outright, with EINVAL and
        // nothing to say which of the two it objected to.
        if onlyLoopback {
            parameters.requiredInterfaceType = .loopback
        }
        let listener = try NWListener(using: parameters, on: port)
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        listener.start(queue: .global())
        self.listener = listener
    }

    public func stop() {
        listener?.cancel()
        listener = nil
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: .global())
        receive(on: connection, carried: Data())
    }

    /// Reads until the body named by Content-Length has all arrived.
    ///
    /// A POST does not necessarily land in one packet, and answering half a message is how
    /// a client ends up waiting for a reply that was already sent to nothing.
    private func receive(on connection: NWConnection, carried: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) {
            [weak self] chunk, _, isComplete, error in
            guard let self else { return }
            var data = carried
            if let chunk { data.append(chunk) }
            if error != nil { connection.cancel(); return }

            guard let request = HTTPRequest(data) else {
                if isComplete { connection.cancel() } else { self.receive(on: connection, carried: data) }
                return
            }
            Task { await self.answer(request, on: connection) }
        }
    }

    private func answer(_ request: HTTPRequest, on connection: NWConnection) async {
        // A browser or a platform checking the endpoint before it uses it.
        if request.method == "GET" {
            send(status: "200 OK", body: Data("murmur mcp\n".utf8), type: "text/plain", on: connection)
            return
        }
        guard request.method == "POST" else {
            send(status: "405 Method Not Allowed", body: Data(), type: "text/plain", on: connection)
            return
        }
        guard MCPToken.matches(request.bearer, token) else {
            send(status: "401 Unauthorized",
                 body: Data("{\"error\":\"bad token\"}".utf8),
                 type: "application/json", on: connection)
            return
        }
        guard let message = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any]
        else {
            send(status: "400 Bad Request", body: Data(), type: "application/json", on: connection)
            return
        }
        guard let reply = await server.handle(message) else {
            // A notification. Accepted, with nothing to say back.
            send(status: "202 Accepted", body: Data(), type: "application/json", on: connection)
            return
        }
        let encoded = (try? JSONSerialization.data(withJSONObject: reply)) ?? Data()
        send(status: "200 OK", body: encoded, type: "application/json", on: connection)
    }

    private func send(status: String, body: Data, type: String, on connection: NWConnection) {
        var head = "HTTP/1.1 \(status)\r\n"
        head += "Content-Type: \(type)\r\n"
        head += "Content-Length: \(body.count)\r\n"
        head += "Connection: close\r\n\r\n"
        var out = Data(head.utf8)
        out.append(body)
        connection.send(content: out, completion: .contentProcessed { _ in connection.cancel() })
    }
}

/// Just enough of a request to answer one.
struct HTTPRequest {
    let method: String
    let path: String
    let bearer: String?
    let body: Data

    /// Nil while the message is still arriving.
    init?(_ data: Data) {
        guard let separator = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        guard let head = String(data: data[..<separator.lowerBound], encoding: .utf8) else { return nil }
        let lines = head.components(separatedBy: "\r\n")
        let request = lines.first?.components(separatedBy: " ") ?? []
        guard request.count >= 2 else { return nil }

        var length = 0
        var bearer: String?
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            guard parts.count == 2 else { continue }
            switch parts[0].lowercased() {
            case "content-length": length = Int(parts[1]) ?? 0
            case "authorization":
                bearer = parts[1].hasPrefix("Bearer ")
                    ? String(parts[1].dropFirst("Bearer ".count)) : parts[1]
            default: break
            }
        }
        let body = data[separator.upperBound...]
        // Still arriving.
        guard body.count >= length else { return nil }
        self.method = request[0]
        self.path = request[1]
        self.bearer = bearer
        self.body = Data(body.prefix(length))
    }
}
