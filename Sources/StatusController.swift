import AppKit
import SwiftUI

@MainActor
final class StatusController: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let model = ScreenModel()
    private let popover = NSPopover()
    private var item: NSStatusItem?
    private var hover: Timer?
    private var pointer: Timer?
    private var eventMonitor: Any?
    private var leftAt: Date?
    private var pinned = false
    private var suppressHover = false

    #if AISCREEN_TEST
    private var testPointer: NSPoint?
    #endif

    private var mouseLocation: NSPoint {
        #if AISCREEN_TEST
        if let testPointer { return testPointer }
        #endif
        return NSEvent.mouseLocation
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.item = item
        guard let button = item.button else { return }
        let icon = NSImage(systemSymbolName: "display", accessibilityDescription: "USB display controls")
        icon?.isTemplate = true
        button.image = icon
        button.setAccessibilityLabel("USB display controls")
        button.target = self
        button.action = #selector(toggle)
        button.addTrackingArea(NSTrackingArea(rect: .zero,
            options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self, userInfo: nil))

        let content = NSHostingController(rootView: StatusPanel(model: model))
        content.sizingOptions = [.preferredContentSize, .intrinsicContentSize]
        popover.contentViewController = content
        popover.contentSize = content.view.fittingSize
        popover.behavior = .transient
        popover.delegate = self

        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { [weak self] event in
            guard let self, self.popover.isShown else { return event }
            if event.keyCodeIfKeyDown == 53 {
                self.suppressHover = self.buttonContainsPointer
                self.dismiss()
                return nil
            }
            if event.type == .leftMouseDown, event.window === self.popover.contentViewController?.view.window {
                self.pinned = true
            }
            return event
        }
        #if AISCREEN_TEST
        if let directory = ProcessInfo.processInfo.environment["AISCREEN_TEST_SCREENSHOTS"] {
            Task { @MainActor in
                do {
                    try await runScreenshotTests(directory: URL(fileURLWithPath: directory, isDirectory: true))
                    exit(0)
                } catch {
                    FileHandle.standardError.write(Data("UI test failed: \(error)\n".utf8))
                    exit(1)
                }
            }
        }
        #endif
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
    }

    @objc(mouseEntered:) func mouseEntered(with event: NSEvent) {
        guard !popover.isShown, !suppressHover else { return }
        hover?.invalidate()
        let timer = Timer(timeInterval: 0.24, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.buttonContainsPointer else { return }
                self.show(pinned: false)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        hover = timer
    }

    @objc(mouseExited:) func mouseExited(with event: NSEvent) {
        guard !buttonContainsPointer else { return }
        hover?.invalidate()
        suppressHover = false
    }

    private var buttonContainsPointer: Bool {
        guard let button = item?.button, let window = button.window else { return false }
        return window.convertToScreen(button.convert(button.bounds, to: nil)).contains(mouseLocation)
    }

    @objc private func toggle() {
        hover?.invalidate()
        if popover.isShown, pinned {
            suppressHover = true
            dismiss()
        } else if popover.isShown {
            pinned = true
            popover.contentViewController?.view.window?.makeKey()
        } else {
            show(pinned: true)
        }
    }

    private func show(pinned: Bool) {
        guard let button = item?.button, !popover.isShown else { return }
        model.refreshSettings()
        self.pinned = pinned
        leftAt = nil
        // Close synchronously so a rapid exit and re-entry can't leave a stale popover.
        popover.animates = false
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        if pinned { popover.contentViewController?.view.window?.makeKey() }
        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.followPointer() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pointer = timer
    }

    private func followPointer() {
        guard !pinned, popover.isShown else { return }
        let location = mouseLocation
        let content = popover.contentViewController?.view.window?.frame.insetBy(dx: -6, dy: -10)
        if buttonContainsPointer || content?.contains(location) == true {
            leftAt = nil
        } else if let leftAt {
            if Date().timeIntervalSince(leftAt) >= 0.26 { dismiss() }
        } else {
            leftAt = Date()
        }
    }

    private func dismiss() {
        pointer?.invalidate()
        pointer = nil
        popover.close()
    }

    func popoverDidClose(_ notification: Notification) {
        pointer?.invalidate()
        pointer = nil
        pinned = false
        leftAt = nil
    }
}

private extension NSEvent {
    var keyCodeIfKeyDown: UInt16? { type == .keyDown ? keyCode : nil }
}

#if AISCREEN_TEST
private extension StatusController {
    func runScreenshotTests(directory: URL) async throws {
        enum Failure: Error { case assertion(String) }
        func check(_ condition: @autoclosure () -> Bool, _ reason: String) throws {
            guard condition() else { throw Failure.assertion(reason) }
        }
        func settle(_ ms: Int = 230) async throws {
            try await Task.sleep(for: .milliseconds(ms))
        }
        guard let button = item?.button, let buttonWindow = button.window,
              let content = popover.contentViewController?.view else {
            throw Failure.assertion("Missing status item or content")
        }
        try check(NSApp.activationPolicy() == .accessory && !popover.isShown,
                  "App should launch without a content window")
        try check(NSApp.windows.allSatisfy { !$0.isVisible || $0 === buttonWindow },
                  "A normal window was shown at launch")
        try await settle(400)
        let buttonFrame = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        testPointer = NSPoint(x: buttonFrame.midX, y: buttonFrame.midY)
        guard let enter = NSEvent.enterExitEvent(with: .mouseEntered, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: buttonWindow.windowNumber,
            context: nil, eventNumber: 1, trackingNumber: 0, userData: nil) else {
            throw Failure.assertion("Couldn't create mouseEntered fixture")
        }
        let enterSelector = NSSelectorFromString("mouseEntered:")
        let exitSelector = NSSelectorFromString("mouseExited:")
        guard let tracker = button.trackingAreas.first(where: { $0.owner === self }),
              let owner = tracker.owner as? NSObject else { throw Failure.assertion("Missing status button tracker") }
        try check(owner.responds(to: enterSelector) && owner.responds(to: exitSelector),
                  "AppKit tracking selectors are unavailable")
        owner.perform(enterSelector, with: enter)
        try await settle(450)
        try check(popover.isShown && !pinned, "Hover did not open the transient popover. Anchor: \(buttonFrame), visible: \(buttonWindow.isVisible), pointer over anchor: \(buttonContainsPointer).")
        guard let popup = content.window else { throw Failure.assertion("Missing popover window") }
        testPointer = NSPoint(x: popup.frame.midX, y: popup.frame.midY)
        try await settle(400)
        try check(popover.isShown, "Popover closed when pointer moved inside it")
        testPointer = NSPoint(x: -1000, y: -1000)
        try await settle(850)
        try check(!popover.isShown, "Hover popover remained open after pointer left. pinned=\(pinned), pending=\(leftAt != nil), timer=\(pointer?.isValid as Optional<Bool>), popover=\(String(describing: content.window?.frame)), mouse=\(mouseLocation)")

        toggle()
        try await settle()
        try check(popover.isShown && pinned, "Click did not pin the popover")
        let clipboard = NSPasteboard.withUniqueName()
        defer { clipboard.releaseGlobally() }
        model.copyCanvasSkillPrompt(to: clipboard)
        let prompt = clipboard.string(forType: .string) ?? ""
        try check(prompt.contains("--install-skill claude") && prompt.contains("--install-skill codex") &&
                  prompt.contains("--canvas status"), "Copied prompt is missing installation or verification commands")
        model.notice = ""
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for screen in DisplayMode.allCases { model.setScreen(screen, enabled: true) }
        model.carouselEnabled = false
        model.setScreen(.canvas, enabled: false)
        model.mode = .canvas
        try check(model.selectableModes.contains(.canvas) && model.currentMode == .canvas,
                  "Fixed mode must show AI Canvas when it is excluded from the selected carousel")
        for (name, appearance, mode, carousel) in [
            ("mac-light", NSAppearance.Name.aqua, DisplayMode.activity, false),
            ("mac-dark", NSAppearance.Name.darkAqua, DisplayMode.activity, false),
            ("mac-canvas-fixed", NSAppearance.Name.aqua, DisplayMode.canvas, false),
            ("mac-message-dark", NSAppearance.Name.darkAqua, DisplayMode.message, false),
            ("mac-carousel-dark", NSAppearance.Name.darkAqua, DisplayMode.activity, true)
        ] {
            model.carouselEnabled = carousel
            model.showScreenSetup = carousel
            model.mode = mode
            if carousel {
                let selected: [DisplayMode] = [.activity, .clock]
                for screen in DisplayMode.allCases where !selected.contains(screen) {
                    model.setScreen(screen, enabled: false)
                }
                model.carouselSource = .all
                try check(model.selectableModes == DisplayMode.allCases, "All screens omitted unchecked views")
                model.carouselSource = .selected
                model.setCarouselSeconds(30)
                try check(model.selectableModes == selected && model.currentMode == .activity && model.carouselSeconds == 30,
                          "Selected carousel settings did not reach the panel")
            }
            content.appearance = NSAppearance(named: appearance)
            content.window?.appearance = NSAppearance(named: appearance)
            try await settle()
            content.layoutSubtreeIfNeeded()
            try check((330...380).contains(content.bounds.width) && (280...570).contains(content.bounds.height),
                      "Unexpected fitted panel dimensions: \(content.bounds)")
            guard let image = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
                throw Failure.assertion("Couldn't capture \(name)")
            }
            content.cacheDisplay(in: content.bounds, to: image)
            guard let background = image.colorAt(x: 8, y: 8)?.usingColorSpace(.deviceRGB) else {
                throw Failure.assertion("Missing background in \(name)")
            }
            let isDark = appearance == .darkAqua
            try check(isDark ? background.redComponent < 0.35 : background.redComponent > 0.8,
                      "Unexpected background tone in \(name)")
            let scale = image.pixelsWide / Int(content.bounds.width)
            var contrastingPixels = 0
            for row in 0..<image.pixelsHigh where row % scale == 0 {
                for x in (70 * scale)..<(155 * scale) where x % scale == 0 {
                    if let pixel = image.colorAt(x: x, y: row)?.usingColorSpace(.deviceRGB),
                       abs(pixel.redComponent - background.redComponent) > 0.35 {
                        contrastingPixels += 1
                    }
                }
            }
            try check(contrastingPixels > 20, "Missing visible header content in \(name)")
            guard let png = image.representation(using: .png, properties: [:]) else {
                throw Failure.assertion("Couldn't encode \(name)")
            }
            try png.write(to: directory.appendingPathComponent(name + ".png"))
        }
        try check(popover.isShown && pinned, "Panel became inactive before the close test")
        toggle()
        try await settle(500)
        try check(!popover.isShown, "Second click did not close the panel")
        print("PASS status-only launch, hover, pointer transfer, click, popover captures")
    }
}
#endif
