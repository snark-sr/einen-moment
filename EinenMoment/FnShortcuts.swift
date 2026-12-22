import Carbon.HIToolbox
import CoreGraphics
import Foundation

@MainActor
final class FnShortcuts {
    private static let keyCodes = [
        kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4,
        kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9
    ].map(Int64.init)

    var targets: [Int: AudioDirection] = [:]

    private let onSelect: @MainActor (Int, AudioDirection) -> Void
    private let onInterrupted: @MainActor () -> Void
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var consumedKeys: Set<Int64> = []

    init(
        onSelect: @escaping @MainActor (Int, AudioDirection) -> Void,
        onInterrupted: @escaping @MainActor () -> Void
    ) {
        self.onSelect = onSelect
        self.onInterrupted = onInterrupted
    }

    func start() -> Bool {
        if let tap, CGEvent.tapIsEnabled(tap: tap) { return true }
        stop()

        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }

                let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
                let flags = event.flags
                let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0

                // This source is installed on the main run loop.
                let consumed = MainActor.assumeIsolated {
                    Unmanaged<FnShortcuts>.fromOpaque(context).takeUnretainedValue()
                        .shouldConsume(type: type, keyCode: keyCode, flags: flags, isRepeat: isRepeat)
                }
                return consumed ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }

        guard let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
            CFMachPortInvalidate(tap)
            return false
        }

        self.tap = tap
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        return true
    }

    func stop() {
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        if let tap {
            CFMachPortInvalidate(tap)
        }
        source = nil
        tap = nil
        consumedKeys.removeAll()
    }

    private func shouldConsume(type: CGEventType, keyCode: Int64, flags: CGEventFlags, isRepeat: Bool) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            consumedKeys.removeAll()
            if type == .tapDisabledByTimeout, let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
                if CGEvent.tapIsEnabled(tap: tap) { return false }
            }
            onInterrupted()
            return false
        }

        if type == .keyUp {
            return consumedKeys.remove(keyCode) != nil
        }
        guard type == .keyDown else { return false }
        if consumedKeys.contains(keyCode) { return true }

        let otherModifiers: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
        guard flags.contains(.maskSecondaryFn),
              flags.intersection(otherModifiers).isEmpty,
              !isRepeat,
              let digit = Self.keyCodes.firstIndex(of: keyCode),
              let direction = targets[digit] else {
            return false
        }

        consumedKeys.insert(keyCode)
        DispatchQueue.main.async { [weak self] in
            guard let self, targets[digit] == direction else { return }
            onSelect(digit, direction)
        }
        return true
    }
}
