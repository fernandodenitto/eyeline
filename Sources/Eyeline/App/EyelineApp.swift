import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var pending: [URL] = []
    private var started = false
    private var previewWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // `open Eyeline.app --args path/to/script.md`
        let arguments = Array(CommandLine.arguments.dropFirst())
        let fromArguments = arguments
            .filter { !$0.hasPrefix("-") && $0.contains("/") && FileManager.default.fileExists(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
        started = true
        let model = AppModel.shared
        model.start(openingFiles: pending + fromArguments)
        pending = []

        // `--sample`, `--show notch|floating|fullscreen` and `--play` script a launch, e.g.
        // from a recording-setup shortcut.
        if arguments.contains("--sample") { model.openSample() }
        if let flag = arguments.firstIndex(of: "--show"), arguments.indices.contains(flag + 1) {
            let modes: [String: PrompterMode] = ["notch": .notch, "floating": .floating, "fullscreen": .fullScreen]
            if let mode = modes[arguments[flag + 1].lowercased()] {
                model.setMode(mode)
                model.showPrompter()
            }
        }
        debugLaunch(arguments)

        // The only way a launch starts playback. Restored state is always paused.
        if arguments.contains("--play"), model.hasDocument {
            model.play(origin: "launch argument --play")
        }
    }

    /// Switches for screenshots and manual testing; see README ▸ Building.
    private func debugLaunch(_ arguments: [String]) {
        if arguments.contains("--dark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
        if let flag = arguments.firstIndex(of: "--settings") {
            if arguments.indices.contains(flag + 1), !arguments[flag + 1].hasPrefix("-") {
                AppModel.shared.settingsTab = arguments[flag + 1]
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                NSApp.activate(ignoringOtherApps: true)
                AppModel.shared.openSettingsAction?()
            }
        }
        // `--tall`: a main window tall enough to show the whole inspector in one capture.
        if arguments.contains("--tall") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                guard let window = NSApp.windows.first(where: { $0.canBecomeMain && $0.isVisible }),
                      let screen = window.screen ?? NSScreen.main else { return }
                var frame = window.frame
                frame.size.height = screen.visibleFrame.height
                frame.origin.y = screen.visibleFrame.minY
                window.setFrame(frame, display: true)
            }
        }
        // The menu bar popover cannot be opened from code, so this shows its content in a
        // plain window instead.
        if arguments.contains("--preview-menu-bar") {
            let model = AppModel.shared
            let window = NSWindow(
                contentRect: CGRect(x: 0, y: 0, width: 340, height: 300),
                styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "Menu bar remote"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: MenuBarRemote(model: model, engine: model.engine))
            window.center()
            window.orderFrontRegardless()
            previewWindow = window
        }
    }

    /// Files dropped on the Dock icon, opened from Finder, or sent with `open -a Eyeline`.
    func application(_ application: NSApplication, open urls: [URL]) {
        if started {
            AppModel.shared.open(urls: urls)
        } else {
            pending.append(contentsOf: urls)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppModel.shared.shutDown()
    }

    /// The prompter panels and the menu bar item outlive the main window.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
}

struct EyelineApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        Window("Eyeline", id: "main") {
            ContentView(model: model)
                .tint(Theme.amber)
                .background(MainWindowOpener(model: model))
        }
        .defaultSize(width: 1320, height: 820)
        .commands { EyelineCommands(model: model) }

        Settings {
            SettingsView(model: model)
                .tint(Theme.amber)
        }

        MenuBarExtra {
            MenuBarRemote(model: model, engine: model.engine)
        } label: {
            Image(systemName: model.isPlaying ? "text.line.first.and.arrowtriangle.forward" : "text.alignleft")
                .accessibilityLabel("Eyeline")
        }
        .menuBarExtraStyle(.window)
    }
}

struct EyelineCommands: Commands {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open File…") { model.chooseFile() }
                .keyboardShortcut("o")
            Button("Open Folder…") { model.chooseFolder() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            Menu("Open Recent") {
                ForEach(model.recentURLs, id: \.path) { url in
                    Button(url.deletingLastPathComponent().lastPathComponent + "/" + url.lastPathComponent) {
                        model.openFile(url)
                    }
                }
                if !model.recentURLs.isEmpty { Divider() }
                Button("Clear Menu") { model.clearRecents() }
                    .disabled(model.recentURLs.isEmpty)
            }
            Button("Open Sample Script") { model.openSample() }
            Divider()
            Button("Rescan Folder") { model.rescanLibrary() }
                .keyboardShortcut("r")
                .disabled(model.libraryRootURL == nil)
        }

        CommandMenu("Prompter") {
            Button(model.isPlaying ? "Pause" : "Play") { model.togglePlay(origin: "menu") }
                .keyboardShortcut(.return)
            Button("Restart from the Top") { model.engine.restart() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            Divider()
            Button("Next Cue") { model.engine.nextCue() }
                .keyboardShortcut("]")
            Button("Previous Cue") { model.engine.previousCue() }
                .keyboardShortcut("[")
            Button("Back One Paragraph") { model.engine.backOneParagraph() }
                .keyboardShortcut(.delete)
            Divider()
            Button("Faster") { model.changeSpeed(by: 5) }
                .keyboardShortcut("=")
            Button("Slower") { model.changeSpeed(by: -5) }
                .keyboardShortcut("-")
            Button("Larger Text") { model.changeFontSize(by: 2) }
                .keyboardShortcut("=", modifiers: [.command, .option])
            Button("Smaller Text") { model.changeFontSize(by: -2) }
                .keyboardShortcut("-", modifiers: [.command, .option])
            Divider()
            Button(model.prompterVisible ? "Hide Prompter" : "Show Prompter") { model.togglePrompter() }
                .keyboardShortcut("p")
            Picker("Mode", selection: $model.prefs.mode) {
                Text("Notch").tag(PrompterMode.notch).keyboardShortcut("1")
                Text("Floating").tag(PrompterMode.floating).keyboardShortcut("2")
                Text("Full Screen").tag(PrompterMode.fullScreen).keyboardShortcut("3")
            }
            .pickerStyle(.inline)
            Picker("Pacing", selection: $model.prefs.pacingMode) {
                ForEach(PacingMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.inline)
            Toggle("Mirror Text", isOn: $model.prefs.mirror)
            Toggle("Pause at Cues", isOn: $model.prefs.pauseAtCues)
            Toggle("Click-Through", isOn: $model.prefs.clickThrough)
            Toggle("Hide from Screen Capture", isOn: $model.prefs.hideFromCapture)
        }

        CommandMenu("Lesson") {
            Button("Next Lesson") { model.stepLesson(by: 1) }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                .disabled(!model.canStepLesson)
            Button("Previous Lesson") { model.stepLesson(by: -1) }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                .disabled(!model.canStepLesson)
            Divider()
            Button(model.isRecorded(model.currentURL) ? "Mark as Not Recorded" : "Mark as Recorded") {
                model.toggleRecorded()
            }
            .keyboardShortcut("d")
            .disabled(model.currentURL == nil)
            Button("Show in Finder") {
                if let url = model.currentURL { model.revealInFinder(url) }
            }
            .disabled(model.currentURL == nil)
        }

        CommandGroup(replacing: .help) {
            Button("Keyboard Shortcuts") {
                openWindow(id: "main")
                model.showingShortcuts = true
            }
            .keyboardShortcut("/")
        }
    }
}

/// Hands the model a way to reopen the main window from places with no SwiftUI
/// environment: the prompter panels, the remote, the agent channel.
struct MainWindowOpener: View {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onAppear {
                model.openMainWindowAction = { openWindow(id: "main") }
                model.openSettingsAction = { openSettings() }
            }
    }
}

/// The menu bar item: a small remote for the prompter.
struct MenuBarRemote: View {
    @ObservedObject var model: AppModel
    @ObservedObject var engine: PrompterEngine
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let status = engine.status
        VStack(alignment: .leading, spacing: 12) {
            header(status)
            if model.hasDocument {
                transport(status)
                speed
                Picker("Mode", selection: $model.prefs.mode) {
                    ForEach(PrompterMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("Prompter mode")
                HStack(spacing: 8) {
                    Picker("Pacing", selection: $model.prefs.pacingMode) {
                        ForEach(PacingMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .accessibilityLabel("Pacing")
                    VoiceBadge(model: model, voice: model.voice)
                }
                HStack(spacing: 8) {
                    Button(model.prompterVisible ? "Hide Prompter" : "Show Prompter") { model.togglePrompter() }
                        .buttonStyle(.glass)
                    Spacer()
                    Toggle("Pause at cues", isOn: $model.prefs.pauseAtCues)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .fixedSize()
                }
                lessonRow
            } else {
                HStack {
                    Button("Open File…") { showMainWindow(); model.chooseFile() }
                    Button("Open Folder…") { showMainWindow(); model.chooseFolder() }
                    Button("Sample") { model.openSample() }
                }
                .buttonStyle(.glass)
            }
            Divider()
            HStack(spacing: 8) {
                Button("Open Eyeline") { showMainWindow() }
                SettingsLink { Text("Settings…") }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            }
            .buttonStyle(.glass)
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 340)
        .tint(Theme.amber)
    }

    private func header(_ status: PrompterStatus) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(model.hasDocument ? model.displayTitle : "No script open")
                .font(.headline)
                .lineLimit(2)
            if model.hasDocument {
                ProgressView(value: status.progress)
                    .progressViewStyle(.linear)
                    .accessibilityLabel("Progress")
                HStack {
                    Text(TimeFormat.clock(status.elapsed))
                    Spacer()
                    Text("−" + TimeFormat.clock(status.remaining))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                Group {
                    if status.finished {
                        Text("End of script")
                    } else if status.pausedAtCue {
                        Text("Paused at cue: \(status.currentCue ?? "")")
                    } else if let next = status.nextCue {
                        Text("Next: \(next)")
                    } else {
                        Text("No more cues")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
        }
    }

    private func transport(_ status: PrompterStatus) -> some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                round("backward.end.fill", "Restart from the top") { engine.restart() }
                round("backward.frame.fill", "Previous cue") { engine.previousCue() }
                round("arrow.uturn.backward", "Back one paragraph") { engine.backOneParagraph() }
                Button {
                    model.togglePlay(origin: "menu bar")
                } label: {
                    Image(systemName: status.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 20, weight: .bold))
                        .frame(width: 52, height: 52)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.black)
                .background(Theme.amber, in: Circle())
                .help(status.isPlaying ? "Pause" : "Play")
                .accessibilityLabel(status.isPlaying ? "Pause" : "Play")
                round("forward.frame.fill", "Next cue") { engine.nextCue() }
                Spacer(minLength: 0)
            }
        }
    }

    private var speed: some View {
        HStack(spacing: 8) {
            Image(systemName: "tortoise.fill").foregroundStyle(.secondary).accessibilityHidden(true)
            Slider(value: Binding(
                get: { model.prefs.wpm },
                set: { model.prefs.wpm = ($0 / 5).rounded() * 5 }), in: 60...260)
                .accessibilityLabel("Speed")
                .accessibilityValue("\(Int(model.prefs.wpm)) words per minute")
            Image(systemName: "hare.fill").foregroundStyle(.secondary).accessibilityHidden(true)
            Text("\(Int(model.prefs.wpm)) wpm")
                .font(.callout.monospacedDigit())
                .frame(width: 62, alignment: .trailing)
        }
    }

    @ViewBuilder
    private var lessonRow: some View {
        if model.canStepLesson || model.currentURL != nil {
            HStack(spacing: 8) {
                if model.canStepLesson {
                    Button { model.stepLesson(by: -1) } label: { Image(systemName: "chevron.up") }
                        .help("Previous lesson")
                        .accessibilityLabel("Previous lesson")
                    Button { model.stepLesson(by: 1) } label: { Image(systemName: "chevron.down") }
                        .help("Next lesson")
                        .accessibilityLabel("Next lesson")
                }
                Spacer()
                if model.currentURL != nil {
                    Toggle("Recorded", isOn: Binding(
                        get: { model.isRecorded(model.currentURL) },
                        set: { _ in model.toggleRecorded() }))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }
            .buttonStyle(.glass)
        }
    }

    private func round(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 36, height: 36)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Circle())
        .help(label)
        .accessibilityLabel(label)
    }

    private func showMainWindow() {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}
