import RealityKit
import Foundation
import os

/// Manages spatial audio for worker entities.
///
/// When a worker is in the `.typing` state, plays a subtle keyboard sound
/// that is positional: louder when the user is closer to the worker.
/// Uses RealityKit `AudioFileResource` and `SpatialAudioComponent`.
@Observable
@MainActor
final class SpatialAudioManager {

    // MARK: - Properties

    /// Set of entity IDs that currently have typing audio playing.
    private var activeTypingSounds: Set<ObjectIdentifier> = []

    /// Cached audio resource for typing sounds.
    private var typingAudioResource: AudioFileResource?

    /// Whether audio has been loaded.
    private var isAudioLoaded: Bool = false

    private static let logger = Logger(
        subsystem: "com.claudeworkers.vision",
        category: "SpatialAudio"
    )

    // MARK: - Setup

    /// Loads the typing audio resource from the app bundle.
    ///
    /// For MVP, if the audio file is not present in the bundle, audio
    /// functionality is silently disabled.
    func loadAudioResources() async {
        guard !isAudioLoaded else { return }

        do {
            // Attempt to load a typing sound from the bundle.
            // In production, this would be a subtle keyboard click sound file.
            typingAudioResource = try await AudioFileResource(
                named: "typing_keyboard",
                configuration: AudioFileResource.Configuration(
                    loadingStrategy: .preload,
                    shouldLoop: true
                )
            )
            isAudioLoaded = true
            Self.logger.info("Loaded typing audio resource")
        } catch {
            // Audio file not yet in bundle -- this is expected for MVP.
            // We'll use a procedural approach below as fallback.
            Self.logger.info("Typing audio file not found in bundle (expected for MVP): \(error.localizedDescription)")
            isAudioLoaded = true // Mark as loaded to avoid repeated attempts
        }
    }

    // MARK: - Playback Control

    /// Starts playing the typing sound on a worker entity.
    /// - Parameter entity: The entity to attach the spatial audio to.
    func startTypingSound(for entity: Entity) {
        let entityId = ObjectIdentifier(entity)
        guard !activeTypingSounds.contains(entityId) else { return }

        // Audio resources are loaded asynchronously via setup(). If not yet loaded, skip.

        // Add spatial audio component for positional sound
        if entity.components[SpatialAudioComponent.self] == nil {
            var audioComponent = SpatialAudioComponent()
            audioComponent.directivity = .beam(focus: 0.5)
            audioComponent.distanceAttenuation = .rolloff(factor: 2.0)
            audioComponent.gain = -10.0 // Subtle volume
            entity.components.set(audioComponent)
        }

        // Play the audio resource if available
        if let resource = typingAudioResource {
            entity.playAudio(resource)
            activeTypingSounds.insert(entityId)
            Self.logger.debug("Started typing audio for entity \(String(describing: entityId))")
        }
    }

    /// Stops the typing sound on a worker entity.
    /// - Parameter entity: The entity to stop audio on.
    func stopTypingSound(for entity: Entity) {
        let entityId = ObjectIdentifier(entity)
        guard activeTypingSounds.contains(entityId) else { return }

        entity.stopAllAudio()
        activeTypingSounds.remove(entityId)
        Self.logger.debug("Stopped typing audio for entity \(String(describing: entityId))")
    }

    /// Stops all active typing sounds, including stopping audio playback on entities.
    func stopAllSounds(in rootEntity: Entity?) {
        // Stop audio on all tracked entities by walking the scene
        if let root = rootEntity {
            stopAudioRecursively(on: root)
        }
        activeTypingSounds.removeAll()
        Self.logger.info("Stopped all spatial audio")
    }

    private func stopAudioRecursively(on entity: Entity) {
        if activeTypingSounds.contains(ObjectIdentifier(entity)) {
            entity.stopAllAudio()
        }
        for child in entity.children {
            stopAudioRecursively(on: child)
        }
    }
}
