import Foundation
import RealityKit
import os
import ClaudeWorkersShared

// MARK: - WorkerState

/// Observable state for a single placed worker in the scene.
/// Not Sendable — must only be accessed from @MainActor.
@Observable
@MainActor
final class WorkerState: Identifiable {
    let id: UUID
    var configuration: WorkerConfiguration
    var agentState: AgentState
    var currentTool: String?
    var agentName: String?
    var terminalLines: [String]
    var entity: WorkerStation?

    /// Pre-computed attachment tags to avoid string allocation in RealityView update.
    let terminalAttachmentTag: String
    let badgeAttachmentTag: String

    init(
        id: UUID = UUID(),
        configuration: WorkerConfiguration,
        agentState: AgentState = .inactive,
        entity: WorkerStation? = nil
    ) {
        self.id = id
        self.configuration = configuration
        self.agentState = agentState
        self.entity = entity
        self.terminalLines = []
        self.terminalAttachmentTag = "terminal-\(id.uuidString)"
        self.badgeAttachmentTag = "badge-\(id.uuidString)"
    }
}

// MARK: - PlaneInfo

/// Lightweight wrapper around a detected plane anchor.
struct PlaneInfo: Identifiable {
    let id: UUID
    let classification: PlaneClassification
    let position: SIMD3<Float>
    let extent: SIMD3<Float>
    let transform: simd_float4x4

    enum PlaneClassification: String {
        case table
        case floor
        case wall
        case ceiling
        case unknown
    }
}

// MARK: - ImmersiveViewModel

/// Observable view model managing all workers in the immersive scene.
///
/// Maintains the mapping of worker IDs to their state and entities,
/// tracked plane information, and coordinates placement, removal,
/// and state updates of workers.
@Observable
@MainActor
final class ImmersiveViewModel {

    // MARK: - Properties

    /// All placed workers indexed by their unique ID.
    var workers: [UUID: WorkerState] = [:]

    /// Detected planes available for worker placement.
    var detectedPlanes: [UUID: PlaneInfo] = [:]

    /// Whether the immersive space is currently open.
    var isImmersiveSpaceOpen: Bool = false

    /// Incremented whenever terminal lines change on any worker.
    /// RealityView attachments read this to force re-evaluation.
    var terminalRevision: Int = 0

    /// Flat snapshot of terminal lines per worker, read directly by RealityView attachments.
    /// Stored here (not nested in WorkerState) so dictionary mutation triggers SwiftUI update.
    var terminalSnapshots: [UUID: [String]] = [:]

    /// The root entity that holds all worker stations.
    var rootEntity: Entity = Entity()

    private static let logger = Logger(
        subsystem: "com.claudeworkers.vision",
        category: "ImmersiveViewModel"
    )

    // MARK: - Worker Management

    /// Places a new worker at the given world position.
    /// - Parameters:
    ///   - position: World-space position (SIMD3<Float>).
    ///   - planeId: Optional ID of the plane anchor for persistence.
    ///   - restoredConfig: If restoring a previously saved worker, pass its full configuration
    ///     to preserve scale, rotation, and session assignment.
    /// - Returns: The UUID of the newly placed worker.
    @discardableResult
    func placeWorker(
        at position: SIMD3<Float>,
        planeId: UUID? = nil,
        restoredConfig: WorkerConfiguration? = nil
    ) -> UUID {
        let config = restoredConfig ?? WorkerConfiguration(id: UUID(), position: position)

        let station = WorkerStation.create(workerId: config.id)
        station.position = position
        station.scale = SIMD3<Float>(repeating: config.scale)
        station.orientation = simd_quatf(angle: config.rotation, axis: SIMD3<Float>(0, 1, 0))

        let workerState = WorkerState(
            id: config.id,
            configuration: config,
            entity: station
        )

        workers[config.id] = workerState
        rootEntity.addChild(station)

        Self.logger.info("Placed worker \(config.id.uuidString.prefix(8)) at (\(position.x), \(position.y), \(position.z))")
        return config.id
    }

    /// Assigns a session to a placed worker.
    /// - Parameters:
    ///   - sessionId: The Claude Code session ID to assign.
    ///   - workerId: The UUID of the worker to assign to.
    func assignSession(_ sessionId: String, to workerId: UUID) {
        guard let worker = workers[workerId] else {
            Self.logger.warning("Cannot assign session: worker \(workerId.uuidString.prefix(8)) not found")
            return
        }

        worker.configuration.assignedSessionId = sessionId
        worker.agentState = .starting
        sessionToWorker[sessionId] = workerId

        // Update visual state
        worker.entity?.updateAgentState(.starting)
        worker.entity?.updateMonitorState(.starting)

        // Seed initial terminal lines so the monitor shows content immediately
        let initialLines = [
            "$ claude session assigned",
            "Session: \(sessionId.prefix(20))",
            "Waiting for agent activity..."
        ]
        updateTerminalLines(workerId, lines: initialLines)

        Self.logger.info("Assigned session \(sessionId.prefix(12)) to worker \(workerId.uuidString.prefix(8))")
    }

    /// Updates a worker's agent state, triggering animation changes.
    /// - Parameters:
    ///   - workerId: The worker to update.
    ///   - state: The new `AgentState`.
    ///   - tool: The current tool name, if any.
    func updateWorkerState(_ workerId: UUID, state: AgentState, tool: String? = nil) {
        guard let worker = workers[workerId] else { return }

        worker.agentState = state
        worker.currentTool = tool

        // Drive entity animations
        worker.entity?.updateAgentState(state)
        worker.entity?.updateMonitorState(state)

        Self.logger.debug("Worker \(workerId.uuidString.prefix(8)) state -> \(state.rawValue)")
    }

    /// Updates a worker's terminal lines.
    /// - Parameters:
    ///   - workerId: The worker to update.
    ///   - lines: New terminal lines to append or replace.
    func updateTerminalLines(_ workerId: UUID, lines: [String]) {
        guard let worker = workers[workerId] else { return }
        worker.terminalLines = lines
        terminalSnapshots[workerId] = lines
        terminalRevision += 1
    }

    /// Removes a worker from the scene.
    /// - Parameter workerId: The worker to remove.
    func removeWorker(_ workerId: UUID) {
        guard let worker = workers[workerId] else {
            Self.logger.warning("Cannot remove worker: \(workerId.uuidString.prefix(8)) not found")
            return
        }

        if let sessionId = worker.configuration.assignedSessionId {
            sessionToWorker.removeValue(forKey: sessionId)
        }
        worker.entity?.character?.cancelAnimations()
        worker.entity?.removeFromParent()
        workers.removeValue(forKey: workerId)

        Self.logger.info("Removed worker \(workerId.uuidString.prefix(8))")
    }

    /// Reverse lookup: session ID -> worker ID for O(1) lookup.
    private var sessionToWorker: [String: UUID] = [:]

    /// Finds the worker assigned to a specific session.
    func workerForSession(_ sessionId: String) -> UUID? {
        sessionToWorker[sessionId]
    }

    /// Finds the worker state that owns a given station entity.
    func workerForStation(_ station: WorkerStation) -> WorkerState? {
        workers[station.workerId]
    }

    // MARK: - Plane Detection

    /// Adds or updates a detected plane.
    /// - Parameter plane: The `PlaneInfo` to store.
    func updatePlane(_ plane: PlaneInfo) {
        detectedPlanes[plane.id] = plane
    }

    /// Removes a plane that is no longer tracked.
    /// - Parameter planeId: The plane ID to remove.
    func removePlane(_ planeId: UUID) {
        detectedPlanes.removeValue(forKey: planeId)
    }
}
