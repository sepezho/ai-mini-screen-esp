#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export AISCREEN_TEST_CANVAS="$tmp/store"
app="$tmp/AI Screen.app"
binary="$app/Contents/MacOS/AIScreen"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/ai-screen"
cp Resources/ai-screen/SKILL.md "$app/Contents/Resources/ai-screen/SKILL.md"
cp Build/AIScreen.plist "$app/Contents/Info.plist"
xcrun swiftc -DAISCREEN_TEST -parse-as-library Sources/{Canvas,CanvasMCP,CanvasSkillInstaller}.swift \
    Tests/Mac/CanvasTests.swift -o "$binary"
"$binary"
export CLAUDE_CONFIG_DIR="$tmp/claude" CODEX_HOME="$tmp/codex"
mkdir -p "$CLAUDE_CONFIG_DIR"
printf 'Personal Claude instructions.\r\nKeep this line.\r\n' > "$CLAUDE_CONFIG_DIR/CLAUDE.md"
chmod 600 "$CLAUDE_CONFIG_DIR/CLAUDE.md"
cp "$CLAUDE_CONFIG_DIR/CLAUDE.md" "$tmp/original-claude"
installed="$("$binary" --install-skill claude)"
test "$installed" = "$CLAUDE_CONFIG_DIR/skills/ai-screen/SKILL.md"
test -f "$installed" && test ! -e "$CODEX_HOME"
test "$(stat -f '%Lp' "$CLAUDE_CONFIG_DIR/CLAUDE.md")" = 600
python3 - "$CLAUDE_CONFIG_DIR/CLAUDE.md" "$tmp/original-claude" <<'PYRULES'
from pathlib import Path
import sys

rules, original = (Path(path).read_bytes() for path in sys.argv[1:])
assert rules.startswith(original)
assert rules.count(b"<!-- AI Screen skill: begin -->") == 1
assert rules.count(b"<!-- AI Screen skill: end -->") == 1
assert b"/skills/ai-screen/SKILL.md" in rules
assert b"\n" not in rules.replace(b"\r\n", b"")
PYRULES
cp "$CLAUDE_CONFIG_DIR/CLAUDE.md" "$tmp/installed-claude"
cp "$installed" "$tmp/installed-skill"
test "$("$binary" --install-skill claude)" = "$installed"
cmp "$CLAUDE_CONFIG_DIR/CLAUDE.md" "$tmp/installed-claude"
cmp "$installed" "$tmp/installed-skill"

mkdir -p "$CODEX_HOME/skills/ai-screen"
printf '%s\n' 'Custom skill' > "$CODEX_HOME/skills/ai-screen/SKILL.md"
printf '%s\n' 'Preserve Codex instructions.' > "$CODEX_HOME/AGENTS.md"
cp "$CODEX_HOME/AGENTS.md" "$tmp/original-codex"
if "$binary" --install-skill codex 2>/dev/null; then
    printf '%s\n' 'Installer replaced a custom skill.' >&2
    exit 1
fi
test "$(cat "$CODEX_HOME/skills/ai-screen/SKILL.md")" = 'Custom skill'
cmp "$CODEX_HOME/AGENTS.md" "$tmp/original-codex"

export CODEX_HOME="$tmp/override-codex"
mkdir -p "$CODEX_HOME"
printf '%s\n' 'Base guidance.' > "$CODEX_HOME/AGENTS.md"
printf '%s\n' 'Override guidance.' > "$CODEX_HOME/AGENTS.override.md"
installed="$("$binary" --install-skill codex)"
test "$installed" = "$CODEX_HOME/skills/ai-screen/SKILL.md"
test -f "$installed" && test "$(cat "$CODEX_HOME/AGENTS.md")" = 'Base guidance.'
rules="$CODEX_HOME/AGENTS.override.md"
test "$(head -n 1 "$rules")" = 'Override guidance.'
printf '\nUser text after the managed section.\n' >> "$rules"
cp "$rules" "$tmp/installed-override"
test "$("$binary" --install-skill codex)" = "$installed"
cmp "$rules" "$tmp/installed-override"
python3 - "$rules" <<'PYRULES'
from pathlib import Path
import sys

rules = Path(sys.argv[1])
text = rules.read_text()
assert text.count("<!-- AI Screen skill: begin -->") == 1
begin = text.index("<!-- AI Screen skill: begin -->")
end = text.index("<!-- AI Screen skill: end -->")
rules.write_text(text[:begin] + "<!-- AI Screen skill: begin -->\nOld managed instructions.\n" + text[end:])
PYRULES
test "$("$binary" --install-skill codex)" = "$installed"
cmp "$rules" "$tmp/installed-override"

export CODEX_HOME="$tmp/empty-override-codex"
mkdir -p "$CODEX_HOME"
printf ' \n\n' > "$CODEX_HOME/AGENTS.override.md"
cp "$CODEX_HOME/AGENTS.override.md" "$tmp/empty-override"
"$binary" --install-skill codex >/dev/null
cmp "$CODEX_HOME/AGENTS.override.md" "$tmp/empty-override"
test -f "$CODEX_HOME/AGENTS.md"

export CODEX_HOME="$tmp/malformed-codex"
mkdir -p "$CODEX_HOME"
printf '%s\n' '<!-- AI Screen skill: begin -->' > "$CODEX_HOME/AGENTS.md"
if "$binary" --install-skill codex 2>/dev/null; then
    printf '%s\n' 'Installer accepted an incomplete managed block.' >&2
    exit 1
fi
test ! -e "$CODEX_HOME/skills"
test "$(cat "$CODEX_HOME/AGENTS.md")" = '<!-- AI Screen skill: begin -->'
printf '%s\n' 'Skill CLI passed profile precedence, idempotence, and preservation checks.'
python3 - "$binary" <<'PY'
import json
import os
import select
import subprocess
import sys


def command(mode, data=b""):
    return subprocess.run(
        [sys.argv[1], "--canvas", mode], input=data, capture_output=True, timeout=10
    )


scene = {
    "background": "#030305",
    "elements": [{"type": "text", "x": 50, "y": 100, "width": 900, "height": 400,
                  "text": "Привет 世界", "size": 100}],
}
created = command("show", json.dumps(scene, ensure_ascii=False).encode())
assert created.returncode == 0 and not created.stderr, created.stderr
revision = json.loads(created.stdout)["revision"]
assert json.loads(command("status").stdout)["revision"] == revision
invalid = command("show", b'{"elements":false}')
assert invalid.returncode != 0 and not invalid.stdout and invalid.stderr
assert json.loads(command("status").stdout)["revision"] == revision

process = subprocess.Popen(
    [sys.argv[1], "--mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, bufsize=0
)
pending = b""


def send(message):
    process.stdin.write(json.dumps(message).encode() + b"\n")
    process.stdin.flush()


def receive():
    global pending
    while b"\n" not in pending:
        assert select.select([process.stdout], [], [], 5)[0], "MCP response timed out"
        chunk = os.read(process.stdout.fileno(), 4096)
        assert chunk, "MCP server exited before replying"
        pending += chunk
    line, pending = pending.split(b"\n", 1)
    return json.loads(line)


def rpc(request_id, method, params=None):
    send({"jsonrpc": "2.0", "id": request_id, "method": method, "params": params or {}})
    result = receive()
    assert result.get("id") == request_id and result.get("jsonrpc") == "2.0", result
    return result["result"]


def tool(request_id, name, arguments=None):
    return rpc(request_id, "tools/call", {"name": name, "arguments": arguments or {}})


try:
    init = rpc(1, "initialize", {"protocolVersion": "2025-06-18",
                                "clientInfo": {"name": "canvas-fixture", "version": "1.0"}})
    assert init["protocolVersion"] == "2025-06-18" and init["serverInfo"]["name"] == "ai-screen"
    send({"jsonrpc": "2.0", "method": "notifications/initialized"})
    assert {item["name"] for item in rpc(2, "tools/list")["tools"]} == {
        "show_canvas", "canvas_status", "clear_canvas"
    }
    assert tool(3, "canvas_status")["structuredContent"]["revision"] == revision
    assert tool(4, "show_canvas", {"scene": {"elements": False}})["isError"]
    assert tool(5, "canvas_status")["structuredContent"]["revision"] == revision
    stored = tool(6, "show_canvas", {"scene": {"elements": []}})["structuredContent"]
    assert stored["stored"] and stored["elements"] == 0 and stored["revision"] != revision
    assert json.loads(command("status").stdout)["revision"] == stored["revision"]
    assert tool(7, "clear_canvas")["structuredContent"]["stored"] is False
    assert json.loads(command("status").stdout)["stored"] is False
    process.stdin.write(b'{\n')
    process.stdin.flush()
    assert receive()["error"]["code"] == -32700
    assert rpc("still-running", "ping") == {}
    process.stdin.close()
    process.wait(timeout=5)
    assert process.returncode == 0
    assert not pending and process.stdout.read() == b"" and process.stderr.read() == b""
finally:
    if process.poll() is None:
        process.kill()
        process.wait(timeout=5)

assert command("clear").returncode == 0
print("Canvas CLI and persistent MCP JSON-RPC checks passed.")
PY
