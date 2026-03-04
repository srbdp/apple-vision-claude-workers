import Foundation
import RealityKit
import os
import ClaudeWorkersShared

// MARK: - WorkerState

/// Observable state for a single placed worker in the scene.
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
    /// - Returns: The UUID of the newly placed worker.
    @discardableResult
    func placeWorker(at position: SIMD3<Float>, planeId: UUID? = nil, restoredId: UUID? = nil) -> UUID {
        let workerId = restoredId ?? UUID()
        let config = WorkerConfiguration(
            id: workerId,
            position: position
        )

        let station = WorkerStation.create(workerId: workerId)
        station.position = position

        let workerState = WorkerState(
            id: workerId,
            configuration: config,
            entity: station
        )

        workers[workerId] = workerState
        rootEntity.addChild(station)

        Self.logger.info("Placed new worker \(workerId.uuidString.prefix(8)) at position (\(position.x), \(position.y), \(position.z))")
        return workerId
    }

    /// Assigns a session to a placed worker.
    /// - Parameters:
    ///   - sessionId: The Claude Code session ID to assign.
    ///   - workerId: The UUID of the worker to assign to.
    func assignSession(_ sessionId: String, to workerId: UUID) {
        guard var worker = workers[workerId] else {
            Self.logger.warning("Cannot assign session: worker \(workerId.uuidString.prefix(8)) not found")
            return
        }

        worker.configuration.assignedSessionId = sessionId
        worker.agentState = .starting
        workers[workerId] = worker
        sessionToWorker[sessionId] = workerId

        // Update visual state
        worker.entity?.updateAgentState(.starting)
        worker.entity?.updateMonitorState(.starting)

        Self.logger.info("Assigned session \(sessionId.prefix(12)) to worker \(workerId.uuidString.prefix(8))")
    }

    /// Updates a worker's agent state, triggering animation changes.
    /// - Parameters:
    ///   - workerId: The worker to update.
    ///   - state: The new `AgentState`.
    ///   - tool: The current tool name, if any.
    func updateWorkerState(_ workerId: UUID, state: AgentState, tool: String? = nil) {
        guard var worker = workers[workerId] else { return }

        worker.agentState = state
        worker.currentTool = tool
        workers[workerId] = worker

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
        guard var worker = workers[workerId] else { return }
        worker.terminalLines = lines
        workers[workerId] = worker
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

    /// Reverse lookup: session ID → worker ID for O(1) lookup.
    private var sessionToWorker: [String: UUID] = [:]

    /// Finds the worker assigned to a specific session.
    /// - Parameter sessionId: The session to look up.
    /// - Returns: The worker's UUID if found.
    func workerForSession(_ sessionId: String) -> UUID? {
        sessionToWorker[sessionId]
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
