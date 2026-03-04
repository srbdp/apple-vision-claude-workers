import RealityKit
import UIKit
import Foundation
import os
import ClaudeWorkersShared

/// Entity subclass representing a full worker station in the scene.
///
/// Hierarchy:
/// ```
/// WorkerStation (Entity)
///   +-- desk (ModelEntity -- procedural box)
///   +-- monitor (MonitorEntity -- procedural box with emissive screen)
///   +-- character (CharacterEntity -- procedural placeholder)
/// ```
///
/// RealityView attachments (SwiftUI terminal content and status badge) are
/// added externally by `ImmersiveView` using the worker's UUID as the
/// attachment tag.
/// Utility extension for walking the entity hierarchy.
extension Entity {
    /// Walks up the parent chain looking for an entity of the given type.
    func findParentOfType<T: Entity>(_ type: T.Type) -> T? {
        var current = self.parent
        while let entity = current {
            if let match = entity as? T { return match }
            current = entity.parent
        }
        return nil
    }
}

class WorkerStation: Entity {

    // MARK: - Properties

    /// The desk entity (dark gray box).
    private(set) var desk: ModelEntity!

    /// The monitor entity sitting on the desk.
    private(set) var monitor: MonitorEntity!

    /// The placeholder character entity seated behind the desk.
    private(set) var character: CharacterEntity!

    /// Unique identifier for this worker station.
    let workerId: UUID

    /// Tag for the terminal screen RealityView attachment.
    var terminalAttachmentTag: ObjectIdentifier {
        ObjectIdentifier(self)
    }

    private static let logger = Logger(
        subsystem: "com.claudeworkers.vision",
        category: "WorkerStation"
    )

    // MARK: - Initialization

    /// Creates a new WorkerStation with its full entity hierarchy.
    /// - Parameter workerId: The unique identifier for this worker.
    required init() {
        self.workerId = UUID()
        super.init()
    }

    /// Private init with a specific worker ID.
    private init(workerId: UUID) {
        self.workerId = workerId
        super.init()
    }

    // MARK: - Factory

    /// Creates a fully assembled WorkerStation entity hierarchy.
    /// - Parameter workerId: Optional custom UUID; generates one if nil.
    /// - Returns: A configured `WorkerStation` ready to be added to the scene.
    static func create(workerId: UUID = UUID()) -> WorkerStation {
        let station = WorkerStation(workerId: workerId)
        station.name = "WorkerStation-\(workerId.uuidString.prefix(8))"

        station.buildDesk()
        station.buildMonitor()
        station.buildCharacter()

        // Enable input targeting on the station for tap gestures
        station.components.set(InputTargetComponent())
        station.generateCollisionShapes(recursive: true)

        logger.info("Created WorkerStation \(workerId.uuidString.prefix(8))")
        return station
    }

    // MARK: - Build Hierarchy

    private func buildDesk() {
        let dims = WorkerStationDimensions.self
        let deskMesh = MeshResource.generateBox(
            width: dims.deskWidth,
            height: dims.deskHeight,
            depth: dims.deskDepth,
            cornerRadius: 0.02
        )

        var deskMaterial = SimpleMaterial()
        deskMaterial.color = .init(tint: .init(red: 0.20, green: 0.20, blue: 0.22, alpha: 1.0))
        deskMaterial.roughness = .float(0.8)
        deskMaterial.metallic = .float(0.1)

        desk = ModelEntity(mesh: deskMesh, materials: [deskMaterial])
        desk.name = "Desk"
        // Position so the top surface is at y = deskHeight
        desk.position = SIMD3<Float>(0, dims.deskHeight / 2.0, 0)

        // Collision for the desk
        desk.components.set(CollisionComponent(
            shapes: [.generateBox(width: dims.deskWidth, height: dims.deskHeight, depth: dims.deskDepth)]
        ))

        addChild(desk)
    }

    private func buildMonitor() {
        let dims = WorkerStationDimensions.self
        monitor = MonitorEntity.create()
        // Sit on top of the desk, slightly toward the back
        monitor.position = SIMD3<Float>(
            0,
            dims.deskHeight + dims.monitorHeight / 2.0 + dims.monitorElevation,
            -dims.deskDepth / 4.0
        )
        addChild(monitor)
    }

    private func buildCharacter() {
        let dims = WorkerStationDimensions.self
        character = CharacterEntity.create()
        // Seated behind the desk
        character.position = SIMD3<Float>(
            0,
            dims.deskHeight,
            dims.deskDepth / 2.0 + 0.15
        )
        addChild(character)
    }

    // MARK: - State Updates

    /// Updates the character animation state.
    /// - Parameter state: The new `AgentState` to animate to.
    func updateAgentState(_ state: AgentState) {
        character.transitionTo(state: state)
    }

    /// Updates the monitor screen color based on agent state.
    /// - Parameter state: The current agent state.
    func updateMonitorState(_ state: AgentState) {
        monitor.updateScreenColor(for: state)
    }
}
