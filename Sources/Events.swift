import Foundation
import CryptoKit

struct ScreenEvent: Codable, Sendable {
    let provider: String
    let id: String
    let state: String
    let detail: String
    let date: Date
    var parentID: String? = nil
    var turnStartedAt: Date? = nil
}

enum AgentCaption: String, CaseIterable {
    case thinking = "Thinking"
    case starting = "Starting"
    case reading = "Reading files"
    case editing = "Editing code"
    case searching = "Searching code"
    case testing = "Running tests"
    case building = "Building project"
    case versionControl = "Checking Git"
    case running = "Running command"
    case researching = "Searching web"
    case fetching = "Reading web page"
    case delegating = "Delegating work"
    case waiting = "Waiting for tool"
    case planning = "Planning work"
    case reviewing = "Reviewing results"
    case tool = "Using a tool"

    static func action(tool: String, input: [String: Any] = [:]) -> AgentCaption {
        switch tool.lowercased() {
        case "read", "read_file", "view_image": return .reading
        case "edit", "multiedit", "notebookedit", "write", "write_file", "apply_patch": return .editing
        case "glob", "grep", "search": return .searching
        case "websearch", "web_search", "web__run": return .researching
        case "webfetch", "web_fetch": return .fetching
        case "agent", "task", "spawn_agent", "delegate_task", "multi_agent_v1": return .delegating
        case "wait_agent", "write_stdin", "taskoutput", "task_output": return .waiting
        case "todowrite", "update_plan", "exitplanmode", "enterplanmode": return .planning
        case "bash", "exec_command", "shell", "shell_command":
            let command = (input["command"] as? String) ?? (input["cmd"] as? String) ?? ""
            return shell(command)
        default: return tool.isEmpty ? .thinking : .tool
        }
    }

    private static func shell(_ command: String) -> AgentCaption {
        let words = command.prefix(200).split(whereSeparator: \.isWhitespace).prefix(3).map(String.init)
        guard let executable = words.first else { return .running }
        if executable == "git" { return .versionControl }
        if ["cat", "head", "tail", "sed"].contains(executable) { return .reading }
        if ["rg", "grep", "find", "ls", "fd"].contains(executable) { return .searching }
        if ["pytest", "vitest", "jest", "xctest"].contains(executable) { return .testing }
        if executable == "xcodebuild" {
            return command.split(whereSeparator: \.isWhitespace).contains("test") ? .testing : .building
        }
        if ["make", "ninja", "swiftc"].contains(executable) { return .building }
        if ["swift", "cargo", "go", "npm", "pnpm", "yarn", "uv", "bun"].contains(executable) {
            if words.dropFirst().contains("test") || words.dropFirst().contains("pytest") { return .testing }
            if words.dropFirst().contains("build") { return .building }
        }
        return .running
    }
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
        if arguments[1] == "--agent-event", arguments.count == 2 {
            receiveAgentEvent()
            return
        }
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
        case "UserPromptSubmit", "SubagentStart":
            state = "work"
            detail = AgentCaption.thinking.rawValue
        case "PostToolUse", "PostToolUseFailure":
            state = "work"
            detail = AgentCaption.reviewing.rawValue
        case "PreToolUse":
            state = ["AskUserQuestion", "request_user_input"].contains(tool) ? "question" : "work"
            if state == "work" {
                detail = AgentCaption.action(tool: tool, input: json["tool_input"] as? [String: Any] ?? [:]).rawValue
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
        let parent = "\(arguments[2]):\(session)"
        let id = hash(agent.map { parent + ":agent:" + $0 } ?? parent)
        let now = Date()
        try? write(ScreenEvent(provider: arguments[2], id: id, state: state, detail: detail, date: now,
                               parentID: agent == nil ? nil : hash(parent),
                               turnStartedAt: event == "UserPromptSubmit" && agent == nil ? now : nil))
    }

    private static func receiveAgentEvent() {
        guard let data = readInput(), data.count <= 8192,
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let name = json["provider"] as? String,
              let provider = AgentProvider(name: name),
              let sourceID = json["id"] as? String, !sourceID.isEmpty, sourceID.utf8.count <= 256,
              let state = json["state"] as? String,
              ["idle", "work", "approval", "question", "attention", "done", "ended"].contains(state) else { return }
        let parent = (json["parent_id"] as? String).flatMap {
            $0.isEmpty || $0.utf8.count > 256 || $0 == sourceID ? nil : hash("\(provider.rawValue):\($0)")
        }
        let caption = (json["caption"] as? String).flatMap(AgentCaption.init(rawValue:)) ?? .thinking
        let now = Date()
        let startsTurn = state == "work" && parent == nil && json["starts_turn"] as? Bool == true
        try? write(ScreenEvent(provider: provider.rawValue, id: hash("\(provider.rawValue):\(sourceID)"),
                               state: state, detail: state == "work" ? caption.rawValue : "", date: now, parentID: parent,
                               turnStartedAt: startsTurn ? now : nil))
    }

    static func hash(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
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
