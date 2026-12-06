import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var pending: [URL] = []
    private var started = false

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
        if arguments.contains("--play"), model.hasDocument {
            model.engine.play()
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
        AppModel.shared.saveNow()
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
        }
        .defaultSize(width: 1180, height: 760)
        .commands { EyelineCommands(model: model) }

        Settings {
            SettingsView(model: model)
                .tint(Theme.amber)
        }

        MenuBarExtra {
            MenuBarContent(model: model)
        } label: {
            Image(systemName: model.isPlaying ? "text.line.first.and.arrowtriangle.forward" : "text.alignleft")
                .accessibilityLabel("Eyeline")
        }
        .menuBarExtraStyle(.menu)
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
            Button(model.isPlaying ? "Pause" : "Play") { model.togglePlay() }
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

struct MenuBarContent: View {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if model.hasDocument {
            Text(model.displayTitle)
            Divider()
            Button(model.isPlaying ? "Pause" : "Play") { model.togglePlay() }
            Button("Next Cue") { model.engine.nextCue() }
            Button("Previous Cue") { model.engine.previousCue() }
            Button("Back One Paragraph") { model.engine.backOneParagraph() }
            Button("Restart from the Top") { model.engine.restart() }
            Divider()
            Button("Faster (\(Int(model.prefs.wpm) + 5) wpm)") { model.changeSpeed(by: 5) }
            Button("Slower (\(Int(model.prefs.wpm) - 5) wpm)") { model.changeSpeed(by: -5) }
            Divider()
            Button(model.prompterVisible ? "Hide Prompter" : "Show Prompter") { model.togglePrompter() }
            Picker("Mode", selection: $model.prefs.mode) {
                ForEach(PrompterMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.inline)
            Toggle("Pause at Cues", isOn: $model.prefs.pauseAtCues)
            Toggle("Click-Through", isOn: $model.prefs.clickThrough)
            if model.canStepLesson {
                Divider()
                Button("Next Lesson") { model.stepLesson(by: 1) }
                Button("Previous Lesson") { model.stepLesson(by: -1) }
            }
            if model.currentURL != nil {
                Toggle("Recorded", isOn: Binding(
                    get: { model.isRecorded(model.currentURL) },
                    set: { _ in model.toggleRecorded() }))
            }
        } else {
            Text("No script open")
            Button("Open File…") { showMainWindow(); model.chooseFile() }
            Button("Open Folder…") { showMainWindow(); model.chooseFolder() }
        }
        Divider()
        Button("Open Eyeline") { showMainWindow() }
        SettingsLink { Text("Settings…") }
        Divider()
        Button("Quit Eyeline") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private func showMainWindow() {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}
