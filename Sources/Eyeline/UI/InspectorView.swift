import AppKit
import EyelineCore
import SwiftUI

struct InspectorView: View {
    @ObservedObject var model: AppModel

    private var fontSize: Binding<Double> {
        Binding(
            get: { model.prefs.fontSize(for: model.prefs.mode) },
            set: { model.prefs.setFontSize($0, for: model.prefs.mode) })
    }

    var body: some View {
        Form {
            Section("Prompter") {
                Picker("Mode", selection: $model.prefs.mode) {
                    ForEach(PrompterMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                switch model.prefs.mode {
                case .notch:
                    DisplayPicker(title: "Display", selection: $model.prefs.notchDisplay, automaticTitle: "Automatic")
                    LabeledSlider("Width", value: $model.prefs.notchWidth, range: 320...1100, step: 10, unit: "pt")
                    LabeledSlider("Height", value: $model.prefs.notchHeight, range: 140...700, step: 10, unit: "pt")
                    if let screen = model.windows.notchScreen, !screen.hasNotch {
                        Text("This display has no camera notch, so Eyeline draws its own at the top centre.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                case .floating:
                    Picker("Background", selection: $model.prefs.floatingBackground) {
                        Text("Glass").tag(FloatingBackground.glass)
                        Text("Solid black").tag(FloatingBackground.solid)
                    }
                    .help("Glass lets the desktop show through, smoked for contrast. Solid black is the most legible.")
                    if model.prefs.floatingBackground == .solid {
                        LabeledSlider("Opacity", value: $model.prefs.floatingOpacity, range: 0.3...1, step: 0.02, percent: true)
                    }
                    Text("Drag the panel anywhere and resize it from its edges. Its place is remembered for each display.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .fullScreen:
                    DisplayPicker(title: "Display", selection: $model.prefs.fullScreenDisplay, automaticTitle: "Main display")
                    Text("Press Esc to leave full screen. Space, arrows and ⌫ work without modifiers there.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Toggle("Floating remote", isOn: $model.prefs.remoteVisible)
                    .help("A small pill of controls that stays on top. Drag it by its handle, for example to a second display.")
                Toggle("Mirror for teleprompter glass", isOn: $model.prefs.mirror)
                Toggle("Click-through", isOn: $model.prefs.clickThrough)
                    .help("The prompter ignores the mouse, so it never blocks what is under it. Its hover controls and click-to-pause need this off; shortcuts, the menu bar and the floating remote keep working.")
                Toggle("Click the text to play or pause", isOn: $model.prefs.clickTextToToggle)
                    .disabled(model.prefs.clickThrough)
                    .help("A click anywhere on the prompter text toggles playback. Dragging still moves the floating panel.")
                Toggle("Hide from screen capture", isOn: $model.prefs.hideFromCapture)
                Text("Asks macOS to leave the prompter out of screenshots and recordings. Not every recorder honours this: do a short test recording first.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            PacingSection(model: model, voice: model.voice)

            Section("Reading") {
                LabeledSlider("Speed", value: $model.prefs.wpm, range: 60...260, step: 5, unit: "wpm")
                if let target = model.document.metadata.targetSeconds,
                   let fitted = Pacing.wpm(toRead: model.document.totalWeight, in: target),
                   (90...220).contains(fitted) {
                    // Only offered when the target is plausible as pure speaking time; lessons
                    // with long demos have targets no reading speed should try to match.
                    let rounded = Pacing.clampWPM((fitted / 5).rounded() * 5)
                    Button("Fit to target: \(Int(rounded)) wpm") { model.prefs.wpm = rounded }
                        .disabled(rounded == model.prefs.wpm)
                        .help("Set the speed that finishes this script in its target duration")
                }
                Toggle("Pause at each cue", isOn: $model.prefs.pauseAtCues)
                    .help("Stops at every slide or screen cue so you can switch, then continue with Play")
                Picker("Countdown", selection: $model.prefs.countdownSeconds) {
                    Text("Off").tag(0)
                    Text("3 seconds").tag(3)
                    Text("5 seconds").tag(5)
                }
                Toggle("Focus line", isOn: $model.prefs.focusLine)
                    .help("Keeps the line being read bright and dims the rest")
                LabeledSlider("Line position", value: $model.prefs.readingLine, range: 0.12...0.6, step: 0.01, percent: true)
            }

            Section("Text") {
                LabeledSlider("Size", value: fontSize, range: 14...120, step: 1, unit: "pt")
                LabeledSlider("Line spacing", value: $model.prefs.lineSpacing, range: 1...2, step: 0.05, decimals: 2)
                if model.prefs.mode != .notch {
                    LabeledSlider("Column width", value: $model.prefs.columnWidth, range: 360...1400, step: 20, unit: "pt")
                }
                Picker("Alignment", selection: $model.prefs.alignment) {
                    Label("Left", systemImage: "text.alignleft").tag(TextAlignmentChoice.leading)
                    Label("Centre", systemImage: "text.aligncenter").tag(TextAlignmentChoice.center)
                }
                .pickerStyle(.segmented)
                .labelStyle(.iconOnly)
                Picker("Font", selection: $model.prefs.font) {
                    ForEach(FontChoice.allCases) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
            }
        }
        .formStyle(.grouped)
        // Keep the grouped cards off the column edges and give the sections room.
        .contentMargins(.horizontal, 14, for: .scrollContent)
        .contentMargins(.vertical, 12, for: .scrollContent)
    }
}

/// Timed, Voice or Voice Level, and everything the voice modes need.
struct PacingSection: View {
    @ObservedObject var model: AppModel
    @ObservedObject var voice: VoiceController

    private var selectedLocaleInstalled: Bool? {
        voice.locales.first { $0.id == model.prefs.voiceLocale }?.installed
    }

    var body: some View {
        Section("Pacing") {
            Picker("Follow", selection: $model.prefs.pacingMode) {
                ForEach(PacingMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("Pacing")
            Text(explanation)
                .font(.caption)
                .foregroundStyle(.secondary)

            if let problem = voice.problem {
                VStack(alignment: .leading, spacing: 6) {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.yellow)
                    if voice.needsMicrophonePermission {
                        Button("Open Microphone Settings…") { voice.openMicrophoneSettings() }
                            .controlSize(.small)
                    }
                }
            }

            if model.prefs.pacingMode != .timed {
                Picker("Microphone", selection: $model.prefs.microphoneUID) {
                    Text("System default").tag("")
                    ForEach(voice.inputs) { input in
                        Text(input.name).tag(input.id)
                    }
                    if !model.prefs.microphoneUID.isEmpty, !voice.inputs.contains(where: { $0.id == model.prefs.microphoneUID }) {
                        Text("Disconnected microphone").tag(model.prefs.microphoneUID)
                    }
                }
                if model.prefs.pacingMode == .voice {
                    Picker("Language", selection: $model.prefs.voiceLocale) {
                        ForEach(voice.locales) { choice in
                            Text(choice.installed ? choice.name : "\(choice.name) (not installed)").tag(choice.id)
                        }
                        if !voice.locales.contains(where: { $0.id == model.prefs.voiceLocale }) {
                            Text(model.prefs.voiceLocale).tag(model.prefs.voiceLocale)
                        }
                    }
                    if voice.locales.isEmpty {
                        Text("This Mac offers no on-device speech recognition. Voice mode follows your voice level instead.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if selectedLocaleInstalled == false {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("The speech model for this language is not on this Mac yet. Until it is, Voice follows your voice level instead of your words.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button(voice.installingModel ? "Downloading…" : "Download Model from Apple") { voice.installModel() }
                                .controlSize(.small)
                                .disabled(voice.installingModel)
                                .help("macOS downloads the model. It is the only time anything here uses the network; your audio never does.")
                        }
                    }
                }
                VoiceLevelMeter(meter: voice.meter, state: voice.state)
                LabeledSlider("Sensitivity", value: sensitivity, range: 0...1, step: 0.05, percent: true)
                    .help("How far above the room's background noise a sound must be to count as speech. Raise it if the text holds while you talk; lower it if it scrolls on noise.")
                Text("Listens only while playing. Speech is recognised on this Mac; no audio or transcript is saved or sent anywhere.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear { voice.refreshChoices() }
    }

    /// Sensitivity 0…1 shown to the user, stored as a margin of 24…6 dB above the floor.
    private var sensitivity: Binding<Double> {
        Binding(
            get: { min(max((24 - model.prefs.voiceSensitivity) / 18, 0), 1) },
            set: { model.prefs.voiceSensitivity = 24 - $0 * 18 })
    }

    private var explanation: String {
        switch model.prefs.pacingMode {
        case .timed:
            "Scrolls at the speed set below."
        case .voice:
            "Follows the words you say. Holds when you pause or go off script, goes back when you repeat a sentence, and keeps moving at the set speed through code."
        case .voiceLevel:
            "Scrolls at the speed set below while you are speaking, and holds when you are silent."
        }
    }
}

/// Live input level with the speech threshold marked, and what voice pacing is doing.
struct VoiceLevelMeter: View {
    @ObservedObject var meter: VoiceMeter
    let state: VoiceState

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(state == .off ? "Press play to listen" : state.label, systemImage: state.symbol)
                Spacer()
            }
            .font(.callout)
            .foregroundStyle(state == .off ? .secondary : .primary)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule()
                        .fill(meter.isSpeech ? Theme.recorded : Color.secondary)
                        .frame(width: max(geometry.size.width * meter.level, 0))
                    Rectangle()
                        .fill(.primary.opacity(0.55))
                        .frame(width: 1.5)
                        .offset(x: geometry.size.width * meter.threshold)
                        .opacity(state == .off ? 0 : 1)
                }
            }
            .frame(height: 6)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Microphone level")
            .accessibilityValue("\(Int(meter.level * 100)) percent" + (meter.isSpeech ? ", speech detected" : ""))
            if !meter.heard.isEmpty {
                Text("Heard: … \(meter.heard)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
        }
        .padding(.vertical, 2)
    }
}

/// The mic state as a small coloured mark, for the menu bar remote.
struct VoiceBadge: View {
    @ObservedObject var model: AppModel
    @ObservedObject var voice: VoiceController

    var body: some View {
        if model.prefs.pacingMode != .timed {
            Image(systemName: voice.problem != nil && voice.state == .off ? "exclamationmark.triangle.fill" : voice.state.symbol)
                .foregroundStyle(voice.state == .following ? Theme.recorded : voice.state == .offScript ? Theme.amber : Color.secondary)
                .help(voice.problem ?? voice.state.label)
                .accessibilityLabel(voice.problem ?? voice.state.label)
        }
    }
}

/// A slider with its value written out, the way System Settings does it.
struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    var unit = ""
    var percent = false
    var decimals = 0

    init(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double,
         unit: String = "", percent: Bool = false, decimals: Int = 0) {
        self.title = title
        self._value = value
        self.range = range
        self.step = step
        self.unit = unit
        self.percent = percent
        self.decimals = decimals
    }

    private var formatted: String {
        if percent { return "\(Int((value * 100).rounded()))%" }
        let number = decimals > 0 ? String(format: "%.\(decimals)f", value) : "\(Int(value.rounded()))"
        return unit.isEmpty ? number : "\(number) \(unit)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                Text(formatted)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            // Snapped by hand: a stepped SwiftUI slider draws a tick for every step.
            Slider(value: Binding(
                get: { value },
                set: { value = min(max(($0 / step).rounded() * step, range.lowerBound), range.upperBound) }
            ), in: range)
                .labelsHidden()
                .accessibilityLabel(title)
                .accessibilityValue(formatted)
        }
        .padding(.vertical, 3)
    }
}

struct DisplayPicker: View {
    let title: String
    @Binding var selection: String
    let automaticTitle: String
    @StateObject private var displays = DisplayList()

    var body: some View {
        Picker(title, selection: $selection) {
            Text(automaticTitle).tag("")
            ForEach(displays.screens) { screen in
                Text(screen.name).tag(screen.key)
            }
            if !selection.isEmpty, !displays.screens.contains(where: { $0.key == selection }) {
                Text("Disconnected display").tag(selection)
            }
        }
    }
}

/// The connected displays, refreshed when one is plugged in or removed.
final class DisplayList: ObservableObject {
    struct Entry: Identifiable {
        let key: String
        let name: String
        var id: String { key }
    }

    @Published private(set) var screens: [Entry] = []
    private var observer: NSObjectProtocol?

    init() {
        refresh()
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    private func refresh() {
        screens = NSScreen.screens.map { screen in
            Entry(key: screen.displayKey, name: screen.localizedName + (screen.hasNotch ? " (notch)" : ""))
        }
    }
}
