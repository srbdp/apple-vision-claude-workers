import Foundation
import SQLite3
import os

/// Persistent storage for hook events and sessions using SQLite with WAL mode.
/// All database operations are serialized through an internal dispatch queue.
final class SQLiteStore: Sendable {

    // MARK: - Properties

    private let logger = Logger(subsystem: "com.claudeworkers.companion", category: "SQLiteStore")

    /// The database handle, accessed only on `queue`.
    private nonisolated(unsafe) var db: OpaquePointer?

    /// Serial queue for all database access.
    private let queue = DispatchQueue(label: "com.claudeworkers.companion.sqlite", qos: .utility)

    /// Path to the database file.
    let databasePath: String

    // MARK: - Lifecycle

    init() throws {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first!.appendingPathComponent("ClaudeWorkers", isDirectory: true)

        try FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        self.databasePath = appSupport.appendingPathComponent("events.db").path

        try queue.sync {
            guard sqlite3_open(databasePath, &db) == SQLITE_OK else {
                let message = String(cString: sqlite3_errmsg(db))
                throw SQLiteError.openFailed(message)
            }

            // Enable WAL mode for concurrent read/write performance.
            try execute("PRAGMA journal_mode = WAL")
            try execute("PRAGMA foreign_keys = ON")
            try execute("PRAGMA busy_timeout = 3000")

            try createTables()
        }

        logger.info("SQLite database opened at \(self.databasePath)")
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
    }

    // MARK: - Table Creation

    private func createTables() throws {
        let eventsSQL = """
            CREATE TABLE IF NOT EXISTS events (
                id TEXT PRIMARY KEY,
                session_id TEXT NOT NULL,
                event_type TEXT NOT NULL,
                tool_name TEXT,
                tool_input_json TEXT,
                tool_output TEXT,
                success INTEGER,
                agent_id TEXT,
                parent_agent_id TEXT,
                timestamp REAL NOT NULL
            )
            """

        let sessionsSQL = """
            CREATE TABLE IF NOT EXISTS sessions (
                session_id TEXT PRIMARY KEY,
                agent_name TEXT,
                team_name TEXT,
                project_path TEXT,
                started_at REAL NOT NULL,
                last_event_at REAL NOT NULL,
                state TEXT NOT NULL,
                current_tool TEXT,
                is_subagent INTEGER NOT NULL DEFAULT 0
            )
            """

        let eventsIndexSQL = """
            CREATE INDEX IF NOT EXISTS idx_events_session ON events(session_id)
            """

        try execute(eventsSQL)
        try execute(sessionsSQL)
        try execute(eventsIndexSQL)
    }

    /// Maximum number of retries for transient SQLite errors (SQLITE_BUSY).
    private let maxRetries = 3

    /// Delay between retries in microseconds (50ms).
    private let retryDelayMicroseconds: useconds_t = 50_000

    // MARK: - Public API

    /// Insert a hook event into the events table.
    /// Retries on transient SQLITE_BUSY errors.
    func insertEvent(_ event: HookEventRecord) throws {
        try queue.sync {
            let sql = """
                INSERT OR REPLACE INTO events
                (id, session_id, event_type, tool_name, tool_input_json, tool_output, success, agent_id, parent_agent_id, timestamp)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw sqliteError("prepare insertEvent")
            }
            defer { sqlite3_finalize(stmt) }

            sqlite3_bind_text(stmt, 1, event.id, -1, Self.SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 2, event.sessionId, -1, Self.SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 3, event.eventType, -1, Self.SQLITE_TRANSIENT)
            Self.bindOptionalText(stmt, 4, event.toolName)
            Self.bindOptionalText(stmt, 5, event.toolInputJSON)
            Self.bindOptionalText(stmt, 6, event.toolOutput)
            if let success = event.success {
                sqlite3_bind_int(stmt, 7, success ? 1 : 0)
            } else {
                sqlite3_bind_null(stmt, 7)
            }
            Self.bindOptionalText(stmt, 8, event.agentId)
            Self.bindOptionalText(stmt, 9, event.parentAgentId)
            sqlite3_bind_double(stmt, 10, event.timestamp)

            try stepWithRetry(stmt, context: "insertEvent")
        }
    }

    /// Insert or update a session record.
    /// Retries on transient SQLITE_BUSY errors.
    func updateSession(_ session: SessionRecord) throws {
        try queue.sync {
            let sql = """
                INSERT OR REPLACE INTO sessions
                (session_id, agent_name, team_name, project_path, started_at, last_event_at, state, current_tool, is_subagent)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw sqliteError("prepare updateSession")
            }
            defer { sqlite3_finalize(stmt) }

            sqlite3_bind_text(stmt, 1, session.sessionId, -1, Self.SQLITE_TRANSIENT)
            Self.bindOptionalText(stmt, 2, session.agentName)
            Self.bindOptionalText(stmt, 3, session.teamName)
            Self.bindOptionalText(stmt, 4, session.projectPath)
            sqlite3_bind_double(stmt, 5, session.startedAt)
            sqlite3_bind_double(stmt, 6, session.lastEventAt)
            sqlite3_bind_text(stmt, 7, session.state, -1, Self.SQLITE_TRANSIENT)
            Self.bindOptionalText(stmt, 8, session.currentTool)
            sqlite3_bind_int(stmt, 9, session.isSubagent ? 1 : 0)

            try stepWithRetry(stmt, context: "updateSession")
        }
    }

    /// Retrieve all sessions that are not in "done" state.
    func getActiveSessions() throws -> [SessionRecord] {
        try queue.sync {
            let sql = "SELECT * FROM sessions WHERE state != 'done' ORDER BY last_event_at DESC"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw sqliteError("prepare getActiveSessions")
            }
            defer { sqlite3_finalize(stmt) }

            var sessions: [SessionRecord] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                sessions.append(sessionFromRow(stmt!))
            }
            return sessions
        }
    }

    /// Retrieve all events for a given session, ordered by timestamp.
    func getEventsForSession(_ sessionId: String) throws -> [HookEventRecord] {
        try queue.sync {
            let sql = "SELECT * FROM events WHERE session_id = ? ORDER BY timestamp ASC"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw sqliteError("prepare getEventsForSession")
            }
            defer { sqlite3_finalize(stmt) }

            sqlite3_bind_text(stmt, 1, sessionId, -1, Self.SQLITE_TRANSIENT)

            var events: [HookEventRecord] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                events.append(eventFromRow(stmt!))
            }
            return events
        }
    }

    // MARK: - Private Helpers

    /// Executes sqlite3_step with retry logic for transient SQLITE_BUSY errors.
    /// - Parameters:
    ///   - stmt: The prepared statement to step.
    ///   - context: A label for logging which operation is being retried.
    private func stepWithRetry(_ stmt: OpaquePointer?, context: String) throws {
        for attempt in 0...maxRetries {
            let result = sqlite3_step(stmt)
            if result == SQLITE_DONE {
                return
            } else if result == SQLITE_BUSY && attempt < maxRetries {
                logger.info("SQLite busy during \(context), retrying (attempt \(attempt + 1)/\(self.maxRetries))")
                sqlite3_reset(stmt)
                usleep(retryDelayMicroseconds)
            } else {
                throw sqliteError("step \(context)")
            }
        }
    }

    /// The SQLITE_TRANSIENT destructor constant, telling SQLite to copy bound values.
    private static let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private static func bindOptionalText(_ stmt: OpaquePointer?, _ index: Int32, _ value: String?) {
        if let value {
            sqlite3_bind_text(stmt, index, value, -1, SQLITE_TRANSIENT)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func execute(_ sql: String) throws {
        var errorMessage: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(db, sql, nil, nil, &errorMessage) == SQLITE_OK else {
            let msg = errorMessage.map { String(cString: $0) } ?? "unknown"
            sqlite3_free(errorMessage)
            throw SQLiteError.executionFailed(msg)
        }
    }

    private func sqliteError(_ context: String) -> SQLiteError {
        let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "no db handle"
        return SQLiteError.executionFailed("\(context): \(msg)")
    }

    private func optionalString(_ stmt: OpaquePointer, column: Int32) -> String? {
        guard sqlite3_column_type(stmt, column) != SQLITE_NULL else { return nil }
        return String(cString: sqlite3_column_text(stmt, column))
    }

    private func sessionFromRow(_ stmt: OpaquePointer) -> SessionRecord {
        SessionRecord(
            sessionId: String(cString: sqlite3_column_text(stmt, 0)),
            agentName: optionalString(stmt, column: 1),
            teamName: optionalString(stmt, column: 2),
            projectPath: optionalString(stmt, column: 3),
            startedAt: sqlite3_column_double(stmt, 4),
            lastEventAt: sqlite3_column_double(stmt, 5),
            state: String(cString: sqlite3_column_text(stmt, 6)),
            currentTool: optionalString(stmt, column: 7),
            isSubagent: sqlite3_column_int(stmt, 8) != 0
        )
    }

    private func eventFromRow(_ stmt: OpaquePointer) -> HookEventRecord {
        let successCol = sqlite3_column_type(stmt, 6)
        let success: Bool? = successCol == SQLITE_NULL ? nil : (sqlite3_column_int(stmt, 6) != 0)

        return HookEventRecord(
            id: String(cString: sqlite3_column_text(stmt, 0)),
            sessionId: String(cString: sqlite3_column_text(stmt, 1)),
            eventType: String(cString: sqlite3_column_text(stmt, 2)),
            toolName: optionalString(stmt, column: 3),
            toolInputJSON: optionalString(stmt, column: 4),
            toolOutput: optionalString(stmt, column: 5),
            success: success,
            agentId: optionalString(stmt, column: 7),
            parentAgentId: optionalString(stmt, column: 8),
            timestamp: sqlite3_column_double(stmt, 9)
        )
    }
}

// MARK: - Record Types

/// Flat record for the events table.
struct HookEventRecord: Sendable {
    let id: String
    let sessionId: String
    let eventType: String
    let toolName: String?
    let toolInputJSON: String?
    let toolOutput: String?
    let success: Bool?
    let agentId: String?
    let parentAgentId: String?
    let timestamp: Double // timeIntervalSince1970
}

/// Flat record for the sessions table.
struct SessionRecord: Sendable {
    let sessionId: String
    let agentName: String?
    let teamName: String?
    let projectPath: String?
    let startedAt: Double
    let lastEventAt: Double
    let state: String
    let currentTool: String?
    let isSubagent: Bool
}

// MARK: - Errors

enum SQLiteError: LocalizedError {
    case openFailed(String)
    case executionFailed(String)

    var errorDescription: String? {
        switch self {
        case .openFailed(let msg): return "SQLite open failed: \(msg)"
        case .executionFailed(let msg): return "SQLite execution failed: \(msg)"
        }
    }
}
