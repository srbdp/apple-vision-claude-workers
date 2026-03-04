import Foundation
import Network
import os
import ClaudeWorkersShared

/// Combined HTTP + WebSocket server using Network.framework.
///
/// - HTTP POST `/events`: Receives `HookEvent` JSON from Claude Code hooks.
/// - WebSocket `/stream`: Maintains persistent connections to Vision Pro clients
///   and broadcasts events in real time.
///
/// The server binds to port 8099 and advertises itself via Bonjour.
final class HTTPHookServer: @unchecked Sendable {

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

        // Configure WebSocket options on the TCP parameters for upgrade support.
        let wsOptions = NWProtocolWebSocket.Options()
        wsOptions.autoReplyPing = true
        parameters.defaultProtocolStack.applicationProtocols.insert(wsOptions, at: 0)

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

    /// Cached JSON encoder/decoder for WebSocket messages.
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

        let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
        let context = NWConnection.ContentContext(
            identifier: "websocket",
            metadata: [metadata]
        )

        clientLock.lock()
        let clients = Array(webSocketClients.values)
        clientLock.unlock()

        for client in clients {
            client.send(
                content: data,
                contentContext: context,
                isComplete: true,
                completion: .contentProcessed { [weak self] error in
                    if let error {
                        self?.logger.warning("Broadcast send error: \(error.localizedDescription)")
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
            // All new connections start as HTTP. WebSocket upgrades are detected
            // inside receiveHTTPRequest when protocol metadata is present.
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

    /// Check whether a connection has been upgraded to the WebSocket protocol.
    private func isWebSocketConnection(_ connection: NWConnection) -> Bool {
        // Check for WebSocket protocol metadata — plain HTTP connections won't have this.
        if let metadata = connection.metadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata {
            _ = metadata
            return true
        }
        return false
    }

    // MARK: - HTTP Request Handling

    private func receiveHTTPRequest(_ connection: NWConnection) {
        // Read up to 1 MB of data for the HTTP request.
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1_048_576) { [weak self] content, context, isComplete, error in
            guard let self else { return }

            if let error {
                self.logger.warning("HTTP receive error: \(error.localizedDescription)")
                connection.cancel()
                return
            }

            // Check if this is a WebSocket upgrade (Network.framework handles the upgrade
            // automatically when WebSocket options are set on the listener parameters).
            if let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata {
                // This connection has been upgraded to WebSocket.
                _ = metadata
                self.registerWebSocketClient(connection)
                self.receiveWebSocketMessages(connection)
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
        // Parse the HTTP request to extract the body.
        // Network.framework with WebSocket options gives us the raw TCP stream for non-WS connections.
        // We need to parse the HTTP framing ourselves for plain HTTP POSTs.
        guard let requestString = String(data: data, encoding: .utf8) else {
            sendHTTPResponse(connection, statusCode: 400, body: "Invalid request encoding")
            return
        }

        // Extract method and path from the first line.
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
            sendHTTPResponse(connection, statusCode: 200, body: "{\"status\":\"ok\"}")
        case ("GET", "/stream"):
            // WebSocket upgrade is handled automatically by Network.framework;
            // if we get a plain GET /stream, it means upgrade did not happen.
            sendHTTPResponse(connection, statusCode: 426, body: "Upgrade to WebSocket required")
        default:
            sendHTTPResponse(connection, statusCode: 404, body: "Not found")
        }
    }

    private func handlePostEvent(body: Data?, connection: NWConnection) {
        guard let body else {
            sendHTTPResponse(connection, statusCode: 400, body: "Missing request body")
            return
        }

        do {
            let event = try jsonDecoder.decode(HookEvent.self, from: body)
            logger.info("Received hook event: \(event.eventType.rawValue) for session \(event.sessionId)")

            // Notify handler on a concurrent queue so we don't block the network receive.
            onEvent?(event)

            // Broadcast to WebSocket clients.
            broadcast(.hookEvent(event))

            sendHTTPResponse(connection, statusCode: 200, body: "{\"received\":true}")
        } catch {
            logger.error("Failed to decode hook event: \(error.localizedDescription)")
            sendHTTPResponse(connection, statusCode: 400, body: "Invalid JSON: \(error.localizedDescription)")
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

    // MARK: - WebSocket Message Receiving

    private func receiveWebSocketMessages(_ connection: NWConnection) {
        connection.receiveMessage { [weak self] content, context, isComplete, error in
            guard let self else { return }

            if let error {
                self.logger.warning("WebSocket receive error: \(error.localizedDescription)")
                self.removeWebSocketClient(connection)
                connection.cancel()
                return
            }

            // Check for WebSocket close.
            if let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata {
                if metadata.opcode == .close {
                    self.removeWebSocketClient(connection)
                    connection.cancel()
                    return
                }
            }

            if let data = content, !data.isEmpty {
                self.handleWebSocketMessage(data, from: connection)
            }

            if isComplete {
                self.removeWebSocketClient(connection)
                connection.cancel()
                return
            }

            // Continue receiving messages.
            self.receiveWebSocketMessages(connection)
        }
    }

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

        let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
        let context = NWConnection.ContentContext(
            identifier: "websocket",
            metadata: [metadata]
        )

        connection.send(
            content: data,
            contentContext: context,
            isComplete: true,
            completion: .contentProcessed { [weak self] error in
                if let error {
                    self?.logger.warning("WebSocket send error: \(error.localizedDescription)")
                }
            }
        )
    }
}
