#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export AISCREEN_TEST_INBOX="$tmp/inbox" CODEX_HOME="$tmp/codex" CLAUDE_CONFIG_DIR="$tmp/claude"
binary="$tmp/AI Screen.app/Contents/MacOS/AIScreen"
mkdir -p "$CODEX_HOME" "$CLAUDE_CONFIG_DIR" "$(dirname "$binary")" "$tmp/AI Screen.app/Contents/Resources"
cp Build/AIScreen.plist "$tmp/AI Screen.app/Contents/Info.plist"
cp Firmware/boards.json "$tmp/AI Screen.app/Contents/Resources/boards.json"
xcrun swiftc -DAISCREEN_TEST -parse-as-library \
    Sources/{Events,SessionDisplay,Frame,Serial,Canvas,FirmwareInstaller,T3Status,UsageReader}.swift \
    Tests/Mac/{Integration,UsageFixtures}.swift -o "$binary"
if [[ ${1:-} == --usb ]]; then
    "$binary" usb
    exit 0
fi
export TEST_EXECUTABLE="$binary"
python3 - <<'PYTEST'
import json, os
from pathlib import Path
for provider, env, name in [('Codex','CODEX_HOME','hooks.json'),('Claude','CLAUDE_CONFIG_DIR','settings.json')]:
    config=Path(os.environ[env]) / name
    command=f"echo before; '{os.environ['TEST_EXECUTABLE']}' --hook {provider}"
    config.write_text(json.dumps({"untouched":True, "hooks":{"Stop":[{"hooks":[{"type":"command","command":command}]}]}}))
PYTEST
"$binary" configure
python3 - <<'PY'
import json, os
from pathlib import Path
for env, name in [('CODEX_HOME','hooks.json'),('CLAUDE_CONFIG_DIR','settings.json')]:
    data=json.loads((Path(os.environ[env]) / name).read_text())
    assert data['untouched'] and len(data['hooks']['Stop']) == 2
PY
"$binary" remove
python3 - <<'PY'
import json, os
from pathlib import Path
for provider, env, name in [('Codex','CODEX_HOME','hooks.json'),('Claude','CLAUDE_CONFIG_DIR','settings.json')]:
    command=f"echo before; '{os.environ['TEST_EXECUTABLE']}' --hook {provider}"
    assert json.loads((Path(os.environ[env]) / name).read_text()) == {
        "untouched": True, "hooks": {"Stop": [{"hooks": [{"type": "command", "command": command}]}]}}
PY
event() {
    local input="${5:-}"
    if [[ -z "$input" ]]; then input="{}"; fi
    printf '{"session_id":"fixture-parent","hook_event_name":"%s","agent_id":"%s","tool_name":"%s","tool_input":%s}\n' \
        "$2" "${4:-}" "${3:-}" "$input" | "$binary" --hook "$1"
}
event Claude SessionStart
event Claude UserPromptSubmit
event Claude PreToolUse Bash "" '{"command":"cat /private/EXCLUDED_SECRET","other":"EXCLUDED_PAYLOAD"}'
event Claude SubagentStart "" fixture-child
event Claude PreToolUse AskUserQuestion
event Claude PostToolUse AskUserQuestion
event Claude PermissionRequest Bash fixture-child
event Claude PostToolUse Bash
event Claude SubagentStop "" fixture-child
event Codex SessionStart
event Codex PreToolUse exec_command "" '{"cmd":"npm run test EXCLUDED_ARG","cwd":"/private/EXCLUDED_SECRET"}'
event Codex PermissionRequest Bash
event Codex Stop
event Claude SessionEnd
"$binary" --message 'Ready | again'
event Codex SubagentStart "" fixture-codex-child
event Codex SubagentStop "" fixture-codex-child
if rg -q 'fixture-parent|fixture-child|fixture-codex-child|EXCLUDED_|/private/' "$AISCREEN_TEST_INBOX"; then
    printf '%s\n' 'Private fields leaked into the inbox.' >&2
    exit 1
fi
"$binary"
