import AppIntents
import Foundation
import OSLog

extension AudioDirection {
    var widgetKind: String {
        switch self {
        case .output: "AudioOutputWidget"
        case .input: "AudioInputWidget"
        }
    }

    var switchFailureKey: String {
        "\(widgetKind).lastSwitchFailure"
    }

    private var switchTargetKey: String {
        "\(widgetKind).recentSwitchTarget"
    }

    // WidgetKit can request several timelines for one click. The hint only
    // controls when to stop retrying. Core Audio still supplies the selection.
    var recentSwitchUID: String? {
        guard let target = UserDefaults.standard.dictionary(forKey: switchTargetKey),
              let date = target["date"] as? Date,
              (0..<3).contains(Date().timeIntervalSince(date)) else { return nil }
        return target["uid"] as? String
    }

    fileprivate func clearSwitchStatus() {
        UserDefaults.standard.removeObject(forKey: switchTargetKey)
        UserDefaults.standard.removeObject(forKey: switchFailureKey)
    }

    fileprivate func switchWidgetDevice(uid: String) {
        let settings = UserDefaults.standard
        clearSwitchStatus()
        do {
            if let preferences = try AudioDevicePreferencesSnapshot.read(),
               let pin = preferences.pinnedUID(for: self), pin != uid,
               try AudioDevices.available(for: self).contains(where: { $0.id == pin }) {
                return
            }
            try AudioDevices.setDefault(uid: uid, for: self)
            settings.set(["uid": uid, "date": Date()], forKey: switchTargetKey)
        } catch {
            Logger(subsystem: "dev.einenmoment.AudioSwitcher", category: "Widget")
                .error("Couldn’t switch audio \(self.deviceType, privacy: .public): \(error.localizedDescription, privacy: .private)")
            settings.set(Date(), forKey: switchFailureKey)
        }
    }
}

struct SwitchAudioOutputIntent: AppIntent {
    static let title: LocalizedStringResource = "Switch Audio Output"
    static let isDiscoverable = false

    @Parameter(title: "Audio Output")
    var outputUID: String

    init() {}

    init(outputUID: String) {
        self.outputUID = outputUID
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        AudioDirection.output.switchWidgetDevice(uid: outputUID)
        return .result()
    }
}

struct RefreshAudioOutputsIntent: AppIntent {
    static let title: LocalizedStringResource = "Refresh Audio Outputs"
    static let isDiscoverable = false

    @MainActor
    func perform() async throws -> some IntentResult {
        AudioDirection.output.clearSwitchStatus()
        return .result()
    }
}

struct SwitchAudioInputIntent: AppIntent {
    static let title: LocalizedStringResource = "Switch Audio Input"
    static let isDiscoverable = false

    @Parameter(title: "Audio Input")
    var inputUID: String

    init() {}

    init(inputUID: String) {
        self.inputUID = inputUID
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        AudioDirection.input.switchWidgetDevice(uid: inputUID)
        return .result()
    }
}

struct RefreshAudioInputsIntent: AppIntent {
    static let title: LocalizedStringResource = "Refresh Audio Inputs"
    static let isDiscoverable = false

    @MainActor
    func perform() async throws -> some IntentResult {
        AudioDirection.input.clearSwitchStatus()
        return .result()
    }
}
