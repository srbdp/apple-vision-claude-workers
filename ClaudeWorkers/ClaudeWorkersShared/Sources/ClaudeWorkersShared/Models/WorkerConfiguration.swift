import Foundation

/// Configuration for a placed worker in the Vision Pro scene
public struct WorkerConfiguration: Codable, Sendable, Identifiable {
    public let id: UUID
    public var assignedSessionId: String?
    public var characterModel: CharacterModel
    public var worldAnchorId: UUID?
    public var position: SIMD3<Float>
    public var rotation: Float // Y-axis rotation in radians
    public var scale: Float // Uniform scale factor (1.0 = normal)

    public init(
        id: UUID = UUID(),
        assignedSessionId: String? = nil,
        characterModel: CharacterModel = .default,
        worldAnchorId: UUID? = nil,
        position: SIMD3<Float> = .zero,
        rotation: Float = 0,
        scale: Float = 1.0
    ) {
        self.id = id
        self.assignedSessionId = assignedSessionId
        self.characterModel = characterModel
        self.worldAnchorId = worldAnchorId
        self.position = position
        self.rotation = rotation
        self.scale = scale
    }
}

/// Available 3D character model variants
public enum CharacterModel: String, Codable, Sendable, CaseIterable {
    case `default` = "character_default"
    case engineer = "character_engineer"
    case designer = "character_designer"
    case researcher = "character_researcher"
    case manager = "character_manager"

    public var displayName: String {
        switch self {
        case .default: return "Default"
        case .engineer: return "Engineer"
        case .designer: return "Designer"
        case .researcher: return "Researcher"
        case .manager: return "Manager"
        }
    }

    /// The USDZ file name in the app bundle
    public var modelFileName: String {
        "\(rawValue).usdz"
    }
}

/// Constants for worker station dimensions
public enum WorkerStationDimensions {
    /// Desk dimensions in meters
    public static let deskWidth: Float = 1.2
    public static let deskDepth: Float = 0.6
    public static let deskHeight: Float = 0.75

    /// Monitor dimensions in meters
    public static let monitorWidth: Float = 0.55
    public static let monitorHeight: Float = 0.35
    public static let monitorDepth: Float = 0.03
    public static let monitorElevation: Float = 0.15 // Above desk surface

    /// Character seated height
    public static let characterScale: Float = 0.9

    /// Status badge offset above character head
    public static let badgeElevation: Float = 0.3

    /// Spacing between workers in auto-layout
    public static let workerSpacing: Float = 2.0
}
