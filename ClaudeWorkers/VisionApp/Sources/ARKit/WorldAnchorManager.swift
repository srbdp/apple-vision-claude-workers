import ARKit
import Foundation
import os
import ClaudeWorkersShared

/// Manages persistent `WorldAnchor` entities for saving and restoring worker positions
/// across app launches.
///
/// Each placed worker gets a `WorldAnchor` that persists in the system's spatial map.
/// The mapping between anchor UUIDs and `WorkerConfiguration` is stored in a local file.
@Observable
final class WorldAnchorManager: @unchecked Sendable {

    // MARK: - Properties

    /// Whether the world tracking session is running.
    var isRunning: Bool = false

    /// Active world anchors keyed by their UUID.
    private var anchors: [UUID: WorldAnchor] = [:]

    /// The ARKit session for world tracking.
    private var arkitSession: ARKitSession?

    /// The world tracking data provider.
    private var worldTrackingProvider: WorldTrackingProvider?

    /// File path for persisted worker configurations.
    private let configurationStorePath: URL

    private static let logger = Logger(
        subsystem: "com.claudeworkers.vision",
        category: "WorldAnchorManager"
    )

    // MARK: - Init

    init() {
        let documentsDir = FileManager.default.urls(
            for: .documentDirectory,
            in: .userDomainMask
        ).first!
        configurationStorePath = documentsDir.appendingPathComponent(
            "worker_configurations.json"
        )
    }

    // MARK: - Lifecycle

    /// Starts the world tracking session.
    /// - Throws: If the session fails to start.
    func start() async throws {
        guard !isRunning else { return }

        guard WorldTrackingProvider.isSupported else {
            Self.logger.error("WorldTrackingProvider is not supported on this device")
            throw WorldAnchorError.notSupported
        }

        let session = ARKitSession()
        let provider = WorldTrackingProvider()

        do {
            try await session.run([provider])
            self.arkitSession = session
            self.worldTrackingProvider = provider
            self.isRunning = true

            Self.logger.info("World tracking started successfully")

            // Monitor anchor updates in background
            Task {
                await monitorAnchorUpdates(provider)
            }
        } catch {
            Self.logger.error("Failed to start world tracking: \(error.localizedDescription)")
            throw WorldAnchorError.sessionFailed(error)
        }
    }

    /// Stops world tracking.
    func stop() {
        arkitSession?.stop()
        arkitSession = nil
        worldTrackingProvider = nil
        isRunning = false

        Self.logger.info("World tracking stopped")
    }

    // MARK: - Anchor Management

    /// Adds a new world anchor for a worker at a given position.
    /// - Parameters:
    ///   - workerId: The worker UUID to associate with the anchor.
    ///   - position: The world-space position.
    func addAnchor(for workerId: UUID, at position: SIMD3<Float>) async {
        guard let provider = worldTrackingProvider else {
            Self.logger.warning("Cannot add anchor: world tracking not running")
            return
        }

        var transform = simd_float4x4(1.0) // identity
        transform.columns.3 = SIMD4<Float>(position.x, position.y, position.z, 1.0)

        let anchor = WorldAnchor(originFromAnchorTransform: transform)

        do {
            try await provider.addAnchor(anchor)
            anchors[anchor.id] = anchor

            // Save the configuration mapping
            var configs = loadSavedConfigurations()
            let config = WorkerConfiguration(
                id: workerId,
                worldAnchorId: anchor.id,
                position: position
            )
            configs.append(config)
            saveConfigurations(configs)

            Self.logger.info("Added world anchor \(anchor.id) for worker \(workerId.uuidString.prefix(8))")
        } catch {
            Self.logger.error("Failed to add world anchor: \(error.localizedDescription)")
        }
    }

    /// Removes a world anchor for a specific worker.
    /// - Parameter workerId: The worker whose anchor should be removed.
    func removeAnchor(for workerId: UUID) async {
        guard let provider = worldTrackingProvider else { return }

        var configs = loadSavedConfigurations()
        guard let configIndex = configs.firstIndex(where: { $0.id == workerId }),
              let anchorId = configs[configIndex].worldAnchorId else {
            Self.logger.warning("No world anchor found for worker \(workerId.uuidString.prefix(8))")
            return
        }

        do {
            try await provider.removeAnchor(forID: anchorId)
            anchors.removeValue(forKey: anchorId)

            configs.remove(at: configIndex)
            saveConfigurations(configs)

            Self.logger.info("Removed world anchor for worker \(workerId.uuidString.prefix(8))")
        } catch {
            Self.logger.error("Failed to remove world anchor: \(error.localizedDescription)")
        }
    }

    // MARK: - Persistence

    /// Loads saved worker configurations from disk.
    /// - Returns: Array of saved `WorkerConfiguration` objects.
    func loadSavedConfigurations() -> [WorkerConfiguration] {
        guard FileManager.default.fileExists(atPath: configurationStorePath.path) else {
            return []
        }

        do {
            let data = try Data(contentsOf: configurationStorePath)
            let configs = try JSONDecoder().decode([WorkerConfiguration].self, from: data)
            Self.logger.info("Loaded \(configs.count) saved worker configuration(s)")
            return configs
        } catch {
            Self.logger.error("Failed to load worker configurations: \(error.localizedDescription)")
            return []
        }
    }

    /// Saves worker configurations to disk.
    /// - Parameter configs: The configurations to save.
    func saveConfigurations(_ configs: [WorkerConfiguration]) {
        do {
            let data = try JSONEncoder().encode(configs)
            try data.write(to: configurationStorePath, options: .atomic)
            Self.logger.debug("Saved \(configs.count) worker configuration(s)")
        } catch {
            Self.logger.error("Failed to save worker configurations: \(error.localizedDescription)")
        }
    }

    /// Updates the assigned session for a persisted worker configuration.
    /// - Parameters:
    ///   - workerId: The worker to update.
    ///   - sessionId: The new session ID (or nil to unassign).
    func updatePersistedSession(workerId: UUID, sessionId: String?) {
        var configs = loadSavedConfigurations()
        if let index = configs.firstIndex(where: { $0.id == workerId }) {
            configs[index].assignedSessionId = sessionId
            saveConfigurations(configs)
        }
    }

    // MARK: - Monitoring

    /// Monitors world anchor updates for tracking state changes.
    private func monitorAnchorUpdates(_ provider: WorldTrackingProvider) async {
        for await update in provider.anchorUpdates {
            let anchor = update.anchor

            switch update.event {
            case .added:
                anchors[anchor.id] = anchor
                Self.logger.debug("World anchor tracked: \(anchor.id)")

            case .updated:
                anchors[anchor.id] = anchor

            case .removed:
                anchors.removeValue(forKey: anchor.id)
                Self.logger.debug("World anchor lost: \(anchor.id)")
            }
        }
    }
}

// MARK: - Errors

enum WorldAnchorError: LocalizedError {
    case notSupported
    case sessionFailed(Error)

    var errorDescription: String? {
        switch self {
        case .notSupported:
            return "World tracking is not supported on this device."
        case .sessionFailed(let error):
            return "World tracking session failed: \(error.localizedDescription)"
        }
    }
}
