import Foundation
import os

/// Manages installation and removal of Claude Code hooks in `~/.claude/settings.json`.
///
/// When installed, hooks POST stdin JSON to `http://localhost:8099/events` for each
/// supported hook event type.
final class HooksConfigurator: Sendable {

    // MARK: - Properties

    private let logger = Logger(subsystem: "com.claudeworkers.companion", category: "HooksConfigurator")

    /// Path to Claude Code settings file.
    private let settingsPath: String

    /// The URL that hooks will POST to.
    private let hookEndpoint: String

    /// Marker comment embedded in hook commands to identify our hooks.
    private static let hookMarker = "# claude-workers-companion"

    /// The hook event types we install.
    private static let hookTypes: [String] = [
        "PreToolUse",
        "PostToolUse",
        "Stop",
        "SubagentStart",
        "SubagentStop",
        "Notification",
        "SessionStart",
        "SessionEnd"
    ]

    // MARK: - Lifecycle

    init(
        settingsPath: String? = nil,
        hookEndpoint: String = "http://localhost:8099/events"
    ) {
        self.settingsPath = settingsPath ?? {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            return "\(home)/.claude/settings.json"
        }()
        self.hookEndpoint = hookEndpoint
    }

    // MARK: - Public API

    /// Returns `true` if all required hooks are configured in settings.json.
    func areHooksConfigured() -> Bool {
        guard let settings = readSettings() else { return false }
        guard let hooks = settings["hooks"] as? [String: Any] else { return false }

        for hookType in Self.hookTypes {
            guard let hookArray = hooks[hookType] as? [[String: Any]] else { return false }
            let hasOurHook = hookArray.contains { entry in
                guard let command = entry["command"] as? String else { return false }
                return command.contains(Self.hookMarker)
            }
            if !hasOurHook { return false }
        }

        return true
    }

    /// Install Claude Workers hooks into settings.json.
    /// Existing hooks are preserved; our hooks are appended.
    func installHooks() throws {
        var settings = readSettings() ?? [:]
        var hooks = settings["hooks"] as? [String: Any] ?? [:]

        for hookType in Self.hookTypes {
            var hookArray = hooks[hookType] as? [[String: Any]] ?? []

            // Remove any existing companion hooks first to avoid duplicates.
            hookArray.removeAll { entry in
                guard let command = entry["command"] as? String else { return false }
                return command.contains(Self.hookMarker)
            }

            // Build the shell command that reads stdin and POSTs it.
            // Claude Code hooks receive context on stdin as JSON.
            // We wrap the event with session metadata and forward it.
            let command = buildHookCommand(for: hookType)

            let hookEntry: [String: Any] = [
                "type": "command",
                "command": command
            ]

            hookArray.append(hookEntry)
            hooks[hookType] = hookArray
        }

        settings["hooks"] = hooks
        try writeSettings(settings)
        logger.info("Claude Workers hooks installed successfully")
    }

    /// Remove all Claude Workers hooks from settings.json.
    func removeHooks() throws {
        guard var settings = readSettings() else {
            logger.info("No settings file found, nothing to remove")
            return
        }
        guard var hooks = settings["hooks"] as? [String: Any] else {
            logger.info("No hooks section found, nothing to remove")
            return
        }

        for hookType in Self.hookTypes {
            guard var hookArray = hooks[hookType] as? [[String: Any]] else { continue }
            hookArray.removeAll { entry in
                guard let command = entry["command"] as? String else { return false }
                return command.contains(Self.hookMarker)
            }
            if hookArray.isEmpty {
                hooks.removeValue(forKey: hookType)
            } else {
                hooks[hookType] = hookArray
            }
        }

        if (hooks as NSDictionary).count == 0 {
            settings.removeValue(forKey: "hooks")
        } else {
            settings["hooks"] = hooks
        }

        try writeSettings(settings)
        logger.info("Claude Workers hooks removed successfully")
    }

    // MARK: - Hook Command Builder

    /// Build the shell command for a given hook type.
    /// The command reads JSON from stdin, wraps it with event type and session metadata,
    /// then POSTs it to the companion app's HTTP endpoint.
    private func buildHookCommand(for hookType: String) -> String {
        // The hook command reads stdin, constructs a HookEvent-compatible JSON payload,
        // and POSTs it to our server. We use a bash script to do this inline.
        //
        // Claude Code hooks receive JSON on stdin with fields like:
        //   { "session_id": "...", "tool_name": "...", "tool_input": {...}, ... }
        //
        // We wrap this into our HookEvent format and POST it.
        // Single Python invocation extracts all fields and constructs the full JSON payload.
        let command = """
            bash -c '\(Self.hookMarker)
            INPUT=$(cat)
            PAYLOAD=$(echo "$INPUT" | /usr/bin/python3 -c "
            import sys, json, uuid, datetime
            try:
                d = json.load(sys.stdin)
            except:
                d = {}
            payload = {
                \\"id\\": str(uuid.uuid4()),
                \\"sessionId\\": d.get(\\"session_id\\", d.get(\\"sessionId\\", \\"unknown\\")),
                \\"eventType\\": \\"\(hookType)\\",
                \\"toolName\\": d.get(\\"tool_name\\", d.get(\\"toolName\\")) or None,
                \\"toolInput\\": d.get(\\"tool_input\\", d.get(\\"toolInput\\")) or None,
                \\"toolOutput\\": d.get(\\"tool_output\\", d.get(\\"toolOutput\\")) or None,
                \\"success\\": d.get(\\"success\\"),
                \\"agentId\\": d.get(\\"agent_id\\", d.get(\\"agentId\\")) or None,
                \\"parentAgentId\\": d.get(\\"parent_agent_id\\", d.get(\\"parentAgentId\\")) or None,
                \\"timestamp\\": datetime.datetime.utcnow().strftime(\\"%Y-%m-%dT%H:%M:%SZ\\")
            }
            print(json.dumps({k: v for k, v in payload.items() if v is not None}))" 2>/dev/null)
            if [ -n "$PAYLOAD" ]; then
              /usr/bin/curl -s -X POST -H "Content-Type: application/json" -d "$PAYLOAD" \(hookEndpoint) >/dev/null 2>&1 &
            fi
            '
            """

        // Collapse to a single line for the JSON command value, preserving newlines within the bash script.
        return command
    }

    // MARK: - Settings File I/O

    private func readSettings() -> [String: Any]? {
        guard FileManager.default.fileExists(atPath: settingsPath) else {
            return nil
        }

        guard let data = FileManager.default.contents(atPath: settingsPath) else {
            logger.warning("Could not read settings file at \(self.settingsPath)")
            return nil
        }

        do {
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            return json
        } catch {
            logger.error("Failed to parse settings JSON: \(error.localizedDescription)")
            return nil
        }
    }

    private func writeSettings(_ settings: [String: Any]) throws {
        // Ensure the parent directory exists.
        let dirPath = (settingsPath as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(
            atPath: dirPath,
            withIntermediateDirectories: true
        )

        let data = try JSONSerialization.data(
            withJSONObject: settings,
            options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed]
        )

        try data.write(to: URL(fileURLWithPath: settingsPath), options: .atomic)
    }
}
