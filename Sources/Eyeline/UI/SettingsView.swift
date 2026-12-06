import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        TabView {
            GeneralSettings(model: model)
                .tabItem { Label("General", systemImage: "gearshape") }
            ShortcutSettings(model: model)
                .tabItem { Label("Shortcuts", systemImage: "keyboard") }
        }
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct GeneralSettings: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section("Library") {
                Toggle("Include every Markdown and text file", isOn: $model.prefs.includeAllMarkdown)
                Text("Off: only files named notes.md are listed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Script") {
                Toggle("Show “Resources” and what follows it", isOn: $model.prefs.includeUnspokenSections)
                Text("Link lists at the end of a script are not spoken, so they are left out by default.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Starting") {
                Picker("Countdown before scrolling", selection: $model.prefs.countdownSeconds) {
                    Text("Off").tag(0)
                    Text("3 seconds").tag(3)
                    Text("5 seconds").tag(5)
                }
                Toggle("Count down every time you resume", isOn: $model.prefs.countdownOnResume)
                    .disabled(model.prefs.countdownSeconds == 0)
            }
            Section("Privacy") {
                Text("Eyeline works entirely on this Mac. It makes no network connections, collects nothing, and only reads the files you open.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct ShortcutSettings: View {
    @ObservedObject var model: AppModel
    @StateObject private var recorder = ShortcutRecorder()

    var body: some View {
        Form {
            Section {
                Toggle("Enable global shortcuts", isOn: $model.prefs.hotKeysEnabled)
            } footer: {
                Text("Global shortcuts work while another app is in front — your browser, your slides, your recorder. No Accessibility permission is needed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Section("Global shortcuts") {
                ForEach(HotKeyAction.allCases) { action in
                    HStack {
                        Text(action.title)
                        if model.failedHotKeys.contains(action) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.yellow)
                                .help("Another app already uses this combination. Pick a different one.")
                                .accessibilityLabel("Unavailable: used by another app")
                        }
                        Spacer()
                        ShortcutField(model: model, recorder: recorder, action: action)
                    }
                }
                HStack {
                    Text("Click a shortcut, then press the new keys. Esc cancels, ⌫ clears.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Restore Defaults") { model.resetHotKeys() }
                        .disabled(model.prefs.hotKeys.isEmpty)
                }
            }
            .disabled(!model.prefs.hotKeysEnabled)
        }
        .formStyle(.grouped)
        .onDisappear { recorder.stop(model: model) }
    }
}

struct ShortcutField: View {
    @ObservedObject var model: AppModel
    @ObservedObject var recorder: ShortcutRecorder
    let action: HotKeyAction

    var body: some View {
        let recording = model.recordingHotKey == action
        let combo = model.prefs.combo(for: action)
        Button {
            recording ? recorder.stop(model: model) : recorder.start(action, model: model)
        } label: {
            Text(recording ? "Press keys…" : (combo?.display ?? "None"))
                .font(.body.monospaced())
                .foregroundStyle(recording ? Theme.amber : (combo == nil ? .secondary : .primary))
                .frame(minWidth: 110)
        }
        .accessibilityLabel("\(action.title) shortcut")
        .accessibilityValue(recording ? "recording" : (combo?.spokenDescription ?? "not set"))
    }
}

/// Captures the next key press for a shortcut field.
final class ShortcutRecorder: ObservableObject {
    private var monitor: Any?

    func start(_ action: HotKeyAction, model: AppModel) {
        stop(model: model)
        // Unregister while recording, or pressing an existing shortcut would trigger it.
        model.recordingHotKey = action
        model.registerHotKeys()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak model] event in
            guard let self, let model else { return event }
            let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if event.keyCode == 53, flags.isEmpty { // Esc
                self.stop(model: model)
                return nil
            }
            if event.keyCode == 51, flags.isEmpty { // Delete clears
                self.stop(model: model)
                model.setHotKey(nil, for: action)
                return nil
            }
            guard let combo = HotKeyCombo(event: event) else {
                NSSound.beep()
                return nil
            }
            self.stop(model: model)
            model.setHotKey(combo, for: action)
            return nil
        }
    }

    func stop(model: AppModel) {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        if model.recordingHotKey != nil {
            model.recordingHotKey = nil
            model.registerHotKeys()
        }
    }
}

/// Help ▸ Keyboard Shortcuts.
struct ShortcutsSheet: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    private let appShortcuts: [(String, String)] = [
        ("Play / Pause", "⌘↩"),
        ("Restart from the top", "⇧⌘R"),
        ("Next / previous cue", "⌘]  ⌘["),
        ("Back one paragraph", "⌘⌫"),
        ("Faster / slower", "⌘=  ⌘-"),
        ("Larger / smaller text", "⌥⌘=  ⌥⌘-"),
        ("Show or hide the prompter", "⌘P"),
        ("Notch, Floating, Full Screen", "⌘1  ⌘2  ⌘3"),
        ("Next / previous lesson", "⌥⌘↓  ⌥⌘↑"),
        ("Mark as recorded", "⌘D"),
        ("Open file / folder", "⌘O  ⇧⌘O"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Keyboard Shortcuts")
                .font(.title2.weight(.semibold))
                .padding(.bottom, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    group("Anywhere, even while another app is in front") {
                        ForEach(HotKeyAction.allCases) { action in
                            row(action.title, model.prefs.hotKeysEnabled ? (model.prefs.combo(for: action)?.display ?? "—") : "off")
                        }
                    }
                    group("In Eyeline") {
                        ForEach(appShortcuts, id: \.0) { item in
                            row(item.0, item.1)
                        }
                    }
                    group("In the full-screen prompter") {
                        row("Play / Pause", "Space")
                        row("Faster / slower", "↑  ↓")
                        row("Next / previous cue", "→  ←")
                        row("Back one paragraph", "⌫")
                        row("Leave full screen", "Esc")
                    }
                }
            }

            HStack {
                SettingsLink { Text("Change Global Shortcuts…") }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 14)
        }
        .padding(22)
        .frame(width: 460, height: 560)
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            VStack(spacing: 0) { content() }
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private func row(_ title: String, _ keys: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(keys)
                .font(.body.monospaced())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}
