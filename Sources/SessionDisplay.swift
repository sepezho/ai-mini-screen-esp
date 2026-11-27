import Foundation

enum DisplayMode: String, CaseIterable, Identifiable {
    case activity = "Activity"
    case compact = "Compact"
    case counts = "Counts"
    case clock = "Clock"
    case message = "Message"
    case limits = "Limits"
    case tokens = "Token usage"
    case canvas = "AI Canvas"

    var id: String { rawValue }
    var shortName: String { self == .tokens ? "Tokens" : rawValue }

    var icon: String {
        switch self {
        case .activity: "waveform"
        case .compact: "list.bullet"
        case .counts: "chart.bar.xaxis"
        case .clock: "clock"
        case .message: "text.alignleft"
        case .limits: "gauge.with.dots.needle.50percent"
        case .tokens: "chart.pie"
        case .canvas: "paintbrush.pointed"
        }
    }
}

enum CarouselSource: String, CaseIterable, Identifiable {
    case all = "All screens"
    case selected = "Selected"

    var id: String { rawValue }
}

struct ScreenRotation {
    static let intervalRange = 3...300

    private var modes: [DisplayMode] = []
    private var interval = 10
    private var startedAt: TimeInterval = 0
    private var startIndex = 0

    mutating func configure(modes: [DisplayMode], interval: Int, preferred: DisplayMode,
                            now: TimeInterval) {
        let interval = min(Self.intervalRange.upperBound, max(Self.intervalRange.lowerBound, interval))
        guard self.modes != modes || self.interval != interval else { return }
        self.modes = modes
        self.interval = interval
        select(preferred, now: now)
    }

    mutating func select(_ mode: DisplayMode, now: TimeInterval) {
        startIndex = modes.firstIndex(of: mode) ?? 0
        startedAt = now
    }

    func active(at now: TimeInterval, fallback: DisplayMode) -> DisplayMode {
        guard !modes.isEmpty else { return fallback }
        let turns = Int(max(0, now - startedAt) / Double(interval))
        return modes[(startIndex + turns) % modes.count]
    }
}

enum AgentProvider: String {
    case claude = "Claude"
    case openAI = "Codex"

    init?(name: String, model: String = "") {
        let model = model.lowercased().split(separator: "/").last.map(String.init) ?? ""
        if model.hasPrefix("claude-") || model.hasPrefix("fable-") { self = .claude; return }
        if model.hasPrefix("gpt-") || model.hasPrefix("codex") ||
            ["o1", "o3", "o4"].contains(where: { model == $0 || model.hasPrefix($0 + "-") }) {
            self = .openAI
            return
        }
        switch name.lowercased() {
        case "claude", "claudeagent", "claude code", "claude-code", "anthropic": self = .claude
        case "codex", "openai", "openai codex", "openai-codex": self = .openAI
        default: return nil
        }
    }

    var wireCode: String { self == .claude ? "C" : "O" }
}

struct AgentRow {
    let provider: AgentProvider
    let number: Int
    let caption: String
}

struct AgentPage {
    static let size = 4
    var claude = 0
    var openAI = 0
    var claudeSubagents = 0
    var openAISubagents = 0
    var page = 1
    var pages = 1
    var rows: [AgentRow] = []
}

struct HarnessSnapshot: Sendable {
    var events: [ScreenEvent] = []
    var aliases: Set<String> = []
}

struct SessionDisplay {
    private struct Session {
        let provider: AgentProvider
        let number: Int
        var event: ScreenEvent

        var isWaiting: Bool { ["approval", "question", "attention"].contains(event.state) }
        var isWorking: Bool { event.state == "work" }

        var caption: String {
            switch event.state {
            case "approval": "Approval needed"
            case "question": "Question waiting"
            case "attention": "Needs attention"
            case "done": "Turn complete"
            case "work": (AgentCaption(rawValue: event.detail) ?? AgentCaption.action(tool: event.detail)).rawValue
            default: "Idle"
            }
        }

        var priority: Int { isWaiting ? 0 : isWorking ? 1 : 2 }
    }

    private var sessions: [String: Session] = [:]
    private var nextNumber = 1
    private var harnessIDs: Set<String> = []
    private var harnessAliases: Set<String> = []
    private var note: String?
    private var completion: ScreenEvent?
    private(set) var newestObservedTurn: Date?

    mutating func consume(_ events: [ScreenEvent], now: Date) {
        for event in events where now.timeIntervalSince(event.date) < 900 {
            if event.state == "message" {
                note = event.detail
                continue
            }
            guard let provider = AgentProvider(rawValue: event.provider) else { continue }
            if let current = sessions[event.id], current.event.date > event.date { continue }
            if let started = event.turnStartedAt, started <= now, started > (newestObservedTurn ?? .distantPast) {
                newestObservedTurn = started
            }
            if event.state == "ended" {
                sessions.removeValue(forKey: event.id)
                sessions = sessions.filter { $0.value.event.parentID != event.id }
                continue
            }
            if event.state == "done", now.timeIntervalSince(event.date) < 10 { completion = event }
            if event.state == "work", completion?.id == event.id { completion = nil }
            if var session = sessions[event.id] {
                session.event = event
                sessions[event.id] = session
            } else if sessions.count < 9999 {
                let occupied = Set(sessions.values.map(\.number))
                while occupied.contains(nextNumber) { advanceNumber() }
                sessions[event.id] = Session(provider: provider, number: nextNumber, event: event)
                advanceNumber()
            }
        }
        sessions = sessions.filter { now.timeIntervalSince($0.value.event.date) < 900 }
        if let completion, now.timeIntervalSince(completion.date) >= 10 { self.completion = nil }
    }

    mutating func replaceHarness(_ snapshot: HarnessSnapshot, now: Date) {
        let incoming = Set(snapshot.events.map(\.id))
        for id in harnessIDs.subtracting(incoming) { sessions.removeValue(forKey: id) }
        harnessIDs = incoming
        harnessAliases = snapshot.aliases
        consume(snapshot.events, now: now)
    }

    private mutating func advanceNumber() { nextNumber = nextNumber == 9999 ? 1 : nextNumber + 1 }

    func frame(mode: DisplayMode, mascot: Bool, now: Date, showSubagents: Bool = true, allowInterruptions: Bool = true, limitLines: [String] = [], tokenLines: [String] = []) -> ScreenFrame {
        let values = sessions.values.filter { !harnessAliases.contains($0.event.id) }.sorted { ($0.priority, $0.number) < ($1.priority, $1.number) }
        let waiting = values.filter(\.isWaiting)
        let working = values.filter(\.isWorking)
        let count = "\(working.count) working  \(waiting.count) waiting"
        let claude = values.filter { $0.provider == .claude }.count
        let codex = values.count - claude

        let pages = max(1, (values.count + AgentPage.size - 1) / AgentPage.size)
        let page = Int(max(0, now.timeIntervalSinceReferenceDate) / 5) % pages
        let rows = values.dropFirst(page * AgentPage.size).prefix(AgentPage.size).map {
            AgentRow(provider: $0.provider, number: $0.number, caption: $0.caption)
        }
        let children = values.filter { $0.event.parentID != nil }
        let claudeChildren = children.filter { $0.provider == .claude }.count
        let agents = AgentPage(claude: claude, openAI: codex, claudeSubagents: claudeChildren,
                               openAISubagents: children.count - claudeChildren,
                               page: page + 1, pages: pages, rows: rows)

        func frame(_ title: String, _ status: String, _ detail: String,
                   color: Int = 2, footer: String? = nil) -> ScreenFrame {
            ScreenFrame(title: title, status: status, detail: detail, footer: footer ?? count,
                        color: color, mascot: mascot, agents: agents, showSubagents: showSubagents)
        }

        if mode == .activity || mode == .compact {
            let tone = !waiting.isEmpty ? 3 : !working.isEmpty ? 4 : 2
            return frame(mode == .compact ? "Compact roster" : "Agent roster", count, "", color: tone)
        }
        if allowInterruptions && (mode == .clock || mode == .message) {
            if let first = waiting.first {
                return frame(first.provider.rawValue, first.caption, "Open the agent's terminal to respond.", color: 3)
            }
            if let completion {
                return frame(completion.provider, "Turn complete", "Ready for the next task.", color: 4)
            }
        }
        switch mode {
        case .message:
            return frame("Message", note == nil ? "Ready" : "New message",
                         note ?? "Send a note from the menu bar.")
        case .clock:
            let time = now.formatted(.dateTime.hour().minute().locale(Locale(identifier: "en_GB")))
            let date = now.formatted(.dateTime.weekday().month(.abbreviated).day().locale(Locale(identifier: "en_US")))
            return frame("Local time", time, date)
        case .limits:
            return frame("Limits", "Remaining by window", limitLines.prefix(5).joined(separator: "~"),
                         footer: "Subscription usage")
        case .tokens:
            return frame("Token usage", "Local usage", tokenLines.prefix(5).joined(separator: "~"),
                         footer: "Observed token counts")
        case .canvas:
            if let first = waiting.first {
                return frame(first.provider.rawValue, first.caption,
                             "Open the agent session to respond.", color: 3)
            }
            if let first = working.first {
                return frame(first.provider.rawValue, first.caption,
                             "Agent \(first.number) is working.", color: 4)
            }
            if let completion, !harnessAliases.contains(completion.id) {
                return frame(completion.provider, "Turn complete",
                             "Ready for the next task.", color: 4)
            }
            return frame("AI Canvas", "Ready", "Waiting for agent activity.")
        case .counts, .activity, .compact:
            return frame("Active agents", "\(values.count) open", "Claude  \(claude)   Codex  \(codex)",
                         footer: count)
        }
    }
}
