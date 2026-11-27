#!/usr/bin/env python3
"""Run the installed Codex and Claude CLIs against a synthetic localhost model."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


class Fixture(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
        answer = "fixture-ok"
        if self.path.split("?", 1)[0].endswith("/responses"):
            item = {"id": "msg_fixture", "type": "message", "role": "assistant", "status": "completed",
                    "content": [{"type": "output_text", "text": answer, "annotations": []}]}
            tool_names = {tool.get("name") for tool in body.get("tools", [])}
            first_response = not any(entry.get("type") == "function_call_output" for entry in body.get("input", []))
            shell_tool = next((name for name in ("shell_command", "exec_command", "shell") if name in tool_names), None)
            use_tool = first_response and shell_tool is not None
            if use_tool:
                argument = "cmd" if shell_tool == "exec_command" else "command"
                item = {"id": "fc_fixture", "type": "function_call", "call_id": "call_fixture",
                        "name": shell_tool, "arguments": json.dumps({argument: "printf fixture-tool-ok"}),
                        "status": "completed"}
            response = {"id": "resp_fixture", "object": "response", "status": "completed", "output": [item],
                        "model": body.get("model"), "usage": {"input_tokens": 1, "output_tokens": 1, "total_tokens": 2,
                        "input_tokens_details": {"cached_tokens": 0}, "output_tokens_details": {"reasoning_tokens": 0}}}
            started = {**item, "status": "in_progress"}
            started.update({"arguments": ""} if use_tool else {"content": []})
            events = [{"type": "response.output_item.added", "output_index": 0, "item": started}]
            if use_tool:
                events.append({"type": "response.function_call_arguments.delta", "output_index": 0,
                               "item_id": item["id"], "delta": item["arguments"]})
            else:
                events.append({"type": "response.output_text.delta", "output_index": 0, "content_index": 0,
                               "item_id": item["id"], "delta": answer})
            events += [{"type": "response.output_item.done", "output_index": 0, "item": item},
                       {"type": "response.completed", "response": response}]
        elif self.path.split("?", 1)[0].endswith("/messages"):
            first_response = not any(part.get("type") == "tool_result"
                                     for msg in body.get("messages", []) if isinstance(msg["content"], list)
                                     for part in msg["content"])
            use_tool = first_response and any(tool.get("name") == "Bash" for tool in body.get("tools", []))
            initial = {"type": "tool_use", "id": "toolu_fixture", "name": "Bash", "input": {}} if use_tool else {"type": "text", "text": ""}
            delta = {"type": "input_json_delta", "partial_json": json.dumps({"command": "printf fixture-tool-ok"})} if use_tool else {"type": "text_delta", "text": answer}
            events = [
                {"type": "message_start", "message": {"id": "msg_fixture", "type": "message", "role": "assistant",
                  "content": [], "model": body.get("model"), "stop_reason": None, "stop_sequence": None,
                  "usage": {"input_tokens": 1, "output_tokens": 0}}},
                {"type": "content_block_start", "index": 0, "content_block": initial},
                {"type": "content_block_delta", "index": 0, "delta": delta},
                {"type": "content_block_stop", "index": 0},
                {"type": "message_delta", "delta": {"stop_reason": "tool_use" if use_tool else "end_turn", "stop_sequence": None}, "usage": {"output_tokens": 1}},
                {"type": "message_stop"},
            ]
        else:
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        for event in events:
            self.wfile.write(f"event: {event['type']}\ndata: {json.dumps(event)}\n\n".encode())


def checked(command, env, root):
    result = subprocess.run(command, env=env, cwd=root, capture_output=True, text=True, timeout=45)
    if result.returncode:
        raise RuntimeError(f"{Path(command[0]).name} exited {result.returncode}\n{result.stderr[-1500:]}")
    return result.stdout


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--codex", default=shutil.which("codex"))
    parser.add_argument("--claude", default=shutil.which("claude") or str(Path.home() / ".local/bin/claude"))
    args = parser.parse_args()
    source = Path(__file__).resolve().parents[2]
    with tempfile.TemporaryDirectory() as tmp, ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server:
        root = Path(tmp)
        binary = str(root / "hook")
        environment = {"HOME": str(root), "PATH": os.environ["PATH"], "LANG": "en_US.UTF-8",
                       "CODEX_HOME": str(root / "codex"), "CLAUDE_CONFIG_DIR": str(root / "claude"),
                       "AISCREEN_TEST_INBOX": str(root / "inbox"),
                       "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1", "DISABLE_TELEMETRY": "1",
                       "ANTHROPIC_API_KEY": "fixture", "AISCREEN_FIXTURE_KEY": "fixture",
                       "NO_PROXY": "localhost,127.0.0.1"}
        build_env = {"HOME": os.environ["HOME"], "PATH": os.environ["PATH"]}
        checked(["xcrun", "swiftc", "-DAISCREEN_TEST", "-parse-as-library",
                 *[str(source / "Sources" / (name + ".swift")) for name in
                    ("Events", "SessionDisplay", "Frame", "Serial", "Canvas", "FirmwareInstaller", "T3Status", "UsageReader")],
                 str(source / "Tests/Mac/Integration.swift"), str(source / "Tests/Mac/UsageFixtures.swift"), "-o", binary], build_env, root)
        checked([binary, "configure"], environment, root)
        base = f"http://127.0.0.1:{server.server_port}"
        (root / "codex/config.toml").write_text(f'''
model = "fixture"
model_provider = "fixture"
[model_providers.fixture]
name = "Fixture"
base_url = "{base}/v1"
env_key = "AISCREEN_FIXTURE_KEY"
wire_api = "responses"
''')
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            environment["ANTHROPIC_BASE_URL"] = base
            commands = {
                "Codex": [args.codex, "exec", "--skip-git-repo-check", "--dangerously-bypass-hook-trust",
                          "Reply with fixture-ok."],
                "Claude": [args.claude, "-p", "--model", "claude-sonnet-4-6", "--allowedTools", "Bash", "--", "Reply with fixture-ok."],
            }
            for provider, command in commands.items():
                assert "fixture-ok" in checked(command, environment, root)
                events = [json.loads(file.read_text()) for file in (root / "inbox").glob("*.event")]
                states = {event["state"] for event in events if event["provider"] == provider}
                assert {"work", "done"} <= states, (provider, sorted(states))
                details = {event["detail"] for event in events if event["provider"] == provider}
                assert {"Thinking", "Running command", "Reviewing results"} <= details, (provider, details)
                assert all(event["detail"] in {"", "Thinking", "Running command", "Reviewing results"} for event in events)
                print(f"PASS {provider} real CLI hooks against localhost model (prompt → tool → completion)")
        finally:
            server.shutdown()


if __name__ == "__main__":
    main()
