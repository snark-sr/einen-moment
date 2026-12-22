import Foundation
import Security

struct AudioDeviceRow: Identifiable, Sendable {
    let id: String
    let name: String
    let connectedDevice: AudioDevice?
    let isPinned: Bool
    let shortcutDigit: Int?

    var isAvailable: Bool { connectedDevice != nil }
    var isDefault: Bool { connectedDevice?.isDefault == true }

    static func visibleWidgetRows(_ rows: [Self], limit: Int) -> [Self] {
        guard limit > 0 else { return [] }
        var visible = Array(rows.prefix(limit))
        if let active = rows.dropFirst(limit).first(where: \.isDefault) {
            visible[limit - 1] = active
        }
        return visible
    }
}

extension AudioDirection {
    var shortcutDigits: [Int] {
        self == .output ? [1, 2, 3, 4, 5] : [6, 7, 8, 9, 0]
    }
}

struct AudioDevicePreferences: Codable, Equatable, Sendable {
    enum RowOrder {
        case menu, widget
    }

    private struct SavedDevice: Codable, Equatable, Sendable {
        let id: String
        let name: String
    }

    // Missing groups mean first run or a legacy favorites file. Empty groups are intentional.
    private typealias Groups = [Int: [SavedDevice]]
    private var outputGroups: Groups?
    private var inputGroups: Groups?
    private var pinnedOutput: SavedDevice?
    private var pinnedInput: SavedDevice?

    private subscript(direction: AudioDirection) -> Groups? {
        get { direction == .output ? outputGroups : inputGroups }
        set {
            switch direction {
            case .output: outputGroups = newValue
            case .input: inputGroups = newValue
            }
        }
    }

    private subscript(pin direction: AudioDirection) -> SavedDevice? {
        get { direction == .output ? pinnedOutput : pinnedInput }
        set {
            switch direction {
            case .output: pinnedOutput = newValue
            case .input: pinnedInput = newValue
            }
        }
    }

    mutating func assign(_ digit: Int?, to row: AudioDeviceRow, for direction: AudioDirection) {
        guard var groups = self[direction], digit.map(direction.shortcutDigits.contains) ?? true else { return }
        if let digit, groups[digit]?.contains(where: { $0.id == row.id }) == true { return }
        for key in direction.shortcutDigits {
            groups[key]?.removeAll { $0.id == row.id }
        }
        if let digit {
            groups[digit, default: []].append(SavedDevice(id: row.id, name: row.name))
        }
        self[direction] = groups
    }

    func nextUID(for digit: Int, in available: [AudioDevice], direction: AudioDirection) -> String? {
        let group = self[direction]?[digit] ?? []
        if let pin = connectedPin(in: available, for: direction) {
            return group.contains(where: { $0.id == pin.id }) ? pin.id : nil
        }
        let connected = group.compactMap { saved in available.first { $0.id == saved.id } }
        guard let index = connected.firstIndex(where: \.isDefault) else { return connected.first?.id }
        return connected[(index + 1) % connected.count].id
    }

    mutating func togglePin(uid: String, available: [AudioDevice], for direction: AudioDirection) {
        if pinnedUID(for: direction) == uid {
            self[pin: direction] = nil
        } else if let device = available.first(where: { $0.id == uid }) {
            self[pin: direction] = SavedDevice(id: uid, name: device.name)
        }
    }

    func pinnedUID(for direction: AudioDirection) -> String? {
        self[pin: direction]?.id
    }

    func connectedPin(in available: [AudioDevice], for direction: AudioDirection) -> AudioDevice? {
        guard let uid = pinnedUID(for: direction) else { return nil }
        return available.first { $0.id == uid }
    }

    mutating func updateDevices(_ available: [AudioDevice], for direction: AudioDirection) {
        if let groups = self[direction] {
            self[direction] = groups.mapValues { group in
                group.map { saved in
                    guard let device = available.first(where: { $0.id == saved.id }) else { return saved }
                    return SavedDevice(id: saved.id, name: device.name)
                }
            }
        } else {
            var groups: Groups = [:]
            for (digit, device) in zip(direction.shortcutDigits, available) {
                groups[digit] = [SavedDevice(id: device.id, name: device.name)]
            }
            self[direction] = groups
        }
        if let device = connectedPin(in: available, for: direction) {
            self[pin: direction] = SavedDevice(id: device.id, name: device.name)
        }
    }

    func rows(available: [AudioDevice], for direction: AudioDirection, order: RowOrder) -> [AudioDeviceRow] {
        let pin = self[pin: direction]
        let groups = self[direction] ?? [:]
        let devices = Dictionary(available.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        func row(_ saved: SavedDevice, digit: Int? = nil) -> AudioDeviceRow {
            let device = devices[saved.id]
            return AudioDeviceRow(
                id: saved.id, name: device?.name ?? saved.name, connectedDevice: device,
                isPinned: saved.id == pin?.id, shortcutDigit: digit
            )
        }

        if order == .widget, let pin, devices[pin.id] != nil {
            return [row(pin)]
        }

        // Groups preserve assignment order. The menu keeps the alphabetical device order.
        var assigned: [AudioDeviceRow] = []
        var digits: [String: Int] = [:]
        for digit in direction.shortcutDigits {
            for saved in groups[digit] ?? [] {
                assigned.append(row(saved, digit: digit))
                digits[saved.id] = digit
            }
        }

        let connected = available.map { device in
            row(SavedDevice(id: device.id, name: device.name), digit: digits[device.id])
        }
        switch order {
        case .menu:
            var rows = connected + assigned.filter { !$0.isAvailable }
            if let pin, !rows.contains(where: \.isPinned) {
                rows.append(row(pin))
            }
            return rows
        case .widget:
            return assigned.filter(\.isAvailable) + connected.filter { $0.shortcutDigit == nil }
        }
    }
}

enum AudioDevicePreferencesSnapshot {
    private static let groupID: String? = {
        guard let task = SecTaskCreateFromSelf(nil),
              let groups = SecTaskCopyValueForEntitlement(task, "com.apple.security.application-groups" as CFString, nil)
                as? [String] else { return nil }
        return groups.first { $0.hasSuffix(".dev.einenmoment.AudioSwitcher.favorites") }
    }()

    static func read() throws -> AudioDevicePreferences? {
        guard let url = try fileURL() else { return nil }
        return try read(at: url)
    }

    static func publish(_ preferences: AudioDevicePreferences) throws -> Bool {
        guard let url = try fileURL(), (try? read(at: url)) != preferences else { return false }
        let data = try JSONEncoder().encode(preferences)
        try data.write(to: url, options: .atomic)
        return true
    }

    private static func read(at url: URL) throws -> AudioDevicePreferences? {
        do {
            return try JSONDecoder().decode(AudioDevicePreferences.self, from: Data(contentsOf: url))
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    private static func fileURL() throws -> URL? {
        guard let groupID else { return nil }
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID) else {
            throw CocoaError(.fileReadNoPermission)
        }
        return container.appending(path: "audio-favorites.json")
    }
}
