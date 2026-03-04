# Claude Workers — Mixed Reality Agent Visualizer

A macOS companion app + visionOS app that visualizes Claude Code agent sessions as 3D workers in mixed reality on Apple Vision Pro.

See @ClaudeWorkers/docs/PRD.md for full product requirements.
See @ClaudeWorkers/docs/SCRUM-PLAN.md for delivery phases and checkboxes.
See @ClaudeWorkers/docs/STATUS.md for current progress.

## Project Structure

```
ClaudeWorkers/
├── ClaudeWorkersShared/  # Shared Swift package (models, protocols)
├── CompanionApp/         # macOS 14+ menu bar app (HTTP relay, WebSocket, Bonjour)
├── VisionApp/            # visionOS 2.0+ mixed reality app (RealityKit, ARKit)
├── Scripts/              # Hook setup script
└── docs/                 # PRD, scrum plan, status
```

Three packages, one workspace. Shared depends on nothing. Both apps depend on Shared.

## Build Commands

```bash
# Shared package
cd ClaudeWorkers/ClaudeWorkersShared && swift build

# Companion app (macOS)
cd ClaudeWorkers/CompanionApp && swift build
cd ClaudeWorkers/CompanionApp && swift run

# Vision app — must use Xcode (visionOS SDK required)
xcodebuild -workspace ClaudeWorkers.xcworkspace -scheme VisionApp \
  -destination 'platform=visionOS Simulator,name=Apple Vision Pro' build

# Both via workspace
xcodebuild -workspace ClaudeWorkers.xcworkspace -scheme CompanionApp build
```

## Test Commands

```bash
# Test hook server
curl http://localhost:8099/health
curl -X POST http://localhost:8099/events -H "Content-Type: application/json" \
  -d '{"id":"test-1","sessionId":"s1","eventType":"PreToolUse","toolName":"Bash","timestamp":"2025-01-01T00:00:00Z"}'

# Test WebSocket
websocat ws://localhost:8099/stream

# Test Bonjour
dns-sd -B _claude-workers._tcp local.

# Configure Claude Code hooks
./ClaudeWorkers/Scripts/setup-hooks.sh
```

## Architecture Rules

- **MVVM everywhere.** ViewModels are `@Observable` (Observation framework), NEVER `ObservableObject`/`@Published`.
- **Swift concurrency only.** Use `async/await`, `Task`, `AsyncStream`. No Combine, no completion handlers.
- **Actor isolation over locks.** Prefer `@MainActor` on ViewModels and UI-facing classes. Use `actor` for concurrent data stores. NEVER use `@unchecked Sendable` without documenting why it's safe.
- **Single source of truth.** Event-to-state mapping lives in `ClaudeWorkersShared` (see `ToolCategory.agentState`). Both apps consume it. NEVER duplicate mapping logic.
- **Network.framework for server side.** CompanionApp uses `NWListener`/`NWConnection`. Vision app uses `URLSessionWebSocketTask` for client side.
- **No external dependencies.** Everything uses Apple frameworks only. SQLite via C API (`import SQLite3`), networking via Network.framework, UI via SwiftUI.

## Code Style

- 4-space indentation (Swift default)
- `MARK:` comments to organize sections: Properties, Lifecycle, Public API, Private
- Logger per file: `Logger(subsystem: "com.claudeworkers.<target>", category: "<ClassName>")`
  - CompanionApp subsystem: `com.claudeworkers.companion`
  - VisionApp subsystem: `com.claudeworkers.vision`
- Access control is explicit: `public` for shared models, `private` for internals
- Entity subclasses use factory pattern: `static func create() -> Self` (not raw `init`)
- Prefer `guard let` early return over nested `if let`

## Platform Gotchas

- **visionOS ARKit is NOT UIKit ARKit.** Uses `ARKitSession` with providers (`PlaneDetectionProvider`, `WorldTrackingProvider`), not `ARView` or `ARSession`.
- **RealityView attachments** are SwiftUI views placed in 3D space. Tags must be `Hashable`. We pre-compute string tags on `WorkerState` init to avoid allocations in the update closure.
- **`Entity` subclasses need `required init()`.** RealityKit mandates it. Use factory methods (`create()`) to build the full hierarchy. The bare `init()` leaves IUO properties nil — this is expected, never call it directly.
- **`ImmersiveSpace` must be declared in the `App` body**, not opened programmatically from arbitrary code. Use `@Environment(\.openImmersiveSpace)`.
- **WorldAnchor persistence** requires the World Sensing entitlement in Info.plist.
- **Companion app is a menu bar agent.** Set `LSUIElement = YES` in Info.plist so it doesn't appear in the Dock.

## Key Data Flow

```
Claude Code → HTTP hook POST → CompanionApp (port 8099) → SQLite + WebSocket broadcast → VisionApp → Worker animation
```

Hook events use `HookEvent` model. WebSocket messages use `WebSocketMessage` envelope. Both defined in `ClaudeWorkersShared`.

## File Conventions

- Models in `Models/`, ViewModels in `ViewModels/`, Views in `Views/`
- Entity subclasses in `Entities/` (VisionApp only)
- ARKit managers in `ARKit/` (VisionApp only)
- Networking in `Server/` (CompanionApp) or `Networking/` (VisionApp)
- One public type per file, file named after the type

## When Editing This Project

1. ALWAYS read the file before editing it.
2. ALWAYS check `ClaudeWorkersShared` models before adding new data fields — the field may already exist.
3. NEVER duplicate event-to-state mapping. Use `ToolCategory.agentState` and `HookEvent.toolCategory`.
4. NEVER create new `JSONEncoder()`/`JSONDecoder()` instances in hot paths. Cache them as properties.
5. NEVER use polling loops in the VisionApp. Drive updates reactively from state changes.
6. When adding a new `AgentState` case, update ALL switch statements (shared models, both apps, entity animations, monitor colors).
