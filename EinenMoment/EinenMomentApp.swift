import AppKit
import ServiceManagement
import SwiftUI

// Use the property wrapper directly. Standalone Command Line Tools omit SwiftUIMacros.
private typealias ViewState<Value> = SwiftUI.State<Value>

@main
struct EinenMomentApp: App {
    @NSApplicationDelegateAdaptor(AudioController.self) private var controller

    var body: some Scene {
        MenuBarExtra("Einen Moment", systemImage: "speaker.wave.2") {
            EinenMomentMenu(controller: controller)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct OpenAtLoginSetting: View {
    @ViewState private var status: SMAppService.Status = .notRegistered
    @ViewState private var errorMessage: String?

    var body: some View {
        Toggle("Open at Login", isOn: Binding(
            get: { status == .enabled },
            set: setEnabled
        ))
        .toggleStyle(.checkbox)
        .onAppear {
            status = SMAppService.mainApp.status
            errorMessage = nil
        }

        if status == .requiresApproval {
            Button("Allow in Login Items…") {
                SMAppService.openSystemSettingsLoginItems()
            }
        } else if let errorMessage {
            Text(errorMessage)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func setEnabled(_ enabled: Bool) {
        let service = SMAppService.mainApp
        errorMessage = nil
        defer { status = service.status }

        if enabled && service.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
            return
        }

        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
        } catch {
            errorMessage = "Couldn’t change Open at Login. \(error.localizedDescription)"
        }
    }
}

private struct EinenMomentMenu: View {
    let controller: AudioController
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ViewState private var direction: AudioDirection = .output

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            AudioDirectionPicker(selection: $direction)
                .frame(maxWidth: .infinity)

            DeviceList(controller: controller, direction: direction)
                .id(direction)

            if controller.observationFailed {
                Text("Live updates are unavailable. Reopen this menu to reconnect.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            HStack {
                Toggle("Fn shortcuts", isOn: Binding(
                    get: { controller.shortcutsEnabled },
                    set: controller.setShortcutsEnabled
                ))
                .help("Use Fn+number to cycle through assigned audio devices.")

                Spacer()

                Button {
                    NSApplication.shared.terminate(nil)
                } label: {
                    Label("Quit", systemImage: "power")
                        .labelStyle(.titleAndIcon)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PopoverButtonStyle())
                .keyboardShortcut("q")
            }

            if let error = controller.shortcutError {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Retry Shortcuts", action: controller.retryShortcuts)
            }

            OpenAtLoginSetting()

            if let error = controller.widgetSyncError {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if controller.observationFailed || controller.hasDeviceError || controller.widgetSyncError != nil {
                Button("Refresh", action: controller.refreshAll)
            }
        }
        .padding(12)
        .frame(width: 290)
        .background {
            if reduceTransparency {
                Color(nsColor: .windowBackgroundColor)
            } else {
                Rectangle().fill(.thickMaterial)
            }
        }
        .onAppear {
            direction = .output
            controller.refreshAll()
        }
    }
}

private struct DeviceList: View {
    let controller: AudioController
    let direction: AudioDirection

    @ViewState private var hoveredRow: String?
    @FocusState private var focusedControl: Control?

    private enum Control: Hashable {
        case device(String), hotkey(String), pin(String)
    }

    private let deviceRowHeight: CGFloat = 34
    private let pinWidth: CGFloat = 30
    private let visibleDeviceRows: CGFloat = 6.5

    var body: some View {
        let state = controller.list(for: direction)
        let rows = controller.rows(for: direction)
        return VStack(alignment: .leading, spacing: 10) {
            if state.isLoading {
                ProgressView("Loading audio \(direction.deviceType)s…")
                    .controlSize(.small)
            } else if rows.isEmpty, state.readError == nil {
                Text("No audio \(direction.deviceType)s available.")
                    .foregroundStyle(.secondary)
            } else if CGFloat(rows.count) > visibleDeviceRows {
                ScrollView {
                    deviceRows(rows)
                }
                .frame(height: visibleDeviceRows * deviceRowHeight)
            } else if !rows.isEmpty {
                deviceRows(rows)
            }

            if let error = state.errorMessage {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func deviceRows(_ rows: [AudioDeviceRow]) -> some View {
        let pin = controller.connectedPin(for: direction)
        return VStack(spacing: 0) {
            ForEach(rows) { device in
                let id = device.id
                let editing = hoveredRow == id || focusedControl == .device(id)
                    || focusedControl == .hotkey(id) || focusedControl == .pin(id)
                let showPin = editing || device.isPinned
                HStack(spacing: 2) {
                    deviceButton(device, pin: pin)
                        .focused($focusedControl, equals: .device(id))
                        .padding(.trailing, showPin ? pinWidth + 2 : 0)
                        .overlay(alignment: .trailing) {
                            pinButton(device, visible: showPin)
                                .focused($focusedControl, equals: .pin(id))
                                .allowsHitTesting(showPin)
                        }
                    hotkeyMenu(device, editing: editing)
                        .focused($focusedControl, equals: .hotkey(id))
                }
                .contentShape(Rectangle())
                .onHover { inside in
                    if inside { hoveredRow = id }
                    else if hoveredRow == id { hoveredRow = nil }
                }
            }
        }
        .onDisappear { hoveredRow = nil }
    }

    private func deviceButton(_ device: AudioDeviceRow, pin: AudioDevice?) -> some View {
        let locked = pin.map { $0.id != device.id } ?? false
        let help = if !device.isAvailable {
            "\(device.name) (Unavailable)"
        } else if let pin, locked {
            "Unpin \(pin.name) to switch to \(device.name)."
        } else {
            device.name
        }
        return Button {
            controller.select(uid: device.id, for: direction)
        } label: {
            HStack(spacing: 8) {
                ZStack {
                    if device.isDefault {
                        Circle().fill(Color.accentColor)
                    }
                    DeviceIcon(device: device.connectedDevice, direction: direction)
                }
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(device.isDefault ? Color.white : Color.secondary)
                .frame(width: 26, height: 26)
                .accessibilityHidden(true)
                Text(device.name)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, 2)
            .frame(height: deviceRowHeight)
            .foregroundStyle(device.isAvailable && !locked ? Color.primary : Color.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(PopoverButtonStyle())
        .disabled(!device.isAvailable || locked)
        .accessibilityAddTraits(device.isDefault ? .isSelected : [])
        .accessibilityValue(device.isAvailable ? "" : "Unavailable")
        .accessibilityHint(device.shortcutDigit.map { "Shortcut Fn plus \($0)" } ?? "")
        .help(help)
    }

    private func hotkeyMenu(_ device: AudioDeviceRow, editing: Bool) -> some View {
        Menu {
            ForEach(direction.shortcutDigits, id: \.self) { digit in
                Button {
                    controller.assign(digit, to: device, for: direction)
                } label: {
                    if device.shortcutDigit == digit {
                        Label("Fn+\(digit)", systemImage: "checkmark")
                    } else {
                        Text("Fn+\(digit)")
                    }
                }
            }
            Divider()
            Button("Clear") { controller.assign(nil, to: device, for: direction) }
                .disabled(device.shortcutDigit == nil)
        } label: {
            Color.clear
                .frame(width: 52, height: deviceRowHeight)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(PopoverButtonStyle())
        .menuIndicator(.hidden)
        .frame(width: 52, height: deviceRowHeight)
        .overlay {
            HStack(spacing: 3) {
                Group {
                    if let digit = device.shortcutDigit {
                        Text("Fn+\(digit)").font(.caption.monospaced())
                    } else {
                        Image(systemName: "keyboard")
                            .opacity(editing ? 1 : 0)
                    }
                }
                .frame(width: 32)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 10)
                    .opacity(editing ? 1 : 0)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .accessibilityLabel("Hotkey for \(device.name)")
        .accessibilityValue(device.shortcutDigit.map { "Fn plus \($0)" } ?? "Unassigned")
        .help("Choose a hotkey for \(device.name)")
    }

    private func pinButton(_ device: AudioDeviceRow, visible: Bool) -> some View {
        let canToggle = device.isPinned || device.isAvailable
        return Button {
            controller.togglePin(uid: device.id, for: direction)
        } label: {
            Image(systemName: device.isPinned ? "pin.fill" : "pin")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(device.isPinned ? Color.blue : Color.secondary)
                .opacity(visible ? 1 : 0)
                .opacity(canToggle ? 1 : 0.45)
                .frame(width: pinWidth, height: deviceRowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(PopoverButtonStyle())
        .disabled(!canToggle)
        .accessibilityLabel(device.isPinned ? "Unpin \(device.name)" : "Pin \(device.name)")
        .help(device.isPinned ? "Unpin device" : "Pin device")
    }
}

private struct DeviceIcon: View {
    let device: AudioDevice?
    let direction: AudioDirection
    @ViewState private var artwork: NSImage?

    var body: some View {
        Group {
            if let artwork {
                Image(nsImage: artwork)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 18, height: 18)
            } else {
                Image(systemName: device?.iconSymbol ?? direction.symbol)
            }
        }
        .task(id: device?.iconURL) {
            artwork = device?.iconURL.flatMap { $0.isFileURL ? NSImage(contentsOf: $0) : nil }
        }
    }
}

private struct AudioDirectionPicker: NSViewRepresentable {
    @Binding var selection: AudioDirection

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(
            labels: ["Output", "Input"],
            trackingMode: .selectOne,
            target: context.coordinator,
            action: #selector(Coordinator.selectDirection(_:))
        )
        control.segmentDistribution = .fillEqually
        control.setAccessibilityLabel("Audio device type")
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        control.selectedSegment = selection == .output ? 0 : 1
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSSegmentedControl, context: Context) -> CGSize? {
        let intrinsicSize = nsView.intrinsicContentSize
        return CGSize(width: proposal.width ?? intrinsicSize.width, height: intrinsicSize.height)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(selection: $selection)
    }

    @MainActor
    final class Coordinator: NSObject {
        @Binding var selection: AudioDirection

        init(selection: Binding<AudioDirection>) {
            _selection = selection
        }

        @objc func selectDirection(_ control: NSSegmentedControl) {
            selection = control.selectedSegment == 0 ? .output : .input
        }
    }
}

private struct PopoverButtonStyle: ButtonStyle {
    @Environment(\.isFocused) private var isFocused
    @Environment(\.isEnabled) private var isEnabled
    @ViewState private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                RoundedRectangle(cornerRadius: 6)
                    .fill(.primary.opacity(highlightOpacity(isPressed: configuration.isPressed)))
            }
            .onHover { isHovered = $0 }
    }

    private func highlightOpacity(isPressed: Bool) -> Double {
        guard isEnabled else { return 0 }
        if isPressed { return 0.14 }
        return isHovered || isFocused ? 0.08 : 0
    }
}
