#!/bin/bash
# Claude Workers — Hook Configuration Script
# Auto-configures Claude Code hooks to send events to the companion app
#
# Usage: ./setup-hooks.sh [--remove]

SETTINGS_FILE="$HOME/.claude/settings.json"
HOOK_URL="http://localhost:8099/events"

# The hooks we want to configure
HOOK_EVENTS=("PreToolUse" "PostToolUse" "Stop" "SubagentStart" "SubagentStop" "Notification")

remove_hooks() {
    if [ ! -f "$SETTINGS_FILE" ]; then
        echo "No settings file found at $SETTINGS_FILE"
        return
    fi

    # Use python3 (available on macOS) to remove our hooks
    python3 << 'PYEOF'
import json, sys

settings_file = sys.argv[1] if len(sys.argv) > 1 else "$HOME/.claude/settings.json"
settings_file = settings_file.replace("$HOME", __import__('os').path.expanduser("~"))

try:
    with open(settings_file, 'r') as f:
        settings = json.load(f)
except (FileNotFoundError, json.JSONDecodeError):
    print("No valid settings to modify")
    sys.exit(0)

if 'hooks' not in settings:
    print("No hooks configured")
    sys.exit(0)

modified = False
for event_type in settings.get('hooks', {}):
    hooks = settings['hooks'][event_type]
    if isinstance(hooks, list):
        original_len = len(hooks)
        settings['hooks'][event_type] = [
            h for h in hooks
            if not (isinstance(h, dict) and 'claude-workers' in h.get('command', ''))
        ]
        if len(settings['hooks'][event_type]) < original_len:
            modified = True

if modified:
    with open(settings_file, 'w') as f:
        json.dump(settings, f, indent=2)
    print("Claude Workers hooks removed successfully")
else:
    print("No Claude Workers hooks found")
PYEOF
    exit 0
}

if [ "$1" == "--remove" ]; then
    remove_hooks
    exit 0
fi

echo "Configuring Claude Code hooks for Claude Workers..."
echo "Settings file: $SETTINGS_FILE"

# Ensure directory exists
mkdir -p "$(dirname "$SETTINGS_FILE")"

# Use python3 to safely merge hooks into existing settings
python3 << 'PYEOF'
import json, os

settings_file = os.path.expanduser("~/.claude/settings.json")
hook_url = "http://localhost:8099/events"

# Load existing settings
try:
    with open(settings_file, 'r') as f:
        settings = json.load(f)
except (FileNotFoundError, json.JSONDecodeError):
    settings = {}

if 'hooks' not in settings:
    settings['hooks'] = {}

# Define our hook for each event type
hook_events = ["PreToolUse", "PostToolUse", "Stop", "SubagentStart", "SubagentStop", "Notification"]

# The hook command: POST event data to our companion app
# Claude Code passes event data via stdin as JSON
hook_command = f"curl -s -X POST {hook_url} -H 'Content-Type: application/json' -d @- > /dev/null 2>&1 &"

for event in hook_events:
    if event not in settings['hooks']:
        settings['hooks'][event] = []

    hooks_list = settings['hooks'][event]
    if not isinstance(hooks_list, list):
        hooks_list = []
        settings['hooks'][event] = hooks_list

    # Check if our hook already exists
    already_exists = any(
        isinstance(h, dict) and 'claude-workers' in h.get('command', '')
        for h in hooks_list
    )

    if not already_exists:
        hooks_list.append({
            "type": "command",
            "command": f"# claude-workers hook\n{hook_command}"
        })

with open(settings_file, 'w') as f:
    json.dump(settings, f, indent=2)

print("Claude Code hooks configured successfully!")
print(f"Events: {', '.join(hook_events)}")
print(f"Relay endpoint: {hook_url}")
PYEOF

echo ""
echo "Done! The companion app will receive hook events when Claude Code runs."
echo "To remove hooks: $0 --remove"
