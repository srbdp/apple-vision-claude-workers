import SwiftUI
import RealityKit
import os
import ClaudeWorkersShared

/// The immersive mixed-reality view that renders worker stations on detected surfaces.
///
/// Uses `RealityView` with `attachments` to overlay SwiftUI content (terminal screens,
/// status badges) onto 3D entities. Plane detection anchors enable tap-to-place worker
/// stations on real-world surfaces.
struct ImmersiveView: View {

    @Environment(ImmersiveViewModel.self) private var viewModel
    @Environment(WorkerManager.self) private var workerManager
    @Environment(SpatialAudioManager.self) private var audioManager

    @State private var planeDetectionManager = PlaneDetectionManager()
    @State private var worldAnchorManager = WorldAnchorManager()
    @State private var placementIndicator: ModelEntity?

    // Gesture tracking state
    @State private var dragOffset: SIMD3<Float> = .zero
    @State private var isDragging: Bool = false
    @State private var gestureStartScale: Float?
    @State private var gestureStartRotation: Float?

    private static let logger = Logger(
        subsystem: "com.claudeworkers.vision",
        category: "ImmersiveView"
    )

    var body: some View {
        // Read observed state HERE so SwiftUI invalidates this body when they change,
        // which triggers the RealityView update: and attachments: closures to re-run.
        let _ = viewModel.workers.count
        let _ = viewModel.terminalRevision

        RealityView { content, attachments in
            // Add the root entity that holds all worker stations
            content.add(viewModel.rootEntity)

            Self.logger.info("RealityView initial setup complete")

        } update: { content, attachments in
            // Sync attachments with worker entities
            for (_, worker) in viewModel.workers {
                guard let station = worker.entity else { continue }

                let dims = WorkerStationDimensions.self

                // Attach terminal view to the monitor
                if let terminalAttachment = attachments.entity(for: worker.terminalAttachmentTag) {
                    terminalAttachment.position = SIMD3<Float>(
                        0,
                        dims.deskHeight + dims.monitorHeight / 2.0 + dims.monitorElevation,
                        -dims.deskDepth / 4.0 + dims.monitorDepth / 2.0 + 0.02
                    )

                    if terminalAttachment.parent == nil {
                        station.addChild(terminalAttachment)
                    }
                }

                // Attach status badge above the character
                if let badgeAttachment = attachments.entity(for: worker.badgeAttachmentTag) {
                    badgeAttachment.position = SIMD3<Float>(
                        0,
                        dims.deskHeight + 0.50 + dims.badgeElevation,
                        dims.deskDepth / 2.0 + 0.15
                    )

                    if badgeAttachment.parent == nil {
                        station.addChild(badgeAttachment)
                    }
                }
            }
        } attachments: {
            // Read terminalSnapshots directly — dict mutation triggers SwiftUI re-evaluation.
            let snapshots = viewModel.terminalSnapshots
            let _ = viewModel.terminalRevision
            // Generate attachments for each worker
            ForEach(Array(viewModel.workers.values)) { worker in
                // Terminal screen attachment — reads from flat snapshot dict (not nested @Observable)
                Attachment(id: worker.terminalAttachmentTag) {
                    TerminalView(lines: snapshots[worker.id] ?? [])
                        .frame(width: 550, height: 350)
                }

                // Status badge attachment
                Attachment(id: worker.badgeAttachmentTag) {
                    WorkerBadgeAttachment(worker: worker)
                }
            }
        }
        .gesture(placementGesture)
        .gesture(dragGesture)
        .simultaneousGesture(magnifyGesture)
        .simultaneousGesture(rotateGesture)
        .task {
            await startPlaneDetection()
        }
        .task {
            await restoreWorldAnchors()
        }
        // Audio is driven reactively from state updates, no polling needed.
    }

    // MARK: - Gestures

    /// Tap gesture that places a new worker station on a detected surface.
    /// Only responds to taps on the root entity (detected planes), not on existing workers.
    private var placementGesture: some Gesture {
        SpatialTapGesture()
            .targetedToAnyEntity()
            .onEnded { value in
                // Ignore taps on existing worker station entities to avoid
                // accidentally placing new workers when interacting with existing ones.
                if findWorkerStation(from: value.entity) != nil {
                    Self.logger.debug("Tap on existing worker station — ignoring for placement")
                    return
                }

                let worldPosition = value.convert(value.location3D, from: .local, to: .scene)
                Self.logger.info(
                    "Tap detected at (\(worldPosition.x), \(worldPosition.y), \(worldPosition.z))"
                )

                // Place a worker at the tapped position, snapped to the nearest plane
                let snappedPosition = snapToNearestPlane(worldPosition)
                let workerId = viewModel.placeWorker(at: snappedPosition)

                // Persist via world anchor
                Task {
                    await worldAnchorManager.addAnchor(
                        for: workerId,
                        at: snappedPosition
                    )
                }
            }
    }

    /// Drag gesture that repositions an existing worker station.
    /// Maintains a grab offset so the station doesn't jump to the grab point.
    private var dragGesture: some Gesture {
        DragGesture()
            .targetedToAnyEntity()
            .onChanged { value in
                guard let station = findWorkerStation(from: value.entity) else { return }

                let grabWorldPos = value.convert(value.location3D, from: .local, to: .scene)

                if !isDragging {
                    dragOffset = station.position - grabWorldPos
                    isDragging = true
                }

                station.position = grabWorldPos + dragOffset
            }
            .onEnded { value in
                isDragging = false

                guard let station = findWorkerStation(from: value.entity) else { return }

                let finalPos = station.position
                Self.logger.info("Worker dragged to (\(finalPos.x), \(finalPos.y), \(finalPos.z))")

                viewModel.workerForStation(station)?.configuration.position = finalPos
            }
    }

    /// Pinch-to-resize gesture for scaling worker stations.
    private var magnifyGesture: some Gesture {
        MagnifyGesture()
            .targetedToAnyEntity()
            .onChanged { value in
                guard let station = findWorkerStation(from: value.entity) else { return }

                if gestureStartScale == nil {
                    gestureStartScale = station.scale.x
                }

                let baseScale = gestureStartScale ?? station.scale.x
                let newScale = min(max(baseScale * Float(value.magnification), 0.5), 2.0)
                station.scale = SIMD3<Float>(repeating: newScale)
            }
            .onEnded { value in
                guard let station = findWorkerStation(from: value.entity) else { return }

                let finalScale = station.scale.x
                Self.logger.info("Worker scaled to \(finalScale)")

                viewModel.workerForStation(station)?.configuration.scale = finalScale
                gestureStartScale = nil
            }
    }

    /// Two-hand twist gesture for rotating worker stations around the Y axis.
    private var rotateGesture: some Gesture {
        RotateGesture3D()
            .targetedToAnyEntity()
            .onChanged { value in
                guard let station = findWorkerStation(from: value.entity) else { return }

                if gestureStartRotation == nil {
                    gestureStartRotation = station.orientation.angle
                }

                let baseRotation = gestureStartRotation ?? station.orientation.angle
                let newRotation = baseRotation + Float(value.rotation.angle.radians)
                station.orientation = simd_quatf(angle: newRotation, axis: SIMD3<Float>(0, 1, 0))
            }
            .onEnded { value in
                guard let station = findWorkerStation(from: value.entity) else { return }

                viewModel.workerForStation(station)?.configuration.rotation = station.orientation.angle
                gestureStartRotation = nil
            }
    }

    // MARK: - Plane Detection

    /// Starts the ARKit plane detection session and feeds results to the view model.
    private func startPlaneDetection() async {
        do {
            try await planeDetectionManager.start()

            for await planeUpdate in planeDetectionManager.planeUpdates {
                switch planeUpdate {
                case .added(let plane), .updated(let plane):
                    await MainActor.run {
                        viewModel.updatePlane(plane)
                    }
                case .removed(let planeId):
                    await MainActor.run {
                        viewModel.removePlane(planeId)
                    }
                }
            }
        } catch {
            Self.logger.error("Plane detection failed: \(error.localizedDescription)")
        }
    }

    // MARK: - World Anchors

    /// Restores previously saved worker positions from world anchors.
    private func restoreWorldAnchors() async {
        do {
            try await worldAnchorManager.start()

            let savedConfigs = worldAnchorManager.loadSavedConfigurations()
            for config in savedConfigs {
                await MainActor.run {
                    let workerId = viewModel.placeWorker(
                        at: config.position,
                        planeId: config.worldAnchorId,
                        restoredConfig: config
                    )
                    if let sessionId = config.assignedSessionId {
                        viewModel.assignSession(sessionId, to: workerId)
                    }
                }
            }

            Self.logger.info("Restored \(savedConfigs.count) worker(s) from world anchors")
        } catch {
            Self.logger.error("World anchor restoration failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Audio Monitoring

    // Audio is now driven reactively from ImmersiveViewModel.updateWorkerState
    // instead of polling. See the audioManager calls in WorkerManager.handleEvent.

    // MARK: - Helpers

    /// Resolves a gesture target entity to its owning WorkerStation.
    /// Checks the entity itself first, then walks up the parent chain.
    private func findWorkerStation(from entity: Entity) -> WorkerStation? {
        (entity as? WorkerStation) ?? entity.findParentOfType(WorkerStation.self)
    }

    /// Snaps a world position to the nearest detected plane's Y coordinate.
    /// - Parameter position: The raw world position.
    /// - Returns: The position adjusted to the nearest plane surface.
    private func snapToNearestPlane(_ position: SIMD3<Float>) -> SIMD3<Float> {
        var closest = position
        var minDistance: Float = .greatestFiniteMagnitude

        for (_, plane) in viewModel.detectedPlanes {
            guard plane.classification == .table || plane.classification == .floor else {
                continue
            }

            let distance = abs(position.y - plane.position.y)
            if distance < minDistance {
                minDistance = distance
                closest = SIMD3<Float>(position.x, plane.position.y, position.z)
            }
        }

        return closest
    }
}

// MARK: - Attachment Wrapper Views

/// Separate view for status badge so @Observable tracking works independently.
private struct WorkerBadgeAttachment: View {
    let worker: WorkerState

    var body: some View {
        StatusBadgeView(
            agentName: worker.agentName,
            state: worker.agentState,
            currentTool: worker.currentTool
        )
    }
}
