import Foundation

enum DisplayMode: String, CaseIterable, Identifiable {
    case activity = "Activity"
    case counts = "Counts"
    case clock = "Clock"
    case message = "Message"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .activity: "waveform"
        case .counts: "chart.bar.xaxis"
        case .clock: "clock"
        case .message: "text.alignleft"
        }
    }
}

struct SessionDisplay {
    private var sessions: [String: ScreenEvent] = [:]
    private var note: String?
    private var completion: ScreenEvent?

    mutating func consume(_ events: [ScreenEvent], now: Date) {
        for event in events where now.timeIntervalSince(event.date) < 900 {
            switch event.state {
            case "message":
                note = event.detail
            case "ended":
                sessions.removeValue(forKey: event.id)
            case "done":
                if now.timeIntervalSince(event.date) < 10 { completion = event }
                sessions[event.id] = event
            default:
                if event.state == "work", completion?.id == event.id { completion = nil }
                sessions[event.id] = event
            }
        }
        sessions = sessions.filter { now.timeIntervalSince($0.value.date) < 900 }
        if let completion, now.timeIntervalSince(completion.date) >= 10 { self.completion = nil }
    }

    func frame(mode: DisplayMode, mascot: Bool, now: Date) -> ScreenFrame {
        let values = sessions.values.sorted { $0.date > $1.date }
        let waiting = values.filter { ["approval", "question", "attention"].contains($0.state) }
        let working = values.filter { $0.state == "work" }
        let count = "\(working.count) working  \(waiting.count) waiting"
        let phase = Int(now.timeIntervalSinceReferenceDate.rounded(.down)) % 10

        func frame(_ title: String, _ status: String, _ detail: String,
                   color: Int = 2, footer: String? = nil) -> ScreenFrame {
            ScreenFrame(title: title, status: status, detail: detail, footer: footer ?? count,
                        color: color, mascot: mascot, phase: phase)
        }

        if let first = waiting.first {
            let status = first.state == "approval" ? "Approval needed" :
                first.state == "question" ? "Question waiting" : "Needs attention"
            return frame(first.provider, status, "Open the agent's terminal to respond.", color: 3)
        }
        if let completion {
            return frame(completion.provider, "Turn complete", "Ready for the next task.", color: 4)
        }
        switch mode {
        case .message:
            return frame("Message", note == nil ? "Ready" : "New message",
                         note ?? "Send a note from the menu bar.")
        case .clock:
            let time = now.formatted(.dateTime.hour().minute().locale(Locale(identifier: "en_GB")))
            let date = now.formatted(.dateTime.weekday().month(.abbreviated).day().locale(Locale(identifier: "en_US")))
            return frame("Local time", time, date)
        case .counts:
            let claude = working.filter { $0.provider == "Claude" }.count
            let codex = working.filter { $0.provider == "Codex" }.count
            return frame("Active agents", "\(working.count) working", "Claude  \(claude)   Codex  \(codex)",
                         footer: "\(values.count) recent sessions")
        case .activity:
            if let first = working.first {
                return frame(first.provider, "Working", first.detail.isEmpty ? "Processing request" : first.detail, color: 4)
            }
            return frame("Agent activity", "Idle", "Waiting for agents")
        }
    }
}
