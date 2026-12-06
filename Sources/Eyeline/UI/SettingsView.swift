import AppKit
import SwiftUI
import EyelineCore

struct SettingsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        TabView(selection: $model.settingsTab) {
            GeneralSettings(model: model)
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag("general")
            ShortcutSettings(model: model)
                .tabItem { Label("Shortcuts", systemImage: "keyboard") }
                .tag("shortcuts")
            AgentSettings(model: model)
                .tabItem { Label("Agents (MCP)", systemImage: "point.3.connected.trianglepath.dotted") }
                .tag("agents")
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
                Text("Voice pacing listens to the microphone only while the prompter is playing in a voice mode. Speech is recognised on this Mac by macOS; no audio and no transcript is sent anywhere or written to disk. If macOS has no on-device model for your language, Eyeline scrolls by voice level instead of using an online recogniser. Downloading a speech model, which you start yourself from the inspector, is done by macOS from Apple.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct AgentSettings: View {
    @ObservedObject var model: AppModel

    private var claudeCommand: String {
        "claude mcp add eyeline -- \"\(model.mcpServerPath)\""
    }

    private var desktopJSON: String {
        let path = JSONValue.string(model.mcpServerPath).serialized
        return "{\n  \"mcpServers\": {\n    \"eyeline\": {\n      \"command\": \(path)\n    }\n  }\n}"
    }

    var body: some View {
        Form {
            Section {
                Toggle("Let agents control Eyeline", isOn: $model.prefs.controlChannelEnabled)
                LabeledContent("Status") { status }
                if let last = model.lastAgentCommand {
                    LabeledContent("Last command") {
                        Text("\(last.tool) · \(last.date.formatted(date: .omitted, time: .standard))")
                            .foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("A local socket in Eyeline’s Application Support folder, readable only by your user account. Nothing listens on the network. An MCP client starts the bundled eyeline-mcp helper, which talks to that socket.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Section {
                Toggle("Allow agents to edit script files", isOn: $model.prefs.allowAgentEdits)
            } footer: {
                Text("Off: agents can read scripts, drive the prompter and load temporary text, but cannot change a file. On: write_script may overwrite existing Markdown or text files inside the open folder, or the open file.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Section("Claude Code") {
                snippet(claudeCommand, label: "Claude Code command")
            }
            Section("Claude Desktop (claude_desktop_config.json)") {
                snippet(desktopJSON, label: "Claude Desktop configuration")
            }
            if !model.mcpServerInstalled {
                Section {
                    Label("eyeline-mcp is missing from this copy of the app. Rebuild it with Scripts/build-app.sh.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var status: some View {
        if !model.prefs.controlChannelEnabled {
            Label("Off", systemImage: "circle").foregroundStyle(.secondary)
        } else if let error = model.agentChannelError {
            Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
        } else if model.agentClients > 0 {
            Label(model.agentClients == 1 ? "1 agent connected" : "\(model.agentClients) agents connected",
                  systemImage: "circle.fill")
                .foregroundStyle(Theme.recorded)
        } else {
            Label("Listening, no agent connected", systemImage: "circle.dotted").foregroundStyle(.secondary)
        }
    }

    private func snippet(_ text: String, label: String) -> some View {
        HStack(alignment: .top) {
            Text(text)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
            .buttonStyle(.glass)
            .accessibilityLabel("Copy \(label)")
        }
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
