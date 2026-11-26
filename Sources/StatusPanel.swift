import SwiftUI

struct StatusPanel: View {
    @ObservedObject var model: ScreenModel
    @State private var flashPort: USBDevice?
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
            Divider()
            integrations
            if let port = flashPort {
                confirmation(port)
            } else if let port = model.suggestedPort {
                Button {
                    flashPort = port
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
                    Text(connected ? "\(model.ports.count) connected" : model.candidates.isEmpty ? "No device connected" : "ESP detected")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(indicator)
                }
            }
            Spacer()
            if model.flashing {
                ProgressView().controlSize(.small).accessibilityLabel("Installing firmware")
            } else if !model.candidates.isEmpty {
                Menu {
                    ForEach(model.candidates) { port in
                        Button("Install on \(port.name)") { flashPort = port }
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

    private var displayControls: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Display mode").font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                Spacer()
                Toggle("Mascot", isOn: $model.mascot)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .tint(accent)
            }
            HStack(spacing: 4) {
                ForEach(DisplayMode.allCases) { mode in
                    let selected = model.mode == mode
                    Button {
                        model.mode = mode
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: mode.icon).font(.system(size: 14, weight: .medium))
                            Text(mode.rawValue).font(.system(size: 10, weight: .semibold))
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

            if model.mode == .message {
                HStack(spacing: 8) {
                    TextField("Short note for the display", text: $model.message).onSubmit(model.showMessage)
                    Button("Send", action: model.showMessage)
                        .keyboardShortcut(.return, modifiers: [.command])
                        .disabled(model.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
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
        VStack(alignment: .leading, spacing: 8) {
            Text("Replace firmware?").font(.subheadline.weight(.semibold))
            Text("Confirm that \(port.name) is a Waveshare ESP32-C6-LCD-1.3. Its current firmware will be overwritten.")
                .font(.caption).foregroundStyle(subdued)
            HStack {
                Spacer()
                Button("Cancel") { flashPort = nil }
                Button("Replace", role: .destructive) {
                    flashPort = nil
                    model.flash(port)
                }
                .disabled(!model.candidates.contains(port) || model.flashing)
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
