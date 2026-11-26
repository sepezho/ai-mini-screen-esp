import Foundation

extension Integration {
    static func verifyUsageReader() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let iso = ISO8601DateFormatter()
        let codex = home.appendingPathComponent(".codex/sessions")
        let claude = home.appendingPathComponent(".claude/projects")
        let feed = home.appendingPathComponent("work/agent-export/serve/subscriber-quotas.json")
        try FileManager.default.createDirectory(at: codex, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: claude, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: feed.deletingLastPathComponent(), withIntermediateDirectories: true)

        func date(_ offset: TimeInterval = 0) -> String {
            iso.string(from: now.addingTimeInterval(offset))
        }

        func log(_ rows: [[String: Any]], at path: URL, prefix: Data = Data()) throws {
            var bytes = prefix
            for row in rows {
                let line = try JSONSerialization.data(withJSONObject: row)
                bytes.append(line)
                bytes.append(10)
            }
            try bytes.write(to: path)
            try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: path.path)
        }

        func codexEvent(_ type: String, _ payload: [String: Any], age: TimeInterval = 0) -> [String: Any] {
            ["type": type, "payload": payload, "timestamp": date(-age)]
        }

        func tokens(_ value: Int, age: TimeInterval = 0, limits: [String: Any]? = nil) -> [String: Any] {
            var payload: [String: Any] = ["type": "token_count", "info": ["total_token_usage": ["total_tokens": value]]]
            if let limits { payload["rate_limits"] = limits }
            return codexEvent("event_msg", payload, age: age)
        }

        func claudeMessage(_ id: String, _ model: String, input: Int, cache: Int, output: Int,
                           age: TimeInterval = 0) -> [String: Any] {
            ["type": "assistant", "timestamp": date(-age),
             "message": ["id": id, "model": model, "content": "PRIVATE_EXAMPLE",
                         "usage": ["input_tokens": input, "cache_creation_input_tokens": 0,
                                   "cache_read_input_tokens": cache, "output_tokens": output]]]
        }

        let limits: [String: Any] = ["limit_id": "codex",
                                    "primary": ["window_minutes": 300, "used_percent": 25.5,
                                                "resets_at": Int(now.timeIntervalSince1970) + 2000],
                                    "secondary": ["window_minutes": 10_080, "used_percent": 40,
                                                  "resets_at": Int(now.timeIntervalSince1970) + 100_000]]
        let codexRollout = [
            codexEvent("session_meta", ["id": "fixture-codex"]),
            codexEvent("turn_context", ["model": "gpt-5.4-mini-2026-02-03"]),
            tokens(500, age: 16 * 24 * 60 * 60),
            tokens(2000, age: 5),
            tokens(2000, age: 5),
            codexEvent("turn_context", ["model": "gpt-6.2-astra"]),
            tokens(4000, limits: limits),
        ]
        try log(codexRollout, at: codex.appendingPathComponent("recent.jsonl"))
        try log(codexRollout, at: codex.appendingPathComponent("recent-copy.jsonl"))

        var longPrefix = Data(repeating: 120, count: 420_000)
        longPrefix.append(10)
        try log([
            codexEvent("turn_context", ["model": "PRIVATE_MODEL_NAME"]),
            tokens(100_000),
            tokens(101_000),
        ], at: codex.appendingPathComponent("truncated.jsonl"), prefix: longPrefix)
        let expiredWindow: [String: Any] = ["limit_id": "codex",
                                           "primary": ["window_minutes": 1440, "used_percent": 42,
                                                       "resets_at": Int(now.timeIntervalSince1970) - 60]]
        try log([
            tokens(0, age: 1200, limits: limits),
            tokens(0, limits: expiredWindow),
        ], at: codex.appendingPathComponent("stale.jsonl"))

        let claudeFinal = claudeMessage("msg-1", "claude-opus-4-6-20260520", input: 300, cache: 1300, output: 400)
        try log([
            claudeMessage("msg-1", "claude-opus-4-6-20260520", input: 300, cache: 1300, output: 10),
            claudeFinal,
            claudeMessage("msg-2", "claude-fable-5", input: 500, cache: 0, output: 300),
            claudeMessage("msg-old", "claude-sonnet-4-6", input: 99_999, cache: 0, output: 0, age: 16 * 24 * 60 * 60),
        ], at: claude.appendingPathComponent("recent.jsonl"))
        try log([claudeFinal], at: claude.appendingPathComponent("duplicate.jsonl"))

        func writeFeed(age: TimeInterval = 0, observationAge: TimeInterval = 0, schema: Int = 1) throws {
            let windows: [[String: Any]] = [
                ["label": "Claude 5-hour", "remaining": 81, "resetsAt": date(3600)],
                ["label": "Fable — 7 days", "remaining": 49, "resetsAt": date(86_400)],
                ["label": "Fable weekly (5 weeks)", "remaining": 84, "resetsAt": date(86_400)],
                ["label": "Fable 6 weeks", "remaining": 97, "resetsAt": date(86_400)],
                ["label": "Claude daily", "remaining": 125, "resetsAt": date(3600)],
                ["label": "Claude weekly", "remaining": 30, "resetsAt": date(-1)],
                ["label": "PRIVATE_LABEL", "remaining": 55, "resetsAt": date(86_400)],
            ]
            let feedData: [String: Any] = [
                "schemaVersion": schema, "generatedAt": date(-age), "staleAfterSeconds": 90,
                "quotas": [
                    "claude": ["available": true, "fetchedAt": date(-observationAge), "windows": windows],
                    "chatgpt": ["available": true, "source": "chatgpt-web", "fetchedAt": date(),
                                "windows": [["label": "daily", "remaining": 66, "resetsAt": date(3600)]]],
                ],
            ]
            try JSONSerialization.data(withJSONObject: feedData).write(to: feed)
        }

        try writeFeed()
        let current = UsageReader.read(home: home, now: now)
        precondition(current.limitLines == ["Claude 5h  81% left", "Codex 5h  74% left",
                                            "Codex weekly  60% left", "Fable weekly  49% left",
                                            "Fable 5w  84% left"])
        precondition(current.tokenLines == ["Recent tokens  7.3k", "Claude Opus 4.6  2k", "GPT-6.2 Astra  2k",
                                            "GPT-5.4 Mini  1.5k", "Codex other  1k"])
        for line in current.limitLines + current.tokenLines {
            precondition(line.count <= 33 && line.allSatisfy { $0.isASCII } && !line.contains("PRIVATE"))
        }
        let display = SessionDisplay()
        let quotaFrame = display.frame(mode: .limits, mascot: false, now: now, limitLines: current.limitLines)
        let tokenFrame = display.frame(mode: .tokens, mascot: false, now: now, tokenLines: current.tokenLines)
        precondition(quotaFrame.event.contains("Claude 5h  81% left~Codex 5h  74% left"))
        precondition(tokenFrame.event.contains("Recent tokens  7.3k~Claude Opus 4.6  2k"))
        precondition(!tokenFrame.rosterEventV2.contains("~"))

        let override = home.appendingPathComponent("alternate-quotas.json")
        try FileManager.default.copyItem(at: feed, to: override)
        try writeFeed(age: 91)
        precondition(UsageReader.read(home: home, quotaFeed: override, now: now).limitLines == current.limitLines)
        precondition(UsageReader.read(home: home, now: now).limitLines == ["Codex 5h  74% left",
                                                                          "Codex weekly  60% left"])
        try writeFeed(observationAge: 901)
        precondition(UsageReader.read(home: home, now: now).limitLines.count == 2)
        try writeFeed(schema: 2)
        precondition(UsageReader.read(home: home, now: now).limitLines.count == 2)
    }
}
