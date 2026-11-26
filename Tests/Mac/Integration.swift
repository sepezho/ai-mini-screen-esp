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
            let batch = EventInbox.drain()
            let now = Date()
            let expected = ["idle", "work", "work", "question", "work", "approval", "work", "ended", "approval", "done", "ended", "message"]
            precondition(batch.map(\.state) == expected, "Unexpected hook sequence")
            precondition(batch[0].id != "fixture-parent" && batch[0].id.count == 64)
            precondition(batch[0].id == batch[1].id && batch[2].id == batch[5].id && batch[2].id == batch[7].id && batch[0].id != batch[2].id)
            precondition(batch[3].detail.isEmpty && batch[5].detail.isEmpty)
            var display = SessionDisplay()
            display.consume(Array(batch.prefix(3)), now: now)
            precondition(display.frame(mode: .counts, mascot: true, now: now).status == "2 working")
            display.consume([batch[3]], now: now)
            precondition(display.frame(mode: .clock, mascot: true, now: now).status == "Question waiting")
            display.consume(Array(batch[4...6]), now: now)
            precondition(display.frame(mode: .activity, mascot: true, now: now).status == "Approval needed")
            display.consume([batch[7]], now: now)
            precondition(display.frame(mode: .activity, mascot: true, now: now).status == "Working")
            display.consume(Array(batch[8...10]), now: now)
            precondition(display.frame(mode: .activity, mascot: true, now: now).status == "Turn complete")
            let future = now.addingTimeInterval(11)
            display.consume([batch[11]], now: future)
            let frame = display.frame(mode: .message, mascot: true, now: future)
            precondition(frame.status == "New message" && frame.detail == "Ready | again")
            precondition(frame.event.split(separator: "|").count == 7)
            precondition(!frame.event.contains("AI Screen") && !frame.serial.contains("AI SCREEN"))
            precondition(display.frame(mode: .activity, mascot: false, now: future).status == "Idle")
            print("PASS lifecycle, nested agent counts, attention, completion, message, packet framing")
        }
    }
}
