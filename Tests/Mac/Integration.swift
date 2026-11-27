import Foundation

@main
struct Integration {
    static func main() throws {
        let args = CommandLine.arguments
        switch args.dropFirst().first {
        case "configure":
            for provider in ["Claude", "Codex"] {
                try EventInbox.configure(provider: provider, enabled: true)
                try EventInbox.configure(provider: provider, enabled: true)
                let installed = try EventInbox.isInstalled(provider: provider)
                precondition(installed)
            }
        case "remove":
            for provider in ["Claude", "Codex"] {
                try EventInbox.configure(provider: provider, enabled: false)
                let installed = try EventInbox.isInstalled(provider: provider)
                precondition(!installed)
            }
        case "usb":
            let device = SerialScreens()
            let deadline = Date().addingTimeInterval(5)
            let frame = SessionDisplay().frame(mode: .activity, mascot: true, now: Date())
            while Date() < deadline {
                let result = DispatchSemaphore(value: 0)
                device.update(frame: frame) { ready, _, _ in
                    if !ready.isEmpty {
                        print("PASS physical USB handshake and frame write")
                        exit(0)
                    }
                    result.signal()
                }
                result.wait()
                Thread.sleep(forTimeInterval: 0.2)
            }
            FileHandle.standardError.write(Data("No configured USB display replied.\n".utf8))
            exit(1)
        case "--hook", "--message":
            EventInbox.receive(args)
        default:
            verifyHookEvents(EventInbox.drain())
            verifyRosterPaging()
            verifyRotation()
            verifyGeometry()
            verifyAutomaticCanvasActivity()
            verifyDisplayOrientation()
            SerialScreens.verifyCanvasTransport(frame: SessionDisplay().frame(mode: .activity, mascot: true, now: Date()))
            try verifyUsageReader()
            print("PASS hook lifecycle, carousel, geometry, Canvas ACK transport, usage freshness, privacy and packet framing")
        }
    }

    static func verifyHookEvents(_ batch: [ScreenEvent]) {
        let now = Date()
        let expected = ["idle", "work", "work", "work", "question", "work", "approval", "work",
                        "ended", "idle", "work", "approval", "done", "ended", "message", "work", "ended"]
        precondition(batch.map(\.state) == expected, "Unexpected hook sequence")
        let parent = batch[0].id
        let child = batch[3].id
        precondition(parent.count == 64 && child.count == 64 && parent != child)
        precondition(batch[1].id == parent && batch[2].id == parent && batch[4].id == parent)
        precondition([batch[3], batch[6], batch[8]].allSatisfy { $0.id == child && $0.parentID == parent })
        precondition(batch[9].id != parent && batch[9].id == batch[10].id)
        precondition(batch[2].detail == "Reading files" && batch[10].detail == "Running tests")
        precondition(batch[4].detail.isEmpty && batch[6].detail.isEmpty)

        var display = SessionDisplay()
        display.consume(Array(batch.prefix(4)), now: now)
        let initial = display.frame(mode: .activity, mascot: true, now: now)
        precondition(initial.title == "Agent roster" && initial.status == "2 working  0 waiting")
        precondition(initial.agents.claude == 2 && initial.agents.openAI == 0)
        precondition(initial.agents.claudeSubagents == 1 && initial.agents.openAISubagents == 0)
        precondition(initial.event == "AI3|4|1|Agent roster|2 working  0 waiting||2 working  0 waiting|2|0|1|1|1|0|1|C01:Reading files|C02:Thinking\n")
        precondition(initial.agents.rows.map(\.caption) == ["Reading files", "Thinking"])

        display.consume([batch[4]], now: now)
        precondition(display.frame(mode: .clock, mascot: true, now: now).status == "Question waiting")
        precondition(display.frame(mode: .clock, mascot: true, now: now, allowInterruptions: false).title == "Local time")

        display.consume(Array(batch[5...7]), now: now)
        let attention = display.frame(mode: .activity, mascot: true, now: now)
        precondition(attention.agents.rows.first?.caption == "Approval needed")
        precondition(attention.status == "1 working  1 waiting" && attention.color == 3)
        precondition(attention.agents.rows.last?.number == initial.agents.rows.first?.number)

        display.consume(Array(batch[8...10]), now: now)
        let mixed = display.frame(mode: .activity, mascot: true, now: now)
        precondition(mixed.agents.claude == 1 && mixed.agents.openAI == 1)
        precondition(mixed.agents.rows.map(\.provider) == [.claude, .openAI])
        precondition(mixed.agents.rows.map(\.caption) == ["Reviewing results", "Running tests"])
        precondition(mixed.event == "AI3|4|1|Agent roster|2 working  0 waiting||2 working  0 waiting|1|1|1|1|0|0|1|C01:Reviewing results|O03:Running tests\n")
        precondition(mixed.rosterEventV2 == "AI2|4|1|Agent roster|2 working  0 waiting||2 working  0 waiting|1|1|1|1|C01:Reviewing results|O03:Running tests\n")
        precondition(mixed.legacyEvent == "AI1|4|0|Claude|Reviewing results||2 working  0 waiting\n")
        precondition(mixed.serial.contains("Claude 1  Reviewing results") && mixed.serial.contains("Codex 3  Running tests"))

        display.consume(Array(batch[11...13]), now: now)
        let done = display.frame(mode: .activity, mascot: true, now: now)
        precondition(done.agents.claude == 0 && done.agents.openAI == 1)
        precondition(done.agents.rows.first?.caption == "Turn complete")
        precondition(display.frame(mode: .clock, mascot: true, now: now).status == "Turn complete")

        let future = now.addingTimeInterval(11)
        display.consume([batch[14]], now: future)
        let message = display.frame(mode: .message, mascot: false, now: future)
        precondition(message.status == "New message" && message.detail == "Ready | again")
        precondition(message.event.split(separator: "|", omittingEmptySubsequences: false).count == 15)
        precondition(message.event.contains("Ready ? again") && !message.event.contains("AI Screen"))
        let idle = display.frame(mode: .counts, mascot: false, now: future)
        precondition(idle.status == "1 open" && idle.footer == "0 working  0 waiting")

        let codexChild = batch[15]
        precondition(codexChild.parentID == batch[9].id && batch[16].id == codexChild.id)
        precondition(codexChild.id != batch[9].id && codexChild.id != child)
        display.consume([codexChild], now: now)
        let descendants = display.frame(mode: .counts, mascot: false, now: now, showSubagents: false)
        precondition(descendants.agents.openAI == 2 && descendants.agents.openAISubagents == 1)
        precondition(descendants.agents.claudeSubagents == 0 && !descendants.showSubagents)
        let fields = descendants.event.split(separator: "|", omittingEmptySubsequences: false)
        precondition(Array(fields[11...13]) == ["0", "1", "0"])
        display.consume([batch[16]], now: now)
        precondition(display.frame(mode: .counts, mascot: false, now: now).agents.openAISubagents == 0)
    }

    static func verifyRosterPaging() {
        let start = Date(timeIntervalSinceReferenceDate: 10)
        func event(_ id: String, _ provider: String, _ state: String,
                   detail: String = "", parent: String? = nil, date: Date? = nil) -> ScreenEvent {
            ScreenEvent(provider: provider, id: id, state: state, detail: detail,
                        date: date ?? start, parentID: parent)
        }

        var display = SessionDisplay()
        display.consume([
            event("parent", "Claude", "work", detail: "apply_patch"),
            event("openai-1", "Codex", "work", detail: "Reading files"),
            event("openai-2", "Codex", "idle"),
            event("child-1", "Claude", "idle", parent: "parent"),
            event("child-2", "Claude", "work", detail: "Bash", parent: "parent"),
            event("unsupported", "Other", "work"),
        ], now: start)

        let compact = display.frame(mode: .compact, mascot: true, now: start)
        precondition(compact.title == "Compact roster" && compact.event.contains("|Compact roster|"))
        precondition(compact.rosterEventV2.hasPrefix("AI2|4|0|Agent roster|"))
        precondition(!compact.legacyEvent.contains("Compact roster"))

        let first = display.frame(mode: .activity, mascot: false, now: start)
        let second = display.frame(mode: .activity, mascot: false, now: start.addingTimeInterval(5))
        precondition(first.agents.page == 1 && second.agents.page == 2)
        precondition(first.agents.pages == 2 && second.agents.pages == 2)
        precondition(first.agents.claude == 3 && first.agents.openAI == 2)
        precondition(first.agents.claudeSubagents == 2 && first.agents.openAISubagents == 0)
        precondition(first.agents.rows.map(\.number) == [1, 2, 5, 3])
        precondition(first.agents.rows.map(\.caption) == ["Editing code", "Reading files", "Running command", "Idle"])
        precondition(second.agents.rows.map(\.number) == [4] && second.agents.rows.first?.caption == "Idle")

        let ended = start.addingTimeInterval(10)
        display.consume([event("parent", "Claude", "ended", date: ended)], now: ended)
        let remaining = display.frame(mode: .activity, mascot: false, now: ended)
        precondition(remaining.agents.claude == 0 && remaining.agents.openAI == 2)
        precondition(remaining.agents.claudeSubagents == 0 && remaining.agents.openAISubagents == 0)
        precondition(remaining.agents.rows.map(\.number) == [2, 3])

        let expired = start.addingTimeInterval(901)
        display.consume([], now: expired)
        let empty = display.frame(mode: .activity, mascot: false, now: expired)
        precondition(empty.agents.rows.isEmpty && empty.agents.openAI == 0 && empty.agents.pages == 1)
    }

    static func verifyRotation() {
        var rotation = ScreenRotation()
        let all = DisplayMode.allCases
        let selected: [DisplayMode] = [.activity, .clock]
        precondition(rotation.active(at: 99, fallback: .counts) == .counts)

        rotation.configure(modes: all, interval: 5, preferred: .clock, now: 100)
        let start = all.firstIndex(of: .clock)!
        precondition(rotation.active(at: 104.999, fallback: .activity) == .clock)
        for hop in 1...(all.count * 2) {
            precondition(rotation.active(at: 100 + Double(hop * 5), fallback: .counts) == all[(start + hop) % all.count])
        }
        rotation.configure(modes: all, interval: 5, preferred: .activity, now: 104)
        precondition(rotation.active(at: 105, fallback: .counts) == all[(start + 1) % all.count])

        rotation.configure(modes: selected, interval: 7, preferred: .message, now: 200)
        precondition(rotation.active(at: 206.999, fallback: .message) == .activity)
        precondition(rotation.active(at: 207, fallback: .message) == .clock)
        rotation.select(.clock, now: 209)
        precondition(rotation.active(at: 215.999, fallback: .message) == .clock)
        precondition(rotation.active(at: 216, fallback: .message) == .activity)

        rotation.configure(modes: [], interval: 7, preferred: .clock, now: 220)
        precondition(rotation.active(at: 800, fallback: .message) == .message)
        rotation.configure(modes: selected, interval: 7, preferred: .clock, now: 800)
        precondition(rotation.active(at: 806.999, fallback: .message) == .clock)
        precondition(rotation.active(at: 807, fallback: .message) == .activity)

        rotation.configure(modes: selected, interval: 0, preferred: .activity, now: 900)
        precondition(rotation.active(at: 903, fallback: .message) == .clock)
        rotation.configure(modes: selected, interval: 999, preferred: .activity, now: 1000)
        precondition(rotation.active(at: 1299.999, fallback: .message) == .activity)
        precondition(rotation.active(at: 1300, fallback: .message) == .clock)
        rotation.configure(modes: [.clock], interval: 7, preferred: .activity, now: 1400)
        precondition(rotation.active(at: 1937, fallback: .message) == .clock)
    }

    static func verifyDisplayOrientation() {
        var angle = DisplayOrientation.upright
        for degrees in [90, 180, 270, 0] {
            angle = angle.clockwise
            precondition(angle.rawValue == degrees)
            precondition(DisplayOrientation(reply: "ROTATION|\(degrees)") == angle)
            precondition(angle.command == "\nROTATE|\(degrees)\n")
        }
        for invalid in ["ROTATION|ERR", "ROTATION|360", "ROTATION|-90", "ROTATION|090", "ROTATION|90|0", "ROTATE|90"] {
            precondition(DisplayOrientation(reply: invalid) == nil)
        }
        for profile in BoardProfile.supported {
            let rotated = DisplayRole(line: "ROLE=aiscreen3|\(profile.id)|\(profile.height)|\(profile.width)")
            precondition(rotated?.profile == profile)
        }
    }

    static func verifyAutomaticCanvasActivity() {
        let now = Date()
        var display = SessionDisplay()
        func event(_ state: String, _ detail: String = "") -> ScreenEvent {
            ScreenEvent(provider: "Codex", id: "canvas-fixture", state: state, detail: detail, date: now)
        }
        precondition(display.frame(mode: .canvas, mascot: true, now: now).status == "Ready")
        display.consume([event("work", AgentCaption.testing.rawValue)], now: now)
        precondition(display.frame(mode: .canvas, mascot: true, now: now).status == "Running tests")
        display.consume([event("approval")], now: now)
        precondition(display.frame(mode: .canvas, mascot: true, now: now).status == "Approval needed")
        display.consume([event("done")], now: now)
        precondition(display.frame(mode: .canvas, mascot: true, now: now).status == "Turn complete")
    }

    static func verifyGeometry() {
        let frame = SessionDisplay().frame(mode: .activity, mascot: false, now: Date())
        let profiles = BoardProfile.supported
        precondition(!profiles.isEmpty && Set(profiles.map(\.id)).count == profiles.count)
        for profile in profiles {
            let role = DisplayRole(line: "ROLE=aiscreen3|\(profile.id)|\(profile.width)|\(profile.height)")
            precondition(role?.profile == profile)
            precondition(role?.dimensions == "\(profile.width) × \(profile.height)")
            precondition(role?.packet(for: frame) == frame.event)
        }
        let unknown = DisplayRole(line: "ROLE=aiscreen3|future-lcd-board|172|320")
        precondition(unknown == .current(boardID: "future-lcd-board", width: 172, height: 320))
        precondition(unknown?.profile == nil && unknown?.dimensions == "172 × 320")
        precondition(unknown?.packet(for: frame) == frame.event)

        let known = profiles[0]
        let wrongDimensions = DisplayRole(line: "ROLE=aiscreen3|\(known.id)|\(known.width + 1)|\(known.height)")
        precondition(wrongDimensions != nil && wrongDimensions?.profile == nil)
        for invalid in [
            "ROLE=aiscreen3", "ROLE=aiscreen3||240|240", "ROLE=aiscreen3|path/board|240|240",
            "ROLE=aiscreen3|invalid|24|240", "ROLE=aiscreen3|invalid|240|1025", "ROLE=aiscreen3|invalid|abc|240",
            "ROLE=aiscreen3|invalid|-1|240", "ROLE=aiscreen3|invalid|240|240|extra",
            "ROLE=aiscreen3|\(String(repeating: "a", count: 65))|240|240", "ROLE=anything",
        ] {
            precondition(DisplayRole(line: invalid) == nil, "Accepted malformed geometry: \(invalid)")
        }

        precondition(DisplayRole(line: "ROLE=aiscreen2")?.packet(for: frame) == frame.rosterEventV2)
        precondition(DisplayRole(line: "ROLE=aiscreen")?.packet(for: frame) == frame.legacyEvent)
        precondition(DisplayRole(line: "ROLE=uni")?.packet(for: frame) == frame.serial)
    }
}
