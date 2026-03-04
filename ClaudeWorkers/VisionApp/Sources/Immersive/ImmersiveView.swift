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

    private static let logger = Logger(
        subsystem: "com.claudeworkers.vision",
        category: "ImmersiveView"
    )

    var body: some View {
        RealityView { content, attachments in
            // Add the root entity that holds all worker stations
            content.add(viewModel.rootEntity)

            Self.logger.info("RealityView initial setup complete")

        } update: { content, attachments in
            // Sync attachments with worker entities
            for (_, worker) in viewModel.workers {
                guard let station = worker.entity else { continue }

                // Attach terminal view to the monitor (using pre-computed tags)
                if let terminalAttachment = attachments.entity(for: worker.terminalAttachmentTag) {
                    // Position on the monitor screen face
                    let dims = WorkerStationDimensions.self
                    terminalAttachment.position = SIMD3<Float>(
                        0,
                        dims.deskHeight + dims.monitorHeight / 2.0 + dims.monitorElevation,
                        -dims.deskDepth / 4.0 + dims.monitorDepth / 2.0 + 0.005
                    )

                    if terminalAttachment.parent == nil {
                        station.addChild(terminalAttachment)
                    }
                }

                // Attach status badge above the character (using pre-computed tags)
                if let badgeAttachment = attachments.entity(for: worker.badgeAttachmentTag) {
                    let dims = WorkerStationDimensions.self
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
            // Generate attachments for each worker
            ForEach(Array(viewModel.workers.values)) { worker in
                // Terminal screen attachment
                Attachment(id: worker.terminalAttachmentTag) {
                    TerminalView(lines: worker.terminalLines)
                        .frame(
                            width: CGFloat(WorkerStationDimensions.monitorWidth * 1000),
                            height: CGFloat(WorkerStationDimensions.monitorHeight * 1000)
                        )
                        .scaleEffect(0.001) // Scale down from points to meters
                }

                // Status badge attachment
                Attachment(id: worker.badgeAttachmentTag) {
                    StatusBadgeView(
                        agentName: worker.agentName,
                        state: worker.agentState,
                        currentTool: worker.currentTool
                    )
                    .scaleEffect(0.001)
                }
            }
        }
        .gesture(placementGesture)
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
                let tappedEntity = value.entity
                if tappedEntity.findParentOfType(WorkerStation.self) != nil {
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
                    // Restore with original worker ID to preserve session assignments.
                    let workerId = viewModel.placeWorker(
                        at: config.position,
                        planeId: config.worldAnchorId,
                        restoredId: config.id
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
