import RealityKit
import UIKit
import Foundation
import os
import ClaudeWorkersShared

/// The virtual monitor screen entity that sits on the worker's desk.
///
/// The monitor has two visual components:
/// 1. A housing (dark frame around the screen)
/// 2. An emissive screen face whose color/glow changes based on agent state
///
/// SwiftUI terminal content is overlaid via a RealityView attachment
/// associated with the parent `WorkerStation` UUID.
class MonitorEntity: Entity {

    // MARK: - Properties

    /// The screen face entity with emissive material.
    private var screenFace: ModelEntity!

    /// The monitor housing/frame entity.
    private var housing: ModelEntity!

    private static let logger = Logger(
        subsystem: "com.claudeworkers.vision",
        category: "MonitorEntity"
    )

    // MARK: - Factory

    required init() {
        super.init()
    }

    /// Creates a monitor entity with housing and emissive screen.
    static func create() -> MonitorEntity {
        let monitor = MonitorEntity()
        monitor.name = "Monitor"

        let dims = WorkerStationDimensions.self

        // Housing (the frame)
        var housingMaterial = SimpleMaterial()
        housingMaterial.color = .init(tint: .init(red: 0.12, green: 0.12, blue: 0.14, alpha: 1.0))
        housingMaterial.roughness = .float(0.4)
        housingMaterial.metallic = .float(0.3)

        let housingMesh = MeshResource.generateBox(
            width: dims.monitorWidth + 0.02,
            height: dims.monitorHeight + 0.02,
            depth: dims.monitorDepth,
            cornerRadius: 0.008
        )
        monitor.housing = ModelEntity(mesh: housingMesh, materials: [housingMaterial])
        monitor.housing.name = "MonitorHousing"
        monitor.housing.position = .zero
        monitor.addChild(monitor.housing)

        // Screen face (slightly in front of housing, semi-transparent so terminal attachment shows through)
        var screenMaterial = UnlitMaterial()
        screenMaterial.color = .init(tint: .init(red: 0.05, green: 0.12, blue: 0.08, alpha: 0.3))

        let screenMesh = MeshResource.generatePlane(
            width: dims.monitorWidth - 0.01,
            height: dims.monitorHeight - 0.01
        )
        monitor.screenFace = ModelEntity(mesh: screenMesh, materials: [screenMaterial])
        monitor.screenFace.name = "ScreenFace"
        // Position slightly in front of the housing
        monitor.screenFace.position = SIMD3<Float>(0, 0, dims.monitorDepth / 2.0 + 0.001)
        monitor.addChild(monitor.screenFace)

        // Collision for tap detection
        monitor.components.set(CollisionComponent(
            shapes: [.generateBox(
                width: dims.monitorWidth + 0.02,
                height: dims.monitorHeight + 0.02,
                depth: dims.monitorDepth
            )]
        ))

        return monitor
    }

    // MARK: - State Updates

    /// Tracks the last state to avoid redundant material updates.
    private var lastState: AgentState?

    /// Pre-computed screen colors per agent state (dimmed for monitor glow).
    private static let screenColors: [AgentState: UIColor] = [
        .inactive: UIColor(red: 0.05, green: 0.05, blue: 0.06, alpha: 0.3),
        .starting: UIColor(red: 0.05, green: 0.15, blue: 0.30, alpha: 0.3),
        .idle: UIColor(red: 0.05, green: 0.12, blue: 0.08, alpha: 0.3),
        .typing: UIColor(red: 0.05, green: 0.20, blue: 0.08, alpha: 0.3),
        .reading: UIColor(red: 0.08, green: 0.15, blue: 0.30, alpha: 0.3),
        .searching: UIColor(red: 0.15, green: 0.10, blue: 0.30, alpha: 0.3),
        .delegating: UIColor(red: 0.25, green: 0.08, blue: 0.20, alpha: 0.3),
        .planning: UIColor(red: 0.25, green: 0.20, blue: 0.05, alpha: 0.3),
        .waitingApproval: UIColor(red: 0.30, green: 0.10, blue: 0.10, alpha: 0.3),
        .error: UIColor(red: 0.35, green: 0.05, blue: 0.05, alpha: 0.3),
        .celebrating: UIColor(red: 0.05, green: 0.25, blue: 0.15, alpha: 0.3),
        .done: UIColor(red: 0.10, green: 0.10, blue: 0.10, alpha: 0.3),
    ]

    /// Updates the screen glow color based on the current agent state.
    /// Skips the update if the state hasn't changed to avoid material re-allocation.
    func updateScreenColor(for state: AgentState) {
        guard state != lastState else { return }
        lastState = state

        let color = Self.screenColors[state] ?? UIColor(red: 0.05, green: 0.05, blue: 0.06, alpha: 1.0)
        var screenMaterial = UnlitMaterial()
        screenMaterial.color = .init(tint: color)
        screenFace.model?.materials = [screenMaterial]

        Self.logger.debug("Monitor screen color updated for state: \(state.rawValue)")
    }
}
