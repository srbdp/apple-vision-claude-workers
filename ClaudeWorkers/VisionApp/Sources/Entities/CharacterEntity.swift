import RealityKit
import UIKit
import Foundation
import os
import ClaudeWorkersShared

/// Manages the 3D placeholder character and its state-driven animations.
///
/// For MVP, uses procedural geometry (capsule for head, box for torso) as
/// placeholders. Real Mixamo USDZ characters will be swapped in later.
///
/// The animation state machine maps each `AgentState` to a distinct visual
/// pose using `Transform` animations via `move(to:relativeTo:duration:)`.
class CharacterEntity: Entity {

    // MARK: - Sub-entities

    /// The character's head (capsule).
    private var head: ModelEntity!

    /// The character's torso/body (box).
    private var body: ModelEntity!

    /// Current agent state being displayed.
    private(set) var currentState: AgentState = .inactive

    /// Timer for repeating animations (e.g., typing oscillation).
    private var animationTask: Task<Void, Never>?

    private static let logger = Logger(
        subsystem: "com.claudeworkers.vision",
        category: "CharacterEntity"
    )

    // MARK: - Dimensions

    private enum Dims {
        static let bodyWidth: Float = 0.18
        static let bodyHeight: Float = 0.25
        static let bodyDepth: Float = 0.12
        static let headRadius: Float = 0.08
        static let headHeight: Float = 0.16
        static let totalSeatedHeight: Float = 0.50
    }

    // MARK: - Factory

    required init() {
        super.init()
    }

    /// Creates a fully assembled placeholder character.
    static func create() -> CharacterEntity {
        let character = CharacterEntity()
        character.name = "Character"

        // Body (torso) -- seated box
        var bodyMaterial = SimpleMaterial()
        bodyMaterial.color = .init(tint: .init(red: 0.30, green: 0.55, blue: 0.85, alpha: 1.0))
        bodyMaterial.roughness = .float(0.6)

        let bodyMesh = MeshResource.generateBox(
            width: Dims.bodyWidth,
            height: Dims.bodyHeight,
            depth: Dims.bodyDepth,
            cornerRadius: 0.02
        )
        character.body = ModelEntity(mesh: bodyMesh, materials: [bodyMaterial])
        character.body.name = "Body"
        character.body.position = SIMD3<Float>(0, Dims.bodyHeight / 2.0, 0)
        character.addChild(character.body)

        // Head (capsule)
        var headMaterial = SimpleMaterial()
        headMaterial.color = .init(tint: .init(red: 0.92, green: 0.78, blue: 0.65, alpha: 1.0))
        headMaterial.roughness = .float(0.5)

        let headMesh = MeshResource.generateSphere(radius: Dims.headRadius)
        character.head = ModelEntity(mesh: headMesh, materials: [headMaterial])
        character.head.name = "Head"
        character.head.position = SIMD3<Float>(
            0,
            Dims.bodyHeight + Dims.headRadius + 0.02,
            0
        )
        character.addChild(character.head)

        character.scale = SIMD3<Float>(
            repeating: WorkerStationDimensions.characterScale
        )

        return character
    }

    // MARK: - State Machine

    /// Transitions the character to a new animation state.
    /// - Parameter state: The target `AgentState`.
    func transitionTo(state: AgentState) {
        guard state != currentState else { return }
        let previousState = currentState
        currentState = state

        Self.logger.debug("Character transitioning from \(previousState.rawValue) to \(state.rawValue)")

        // Cancel any looping animation
        animationTask?.cancel()
        animationTask = nil

        switch state {
        case .inactive:
            animateToRest()
        case .starting:
            animateStarting()
        case .idle:
            animateToRest()
        case .typing:
            animateTyping()
        case .reading:
            animateReading()
        case .searching:
            animateSearching()
        case .delegating:
            animateDelegating()
        case .planning:
            animatePlanning()
        case .waitingApproval:
            animateWaitingApproval()
        case .error:
            animateError()
        case .celebrating:
            animateCelebrating()
        case .done:
            animateDone()
        }
    }

    // MARK: - Animations

    /// Resting / idle pose: neutral seated position.
    private func animateToRest() {
        let restTransform = Transform(
            scale: self.scale,
            rotation: simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0)),
            translation: self.position
        )
        move(to: restTransform, relativeTo: parent, duration: 0.5)

        let headRest = Transform(
            scale: head.scale,
            rotation: simd_quatf(angle: 0, axis: SIMD3<Float>(1, 0, 0)),
            translation: SIMD3<Float>(0, Dims.bodyHeight + Dims.headRadius + 0.02, 0)
        )
        head.move(to: headRest, relativeTo: self, duration: 0.5)
    }

    /// Starting animation: slight rise.
    private func animateStarting() {
        let startTransform = Transform(
            scale: self.scale,
            rotation: simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0)),
            translation: self.position + SIMD3<Float>(0, 0.02, 0)
        )
        move(to: startTransform, relativeTo: parent, duration: 0.6)
    }

    /// Typing: subtle up-down oscillation simulating keyboard use.
    private func animateTyping() {
        animationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var isUp = true
            while !Task.isCancelled {
                let yOffset: Float = isUp ? 0.015 : -0.015
                let typingTransform = Transform(
                    scale: self.body.scale,
                    rotation: self.body.orientation,
                    translation: SIMD3<Float>(0, Dims.bodyHeight / 2.0 + yOffset, 0)
                )
                self.body.move(to: typingTransform, relativeTo: self, duration: 0.3)
                isUp.toggle()
                try? await Task.sleep(for: .milliseconds(350))
            }
        }
    }

    /// Reading: slight forward lean of head.
    private func animateReading() {
        let leanTransform = Transform(
            scale: head.scale,
            rotation: simd_quatf(angle: Float.pi / 12.0, axis: SIMD3<Float>(1, 0, 0)),
            translation: SIMD3<Float>(
                0,
                Dims.bodyHeight + Dims.headRadius + 0.02,
                -0.03
            )
        )
        head.move(to: leanTransform, relativeTo: self, duration: 0.4)
    }

    /// Searching: head looks up and around.
    private func animateSearching() {
        animationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var lookRight = true
            while !Task.isCancelled {
                let yAngle: Float = lookRight ? Float.pi / 8.0 : -Float.pi / 8.0
                let searchTransform = Transform(
                    scale: self.head.scale,
                    rotation: simd_quatf(
                        angle: -Float.pi / 10.0,
                        axis: SIMD3<Float>(1, 0, 0)
                    ) * simd_quatf(
                        angle: yAngle,
                        axis: SIMD3<Float>(0, 1, 0)
                    ),
                    translation: SIMD3<Float>(
                        0,
                        Dims.bodyHeight + Dims.headRadius + 0.04,
                        0
                    )
                )
                self.head.move(to: searchTransform, relativeTo: self, duration: 0.6)
                lookRight.toggle()
                try? await Task.sleep(for: .milliseconds(700))
            }
        }
    }

    /// Delegating: slight rotation as if pointing/directing.
    private func animateDelegating() {
        let delegateTransform = Transform(
            scale: self.scale,
            rotation: simd_quatf(angle: Float.pi / 10.0, axis: SIMD3<Float>(0, 1, 0)),
            translation: self.position
        )
        move(to: delegateTransform, relativeTo: parent, duration: 0.5)
    }

    /// Planning: thoughtful slight head tilt.
    private func animatePlanning() {
        let thinkTransform = Transform(
            scale: head.scale,
            rotation: simd_quatf(angle: Float.pi / 14.0, axis: SIMD3<Float>(0, 0, 1)),
            translation: SIMD3<Float>(
                0.02,
                Dims.bodyHeight + Dims.headRadius + 0.02,
                0
            )
        )
        head.move(to: thinkTransform, relativeTo: self, duration: 0.5)
    }

    /// Waiting for approval: raise up (hand-raise gesture).
    private func animateWaitingApproval() {
        // Capture original position before animating.
        let originalPosition = self.position
        let raiseTransform = Transform(
            scale: self.scale,
            rotation: simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0)),
            translation: originalPosition + SIMD3<Float>(0, 0.06, 0)
        )
        move(to: raiseTransform, relativeTo: parent, duration: 0.4)

        // Pulse the head
        animationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var raised = true
            while !Task.isCancelled {
                let yExtra: Float = raised ? 0.03 : 0.0
                let headTransform = Transform(
                    scale: self.head.scale,
                    rotation: self.head.orientation,
                    translation: SIMD3<Float>(
                        0,
                        Dims.bodyHeight + Dims.headRadius + 0.02 + yExtra,
                        0
                    )
                )
                self.head.move(to: headTransform, relativeTo: self, duration: 0.5)
                raised.toggle()
                try? await Task.sleep(for: .milliseconds(600))
            }
        }
    }

    /// Error: shake/tilt animation.
    private func animateError() {
        animationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            // Capture the original position before animating to prevent drift.
            let originalPosition = self.position
            let originalScale = self.scale
            // Quick shake sequence
            for i in 0..<6 {
                guard !Task.isCancelled else { break }
                let angle: Float = (i % 2 == 0) ? Float.pi / 16.0 : -Float.pi / 16.0
                let shakeTransform = Transform(
                    scale: originalScale,
                    rotation: simd_quatf(angle: angle, axis: SIMD3<Float>(0, 0, 1)),
                    translation: originalPosition
                )
                self.move(to: shakeTransform, relativeTo: self.parent, duration: 0.1)
                try? await Task.sleep(for: .milliseconds(120))
            }
            // Return to slightly tilted rest
            let restTransform = Transform(
                scale: originalScale,
                rotation: simd_quatf(angle: Float.pi / 20.0, axis: SIMD3<Float>(0, 0, 1)),
                translation: originalPosition
            )
            self.move(to: restTransform, relativeTo: self.parent, duration: 0.3)
        }
    }

    /// Celebrating: bounce animation.
    private func animateCelebrating() {
        animationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            // Capture the original position before animating to prevent drift.
            let originalPosition = self.position
            let originalScale = self.scale
            let originalOrientation = self.orientation
            for _ in 0..<3 {
                guard !Task.isCancelled else { break }
                // Jump up
                let upTransform = Transform(
                    scale: originalScale,
                    rotation: originalOrientation,
                    translation: originalPosition + SIMD3<Float>(0, 0.08, 0)
                )
                self.move(to: upTransform, relativeTo: self.parent, duration: 0.2)
                try? await Task.sleep(for: .milliseconds(250))

                guard !Task.isCancelled else { break }
                // Come back down
                let downTransform = Transform(
                    scale: originalScale,
                    rotation: originalOrientation,
                    translation: originalPosition
                )
                self.move(to: downTransform, relativeTo: self.parent, duration: 0.2)
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    /// Done: rise up (standing position).
    private func animateDone() {
        // Capture original position to avoid drift from prior animations.
        let originalPosition = self.position
        let standTransform = Transform(
            scale: self.scale,
            rotation: simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0)),
            translation: originalPosition + SIMD3<Float>(0, 0.12, 0)
        )
        move(to: standTransform, relativeTo: parent, duration: 0.6)
    }

    // MARK: - Cleanup

    /// Cancels any running animation loops.
    func cancelAnimations() {
        animationTask?.cancel()
        animationTask = nil
    }
}
