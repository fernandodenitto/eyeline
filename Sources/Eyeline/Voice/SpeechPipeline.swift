@preconcurrency import AVFoundation
import EyelineCore
import Foundation
import Speech

/// What the pipeline could not do, in words fit for the UI.
nonisolated struct SpeechPipelineError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// On-device speech recognition: audio buffers in, the words heard so far out.
///
/// Uses `SpeechAnalyzer` with a `SpeechTranscriber` (macOS 26+). The model runs on this
/// Mac; audio is never sent anywhere and nothing is written to disk. Volatile (still
/// changing) results are reported as they come, so the caller sees words within a
/// fraction of a second and gets the corrected text when a stretch is finalised.
nonisolated final class SpeechPipeline: @unchecked Sendable {
    /// Everything heard since `start`, as comparable tokens: finalised words followed by
    /// the current volatile guess. `audioTime` is how far into the audio the guess reaches.
    typealias TranscriptHandler = @Sendable (_ tokens: [String], _ audioTime: Double, _ isFinal: Bool) -> Void

    enum ModelStatus: Equatable {
        case installed
        /// Supported, but macOS has not downloaded the model yet.
        case notInstalled
        case unsupported
    }

    let locale: Locale
    private let transcriber: SpeechTranscriber
    private let analyzer: SpeechAnalyzer
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var analyzerFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var converterSource: AVAudioFormat?
    private var resultsTask: Task<Void, Never>?
    private var analysisTask: Task<Void, Never>?
    private let lock = NSLock()
    private var finalTokens: [String] = []
    private let onTranscript: TranscriptHandler
    private let onFailure: @Sendable (String) -> Void
    /// Finalised words with the time each ended in the audio. Only for measurements.
    private let onFinalWords: (@Sendable ([(token: String, end: Double)]) -> Void)?

    init(locale: Locale, onTranscript: @escaping TranscriptHandler, onFailure: @escaping @Sendable (String) -> Void,
         onFinalWords: (@Sendable ([(token: String, end: Double)]) -> Void)? = nil) {
        self.locale = locale
        self.onTranscript = onTranscript
        self.onFailure = onFailure
        self.onFinalWords = onFinalWords
        transcriber = SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            reportingOptions: [.volatileResults, .fastResults],
            attributeOptions: onFinalWords == nil ? [] : [.audioTimeRange])
        analyzer = SpeechAnalyzer(modules: [transcriber])
    }

    // MARK: Availability

    /// Locales the system can transcribe on this Mac, and whether each model is installed.
    static func locales() async -> [(locale: Locale, installed: Bool)] {
        guard SpeechTranscriber.isAvailable else { return [] }
        let installed = Set(await SpeechTranscriber.installedLocales.map { $0.identifier(.bcp47) })
        return await SpeechTranscriber.supportedLocales
            .map { ($0, installed.contains($0.identifier(.bcp47))) }
            .sorted { $0.0.identifier(.bcp47) < $1.0.identifier(.bcp47) }
    }

    static func status(for locale: Locale) async -> ModelStatus {
        guard SpeechTranscriber.isAvailable,
              let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale)
        else { return .unsupported }
        // `installedLocales` is the test that matched reality on macOS 27.3:
        // `AssetInventory.status` answered "supported" for a model that was in this list
        // and transcribed without any download.
        let wanted = supported.identifier(.bcp47)
        let installed = await SpeechTranscriber.installedLocales.contains { $0.identifier(.bcp47) == wanted }
        return installed ? .installed : .notInstalled
    }

    /// Asks macOS to download and install the speech model for a locale. This is the one
    /// thing here that uses the network, it is done by the system, and only on request.
    static func installModel(for locale: Locale) async throws {
        guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
            throw SpeechPipelineError("macOS has no on-device speech model for \(locale.identifier).")
        }
        let module = SpeechTranscriber(locale: supported, preset: .progressiveTranscription)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            try await request.downloadAndInstall()
        }
    }

    // MARK: Running

    /// Loads the model and starts listening for buffers. `vocabulary` biases recognition
    /// towards the script's own unusual words. `sourceFormat` is the format the audio
    /// will arrive in, when known.
    func start(vocabulary: [String], sourceFormat: AVAudioFormat?) async throws {
        guard await SpeechPipeline.status(for: locale) == .installed else {
            throw SpeechPipelineError("The on-device speech model for \(locale.identifier) is not installed.")
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(
            compatibleWith: [transcriber], considering: sourceFormat)
        else {
            throw SpeechPipelineError("The speech model accepts no audio format.")
        }
        analyzerFormat = format
        if !vocabulary.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = vocabulary
            try await analyzer.setContext(context)
        }
        try await analyzer.prepareToAnalyze(in: format)

        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .unbounded)
        self.continuation = continuation

        resultsTask = Task { [transcriber, weak self] in
            do {
                for try await result in transcriber.results {
                    if result.isFinal, let report = self?.onFinalWords {
                        var words: [(token: String, end: Double)] = []
                        for run in result.text.runs {
                            guard let range = run[AttributeScopes.SpeechAttributes.TimeRangeAttribute.self] else { continue }
                            for token in SpeechTokens.tokens(in: String(result.text[run.range].characters)) {
                                words.append((token, range.end.seconds))
                            }
                        }
                        report(words)
                    }
                    self?.handle(text: String(result.text.characters), end: result.range.end.seconds, isFinal: result.isFinal)
                }
            } catch is CancellationError {
            } catch {
                self?.onFailure("Speech recognition stopped: \(error.localizedDescription)")
            }
        }
        analysisTask = Task { [analyzer, weak self] in
            do {
                try await analyzer.start(inputSequence: stream)
            } catch is CancellationError {
            } catch {
                self?.onFailure("Speech recognition could not start: \(error.localizedDescription)")
            }
        }
    }

    private func handle(text: String, end: Double, isFinal: Bool) {
        let tokens = SpeechTokens.tokens(in: text)
        lock.lock()
        let transcript: [String]
        if isFinal {
            finalTokens.append(contentsOf: tokens)
            transcript = finalTokens
        } else {
            transcript = finalTokens + tokens
        }
        lock.unlock()
        onTranscript(transcript, end.isFinite ? end : 0, isFinal)
    }

    /// Hands one buffer of audio to the recogniser, converting it if needed. Safe to call
    /// from the audio thread's handler queue; buffers before `start` returns are dropped.
    func append(_ buffer: AVAudioPCMBuffer) {
        guard let continuation, let target = analyzerFormat else { return }
        if buffer.format == target {
            continuation.yield(AnalyzerInput(buffer: buffer))
            return
        }
        if converter == nil || converterSource != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: target)
            converterSource = buffer.format
        }
        guard let converter else { return }
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        nonisolated(unsafe) var pending: AVAudioPCMBuffer? = buffer
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, outStatus in
            if let next = pending {
                pending = nil
                outStatus.pointee = .haveData
                return next
            }
            outStatus.pointee = .noDataNow
            return nil
        }
        guard status != .error, output.frameLength > 0 else { return }
        continuation.yield(AnalyzerInput(buffer: output))
    }

    /// Stops at once and frees the model. Words still being worked out are dropped.
    func cancel() {
        continuation?.finish()
        continuation = nil
        resultsTask?.cancel()
        analysisTask?.cancel()
        Task { [analyzer] in await analyzer.cancelAndFinishNow() }
    }

    /// Lets the recogniser finish everything it was given, then stops. For files.
    func finish() async {
        continuation?.finish()
        continuation = nil
        try? await analyzer.finalizeAndFinishThroughEndOfInput()
        await resultsTask?.value
    }
}
