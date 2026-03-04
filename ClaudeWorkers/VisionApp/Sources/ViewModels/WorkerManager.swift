import Foundation
import os
import ClaudeWorkersShared

/// Central coordinator that connects networking events to the immersive scene.
///
/// Receives events from `WebSocketClient`, maintains the list of known sessions,
/// and maps session events to placed workers in the `ImmersiveViewModel`.
@Observable
@MainActor
final class WorkerManager: EventStreamDelegate {

    // MARK: - Properties

    /// All known sessions from the Mac companion.
    var allSessions: [String: SessionInfo] = [:]

    /// Whether connected to the Mac companion.
    var isConnected: Bool = false

    /// Whether currently trying to connect.
    var isConnecting: Bool = false

    /// Whether the client is attempting to reconnect after a disconnect.
    var isReconnecting: Bool = false

    /// The hostname of the connected Mac companion.
    var companionHostName: String = ""

    /// Last error message for display.
    var lastError: String?

    /// The immersive view model to drive with events (set externally).
    var immersiveViewModel: ImmersiveViewModel?

    /// The spatial audio manager for reactive audio control (set externally).
    var audioManager: SpatialAudioManager?

    /// Sessions not yet assigned to any worker.
    var availableSessions: [SessionInfo] {
        let assignedSessionIds = Set(
            immersiveViewModel?.workers.values
                .compactMap { $0.configuration.assignedSessionId } ?? []
        )
        return allSessions.values
            .filter { !assignedSessionIds.contains($0.id) }
            .sorted { $0.startedAt < $1.startedAt }
    }

    /// The Bonjour discovery service.
    private var bonjourDiscovery = BonjourDiscovery()

    /// The active WebSocket client.
    private var webSocketClient: WebSocketClient?

    /// Discovery task.
    private var discoveryTask: Task<Void, Never>?

    /// Discovery timeout in seconds.
    private let discoveryTimeout: TimeInterval = 10

    private static let logger = Logger(
        subsystem: "com.claudeworkers.vision",
        category: "WorkerManager"
    )

    // MARK: - Connection

    /// Discovers a Mac companion via Bonjour and connects to it.
    func discoverAndConnect() async {
        guard !isConnecting else { return }
        isConnecting = true
        isReconnecting = false
        lastError = nil

        Self.logger.info("Starting companion discovery")

        let stream = bonjourDiscovery.startDiscovery()

        // Take the first discovered service and connect, with a timeout
        discoveryTask?.cancel()
        discoveryTask = Task {
            // Race discovery against a timeout
            let timeoutTask = Task {
                try await Task.sleep(for: .seconds(discoveryTimeout))
            }

            var didConnect = false
            for await service in stream {
                Self.logger.info("Found companion: \(service.name) at \(service.host):\(service.port)")

                guard let wsURL = service.webSocketURL else {
                    Self.logger.error("Invalid WebSocket URL for service \(service.name)")
                    continue
                }

                do {
                    try await connect(to: wsURL, hostName: service.name)
                    bonjourDiscovery.stopDiscovery()
                    didConnect = true
                    break
                } catch {
                    Self.logger.error("Failed to connect to \(service.name): \(error.localizedDescription)")
                    lastError = "Connection failed: \(error.localizedDescription)"
                }
            }

            timeoutTask.cancel()

            await MainActor.run {
                if !didConnect && !self.isConnected {
                    self.lastError = "No companion found on the network. Make sure the Companion app is running on your Mac."
                    Self.logger.warning("Discovery timed out after \(self.discoveryTimeout)s")
                }
                self.isConnecting = false
            }
        }

        // Start a parallel timeout that cancels discovery if nothing is found
        Task {
            try? await Task.sleep(for: .seconds(discoveryTimeout))
            guard !isConnected, isConnecting else { return }
            bonjourDiscovery.stopDiscovery()
            Self.logger.warning("Discovery timeout — stopping Bonjour search")
        }
    }

    /// Connects to a specific WebSocket URL.
    /// - Parameters:
    ///   - url: The WebSocket endpoint.
    ///   - hostName: Display name of the companion.
    func connect(to url: URL, hostName: String) async throws {
        // Disconnect existing client
        webSocketClient?.disconnect()

        let client = WebSocketClient(url: url)
        client.delegate = self
        self.webSocketClient = client

        try await client.connect()

        companionHostName = hostName
        isConnected = true
        isConnecting = false
        lastError = nil

        Self.logger.info("Connected to companion at \(url.absoluteString)")
    }

    /// Disconnects from the companion.
    func disconnect() {
        webSocketClient?.disconnect()
        webSocketClient = nil
        isConnected = false
        companionHostName = ""
        allSessions.removeAll()

        Self.logger.info("Disconnected from companion")
    }

    /// Requests a fresh session list from the companion.
    func refreshSessions() {
        webSocketClient?.requestSessionList()
    }

    // MARK: - Event Handling

    /// Processes a hook event and updates the appropriate worker.
    /// - Parameter event: The incoming `HookEvent`.
    func handleEvent(_ event: HookEvent) {
        let sessionId = event.sessionId

        // Create session on-the-fly if we haven't seen it yet (may have missed SessionStart)
        if allSessions[sessionId] == nil {
            allSessions[sessionId] = SessionInfo(
                id: sessionId,
                agentName: event.agentId,
                startedAt: event.timestamp,
                lastEventAt: event.timestamp,
                state: .starting,
                isSubagent: event.parentAgentId != nil
            )
        }

        // Update the session info in our registry
        if var session = allSessions[sessionId] {
            session.lastEventAt = event.timestamp
            session.currentTool = event.toolName

            // Map event type to agent state
            let newState = mapEventToState(event)
            session.state = newState

            allSessions[sessionId] = session

            // Update the assigned worker if any, and drive audio reactively
            if let workerId = immersiveViewModel?.workerForSession(sessionId) {
                let previousState = immersiveViewModel?.workers[workerId]?.agentState
                immersiveViewModel?.updateWorkerState(workerId, state: newState, tool: event.toolName)

                // Build terminal line from the event
                var terminalLine: String?
                switch event.eventType {
                case .sessionStart:
                    terminalLine = "$ claude session started"
                case .preToolUse:
                    if let tool = event.toolName {
                        let input = event.toolInput?["command"]?.stringValue
                            ?? event.toolInput?["file_path"]?.stringValue
                            ?? event.toolInput?["pattern"]?.stringValue
                            ?? ""
                        terminalLine = "> \(tool): \(input)"
                    }
                case .postToolUse:
                    if let output = event.toolOutput {
                        let truncated = String(output.prefix(200))
                        terminalLine = truncated
                    }
                case .stop:
                    terminalLine = "--- idle ---"
                case .sessionEnd:
                    terminalLine = "$ session ended"
                default:
                    break
                }

                if let line = terminalLine {
                    var lines = immersiveViewModel?.workers[workerId]?.terminalLines ?? []
                    lines.append(line)
                    // Keep last 50 lines
                    if lines.count > 50 { lines = Array(lines.suffix(50)) }
                    immersiveViewModel?.updateTerminalLines(workerId, lines: lines)
                }

                // Drive spatial audio reactively instead of polling
                if let entity = immersiveViewModel?.workers[workerId]?.entity {
                    if newState == .typing && previousState != .typing {
                        audioManager?.startTypingSound(for: entity)
                    } else if newState != .typing && previousState == .typing {
                        audioManager?.stopTypingSound(for: entity)
                    }
                }
            }
        }
    }

    /// Processes a session update from the companion.
    /// - Parameter session: The updated `SessionInfo`.
    func handleSessionUpdate(_ session: SessionInfo) {
        allSessions[session.id] = session

        // Update the assigned worker if any
        if let workerId = immersiveViewModel?.workerForSession(session.id) {
            immersiveViewModel?.updateWorkerState(workerId, state: session.state, tool: session.currentTool)

            // Update worker metadata (direct mutation on reference type)
            if let worker = immersiveViewModel?.workers[workerId] {
                worker.agentName = session.agentName
                worker.currentTool = session.currentTool
            }
        }
    }

    // MARK: - State Mapping

    /// Maps a hook event to the appropriate `AgentState` for animation.
    /// Uses `ToolCategory.agentState` from shared models for tool→state mapping
    /// to stay consistent with the companion app.
    private func mapEventToState(_ event: HookEvent) -> AgentState {
        switch event.eventType {
        case .sessionStart:
            return .starting

        case .sessionEnd:
            return .done

        case .preToolUse:
            // Use the shared ToolCategory → AgentState mapping (single source of truth)
            return event.toolCategory.agentState

        case .postToolUse:
            if event.success == false {
                return .error
            }
            // Keep current state; next PreToolUse or Stop will transition
            return .idle

        case .stop:
            return .idle  // Consistent with companion app

        case .subagentStart:
            return .delegating

        case .subagentStop:
            return .done  // Consistent with companion app

        case .notification:
            // Check if it's a permission request
            if let toolName = event.toolName, toolName.lowercased().contains("approval") {
                return .waitingApproval
            }
            return .idle
        }
    }

    // MARK: - EventStreamDelegate

    nonisolated func eventStream(_ stream: any EventStreamProvider, didReceiveEvent event: HookEvent) {
        Task { @MainActor in
            self.handleEvent(event)
        }
    }

    nonisolated func eventStream(_ stream: any EventStreamProvider, didUpdateSession session: SessionInfo) {
        Task { @MainActor in
            self.handleSessionUpdate(session)
        }
    }

    nonisolated func eventStream(_ stream: any EventStreamProvider, didReceiveTeamInfo info: TeamInfo) {
        Task { @MainActor in
            Self.logger.info("Received team info: \(info.teamName) with \(info.members.count) member(s)")
            // Update session names from team member info
            for member in info.members {
                if let sessionId = member.sessionId,
                   var session = self.allSessions[sessionId] {
                    session.agentName = member.name
                    session.teamName = info.teamName
                    self.allSessions[sessionId] = session
                    self.handleSessionUpdate(session)
                }
            }
        }
    }

    nonisolated func eventStream(_ stream: any EventStreamProvider, didUpdateTerminal update: TerminalUpdate) {
        Task { @MainActor in
            // Update terminal lines for the assigned worker
            if let workerId = self.immersiveViewModel?.workerForSession(update.sessionId) {
                self.immersiveViewModel?.updateTerminalLines(workerId, lines: update.lines)
            }

            // Also update the session's terminal lines
            if var session = self.allSessions[update.sessionId] {
                session.terminalLines = update.lines
                self.allSessions[update.sessionId] = session
            }
        }
    }

    nonisolated func eventStreamDidConnect(_ stream: any EventStreamProvider) {
        Task { @MainActor in
            self.isConnected = true
            self.isReconnecting = false
            self.lastError = nil
            Self.logger.info("EventStream connected")
        }
    }

    nonisolated func eventStreamDidDisconnect(_ stream: any EventStreamProvider) {
        Task { @MainActor in
            self.isConnected = false
            self.isReconnecting = true
            self.lastError = "Disconnected from companion. Reconnecting..."
            Self.logger.warning("EventStream disconnected — will auto-reconnect")
        }
    }
}
