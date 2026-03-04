---
paths:
  - "ClaudeWorkers/**/*.swift"
---

# Swift Concurrency Rules

## Actor Isolation

- ViewModels that SwiftUI observes MUST be `@MainActor`.
- Classes accessed from multiple threads MUST use `actor` or explicit `@MainActor` isolation.
- NEVER use `@unchecked Sendable` without a comment block explaining why it's safe and what synchronization protects mutable state.
- If a class is `@unchecked Sendable`, add a `// MARK: - Thread Safety` section documenting which lock/queue protects which property.

## Async Patterns

- Use `AsyncStream` for event feeds (plane detection, WebSocket messages, Bonjour discovery).
- Use `Task { @MainActor in }` to hop to main actor from callbacks. NEVER update `@Observable` properties from background threads.
- Cancel tasks in `deinit` or cleanup methods. Store tasks as `Task<Void, Never>?` and call `.cancel()`.
- NEVER use `DispatchQueue.main.async` — use `@MainActor` or `Task { @MainActor in }` instead.

## Sendable Compliance

- All model types in `ClaudeWorkersShared` are `Sendable` (structs/enums with `Codable`).
- `Entity` and its subclasses are NOT `Sendable`. Do not store them in `Sendable` types.
- Closures crossing actor boundaries must be `@Sendable`. Capture only `Sendable` values.

## Common Mistakes to Avoid

- Reading `@Observable` properties from a `sessionListProvider` closure running on Network.framework threads = data race.
- Setting `var isConnected` from both the WebSocket callback thread and the main actor = data race.
- Using `self.position` inside an animation loop that modifies position = drift bug. Capture position before the loop.
