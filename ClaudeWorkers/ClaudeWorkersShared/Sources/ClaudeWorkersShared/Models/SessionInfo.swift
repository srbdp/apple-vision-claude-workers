import Foundation

/// Information about an active Claude Code session
public struct SessionInfo: Codable, Sendable, Identifiable, Hashable {
    public let id: String  // session_id from Claude Code
    public var agentName: String?
    public var teamName: String?
    public var parentSessionId: String?
    public var projectPath: String?
    public var startedAt: Date
    public var lastEventAt: Date
    public var state: AgentState
    public var currentTool: String?
    public var currentTaskDescription: String?
    public var isSubagent: Bool
    public var terminalLines: [String]

    public init(
        id: String,
        agentName: String? = nil,
        teamName: String? = nil,
        parentSessionId: String? = nil,
        projectPath: String? = nil,
        startedAt: Date = Date(),
        lastEventAt: Date = Date(),
        state: AgentState = .starting,
        currentTool: String? = nil,
        currentTaskDescription: String? = nil,
        isSubagent: Bool = false,
        terminalLines: [String] = []
    ) {
        self.id = id
        self.agentName = agentName
        self.teamName = teamName
        self.parentSessionId = parentSessionId
        self.projectPath = projectPath
        self.startedAt = startedAt
        self.lastEventAt = lastEventAt
        self.state = state
        self.currentTool = currentTool
        self.currentTaskDescription = currentTaskDescription
        self.isSubagent = isSubagent
        self.terminalLines = terminalLines
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    public static func == (lhs: SessionInfo, rhs: SessionInfo) -> Bool {
        lhs.id == rhs.id
    }
}
