import Foundation

/// Every tool Eyeline offers to agents. The catalogue lives here, not in the app, so the
/// MCP server can list tools without the app running, and so both sides agree on schemas.
public enum ToolCatalog {
    public static let serverName = "eyeline"

    public static let instructions = """
    Eyeline is a macOS teleprompter. These tools control the running app on this Mac: the \
    script that is open, where the reading position is, how fast it scrolls, and where the \
    prompter is shown (under the camera notch, in a floating panel, or full screen). \
    Call get_state first to see what is open. Positions are in "word units": spoken words \
    plus a small fixed weight per cue; get_script lists every block with its start position. \
    Mutating tools return the new state, so there is no need to call get_state afterwards. \
    Nothing here touches the network. Files are only written by write_script, and only when \
    the user has turned on "Allow agents to edit script files" in Eyeline's settings.
    """

    // MARK: Schema helpers

    static func object(_ properties: [String: JSONValue] = [:], required: [String] = []) -> JSONValue {
        var schema: [String: JSONValue] = ["type": "object", "additionalProperties": false]
        if !properties.isEmpty { schema["properties"] = .object(properties) }
        if !required.isEmpty { schema["required"] = .array(required.map(JSONValue.string)) }
        return .object(schema)
    }

    static func string(_ description: String, oneOf values: [String]? = nil, nonEmpty: Bool = false) -> JSONValue {
        var schema: [String: JSONValue] = ["type": "string", "description": .string(description)]
        if let values { schema["enum"] = .array(values.map(JSONValue.string)) }
        if nonEmpty { schema["minLength"] = 1 }
        return .object(schema)
    }

    static func number(_ description: String, _ range: ClosedRange<Double>) -> JSONValue {
        ["type": "number", "description": .string(description),
         "minimum": .number(range.lowerBound), "maximum": .number(range.upperBound)]
    }

    static func integer(_ description: String, _ range: ClosedRange<Int>) -> JSONValue {
        ["type": "integer", "description": .string(description),
         "minimum": .number(Double(range.lowerBound)), "maximum": .number(Double(range.upperBound))]
    }

    static func bool(_ description: String) -> JSONValue {
        ["type": "boolean", "description": .string(description)]
    }

    public static let modes = ["notch", "floating", "fullscreen"]

    static let lessonReference = string(
        "Which lesson: its number as shown in the library (\"5.3\"), an absolute file path, or part of its title. Omit for the lesson that is open.")

    // MARK: Tools

    public static let tools: [MCPTool] = [
        // State and reading
        MCPTool(
            name: "get_state", title: "Get state",
            description: "Current state of Eyeline: the open script (title, lesson number, path), whether it is playing, speed in words per minute, reading position (word units, fraction, block index, current and next cue), elapsed and remaining seconds, where the prompter is shown, and all options and appearance settings.",
            inputSchema: object(), readOnly: true),
        MCPTool(
            name: "get_script", title: "Get script outline",
            description: "The parsed script that is open: frontmatter, estimated duration at the current speed, every cue (cue_index, slide number, title, start position) and every block (index, type, spoken word count, start position, text). Block text is cut to 160 characters unless include_full_text is true. Use the indexes with seek.",
            inputSchema: object([
                "include_full_text": bool("Return the complete text of every block instead of the first 160 characters."),
            ]), readOnly: true),
        MCPTool(
            name: "get_script_source", title: "Get script source",
            description: "The raw Markdown of the open script, exactly as stored (file contents, loaded text, or the built-in sample). Use it before rewriting a script.",
            inputSchema: object(), readOnly: true),
        MCPTool(
            name: "search_script", title: "Search script",
            description: "Find text in the open script (case-insensitive). Returns each match with its block index, position in word units and a snippet. Pass a position to seek to jump there.",
            inputSchema: object([
                "query": string("Text to look for.", nonEmpty: true),
                "limit": integer("Maximum matches to return (default 20).", 1...200),
            ], required: ["query"]), readOnly: true),
        MCPTool(
            name: "list_library", title: "List library",
            description: "The lessons in the open folder, grouped by section: number (\"5.3\"), title, duration, path and whether each is marked as recorded, plus totals.",
            inputSchema: object([
                "only_unrecorded": bool("List only lessons not yet marked as recorded."),
                "query": string("Only lessons whose title, number or section contains this text."),
            ]), readOnly: true),
        MCPTool(
            name: "list_displays", title: "List displays",
            description: "The connected displays: name, id, size, whether it has a camera notch and whether it is the main display. Use a name or id with show_prompter.",
            inputSchema: object(), readOnly: true),

        // Transport
        MCPTool(
            name: "play", title: "Play",
            description: "Start scrolling from the current position. If a countdown is configured it runs first. At the end of the script, play restarts from the top. Does nothing if already playing.",
            inputSchema: object()),
        MCPTool(
            name: "pause", title: "Pause",
            description: "Stop scrolling and keep the position.",
            inputSchema: object()),
        MCPTool(
            name: "toggle_play", title: "Toggle play",
            description: "Play if paused, pause if playing.",
            inputSchema: object(), idempotent: false),
        MCPTool(
            name: "set_speed", title: "Set speed",
            description: "Set the scrolling speed in words per minute. A calm teaching pace is 130–150. Alternatively pass fit_seconds to choose the speed that reads the whole script in that time.",
            inputSchema: object([
                "wpm": number("Words per minute.", 40...400),
                "fit_seconds": number("Pick the speed that finishes the script in this many seconds.", 5...36000),
            ])),
        MCPTool(
            name: "seek", title: "Seek",
            description: "Move the reading position. Give exactly one of: cue_index (from get_script), slide (slide number), block_index (paragraph/block index from get_script), position (word units), fraction (0–1 of the script) or text (jumps to the first match; use occurrence for later ones). Playback state is unchanged.",
            inputSchema: object([
                "cue_index": integer("Zero-based index into the cue list.", 0...100000),
                "slide": integer("Slide number, as written in the script's slide cues.", 0...100000),
                "block_index": integer("Zero-based block (paragraph) index.", 0...1000000),
                "position": number("Position in word units.", 0...10000000),
                "fraction": number("0 is the top, 1 is the end.", 0...1),
                "text": string("Jump to where this text occurs.", nonEmpty: true),
                "occurrence": integer("With text: which match, counting from 1 (default 1).", 1...10000),
            ])),
        MCPTool(
            name: "next_cue", title: "Next cue",
            description: "Jump to the next slide or screen cue.",
            inputSchema: object(), idempotent: false),
        MCPTool(
            name: "previous_cue", title: "Previous cue",
            description: "Jump back to the start of the current cue, or to the one before it when already at its start.",
            inputSchema: object(), idempotent: false),
        MCPTool(
            name: "back_paragraph", title: "Back one paragraph",
            description: "Jump back to the start of the current paragraph (or the previous one when already at its start). Used to retake a sentence.",
            inputSchema: object(), idempotent: false),
        MCPTool(
            name: "restart", title: "Restart",
            description: "Pause, go back to the top and reset the elapsed timer.",
            inputSchema: object()),

        // Surfaces and options
        MCPTool(
            name: "show_prompter", title: "Show prompter",
            description: "Show the prompter. mode: notch (island under the camera at the top centre), floating (movable always-on-top panel) or fullscreen. Omit mode to keep the current one. display picks the screen for notch and fullscreen (a name or id from list_displays, or \"main\", \"notch\", \"automatic\").",
            inputSchema: object([
                "mode": string("Where to show it.", oneOf: modes),
                "display": string("Display name, id, \"main\", \"notch\" or \"automatic\"."),
            ])),
        MCPTool(
            name: "hide_prompter", title: "Hide prompter",
            description: "Hide the prompter. Playback is not changed; pause first if it should stop.",
            inputSchema: object()),
        MCPTool(
            name: "show_remote", title: "Show or hide the remote",
            description: "Show or hide the small floating remote: a control pill the user can park anywhere, for example on a second display.",
            inputSchema: object(["visible": bool("true to show, false to hide.")], required: ["visible"])),
        MCPTool(
            name: "show_main_window", title: "Show main window",
            description: "Bring Eyeline's main window (library, preview, controls) to the front. This takes focus away from the app the user is in, so only do it when asked.",
            inputSchema: object()),
        MCPTool(
            name: "set_appearance", title: "Set appearance",
            description: "Change how the script looks. Only the fields given are changed. font_size applies to one mode (default: the current mode).",
            inputSchema: object([
                "font_size": number("Text size in points.", 12...160),
                "font_size_mode": string("Which mode font_size is for.", oneOf: modes),
                "line_spacing": number("Line spacing multiplier.", 1...2),
                "column_width": number("Maximum text column width in points (floating and full screen).", 360...1400),
                "alignment": string("Text alignment.", oneOf: ["left", "center"]),
                "font": string("Typeface.", oneOf: ["rounded", "system", "serif"]),
                "notch_width": number("Width of the notch island in points.", 320...1100),
                "notch_height": number("Height of the notch island in points.", 140...700),
                "floating_background": string("Background of the floating panel.", oneOf: ["glass", "solid"]),
                "floating_opacity": number("Opacity of the solid floating background.", 0.3...1),
                "reading_line": number("Where the reading line sits, as a fraction of the surface height from the top.", 0.12...0.6),
            ])),
        MCPTool(
            name: "set_options", title: "Set options",
            description: "Change behaviour switches. Only the fields given are changed.",
            inputSchema: object([
                "mirror": bool("Flip text horizontally for teleprompter glass."),
                "hide_from_capture": bool("Ask macOS to leave the prompter out of screenshots and recordings."),
                "click_through": bool("The prompter ignores the mouse entirely (no hover controls, no scrolling)."),
                "pause_at_cues": bool("Stop at every cue until play is called again."),
                "countdown_seconds": integer("Countdown before scrolling starts; 0 turns it off.", 0...10),
                "countdown_on_resume": bool("Also count down when resuming, not only from the top."),
                "focus_line": bool("Keep the line being read bright and dim the rest."),
                "click_text_to_toggle": bool("A click on the prompter text plays or pauses."),
                "include_all_markdown": bool("List every Markdown/text file in the folder, not only notes.md."),
                "include_unspoken_sections": bool("Show \"Resources\" and what follows it in the prompter."),
                "global_shortcuts": bool("Enable the global keyboard shortcuts."),
                "pacing_mode": string("What drives the scrolling: \"timed\" (steady words per minute), \"voice\" (follows the words the reader says, recognised on this Mac) or \"voice_level\" (scrolls at the set speed while the reader is speaking, holds on silence). The voice modes use the microphone while playing; the first time, macOS asks the user for permission, and if it is refused the mode stays \"timed\". get_state reports the outcome under \"voice\".", oneOf: ["timed", "voice", "voice_level"]),
                "voice_locale": string("Language the reader speaks, as a BCP 47 tag such as \"en-US\". Must be one get_state lists under voice.locales.", nonEmpty: true),
                "microphone": string("Name or UID of the input device to listen to, as listed by get_state under voice.microphones; \"default\" follows the system input."),
                "voice_sensitivity": number("How easily sound counts as speech, from 0 (only loud speech) to 1 (quiet speech too).", 0...1),
            ])),

        // Library and content
        MCPTool(
            name: "open_folder", title: "Open folder",
            description: "Open a folder of scripts as the library. Every notes.md inside it is listed, grouped by section folder.",
            inputSchema: object(["path": string("Absolute path of the folder.", nonEmpty: true)], required: ["path"])),
        MCPTool(
            name: "open_script", title: "Open script",
            description: "Open a script in the prompter: a lesson from the library by number (\"5.3\") or title, or a Markdown/text file by absolute path. The saved reading position for that file is restored. Playback stops.",
            inputSchema: object(["lesson": lessonReference], required: ["lesson"])),
        MCPTool(
            name: "open_sample", title: "Open sample script",
            description: "Open Eyeline's built-in sample script.",
            inputSchema: object()),
        MCPTool(
            name: "close_script", title: "Close script",
            description: "Close the open script and hide the prompter.",
            inputSchema: object()),
        MCPTool(
            name: "next_lesson", title: "Next lesson",
            description: "Open the next lesson in the library.",
            inputSchema: object(), idempotent: false),
        MCPTool(
            name: "previous_lesson", title: "Previous lesson",
            description: "Open the previous lesson in the library.",
            inputSchema: object(), idempotent: false),
        MCPTool(
            name: "rescan_library", title: "Rescan library",
            description: "Look through the library folder again for new, renamed or removed scripts.",
            inputSchema: object()),
        MCPTool(
            name: "set_recorded", title: "Set recorded",
            description: "Mark lessons as recorded or not recorded. Give one lesson, or several with lessons (for a range such as 1.1–1.4, list each).",
            inputSchema: object([
                "lesson": lessonReference,
                "lessons": ["type": "array", "description": "Several lessons at once, each a number, path or title.",
                            "items": ["type": "string", "minLength": 1]],
                "recorded": bool("true = recorded, false = not recorded."),
            ], required: ["recorded"])),
        MCPTool(
            name: "load_text", title: "Load text",
            description: "Put Markdown straight into the prompter without any file: for a script you wrote or adapted. Nothing is saved to disk and the open file is not changed. Same format as script files: optional frontmatter, **[Slide 3 — Title]** cue lines, paragraphs.",
            inputSchema: object([
                "markdown": string("The script.", nonEmpty: true),
                "title": string("Title to show, when the Markdown has no frontmatter title."),
            ], required: ["markdown"])),
        MCPTool(
            name: "write_script", title: "Write script file",
            description: "Replace the Markdown of a script file on disk. Refused unless the user enabled \"Allow agents to edit script files\" in Eyeline's settings. Only an existing Markdown/text file inside the open library folder, or the file that is open, can be written. The previous contents are overwritten and cannot be restored from Eyeline; read them with get_script_source first. The prompter reloads the file and keeps the reading position where it can.",
            inputSchema: object([
                "markdown": string("The complete new contents of the file.", nonEmpty: true),
                "lesson": lessonReference,
            ], required: ["markdown"]), destructive: true),
    ]
}
