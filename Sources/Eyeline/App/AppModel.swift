import AppKit
import Combine
import EyelineCore
import UniformTypeIdentifiers

/// App state: the library, the open script, preferences and the commands that act on them.
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var prefs: Preferences {
        didSet {
            guard prefs != oldValue else { return }
            preferencesChanged(from: oldValue)
        }
    }

    @Published private(set) var sections: [LibrarySection] = []
    @Published private(set) var document = ScriptDocument.empty
    @Published private(set) var currentURL: URL?
    @Published private(set) var isSample = false
    @Published private(set) var loadError: String?
    @Published private(set) var isPlaying = false
    @Published private(set) var prompterVisible = false
    @Published private(set) var failedHotKeys: Set<HotKeyAction> = []
    @Published var searchText = ""
    @Published var showingShortcuts = false
    @Published var recordingHotKey: HotKeyAction?

    let engine = PrompterEngine()
    private(set) lazy var windows = PrompterWindows(model: self)

    private var cancellables: Set<AnyCancellable> = []
    private var saveWork: DispatchWorkItem?
    private var watchTimer: Timer?
    private var watchedStamp: FileStamp?
    private var watchTicks = 0

    private struct FileStamp: Equatable {
        var modified: Date
        var size: Int
    }

    private init() {
        prefs = Preferences.load()
        applyEngineSettings()

        engine.onStop = { [weak self] in self?.rememberPosition() }
        engine.$status
            .map(\.isPlaying)
            .removeDuplicates()
            .sink { [weak self] playing in self?.isPlaying = playing }
            .store(in: &cancellables)

        HotKeyCenter.shared.handler = { [weak self] action in self?.perform(action) }
    }

    /// Called once the app has finished launching.
    func start(openingFiles urls: [URL]) {
        registerHotKeys()
        if !prefs.libraryRoot.isEmpty {
            rescanLibrary()
        }
        if !urls.isEmpty {
            open(urls: urls)
        } else if !prefs.lastFile.isEmpty, FileManager.default.fileExists(atPath: prefs.lastFile) {
            openFile(URL(fileURLWithPath: prefs.lastFile))
        } else if prefs.libraryRoot.isEmpty {
            // First run: nothing to show yet, so the empty state offers the sample.
        }
        watchTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkForFileChanges() }
        }
    }

    // MARK: Derived state

    var allItems: [LessonItem] { sections.flatMap(\.items) }

    var filteredSections: [LibrarySection] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return sections }
        return sections.compactMap { section in
            var copy = section
            copy.items = section.items.filter {
                $0.title.localizedCaseInsensitiveContains(query)
                    || ($0.numberLabel ?? "").hasPrefix(query)
                    || section.title.localizedCaseInsensitiveContains(query)
            }
            return copy.items.isEmpty ? nil : copy
        }
    }

    var currentItem: LessonItem? {
        guard let currentURL else { return nil }
        return allItems.first { $0.url == currentURL }
    }

    var displayTitle: String {
        if let title = document.metadata.title, !title.isEmpty { return title }
        if let currentURL { return currentURL.deletingPathExtension().lastPathComponent }
        return isSample ? "Sample script" : "Eyeline"
    }

    var libraryRootURL: URL? {
        prefs.libraryRoot.isEmpty ? nil : URL(fileURLWithPath: prefs.libraryRoot)
    }

    var recentURLs: [URL] {
        prefs.recents.map { URL(fileURLWithPath: $0) }
    }

    var recordedCount: Int {
        let recorded = Set(prefs.recorded)
        return allItems.filter { recorded.contains($0.url.path) }.count
    }

    func isRecorded(_ url: URL?) -> Bool {
        guard let url else { return false }
        return prefs.recorded.contains(url.path)
    }

    var hasDocument: Bool { currentURL != nil || isSample }

    func style(for mode: PrompterMode) -> PrompterStyle {
        var style = PrompterStyle()
        style.fontSize = prefs.fontSize(for: mode)
        style.lineSpacing = prefs.lineSpacing
        style.font = prefs.font
        style.alignment = prefs.alignment
        style.mirrored = prefs.mirror
        style.focusLine = prefs.focusLine
        style.readingLine = prefs.readingLine
        switch mode {
        case .notch:
            style.maxColumnWidth = 4000
            style.horizontalPadding = 20
        case .floating:
            style.maxColumnWidth = prefs.columnWidth
            style.horizontalPadding = 26
        case .fullScreen:
            style.maxColumnWidth = prefs.columnWidth * 2
            style.horizontalPadding = 60
        }
        return style
    }

    // MARK: Opening

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Open Folder"
        panel.message = "Choose the folder that holds your scripts. Eyeline looks for notes.md files inside it."
        if let root = libraryRootURL { panel.directoryURL = root }
        if panel.runModal() == .OK, let url = panel.url {
            openFolder(url)
        }
    }

    func chooseFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [UTType(filenameExtension: "md"), .plainText, .text].compactMap { $0 }
        panel.prompt = "Open"
        if panel.runModal() == .OK, let url = panel.url {
            openFile(url)
        }
    }

    func open(urls: [URL]) {
        guard let url = urls.first else { return }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return }
        if isDirectory.boolValue {
            openFolder(url)
        } else {
            openFile(url)
        }
    }

    func openFolder(_ url: URL) {
        prefs.libraryRoot = url.standardizedFileURL.path
        rescanLibrary()
        if currentURL == nil, let first = allItems.first(where: { !isRecorded($0.url) }) ?? allItems.first {
            openFile(first.url)
        }
    }

    func closeLibrary() {
        prefs.libraryRoot = ""
        sections = []
    }

    func rescanLibrary() {
        guard let root = libraryRootURL else {
            sections = []
            return
        }
        sections = LibraryScanner.scan(root: root, includeAllMarkdown: prefs.includeAllMarkdown)
    }

    func openFile(_ url: URL) {
        let url = url.standardizedFileURL
        rememberPosition()
        do {
            let parsed = try parse(url)
            loadError = nil
            isSample = false
            currentURL = url
            document = parsed
            engine.load(parsed, position: prefs.positions[url.path] ?? 0)
            watchedStamp = stamp(of: url)
            prefs.lastFile = url.path
            noteRecent(url)
        } catch {
            loadError = "Could not read \(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    func openSample() {
        rememberPosition()
        loadError = nil
        currentURL = nil
        isSample = true
        document = ScriptParser.parse(SampleScript.text, options: parserOptions)
        engine.load(document)
        watchedStamp = nil
    }

    func closeDocument() {
        rememberPosition()
        engine.load(.empty)
        document = .empty
        currentURL = nil
        isSample = false
        prefs.lastFile = ""
        windows.hide()
    }

    private var parserOptions: ScriptParserOptions {
        var options = ScriptParserOptions()
        options.includeUnspokenSections = prefs.includeUnspokenSections
        return options
    }

    private func parse(_ url: URL) throws -> ScriptDocument {
        let data = try Data(contentsOf: url)
        guard data.count < 8_000_000 else {
            throw CocoaError(.fileReadTooLarge)
        }
        let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        return ScriptParser.parse(text, options: parserOptions)
    }

    private func noteRecent(_ url: URL) {
        var recents = prefs.recents.filter { $0 != url.path }
        recents.insert(url.path, at: 0)
        prefs.recents = Array(recents.prefix(12))
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
    }

    func clearRecents() {
        prefs.recents = []
        NSDocumentController.shared.clearRecentDocuments(nil)
    }

    // MARK: Live reload

    private func stamp(of url: URL) -> FileStamp? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let modified = attributes[.modificationDate] as? Date else { return nil }
        return FileStamp(modified: modified, size: (attributes[.size] as? Int) ?? 0)
    }

    /// Polling is deliberate: editors save by replacing the file, which silently detaches
    /// file-descriptor watchers. One `stat` every 0.8 s is cheap and never misses.
    private func checkForFileChanges() {
        // The same timer keeps the saved position fresh during a take, so a crash or a
        // forced quit loses a few seconds of progress at most.
        watchTicks += 1
        if isPlaying, watchTicks % 6 == 0 { rememberPosition() }

        guard let url = currentURL, let current = stamp(of: url) else { return }
        guard current != watchedStamp else { return }
        watchedStamp = current
        reloadCurrent()
    }

    private func reloadCurrent() {
        guard let url = currentURL, let parsed = try? parse(url), parsed != document else { return }
        document = parsed
        engine.reload(parsed)
        if allItems.contains(where: { $0.url == url }) {
            rescanLibrary()
        }
    }

    private func reparseCurrent() {
        if isSample {
            document = ScriptParser.parse(SampleScript.text, options: parserOptions)
            engine.reload(document)
        } else {
            reloadCurrent()
        }
    }

    // MARK: Lessons

    func toggleRecorded(_ url: URL? = nil) {
        guard let path = (url ?? currentURL)?.path else { return }
        if let index = prefs.recorded.firstIndex(of: path) {
            prefs.recorded.remove(at: index)
        } else {
            prefs.recorded.append(path)
        }
    }

    var canStepLesson: Bool { allItems.count > 1 || (currentItem == nil && !allItems.isEmpty) }

    func stepLesson(by delta: Int) {
        let items = allItems
        guard !items.isEmpty else { return }
        guard let currentURL, let index = items.firstIndex(where: { $0.url == currentURL }) else {
            openFile(items[0].url)
            return
        }
        let next = index + delta
        guard items.indices.contains(next) else { return }
        openFile(items[next].url)
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: Prompter commands

    func perform(_ action: HotKeyAction) {
        switch action {
        case .playPause: togglePlay()
        case .faster: changeSpeed(by: 5)
        case .slower: changeSpeed(by: -5)
        case .nextCue: engine.nextCue()
        case .previousCue: engine.previousCue()
        case .backParagraph: engine.backOneParagraph()
        case .togglePrompter: togglePrompter()
        }
    }

    func togglePlay() {
        guard hasDocument else { return }
        // Starting from a hotkey with the prompter hidden would scroll text nobody can see.
        if !engine.isPlaying, !prompterVisible, !NSApp.isActive {
            showPrompter()
        }
        engine.togglePlay()
    }

    func changeSpeed(by delta: Double) {
        prefs.wpm = Pacing.clampWPM(((prefs.wpm + delta) / 5).rounded() * 5)
    }

    func changeFontSize(by delta: Double) {
        prefs.setFontSize(prefs.fontSize(for: prefs.mode) + delta, for: prefs.mode)
    }

    func togglePrompter() {
        prompterVisible ? hidePrompter() : showPrompter()
    }

    func showPrompter() {
        guard hasDocument else { return }
        windows.show(mode: prefs.mode)
        prompterVisible = true
    }

    func hidePrompter() {
        windows.hide()
        prompterVisible = false
    }

    /// Called by the window manager when a surface goes away on its own (Esc in full screen).
    func prompterDidHide() {
        prompterVisible = false
    }

    func setMode(_ mode: PrompterMode) {
        prefs.mode = mode
    }

    // MARK: Preferences

    private func preferencesChanged(from old: Preferences) {
        applyEngineSettings()
        if old.includeAllMarkdown != prefs.includeAllMarkdown {
            rescanLibrary()
        }
        if old.includeUnspokenSections != prefs.includeUnspokenSections {
            reparseCurrent()
        }
        if old.hotKeys != prefs.hotKeys || old.hotKeysEnabled != prefs.hotKeysEnabled {
            registerHotKeys()
        }
        if old.mode != prefs.mode, prompterVisible {
            windows.show(mode: prefs.mode)
        }
        windows.preferencesChanged()
        scheduleSave()
    }

    private func applyEngineSettings() {
        engine.wpm = prefs.wpm
        engine.pauseAtCues = prefs.pauseAtCues
        engine.countdownSeconds = prefs.countdownSeconds
        engine.countdownOnResume = prefs.countdownOnResume
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.prefs.save() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    func rememberPosition() {
        guard let path = currentURL?.path else { return }
        let position = engine.position
        let atEnd = position >= engine.document.totalWeight - 0.01
        let stored = atEnd ? 0 : (position * 10).rounded() / 10
        if stored == 0 {
            if prefs.positions[path] != nil { prefs.positions[path] = nil }
        } else if prefs.positions[path] != stored {
            prefs.positions[path] = stored
        }
    }

    func saveNow() {
        rememberPosition()
        saveWork?.cancel()
        prefs.save()
    }

    // MARK: Hotkeys

    func registerHotKeys() {
        guard prefs.hotKeysEnabled, recordingHotKey == nil else {
            HotKeyCenter.shared.unregisterAll()
            failedHotKeys = []
            return
        }
        var combos: [HotKeyAction: HotKeyCombo] = [:]
        for action in HotKeyAction.allCases {
            if let combo = prefs.combo(for: action) { combos[action] = combo }
        }
        HotKeyCenter.shared.register(combos)
        failedHotKeys = HotKeyCenter.shared.failed
    }

    func setHotKey(_ combo: HotKeyCombo?, for action: HotKeyAction) {
        var keys = prefs.hotKeys
        if let combo {
            // One combination, one action: take it away from whoever had it.
            for other in HotKeyAction.allCases where other != action {
                if let existing = prefs.combo(for: other),
                   existing.keyCode == combo.keyCode, existing.modifiers == combo.modifiers {
                    keys[other.rawValue] = HotKeyCombo.none
                }
            }
            keys[action.rawValue] = combo
        } else {
            keys[action.rawValue] = HotKeyCombo.none
        }
        prefs.hotKeys = keys
    }

    func resetHotKeys() {
        prefs.hotKeys = [:]
    }
}
