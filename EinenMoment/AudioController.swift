import AppKit
@preconcurrency import ApplicationServices
import Observation
import OSLog
import WidgetKit

struct DeviceListState {
    private(set) var devices: [AudioDevice] = []
    private(set) var isLoading = true
    private(set) var readError: String?
    private(set) var pinError: String?
    var switchError: String?

    var errorMessage: String? { readError ?? pinError ?? switchError }

    mutating func refresh(for direction: AudioDirection, preferences: AudioDevicePreferences) {
        isLoading = false
        pinError = nil
        do {
            devices = try AudioDevices.available(for: direction, includeIcons: true)
            readError = nil
        } catch {
            devices = []
            readError = "Couldn’t read audio \(direction.deviceType)s. \(error.localizedDescription)"
            return
        }

        guard let pin = preferences.connectedPin(in: devices, for: direction), !pin.isDefault else { return }
        do {
            try AudioDevices.setDefault(uid: pin.id, for: direction)
        } catch {
            pinError = "Couldn’t activate pinned device \(pin.name). \(error.localizedDescription)"
        }

        // The pin may have disconnected or become the default during the switch.
        devices = (try? AudioDevices.available(for: direction, includeIcons: true)) ?? devices
        if !devices.contains(where: { $0.id == pin.id && !$0.isDefault }) {
            pinError = nil
        }
    }
}

@MainActor
@Observable
final class AudioController: NSObject, NSApplicationDelegate {
    private enum ShortcutStatus {
        case off, active, needsAccessibility, unavailable
    }

    private static let shortcutPreference = "fnShortcutsEnabled"
    private static let devicesPreference = "audioFavorites"

    private var lists: [AudioDirection: DeviceListState] = [:]
    private var preferences = UserDefaults.standard.data(forKey: devicesPreference)
        .flatMap { try? JSONDecoder().decode(AudioDevicePreferences.self, from: $0) } ?? AudioDevicePreferences()
    private(set) var observationFailed = false
    private(set) var shortcutsEnabled = UserDefaults.standard.bool(forKey: shortcutPreference)
    private(set) var widgetSyncError: String?
    private var shortcutStatus: ShortcutStatus = .off

    @ObservationIgnored private var observation: Task<Void, Never>?
    @ObservationIgnored private lazy var shortcuts = FnShortcuts(
        onSelect: { [weak self] digit, direction in
            guard let self, shortcutStatus == .active else { return }
            // Resolve after earlier queued key presses and external device changes.
            refresh([direction])
            if let uid = preferences.nextUID(for: digit, in: list(for: direction).devices, direction: direction) {
                select(uid: uid, for: direction)
            }
        },
        onInterrupted: { [weak self] in self?.shortcutStatus = .unavailable }
    )

    var shortcutError: String? {
        switch shortcutStatus {
        case .off, .active: nil
        case .needsAccessibility: "Allow Einen Moment in System Settings → Privacy & Security → Accessibility, then retry."
        case .unavailable: "Fn shortcuts couldn’t start. Try again."
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        refreshAll()
    }

    func applicationWillTerminate(_ notification: Notification) {
        observation?.cancel()
        shortcuts.stop()
    }

    func refreshAll() {
        observeDevicesIfNeeded()
        refresh()
        updateShortcuts()
    }

    func setShortcutsEnabled(_ enabled: Bool) {
        shortcutsEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.shortcutPreference)
        updateShortcuts(promptForPermission: enabled)
    }

    func retryShortcuts() {
        updateShortcuts(promptForPermission: true)
    }

    func list(for direction: AudioDirection) -> DeviceListState {
        lists[direction, default: DeviceListState()]
    }

    func rows(for direction: AudioDirection) -> [AudioDeviceRow] {
        preferences.rows(available: list(for: direction).devices, for: direction, order: .menu)
    }

    func select(uid: String, for direction: AudioDirection) {
        var state = list(for: direction)
        guard let device = state.devices.first(where: { $0.id == uid }) else { return }
        if let pin = connectedPin(for: direction), pin.id != uid { return }
        state.switchError = nil
        if !device.isDefault {
            do {
                try AudioDevices.setDefault(uid: uid, for: direction)
            } catch {
                state.switchError = "Couldn’t switch to \(device.name). \(error.localizedDescription)"
            }
        }

        lists[direction] = state
        refresh([direction])
    }

    func assign(_ digit: Int?, to device: AudioDeviceRow, for direction: AudioDirection) {
        var updated = preferences
        updated.assign(digit, to: device, for: direction)
        guard updated != preferences else { return }
        savePreferences(updated)
        updateShortcutTargets()
        reloadWidgets(for: [direction])
    }

    func connectedPin(for direction: AudioDirection) -> AudioDevice? {
        preferences.connectedPin(in: list(for: direction).devices, for: direction)
    }

    func togglePin(uid: String, for direction: AudioDirection) {
        var updated = preferences
        updated.togglePin(uid: uid, available: list(for: direction).devices, for: direction)
        guard updated != preferences else { return }
        savePreferences(updated)
        lists[direction]?.switchError = nil
        refresh([direction])
    }

    var hasDeviceError: Bool {
        lists.values.contains { $0.readError != nil || $0.pinError != nil }
    }

    private func refresh(_ directions: [AudioDirection] = AudioDirection.allCases) {
        var changedDirections: Set<AudioDirection> = []
        var updatedPreferences = preferences
        for direction in directions {
            let previous = list(for: direction)
            var state = previous
            state.refresh(for: direction, preferences: preferences)
            lists[direction] = state

            if state.readError == nil {
                updatedPreferences.updateDevices(state.devices, for: direction)
            }
            if previous.isLoading || previous.devices != state.devices || previous.readError != state.readError {
                changedDirections.insert(direction)
            }
        }

        if updatedPreferences != preferences { savePreferences(updatedPreferences) }
        updateShortcutTargets()
        reloadWidgets(for: changedDirections)
    }

    private func savePreferences(_ updated: AudioDevicePreferences) {
        if let data = try? JSONEncoder().encode(updated) {
            UserDefaults.standard.set(data, forKey: Self.devicesPreference)
        }
        preferences = updated
    }

    private func updateShortcutTargets() {
        var targets: [Int: AudioDirection] = [:]
        for direction in AudioDirection.allCases {
            let devices = list(for: direction).devices
            for digit in direction.shortcutDigits {
                if preferences.nextUID(for: digit, in: devices, direction: direction) != nil {
                    targets[digit] = direction
                }
            }
        }
        shortcuts.targets = targets
    }

    private func reloadWidgets(for changedDirections: Set<AudioDirection>) {
        var directions = changedDirections
        do {
            if try AudioDevicePreferencesSnapshot.publish(preferences) {
                directions.formUnion(AudioDirection.allCases)
            }
            widgetSyncError = nil
        } catch {
            widgetSyncError = "Couldn’t update hotkeys and pins in the widgets."
            Logger(subsystem: "dev.einenmoment.AudioSwitcher", category: "Widget")
                .error("Couldn’t publish device preferences: \(error.localizedDescription, privacy: .private)")
        }

        for direction in directions {
            requestWidgetReload(for: direction, deviceCount: list(for: direction).devices.count)
        }
    }

    private func requestWidgetReload(for direction: AudioDirection, deviceCount: Int) {
        #if DEBUG
        Logger(subsystem: "dev.einenmoment.AudioSwitcher", category: "Widget")
            .notice("Requesting \(direction.title, privacy: .public) widget timeline with \(deviceCount, privacy: .public) selectable devices")
        #endif
        WidgetCenter.shared.reloadTimelines(ofKind: direction.widgetKind)
    }

    private func observeDevicesIfNeeded() {
        guard observation == nil else { return }
        guard let changes = try? AudioDevices.changes() else {
            observationFailed = true
            return
        }

        observationFailed = false
        observation = Task { [weak self] in
            for await _ in changes {
                self?.refresh()
            }
        }
    }

    private func updateShortcuts(promptForPermission: Bool = false) {
        guard shortcutsEnabled else {
            shortcuts.stop()
            shortcutStatus = .off
            return
        }

        let trusted: Bool
        if promptForPermission {
            let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            trusted = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
        } else {
            trusted = AXIsProcessTrusted()
        }

        guard trusted else {
            shortcuts.stop()
            shortcutStatus = .needsAccessibility
            return
        }

        shortcutStatus = shortcuts.start() ? .active : .unavailable
    }
}
