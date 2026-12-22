import OSLog
import SwiftUI
import WidgetKit

@main
struct EinenMomentWidgets: WidgetBundle {
    var body: some Widget {
        AudioOutputWidget()
        AudioInputWidget()
    }
}

private struct AudioOutputWidget: Widget {
    var body: some WidgetConfiguration {
        audioWidgetConfiguration(
            for: .output,
            description: "See available audio outputs and switch your Mac’s default output."
        )
    }
}

private struct AudioInputWidget: Widget {
    var body: some WidgetConfiguration {
        audioWidgetConfiguration(
            for: .input,
            description: "See available audio inputs and switch your Mac’s default input."
        )
    }
}

@MainActor
private func audioWidgetConfiguration(
    for direction: AudioDirection,
    description: LocalizedStringKey
) -> some WidgetConfiguration {
    StaticConfiguration(
        kind: direction.widgetKind,
        provider: AudioDeviceProvider(direction: direction)
    ) { entry in
        AudioDeviceWidgetView(direction: direction, entry: entry)
            .containerBackground(.background, for: .widget)
    }
    .configurationDisplayName(direction.title)
    .description(description)
    .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    .contentMarginsDisabled()
}

private struct AudioDeviceEntry: TimelineEntry {
    let date: Date
    let rows: [AudioDeviceRow]
    var readFailed = false
    var switchFailed = false
    var isPreview = false
}

private struct AudioDeviceProvider: TimelineProvider {
    let direction: AudioDirection

    func placeholder(in context: Context) -> AudioDeviceEntry {
        let names = switch direction {
        case .output: ["Mac Speakers", "Headphones"]
        case .input: ["Mac Microphone", "USB Microphone"]
        }
        let devices = names.enumerated().map { index, name in
            AudioDevice(id: "preview-\(index)", name: name, isDefault: index == 0)
        }
        var preferences = AudioDevicePreferences()
        preferences.updateDevices(devices, for: direction)
        let rows = preferences.rows(available: devices, for: direction, order: .widget)
        return AudioDeviceEntry(date: .now, rows: rows, isPreview: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (AudioDeviceEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : currentEntry())
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<AudioDeviceEntry>) -> Void) {
        Task {
            let entry = await timelineEntry()
            #if DEBUG
            Logger(subsystem: "dev.einenmoment.AudioSwitcher", category: "Widget")
                .notice("Prepared \(entry.rows.count, privacy: .public) rows for \(direction.title, privacy: .public) widget; device read failed: \(entry.readFailed, privacy: .public)")
            #endif
            let refreshDate = entry.date.addingTimeInterval(15 * 60)
            completion(Timeline(entries: [entry], policy: .after(refreshDate)))
        }
    }

    private func timelineEntry() async -> AudioDeviceEntry {
        var entry = currentEntry()
        // A resumed extension can read a stale list. For a widget click we
        // know what to look for, so finish as soon as Core Audio confirms it.
        let delays = direction.recentSwitchUID == nil ? [500] : [40, 80, 140, 240]
        for delay in delays {
            if entry.switchFailed { break }
            if let uid = direction.recentSwitchUID,
               entry.rows.contains(where: { $0.id == uid && $0.isDefault }) {
                break
            }
            do {
                try await Task.sleep(for: .milliseconds(delay))
            } catch {
                break
            }
            let updated = currentEntry()
            if !updated.readFailed { entry = updated }
        }
        return entry
    }

    private func currentEntry() -> AudioDeviceEntry {
        let now = Date.now
        let preferences: AudioDevicePreferences
        do {
            preferences = try AudioDevicePreferencesSnapshot.read() ?? AudioDevicePreferences()
        } catch {
            Logger(subsystem: "dev.einenmoment.AudioSwitcher", category: "Widget")
                .error("Couldn’t read device preferences: \(error.localizedDescription, privacy: .private)")
            preferences = AudioDevicePreferences()
        }

        do {
            let devices = try AudioDevices.available(for: direction)
            let lastFailure = UserDefaults.standard.object(
                forKey: direction.switchFailureKey
            ) as? Date
            let switchFailed = lastFailure.map { now.timeIntervalSince($0) < 60 } ?? false
            let rows = preferences.rows(available: devices, for: direction, order: .widget)
            return AudioDeviceEntry(date: now, rows: rows, switchFailed: switchFailed)
        } catch {
            let rows = preferences.rows(available: [], for: direction, order: .widget)
            return AudioDeviceEntry(date: now, rows: rows, readFailed: true)
        }
    }
}

private struct AudioDeviceWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let direction: AudioDirection
    let entry: AudioDeviceEntry

    private let rowHeight: CGFloat = 22

    var body: some View {
        if entry.rows.isEmpty {
            content(rows: [])
        } else {
            GeometryReader { geometry in
                // Start with an upper bound and let SwiftUI measure the header and status.
                let maximumRows = min(entry.rows.count, max(1, Int(geometry.size.height / rowHeight)))
                ViewThatFits(in: .vertical) {
                    ForEach((1...maximumRows).reversed(), id: \.self) { rowLimit in
                        content(rows: AudioDeviceRow.visibleWidgetRows(entry.rows, limit: rowLimit))
                    }
                }
            }
        }
    }

    private func content(rows: [AudioDeviceRow]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: family == .systemSmall ? 4 : nil) {
                Label(direction.title, systemImage: direction.symbol)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if entry.isPreview {
                    refreshIcon
                } else {
                    refreshButton
                        .buttonStyle(.plain)
                        .accessibilityLabel("Refresh audio \(direction.deviceType)s")
                }
            }

            if entry.readFailed {
                status("Couldn’t read audio \(direction.deviceType)s.")
            } else if entry.rows.isEmpty {
                status("No audio \(direction.deviceType)s available.")
            }

            if !rows.isEmpty {
                VStack(spacing: 0) {
                    ForEach(rows, content: deviceRow)
                }

                let hiddenCount = entry.rows.count - rows.count
                if !entry.switchFailed, hiddenCount > 0 {
                    status("\(hiddenCount) more in the menu bar")
                }
            }

            if entry.switchFailed {
                status("Couldn’t switch \(direction.deviceType). Refresh and try again.")
            }

            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var refreshButton: some View {
        switch direction {
        case .output:
            Button(intent: RefreshAudioOutputsIntent()) { refreshIcon }
        case .input:
            Button(intent: RefreshAudioInputsIntent()) { refreshIcon }
        }
    }

    private var refreshIcon: some View {
        Image(systemName: "arrow.clockwise")
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
    }

    private func deviceRow(_ device: AudioDeviceRow) -> some View {
        Group {
            if entry.isPreview {
                deviceLabel(device)
            } else {
                switch direction {
                case .output:
                    Button(intent: SwitchAudioOutputIntent(outputUID: device.id)) { deviceLabel(device) }
                case .input:
                    Button(intent: SwitchAudioInputIntent(inputUID: device.id)) { deviceLabel(device) }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(device.isDefault ? .isSelected : [])
        .accessibilityValue(device.isPinned ? "Pinned" : "")
        .accessibilityHint(device.shortcutDigit.map { "Shortcut Fn plus \($0)" } ?? "")
    }

    private func deviceLabel(_ device: AudioDeviceRow) -> some View {
        HStack(spacing: 4) {
            if device.isPinned {
                Image(systemName: "pin.fill")
                    .font(.caption2)
                    .frame(width: 9, height: 14, alignment: .leading)
                    .offset(x: -2)
                    .accessibilityHidden(true)
            } else {
                Capsule()
                    .frame(width: 3, height: 14)
                    .opacity(device.isDefault ? 1 : 0)
                    .accessibilityHidden(true)
            }
            Text(device.name)
                .lineLimit(1)
            Spacer(minLength: 4)
            if let digit = device.shortcutDigit {
                Text("Fn+\(digit)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .accessibilityHidden(true)
            }
        }
        .font(.callout)
        .frame(height: rowHeight)
        .contentShape(Rectangle())
    }

    private func status(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}
