import AppKit
import ServiceManagement
import SwiftUI

@MainActor
final class ScreenModel: ObservableObject {
    @Published private(set) var ports: [DisplayConnection] = []
    @Published private(set) var candidates: [USBDevice] = []
    @Published private(set) var flashing = false
    @Published private(set) var rotating = Set<USBDevice>()
    @Published private(set) var suggestedPort: USBDevice?
    @Published private(set) var installedHooks = Set<String>()
    @Published var message = ""
    @Published var notice = ""
    @Published private(set) var login = SMAppService.mainApp.status == .enabled
    @Published var mode: DisplayMode {
        didSet {
            defaults.set(mode.rawValue, forKey: "screenMode")
            rotation.select(mode, now: ProcessInfo.processInfo.systemUptime)
            tick()
        }
    }
    @Published var mascot: Bool {
        didSet { defaults.set(mascot, forKey: "showMascot"); tick() }
    }

    @Published var showSubagents: Bool {
        didSet { defaults.set(showSubagents, forKey: "showSubagents"); tick() }
    }
    @Published var carouselEnabled: Bool {
        didSet { defaults.set(carouselEnabled, forKey: "carouselEnabled"); tick() }
    }
    @Published var carouselSource: CarouselSource {
        didSet { defaults.set(carouselSource.rawValue, forKey: "carouselSource"); tick() }
    }
    @Published private(set) var enabledScreens: Set<DisplayMode>
    @Published private(set) var currentMode: DisplayMode
    @Published private(set) var carouselSeconds: Int
    @Published var showScreenSetup = false

    var selectableModes: [DisplayMode] {
        if !carouselEnabled {
            return DisplayMode.allCases.filter { $0 == .canvas || enabledScreens.contains($0) }
        }
        return carouselSource == .all ? DisplayMode.allCases : selectedModes
    }

    private var selectedModes: [DisplayMode] { DisplayMode.allCases.filter(enabledScreens.contains) }

    func setScreen(_ screen: DisplayMode, enabled: Bool) {
        if enabled { enabledScreens.insert(screen) }
        else if enabledScreens.count > 1 { enabledScreens.remove(screen) }
        defaults.set(selectedModes.map(\.rawValue), forKey: "enabledScreens")
        tick()
    }

    func setCarouselSeconds(_ seconds: Int) {
        let bounds = ScreenRotation.intervalRange
        let clamped = max(bounds.lowerBound, min(bounds.upperBound, seconds))
        guard carouselSeconds != clamped else { return }
        carouselSeconds = clamped
        defaults.set(clamped, forKey: "carouselSeconds")
        tick()
    }

    func detectedBoard(for device: USBDevice) -> BoardProfile? {
        ports.first { $0.device == device }?.role.profile
    }

    private let defaults: UserDefaults
    private var display = SessionDisplay()
    private var rotation = ScreenRotation()
    private var suggestedPorts = Set<USBDevice>()
    private let serial = SerialScreens()
    private var lastHarnessPoll = -10.0
    private var lastHarnessSuccess = -10.0
    private var harnessReadInProgress = false
    private var lastUsagePoll = -60.0
    private var usageReadInProgress = false
    private var usage = UsageSnapshot(limitLines: [], tokenLines: [])

    private var canvasFileKey: String?
    private var canvasDocument: CanvasDocument?
    private var canvasSavedAt: Date?
    private var automaticCanvas = AutomaticCanvas()
    private var activeCanvasRevision: UUID?
    private var timer: Timer?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let savedMode = DisplayMode(rawValue: defaults.string(forKey: "screenMode") ?? "") ?? .activity
        mode = savedMode
        currentMode = savedMode
        mascot = defaults.object(forKey: "showMascot") as? Bool ?? true
        showSubagents = defaults.object(forKey: "showSubagents") as? Bool ?? true
        carouselEnabled = defaults.bool(forKey: "carouselEnabled")
        carouselSource = CarouselSource(rawValue: defaults.string(forKey: "carouselSource") ?? "") ?? .all
        let savedScreens = (defaults.stringArray(forKey: "enabledScreens") ?? []).compactMap(DisplayMode.init(rawValue:))
        enabledScreens = Set(savedScreens.isEmpty ? DisplayMode.allCases : savedScreens)
        let seconds = defaults.object(forKey: "carouselSeconds") as? Int ?? 10
        let bounds = ScreenRotation.intervalRange
        carouselSeconds = max(bounds.lowerBound, min(bounds.upperBound, seconds))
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
        let available = selectableModes
        let preferred = available.contains(mode) ? mode : available.first ?? .activity
        let uptime = ProcessInfo.processInfo.systemUptime
        rotation.configure(modes: carouselEnabled ? available : [], interval: carouselSeconds,
                           preferred: preferred, now: uptime)
        let active = rotation.active(at: uptime, fallback: preferred)
        if currentMode != active { currentMode = active }
        #if AISCREEN_TEST
        if ProcessInfo.processInfo.environment["AISCREEN_TEST_SCREENSHOTS"] != nil {
            if ports.isEmpty {
                let device = USBDevice(path: "/dev/cu.usbmodem-fixture", id: 1)
                let role = DisplayRole.current(boardID: "waveshare-esp32-c6-lcd-1-3", width: 240, height: 240)
                ports = [DisplayConnection(device: device, role: role, orientation: .right)]
                candidates = [device]
            }
            return
        }
        #endif
        pollHarness(uptime: uptime)
        let usageModes: Set<DisplayMode> = [.limits, .tokens]
        if usageModes.contains(active) || (carouselEnabled && available.contains(where: usageModes.contains)) {
            pollUsage(uptime: uptime)
        }
        let now = Date()
        let events = EventInbox.drain()
        display.consume(events, now: now)
        if !carouselEnabled, enabledScreens.contains(.message), mode != .message, events.contains(where: { $0.state == "message" && now.timeIntervalSince($0.date) < 900 }) {
            mode = .message
            return
        }
        let frame = display.frame(mode: active, mascot: mascot, now: now, showSubagents: showSubagents,
                                  allowInterruptions: !carouselEnabled, limitLines: usage.limitLines,
                                  tokenLines: usage.tokenLines)
        let canvas = active == .canvas ? canvasForActivity(frame) : nil
        activeCanvasRevision = canvas?.revision
        serial.update(frame: frame, canvas: canvas) { [weak self] ports, candidates, unrecognized in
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

    private func canvasForActivity(_ frame: ScreenFrame) -> CanvasDocument {
        if let saved = refreshCanvas(),
           AutomaticCanvas.prefersSavedScene(savedAt: canvasSavedAt, turnStartedAt: display.newestObservedTurn,
                                              hasActivity: frame.color != 2) {
            return saved
        }
        return automaticCanvas.document(title: frame.title, status: frame.status, detail: frame.detail,
                                        summary: frame.footer, tone: frame.color)
    }

    private func refreshCanvas() -> CanvasDocument? {
        let info = try? FileManager.default.attributesOfItem(atPath: CanvasStore.location.path)
        let fingerprint = info.map { "\($0[.systemFileNumber] ?? ""):\($0[.modificationDate] ?? ""):\($0[.size] ?? "")" }
        if fingerprint != canvasFileKey {
            canvasFileKey = fingerprint
            canvasSavedAt = info?[.modificationDate] as? Date
            canvasDocument = fingerprint == nil ? nil : CanvasStore.read()
        }
        return canvasDocument
    }

    var hasDisplayedCanvas: Bool {
        guard let revision = activeCanvasRevision else { return false }
        let displays = ports.filter(\.canvasSupported)
        return !displays.isEmpty && displays.allSatisfy { $0.displayedCanvas == revision }
    }

    func copyCanvasSkillPrompt(to clipboard: NSPasteboard = .general) {
        guard let executable = Bundle.main.executableURL else {
            notice = "The AI Screen executable could not be found."
            return
        }
        clipboard.clearContents()
        let copied = clipboard.setString(CanvasSkillInstaller.prompt(for: executable), forType: .string)
        notice = copied ? "Prompt copied. Paste it into Claude Code or Codex." : "Could not copy the installation prompt."
    }

    private func pollHarness(uptime: TimeInterval) {
        guard !harnessReadInProgress, uptime - lastHarnessPoll >= 2 else { return }
        lastHarnessPoll = uptime
        let isRunning = T3Status.overridePath != nil ||
            !NSRunningApplication.runningApplications(withBundleIdentifier: "com.t3tools.t3code").isEmpty
        guard isRunning else {
            display.replaceHarness(HarnessSnapshot(), now: Date())
            return
        }
        harnessReadInProgress = true
        Task { @MainActor [weak self] in
            let snapshot = await Task.detached(priority: .utility) { T3Status.read() }.value
            guard let self else { return }
            self.harnessReadInProgress = false
            let now = Date()
            if let snapshot {
                self.lastHarnessSuccess = ProcessInfo.processInfo.systemUptime
                self.display.replaceHarness(snapshot, now: now)
            } else if uptime - self.lastHarnessSuccess > 6 {
                self.display.replaceHarness(HarnessSnapshot(), now: now)
            }
        }
    }

    private func pollUsage(uptime: TimeInterval) {
        guard !usageReadInProgress, uptime - lastUsagePoll >= 30 else { return }
        usageReadInProgress = true
        lastUsagePoll = uptime
        Task { @MainActor [weak self] in
            let snapshot = await Task.detached(priority: .utility) { UsageReader.read() }.value
            self?.usage = snapshot
            self?.usageReadInProgress = false
        }
    }

    func showMessage() {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let now = Date()
        display.consume([ScreenEvent(provider: "Local", id: "message", state: "message",
                                     detail: String(text.prefix(104)), date: now)], now: now)
        message = ""
        if !carouselEnabled && enabledScreens.contains(.message) && mode != .message { mode = .message }
        else { tick() }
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

    func rotateClockwise(_ device: USBDevice) {
        guard !flashing, !rotating.contains(device) else { return }
        rotating.insert(device)
        notice = ""
        serial.rotateClockwise(device: device) { [weak self] error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.rotating.remove(device)
                if let error { self.notice = error }
            }
        }
    }

    func flash(_ device: USBDevice, board: BoardProfile) {
        guard !flashing else { return }
        flashing = true
        suggestedPort = nil
        notice = "Building and uploading firmware…"
        serial.flash(device: device, board: board) { [weak self] result in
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
        if args.dropFirst().first == "--install-skill" {
            exit(CanvasSkillInstaller.run(Array(args.dropFirst(2))) { target in
                try EventInbox.configure(provider: target == .claude ? "Claude" : "Codex", enabled: true)
            })
        }
        if args.dropFirst().first == "--canvas" {
            exit(CanvasCommand.run(Array(args.dropFirst(2))))
        }
        if args.dropFirst().first == "--mcp" {
            CanvasMCP.start()
            return
        }
        if args.count > 1 && ["--hook", "--message", "--agent-event"].contains(args[1]) {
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
