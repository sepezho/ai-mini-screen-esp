import Foundation
import CryptoKit

struct ScreenEvent: Codable {
    let provider: String
    let id: String
    let state: String
    let detail: String
    let date: Date
}

enum EventInbox {
    static let directory: URL = {
        #if AISCREEN_TEST
        if let path = ProcessInfo.processInfo.environment["AISCREEN_TEST_INBOX"] {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        #endif
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/AI Screen/Inbox", isDirectory: true)
    }()

    static func write(_ event: ScreenEvent) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let name = "\(UUID().uuidString).event"
        try JSONEncoder().encode(event).write(to: directory.appendingPathComponent(name), options: .atomic)
    }

    static func drain() -> [ScreenEvent] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "event" }.compactMap { file in
            defer { try? FileManager.default.removeItem(at: file) }
            guard let input = try? Data(contentsOf: file) else { return nil }
            return try? JSONDecoder().decode(ScreenEvent.self, from: input)
        }.sorted { $0.date < $1.date }
    }

    static func receive(_ arguments: [String]) {
        guard arguments.count >= 2 else { return }
        if arguments[1] == "--message", arguments.count == 3 {
            try? write(ScreenEvent(provider: "Local", id: "message", state: "message",
                                   detail: String(arguments[2].prefix(104)), date: Date()))
            return
        }
        guard arguments.count == 3, arguments[1] == "--hook",
              ["Claude", "Codex"].contains(arguments[2]),
              let data = readInput(),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let session = json["session_id"] as? String,
              let event = json["hook_event_name"] as? String else { return }
        let tool = json["tool_name"] as? String ?? ""
        let state: String
        var detail = ""
        switch event {
        case "SessionStart", "Interrupt": state = "idle"
        case "UserPromptSubmit", "PostToolUse", "PostToolUseFailure", "SubagentStart": state = "work"
        case "PreToolUse":
            state = ["AskUserQuestion", "request_user_input"].contains(tool) ? "question" : "work"
            if state == "work" {
                detail = String(tool.filter { $0.isASCII && ($0.isLetter || $0.isNumber || "_-".contains($0)) }.prefix(28))
            }
        case "PermissionRequest":
            state = ["AskUserQuestion", "request_user_input"].contains(tool) ? "question" : "approval"
        case "Notification":
            let type = json["notification_type"] as? String
            state = type == "permission_prompt" ? "approval" : "attention"
        case "Stop": state = "done"
        case "SessionEnd", "SubagentStop": state = "ended"
        default: return
        }
        let agent = (json["agent_id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        if (event == "SubagentStart" || event == "SubagentStop") && agent == nil { return }
        var identity = "\(arguments[2]):\(session)"
        if let agent { identity += ":agent:\(agent)" }
        let digest = SHA256.hash(data: Data(identity.utf8))
        let id = digest.map { String(format: "%02x", $0) }.joined()
        try? write(ScreenEvent(provider: arguments[2], id: id, state: state, detail: detail, date: Date()))
    }

    private static func readInput() -> Data? {
        let limit = 2_000_000
        var data = Data()
        do {
            while let chunk = try FileHandle.standardInput.read(upToCount: 16_384), !chunk.isEmpty {
                guard data.count + chunk.count <= limit else { return nil }
                data.append(chunk)
            }
            return data
        } catch { return nil }
    }

    private static func configURL(provider: String) -> URL {
        let isClaude = provider == "Claude"
        let variable = isClaude ? "CLAUDE_CONFIG_DIR" : "CODEX_HOME"
        let environment = ProcessInfo.processInfo.environment
        let root = environment[variable].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(isClaude ? ".claude" : ".codex")
        return root.appendingPathComponent(isClaude ? "settings.json" : "hooks.json").resolvingSymlinksInPath()
    }

    private static func command(provider: String) -> String {
        let executable = Bundle.main.executableURL?.path ?? CommandLine.arguments[0]
        return "'" + executable.replacingOccurrences(of: "'", with: "'\\''") + "' --hook " + provider
    }

    private static func eventNames(provider: String) -> [String] {
        let common = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse",
                      "PermissionRequest", "Stop", "SessionEnd", "SubagentStart", "SubagentStop"]
        return common + (provider == "Claude" ? ["Notification", "PostToolUseFailure"] : ["Interrupt"])
    }

    static func isInstalled(provider: String) throws -> Bool {
        let file = configURL(provider: provider)
        guard FileManager.default.fileExists(atPath: file.path) else { return false }
        let configuration = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        let hooks = configuration?["hooks"] as? [String: Any] ?? [:]
        return eventNames(provider: provider).allSatisfy { name in
            (hooks[name] as? [[String: Any]] ?? []).contains { group in
                (group["hooks"] as? [[String: Any]] ?? []).contains { $0["command"] as? String == command(provider: provider) }
            }
        }
    }

    static func configure(provider: String, enabled: Bool) throws {
        let file = configURL(provider: provider)
        let root = file.deletingLastPathComponent()
        let command = command(provider: provider)
        var config: [String: Any] = [:]
        var original: Data?
        if FileManager.default.fileExists(atPath: file.path) {
            let data = try Data(contentsOf: file)
            original = data
            guard let existing = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw CocoaError(.fileReadCorruptFile)
            }
            config = existing
        } else if !enabled { return }
        guard config["hooks"] == nil || config["hooks"] is [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var hooks = config["hooks"] as? [String: Any] ?? [:]
        for event in eventNames(provider: provider) {
            guard hooks[event] == nil || hooks[event] is [[String: Any]] else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let groups = (hooks[event] as? [[String: Any]] ?? []).compactMap { group -> [String: Any]? in
                guard let commands = group["hooks"] as? [[String: Any]] else { return group }
                let remaining = commands.filter { $0["command"] as? String != command }
                guard remaining.count != commands.count else { return group }
                guard !remaining.isEmpty else { return nil }
                var updated = group
                updated["hooks"] = remaining
                return updated
            }
            if enabled {
                hooks[event] = groups + [["hooks": [["type": "command", "command": command, "timeout": 3]]]]
            } else {
                hooks[event] = groups.isEmpty ? nil : groups
            }
        }
        config["hooks"] = hooks
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        // Stage with private permissions before the atomic replacement.
        let staged = root.appendingPathComponent(".ai-screen-\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: staged) }
        guard FileManager.default.createFile(atPath: staged.path,
            contents: try JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys]),
            attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
        guard original == (try? Data(contentsOf: file)) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "The CLI settings changed during the update. Try again."])
        }
        guard rename(staged.path, file.path) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
    }
}
