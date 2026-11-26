import AppKit
import ServiceManagement
import SwiftUI

@MainActor
final class ScreenModel: ObservableObject {
    @Published private(set) var ports: [String] = []
    @Published private(set) var candidates: [USBDevice] = []
    @Published private(set) var flashing = false
    @Published private(set) var suggestedPort: USBDevice?
    @Published private(set) var installedHooks = Set<String>()
    @Published var message = ""
    @Published var notice = ""
    @Published private(set) var login = SMAppService.mainApp.status == .enabled
    @Published var mode: DisplayMode {
        didSet { defaults.set(mode.rawValue, forKey: "screenMode"); tick() }
    }
    @Published var mascot: Bool {
        didSet { defaults.set(mascot, forKey: "showMascot"); tick() }
    }

    private let defaults: UserDefaults
    private var display = SessionDisplay()
    private var suggestedPorts = Set<USBDevice>()
    private let serial = SerialScreens()
    private var timer: Timer?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        mode = DisplayMode(rawValue: defaults.string(forKey: "screenMode") ?? "") ?? .activity
        mascot = defaults.object(forKey: "showMascot") as? Bool ?? true
        let timer = Timer(timeInterval: 0.75, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        refreshSettings()
        tick()
    }

    func refreshSettings() {
        let current = Set(["Claude", "Codex"].filter { (try? EventInbox.isInstalled(provider: $0)) == true })
        if installedHooks != current { installedHooks = current }
        let enabled = SMAppService.mainApp.status == .enabled
        if login != enabled { login = enabled }
    }

    private func tick() {
        #if AISCREEN_TEST
        if ProcessInfo.processInfo.environment["AISCREEN_TEST_SCREENSHOTS"] != nil {
            if ports.isEmpty {
                ports = ["/dev/cu.usbmodem-fixture"]
                candidates = [USBDevice(path: ports[0], id: 1)]
            }
            return
        }
        #endif
        let now = Date()
        let events = EventInbox.drain()
        display.consume(events, now: now)
        if mode != .message, events.contains(where: { $0.state == "message" && now.timeIntervalSince($0.date) < 900 }) {
            mode = .message
            return
        }
        serial.update(frame: display.frame(mode: mode, mascot: mascot, now: now)) { [weak self] ports, candidates, unrecognized in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.ports != ports { self.ports = ports }
                if self.candidates != candidates { self.candidates = candidates }
                self.suggestedPorts.formIntersection(candidates)
                if let suggestedPort = self.suggestedPort, !candidates.contains(suggestedPort) {
                    self.suggestedPort = nil
                }
                if !self.flashing, self.suggestedPort == nil,
                   let port = unrecognized.first(where: { !self.suggestedPorts.contains($0) }) {
                    self.suggestedPorts.insert(port)
                    self.suggestedPort = port
                }
            }
        }
    }

    func showMessage() {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let now = Date()
        display.consume([ScreenEvent(provider: "Local", id: "message", state: "message",
                                     detail: String(text.prefix(104)), date: now)], now: now)
        message = ""
        if mode == .message { tick() } else { mode = .message }
    }

    func configure(_ provider: String, enabled: Bool) {
        do {
            try EventInbox.configure(provider: provider, enabled: enabled)
            refreshSettings()
            if enabled, provider == "Codex" {
                notice = "Restart Codex, then review the hooks in /hooks."
            } else {
                notice = enabled ? "Restart Claude Code to load the hooks." : "Restart \(provider) to finish disconnecting."
            }
        } catch { notice = "Couldn't update \(provider) hooks. \(error.localizedDescription)" }
    }

    func flash(_ device: USBDevice) {
        guard !flashing else { return }
        flashing = true
        suggestedPort = nil
        notice = "Building and uploading firmware…"
        serial.flash(device: device) { [weak self] result in
            Task { @MainActor [weak self] in
                self?.flashing = false
                self?.notice = result
            }
        }
    }

    func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            if SMAppService.mainApp.status == .requiresApproval {
                notice = "Allow the app in System Settings → Login Items."
            }
        } catch { notice = error.localizedDescription }
        refreshSettings()
    }
}

@main
enum EntryPoint {
    @MainActor static func main() {
        let args = CommandLine.arguments
        if args.count > 1 && ["--hook", "--message"].contains(args[1]) {
            EventInbox.receive(args)
            return
        }
        let app = NSApplication.shared
        let delegate = StatusController()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        app.run()
        withExtendedLifetime(delegate) {}
    }
}
