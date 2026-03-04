---
paths:
  - "ClaudeWorkers/VisionApp/**/*.swift"
---

# visionOS Development Rules

## RealityKit

- Entity hierarchies are built via factory methods (`static func create()`), not `init()`.
- `required init()` on Entity subclasses exists only for RealityKit compliance — it leaves IUO properties nil. NEVER call it directly.
- Materials are expensive to create. Cache them or guard with state checks to avoid re-creating on every update.
- The `RealityView` `update:` closure runs frequently. NEVER allocate strings, create materials, or do heavy work inside it. Pre-compute values on the model.
- Use `InputTargetComponent` + `CollisionComponent` on entities that need gesture interaction.

## ARKit (visionOS)

- Use `ARKitSession` with `PlaneDetectionProvider` and `WorldTrackingProvider`. These are visionOS-specific APIs, NOT the UIKit ARKit APIs.
- Run plane detection and world tracking on a SINGLE `ARKitSession` when possible. Multiple sessions waste resources and may prompt for permissions twice.
- `PlaneAnchor` updates come via async sequences. Process them on background tasks, dispatch UI updates to `@MainActor`.
- `WorldAnchor` persistence requires the `NSWorldSensingUsageDescription` key in Info.plist.

## SwiftUI in Spatial

- `ImmersiveSpace` must be declared in the `@main App` body as a `Scene`.
- Open/dismiss via `@Environment(\.openImmersiveSpace)` and `@Environment(\.dismissImmersiveSpace)`.
- RealityView `attachments` are SwiftUI views projected into 3D space. Tags must be stable `Hashable` values — pre-compute them, don't create strings in the update closure.
- `.scaleEffect(0.001)` converts SwiftUI points to meters for attachment sizing.
- `SpatialTapGesture().targetedToAnyEntity()` fires on ANY entity. Filter by checking the tapped entity's parent hierarchy to distinguish placement taps from interaction taps.

## Performance

- Target 90fps. Avoid frame drops by keeping the RealityView update closure fast.
- Don't poll. Drive audio, animations, and state changes reactively from event handlers.
- Use `move(to:relativeTo:duration:)` for smooth entity animations. Capture base transforms before animation loops to prevent drift.
- Limit terminal view to ~50 visible lines. Pre-compute line colors when lines are added, not on render.
