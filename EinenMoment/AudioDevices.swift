import CoreAudio
import Dispatch
import Foundation
import IOKit.audio
import IOKit.ps

enum AudioDirection: CaseIterable, Sendable {
    case output, input

    var title: String {
        switch self {
        case .output: "Audio Output"
        case .input: "Audio Input"
        }
    }

    var deviceType: String {
        switch self {
        case .output: "output"
        case .input: "input"
        }
    }

    var symbol: String {
        switch self {
        case .output: "speaker.wave.2"
        case .input: "mic"
        }
    }
}

struct AudioDevice: Identifiable, Equatable {
    let id: String
    let name: String
    let isDefault: Bool
    var iconURL: URL?
    var iconSymbol: String?
}

enum AudioDeviceSymbols {
    // An internal battery distinguishes portable Macs from desktops with a UPS.
    private static let hasInternalBattery: Bool = {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else {
            return false
        }
        return sources.contains { source in
            let properties = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any]
            return properties?[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
        }
    }()

    static func symbol(for device: AudioHardwareDevice, direction: AudioDirection) -> String? {
        let streamDirection: AudioHardwareDirection = direction == .output ? .output : .input
        let terminals = (try? device.streams)?.compactMap { stream -> UInt32? in
            guard (try? stream.direction) == streamDirection else { return nil }
            return try? stream.terminalType
        } ?? []
        return symbol(for: direction, transport: try? device.transportType,
                      terminals: terminals, portable: hasInternalBattery)
    }

    static func symbol(for direction: AudioDirection, transport: UInt32?,
                       terminals: [UInt32], portable: Bool) -> String? {
        // Drivers report both Core Audio four-character codes and IOKit terminal IDs.
        if terminals.contains(UInt32(BIDIRECTIONAL_HEADSET)) ||
            terminals.contains(kAudioStreamTerminalTypeHeadsetMicrophone) {
            return "headphones"
        }
        if transport == kAudioDeviceTransportTypeContinuityCaptureWired ||
            transport == kAudioDeviceTransportTypeContinuityCaptureWireless {
            return "iphone"
        }
        guard direction == .output else { return nil }
        if terminals.contains(kAudioStreamTerminalTypeHeadphones) ||
            terminals.contains(UInt32(OUTPUT_HEADPHONES)) {
            return "headphones"
        }
        if terminals.contains(kAudioStreamTerminalTypeHDMI) ||
            terminals.contains(kAudioStreamTerminalTypeDisplayPort) {
            return "display"
        }
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn where terminals.contains(kAudioStreamTerminalTypeSpeaker)
            || terminals.contains(UInt32(OUTPUT_SPEAKER)):
            return portable ? "laptopcomputer" : "desktopcomputer"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort:
            return "display"
        case kAudioDeviceTransportTypeAirPlay:
            return "airplayaudio"
        default:
            return nil
        }
    }
}

enum AudioDevices {
    private static let system = AudioHardwareSystem.shared

    static func available(for direction: AudioDirection, includeIcons: Bool = false) throws -> [AudioDevice] {
        let defaultID = switch direction {
        case .output: try system.defaultOutputDevice?.id
        case .input: try system.defaultInputDevice?.id
        }

        return try system.devices.compactMap { device -> AudioDevice? in
            // A device can disappear while Core Audio is reading its properties.
            guard let uid = try? device.uid,
                  (try? canBeDefault(device, for: direction)) == true else {
                return nil
            }

            let symbol = includeIcons ? AudioDeviceSymbols.symbol(for: device, direction: direction) : nil
            return AudioDevice(
                id: uid,
                name: (try? device.name) ?? "Unnamed \(direction.title)",
                isDefault: device.id == defaultID,
                iconURL: includeIcons && symbol == nil ? try? device.icon : nil,
                iconSymbol: symbol
            )
        }.sorted { first, second in
            let order = first.name.localizedStandardCompare(second.name)
            return order == .orderedSame ? first.id < second.id : order == .orderedAscending
        }
    }

    static func setDefault(uid: String, for direction: AudioDirection) throws {
        guard let device = try system.devices.first(where: { (try? $0.uid) == uid }),
              try canBeDefault(device, for: direction) else {
            throw DeviceUnavailable(direction: direction)
        }

        switch direction {
        case .output: try system.setDefaultOutputDevice(device)
        case .input: try system.setDefaultInputDevice(device)
        }
    }

    private static func canBeDefault(_ device: AudioHardwareDevice, for direction: AudioDirection) throws -> Bool {
        guard try device.isAlive else { return false }
        return switch direction {
        case .output: try device.canBeDefaultOutputDevice
        case .input: try device.canBeDefaultInputDevice
        }
    }

    @MainActor
    static func changes() throws -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let observation = try ChangeObservation(systemID: system.id, continuation: continuation)
        continuation.onTermination = { _ in
            Task { @MainActor in observation.stop() }
        }
        return stream
    }

    private struct ChangeListener: PropertyListenerDelegate {
        let onChange: @Sendable ([AudioObjectPropertyAddress]) -> Void

        func propertiesChanged(properties: [AudioObjectPropertyAddress]) {
            onChange(properties)
        }
    }

    @MainActor
    private final class ChangeObservation {
        private struct DeviceObservation {
            let device: AudioHardwareDevice
            var addresses: [AudioObjectPropertyAddress] = []
        }

        private let system: AudioHardwareSystem
        private let continuation: AsyncStream<Void>.Continuation
        private let systemAddresses = [
            address(kAudioHardwarePropertyDevices),
            address(kAudioHardwarePropertyDefaultOutputDevice),
            address(kAudioHardwarePropertyDefaultInputDevice)
        ]
        private let deviceAddresses = [
            address(kAudioDevicePropertyDeviceIsAlive)
        ] + [kAudioObjectPropertyScopeOutput, kAudioObjectPropertyScopeInput].flatMap { scope in
            [
                address(kAudioDevicePropertyDeviceCanBeDefaultDevice, scope: scope),
                address(kAudioDevicePropertyStreams, scope: scope),
                address(kAudioDevicePropertyStreamConfiguration, scope: scope)
            ]
        }
        private var devices: [AudioObjectID: DeviceObservation] = [:]
        private var settling: Task<Void, Never>?

        init(systemID: AudioObjectID, continuation: AsyncStream<Void>.Continuation) throws {
            system = AudioHardwareSystem(id: systemID)
            self.continuation = continuation
            system.delegates = [ChangeListener { [weak self] addresses in
                let deviceListChanged = addresses.contains {
                    $0.mSelector == kAudioHardwarePropertyDevices
                }
                // Core Audio delivers this delegate on the main queue.
                MainActor.assumeIsolated { self?.systemChanged(deviceListChanged: deviceListChanged) }
            }]

            do {
                try system.addListener(forProperties: systemAddresses, dispatchQueue: .main)
            } catch {
                stop()
                throw error
            }
            observeDevices()
        }

        func stop() {
            settling?.cancel()
            try? system.removeListener(forProperties: systemAddresses)
            system.delegates = []
            for observation in devices.values {
                stopObserving(observation)
            }
            devices.removeAll()
        }

        private func systemChanged(deviceListChanged: Bool) {
            if deviceListChanged {
                observeDevices()
                settling?.cancel()
                // Some drivers expose the device before its audio properties are ready.
                settling = Task { [weak self] in
                    do {
                        try await Task.sleep(for: .milliseconds(750))
                    } catch {
                        return
                    }
                    self?.observeDevices()
                    self?.continuation.yield(())
                }
            }
            continuation.yield(())
        }

        private func observeDevices() {
            guard let current = try? system.devices else { return }
            let currentIDs = Set(current.map(\.id))
            for id in Set(devices.keys).subtracting(currentIDs) {
                if let observation = devices.removeValue(forKey: id) {
                    stopObserving(observation)
                }
            }

            for listedDevice in current {
                var observation: DeviceObservation
                if let existing = devices[listedDevice.id] {
                    observation = existing
                } else {
                    let device = AudioHardwareDevice(id: listedDevice.id)
                    device.delegates = [ChangeListener { [continuation] _ in
                        continuation.yield(())
                    }]
                    observation = DeviceObservation(device: device)
                }

                for address in deviceAddresses {
                    guard !observation.addresses.contains(where: {
                        $0.mSelector == address.mSelector && $0.mScope == address.mScope && $0.mElement == address.mElement
                    }) else { continue }
                    var property = address
                    guard AudioObjectHasProperty(listedDevice.id, &property) else { continue }
                    do {
                        try observation.device.addListener(forProperties: [address], dispatchQueue: .main)
                        observation.addresses.append(address)
                    } catch {
                        // The device can disappear while listeners are being installed.
                        continue
                    }
                }
                devices[listedDevice.id] = observation
            }
        }

        private func stopObserving(_ observation: DeviceObservation) {
            try? observation.device.removeListener(forProperties: observation.addresses)
            observation.device.delegates = []
        }
    }

    private static func address(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private struct DeviceUnavailable: LocalizedError {
        let direction: AudioDirection
        var errorDescription: String? { "This audio \(direction.deviceType) is no longer available." }
    }
}
