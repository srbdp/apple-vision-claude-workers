import Foundation
import os
import ClaudeWorkersShared

// MARK: - WebSocketClient

/// WebSocket client for connecting to the Mac companion app.
///
/// Implements `EventStreamProvider` from shared models. Handles
/// sending and receiving `WebSocketMessage` JSON, with automatic
/// reconnection on disconnect using exponential backoff.
final class WebSocketClient: EventStreamProvider, @unchecked Sendable {

    // MARK: - Thread Safety
    // This class is @unchecked Sendable because URLSessionWebSocketTask is not Sendable
    // and the class is accessed from both the main actor (via WorkerManager) and
    // URLSession's delegate queue.
    //
    // Mutable state safety:
    // - `isConnected`, `shouldReconnect`, `reconnectAttempt`: Only mutated from
    //   connect()/disconnect()/tearDown()/handleDisconnection()/scheduleReconnect(),
    //   which are always called sequentially from a single Task chain or from
    //   the owning WorkerManager on @MainActor.
    // - `webSocketTask`: Set in connect(), cleared in tearDown(). Both are called
    //   from the same Task chain. The task itself is thread-safe for send/receive.
    // - `pingTask`, `receiveTask`, `reconnectTask`: Only mutated in their respective
    //   start methods and tearDown(), called from the connect/disconnect path.
    // - `delegate`: Set once during setup, never mutated after.
    // - `encoder`, `decoder`, `session`, `url`: Immutable after init.

    // MARK: - Properties

    weak var delegate: EventStreamDelegate?

    /// Whether the client is currently connected.
    private(set) var isConnected: Bool = false

    /// The URL to connect to.
    private let url: URL

    /// The underlying WebSocket task.
    private var webSocketTask: URLSessionWebSocketTask?

    /// URL session for creating WebSocket tasks.
    private let session: URLSession

    /// Whether auto-reconnect is enabled.
    private var shouldReconnect: Bool = true

    /// Current reconnect attempt count (for exponential backoff).
    private var reconnectAttempt: Int = 0

    /// Maximum reconnect delay in seconds.
    private let maxReconnectDelay: TimeInterval = 30.0

    /// Base reconnect delay in seconds.
    private let baseReconnectDelay: TimeInterval = 1.0

    /// Task for the ping/keep-alive loop.
    private var pingTask: Task<Void, Never>?

    /// Task for the receive loop.
    private var receiveTask: Task<Void, Never>?

    /// Task for auto-reconnect.
    private var reconnectTask: Task<Void, Never>?

    /// JSON encoder for outgoing messages.
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    /// JSON decoder for incoming messages.
    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    private static let logger = Logger(
        subsystem: "com.claudeworkers.vision",
        category: "WebSocketClient"
    )

    // MARK: - Init

    /// Creates a WebSocket client targeting the given URL.
    /// - Parameter url: The WebSocket endpoint URL (ws:// or wss://).
    init(url: URL) {
        self.url = url
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = true
        self.session = URLSession(configuration: config)
    }

    // MARK: - EventStreamProvider

    /// Connects to the WebSocket server.
    func connect() async throws {
        guard !isConnected else {
            Self.logger.info("Already connected")
            return
        }

        shouldReconnect = true

        let task = session.webSocketTask(with: url)
        task.maximumMessageSize = 4 * 1024 * 1024 // 4 MB
        self.webSocketTask = task

        task.resume()
        isConnected = true
        reconnectAttempt = 0

        Self.logger.info("Connected to \(self.url.absoluteString)")
        delegate?.eventStreamDidConnect(self)

        // Start receive loop
        startReceiveLoop()

        // Start ping loop
        startPingLoop()

        // Request initial session list
        requestSessionList()
    }

    /// Disconnects from the WebSocket server.
    func disconnect() {
        shouldReconnect = false
        tearDown()
        Self.logger.info("Disconnected from WebSocket")
    }

    /// Requests the current list of sessions from the Mac companion.
    func requestSessionList() {
        send(message: .requestSessionList)
    }

    // MARK: - Sending

    /// Sends a `WebSocketMessage` to the server.
    /// - Parameter message: The message to send.
    func send(message: WebSocketMessage) {
        guard let task = webSocketTask, isConnected else {
            Self.logger.warning("Cannot send message: not connected")
            return
        }

        do {
            let data = try encoder.encode(message)
            let wsMessage = URLSessionWebSocketTask.Message.data(data)
            task.send(wsMessage) { error in
                if let error {
                    Self.logger.error("Failed to send message: \(error.localizedDescription)")
                }
            }
        } catch {
            Self.logger.error("Failed to encode message: \(error.localizedDescription)")
        }
    }

    // MARK: - Receive Loop

    /// Starts the async receive loop listening for incoming messages.
    private func startReceiveLoop() {
        receiveTask?.cancel()
        receiveTask = Task { [weak self] in
            guard let self else { return }

            while !Task.isCancelled && self.isConnected {
                do {
                    guard let task = self.webSocketTask else { break }
                    let message = try await task.receive()

                    switch message {
                    case .data(let data):
                        self.handleReceivedData(data)
                    case .string(let text):
                        if let data = text.data(using: .utf8) {
                            self.handleReceivedData(data)
                        }
                    @unknown default:
                        Self.logger.warning("Received unknown WebSocket message type")
                    }
                } catch {
                    if !Task.isCancelled {
                        Self.logger.error("WebSocket receive error: \(error.localizedDescription)")
                        self.handleDisconnection()
                    }
                    break
                }
            }
        }
    }

    /// Parses and dispatches a received data payload.
    private func handleReceivedData(_ data: Data) {
        do {
            let message = try decoder.decode(WebSocketMessage.self, from: data)
            dispatchMessage(message)
        } catch {
            Self.logger.error("Failed to decode WebSocket message: \(error.localizedDescription)")
            if let text = String(data: data, encoding: .utf8) {
                Self.logger.debug("Raw message: \(text.prefix(200))")
            }
        }
    }

    /// Routes a decoded message to the appropriate delegate method.
    private func dispatchMessage(_ message: WebSocketMessage) {
        switch message {
        case .hookEvent(let event):
            delegate?.eventStream(self, didReceiveEvent: event)

        case .sessionList(let sessions):
            for session in sessions {
                delegate?.eventStream(self, didUpdateSession: session)
            }

        case .sessionUpdate(let session):
            delegate?.eventStream(self, didUpdateSession: session)

        case .terminalContent(let update):
            delegate?.eventStream(self, didUpdateTerminal: update)

        case .teamInfo(let info):
            delegate?.eventStream(self, didReceiveTeamInfo: info)

        case .ping:
            send(message: .pong)

        case .pong:
            Self.logger.debug("Received pong")

        case .requestSessionList:
            // Server shouldn't send this to us, but handle gracefully
            break
        }
    }

    // MARK: - Ping / Keep-alive

    /// Sends periodic pings to keep the connection alive.
    private func startPingLoop() {
        pingTask?.cancel()
        pingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard let self, self.isConnected else { break }
                self.send(message: .ping)
            }
        }
    }

    // MARK: - Reconnection

    /// Handles an unexpected disconnection and attempts to reconnect.
    private func handleDisconnection() {
        let wasConnected = isConnected
        tearDown()

        if wasConnected {
            delegate?.eventStreamDidDisconnect(self)
        }

        if shouldReconnect {
            scheduleReconnect()
        }
    }

    /// Schedules a reconnection attempt with exponential backoff.
    private func scheduleReconnect() {
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            guard let self, self.shouldReconnect else { return }

            let delay = min(
                self.baseReconnectDelay * pow(2.0, Double(self.reconnectAttempt)),
                self.maxReconnectDelay
            )
            self.reconnectAttempt += 1

            Self.logger.info("Reconnecting in \(delay)s (attempt \(self.reconnectAttempt))")

            try? await Task.sleep(for: .seconds(delay))

            guard !Task.isCancelled, self.shouldReconnect else { return }

            do {
                try await self.connect()
            } catch {
                Self.logger.error("Reconnection failed: \(error.localizedDescription)")
                if self.shouldReconnect {
                    self.scheduleReconnect()
                }
            }
        }
    }

    // MARK: - Tear Down

    /// Cleans up connection resources without triggering reconnection.
    private func tearDown() {
        pingTask?.cancel()
        pingTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        reconnectTask?.cancel()
        reconnectTask = nil

        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil
        isConnected = false
    }

    deinit {
        shouldReconnect = false
        tearDown()
    }
}
