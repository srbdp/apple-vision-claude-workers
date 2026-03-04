import Foundation

/// Represents the type of Claude Code hook that fired
public enum HookEventType: String, Codable, Sendable {
    case sessionStart = "SessionStart"
    case sessionEnd = "SessionEnd"
    case preToolUse = "PreToolUse"
    case postToolUse = "PostToolUse"
    case stop = "Stop"
    case subagentStart = "SubagentStart"
    case subagentStop = "SubagentStop"
    case notification = "Notification"
}

/// The tool category for mapping to animations
public enum ToolCategory: String, Codable, Sendable {
    case coding      // Bash, Write, Edit, NotebookEdit
    case reading     // Read, Grep, Glob
    case searching   // WebSearch, WebFetch
    case delegating  // Agent, SendMessage
    case planning    // EnterPlanMode, ExitPlanMode, TaskCreate, TaskUpdate
    case unknown

    public init(toolName: String) {
        switch toolName {
        case "Bash", "Write", "Edit", "NotebookEdit":
            self = .coding
        case "Read", "Grep", "Glob":
            self = .reading
        case "WebSearch", "WebFetch":
            self = .searching
        case "Agent", "SendMessage", "TeamCreate":
            self = .delegating
        case "EnterPlanMode", "ExitPlanMode", "TaskCreate", "TaskUpdate", "TaskList":
            self = .planning
        default:
            self = .unknown
        }
    }

    /// The canonical AgentState for this tool category (single source of truth).
    public var agentState: AgentState {
        switch self {
        case .coding: return .typing
        case .reading: return .reading
        case .searching: return .searching
        case .delegating: return .delegating
        case .planning: return .planning
        case .unknown: return .typing
        }
    }
}

/// A hook event received from Claude Code via HTTP POST
public struct HookEvent: Codable, Sendable, Identifiable {
    public let id: UUID
    public let sessionId: String
    public let eventType: HookEventType
    public let toolName: String?
    public let toolInput: [String: AnyCodable]?
    public let toolOutput: String?
    public let success: Bool?
    public let agentId: String?
    public let parentAgentId: String?
    public let timestamp: Date

    /// Derived tool category for animation mapping
    public var toolCategory: ToolCategory {
        guard let name = toolName else { return .unknown }
        return ToolCategory(toolName: name)
    }

    public init(
        id: UUID = UUID(),
        sessionId: String,
        eventType: HookEventType,
        toolName: String? = nil,
        toolInput: [String: AnyCodable]? = nil,
        toolOutput: String? = nil,
        success: Bool? = nil,
        agentId: String? = nil,
        parentAgentId: String? = nil,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.sessionId = sessionId
        self.eventType = eventType
        self.toolName = toolName
        self.toolInput = toolInput
        self.toolOutput = toolOutput
        self.success = success
        self.agentId = agentId
        self.parentAgentId = parentAgentId
        self.timestamp = timestamp
    }
}

/// Type-erased Codable wrapper for arbitrary JSON values
public enum AnyCodable: Codable, Sendable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case array([AnyCodable])
    case dictionary([String: AnyCodable])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([AnyCodable].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: AnyCodable].self) {
            self = .dictionary(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported type")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .dictionary(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

    /// Extract as string value
    public var stringValue: String? {
        if case .string(let v) = self { return v }
        return nil
    }
}
