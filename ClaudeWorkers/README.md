# Claude Workers — Mixed Reality Agent Visualizer

Place life-size 3D AI workers in your real room using Apple Vision Pro. Each worker sits at a virtual desk with a monitor showing the live terminal output of a real Claude Code session running on your Mac.

## Architecture

```
Mac (Claude Code + Companion App)  ←→  Apple Vision Pro (visionOS App)
         HTTP hooks → SQLite             Bonjour discovery → WebSocket
         WebSocket server                ARKit plane detection
         Bonjour advertising             RealityKit 3D workers
```

### Three packages:

| Package | Platform | Description |
|---------|----------|-------------|
| `ClaudeWorkersShared` | macOS 14+ / visionOS 2.0+ | Shared models, protocols, constants |
| `CompanionApp` | macOS 14+ | Menu bar app: HTTP hook relay, WebSocket server, Bonjour, SQLite |
| `VisionApp` | visionOS 2.0+ | Mixed reality app: 3D workers, plane detection, terminal display |

## Setup

### 1. Configure Claude Code Hooks

Run the setup script (or the companion app does this automatically on first launch):

```bash
./Scripts/setup-hooks.sh
```

This adds hooks to `~/.claude/settings.json` that POST events to `localhost:8099`.

### 2. Build the macOS Companion App

```bash
cd CompanionApp
swift build
swift run
```

The menu bar app starts listening on port 8099 and advertises via Bonjour.

### 3. Build the visionOS App

Open `VisionApp/` in Xcode (requires Xcode 16+ with visionOS 2.0 SDK).

The visionOS package depends on `ClaudeWorkersShared` via local path. When creating the Xcode project:
1. Create a new visionOS App project
2. Add the `VisionApp` and `ClaudeWorkersShared` packages as local dependencies
3. Enable the `Immersive Space` and `World Sensing` capabilities in Info.plist

### 4. Run

1. Start the companion app on your Mac
2. Run some Claude Code sessions
3. Open the visionOS app on your Vision Pro
4. The app discovers the Mac via Bonjour automatically
5. Enter the immersive space and tap on surfaces to place workers
6. Assign Claude Code sessions to each worker

## Project Structure

```
ClaudeWorkers/
├── ClaudeWorkersShared/          # Shared Swift package
│   ├── Package.swift
│   └── Sources/ClaudeWorkersShared/
│       ├── Models/
│       │   ├── HookEvent.swift         # Claude Code hook event types
│       │   ├── AgentState.swift        # Worker animation states
│       │   ├── SessionInfo.swift       # Session metadata
│       │   ├── WebSocketMessage.swift  # WebSocket protocol messages
│       │   └── WorkerConfiguration.swift # Worker placement config
│       └── Protocols/
│           └── EventStreamProtocol.swift
├── CompanionApp/                 # macOS menu bar app
│   ├── Package.swift
│   └── Sources/
│       ├── App/                  # Entry point + AppDelegate
│       ├── Server/               # HTTP + WebSocket + Bonjour
│       ├── Storage/              # SQLite persistence
│       ├── Hooks/                # Claude Code hooks configurator
│       ├── FileWatcher/          # Teams/tasks filesystem watcher
│       ├── ViewModels/           # SessionManager coordinator
│       └── Views/                # Menu bar SwiftUI views
├── VisionApp/                    # visionOS app
│   ├── Package.swift
│   └── Sources/
│       ├── App/                  # Entry point + ContentView
│       ├── Immersive/            # ImmersiveSpace + RealityView
│       ├── ARKit/                # Plane detection + WorldAnchors
│       ├── Entities/             # WorkerStation, Character, Monitor
│       ├── Animation/            # State machine (future)
│       ├── Networking/           # Bonjour discovery + WebSocket client
│       ├── ViewModels/           # WorkerManager coordinator
│       ├── Views/                # Session picker, terminal, badges
│       └── Audio/                # Spatial audio for typing sounds
└── Scripts/
    └── setup-hooks.sh            # Hook configuration script
```

## Data Flow

```
Claude Code runs a tool (e.g., Bash)
  → PostToolUse hook fires
  → HTTP POST to localhost:8099/events
  → Companion app stores in SQLite, broadcasts on WebSocket
  → Vision Pro receives event via WebSocket
  → WorkerManager maps session_id to placed worker
  → Worker character animation transitions to "typing"
  → Status badge updates to "Running: npm test"
  → Terminal view updates with output
```

## Event → Animation Mapping

| Hook Event / Tool | Character State | Visual |
|---|---|---|
| `SessionStart` | `.starting` | Walk to desk |
| `Read`, `Grep`, `Glob` | `.reading` | Lean forward |
| `Bash`, `Write`, `Edit` | `.typing` | Active typing motion |
| `WebSearch`, `WebFetch` | `.searching` | Looking around |
| `Agent`, `SendMessage` | `.delegating` | Pointing gesture |
| `Stop` | `.idle` | Relaxed lean back |
| Permission needed | `.waitingApproval` | Hand raised (pulsing) |
| Tool failure | `.error` | Shake/tilt |
| `SessionEnd` | `.done` | Stand up |
| `TaskCompleted` | `.celebrating` | Bounce |

## Requirements

- macOS 14+ (Companion App)
- visionOS 2.0+ (Vision App)
- Xcode 16+ (for building)
- Swift 6.0+
- Apple Vision Pro (for mixed reality)
- Both devices on the same local network (for Bonjour/WebSocket)

## Future Work (P1/P2)

- Real Mixamo USDZ character models (currently procedural placeholders)
- ScreenCaptureKit pixel streaming for terminal windows
- Agent team auto-layout from `~/.claude/teams/` configs
- Spatial audio typing sounds
- Drag-to-reposition workers
- Floating task board entity
- Character personality idle behaviors
- SharePlay multi-user support
