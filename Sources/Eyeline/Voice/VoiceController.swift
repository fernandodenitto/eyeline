@preconcurrency import AVFoundation
import AppKit
import EyelineCore
import os

/// What voice pacing is doing right now, for the mic indicator.
enum VoiceState: Equatable {
    /// Not listening (Timed mode, or paused).
    case off
    /// Opening the microphone and loading the speech model.
    case starting
    /// Listening; nobody is speaking.
    case listening
    /// Following the words being read.
    case following
    /// Speech is heard but it is not the script: holding the position.
    case offScript
    /// Scrolling at the set speed because speech is heard but cannot be followed word by
    /// word (Voice Level mode, code being read, or no speech model).
    case level

    var label: String {
        switch self {
        case .off: "Voice off"
        case .starting: "Starting the microphone"
        case .listening: "Listening"
        case .following: "Following your voice"
        case .offScript: "Off script: holding"
        case .level: "Following voice level"
        }
    }

    /// The name agents see over MCP.
    var agentName: String {
        switch self {
        case .off: "off"
        case .starting: "starting"
        case .listening: "listening"
        case .following: "following"
        case .offScript: "off_script"
        case .level: "voice_level"
        }
    }

    var symbol: String {
        switch self {
        case .off: "mic.slash"
        case .starting: "mic.badge.plus"
        case .listening: "mic"
        case .following: "waveform.badge.mic"
        case .offScript: "pause.circle"
        case .level: "waveform"
        }
    }
}

/// The live input level, published on its own so that only the meter redraws with it.
final class VoiceMeter: ObservableObject {
    /// 0 (silence) to 1 (full scale), on a decibel scale from −60 dBFS.
    @Published fileprivate(set) var level = 0.0
    /// Where the speech threshold sits on the same scale.
    @Published fileprivate(set) var threshold = 0.0
    @Published fileprivate(set) var isSpeech = false
    /// The last few words recognised. Shown while listening, never stored.
    @Published fileprivate(set) var heard = ""
}

/// Shared between the audio thread and the main thread.
private nonisolated final class LevelBox: @unchecked Sendable {
    private let lock = NSLock()
    private var detector = VoiceActivityDetector()
    private var peak = -100.0
    private var buffers = 0

    func reset(margin: Double) {
        lock.lock()
        detector = VoiceActivityDetector(margin: margin)
        peak = -100
        buffers = 0
        lock.unlock()
    }

    func setMargin(_ margin: Double) {
        lock.lock()
        detector.margin = margin
        lock.unlock()
    }

    func process(level: Double, duration: Double) {
        lock.lock()
        detector.process(level: level, duration: duration)
        peak = max(peak, level)
        buffers += 1
        lock.unlock()
    }

    /// The loudest level since the last read, whether speech is detected, the threshold,
    /// and how many buffers have arrived in total.
    func read() -> (level: Double, isSpeech: Bool, threshold: Double, buffers: Int) {
        lock.lock()
        defer { lock.unlock() }
        let result = (peak, detector.isSpeech, detector.noiseFloor + detector.margin, buffers)
        peak = -100
        return result
    }
}

/// Runs voice pacing: microphone, recogniser, aligner, and what they tell the engine.
///
/// It listens only while the prompter is playing in a voice mode. Pausing stops the
/// microphone and frees the speech model. Audio is measured and transcribed in memory on
/// this Mac; no audio and no transcript is stored or sent anywhere.
final class VoiceController: ObservableObject {
    struct LocaleChoice: Identifiable, Equatable {
        let id: String
        let name: String
        let installed: Bool
    }

    @Published private(set) var state = VoiceState.off
    /// Something the user should know: why voice following is not available, or which
    /// fallback is in use. Shown in the inspector and next to the mic indicator.
    @Published private(set) var problem: String?
    /// Set when the problem is a missing permission, so the UI can offer System Settings.
    @Published private(set) var needsMicrophonePermission = false
    @Published private(set) var locales: [LocaleChoice] = []
    @Published private(set) var inputs: [AudioInput] = []
    @Published private(set) var activeInputName = ""
    @Published private(set) var installingModel = false
    let meter = VoiceMeter()

    private unowned let model: AppModel
    private let capture = AudioCapture()
    private let box = LevelBox()
    private var pipeline: SpeechPipeline?
    private var aligner: ScriptAligner?
    private var alignerVersion = -1
    private var timer: Timer?
    private var session = 0
    private var running = false
    private var lastMatch: CFTimeInterval = 0
    private var lastWords: CFTimeInterval = 0
    private var lastWordCount = 0
    private var speechSince: CFTimeInterval?
    private var startedAt: CFTimeInterval = 0
    private var recognising = false
    private static let log = Logger(subsystem: "app.eyeline.Eyeline", category: "voice")

    init(model: AppModel) {
        self.model = model
    }

    private var engine: PrompterEngine { model.engine }
    private var mode: PacingMode { model.prefs.pacingMode }

    // MARK: Choosing a voice mode

    /// Called when a voice mode is selected: asks for the microphone if that has never
    /// been decided, and refreshes what the inspector lists.
    func prepare() {
        refreshChoices()
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            needsMicrophonePermission = false
            if problem?.hasPrefix("Eyeline cannot use the microphone") == true { problem = nil }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        if granted {
                            self.needsMicrophonePermission = false
                            if self.engine.isPlaying, self.mode != .timed { self.start() }
                        } else {
                            self.microphoneDenied()
                        }
                    }
                }
            }
        default:
            microphoneDenied()
        }
    }

    private func microphoneDenied() {
        needsMicrophonePermission = true
        problem = "Eyeline cannot use the microphone. Allow it in System Settings ▸ Privacy & Security ▸ Microphone, then choose a voice mode again. Pacing is back on Timed."
        Self.log.error("Microphone access denied; staying on timed pacing")
        stop()
        // Not from inside the preference change that brought us here.
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                if self.model.prefs.pacingMode != .timed { self.model.prefs.pacingMode = .timed }
            }
        }
    }

    func openMicrophoneSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }

    func refreshChoices() {
        inputs = AudioInputs.all()
        Task {
            let found = await SpeechPipeline.locales()
            let choices = found.map { entry in
                LocaleChoice(
                    id: entry.locale.identifier(.bcp47),
                    name: Locale.current.localizedString(forIdentifier: entry.locale.identifier) ?? entry.locale.identifier,
                    installed: entry.installed)
            }
            if choices != locales { locales = choices }
        }
    }

    /// Asks macOS to download the speech model for the chosen language.
    func installModel() {
        guard !installingModel else { return }
        installingModel = true
        let locale = Locale(identifier: model.prefs.voiceLocale)
        Task {
            do {
                try await SpeechPipeline.installModel(for: locale)
                problem = nil
            } catch {
                problem = "macOS could not install the speech model: \(error.localizedDescription)"
            }
            installingModel = false
            refreshChoices()
        }
    }

    // MARK: Running

    /// The engine started or stopped playing, or the pacing settings changed.
    func sync() {
        let wanted = engine.isPlaying && mode != .timed
        if wanted, !running {
            start()
        } else if !wanted, running {
            stop()
        }
    }

    /// Settings that need a fresh start (mode, microphone, language) changed.
    func restartIfRunning() {
        guard running else { return }
        stop()
        sync()
    }

    func sensitivityChanged() {
        box.setMargin(model.prefs.voiceSensitivity)
    }

    private func start() {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            prepare()
            return
        }
        session += 1
        let session = session
        running = true
        state = .starting
        problem = nil
        recognising = false
        meter.heard = ""
        lastMatch = 0
        lastWords = 0
        lastWordCount = 0
        speechSince = nil
        startedAt = CACurrentMediaTime()
        box.reset(margin: model.prefs.voiceSensitivity)
        rebuildAligner()

        let wantsWords = mode == .voice
        let locale = Locale(identifier: model.prefs.voiceLocale)
        if wantsWords {
            let pipeline = SpeechPipeline(
                locale: locale,
                onTranscript: { [weak self] tokens, _, _ in
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { self?.heard(tokens, session: session) }
                    }
                },
                onFailure: { [weak self] message in
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { self?.recognitionFailed(message, session: session) }
                    }
                })
            self.pipeline = pipeline
        }

        do {
            let pipeline = self.pipeline
            let box = self.box
            activeInputName = try capture.start(
                deviceUID: model.prefs.microphoneUID,
                onConfigurationChange: { [weak self] in
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { self?.inputChanged(session: session) }
                    }
                },
                handler: { buffer, level, duration in
                    box.process(level: level, duration: duration)
                    pipeline?.append(buffer)
                })
        } catch {
            fail("The microphone could not be started: \(error.localizedDescription)")
            return
        }
        Self.log.info("Listening on \(self.activeInputName, privacy: .public), mode \(self.mode.rawValue, privacy: .public)")

        if wantsWords, let pipeline {
            let vocabulary = SpeechTokens.distinctiveTerms(in: engine.document)
            let format = capture.format
            Task {
                do {
                    try await pipeline.start(vocabulary: vocabulary, sourceFormat: format)
                    guard session == self.session else { return }
                    recognising = true
                } catch {
                    recognitionFailed(String(describing: error), session: session)
                }
            }
        }

        let timer = Timer(timeInterval: 1.0 / 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        guard running else { return }
        session += 1
        running = false
        timer?.invalidate()
        timer = nil
        capture.stop()
        pipeline?.cancel()
        pipeline = nil
        recognising = false
        engine.voiceLevelScrolling = false
        state = .off
        meter.level = 0
        meter.isSpeech = false
        meter.heard = ""
        Self.log.info("Stopped listening")
    }

    private func fail(_ message: String) {
        Self.log.error("\(message, privacy: .public)")
        stop()
        problem = message
    }

    /// Recognition is gone but the microphone still works: carry on by voice level.
    private func recognitionFailed(_ message: String, session: Int) {
        guard session == self.session, running else { return }
        Self.log.error("\(message, privacy: .public)")
        pipeline?.cancel()
        pipeline = nil
        recognising = false
        problem = "\(message) Following your voice level instead: the text scrolls at the set speed while you speak."
    }

    private func inputChanged(session: Int) {
        guard session == self.session, running else { return }
        // A device was plugged in or removed, or its format changed: start again on
        // whatever is there now.
        Self.log.info("Audio configuration changed; restarting capture")
        stop()
        sync()
    }

    // MARK: Following

    private func rebuildAligner() {
        var fresh = ScriptAligner(document: engine.document)
        fresh.anchor(at: engine.targetPosition)
        aligner = fresh
        alignerVersion = engine.documentVersion
        lastWordCount = 0
    }

    /// The position was moved by hand, hotkey, cue jump or agent.
    func anchor(at position: Double) {
        guard running else { return }
        if alignerVersion != engine.documentVersion {
            rebuildAligner()
        } else {
            aligner?.anchor(at: position)
        }
        lastMatch = 0
    }

    private func heard(_ tokens: [String], session: Int) {
        guard session == self.session, running, var aligner else { return }
        let now = CACurrentMediaTime()
        if tokens.count != lastWordCount {
            lastWordCount = tokens.count
            lastWords = now
            meter.heard = tokens.suffix(7).joined(separator: " ")
        }
        let update = aligner.hear(tokens)
        self.aligner = aligner
        guard let update else { return }
        lastMatch = now
        switch update.move {
        case .forward:
            engine.voiceHeard(position: update.position, limit: update.limit)
        case .back:
            engine.voiceWentBack(to: update.position, limit: update.limit)
        }
    }

    private func tick() {
        guard running else { return }
        let now = CACurrentMediaTime()
        let reading = box.read()
        let scale = { (decibels: Double) in min(max((decibels + 60) / 60, 0), 1) }
        meter.level = max(scale(reading.level), meter.level - 0.08)
        meter.threshold = scale(reading.threshold)
        meter.isSpeech = reading.isSpeech

        if reading.buffers == 0 {
            // The engine started but the device delivers nothing.
            if now - startedAt > 3, problem == nil {
                problem = "No audio is arriving from “\(activeInputName)”. Check that the microphone is connected and not muted, or pick another one."
            }
            setState(.starting)
            engine.voiceLevelScrolling = false
            return
        }

        if reading.isSpeech {
            if speechSince == nil { speechSince = now }
        } else {
            speechSince = nil
        }
        let speakingFor = speechSince.map { now - $0 } ?? 0

        let next: VoiceState
        var scrollByLevel = false
        if !engine.isScrolling {
            // Countdown, or about to pause.
            next = .listening
        } else if mode == .voiceLevel || !recognising && pipeline == nil {
            scrollByLevel = reading.isSpeech
            next = reading.isSpeech ? .level : .listening
        } else if now - lastMatch < 2.2 {
            next = .following
        } else if reading.isSpeech {
            let wordsRecently = now - lastWords < 2.5
            let readingCode = aligner?.upcomingIsCode == true
            if speakingFor > 2, !wordsRecently || readingCode {
                // Speech the recogniser makes nothing of, or code it cannot spell: keep
                // the text moving at the set speed while the voice goes on.
                scrollByLevel = true
                next = .level
            } else if wordsRecently, (aligner?.unmatchedStreak ?? 0) >= 4 {
                next = .offScript
            } else {
                next = .listening
            }
        } else {
            next = .listening
        }

        engine.voiceLevelScrolling = scrollByLevel
        if scrollByLevel, mode == .voice {
            // The text is moving without the aligner: keep its cursor with the text.
            aligner?.anchor(at: engine.position)
        }
        setState(next)
    }

    private func setState(_ next: VoiceState) {
        if state != next { state = next }
    }
}
