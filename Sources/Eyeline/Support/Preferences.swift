import Foundation

enum PrompterMode: String, Codable, CaseIterable, Identifiable {
    case notch, floating, fullScreen

    var id: String { rawValue }

    var title: String {
        switch self {
        case .notch: "Notch"
        case .floating: "Floating"
        case .fullScreen: "Full Screen"
        }
    }

    var symbol: String {
        switch self {
        case .notch: "rectangle.topthird.inset.filled"
        case .floating: "macwindow.on.rectangle"
        case .fullScreen: "rectangle.inset.filled"
        }
    }

    var defaultFontSize: Double {
        switch self {
        case .notch: 24
        case .floating: 30
        case .fullScreen: 56
        }
    }
}

enum FontChoice: String, Codable, CaseIterable, Identifiable {
    case rounded, standard, serif

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rounded: "Rounded"
        case .standard: "System"
        case .serif: "Serif"
        }
    }
}

/// What moves the text while playing.
enum PacingMode: String, Codable, CaseIterable, Identifiable {
    /// A steady speed in words per minute.
    case timed
    /// Follows the words you say, using on-device speech recognition.
    case voice
    /// Scrolls at the set speed while you are speaking and holds when you are silent.
    case voiceLevel

    var id: String { rawValue }

    /// The name agents use over MCP.
    var agentName: String {
        switch self {
        case .timed: "timed"
        case .voice: "voice"
        case .voiceLevel: "voice_level"
        }
    }

    init?(agentName: String) {
        guard let mode = PacingMode.allCases.first(where: { $0.agentName == agentName }) else { return nil }
        self = mode
    }

    var title: String {
        switch self {
        case .timed: "Timed"
        case .voice: "Voice"
        case .voiceLevel: "Voice Level"
        }
    }

    var symbol: String {
        switch self {
        case .timed: "metronome"
        case .voice: "waveform.badge.mic"
        case .voiceLevel: "waveform"
        }
    }
}

enum FloatingBackground: String, Codable, CaseIterable, Identifiable {
    case glass, solid

    var id: String { rawValue }

    var title: String {
        switch self {
        case .glass: "Glass"
        case .solid: "Solid Black"
        }
    }
}

enum TextAlignmentChoice: String, Codable, CaseIterable, Identifiable {
    case leading, center

    var id: String { rawValue }
}

/// Everything the app remembers, stored as one JSON blob in UserDefaults.
struct Preferences: Codable, Equatable {
    // Surface
    var mode: PrompterMode = .notch
    /// Display for notch mode; empty means automatic (the built-in display if it has a notch).
    var notchDisplay = ""
    var fullScreenDisplay = ""
    var notchWidth = 560.0
    var notchHeight = 300.0
    var floatingBackground: FloatingBackground = .glass
    var floatingOpacity = 0.88
    var remoteVisible = false
    var remoteOrigin = ""
    var clickTextToToggle = false
    var floatingFrames: [String: String] = [:]
    var floatingLastDisplay = ""
    var mirror = false
    var hideFromCapture = true
    var clickThrough = false

    // Reading
    var wpm = 140.0
    var pauseAtCues = false
    var pacingMode = PacingMode.timed
    /// BCP 47 identifier of the language the script is read in.
    var voiceLocale = "en-US"
    /// Core Audio UID of the microphone; empty means the system default input.
    var microphoneUID = ""
    /// Decibels above the room's noise floor that count as speech.
    var voiceSensitivity = 12.0
    var countdownSeconds = 3
    var countdownOnResume = false
    var focusLine = true
    var readingLine = 0.28

    // Typography
    var fontSizes: [String: Double] = [:]
    var lineSpacing = 1.3
    var columnWidth = 760.0
    var alignment: TextAlignmentChoice = .leading
    var font: FontChoice = .rounded

    // Library
    var libraryRoot = ""
    var includeAllMarkdown = false
    var includeUnspokenSections = false
    var recents: [String] = []
    var recorded: [String] = []
    var positions: [String: Double] = [:]
    var lastFile = ""
    var inspectorVisible = true

    // Agents (MCP)
    var controlChannelEnabled = true
    var allowAgentEdits = false

    // Shortcuts
    var hotKeys: [String: HotKeyCombo] = [:]
    var hotKeysEnabled = true

    func fontSize(for mode: PrompterMode) -> Double {
        fontSizes[mode.rawValue] ?? mode.defaultFontSize
    }

    mutating func setFontSize(_ size: Double, for mode: PrompterMode) {
        fontSizes[mode.rawValue] = min(max(size, 12), 160)
    }

    func combo(for action: HotKeyAction) -> HotKeyCombo? {
        if let stored = hotKeys[action.rawValue] { return stored.isEmpty ? nil : stored }
        return action.defaultCombo
    }

    // MARK: Storage

    private static let key = "preferences.v1"

    /// Loads stored values over the defaults, so adding a field later never resets the rest.
    static func load(from defaults: UserDefaults = .standard) -> Preferences {
        let fallback = Preferences()
        guard let stored = defaults.data(forKey: key),
              let storedObject = try? JSONSerialization.jsonObject(with: stored) as? [String: Any],
              let baseData = try? JSONEncoder().encode(fallback),
              var merged = try? JSONSerialization.jsonObject(with: baseData) as? [String: Any] else {
            return fallback
        }
        merged.merge(storedObject) { _, new in new }
        guard let data = try? JSONSerialization.data(withJSONObject: merged),
              let decoded = try? JSONDecoder().decode(Preferences.self, from: data) else {
            return fallback
        }
        return decoded
    }

    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.key)
        }
    }
}
