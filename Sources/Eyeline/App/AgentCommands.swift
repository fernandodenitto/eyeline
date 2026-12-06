import AppKit
import EyelineCore

/// A failure worth telling the agent about in words it can act on.
struct AgentError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

/// Executes the tools in `ToolCatalog` against the running app. Arguments have already
/// been checked against each tool's schema by the MCP server; the checks here are the
/// ones that need app state.
final class AgentCommands {
    private unowned let model: AppModel
    private var engine: PrompterEngine { model.engine }

    init(model: AppModel) {
        self.model = model
    }

    func run(_ tool: String, _ arguments: JSONValue) -> MCPToolResult {
        // The app re-validates: the socket could be driven by something other than our
        // own MCP server.
        guard let definition = ToolCatalog.tools.first(where: { $0.name == tool }) else {
            return .failure("Unknown tool: \(tool)")
        }
        if let problem = SchemaValidator.firstProblem(in: arguments, schema: definition.inputSchema) {
            return .failure("Invalid arguments for \(tool): \(problem)")
        }
        do {
            return MCPToolResult(try dispatch(tool, arguments))
        } catch let error as AgentError {
            return .failure(error.message)
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    // MARK: Dispatch

    private func dispatch(_ tool: String, _ a: JSONValue) throws -> JSONValue {
        switch tool {
        case "get_state":
            return fullState()
        case "get_script":
            try requireScript()
            return scriptOutline(fullText: a["include_full_text"]?.boolValue ?? false)
        case "get_script_source":
            try requireScript()
            guard let markdown = model.rawSource() else { throw AgentError("The script's file could not be read.") }
            return ["script": scriptSummary(), "markdown": .string(markdown)]
        case "search_script":
            try requireScript()
            let matches = model.document.matches(of: a["query"]?.stringValue ?? "", limit: a["limit"]?.intValue ?? 20)
            return [
                "matches": .array(matches.map { match in
                    ["block_index": JSONValue(match.blockIndex), "position": .rounded(match.position),
                     "fraction": fraction(match.position), "snippet": .string(match.snippet)]
                }),
                "count": JSONValue(matches.count),
            ]
        case "list_library":
            return library(onlyUnrecorded: a["only_unrecorded"]?.boolValue ?? false, query: a["query"]?.stringValue ?? "")
        case "list_displays":
            return ["displays": .array(NSScreen.screens.map(displayJSON))]

        case "play":
            try requireScript()
            model.play(origin: "agent")
            return briefState()
        case "pause":
            model.pause(origin: "agent")
            return briefState()
        case "toggle_play":
            try requireScript()
            model.togglePlay(origin: "agent")
            return briefState()
        case "set_speed":
            try setSpeed(a)
            return briefState()
        case "seek":
            try requireScript()
            try seek(a)
            return briefState()
        case "next_cue":
            try requireScript()
            guard model.document.nextCueIndex(after: engine.targetPosition) != nil else {
                throw AgentError("There is no cue after the current position.")
            }
            engine.nextCue()
            return briefState()
        case "previous_cue":
            try requireScript()
            engine.previousCue()
            return briefState()
        case "back_paragraph":
            try requireScript()
            engine.backOneParagraph()
            return briefState()
        case "restart":
            try requireScript()
            engine.restart()
            return briefState()

        case "show_prompter":
            try requireScript()
            try showPrompter(a)
            return briefState()
        case "hide_prompter":
            model.hidePrompter()
            return briefState()
        case "show_remote":
            model.prefs.remoteVisible = a["visible"]?.boolValue ?? true
            return ["remote_visible": .bool(model.prefs.remoteVisible)]
        case "show_main_window":
            model.showMainWindow()
            return ["main_window": "shown"]
        case "set_appearance":
            try setAppearance(a)
            return ["appearance": appearanceJSON()]
        case "set_options":
            try setOptions(a)
            return ["options": optionsJSON(), "voice": voiceJSON()]

        case "open_folder":
            let url = URL(fileURLWithPath: expand(a["path"]?.stringValue ?? ""))
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                throw AgentError("No folder at \(url.path).")
            }
            model.openFolder(url)
            return ["library": librarySummary(), "script": scriptSummary()]
        case "open_script":
            let url = try resolveLesson(a["lesson"]?.stringValue ?? "")
            guard model.openFile(url) else { throw AgentError(model.loadError ?? "Could not open \(url.path).") }
            return briefState()
        case "open_sample":
            model.openSample()
            return briefState()
        case "close_script":
            model.closeDocument()
            return briefState()
        case "next_lesson", "previous_lesson":
            guard !model.allItems.isEmpty else { throw AgentError("No library folder is open. Use open_folder first.") }
            guard model.stepLesson(by: tool == "next_lesson" ? 1 : -1) else {
                throw AgentError(tool == "next_lesson" ? "This is the last lesson." : "This is the first lesson.")
            }
            return briefState()
        case "rescan_library":
            guard model.libraryRootURL != nil else { throw AgentError("No library folder is open. Use open_folder first.") }
            model.rescanLibrary()
            return ["library": librarySummary()]
        case "set_recorded":
            return try setRecorded(a)
        case "load_text":
            let markdown = a["markdown"]?.stringValue ?? ""
            model.loadText(title: a["title"]?.stringValue ?? "", markdown: markdown)
            guard !model.document.isEmpty else {
                throw AgentError("The Markdown was loaded but contains nothing to read (only frontmatter or an unspoken section).")
            }
            return briefState()
        case "write_script":
            return try writeScript(a)
        default:
            throw AgentError("Tool \(tool) is not implemented.")
        }
    }

    private func requireScript() throws {
        guard model.hasDocument else {
            throw AgentError("No script is open. Use open_script, open_sample or load_text first.")
        }
    }

    // MARK: Transport

    private func setSpeed(_ a: JSONValue) throws {
        if let wpm = a["wpm"]?.doubleValue {
            model.prefs.wpm = Pacing.clampWPM(wpm.rounded())
        } else if let seconds = a["fit_seconds"]?.doubleValue {
            try requireScript()
            guard let fitted = Pacing.wpm(toRead: model.document.totalWeight, in: seconds) else {
                throw AgentError("The open script has nothing to read.")
            }
            guard (Pacing.minimumWPM...Pacing.maximumWPM).contains(fitted) else {
                throw AgentError("Reading this script in \(Int(seconds)) s would need \(Int(fitted)) wpm, outside the supported 40–400.")
            }
            model.prefs.wpm = fitted.rounded()
        } else {
            throw AgentError("Give either wpm or fit_seconds.")
        }
    }

    private func seek(_ a: JSONValue) throws {
        let document = model.document
        let keys = ["cue_index", "slide", "block_index", "position", "fraction", "text"].filter { a[$0] != nil }
        guard keys.count == 1, let key = keys.first else {
            throw AgentError("Give exactly one of cue_index, slide, block_index, position, fraction or text.")
        }
        let target: Double
        switch key {
        case "cue_index":
            let index = a[key]?.intValue ?? 0
            guard document.cueIndices.indices.contains(index) else {
                throw AgentError("cue_index \(index) is out of range: this script has \(document.cueIndices.count) cues (0–\(max(document.cueIndices.count - 1, 0))).")
            }
            target = document.starts[document.cueIndices[index]]
        case "slide":
            let slide = a[key]?.intValue ?? 0
            guard let cue = document.cueIndex(forSlide: slide) else {
                throw AgentError("No slide \(slide) cue in this script. Call get_script to see the cues.")
            }
            target = document.starts[document.cueIndices[cue]]
        case "block_index":
            let index = a[key]?.intValue ?? 0
            guard document.blocks.indices.contains(index) else {
                throw AgentError("block_index \(index) is out of range: this script has \(document.blocks.count) blocks.")
            }
            target = document.starts[index]
        case "position":
            target = a[key]?.doubleValue ?? 0
        case "fraction":
            target = (a[key]?.doubleValue ?? 0) * document.totalWeight
        default:
            let text = a["text"]?.stringValue ?? ""
            let occurrence = a["occurrence"]?.intValue ?? 1
            let matches = document.matches(of: text, limit: occurrence)
            guard matches.count >= occurrence, let match = matches.last else {
                throw AgentError(matches.isEmpty
                    ? "The text \"\(text)\" does not occur in this script."
                    : "The text occurs only \(matches.count) time(s).")
            }
            target = match.position
        }
        engine.scroll(to: target)
    }

    // MARK: Surfaces

    private func showPrompter(_ a: JSONValue) throws {
        var prefs = model.prefs
        if let name = a["mode"]?.stringValue, let mode = mode(named: name) {
            prefs.mode = mode
        }
        if let display = a["display"]?.stringValue {
            let key = try displayKey(for: display)
            switch prefs.mode {
            case .notch: prefs.notchDisplay = key
            case .fullScreen: prefs.fullScreenDisplay = key
            case .floating:
                throw AgentError("The floating panel is placed by the user and has no display setting. Use notch or fullscreen with display.")
            }
        }
        model.prefs = prefs
        model.showPrompter()
    }

    private func mode(named name: String) -> PrompterMode? {
        switch name {
        case "notch": .notch
        case "floating": .floating
        case "fullscreen": .fullScreen
        default: nil
        }
    }

    private func modeName(_ mode: PrompterMode) -> String {
        switch mode {
        case .notch: "notch"
        case .floating: "floating"
        case .fullScreen: "fullscreen"
        }
    }

    /// "" means automatic.
    private func displayKey(for reference: String) throws -> String {
        let wanted = reference.trimmingCharacters(in: .whitespaces)
        switch wanted.lowercased() {
        case "automatic", "auto", "": return ""
        case "main": return NSScreen.main?.displayKey ?? ""
        case "notch", "builtin", "built-in":
            guard let screen = NSScreen.screens.first(where: \.hasNotch) else {
                throw AgentError("No connected display has a camera notch.")
            }
            return screen.displayKey
        default: break
        }
        if let screen = NSScreen.screens.first(where: { $0.displayKey == wanted })
            ?? NSScreen.screens.first(where: { $0.localizedName.localizedCaseInsensitiveContains(wanted) }) {
            return screen.displayKey
        }
        let names = NSScreen.screens.map(\.localizedName).joined(separator: ", ")
        throw AgentError("No display matches \"\(reference)\". Connected: \(names).")
    }

    private func setAppearance(_ a: JSONValue) throws {
        var prefs = model.prefs
        if let size = a["font_size"]?.doubleValue {
            let target = a["font_size_mode"]?.stringValue.flatMap(mode(named:)) ?? prefs.mode
            prefs.setFontSize(size, for: target)
        }
        if let value = a["line_spacing"]?.doubleValue { prefs.lineSpacing = value }
        if let value = a["column_width"]?.doubleValue { prefs.columnWidth = value }
        if let value = a["alignment"]?.stringValue { prefs.alignment = value == "center" ? .center : .leading }
        if let value = a["font"]?.stringValue {
            prefs.font = value == "serif" ? .serif : (value == "system" ? .standard : .rounded)
        }
        if let value = a["notch_width"]?.doubleValue { prefs.notchWidth = value }
        if let value = a["notch_height"]?.doubleValue { prefs.notchHeight = value }
        if let value = a["floating_background"]?.stringValue { prefs.floatingBackground = value == "solid" ? .solid : .glass }
        if let value = a["floating_opacity"]?.doubleValue { prefs.floatingOpacity = value }
        if let value = a["reading_line"]?.doubleValue { prefs.readingLine = value }
        guard prefs != model.prefs || a.objectValue?.isEmpty == false else {
            throw AgentError("Nothing to change: give at least one appearance field.")
        }
        model.prefs = prefs
    }

    private func setOptions(_ a: JSONValue) throws {
        var prefs = model.prefs
        if let value = a["mirror"]?.boolValue { prefs.mirror = value }
        if let value = a["hide_from_capture"]?.boolValue { prefs.hideFromCapture = value }
        if let value = a["click_through"]?.boolValue { prefs.clickThrough = value }
        if let value = a["pause_at_cues"]?.boolValue { prefs.pauseAtCues = value }
        if let value = a["countdown_seconds"]?.intValue { prefs.countdownSeconds = value }
        if let value = a["countdown_on_resume"]?.boolValue { prefs.countdownOnResume = value }
        if let value = a["focus_line"]?.boolValue { prefs.focusLine = value }
        if let value = a["click_text_to_toggle"]?.boolValue { prefs.clickTextToToggle = value }
        if let value = a["include_all_markdown"]?.boolValue { prefs.includeAllMarkdown = value }
        if let value = a["include_unspoken_sections"]?.boolValue { prefs.includeUnspokenSections = value }
        if let value = a["global_shortcuts"]?.boolValue { prefs.hotKeysEnabled = value }
        if let value = a["pacing_mode"]?.stringValue {
            guard let mode = PacingMode(agentName: value) else {
                throw AgentError("Unknown pacing_mode \"\(value)\". Use timed, voice or voice_level.")
            }
            prefs.pacingMode = mode
        }
        if let value = a["voice_locale"]?.stringValue {
            let wanted = Locale(identifier: value).identifier(.bcp47)
            let known = model.voice.locales
            guard known.isEmpty || known.contains(where: { $0.id == wanted }) else {
                throw AgentError("macOS has no on-device speech model for \"\(value)\". get_state lists the supported ones under voice.locales.")
            }
            prefs.voiceLocale = wanted
        }
        if let value = a["microphone"]?.stringValue {
            if value.isEmpty || value.lowercased() == "default" {
                prefs.microphoneUID = ""
            } else if let input = AudioInputs.all().first(where: { $0.id == value || $0.name.caseInsensitiveCompare(value) == .orderedSame }) {
                prefs.microphoneUID = input.id
            } else {
                throw AgentError("No microphone called \"\(value)\". get_state lists the connected ones under voice.microphones.")
            }
        }
        if let value = a["voice_sensitivity"]?.doubleValue {
            prefs.voiceSensitivity = 24 - min(max(value, 0), 1) * 18
        }
        model.prefs = prefs
    }

    private func voiceJSON() -> JSONValue {
        let prefs = model.prefs
        let voice = model.voice
        // The list is filled asynchronously; make sure it has been asked for.
        if voice.locales.isEmpty { voice.refreshChoices() }
        let microphones: [JSONValue] = AudioInputs.all().map { ["name": .string($0.name), "uid": .string($0.id)] }
        let locales: [JSONValue] = voice.locales.map { ["locale": .string($0.id), "installed": .bool($0.installed)] }
        let selected = AudioInputs.all().first { $0.id == prefs.microphoneUID }
        return [
            "pacing_mode": .string(prefs.pacingMode.agentName),
            "state": .string(voice.state.agentName),
            "problem": voice.problem.map(JSONValue.string) ?? .null,
            "locale": .string(prefs.voiceLocale),
            "microphone": .string(selected?.name ?? "default"),
            "sensitivity": JSONValue(((24 - prefs.voiceSensitivity) / 18 * 100).rounded() / 100),
            "microphones": .array(microphones),
            "locales": .array(locales),
            "privacy": "Speech is recognised on this Mac. No audio or transcript is sent anywhere or written to disk.",
        ]
    }

    // MARK: Library and content

    private func expand(_ path: String) -> String {
        (path as NSString).expandingTildeInPath
    }

    /// A lesson number ("5.3"), an absolute path, or part of a title → a script file.
    private func resolveLesson(_ reference: String) throws -> URL {
        let wanted = reference.trimmingCharacters(in: .whitespaces)
        guard !wanted.isEmpty else { throw AgentError("Give a lesson number, a file path or a title.") }

        if wanted.hasPrefix("/") || wanted.hasPrefix("~") {
            let url = URL(fileURLWithPath: expand(wanted)).standardizedFileURL
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
                throw AgentError("No file at \(url.path).")
            }
            guard !isDirectory.boolValue else {
                throw AgentError("\(url.path) is a folder. Use open_folder for folders.")
            }
            guard AppModel.scriptExtensions.contains(url.pathExtension.lowercased()) else {
                throw AgentError("Eyeline only opens Markdown and plain-text files (.md, .markdown, .txt).")
            }
            return url
        }

        let items = model.allItems
        guard !items.isEmpty else {
            throw AgentError("No library folder is open, so \"\(wanted)\" cannot be looked up. Use open_folder, or pass an absolute path.")
        }
        let number = wanted.lowercased().hasPrefix("lesson ") ? String(wanted.dropFirst(7)) : wanted
        if let item = items.first(where: { $0.numberLabel == number }) { return item.url }
        if let item = items.first(where: { $0.title.caseInsensitiveCompare(wanted) == .orderedSame }) { return item.url }
        let partial = items.filter { $0.title.localizedCaseInsensitiveContains(wanted) }
        if partial.count == 1 { return partial[0].url }
        if partial.isEmpty {
            throw AgentError("No lesson matches \"\(wanted)\". Call list_library to see numbers and titles.")
        }
        let candidates = partial.prefix(6).map { "\($0.numberLabel ?? "?") \($0.title)" }.joined(separator: "; ")
        throw AgentError("\"\(wanted)\" matches \(partial.count) lessons: \(candidates). Use the lesson number.")
    }

    private func setRecorded(_ a: JSONValue) throws -> JSONValue {
        let recorded = a["recorded"]?.boolValue ?? true
        var references = a["lessons"]?.arrayValue?.compactMap(\.stringValue) ?? []
        if let single = a["lesson"]?.stringValue { references.append(single) }
        var urls: [URL] = []
        if references.isEmpty {
            guard let current = model.currentURL else {
                throw AgentError("No lesson given and the open script is not a file. Pass lesson or lessons.")
            }
            urls = [current]
        } else {
            urls = try references.map(resolveLesson)
        }
        model.setRecorded(recorded, for: urls)
        return [
            "updated": .array(urls.map { url in
                let item = model.allItems.first { $0.url == url }
                return ["lesson": JSONValue(item?.numberLabel), "title": JSONValue(item?.title), "path": .string(url.path),
                        "recorded": .bool(recorded)]
            }),
            "library": librarySummary(),
        ]
    }

    private func writeScript(_ a: JSONValue) throws -> JSONValue {
        guard model.prefs.allowAgentEdits else {
            throw AgentError("Editing script files is turned off. The user can allow it in Eyeline ▸ Settings ▸ Agents ▸ \"Allow agents to edit script files\". Without it, use load_text to show changed text without touching the file.")
        }
        let target: URL
        if let reference = a["lesson"]?.stringValue {
            target = try resolveLesson(reference)
        } else if let current = model.currentURL {
            target = current
        } else {
            throw AgentError("The open script is not a file. Pass lesson with a path or lesson number.")
        }
        let url = target.standardizedFileURL.resolvingSymlinksInPath()
        guard AppModel.scriptExtensions.contains(url.pathExtension.lowercased()) else {
            throw AgentError("Only Markdown and plain-text files can be written.")
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            throw AgentError("\(url.path) does not exist. write_script replaces existing script files; it does not create new ones.")
        }
        let isOpenFile = model.currentURL?.resolvingSymlinksInPath() == url
        var insideLibrary = false
        if let root = model.libraryRootURL?.resolvingSymlinksInPath() {
            insideLibrary = url.path.hasPrefix(root.path.hasSuffix("/") ? root.path : root.path + "/")
        }
        guard isOpenFile || insideLibrary else {
            throw AgentError("\(url.path) is outside the open library folder and is not the open script, so it cannot be written.")
        }
        let markdown = a["markdown"]?.stringValue ?? ""
        do {
            try Data(markdown.utf8).write(to: url, options: .atomic)
        } catch {
            throw AgentError("Could not write \(url.path): \(error.localizedDescription)")
        }
        if isOpenFile { model.reloadCurrent() }
        return [
            "written": ["path": .string(url.path), "bytes": JSONValue(markdown.utf8.count),
                        "spoken_words": JSONValue(ScriptParser.parse(markdown).spokenWordCount),
                        "reloaded_in_prompter": .bool(isOpenFile)],
            "playback": playbackJSON(),
        ]
    }

    // MARK: State

    private func fraction(_ position: Double) -> JSONValue {
        let total = model.document.totalWeight
        return .rounded(total > 0 ? position / total : 0, places: 4)
    }

    private func scriptSummary() -> JSONValue {
        guard model.hasDocument else { return .null }
        let document = model.document
        var summary: [String: JSONValue] = [
            "title": .string(model.displayTitle),
            "spoken_words": JSONValue(document.spokenWordCount),
            "cues": JSONValue(document.cueIndices.count),
            "blocks": JSONValue(document.blocks.count),
        ]
        switch model.source {
        case .file(let url):
            summary["source"] = "file"
            summary["path"] = .string(url.path)
            if let item = model.currentItem, let number = item.numberLabel { summary["lesson"] = .string(number) }
            summary["recorded"] = .bool(model.isRecorded(url))
        case .sample: summary["source"] = "sample"
        case .text: summary["source"] = "text"
        case .none: break
        }
        if let section = document.metadata.section { summary["section"] = .string(section) }
        if let duration = document.metadata.duration { summary["target_duration"] = .string(duration) }
        if let seconds = document.metadata.targetSeconds { summary["target_seconds"] = JSONValue(Int(seconds)) }
        return .object(summary)
    }

    private func cueJSON(_ cueIndex: Int) -> JSONValue {
        let document = model.document
        let blockIndex = document.cueIndices[cueIndex]
        guard let cue = document.blocks[blockIndex].cue else { return .null }
        var json: [String: JSONValue] = [
            "cue_index": JSONValue(cueIndex),
            "block_index": JSONValue(blockIndex),
            "kind": .string(cue.kind.rawValue),
            "label": .string(cue.summary),
            "position": .rounded(document.starts[blockIndex]),
        ]
        if let slide = cue.slideLabel { json["slide"] = .string(slide) }
        return .object(json)
    }

    private func playbackJSON() -> JSONValue {
        let document = model.document
        let status = engine.status
        let position = engine.targetPosition
        let current = document.currentCueIndex(at: position).flatMap { document.cueIndices.firstIndex(of: $0) }
        let next = document.nextCueIndex(after: position).flatMap { document.cueIndices.firstIndex(of: $0) }
        return [
            "playing": .bool(engine.isPlaying),
            "countdown": status.countdown.map { JSONValue($0) } ?? .null,
            "wpm": JSONValue(Int(model.prefs.wpm)),
            "position": [
                "word_units": .rounded(position),
                "total_units": .rounded(document.totalWeight),
                "fraction": fraction(position),
                "block_index": document.blockIndex(at: position).map { JSONValue($0) } ?? .null,
                "spoken_word_index": JSONValue(document.spokenWordIndex(at: position)),
            ],
            "current_cue": current.map(cueJSON) ?? .null,
            "next_cue": next.map(cueJSON) ?? .null,
            "elapsed_seconds": JSONValue(Int(status.elapsed)),
            "remaining_seconds": JSONValue(Int(Pacing.seconds(forWeight: document.totalWeight - position, wpm: model.prefs.wpm).rounded())),
            "paused_at_cue": .bool(status.pausedAtCue),
            "finished": .bool(!document.isEmpty && position >= document.totalWeight - 0.01),
        ]
    }

    private func prompterJSON() -> JSONValue {
        let prefs = model.prefs
        var json: [String: JSONValue] = [
            "visible": .bool(model.prompterVisible),
            "mode": .string(modeName(prefs.mode)),
            "remote_visible": .bool(prefs.remoteVisible),
        ]
        switch prefs.mode {
        case .notch: json["display"] = JSONValue(model.windows.notchScreen?.localizedName)
        case .fullScreen: json["display"] = JSONValue((NSScreen.withKey(prefs.fullScreenDisplay) ?? NSScreen.main)?.localizedName)
        case .floating: break
        }
        return .object(json)
    }

    private func optionsJSON() -> JSONValue {
        let prefs = model.prefs
        return [
            "mirror": .bool(prefs.mirror),
            "hide_from_capture": .bool(prefs.hideFromCapture),
            "click_through": .bool(prefs.clickThrough),
            "pause_at_cues": .bool(prefs.pauseAtCues),
            "countdown_seconds": JSONValue(prefs.countdownSeconds),
            "countdown_on_resume": .bool(prefs.countdownOnResume),
            "focus_line": .bool(prefs.focusLine),
            "click_text_to_toggle": .bool(prefs.clickTextToToggle),
            "include_all_markdown": .bool(prefs.includeAllMarkdown),
            "include_unspoken_sections": .bool(prefs.includeUnspokenSections),
            "global_shortcuts": .bool(prefs.hotKeysEnabled),
            "agents_may_edit_files": .bool(prefs.allowAgentEdits),
            "pacing_mode": .string(prefs.pacingMode.agentName),
        ]
    }

    private func appearanceJSON() -> JSONValue {
        let prefs = model.prefs
        return [
            "font_size": [
                "notch": JSONValue(prefs.fontSize(for: .notch)),
                "floating": JSONValue(prefs.fontSize(for: .floating)),
                "fullscreen": JSONValue(prefs.fontSize(for: .fullScreen)),
            ],
            "line_spacing": .rounded(prefs.lineSpacing, places: 2),
            "column_width": JSONValue(prefs.columnWidth),
            "alignment": .string(prefs.alignment == .center ? "center" : "left"),
            "font": .string(prefs.font == .standard ? "system" : prefs.font.rawValue),
            "notch_width": JSONValue(prefs.notchWidth),
            "notch_height": JSONValue(prefs.notchHeight),
            "floating_background": .string(prefs.floatingBackground.rawValue),
            "floating_opacity": .rounded(prefs.floatingOpacity, places: 2),
            "reading_line": .rounded(prefs.readingLine, places: 2),
        ]
    }

    private func librarySummary() -> JSONValue {
        [
            "folder": JSONValue(model.libraryRootURL?.path),
            "lessons": JSONValue(model.allItems.count),
            "recorded": JSONValue(model.recordedCount),
        ]
    }

    /// Returned by every mutating tool: enough to know what happened, nothing more.
    private func briefState() -> JSONValue {
        ["script": scriptSummary(), "playback": playbackJSON(), "prompter": prompterJSON()]
    }

    private func fullState() -> JSONValue {
        [
            "app": ["name": "Eyeline", "version": .string(EyelineInfo.version)],
            "script": scriptSummary(),
            "playback": playbackJSON(),
            "prompter": prompterJSON(),
            "options": optionsJSON(),
            "voice": voiceJSON(),
            "appearance": appearanceJSON(),
            "library": librarySummary(),
        ]
    }

    private func scriptOutline(fullText: Bool) -> JSONValue {
        let document = model.document
        let blocks: [JSONValue] = document.blocks.enumerated().map { index, block in
            let type: String
            switch block.kind {
            case .paragraph: type = "paragraph"
            case .cue: type = "cue"
            case .heading: type = "heading"
            case .quote: type = "quote"
            case .listItem: type = "list_item"
            case .tableRow(_, let isHeader): type = isHeader ? "table_header" : "table_row"
            case .code: type = "code"
            }
            var text = block.cue?.summary ?? block.plainText
            if !fullText, text.count > 160 { text = String(text.prefix(160)) + "…" }
            return ["index": JSONValue(index), "type": .string(type), "words": JSONValue(block.wordCount),
                    "position": .rounded(document.starts[index]), "text": .string(text)]
        }
        var frontmatter: [String: JSONValue] = [:]
        for field in document.metadata.fields { frontmatter[field.key] = .string(field.value) }
        return [
            "script": scriptSummary(),
            "frontmatter": .object(frontmatter),
            "estimated_seconds": JSONValue(Int(Pacing.seconds(forWeight: document.totalWeight, wpm: model.prefs.wpm).rounded())),
            "wpm": JSONValue(Int(model.prefs.wpm)),
            "total_units": .rounded(document.totalWeight),
            "cues": .array(document.cueIndices.indices.map(cueJSON)),
            "blocks": .array(blocks),
        ]
    }

    private func library(onlyUnrecorded: Bool, query: String) -> JSONValue {
        let sections: [JSONValue] = model.filteredSections(matching: query).compactMap { section in
            let lessons: [JSONValue] = section.items.compactMap { item in
                let recorded = model.isRecorded(item.url)
                if onlyUnrecorded, recorded { return nil }
                return ["lesson": JSONValue(item.numberLabel), "title": .string(item.title), "duration": JSONValue(item.duration),
                        "recorded": .bool(recorded), "open": .bool(item.url == model.currentURL), "path": .string(item.url.path)]
            }
            return lessons.isEmpty ? nil : ["section": .string(section.title), "lessons": .array(lessons)]
        }
        return ["library": librarySummary(), "sections": .array(sections)]
    }

    private func displayJSON(_ screen: NSScreen) -> JSONValue {
        [
            "id": .string(screen.displayKey),
            "name": .string(screen.localizedName),
            "width": JSONValue(Int(screen.frame.width)),
            "height": JSONValue(Int(screen.frame.height)),
            "has_notch": .bool(screen.hasNotch),
            "main": .bool(screen == NSScreen.main),
        ]
    }
}
