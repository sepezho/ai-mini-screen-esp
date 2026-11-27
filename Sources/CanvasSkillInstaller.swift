import Darwin
import Foundation

enum CanvasSkillInstaller {
    private static let marker = "<!-- Managed by AI Screen -->"
    private static let placeholder = "@@AI_SCREEN_APP@@"
    private static let rulesStart = "<!-- AI Screen skill: begin -->"
    private static let rulesEnd = "<!-- AI Screen skill: end -->"

    enum Target: String {
        case claude, codex

        var profileDirectory: URL {
            switch self {
            case .claude: profileURL(environmentKey: "CLAUDE_CONFIG_DIR", defaultDirectory: ".claude")
            case .codex: profileURL(environmentKey: "CODEX_HOME", defaultDirectory: ".codex")
            }
        }
    }

    static func prompt(for executable: URL) -> String {
        let app = shellQuote(executable.path)
        return """
        Install the bundled ai-screen skill, profile instructions, and local activity hooks for my current coding agent on this Mac.

        1. Run the command for this agent in its local terminal and keep its current profile environment.
           For Claude Code, run
           \(app) --install-skill claude
           For Codex, run
           \(app) --install-skill codex
           If the installer reports a conflict, keep the existing files and report which path needs review.
        2. Verify the command succeeded, the printed SKILL.md exists, and the AI Screen block is in the profile instructions. Claude Code uses CLAUDE.md. Codex uses AGENTS.override.md when it is non-empty, otherwise AGENTS.md. Run \(app) --canvas status.
        3. Tell me the two installed paths and that a new session loads the profile instructions and skill. In Codex, review and trust the AI Screen hooks in /hooks if prompted. Select AI Canvas in the menu to see progress updates.
        """
    }

    static func run(_ arguments: [String], configureHooks: ((Target) throws -> Void)? = nil) -> Int32 {
        do {
            guard arguments.count == 1, let target = Target(rawValue: arguments[0]) else {
                throw InstallerError("Use --install-skill claude or --install-skill codex.")
            }
            let (skill, rules) = try install(for: target)
            do { try configureHooks?(target) }
            catch {
                throw InstallerError("Installed \(skill.path) and updated \(rules.path). Hook setup failed. \(error.localizedDescription)")
            }
            FileHandle.standardOutput.write(Data((skill.path + "\n").utf8))
            return 0
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            return 1
        }
    }

    private static func install(for target: Target) throws -> (URL, URL) {
        guard let executable = Bundle.main.executableURL,
              let resource = Bundle.main.url(forResource: "SKILL", withExtension: "md", subdirectory: "ai-screen")
        else {
            throw InstallerError("The app's AI Canvas skill bundle is missing.")
        }

        let template = try String(contentsOf: resource, encoding: .utf8)
        guard template.split(whereSeparator: \.isNewline).contains(Substring(marker)),
              template.contains(placeholder) else {
            throw InstallerError("The bundled AI Canvas skill template is invalid.")
        }
        let content = Data(template.replacingOccurrences(of: placeholder, with: shellQuote(executable.path)).utf8)
        let profile = target.profileDirectory
        let folder = profile.appendingPathComponent("skills/ai-screen", isDirectory: true)
        let skill = folder.appendingPathComponent("SKILL.md")
        guard !isSymlink(folder), !isSymlink(skill) else {
            throw InstallerError("A custom ai-screen symlink already exists at \(folder.path).")
        }
        let existingSkill = try readFile(at: skill)
        if let existingSkill {
            guard existingSkill.count <= 64 * 1024,
                  let text = String(data: existingSkill, encoding: .utf8),
                  text.split(whereSeparator: \.isNewline).contains(Substring(marker)) else {
                throw InstallerError("A custom ai-screen skill already exists at \(skill.path).")
            }
        }

        let rules = try profileInstructions(for: target, in: profile)
        let existingRules = try readFile(at: rules)
        let updatedRules = try profileRules(original: existingRules, at: rules, skill: skill)

        try save(content, replacing: existingSkill, at: skill)
        try save(updatedRules, replacing: existingRules, at: rules)
        return (skill, rules)
    }

    private static func shellQuote(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func profileURL(environmentKey: String, defaultDirectory: String) -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let value = ProcessInfo.processInfo.environment[environmentKey]
        return value.flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
            ?? home.appendingPathComponent(defaultDirectory, isDirectory: true)
    }

    private static func profileInstructions(for target: Target, in profile: URL) throws -> URL {
        switch target {
        case .claude:
            return profile.appendingPathComponent("CLAUDE.md")
        case .codex:
            let override = profile.appendingPathComponent("AGENTS.override.md")
            if let data = try readFile(at: override),
               !String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return override
            }
            return profile.appendingPathComponent("AGENTS.md")
        }
    }

    private static func profileRules(original: Data?, at url: URL, skill: URL) throws -> Data {
        let existing = original ?? Data()
        guard var text = String(data: existing, encoding: .utf8) else {
            throw InstallerError("Profile instructions must be UTF-8 at \(url.path).")
        }
        let lineEnd = text.contains("\r\n") ? "\r\n" : "\n"
        let block = [
            rulesStart,
            "## AI Screen",
            "",
            "Use the ai-screen skill for each task on this Mac. If discovery is unavailable, read the installed skill at \(skill.path).",
            "Publish local display updates when work starts, at meaningful milestones, when blocked or awaiting approval, and at completion. Use the lightweight local scene for routine updates. Follow the skill's delegation and privacy guidance.",
            rulesEnd
        ].joined(separator: lineEnd)

        let markers = ruleMarkers(in: text)
        if markers.isEmpty {
            if !text.isEmpty {
                if text.last?.isNewline != true { text += lineEnd }
                text += lineEnd
            }
            text += block + lineEnd
        } else {
            guard markers.count == 2, text[markers[0]] == rulesStart, text[markers[1]] == rulesEnd else {
                throw InstallerError("The AI Screen profile block is incomplete or repeated at \(url.path).")
            }
            text.replaceSubrange(markers[0].lowerBound..<markers[1].upperBound, with: block)
        }
        return Data(text.utf8)
    }

    private static func ruleMarkers(in text: String) -> [Range<String.Index>] {
        var markers: [Range<String.Index>] = []
        var start = text.startIndex
        while start < text.endIndex {
            let end = text[start...].firstIndex(where: \.isNewline) ?? text.endIndex
            let range = start..<end
            if text[range] == rulesStart || text[range] == rulesEnd { markers.append(range) }
            start = end == text.endIndex ? end : text.index(after: end)
        }
        return markers
    }

    private static func readFile(at url: URL) throws -> Data? {
        let manager = FileManager.default
        guard !isSymlink(url) else {
            throw InstallerError("Cannot safely update the symlink at \(url.path).")
        }
        guard manager.fileExists(atPath: url.path) else { return nil }
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw InstallerError("Expected a regular file at \(url.path).")
        }
        return try Data(contentsOf: url)
    }

    private static func save(_ content: Data, replacing original: Data?, at url: URL) throws {
        guard content != original else { return }
        let manager = FileManager.default
        let folder = url.deletingLastPathComponent()
        try manager.createDirectory(at: folder, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        let staged = folder.appendingPathComponent(".ai-screen-\(UUID().uuidString).tmp")
        defer { try? manager.removeItem(at: staged) }
        let permissions = (try? manager.attributesOfItem(atPath: url.path)[.posixPermissions]) ?? 0o600
        guard manager.createFile(atPath: staged.path, contents: content,
                                 attributes: [.posixPermissions: permissions]) else {
            throw InstallerError("Cannot stage the update for \(url.path).")
        }
        if let original {
            guard try readFile(at: url) == original else {
                throw InstallerError("The profile file changed during installation at \(url.path).")
            }
            guard rename(staged.path, url.path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } else {
            try manager.linkItem(at: staged, to: url)
        }
    }

    private static func isSymlink(_ url: URL) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    private struct InstallerError: LocalizedError {
        let description: String
        init(_ description: String) { self.description = description }
        var errorDescription: String? { description }
    }
}
