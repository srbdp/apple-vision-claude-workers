# PRD: Claude Workers — Mixed Reality Agent Visualizer for Apple Vision Pro

## Context

A growing ecosystem of 12+ projects (Claude Office Visualizer, Pixel Agents, Tide Commander, AI Agent Session Center, etc.) proves massive developer demand for visualizing Claude Code agents as characters. All are 2D web-based. **None exist in spatial computing.** This is the first mixed-reality app that places life-size 3D AI workers in your real physical environment, each sitting at a virtual desk with a monitor showing their actual terminal session from your Mac.

---

## 1. Vision & Problem Statement

### Problem
When running multiple Claude Code agents (especially agent teams), developers lose track of what each agent is doing. Terminal output scrolls by, agents go idle without notice, and there's no spatial or intuitive way to monitor parallel work. Existing visualizers are trapped in flat browser tabs.

### Vision
**Claude Workers** places 3D humanoid characters in your real room using Apple Vision Pro's mixed reality. Each worker sits at a virtual desk with a monitor showing the live terminal output of a real Claude Code session running on your Mac. You walk around your office and see your AI team working — typing when coding, reading when searching, waving when they need your attention.

### Target User
Developers using Claude Code CLI who own an Apple Vision Pro and run multiple agent sessions or agent teams.

---

## 2. Core Experience

### The "Worker" Entity
Each worker is a self-contained unit consisting of:
- **A 3D humanoid character** — seated at a desk, with idle/typing/reading/waving/done animations
- **A virtual desk** — surface-anchored to a real-world plane (table, floor, countertop)
- **A virtual monitor** — displays the live terminal content from a specific Claude Code session
- **A status indicator** — floating badge showing agent state (working, idle, waiting for approval, error, done)

### Placing Workers
1. User opens the app and enters mixed reality (passthrough + virtual objects)
2. The app detects horizontal surfaces (desks, floors, tables) via ARKit PlaneDetection
3. User taps a surface to place a new worker — a desk materializes with a character sitting at it
4. User assigns a running Claude Code session to that worker (from a list of active sessions discovered via the Mac companion app)
5. The virtual monitor begins streaming that session's terminal content

### Multiple Workers
- Place as many workers as you want, anywhere in your room
- Each worker is independently assigned to a different Claude Code session
- Workers can be on desks, on the floor, on a coffee table — wherever there's a detected surface
- Workers persist their positions across app sessions via WorldAnchor

---

## 3. Feature Requirements

### P0 — Must Have (MVP)

| Feature | Description |
|---|---|
| **Mixed reality placement** | Place workers on detected horizontal surfaces (`.table`, `.floor`) using ARKit PlaneDetection + RealityKit AnchorEntity |
| **3D character with animations** | Humanoid character (Mixamo-sourced USDZ) with states: idle, typing, reading, waiting, done, error. Animations blend smoothly via RealityKit AnimationLibraryComponent |
| **Virtual desk + monitor** | Desk model anchored to surface, monitor model as child entity displaying terminal content |
| **Live terminal content display** | Virtual monitor shows real-time terminal text from the assigned Claude Code session. Text rendered via SwiftUI attachment on a RealityKit entity |
| **Mac companion app** | macOS menu bar app that: (1) runs a local relay server receiving Claude Code hook events, (2) advertises via Bonjour for Vision Pro discovery, (3) streams session data over WebSocket |
| **Claude Code hooks integration** | Auto-configures `~/.claude/settings.json` with HTTP hooks for all relevant events (SessionStart, SessionEnd, PreToolUse, PostToolUse, Stop, SubagentStart, SubagentStop, TeammateIdle, TaskCompleted) |
| **Session discovery & assignment** | Vision Pro app discovers Mac companion via Bonjour (NWBrowser), connects via WebSocket, shows list of active Claude Code sessions, allows assigning sessions to placed workers |
| **Agent state visualization** | Character animation changes based on hook events: Bash/Write/Edit = typing, Read/Grep/Glob = reading, Stop = idle, waiting for permission = waving/hand-raise, error = slump |
| **Status badge** | Floating label above each worker showing: agent name, current tool being used, and task description (if in a team) |

### P1 — Should Have

| Feature | Description |
|---|---|
| **Agent team auto-layout** | When a Claude Code team is detected (via `~/.claude/teams/` config), automatically place all team members in a cluster with the lead at a larger desk |
| **Pixel-stream monitor mode** | Option to show actual terminal window pixels (via ScreenCaptureKit on Mac + DrawableQueue on visionOS) instead of text rendering, for full visual fidelity |
| **Character variety** | 5-8 different character models (different body types, outfits, accessories) — auto-assigned or user-chosen per worker |
| **Spatial audio** | Subtle keyboard typing sounds from workers who are actively coding, positional audio that gets louder as you approach |
| **Drag to reposition** | Grab a worker's desk and drag it to a new location on any detected surface |
| **Task board** | A shared floating whiteboard entity showing the team's task list (from `~/.claude/tasks/`) with status indicators |

### P2 — Nice to Have

| Feature | Description |
|---|---|
| **Worker personalities** | Characters have idle behaviors — stretching, drinking coffee, looking around — based on how long they've been working |
| **Progress visualization** | A "progress bar" or particle effect emanating from the monitor showing tokens used / context window remaining |
| **Notification tap-through** | Tap a worker who's waving (needs approval) to jump to that terminal session on your Mac |
| **Hand interaction** | Pinch a worker to see a detail card with full session info, token usage, tools called |
| **Custom character upload** | Import your own USDZ characters via ReadyPlayerMe or custom Blender exports |
| **Multi-user** | SharePlay support so multiple Vision Pro users can see the same workers |

---

## 4. Technical Architecture

### System Overview

```
┌──────────────────────────────────────────────────────────┐
│                     macOS (Mac)                           │
│                                                           │
│  ┌──────────────┐   HTTP hooks    ┌───────────────────┐  │
│  │ Claude Code   │ ─────────────▶ │  Companion App    │  │
│  │ Session 1     │                │  (menu bar)       │  │
│  └──────────────┘                 │                   │  │
│  ┌──────────────┐   HTTP hooks    │  - HTTP :8099     │  │
│  │ Claude Code   │ ─────────────▶ │  - WebSocket      │  │
│  │ Session 2     │                │  - Bonjour advert │  │
│  └──────────────┘                 │  - SQLite store   │  │
│  ┌──────────────┐   HTTP hooks    │  - ScreenCapture  │  │
│  │ Claude Code   │ ─────────────▶ │    (optional)     │  │
│  │ Session N     │                └───────────────────┘  │
│  └──────────────┘                         │              │
│                                    Bonjour│ + WebSocket  │
│  ┌──────────────────────────┐             │              │
│  │ ~/.claude/                │             │              │
│  │  settings.json (hooks)    │             │              │
│  │  teams/{name}/config.json │             │              │
│  │  tasks/{name}/*.json      │             │              │
│  │  projects/{path}/*.jsonl  │             │              │
│  └──────────────────────────┘             │              │
└───────────────────────────────────────────╬──────────────┘
                                            ║ Local WiFi
                                 ┌──────────▼───────────┐
                                 │   Apple Vision Pro   │
                                 │                      │
                                 │  ImmersiveSpace      │
                                 │  (.mixed mode)       │
                                 │                      │
                                 │  ┌─────────────────┐ │
                                 │  │ ARKit            │ │
                                 │  │ PlaneDetection   │ │
                                 │  │ WorldAnchors     │ │
                                 │  └─────────────────┘ │
                                 │  ┌─────────────────┐ │
                                 │  │ RealityKit       │ │
                                 │  │ Characters (USDZ)│ │
                                 │  │ Desks + Monitors │ │
                                 │  │ Animations       │ │
                                 │  └─────────────────┘ │
                                 │  ┌─────────────────┐ │
                                 │  │ SwiftUI          │ │
                                 │  │ Terminal text    │ │
                                 │  │ Status badges    │ │
                                 │  │ Session picker   │ │
                                 │  └─────────────────┘ │
                                 └──────────────────────┘
```

### Component Breakdown

#### A. macOS Companion App (Swift, menu bar app)

**Responsibilities:**
1. Auto-configure Claude Code hooks in `~/.claude/settings.json` on first launch
2. Run HTTP server on port 8099 receiving hook event POSTs from Claude Code
3. Store events in SQLite (WAL mode) indexed by `session_id` and `agent_id`
4. Watch `~/.claude/teams/` and `~/.claude/tasks/` for team state changes (FSEvents)
5. Watch `~/.claude/projects/` for JSONL transcript files as backup data source
6. Advertise `_claude-workers._tcp` service via Bonjour/NWListener
7. Accept WebSocket connections from Vision Pro, stream events in real-time
8. Optionally: capture specific terminal windows via ScreenCaptureKit and stream pixel data

**Key APIs:**
- `NWListener` (Network.framework) — HTTP + WebSocket server + Bonjour
- `FSEvents` — filesystem monitoring for team/task/transcript changes
- `SCStream` (ScreenCaptureKit) — terminal window pixel capture
- `SQLite` — event persistence

#### B. visionOS App (Swift, SwiftUI + RealityKit)

**Responsibilities:**
1. Present an `ImmersiveSpace` in `.mixed` immersion style
2. Run ARKit `PlaneDetectionProvider` to detect horizontal surfaces
3. Allow user to tap surfaces to place worker entities
4. Discover Mac companion via Bonjour (`NWBrowser` for `_claude-workers._tcp`)
5. Connect via `URLSessionWebSocketTask`, receive real-time event stream
6. Render 3D characters with state-driven animations
7. Render terminal content on virtual monitors via SwiftUI `attachments` in `RealityView`
8. Persist worker positions via `WorldAnchor`

**Key APIs:**
- `RealityKit` — 3D rendering, Entity/Component system, animations
- `ARKit` (visionOS) — PlaneDetectionProvider, WorldAnchor
- `SwiftUI` — ImmersiveSpace, RealityView, attachments
- `NWBrowser` (Network.framework) — Bonjour service discovery
- `URLSessionWebSocketTask` — WebSocket client

### Data Flow: Hook Event → Character Animation

```
Claude Code runs `Bash` tool
  → PostToolUse hook fires with tool_name="Bash"
  → HTTP POST to localhost:8099/events
  → Companion stores in SQLite, broadcasts on WebSocket
  → Vision Pro receives {"tool_name": "Bash", "session_id": "abc"}
  → App maps session_id to placed worker entity
  → Worker's animation state transitions to "typing"
  → RealityKit blends from idle→typing animation
  → Status badge updates to "Running: npm test"
```

### Event-to-Animation Mapping

| Hook Event / Tool | Character Animation | Status Text |
|---|---|---|
| `SessionStart` | Walk to desk, sit down | "Starting session" |
| `Read`, `Grep`, `Glob` | Leaning forward, reading pose | "Reading {filename}" |
| `Bash`, `Write`, `Edit` | Active typing | "Writing code" / "Running {cmd}" |
| `WebSearch`, `WebFetch` | Looking up/around | "Searching web" |
| `Agent` (spawning subagent) | Pointing/delegating gesture | "Delegating task" |
| `Stop` (idle) | Leaning back, relaxed | "Thinking..." |
| Permission needed | Hand raised / waving | "Needs approval!" |
| `PostToolUseFailure` | Frustrated gesture / head scratch | "Error encountered" |
| `SessionEnd` | Stand up, walk away | "Done" |
| `TaskCompleted` | Celebratory gesture | "Task complete!" |
| No activity > 30s | Idle fidgets (stretch, coffee) | "Idle" |

---

## 5. 3D Asset Pipeline

### Character Models
- **Source:** Adobe Mixamo (free rigged humanoid characters with animation library)
- **Pipeline:** Mixamo FBX → Blender (cleanup, retarget) → glTF export → Reality Converter → USDZ
- **Required animations per character:**
  - Idle (seated)
  - Typing (seated at desk)
  - Reading/leaning forward
  - Hand raise / wave
  - Celebration / fist pump
  - Stand up / sit down
  - Frustrated head scratch
  - Idle fidgets (stretch, drink coffee, look around)

### Environment Models
- **Desk:** Simple modern desk, ~1.2m wide × 0.6m deep × 0.75m tall
- **Monitor:** 24" monitor on desk, screen area is a flat plane for content projection
- **Chair:** Simple office chair (character sits on it)
- All authored in Reality Composer Pro as a prefab "WorkerStation" entity hierarchy

### Model Hierarchy
```
WorkerStation (AnchorEntity on horizontal plane)
  ├── Desk (ModelEntity, static mesh)
  ├── Chair (ModelEntity, static mesh)
  ├── Monitor (ModelEntity)
  │     └── ScreenContent (SwiftUI attachment — terminal text or pixel stream)
  ├── Character (Entity with skeleton)
  │     └── AnimationLibraryComponent
  └── StatusBadge (SwiftUI attachment — floating above character)
```

---

## 6. Key Files & Technologies

| Component | Technology | Notes |
|---|---|---|
| visionOS app | Swift, SwiftUI, RealityKit, ARKit | Xcode 16+, visionOS 2.0+ target |
| macOS companion | Swift, AppKit (menu bar), Network.framework | macOS 14+ target |
| Hook relay server | Built into companion app via NWListener | HTTP + WebSocket on port 8099 |
| 3D models | USDZ format, authored in Reality Composer Pro | Mixamo → Blender → USDZ pipeline |
| Event storage | SQLite (WAL mode) | Indexed by session_id, agent_id, timestamp |
| Service discovery | Bonjour / mDNS | Service type: `_claude-workers._tcp` |
| Terminal content | WebSocket text stream (P0) or ScreenCaptureKit pixels (P1) | Text-first for simplicity |

---

## 7. Prior Art & Differentiation

### Existing Claude Code Visualizer Ecosystem (12+ projects)

| Project | Repo | Medium | Metaphor |
|---|---|---|---|
| **Claude Office Visualizer** | [paulrobello/claude-office](https://github.com/paulrobello/claude-office) | Web (PixiJS 2D) | Pixel art corporate office with boss + employees |
| **Pixel Agents** | [pablodelucca/pixel-agents](https://github.com/pablodelucca/pixel-agents) | VS Code extension (Canvas 2D) | Pixel art office, characters type/read/wave |
| **AI Agent Session Center** | [coding-by-feng/ai-agent-session-center](https://github.com/coding-by-feng/ai-agent-session-center) | Web (Three.js 3D) | 3D cyberdrome with animated robots |
| **Tide Commander** | [deivid11/tide-commander](https://github.com/deivid11/tide-commander) | Web (Three.js 3D) | RTS battlefield, actually spawns agents |
| **Claude Quest** | [Michaelliv/claude-quest](https://github.com/Michaelliv/claude-quest) | Desktop (Raylib) | RPG side-scroller with biomes |
| **Claude Dungeon** | [thousandsky2024/claude-pixel-agent-web](https://github.com/thousandsky2024/claude-pixel-agent-web) | Web (Canvas 2D) | Dungeon crawler with knight heroes |
| **Claw Empire** | [GreenSheep01201/claw-empire](https://github.com/GreenSheep01201/claw-empire) | Web (PixiJS 2D) | Corporate org structure, CEO simulator |
| **Inference Inc.** | [pknull/ccworkspace](https://github.com/pknull/ccworkspace) | Desktop (Godot 4.5) | Sims-like office with water cooler |
| **Agent Paperclip** | [fredruss/agent-paperclip](https://github.com/fredruss/agent-paperclip) | Desktop (Electron) | Clippy-style desktop pet |
| **Hypernovum** | [Pardesco/hypernovum](https://github.com/Pardesco/hypernovum) | Obsidian plugin (Three.js) | Cyberpunk city visualization |
| **Hook Observability** | [disler/claude-code-hooks-multi-agent-observability](https://github.com/disler/claude-code-hooks-multi-agent-observability) | Web (Vue 3) | Developer dashboard, all 12 hook types |

### How They Connect to Claude Code

Two dominant integration patterns exist:

1. **JSONL file watching (passive):** Read `~/.claude/projects/*.jsonl` transcript files. Used by: Pixel Agents, Claude Quest, Claude Dungeon, Inference Inc. Zero configuration needed, slightly delayed.

2. **HTTP Hooks (active, recommended):** Install hook scripts in `~/.claude/settings.json` that POST to a local server on every lifecycle event. Used by: Claude Office, AI Agent Session Center, Agent Paperclip, Hook Observability. Near-real-time (3-17ms latency).

3. **Direct CLI spawning:** Tide Commander actually creates `claude --output-format stream-json` subprocesses.

### Why Claude Workers is Different

| Dimension | Existing Projects | Claude Workers |
|---|---|---|
| **Medium** | 2D web, VS Code, desktop windows | Mixed reality in physical space |
| **Presence** | Characters on a flat screen | Life-size characters in your room |
| **Anchoring** | Fixed viewport | Anchored to real surfaces (desks, floors) |
| **Terminal display** | Abstract or no terminal content | Actual terminal output on virtual monitors |
| **Spatial awareness** | None | Walk up to workers, spatial audio, proximity |
| **Persistence** | Session-scoped | WorldAncors persist across app launches |

---

## 8. Claude Code Integration Details

### Hook Configuration (auto-installed by companion app)

The macOS companion app writes the following to `~/.claude/settings.json`:

```json
{
  "hooks": {
    "SessionStart": [{"hooks": [{"type": "http", "url": "http://localhost:8099/events"}]}],
    "SessionEnd": [{"hooks": [{"type": "http", "url": "http://localhost:8099/events"}]}],
    "PreToolUse": [{"matcher": "", "hooks": [{"type": "http", "url": "http://localhost:8099/events"}]}],
    "PostToolUse": [{"matcher": "", "hooks": [{"type": "http", "url": "http://localhost:8099/events"}]}],
    "PostToolUseFailure": [{"matcher": "", "hooks": [{"type": "http", "url": "http://localhost:8099/events"}]}],
    "Stop": [{"hooks": [{"type": "http", "url": "http://localhost:8099/events"}]}],
    "SubagentStart": [{"hooks": [{"type": "http", "url": "http://localhost:8099/events"}]}],
    "SubagentStop": [{"hooks": [{"type": "http", "url": "http://localhost:8099/events"}]}],
    "TeammateIdle": [{"hooks": [{"type": "http", "url": "http://localhost:8099/events"}]}],
    "TaskCompleted": [{"hooks": [{"type": "http", "url": "http://localhost:8099/events"}]}],
    "PermissionRequest": [{"hooks": [{"type": "http", "url": "http://localhost:8099/events"}]}]
  }
}
```

### Hook Event Payload (common fields on every event)

```json
{
  "session_id": "abc123",
  "transcript_path": "/Users/you/.claude/projects/.../session.jsonl",
  "cwd": "/Users/you/my-project",
  "permission_mode": "default",
  "hook_event_name": "PostToolUse"
}
```

### Key Event-Specific Fields

| Event | Extra Fields |
|---|---|
| `SessionStart` | `source`, `model`, `agent_type` |
| `PreToolUse` / `PostToolUse` | `tool_name`, `tool_input`, `tool_output` |
| `PostToolUseFailure` | `tool_name`, `tool_input`, `tool_error` |
| `Stop` | `last_assistant_message` |
| `SubagentStart` / `SubagentStop` | `agent_id`, `agent_type` |
| `PermissionRequest` | permission details (maps to "needs approval" state) |

### Team State Files

```
~/.claude/teams/{team-name}/config.json    → member list, roles, colors
~/.claude/tasks/{team-name}/{n}.json       → task status, owner, dependencies
~/.claude/teams/{team-name}/inboxes/       → inter-agent messages
```

---

## 9. MVP Scope & Milestones

### Milestone 1: Foundation (Weeks 1-3)
- macOS companion app: HTTP hook server + Bonjour + WebSocket
- Auto-configure Claude Code hooks on install
- Basic event ingestion and storage

### Milestone 2: visionOS Core (Weeks 3-6)
- ImmersiveSpace with mixed reality passthrough
- Plane detection and surface tapping to place entities
- Load and display a single static character + desk USDZ model
- WorldAnchor persistence

### Milestone 3: Live Connection (Weeks 6-8)
- Bonjour discovery of Mac companion from Vision Pro
- WebSocket connection and event streaming
- Session list UI and assignment to placed workers
- Terminal text rendering on virtual monitor (SwiftUI attachment)

### Milestone 4: Animation & Polish (Weeks 8-10)
- Full animation state machine (idle, typing, reading, waving, etc.)
- Event-to-animation mapping
- Status badges with tool name and task info
- Multiple character model variants
- Spatial audio (typing sounds)

### Milestone 5: Team Features (Weeks 10-12)
- Auto-detect agent teams from `~/.claude/teams/`
- Auto-place team clusters
- Task board floating entity
- Team lead visual differentiation (larger desk, different pose)

---

## 10. Verification / Testing Plan

1. **Mac companion app:** Run Claude Code with hooks configured, verify events appear in SQLite and are broadcast on WebSocket (test with `websocat ws://localhost:8099/stream`)
2. **Bonjour discovery:** Verify Vision Pro simulator discovers the Mac service via NWBrowser
3. **Surface placement:** In Vision Pro simulator or device, verify plane detection identifies desks/floors and entities anchor correctly
4. **Live terminal display:** Run a Claude Code session, assign it to a placed worker, verify terminal text updates in real-time on the virtual monitor
5. **Animation transitions:** Trigger different tool types (Bash, Read, Write) and verify character animation changes appropriately
6. **Multi-worker:** Place 3+ workers, assign different sessions, verify independent state tracking
7. **Persistence:** Close and reopen the visionOS app, verify workers reappear at saved positions
8. **Team mode:** Run a Claude Code agent team, verify auto-detection and cluster placement

---

## 11. Open Questions

1. **App Store distribution:** Does Apple allow apps that require a companion macOS app for full functionality? (Yes — precedent exists with many visionOS apps)
2. **ScreenCaptureKit on macOS requires Screen Recording permission** — is the text-only approach sufficient for MVP, deferring pixel streaming to P1?
3. **Character licensing:** Mixamo characters are free for commercial use — confirm this covers App Store distribution
4. **Performance:** How many simultaneous workers with live animations can visionOS handle before frame drops? Need to benchmark (likely 8-12 is fine)
5. **Terminal text rendering:** Should we use a monospace SwiftUI Text view, or render to a texture for better performance with scrolling?
