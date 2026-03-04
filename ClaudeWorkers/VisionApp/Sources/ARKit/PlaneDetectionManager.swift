import ARKit
import Foundation
import os

// MARK: - PlaneUpdate

/// Represents changes to detected planes.
enum PlaneUpdate: Sendable {
    case added(PlaneInfo)
    case updated(PlaneInfo)
    case removed(UUID)
}

// MARK: - PlaneDetectionManager

/// Manages visionOS ARKit plane detection using `ARKitSession` and `PlaneDetectionProvider`.
///
/// Detects horizontal surfaces (tables, floors) and provides them as `PlaneInfo`
/// objects for worker placement. Updates are delivered via an `AsyncStream`.
@Observable
final class PlaneDetectionManager: @unchecked Sendable {

    // MARK: - Properties

    /// Whether the plane detection session is actively running.
    var isRunning: Bool = false

    /// The most recently detected planes keyed by anchor ID.
    private var planes: [UUID: PlaneInfo] = [:]

    /// Continuation for the plane updates stream.
    private var continuation: AsyncStream<PlaneUpdate>.Continuation?

    /// Async stream of plane updates for consumers.
    private(set) var planeUpdates: AsyncStream<PlaneUpdate>!

    /// The ARKit session running plane detection.
    private var arkitSession: ARKitSession?

    /// The plane detection data provider.
    private var planeDetectionProvider: PlaneDetectionProvider?

    private static let logger = Logger(
        subsystem: "com.claudeworkers.vision",
        category: "PlaneDetection"
    )

    // MARK: - Init

    init() {
        let (stream, continuation) = AsyncStream<PlaneUpdate>.makeStream()
        self.planeUpdates = stream
        self.continuation = continuation
    }

    // MARK: - Lifecycle

    /// Starts the ARKit session with plane detection.
    /// - Throws: If the session fails to start or plane detection is unavailable.
    func start() async throws {
        guard !isRunning else {
            Self.logger.info("Plane detection already running")
            return
        }

        let session = ARKitSession()
        let provider = PlaneDetectionProvider(alignments: [.horizontal])

        // Check authorization
        guard PlaneDetectionProvider.isSupported else {
            Self.logger.error("PlaneDetectionProvider is not supported on this device")
            throw PlaneDetectionError.notSupported
        }

        do {
            try await session.run([provider])
            self.arkitSession = session
            self.planeDetectionProvider = provider
            self.isRunning = true

            Self.logger.info("Plane detection started successfully")

            // Monitor plane anchor updates
            await monitorPlaneAnchors(provider)
        } catch {
            Self.logger.error("Failed to start ARKit session: \(error.localizedDescription)")
            throw PlaneDetectionError.sessionFailed(error)
        }
    }

    /// Stops the plane detection session.
    func stop() {
        arkitSession?.stop()
        arkitSession = nil
        planeDetectionProvider = nil
        isRunning = false
        planes.removeAll()
        continuation?.finish()

        Self.logger.info("Plane detection stopped")
    }

    // MARK: - Monitoring

    /// Monitors plane anchor updates from the provider.
    private func monitorPlaneAnchors(_ provider: PlaneDetectionProvider) async {
        for await update in provider.anchorUpdates {
            let anchor = update.anchor

            let classification: PlaneInfo.PlaneClassification
            switch anchor.classification {
            case .table:
                classification = .table
            case .floor:
                classification = .floor
            case .wall:
                classification = .wall
            case .ceiling:
                classification = .ceiling
            default:
                classification = .unknown
            }

            // Only track horizontal surfaces suitable for placement
            guard classification == .table || classification == .floor else {
                continue
            }

            let position = SIMD3<Float>(
                anchor.originFromAnchorTransform.columns.3.x,
                anchor.originFromAnchorTransform.columns.3.y,
                anchor.originFromAnchorTransform.columns.3.z
            )

            let planeInfo = PlaneInfo(
                id: anchor.id,
                classification: classification,
                position: position,
                extent: SIMD3<Float>(anchor.geometry.extent.width, 0, anchor.geometry.extent.height),
                transform: anchor.originFromAnchorTransform
            )

            switch update.event {
            case .added:
                planes[anchor.id] = planeInfo
                continuation?.yield(.added(planeInfo))
                Self.logger.debug("Plane added: \(anchor.id) (\(classification.rawValue))")

            case .updated:
                planes[anchor.id] = planeInfo
                continuation?.yield(.updated(planeInfo))

            case .removed:
                planes.removeValue(forKey: anchor.id)
                continuation?.yield(.removed(anchor.id))
                Self.logger.debug("Plane removed: \(anchor.id)")
            }
        }
    }
}

// MARK: - Errors

enum PlaneDetectionError: LocalizedError {
    case notSupported
    case sessionFailed(Error)

    var errorDescription: String? {
        switch self {
        case .notSupported:
            return "Plane detection is not supported on this device."
        case .sessionFailed(let error):
            return "ARKit session failed: \(error.localizedDescription)"
        }
    }
}
