import Foundation

enum CanvasSkillInstaller {
    private static let marker = "<!-- Managed by AI Screen -->"
    private static let placeholder = "@@AI_SCREEN_APP@@"

    enum Target: String {
        case claude, codex

        var skillsDirectory: URL {
            switch self {
            case .claude: skillsURL(environmentKey: "CLAUDE_CONFIG_DIR", defaultDirectory: ".claude")
            case .codex: skillsURL(environmentKey: "CODEX_HOME", defaultDirectory: ".codex")
            }
        }
    }

    static func prompt(for executable: URL) -> String {
        let app = shellQuote(executable.path)
        return """
        Install the bundled ai-screen skill for my current coding agent on this Mac.

        1. If this is Claude Code, run this exact command in the local terminal:
           \(app) --install-skill claude
           If this is Codex, run this exact command instead:
           \(app) --install-skill codex
           Keep the current agent's profile environment and install only for that agent. Use the bundled installer. If it reports a conflict with an existing custom skill, leave that skill intact and report the conflict.
        2. Verify the installer exited successfully and the SKILL.md path it printed exists. Run:
           \(app) --canvas status
        3. Tell me where the skill was installed and to select AI Canvas in the AI Screen menu. If the current session has not discovered the new skill, tell me to open a new session and ask it to use ai-screen.
        """
    }

    static func run(_ arguments: [String]) -> Int32 {
        do {
            guard arguments.count == 1, let target = Target(rawValue: arguments[0]) else {
                throw InstallerError("Use --install-skill claude or --install-skill codex.")
            }
            let destination = try install(for: target)
            FileHandle.standardOutput.write(Data((destination.path + "\n").utf8))
            return 0
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            return 1
        }
    }

    private static func install(for target: Target) throws -> URL {
        guard let executable = Bundle.main.executableURL,
              let resource = Bundle.main.url(forResource: "SKILL", withExtension: "md", subdirectory: "ai-screen")
        else {
            throw InstallerError("The app's AI Canvas skill bundle is missing.")
        }

        let template = try String(contentsOf: resource, encoding: .utf8)
        guard managed(template), template.contains(placeholder) else {
            throw InstallerError("The bundled AI Canvas skill template is invalid.")
        }
        let content = Data(template.replacingOccurrences(of: placeholder, with: shellQuote(executable.path)).utf8)
        return try write(content, inside: target.skillsDirectory)
    }

    private static func shellQuote(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func skillsURL(environmentKey: String, defaultDirectory: String) -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let value = ProcessInfo.processInfo.environment[environmentKey]
        let root = value.flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
            ?? home.appendingPathComponent(defaultDirectory, isDirectory: true)
        return root.appendingPathComponent("skills", isDirectory: true)
    }

    private static func write(_ content: Data, inside root: URL) throws -> URL {
        let manager = FileManager.default
        let folder = root.appendingPathComponent("ai-screen", isDirectory: true)
        let destination = folder.appendingPathComponent("SKILL.md")
        guard !isSymlink(folder), !isSymlink(destination) else {
            throw InstallerError("The custom ai-screen symlink is unchanged at \(folder.path).")
        }
        if manager.fileExists(atPath: destination.path) {
            let values = try destination.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values.isRegularFile == true, let size = values.fileSize, size <= 64 * 1024 else {
                throw InstallerError("A custom ai-screen skill already exists at \(destination.path).")
            }
            let existing = try Data(contentsOf: destination)
            guard let text = String(data: existing, encoding: .utf8), managed(text) else {
                throw InstallerError("A custom ai-screen skill already exists at \(destination.path).")
            }
            if existing != content {
                try content.write(to: destination, options: .atomic)
            }
        } else {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o700])
            let staged = folder.appendingPathComponent(".ai-screen-\(UUID().uuidString).tmp")
            defer { try? manager.removeItem(at: staged) }
            try content.write(to: staged, options: .withoutOverwriting)
            try manager.linkItem(at: staged, to: destination)
        }
        return destination
    }

    private static func isSymlink(_ url: URL) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    private static func managed(_ text: String) -> Bool {
        text.split(whereSeparator: \.isNewline).contains(Substring(marker))
    }

    private struct InstallerError: LocalizedError {
        let description: String
        init(_ description: String) { self.description = description }
        var errorDescription: String? { description }
    }
}
