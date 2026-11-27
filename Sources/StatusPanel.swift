import SwiftUI

struct StatusPanel: View {
    @ObservedObject var model: ScreenModel
    @State private var flashPort: USBDevice?
    @State private var boardID = ""
    @Environment(\.colorScheme) private var scheme

    private var ink: Color { scheme == .dark ? Color(red: 0.98, green: 0.96, blue: 0.92) : Color(red: 0.15, green: 0.16, blue: 0.16) }
    private var accent: Color { scheme == .dark ? Color(red: 1, green: 0.65, blue: 0.47) : Color(red: 0.53, green: 0.235, blue: 0.14) }
    private var paper: Color {
        scheme == .dark ? Color(red: 0.12, green: 0.13, blue: 0.13) : Color(red: 0.98, green: 0.97, blue: 0.95)
    }
    private var subdued: Color {
        scheme == .dark ? Color(red: 0.70, green: 0.71, blue: 0.68) : Color(red: 0.36, green: 0.37, blue: 0.34)
    }
    private var connected: Bool { !model.ports.isEmpty }
    private var indicator: Color {
        if connected { return scheme == .dark ? Color(red: 0.58, green: 0.84, blue: 0.66) : Color(red: 0.16, green: 0.43, blue: 0.29) }
        return model.candidates.isEmpty ? subdued : accent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            header
            displayControls
            displayRotation
            Divider()
            canvasControls
            Divider()
            integrations
            if let port = flashPort {
                confirmation(port)
            } else if let port = model.suggestedPort {
                Button {
                    chooseFirmware(port)
                } label: {
                    Label("Set up the connected ESP", systemImage: "arrow.down.circle")
                }.buttonStyle(.borderless)
            }
            if !model.notice.isEmpty {
                Text(model.notice)
                    .font(.caption)
                    .foregroundStyle(subdued)
                    .lineLimit(4)
                    .textSelection(.enabled)
                    .accessibilityLabel(model.notice)
            }
            Divider()
            footer
        }
        .padding(17)
        .frame(width: 348)
        .background(paper)
    }

    private var header: some View {
        HStack(spacing: 11) {
            Image(systemName: "display")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 36, height: 36)
                .background(accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 11))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("USB display").font(.system(size: 17, weight: .semibold)).foregroundStyle(ink)
                HStack(spacing: 6) {
                    Circle().fill(indicator).frame(width: 5, height: 5).accessibilityHidden(true)
                    Text(connectionLabel)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(indicator)
                        .help(model.ports.compactMap { $0.role.profile?.name }.joined(separator: "\n"))
                }
            }
            Spacer()
            if model.flashing {
                ProgressView().controlSize(.small).accessibilityLabel("Installing firmware")
            } else if !model.candidates.isEmpty {
                Menu {
                    ForEach(model.candidates) { port in
                        Button("Install on \(port.name)") { chooseFirmware(port) }
                    }
                } label: {
                    Label("Firmware", systemImage: "arrow.down.to.line")
                }
                .menuStyle(.borderlessButton)
                .tint(accent)
                .fixedSize()
                .help("Install ESP firmware")
            }
        }
    }

    private var connectionLabel: String {
        if model.ports.count == 1, let dimensions = model.ports.first?.role.dimensions {
            return "\(dimensions) · Connected"
        }
        if connected { return "\(model.ports.count) connected" }
        return model.candidates.isEmpty ? "No device connected" : "ESP detected"
    }

    private func chooseFirmware(_ device: USBDevice) {
        boardID = model.detectedBoard(for: device)?.id ?? ""
        flashPort = device
    }

    @ViewBuilder
    private var displayRotation: some View {
        let supported = model.ports.filter { $0.orientation != nil }
        if supported.count == 1, let display = supported.first, let orientation = display.orientation {
            HStack {
                Button { model.rotateClockwise(display.device) } label: {
                    Label("Rotate 90° clockwise", systemImage: "rotate.right")
                }
                .buttonStyle(QuietButton(foreground: accent))
                .disabled(model.flashing || model.rotating.contains(display.device))
                Spacer()
                if model.rotating.contains(display.device) {
                    ProgressView().controlSize(.small).accessibilityLabel("Rotating display")
                } else {
                    Text(orientation.degrees)
                        .font(.caption.monospacedDigit()).foregroundStyle(subdued)
                        .accessibilityLabel("Current rotation: \(orientation.degrees)")
                }
            }
        } else if supported.count > 1 {
            Menu {
                ForEach(supported, id: \.device.id) { display in
                    Button("\(display.device.name) · \(display.orientation?.degrees ?? "0°")") {
                        model.rotateClockwise(display.device)
                    }
                    .disabled(model.rotating.contains(display.device))
                }
            } label: {
                Label("Rotate 90° clockwise", systemImage: "rotate.right")
            }
            .menuStyle(.borderlessButton)
            .tint(accent)
            .disabled(model.flashing)
        } else if connected {
            Text("Update firmware to enable screen rotation.")
                .font(.caption).foregroundStyle(subdued)
        }
    }

    private var displayControls: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Display mode").font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                Spacer()
                Toggle("Carousel", isOn: $model.carouselEnabled)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .tint(accent)
            }
            let columns = min(4, model.selectableModes.count)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: columns), spacing: 4) {
                ForEach(model.selectableModes) { mode in
                    let selected = model.currentMode == mode
                    Button {
                        model.mode = mode
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: mode.icon).font(.system(size: 14, weight: .medium))
                            Text(mode.shortName).font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(selected ? accent : subdued)
                        .frame(maxWidth: .infinity, minHeight: 47)
                        .background {
                            if selected { RoundedRectangle(cornerRadius: 8).fill(accent.opacity(0.14)) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(mode.rawValue)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(3)
            .background(ink.opacity(0.055), in: RoundedRectangle(cornerRadius: 11))

            if model.carouselEnabled {
                HStack(spacing: 8) {
                    Picker("Screens", selection: $model.carouselSource) {
                        ForEach(CarouselSource.allCases) { source in
                            Text(source.rawValue).tag(source)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .accessibilityLabel("Carousel screens")
                    TextField("Seconds", value: Binding(get: { model.carouselSeconds }, set: model.setCarouselSeconds), format: .number)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 44)
                    Text("s").foregroundStyle(subdued).accessibilityHidden(true)
                    Stepper("Seconds per screen",
                            value: Binding(get: { model.carouselSeconds }, set: model.setCarouselSeconds),
                            in: ScreenRotation.intervalRange)
                        .labelsHidden()
                        .controlSize(.small)
                }
            }
            DisclosureGroup("Screen setup", isExpanded: $model.showScreenSetup) {
                VStack(alignment: .leading, spacing: 8) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3),
                              alignment: .leading, spacing: 7) {
                        ForEach(DisplayMode.allCases) { screen in
                            Toggle(screen.rawValue, isOn: Binding(
                                get: { model.enabledScreens.contains(screen) },
                                set: { model.setScreen(screen, enabled: $0) }
                            ))
                            .toggleStyle(VisibleCheckbox(color: subdued))
                            .disabled(model.enabledScreens.contains(screen) && model.enabledScreens.count == 1)
                            .help(screen == .canvas ? "Include AI Canvas in the selected carousel. It is always available in fixed mode." : "")
                        }
                    }
                    HStack(spacing: 16) {
                        Toggle("Subagent counts", isOn: $model.showSubagents)
                        Toggle("Animation", isOn: $model.mascot)
                    }
                    .toggleStyle(VisibleCheckbox(color: subdued))
                }
                .padding(.top, 8)
            }
            .font(.caption.weight(.medium))
            .tint(accent)

            if model.mode == .message && model.selectableModes.contains(.message) {
                HStack(spacing: 8) {
                    TextField("Short note for the display", text: $model.message).onSubmit(model.showMessage)
                    Button("Send", action: model.showMessage)
                        .keyboardShortcut(.return, modifiers: [.command])
                        .disabled(model.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private var canvasControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("AI Canvas", systemImage: "paintbrush.pointed")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink)
                Spacer()
                Button("Copy Skill Install Prompt") { model.copyCanvasSkillPrompt() }
                    .buttonStyle(QuietButton(foreground: accent))
                    .help("Copy a prompt to paste into Claude Code or Codex")
            }
            if model.currentMode == .canvas && connected && !model.ports.contains(where: \.canvasSupported) {
                Text("Update the display firmware to show agent layouts.")
                    .font(.caption).foregroundStyle(subdued)
            } else if model.currentMode == .canvas {
                let message = model.ports.contains(where: \.canvasFailed) ? "A display could not load the layout. Send it again to retry."
                    : model.hasDisplayedCanvas ? "Layout shown on the display."
                    : "Agent activity appears here. Install the skill for custom layouts."
                Text(message).font(.caption).foregroundStyle(subdued)
            }
        }
    }

    private var integrations: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Agent hooks").font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            agent("Claude", name: "Claude Code", icon: "sparkle")
            agent("Codex", name: "Codex CLI", icon: "chevron.left.forwardslash.chevron.right")
        }
    }

    private func agent(_ provider: String, name: String, icon: String) -> some View {
        let enabled = model.installedHooks.contains(provider)
        return HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 12, weight: .medium))
                .frame(width: 18).foregroundStyle(subdued).accessibilityHidden(true)
            Text(name).font(.system(size: 12, weight: .medium))
            Spacer()
            Button(enabled ? "Remove" : "Install") { model.configure(provider, enabled: !enabled) }
                .buttonStyle(QuietButton(foreground: enabled ? subdued : accent))
                .accessibilityLabel("\(enabled ? "Remove" : "Install") \(name) hooks")
        }
    }

    private func confirmation(_ port: USBDevice) -> some View {
        let detected = model.detectedBoard(for: port)
        let selected = detected ?? BoardProfile.supported.first { $0.id == boardID }
        return VStack(alignment: .leading, spacing: 8) {
            Text("Replace firmware?").font(.subheadline.weight(.semibold))
            if let detected {
                Text("\(detected.name) · \(detected.dimensions)").font(.caption.weight(.medium))
            } else {
                Picker("Board", selection: $boardID) {
                    Text("Select the exact board model").tag("")
                    ForEach(BoardProfile.supported) { board in
                        Text("\(board.name) · \(board.dimensions)").tag(board.id)
                    }
                }
            }
            Text("The firmware on \(port.name) will be overwritten.")
                .font(.caption).foregroundStyle(subdued)
            HStack {
                Spacer()
                Button("Cancel") { flashPort = nil }
                Button("Replace", role: .destructive) {
                    guard let selected else { return }
                    flashPort = nil
                    model.flash(port, board: selected)
                }
                .disabled(selected == nil || !model.candidates.contains(port) || model.flashing)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
    }

    private var footer: some View {
        HStack {
            Toggle("Open at login", isOn: Binding(get: { model.login }, set: model.setLogin))
                .toggleStyle(VisibleCheckbox(color: subdued))
            Spacer()
            Button {
                NSApp.terminate(nil)
            } label: {
                Label("Quit", systemImage: "power").font(.caption)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(subdued)
            .disabled(model.flashing)
        }
    }
}

private struct QuietButton: ButtonStyle {
    var foreground: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 11, weight: .semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, 10)
            .frame(minHeight: 23)
            .background(foreground.opacity(configuration.isPressed ? 0.20 : 0.09),
                        in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
    }
}

private struct VisibleCheckbox: ToggleStyle {
    let color: Color

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square")
                    .foregroundStyle(color)
                    .accessibilityHidden(true)
                configuration.label
            }
            .font(.caption)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
    }
}
