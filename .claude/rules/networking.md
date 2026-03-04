---
paths:
  - "ClaudeWorkers/CompanionApp/Sources/Server/**/*.swift"
  - "ClaudeWorkers/VisionApp/Sources/Networking/**/*.swift"
---

# Networking Rules

## CompanionApp Server (Network.framework)

- HTTP + WebSocket on port 8099 via `NWListener`.
- All new connections start as HTTP. WebSocket upgrade is detected via `NWProtocolWebSocket.Metadata` in the receive context, NOT by checking `currentPath`.
- HTTP responses are manually constructed strings with explicit `\r\n` line endings. NEVER use multi-line string literals for HTTP responses (indentation causes malformed headers).
- Broadcast messages go to all WebSocket clients. Cache `JSONEncoder`/`JSONDecoder` as instance properties — never create new ones per message.
- Bonjour service type: `_claude-workers._tcp`. Advertised via `NWListener.service`.

## VisionApp Client (URLSession)

- Uses `URLSessionWebSocketTask` for WebSocket client.
- Auto-reconnect with exponential backoff (1s base, 30s max).
- Ping/keep-alive every 15 seconds.
- Discover companion via `NWBrowser` for `_claude-workers._tcp`.

## WebSocket Protocol

All messages use the `WebSocketMessage` envelope from `ClaudeWorkersShared`:
```
{"type": "<messageType>", "payload": <data>}
```

Message types: `hookEvent`, `sessionList`, `sessionUpdate`, `terminalContent`, `teamInfo`, `requestSessionList`, `ping`, `pong`.

Dates are ISO 8601. Always set `.iso8601` on encoders/decoders.

## Avoiding Double Broadcasts

The companion app processes events in `SessionManager.processEvent()` which broadcasts `.sessionUpdate`. The HTTP handler also broadcasts `.hookEvent`. Avoid adding more broadcasts — two per event is the current max. The Vision app handles both and deduplicates via session ID.
