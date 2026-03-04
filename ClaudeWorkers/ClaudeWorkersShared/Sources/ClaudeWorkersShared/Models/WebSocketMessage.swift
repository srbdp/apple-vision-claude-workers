import Foundation

/// Messages exchanged over the WebSocket between Mac companion and Vision Pro
public enum WebSocketMessage: Codable, Sendable {
    case hookEvent(HookEvent)
    case sessionList([SessionInfo])
    case sessionUpdate(SessionInfo)
    case terminalContent(TerminalUpdate)
    case teamInfo(TeamInfo)
    case requestSessionList
    case ping
    case pong

    enum CodingKeys: String, CodingKey {
        case type
        case payload
    }

    private var typeName: String {
        switch self {
        case .hookEvent: return "hookEvent"
        case .sessionList: return "sessionList"
        case .sessionUpdate: return "sessionUpdate"
        case .terminalContent: return "terminalContent"
        case .teamInfo: return "teamInfo"
        case .requestSessionList: return "requestSessionList"
        case .ping: return "ping"
        case .pong: return "pong"
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)

        switch type {
        case "hookEvent":
            let payload = try container.decode(HookEvent.self, forKey: .payload)
            self = .hookEvent(payload)
        case "sessionList":
            let payload = try container.decode([SessionInfo].self, forKey: .payload)
            self = .sessionList(payload)
        case "sessionUpdate":
            let payload = try container.decode(SessionInfo.self, forKey: .payload)
            self = .sessionUpdate(payload)
        case "terminalContent":
            let payload = try container.decode(TerminalUpdate.self, forKey: .payload)
            self = .terminalContent(payload)
        case "teamInfo":
            let payload = try container.decode(TeamInfo.self, forKey: .payload)
            self = .teamInfo(payload)
        case "requestSessionList":
            self = .requestSessionList
        case "ping":
            self = .ping
        case "pong":
            self = .pong
        default:
            throw DecodingError.dataCorruptedError(forKey: .type, in: container, debugDescription: "Unknown message type: \(type)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(typeName, forKey: .type)

        switch self {
        case .hookEvent(let event):
            try container.encode(event, forKey: .payload)
        case .sessionList(let sessions):
            try container.encode(sessions, forKey: .payload)
        case .sessionUpdate(let session):
            try container.encode(session, forKey: .payload)
        case .terminalContent(let update):
            try container.encode(update, forKey: .payload)
        case .teamInfo(let info):
            try container.encode(info, forKey: .payload)
        case .requestSessionList, .ping, .pong:
            break
        }
    }
}

/// Terminal content update for a specific session
public struct TerminalUpdate: Codable, Sendable {
    public let sessionId: String
    public let lines: [String]
    public let scrollOffset: Int

    public init(sessionId: String, lines: [String], scrollOffset: Int = 0) {
        self.sessionId = sessionId
        self.lines = lines
        self.scrollOffset = scrollOffset
    }
}

/// Team configuration information
public struct TeamInfo: Codable, Sendable {
    public let teamName: String
    public let members: [TeamMember]
    public let tasks: [TeamTask]

    public init(teamName: String, members: [TeamMember], tasks: [TeamTask] = []) {
        self.teamName = teamName
        self.members = members
        self.tasks = tasks
    }
}

public struct TeamMember: Codable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let agentType: String
    public var sessionId: String?

    public init(id: String, name: String, agentType: String, sessionId: String? = nil) {
        self.id = id
        self.name = name
        self.agentType = agentType
        self.sessionId = sessionId
    }
}

public struct TeamTask: Codable, Sendable, Identifiable {
    public let id: String
    public let subject: String
    public let status: String
    public var owner: String?
    public var description: String?

    public init(id: String, subject: String, status: String, owner: String? = nil, description: String? = nil) {
        self.id = id
        self.subject = subject
        self.status = status
        self.owner = owner
        self.description = description
    }
}
