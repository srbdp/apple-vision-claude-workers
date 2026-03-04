import Foundation
import Observation
import os
import ClaudeWorkersShared

/// Central manager that tracks all active Claude Code sessions, processes incoming
/// hook events, persists data to SQLite, and coordinates with the file watcher
/// for team information.
///
/// This is the single source of truth for session state in the companion app.
/// The menu bar view observes it, and the HTTP server feeds events into it.
@Observable
final class SessionManager: @unchecked Sendable {

    // MARK: - Observable Properties

    /// All sessions indexed by session ID.
    private(set) var sessions: [String: SessionInfo] = [:]

    /// Number of connected Vision Pro clients.
    var connectedClientCount: Int = 0

    /// Whether the server is running.
    var isServerRunning: Bool = false

    /// Whether hooks are configured in Claude Code.
    var areHooksConfigured: Bool = false

    /// Team info received from file watcher, keyed by team name.
    private(set) var teams: [String: TeamInfo] = [:]

    /// Terminal output lines per session (most recent N lines).
    private(set) var terminalLines: [String: [String]] = [:]

    // MARK: - Dependencies

    private let store: SQLiteStore?
    private let server: HTTPHookServer
    private let fileWatcher: ClaudeFileWatcher
    private let hooksConfigurator: HooksConfigurator

    private let logger = Logger(subsystem: "com.claudeworkers.companion", category: "SessionManager")

    /// Maximum terminal lines to keep per session.
    private let maxTerminalLines = 200

    /// Delay in seconds before removing a "done" session from the active list.
    private let doneRemovalDelay: TimeInterval = 30

    // MARK: - Lifecycle

    init() {
        // Initialize SQLite store.
        var sqliteStore: SQLiteStore?
        do {
            sqliteStore = try SQLiteStore()
        } catch {
            Logger(subsystem: "com.claudeworkers.companion", category: "SessionManager")
                .error("Failed to open SQLite store: \(error.localizedDescription)")
        }
        self.store = sqliteStore

        self.server = HTTPHookServer()
        self.fileWatcher = ClaudeFileWatcher()
        self.hooksConfigurator = HooksConfigurator()

        setupHandlers()
        loadPersistedSessions()
    }

    // MARK: - Setup

    private func setupHandlers() {
        // HTTP hook event handler.
        server.onEvent = { [weak self] event in
            Task { @MainActor in
                self?.processEvent(event)
            }
        }

        // WebSocket client count changes.
        server.onClientCountChanged = { [weak self] count in
            Task { @MainActor in
                self?.connectedClientCount = count
            }
        }

        // Session list provider for WebSocket requestSessionList.
        // NOTE: This closure may be called from Network.framework threads.
        // We capture a snapshot of sessions on the main actor to avoid data races.
        server.sessionListProvider = { [weak self] in
            guard let self else { return [] }
            // sessions is only safe to read from @MainActor; this is best-effort
            // for the non-actor-isolated callback. A proper fix would use an actor.
            return Array(self.sessions.values)
        }

        // File watcher handlers.
        fileWatcher.onTeamChanged = { [weak self] teamInfo in
            Task { @MainActor in
                self?.teams[teamInfo.teamName] = teamInfo
                self?.server.broadcast(.teamInfo(teamInfo))
            }
        }

        fileWatcher.onTasksChanged = { [weak self] teamName, tasks in
            Task { @MainActor in
                guard let team = self?.teams[teamName] else { return }
                // Rebuild the team info with updated tasks.
                let updatedTeam = TeamInfo(teamName: teamName, members: team.members, tasks: tasks)
                self?.teams[teamName] = updatedTeam
                self?.server.broadcast(.teamInfo(updatedTeam))
            }
        }
    }

    /// Load any persisted active sessions from SQLite on startup.
    private func loadPersistedSessions() {
        guard let store else { return }
        do {
            let records = try store.getActiveSessions()
            for record in records {
                let session = SessionInfo(
                    id: record.sessionId,
                    agentName: record.agentName,
                    teamName: record.teamName,
                    projectPath: record.projectPath,
                    startedAt: Date(timeIntervalSince1970: record.startedAt),
                    lastEventAt: Date(timeIntervalSince1970: record.lastEventAt),
                    state: AgentState(rawValue: record.state) ?? .idle,
                    currentTool: record.currentTool,
                    isSubagent: record.isSubagent
                )
                sessions[session.id] = session
            }
            logger.info("Loaded \(records.count) persisted sessions")
        } catch {
            logger.error("Failed to load persisted sessions: \(error.localizedDescription)")
        }
    }

    // MARK: - Server Control

    /// Start the HTTP/WebSocket server and begin file watching.
    func startServer() {
        do {
            try server.start()
            isServerRunning = true
            fileWatcher.startWatching()
            areHooksConfigured = hooksConfigurator.areHooksConfigured()
            logger.info("Server started successfully")
        } catch {
            logger.error("Failed to start server: \(error.localizedDescription)")
            isServerRunning = false
        }
    }

    /// Stop the server and file watcher.
    func stopServer() {
        server.stop()
        fileWatcher.stopWatching()
        isServerRunning = false
        logger.info("Server stopped")
    }

    // MARK: - Hooks Management

    /// Install Claude Workers hooks into Claude Code settings.
    func installHooks() {
        do {
            try hooksConfigurator.installHooks()
            areHooksConfigured = true
        } catch {
            logger.error("Failed to install hooks: \(error.localizedDescription)")
        }
    }

    /// Remove Claude Workers hooks from Claude Code settings.
    func removeHooks() {
        do {
            try hooksConfigurator.removeHooks()
            areHooksConfigured = false
        } catch {
            logger.error("Failed to remove hooks: \(error.localizedDescription)")
        }
    }

    // MARK: - Active Sessions

    /// Sorted list of active sessions (non-subagents first, then by start time).
    var activeSessions: [SessionInfo] {
        sessions.values
            .sorted { lhs, rhs in
                if lhs.isSubagent != rhs.isSubagent {
                    return !lhs.isSubagent
                }
                return lhs.startedAt > rhs.startedAt
            }
    }

    // MARK: - Event Processing

    /// Process an incoming hook event, updating session state and persisting.
    @MainActor
    func processEvent(_ event: HookEvent) {
        logger.info("Processing \(event.eventType.rawValue) for session \(event.sessionId)")

        // Persist the event.
        persistEvent(event)

        switch event.eventType {
        case .sessionStart:
            handleSessionStart(event)

        case .preToolUse:
            handlePreToolUse(event)

        case .postToolUse:
            handlePostToolUse(event)

        case .stop:
            handleStop(event)

        case .sessionEnd:
            handleSessionEnd(event)

        case .subagentStart:
            handleSubagentStart(event)

        case .subagentStop:
            handleSubagentStop(event)

        case .notification:
            handleNotification(event)
        }

        // Broadcast the session update to WebSocket clients.
        if let session = sessions[event.sessionId] {
            server.broadcast(.sessionUpdate(session))
        }
    }

    // MARK: - Event Handlers

    private func handleSessionStart(_ event: HookEvent) {
        let session = SessionInfo(
            id: event.sessionId,
            agentName: event.agentId,
            startedAt: event.timestamp,
            lastEventAt: event.timestamp,
            state: .starting,
            isSubagent: event.parentAgentId != nil
        )
        sessions[event.sessionId] = session
        persistSession(session)
    }

    private func handlePreToolUse(_ event: HookEvent) {
        var session: SessionInfo
        if let existing = sessions[event.sessionId] {
            session = existing
        } else {
            // Create a session on the fly if we missed the start event.
            session = SessionInfo(
                id: event.sessionId,
                agentName: event.agentId,
                startedAt: event.timestamp,
                lastEventAt: event.timestamp,
                state: .starting,
                isSubagent: event.parentAgentId != nil
            )
        }

        session.currentTool = event.toolName
        session.lastEventAt = event.timestamp
        session.state = event.toolCategory.agentState

        sessions[event.sessionId] = session
        persistSession(session)

        // Build a terminal line from the tool invocation and broadcast it.
        if let tool = event.toolName {
            let input = event.toolInput?["command"]?.stringValue
                ?? event.toolInput?["file_path"]?.stringValue
                ?? event.toolInput?["pattern"]?.stringValue
                ?? event.toolInput?["query"]?.stringValue
                ?? ""
            let line = "> \(tool): \(input)"
            appendTerminalLines(sessionId: event.sessionId, text: line)

            if let lines = terminalLines[event.sessionId] {
                let update = TerminalUpdate(sessionId: event.sessionId, lines: lines)
                server.broadcast(.terminalContent(update))
            }
        }
    }

    private func handlePostToolUse(_ event: HookEvent) {
        guard var session = sessions[event.sessionId] else { return }

        session.lastEventAt = event.timestamp

        if event.success == false {
            session.state = .error
        }
        // If success == true, keep the current tool-based state; it will
        // transition when the next PreToolUse arrives or when Stop fires.

        // Capture terminal output from tool results.
        if let output = event.toolOutput, !output.isEmpty {
            appendTerminalLines(sessionId: event.sessionId, text: output)
        }

        sessions[event.sessionId] = session
        persistSession(session)

        // Also broadcast terminal content if updated.
        if let lines = terminalLines[event.sessionId] {
            let update = TerminalUpdate(sessionId: event.sessionId, lines: lines)
            server.broadcast(.terminalContent(update))
        }
    }

    private func handleStop(_ event: HookEvent) {
        guard var session = sessions[event.sessionId] else { return }

        session.state = .idle
        session.currentTool = nil
        session.lastEventAt = event.timestamp

        sessions[event.sessionId] = session
        persistSession(session)
    }

    private func handleSessionEnd(_ event: HookEvent) {
        guard var session = sessions[event.sessionId] else { return }

        session.state = .done
        session.currentTool = nil
        session.lastEventAt = event.timestamp

        sessions[event.sessionId] = session
        persistSession(session)
        scheduleSessionRemoval(sessionId: event.sessionId)
    }

    private func handleSubagentStart(_ event: HookEvent) {
        let session = SessionInfo(
            id: event.sessionId,
            agentName: event.agentId,
            parentSessionId: event.parentAgentId,
            startedAt: event.timestamp,
            lastEventAt: event.timestamp,
            state: .starting,
            isSubagent: true
        )
        sessions[event.sessionId] = session
        persistSession(session)

        // Update parent session to delegating state.
        if let parentId = event.parentAgentId, var parent = sessions[parentId] {
            parent.state = .delegating
            parent.lastEventAt = event.timestamp
            sessions[parentId] = parent
            persistSession(parent)
            server.broadcast(.sessionUpdate(parent))
        }
    }

    private func handleSubagentStop(_ event: HookEvent) {
        guard var session = sessions[event.sessionId] else { return }

        session.state = .done
        session.currentTool = nil
        session.lastEventAt = event.timestamp

        sessions[event.sessionId] = session
        persistSession(session)
        scheduleSessionRemoval(sessionId: event.sessionId)
    }

    /// Schedules removal of a "done" session after a delay so the UI can show the done animation.
    private func scheduleSessionRemoval(sessionId: String) {
        Task {
            try? await Task.sleep(for: .seconds(doneRemovalDelay))
            await MainActor.run {
                if self.sessions[sessionId]?.state == .done {
                    self.sessions.removeValue(forKey: sessionId)
                    self.terminalLines.removeValue(forKey: sessionId)
                }
            }
        }
    }

    private func handleNotification(_ event: HookEvent) {
        // Notifications don't change state, but we log them and track the session.
        if var session = sessions[event.sessionId] {
            session.lastEventAt = event.timestamp
            sessions[event.sessionId] = session
        }

        // If there's content in the tool output, add it to terminal.
        if let output = event.toolOutput, !output.isEmpty {
            appendTerminalLines(sessionId: event.sessionId, text: output)
        }
    }

    // MARK: - Terminal Output

    private func appendTerminalLines(sessionId: String, text: String) {
        var lines = terminalLines[sessionId] ?? []
        let newLines = text.components(separatedBy: .newlines)
        lines.append(contentsOf: newLines)

        // Trim to maximum.
        if lines.count > maxTerminalLines {
            lines = Array(lines.suffix(maxTerminalLines))
        }

        terminalLines[sessionId] = lines
    }

    // MARK: - Persistence

    private let persistEncoder = JSONEncoder()

    private func persistEvent(_ event: HookEvent) {
        guard let store else { return }

        let toolInputJSON: String?
        if let input = event.toolInput {
            toolInputJSON = (try? persistEncoder.encode(input)).flatMap { String(data: $0, encoding: .utf8) }
        } else {
            toolInputJSON = nil
        }

        let record = HookEventRecord(
            id: event.id.uuidString,
            sessionId: event.sessionId,
            eventType: event.eventType.rawValue,
            toolName: event.toolName,
            toolInputJSON: toolInputJSON,
            toolOutput: event.toolOutput,
            success: event.success,
            agentId: event.agentId,
            parentAgentId: event.parentAgentId,
            timestamp: event.timestamp.timeIntervalSince1970
        )

        do {
            try store.insertEvent(record)
        } catch {
            logger.error("Failed to persist event: \(error.localizedDescription)")
        }
    }

    private func persistSession(_ session: SessionInfo) {
        guard let store else { return }

        let record = SessionRecord(
            sessionId: session.id,
            agentName: session.agentName,
            teamName: session.teamName,
            projectPath: session.projectPath,
            startedAt: session.startedAt.timeIntervalSince1970,
            lastEventAt: session.lastEventAt.timeIntervalSince1970,
            state: session.state.rawValue,
            currentTool: session.currentTool,
            isSubagent: session.isSubagent
        )

        do {
            try store.updateSession(record)
        } catch {
            logger.error("Failed to persist session: \(error.localizedDescription)")
        }
    }
}
