# Claude Workers — Scrum Delivery Plan

> **Goal:** Get Claude Workers running locally on Apple Vision Pro + Mac, end-to-end.
> **Deployment target:** Local device install via Xcode (not App Store).
> **Current state:** 35 Swift source files (~6,000 LOC) across 3 packages, not yet compilable.

---

## Current Inventory

| Component | Files | Status |
|-----------|-------|--------|
| ClaudeWorkersShared | 7 files, 527 LOC | Written, needs compile validation |
| CompanionApp (macOS) | 10 files, 2,078 LOC | Written, needs Xcode project + compile fixes |
| VisionApp (visionOS) | 18 files, 3,397 LOC | Written, needs Xcode project + compile fixes |
| 3D Assets | 0 | Procedural placeholders in code |
| Audio Assets | 0 | Graceful fallback in code |
| Tests | 0 | None written |
| Xcode Projects | 0 | Only SPM Package.swift files exist |

### Environment
- macOS 15.5, Xcode 16.2
- Need: Apple Vision Pro on same WiFi as Mac
- Need: Apple Developer account (free is fine for local device deploy)

---

## Phase 1: Project Scaffolding & Build Infrastructure
**Sprint goal:** Both apps compile with zero errors in Xcode.

### 1.1 — Create Xcode workspace and projects
- [ ] Create `ClaudeWorkers.xcworkspace` at project root
- [ ] Create Xcode project for CompanionApp (macOS App target, menu bar)
  - [ ] Target: macOS 14.0+
  - [ ] Bundle ID: `com.claudeworkers.companion`
  - [ ] App category: Developer Tools
  - [ ] Set "Application is agent (UIElement)" = YES in Info.plist (menu bar only, no dock icon)
  - [ ] Link `ClaudeWorkersShared` as local Swift package dependency
  - [ ] Add `Network.framework` to linked frameworks
  - [ ] Add all source files from `CompanionApp/Sources/`
- [ ] Create Xcode project for VisionApp (visionOS App target)
  - [ ] Target: visionOS 2.0+
  - [ ] Bundle ID: `com.claudeworkers.vision`
  - [ ] Add `ClaudeWorkersShared` as local Swift package dependency
  - [ ] Add all source files from `VisionApp/Sources/`
  - [ ] Configure `Info.plist` capabilities:
    - [ ] `UIApplicationPreferredDefaultSceneSessionRole` → `UIWindowSceneSessionRoleImmersiveSpaceApplication`
    - [ ] Immersive Space usage description
    - [ ] World Sensing usage description (`NSWorldSensingUsageDescription`)
    - [ ] Hand Tracking usage description (for future gesture use)
  - [ ] Add `UIApplicationSupportsMultipleScenes = YES`
- [ ] Verify workspace builds both targets (even with errors — just verify structure)

### 1.2 — Compile the Shared package
- [ ] Open `ClaudeWorkersShared` in Xcode via the workspace
- [ ] Fix any Swift 6 strict concurrency errors
- [ ] Ensure `SIMD3<Float>` import works (needs `import simd` or `import Foundation`)
- [ ] Build for both macOS and visionOS destinations — zero errors
- [ ] Tag: **shared-compiles**

### 1.3 — Compile the Companion App
- [ ] Build CompanionApp target
- [ ] Fix import issues (ClaudeWorkersShared module resolution)
- [ ] Fix any `@Observable` / Observation framework issues (macOS 14+ required)
- [ ] Fix SQLite3 C API issues (`import SQLite3`)
- [ ] Fix Network.framework API usage (NWListener, NWConnection)
- [ ] Fix `@unchecked Sendable` warnings → convert to proper actor isolation:
  - [ ] `HTTPHookServer` → use a serial DispatchQueue for all handler mutations
  - [ ] `ClaudeFileWatcher` → use a lock for handler closures
  - [ ] `SessionManager` → add `@MainActor` annotation
- [ ] Resolve any remaining warnings
- [ ] Build succeeds with zero errors
- [ ] Tag: **companion-compiles**

### 1.4 — Compile the Vision App
- [ ] Build VisionApp target for visionOS simulator
- [ ] Fix import issues (ClaudeWorkersShared, RealityKit, ARKit)
- [ ] Fix visionOS-specific API issues:
  - [ ] `ARKitSession` / `PlaneDetectionProvider` usage
  - [ ] `WorldTrackingProvider` / `WorldAnchor` usage
  - [ ] `RealityView` with `attachments` API
  - [ ] `SpatialTapGesture` API
  - [ ] `ImmersiveSpace` scene declaration
- [ ] Fix `@unchecked Sendable` warnings:
  - [ ] `WebSocketClient` → convert to actor or add `@MainActor`
  - [ ] `BonjourDiscovery` → add `@MainActor`
  - [ ] `PlaneDetectionManager` → add `@MainActor`
  - [ ] `WorldAnchorManager` → add `@MainActor`
- [ ] Fix `Entity` subclass `required init()` issues (IUOs)
- [ ] Resolve all warnings
- [ ] Build succeeds with zero errors for visionOS simulator
- [ ] Tag: **vision-compiles**

### Phase 1 exit criteria
- [ ] `xcodebuild -workspace ClaudeWorkers.xcworkspace -scheme CompanionApp build` succeeds
- [ ] `xcodebuild -workspace ClaudeWorkers.xcworkspace -scheme VisionApp -destination 'platform=visionOS Simulator' build` succeeds

---

## Phase 2: Companion App — Run & Validate
**Sprint goal:** CompanionApp runs on Mac, receives hook events, serves WebSocket.

### 2.1 — Basic launch & menu bar
- [ ] Run CompanionApp on Mac
- [ ] Verify menu bar icon appears (cube.transparent SF Symbol)
- [ ] Verify menu opens showing "Claude Workers" header
- [ ] Verify server status shows as running (green dot)
- [ ] Verify "Quit" works cleanly

### 2.2 — HTTP hook server
- [ ] Verify server listens on port 8099: `curl http://localhost:8099/health`
- [ ] Send a test hook event via curl:
  ```bash
  curl -X POST http://localhost:8099/events \
    -H "Content-Type: application/json" \
    -d '{"id":"test-uuid","sessionId":"sess-1","eventType":"PreToolUse","toolName":"Bash","timestamp":"2025-01-01T00:00:00Z"}'
  ```
- [ ] Verify event appears in logs (Console.app, filter by "com.claudeworkers")
- [ ] Verify SQLite database created at `~/Library/Application Support/ClaudeWorkers/events.db`
- [ ] Query database: `sqlite3 ~/Library/Application\ Support/ClaudeWorkers/events.db "SELECT * FROM events;"`
- [ ] Verify session appears in menu bar session list

### 2.3 — WebSocket server
- [ ] Install websocat: `brew install websocat`
- [ ] Connect: `websocat ws://localhost:8099/stream`
- [ ] Verify connection is accepted (no error)
- [ ] Send a hook event via curl (from 2.2) and verify it appears on the WebSocket stream
- [ ] Send `{"type":"requestSessionList"}` on WebSocket, verify response
- [ ] Verify client count updates in menu bar UI

### 2.4 — Bonjour advertising
- [ ] Verify service is advertised: `dns-sd -B _claude-workers._tcp local.`
- [ ] Verify service resolves with correct port

### 2.5 — Claude Code hooks integration
- [ ] Click "Configure Hooks" in menu bar
- [ ] Verify `~/.claude/settings.json` now contains hooks for all event types
- [ ] Run a real Claude Code session: `claude "say hello"`
- [ ] Verify events appear in companion app logs
- [ ] Verify session appears in menu bar with correct state transitions
- [ ] Click "Remove Hooks" — verify hooks are cleaned from settings.json

### 2.6 — File watcher
- [ ] Create a test team config: `mkdir -p ~/.claude/teams/test && echo '{"members":[{"name":"lead","agentId":"a1","agentType":"general"}]}' > ~/.claude/teams/test/config.json`
- [ ] Verify companion detects team and broadcasts TeamInfo on WebSocket
- [ ] Clean up test data

### Phase 2 exit criteria
- [ ] CompanionApp is a stable menu bar app
- [ ] HTTP hook server receives and stores events
- [ ] WebSocket broadcasts events to connected clients
- [ ] Bonjour advertises on local network
- [ ] Real Claude Code sessions produce live events

---

## Phase 3: Vision App — Simulator Validation
**Sprint goal:** VisionApp runs in visionOS Simulator with mocked data.

### 3.1 — Basic launch
- [ ] Run VisionApp in visionOS Simulator (Xcode → visionOS Simulator destination)
- [ ] Verify main window appears with "Claude Workers" title
- [ ] Verify connection status shows "Not connected" (no companion running)
- [ ] Verify "Enter Immersive Space" button is visible

### 3.2 — Immersive space (no network)
- [ ] Tap "Enter Immersive Space"
- [ ] Verify immersive space opens in mixed mode
- [ ] Verify RealityView initializes (check logs)
- [ ] Note: Plane detection won't work in simulator — that's expected
- [ ] Verify no crashes on immersive space open/close

### 3.3 — Mock data testing
- [ ] Add a debug button to ContentView that injects fake sessions into WorkerManager
- [ ] Place a worker manually (add a "Place Test Worker" debug button that calls `placeWorker(at:)` with a hardcoded position)
- [ ] Verify WorkerStation entity appears (desk box + monitor box + character capsule)
- [ ] Verify terminal view attachment renders (dark background, monospace text)
- [ ] Verify status badge attachment renders (colored capsule)
- [ ] Assign a mock session to the worker
- [ ] Cycle through AgentState values and verify:
  - [ ] Character animations play (typing oscillation, reading lean, etc.)
  - [ ] Monitor screen color changes
  - [ ] Status badge text and color update
  - [ ] Terminal text updates

### 3.4 — Network connection (Simulator → Mac)
- [ ] Start CompanionApp on Mac
- [ ] Run VisionApp in Simulator
- [ ] Tap "Discover Companion"
- [ ] Verify Bonjour discovery finds the Mac (check logs)
- [ ] Verify WebSocket connects (status changes to "Connected")
- [ ] Run a Claude Code session on Mac
- [ ] Verify sessions appear in VisionApp session list
- [ ] Assign a session to a placed worker
- [ ] Verify live terminal content updates on the virtual monitor
- [ ] Verify character animation changes with tool use

### Phase 3 exit criteria
- [ ] VisionApp runs in simulator without crashes
- [ ] 3D entities render correctly (desk, monitor, character)
- [ ] SwiftUI attachments (terminal, badge) render on entities
- [ ] Network connection to CompanionApp works
- [ ] Live session data flows end-to-end (Claude Code → Companion → Vision)

---

## Phase 4: Device Deployment — Vision Pro
**Sprint goal:** App runs on physical Apple Vision Pro with real mixed reality.

### 4.1 — Provisioning & signing
- [ ] Ensure Apple Developer account is set in Xcode (free or paid)
- [ ] Add Apple Vision Pro device to Xcode:
  - [ ] Connect Vision Pro and Mac to same WiFi
  - [ ] On Vision Pro: Settings → General → Remote Devices → enable
  - [ ] In Xcode: Window → Devices and Simulators → pair Vision Pro
- [ ] Create development provisioning profile for VisionApp
- [ ] Set signing team in both targets
- [ ] Set "Automatically manage signing" ON for both targets

### 4.2 — Build for device
- [ ] Select Vision Pro as build destination in Xcode
- [ ] Build VisionApp for device (ARM64)
- [ ] Fix any device-only compilation issues
- [ ] Fix any entitlement issues (World Sensing requires device)
- [ ] Deploy to Vision Pro via Xcode

### 4.3 — Real mixed reality testing
- [ ] Launch app on Vision Pro
- [ ] Verify main window appears in your space
- [ ] Connect to CompanionApp running on Mac
- [ ] Enter immersive space
- [ ] Verify passthrough (mixed reality) mode is active
- [ ] Verify plane detection works:
  - [ ] Look at your desk — does it detect horizontal surfaces?
  - [ ] Look at the floor — detected?
- [ ] Tap on a detected surface to place a worker
- [ ] Verify worker station materializes:
  - [ ] Desk appears surface-anchored
  - [ ] Monitor sits on desk
  - [ ] Character sits behind desk
  - [ ] Proportions feel right (desk ~1.2m wide)
- [ ] Assign a Claude Code session to the worker
- [ ] Verify live terminal content on the virtual monitor
- [ ] Verify character animates with tool use
- [ ] Walk around the worker — verify it stays anchored in place
- [ ] Place 2-3 more workers at different locations
- [ ] Verify all workers animate independently

### 4.4 — Persistence
- [ ] Close the VisionApp
- [ ] Reopen it
- [ ] Verify workers reappear at their saved positions (WorldAnchor)
- [ ] Verify session assignments persist

### 4.5 — Companion App deployment
- [ ] Build CompanionApp for release (Archive → Export)
- [ ] Or: `swift build -c release` from CompanionApp directory
- [ ] Copy to /Applications or keep in build output
- [ ] Verify it launches on login if desired (add to Login Items)

### Phase 4 exit criteria
- [ ] Both apps run on real hardware
- [ ] Mixed reality plane detection works
- [ ] Workers anchor to real surfaces
- [ ] Live Claude Code sessions drive worker animations
- [ ] Multi-worker placement works
- [ ] Positions persist across launches

---

## Phase 5: Polish & Quality
**Sprint goal:** Production-quality local experience.

### 5.1 — Visual polish
- [ ] Tune procedural character proportions (head size, body proportions, seated position)
- [ ] Tune desk/monitor/character spacing so it looks natural
- [ ] Adjust monitor screen glow intensity
- [ ] Adjust status badge size and readability at various distances
- [ ] Tune terminal font size for readability on the virtual monitor
- [ ] Add subtle shadow/ground plane indicator under each desk

### 5.2 — Animation tuning
- [ ] Tune typing animation speed and amplitude
- [ ] Tune reading lean angle
- [ ] Tune celebration bounce height
- [ ] Tune error shake intensity
- [ ] Ensure all state transitions feel smooth (no jarring jumps)
- [ ] Test rapid state transitions (quick tool succession)

### 5.3 — Reliability
- [ ] Handle companion app disconnect gracefully (show "Reconnecting..." in Vision)
- [ ] Handle Vision Pro leaving WiFi range
- [ ] Handle companion app quit/restart while Vision is connected
- [ ] Handle many rapid events without lag (test with a busy Claude Code team)
- [ ] Memory profile: ensure no leaks with workers placed for extended periods
- [ ] Test with 5+ simultaneous workers

### 5.4 — Audio (optional for MVP)
- [ ] Source or create a subtle keyboard typing loop sound (~2 seconds, loopable)
- [ ] Add `typing_keyboard.wav` (or .mp3/.caf) to VisionApp bundle
- [ ] Test spatial audio: walk toward a typing worker, verify sound gets louder
- [ ] Tune volume levels (should be ambient, not distracting)

### 5.5 — Error handling
- [ ] Show alert when Bonjour discovery finds nothing after timeout
- [ ] Show alert when WebSocket fails to connect
- [ ] Handle hook event JSON decode failures gracefully (log, don't crash)
- [ ] Handle SQLite write failures gracefully

### Phase 5 exit criteria
- [ ] App feels polished and responsive
- [ ] All animations are smooth
- [ ] Network disconnects are handled gracefully
- [ ] No memory leaks or crashes after extended use

---

## Phase 6: 3D Asset Upgrade (P1 — Optional Enhancement)
**Sprint goal:** Replace procedural placeholders with real character models.

### 6.1 — Character models
- [ ] Go to [Mixamo](https://www.mixamo.com/) and download a rigged character (FBX)
- [ ] Download animations for that character:
  - [ ] Sitting Idle
  - [ ] Typing (seated)
  - [ ] Reading/leaning forward
  - [ ] Hand raise
  - [ ] Celebration/fist pump
  - [ ] Standing up
  - [ ] Head scratch (frustrated)
- [ ] Import into Blender:
  - [ ] Apply animations to character
  - [ ] Export as glTF/USDZ
- [ ] Or use Reality Converter (Xcode tool) to convert FBX → USDZ directly
- [ ] Add USDZ files to VisionApp bundle
- [ ] Update `CharacterEntity` to load USDZ instead of procedural geometry
- [ ] Wire animations via `AnimationLibraryComponent`

### 6.2 — Furniture models
- [ ] Create or download a simple desk model (USDZ)
- [ ] Create or download a monitor model (USDZ)
- [ ] Create or download an office chair model (USDZ)
- [ ] Update `WorkerStation` to load these models instead of procedural boxes
- [ ] Adjust positioning to match model dimensions

### 6.3 — Multiple character variants
- [ ] Download 3-5 different Mixamo characters
- [ ] Process each through the pipeline
- [ ] Map `CharacterModel` enum cases to actual USDZ files
- [ ] Allow user to choose character variant per worker

### Phase 6 exit criteria
- [ ] At least one real USDZ character with animations replaces the placeholder
- [ ] Character animations play smoothly on state changes
- [ ] Desk and monitor models look realistic

---

## Phase 7: Team Features (P1 — Optional Enhancement)
**Sprint goal:** Auto-detect Claude Code teams and visualize them.

### 7.1 — Team auto-detection
- [ ] Verify `ClaudeFileWatcher` detects team config changes
- [ ] When a team is detected, auto-create workers for each team member
- [ ] Place team members in a cluster layout (semicircle or row)
- [ ] Team lead gets a slightly larger desk or distinct character

### 7.2 — Task board
- [ ] Create a floating whiteboard Entity
- [ ] Render team tasks (from `~/.claude/tasks/`) on the whiteboard
- [ ] Show task status (pending/in_progress/completed) with colored indicators
- [ ] Update in real-time as tasks change

### 7.3 — Team coordination visualization
- [ ] Draw subtle connection lines between team lead and subagents
- [ ] Show message passing animations when agents communicate
- [ ] Highlight the active speaker in the team

### Phase 7 exit criteria
- [ ] Running a Claude Code team auto-places all agents
- [ ] Task board shows team progress
- [ ] Team relationships are visually clear

---

## Quick Reference: Key Commands

```bash
# Build companion app (command line)
cd ClaudeWorkers/CompanionApp
swift build

# Run companion app
swift run

# Test hook endpoint
curl http://localhost:8099/health
curl -X POST http://localhost:8099/events -H "Content-Type: application/json" \
  -d '{"id":"00000000-0000-0000-0000-000000000001","sessionId":"test-1","eventType":"PreToolUse","toolName":"Bash","timestamp":"2025-01-01T00:00:00Z"}'

# Test WebSocket
websocat ws://localhost:8099/stream

# Check Bonjour
dns-sd -B _claude-workers._tcp local.

# Configure hooks
./Scripts/setup-hooks.sh

# Remove hooks
./Scripts/setup-hooks.sh --remove

# Check hooks are configured
cat ~/.claude/settings.json | python3 -m json.tool

# View SQLite events
sqlite3 ~/Library/Application\ Support/ClaudeWorkers/events.db "SELECT * FROM sessions;"
```

---

## Effort Estimates

| Phase | Effort | Depends On |
|-------|--------|------------|
| Phase 1: Scaffolding & Build | 1-2 days | Nothing |
| Phase 2: Companion Validation | 0.5-1 day | Phase 1 |
| Phase 3: Simulator Validation | 1-2 days | Phase 1 |
| Phase 4: Device Deployment | 0.5-1 day | Phase 2 + 3 |
| Phase 5: Polish | 1-2 days | Phase 4 |
| Phase 6: 3D Assets | 2-3 days | Phase 4 |
| Phase 7: Team Features | 2-3 days | Phase 4 |

**Minimum to "it works on Vision Pro":** Phases 1-4 (~3-5 days)
**Polished local experience:** Phases 1-5 (~4-7 days)
**Full featured:** Phases 1-7 (~8-14 days)

---

## Definition of Done

The project is **done** when:
1. CompanionApp runs as a macOS menu bar app on your Mac
2. VisionApp runs on your Apple Vision Pro
3. Starting Claude Code sessions creates live events
4. Placing workers in your room and assigning sessions works
5. Virtual monitors show real terminal content
6. Characters animate based on what the agent is doing
7. Multiple workers function independently
8. Positions persist across app launches
