import Foundation

/// The visual state of a worker character, driving animations
public enum AgentState: String, Codable, Sendable, CaseIterable {
    case inactive       // No session assigned yet
    case starting       // Session just started, walking to desk
    case idle           // Sitting, relaxed, no active tool
    case typing         // Actively coding (Bash, Write, Edit)
    case reading        // Leaning forward reading (Read, Grep, Glob)
    case searching      // Looking up/around (WebSearch, WebFetch)
    case delegating     // Pointing gesture (Agent tool, delegating)
    case planning       // Thoughtful pose (plan mode)
    case waitingApproval // Hand raised, needs user permission
    case error          // Frustrated, head scratch
    case celebrating    // Fist pump, task complete
    case done           // Standing up, session ended

    /// Human-readable label for the status badge
    public var displayLabel: String {
        switch self {
        case .inactive: return "No Session"
        case .starting: return "Starting..."
        case .idle: return "Thinking..."
        case .typing: return "Writing Code"
        case .reading: return "Reading Files"
        case .searching: return "Searching"
        case .delegating: return "Delegating"
        case .planning: return "Planning"
        case .waitingApproval: return "Needs Approval!"
        case .error: return "Error"
        case .celebrating: return "Task Complete!"
        case .done: return "Done"
        }
    }

    /// Color hint for the status badge (as hex string)
    public var badgeColorHex: String {
        switch self {
        case .inactive: return "#888888"
        case .starting: return "#4A9EFF"
        case .idle: return "#FFB84D"
        case .typing: return "#4ADE80"
        case .reading: return "#60A5FA"
        case .searching: return "#A78BFA"
        case .delegating: return "#F472B6"
        case .planning: return "#FBBF24"
        case .waitingApproval: return "#F87171"
        case .error: return "#EF4444"
        case .celebrating: return "#34D399"
        case .done: return "#9CA3AF"
        }
    }

    /// SF Symbol name for representing this state in UI
    public var sfSymbolName: String {
        switch self {
        case .inactive: return "circle.dashed"
        case .starting: return "arrow.right.circle"
        case .idle: return "brain.head.profile"
        case .typing: return "keyboard"
        case .reading: return "magnifyingglass"
        case .searching: return "globe"
        case .delegating: return "person.2"
        case .planning: return "list.clipboard"
        case .waitingApproval: return "hand.raised.fill"
        case .error: return "exclamationmark.triangle"
        case .celebrating: return "checkmark.circle.fill"
        case .done: return "checkmark.seal"
        }
    }
}
