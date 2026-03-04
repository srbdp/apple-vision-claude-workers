import Foundation
import Network
import os
import CommonCrypto
import ClaudeWorkersShared

/// Combined HTTP + WebSocket server using Network.framework.
///
/// - HTTP POST `/events`: Receives `HookEvent` JSON from Claude Code hooks.
/// - HTTP GET `/health`: Health check endpoint.
/// - WebSocket `/stream`: Maintains persistent connections to Vision Pro clients
///   and broadcasts events in real time.
///
/// The server binds to port 8099 and advertises itself via Bonjour.
/// Uses plain TCP and handles WebSocket upgrade manually so both HTTP and
/// WebSocket work on the same port.
final class HTTPHookServer: @unchecked Sendable {

    // MARK: - Thread Safety
    // This class is @unchecked Sendable because NWListener and NWConnection are not
    // Sendable, yet callbacks fire on background queues while the class is owned by
    // @MainActor SessionManager.
    //
    // Mutable state protection:
    // - `webSocketClients`: Protected by `clientLock` (NSLock). All reads and writes
    //   go through `clientLock.lock()`/`unlock()` or `clientLock.withLock {}`.
    // - `listener`: Only mutated in `start()` and `stop()`, which are called
    //   sequentially from the main actor via SessionManager.
    // - `onEvent`, `onClientCountChanged`, `sessionListProvider`: Set once during
    //   setup before `start()` is called. Never mutated after server start.
    // - `jsonEncoder`, `jsonDecoder`, `port`, `bonjourAdvertiser`, `logger`:
    //   Immutable after init.

    // MARK: - Types

    /// Callback invoked on the main actor when a hook event arrives via HTTP POST.
    typealias EventHandler = @Sendable (HookEvent) -> Void

    /// Callback invoked when the number of connected WebSocket clients changes.
    typealias ClientCountHandler = @Sendable (Int) -> Void

    // MARK: - Properties

    private let logger = Logger(subsystem: "com.claudeworkers.companion", category: "HTTPHookServer")
    private let port: NWEndpoint.Port
    private let bonjourAdvertiser = BonjourAdvertiser()
    private var listener: NWListener?

    /// All active WebSocket client connections, keyed by a unique identifier.
    private var webSocketClients: [ObjectIdentifier: NWConnection] = [:]
    private let clientLock = NSLock()

    /// External handlers.
    var onEvent: EventHandler?
    var onClientCountChanged: ClientCountHandler?

    /// Session list provider for responding to `requestSessionList` messages.
    var sessionListProvider: (@Sendable () -> [SessionInfo])?

    /// Number of currently connected WebSocket clients.
    var connectedClientCount: Int {
        clientLock.withLock { webSocketClients.count }
    }

    // MARK: - Lifecycle

    init(port: UInt16 = BonjourConstants.defaultPort) {
        self.port = NWEndpoint.Port(rawValue: port) ?? NWEndpoint.Port(rawValue: 8099)!
    }

    /// Start listening for HTTP and WebSocket connections.
    func start() throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true

        let listener = try NWListener(using: parameters, on: self.port)
        listener.service = bonjourAdvertiser.bonjourService

        listener.stateUpdateHandler = { [weak self] state in
            self?.handleListenerState(state)
        }

        listener.newConnectionHandler = { [weak self] connection in
            self?.handleNewConnection(connection)
        }

        listener.start(queue: .global(qos: .userInitiated))
        self.listener = listener
        logger.info("HTTP/WebSocket server starting on port \(self.port.rawValue)")
    }

    /// Stop the listener and close all WebSocket connections.
    func stop() {
        listener?.cancel()
        listener = nil

        clientLock.lock()
        let clients = webSocketClients.values
        webSocketClients.removeAll()
        clientLock.unlock()

        for client in clients {
            client.cancel()
        }

        bonjourAdvertiser.didStopAdvertising()
        logger.info("HTTP/WebSocket server stopped")
    }

    /// Cached JSON encoder/decoder for messages.
    private let jsonEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private let jsonDecoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    /// Broadcast a WebSocket message to all connected Vision Pro clients.
    func broadcast(_ message: WebSocketMessage) {
        guard let data = try? jsonEncoder.encode(message) else {
            logger.error("Failed to encode WebSocket message for broadcast")
            return
        }

        let frame = encodeWebSocketFrame(data: data, opcode: 0x01) // text frame

        clientLock.lock()
        let clients = Array(webSocketClients.values)
        clientLock.unlock()

        for client in clients {
            client.send(
                content: frame,
                completion: .contentProcessed { [weak self] error in
                    if let error {
                        self?.logger.warning("Broadcast send error to client: \(error.localizedDescription)")
                        // Remove failed client so it doesn't block future broadcasts
                        self?.removeWebSocketClient(client)
                        client.cancel()
                    }
                }
            )
        }
    }

    // MARK: - Listener State

    private func handleListenerState(_ state: NWListener.State) {
        switch state {
        case .ready:
            if let port = listener?.port {
                logger.info("Server ready on port \(port.rawValue)")
                bonjourAdvertiser.didStartAdvertising(port: port)
            }
        case .failed(let error):
            logger.error("Listener failed: \(error.localizedDescription)")
            // Attempt restart after brief delay.
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [weak self] in
                try? self?.start()
            }
        case .cancelled:
            logger.info("Listener cancelled")
        default:
            break
        }
    }

    // MARK: - Connection Handling

    private func handleNewConnection(_ connection: NWConnection) {
        connection.stateUpdateHandler = { [weak self] state in
            self?.handleConnectionState(connection, state: state)
        }
        connection.start(queue: .global(qos: .userInitiated))
    }

    private func handleConnectionState(_ connection: NWConnection, state: NWConnection.State) {
        switch state {
        case .ready:
            receiveHTTPRequest(connection)
        case .failed(let error):
            logger.warning("Connection failed: \(error.localizedDescription)")
            removeWebSocketClient(connection)
            connection.cancel()
        case .cancelled:
            removeWebSocketClient(connection)
        default:
            break
        }
    }

    // MARK: - HTTP Request Handling

    private func receiveHTTPRequest(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1_048_576) { [weak self] content, _, isComplete, error in
            guard let self else { return }

            if let error {
                self.logger.warning("HTTP receive error: \(error.localizedDescription)")
                connection.cancel()
                return
            }

            guard let data = content, !data.isEmpty else {
                if isComplete {
                    connection.cancel()
                }
                return
            }

            self.processHTTPData(data, connection: connection)
        }
    }

    private func processHTTPData(_ data: Data, connection: NWConnection) {
        guard let requestString = String(data: data, encoding: .utf8) else {
            sendHTTPResponse(connection, statusCode: 400, body: "Invalid request encoding")
            return
        }

        let lines = requestString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            sendHTTPResponse(connection, statusCode: 400, body: "Empty request")
            return
        }

        let parts = requestLine.split(separator: " ", maxSplits: 2)
        guard parts.count >= 2 else {
            sendHTTPResponse(connection, statusCode: 400, body: "Malformed request line")
            return
        }

        let method = String(parts[0])
        let path = String(parts[1])

        // Parse headers into a dictionary.
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if line.isEmpty { break } // End of headers
            if let colonIndex = line.firstIndex(of: ":") {
                let key = line[line.startIndex..<colonIndex].trimmingCharacters(in: .whitespaces).lowercased()
                let value = line[line.index(after: colonIndex)...].trimmingCharacters(in: .whitespaces)
                headers[key] = value
            }
        }

        // Check for WebSocket upgrade request.
        if method == "GET" && path == "/stream" &&
           headers["upgrade"]?.lowercased() == "websocket" &&
           headers["connection"]?.lowercased().contains("upgrade") == true,
           let wsKey = headers["sec-websocket-key"] {
            handleWebSocketUpgrade(connection: connection, key: wsKey)
            return
        }

        // Find the body (after the blank line separating headers from body).
        var body: Data?
        if let bodyRange = requestString.range(of: "\r\n\r\n") {
            let bodyString = String(requestString[bodyRange.upperBound...])
            if !bodyString.isEmpty {
                body = bodyString.data(using: .utf8)
            }
        }

        switch (method, path) {
        case ("POST", "/events"):
            handlePostEvent(body: body, connection: connection)
        case ("GET", "/health"):
            let clientCount = connectedClientCount
            sendHTTPResponse(connection, statusCode: 200, body: "{\"status\":\"ok\",\"clients\":\(clientCount)}")
        case ("GET", "/stream"):
            sendHTTPResponse(connection, statusCode: 426, body: "Upgrade to WebSocket required")
        default:
            sendHTTPResponse(connection, statusCode: 404, body: "Not found")
        }
    }

    private func handlePostEvent(body: Data?, connection: NWConnection) {
        guard let body, !body.isEmpty else {
            sendHTTPResponse(connection, statusCode: 400, body: "{\"error\":\"Missing or empty request body\"}")
            return
        }

        do {
            let event = try jsonDecoder.decode(HookEvent.self, from: body)

            // Validate required fields
            guard !event.sessionId.isEmpty else {
                logger.warning("Received hook event with empty sessionId")
                sendHTTPResponse(connection, statusCode: 400, body: "{\"error\":\"Missing required field: sessionId\"}")
                return
            }

            logger.info("Received hook event: \(event.eventType.rawValue) for session \(event.sessionId)")

            onEvent?(event)
            broadcast(.hookEvent(event))

            sendHTTPResponse(connection, statusCode: 200, body: "{\"received\":true}")
        } catch let error as DecodingError {
            let detail: String
            switch error {
            case .keyNotFound(let key, _):
                detail = "Missing required field: \(key.stringValue)"
            case .typeMismatch(let type, let context):
                detail = "Type mismatch for \(context.codingPath.map(\.stringValue).joined(separator: ".")): expected \(type)"
            case .valueNotFound(_, let context):
                detail = "Null value for \(context.codingPath.map(\.stringValue).joined(separator: "."))"
            case .dataCorrupted(let context):
                detail = "Corrupted data: \(context.debugDescription)"
            @unknown default:
                detail = error.localizedDescription
            }
            logger.warning("Failed to decode hook event: \(detail)")
            sendHTTPResponse(connection, statusCode: 400, body: "{\"error\":\"\(detail)\"}")
        } catch {
            logger.warning("Failed to decode hook event: \(error.localizedDescription)")
            sendHTTPResponse(connection, statusCode: 400, body: "{\"error\":\"\(error.localizedDescription)\"}")
        }
    }

    private func sendHTTPResponse(_ connection: NWConnection, statusCode: Int, body: String) {
        let statusText: String
        switch statusCode {
        case 200: statusText = "OK"
        case 400: statusText = "Bad Request"
        case 404: statusText = "Not Found"
        case 426: statusText = "Upgrade Required"
        default: statusText = "Error"
        }

        let response = "HTTP/1.1 \(statusCode) \(statusText)\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"

        let responseData = Data(response.utf8)
        connection.send(
            content: responseData,
            completion: .contentProcessed { _ in
                connection.cancel()
            }
        )
    }

    // MARK: - WebSocket Upgrade

    /// Perform the WebSocket handshake and register the connection as a WebSocket client.
    private func handleWebSocketUpgrade(connection: NWConnection, key: String) {
        let acceptKey = computeWebSocketAcceptKey(key)
        let response = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(acceptKey)\r\n\r\n"
        let responseData = Data(response.utf8)

        connection.send(content: responseData, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            if let error {
                self.logger.warning("WebSocket upgrade response failed: \(error.localizedDescription)")
                connection.cancel()
                return
            }
            self.registerWebSocketClient(connection)
            self.receiveWebSocketFrames(connection)
        })
    }

    /// Compute the Sec-WebSocket-Accept header value per RFC 6455.
    private func computeWebSocketAcceptKey(_ clientKey: String) -> String {
        let magic = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
        let combined = clientKey + magic
        let data = Data(combined.utf8)

        var digest = [UInt8](repeating: 0, count: Int(CC_SHA1_DIGEST_LENGTH))
        data.withUnsafeBytes { buffer in
            _ = CC_SHA1(buffer.baseAddress, CC_LONG(data.count), &digest)
        }

        return Data(digest).base64EncodedString()
    }

    // MARK: - WebSocket Frame Encoding/Decoding

    /// Encode data into a WebSocket frame (server-to-client, no masking).
    private func encodeWebSocketFrame(data: Data, opcode: UInt8) -> Data {
        var frame = Data()
        frame.append(0x80 | opcode) // FIN + opcode

        let length = data.count
        if length < 126 {
            frame.append(UInt8(length))
        } else if length < 65536 {
            frame.append(126)
            frame.append(UInt8((length >> 8) & 0xFF))
            frame.append(UInt8(length & 0xFF))
        } else {
            frame.append(127)
            for i in (0..<8).reversed() {
                frame.append(UInt8((length >> (i * 8)) & 0xFF))
            }
        }

        frame.append(data)
        return frame
    }

    /// Receive and decode WebSocket frames from a client connection.
    private func receiveWebSocketFrames(_ connection: NWConnection) {
        // Read at least 2 bytes (minimum WebSocket frame header).
        connection.receive(minimumIncompleteLength: 2, maximumLength: 1_048_576) { [weak self] content, _, isComplete, error in
            guard let self else { return }

            if let error {
                self.logger.warning("WebSocket receive error: \(error.localizedDescription)")
                self.removeWebSocketClient(connection)
                connection.cancel()
                return
            }

            guard let data = content, data.count >= 2 else {
                if isComplete {
                    self.removeWebSocketClient(connection)
                    connection.cancel()
                }
                return
            }

            self.processWebSocketData(data, connection: connection)
        }
    }

    /// Parse a WebSocket frame from raw TCP data.
    private func processWebSocketData(_ data: Data, connection: NWConnection) {
        guard data.count >= 2 else {
            receiveWebSocketFrames(connection)
            return
        }

        let firstByte = data[data.startIndex]
        let secondByte = data[data.startIndex + 1]

        let opcode = firstByte & 0x0F
        let isMasked = (secondByte & 0x80) != 0
        var payloadLength = UInt64(secondByte & 0x7F)
        var offset = 2

        // Handle extended payload lengths.
        if payloadLength == 126 {
            guard data.count >= offset + 2 else {
                receiveWebSocketFrames(connection)
                return
            }
            payloadLength = UInt64(data[data.startIndex + offset]) << 8 | UInt64(data[data.startIndex + offset + 1])
            offset += 2
        } else if payloadLength == 127 {
            guard data.count >= offset + 8 else {
                receiveWebSocketFrames(connection)
                return
            }
            payloadLength = 0
            for i in 0..<8 {
                payloadLength = (payloadLength << 8) | UInt64(data[data.startIndex + offset + i])
            }
            offset += 8
        }

        // Read masking key if present.
        var maskingKey: [UInt8] = []
        if isMasked {
            guard data.count >= offset + 4 else {
                receiveWebSocketFrames(connection)
                return
            }
            maskingKey = Array(data[(data.startIndex + offset)..<(data.startIndex + offset + 4)])
            offset += 4
        }

        // Validate we have enough data for the payload.
        let expectedEnd = offset + Int(payloadLength)
        guard data.count >= expectedEnd else {
            // Need more data - read the rest then process.
            let remaining = expectedEnd - data.count
            connection.receive(minimumIncompleteLength: remaining, maximumLength: remaining + 4096) { [weak self] moreContent, _, _, error in
                guard let self else { return }
                if let error {
                    self.logger.warning("WebSocket continuation receive error: \(error.localizedDescription)")
                    self.removeWebSocketClient(connection)
                    connection.cancel()
                    return
                }
                if let moreData = moreContent {
                    var combined = data
                    combined.append(moreData)
                    self.processWebSocketData(combined, connection: connection)
                } else {
                    self.removeWebSocketClient(connection)
                    connection.cancel()
                }
            }
            return
        }

        // Extract and unmask payload.
        var payload = Data(data[(data.startIndex + offset)..<(data.startIndex + expectedEnd)])
        if isMasked {
            for i in 0..<payload.count {
                payload[payload.startIndex + i] ^= maskingKey[i % 4]
            }
        }

        switch opcode {
        case 0x01: // Text frame
            handleWebSocketMessage(payload, from: connection)
        case 0x08: // Close frame
            // Send close frame back.
            let closeFrame = encodeWebSocketFrame(data: Data(), opcode: 0x08)
            connection.send(content: closeFrame, completion: .contentProcessed { [weak self] _ in
                self?.removeWebSocketClient(connection)
                connection.cancel()
            })
            return
        case 0x09: // Ping
            let pongFrame = encodeWebSocketFrame(data: payload, opcode: 0x0A)
            connection.send(content: pongFrame, completion: .contentProcessed { _ in })
        case 0x0A: // Pong - ignore
            break
        default:
            logger.debug("Unhandled WebSocket opcode: \(opcode)")
        }

        // Continue receiving frames.
        receiveWebSocketFrames(connection)
    }

    // MARK: - WebSocket Client Management

    private func registerWebSocketClient(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        clientLock.lock()
        let alreadyRegistered = webSocketClients[id] != nil
        if !alreadyRegistered {
            webSocketClients[id] = connection
        }
        let count = webSocketClients.count
        clientLock.unlock()

        if !alreadyRegistered {
            logger.info("WebSocket client connected (total: \(count))")
            onClientCountChanged?(count)
        }
    }

    private func removeWebSocketClient(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        clientLock.lock()
        let removed = webSocketClients.removeValue(forKey: id) != nil
        let count = webSocketClients.count
        clientLock.unlock()

        if removed {
            logger.info("WebSocket client disconnected (total: \(count))")
            onClientCountChanged?(count)
        }
    }

    // MARK: - WebSocket Message Handling

    private func handleWebSocketMessage(_ data: Data, from connection: NWConnection) {
        do {
            let message = try jsonDecoder.decode(WebSocketMessage.self, from: data)
            switch message {
            case .requestSessionList:
                let sessions = sessionListProvider?() ?? []
                sendWebSocketMessage(.sessionList(sessions), to: connection)
            case .ping:
                sendWebSocketMessage(.pong, to: connection)
            default:
                logger.debug("Received WebSocket message: \(String(describing: message))")
            }
        } catch {
            logger.warning("Failed to decode WebSocket message: \(error.localizedDescription)")
        }
    }

    private func sendWebSocketMessage(_ message: WebSocketMessage, to connection: NWConnection) {
        guard let data = try? jsonEncoder.encode(message) else {
            logger.error("Failed to encode WebSocket response")
            return
        }

        let frame = encodeWebSocketFrame(data: data, opcode: 0x01) // text frame

        connection.send(
            content: frame,
            completion: .contentProcessed { [weak self] error in
                if let error {
                    self?.logger.warning("WebSocket send error: \(error.localizedDescription)")
                }
            }
        )
    }
}
