@preconcurrency import AVFoundation
import EyelineCore
import Foundation

/// `Eyeline --follow-audio <audio> <script.md> [--locale en-US] [--fast]`
///
/// Plays a recording through the same recogniser and aligner the app uses with the
/// microphone, at real-time pace, and prints where the aligner thinks the speaker is as
/// the words come in. It exists so voice following can be checked without a human: feed
/// it speech synthesised with `say -o`.
///
/// Each line: wall-clock seconds since the audio started, what happened, the script
/// position (word units), and the script words just reached. `--fast` feeds the file as
/// quickly as the recogniser takes it (no timing information, just "does it track").
nonisolated enum FollowAudioCommand {
    static func run(_ arguments: [String]) async -> Int32 {
        let paths = arguments.filter { !$0.hasPrefix("-") }
        var localeIdentifier = "en-US"
        if let flag = arguments.firstIndex(of: "--locale"), arguments.indices.contains(flag + 1) {
            localeIdentifier = arguments[flag + 1]
        }
        let positional = paths.filter { $0 != localeIdentifier }
        guard positional.count == 2 else {
            FileHandle.standardError.write(Data("usage: Eyeline --follow-audio <audio file> <script.md> [--locale en-US] [--fast]\n".utf8))
            return 64
        }
        let fast = arguments.contains("--fast")
        guard let scriptData = FileManager.default.contents(atPath: positional[1]) else {
            FileHandle.standardError.write(Data("cannot read \(positional[1])\n".utf8))
            return 1
        }
        let document = ScriptParser.parse(String(decoding: scriptData, as: UTF8.self))
        let state = FollowState(aligner: ScriptAligner(document: document))

        do {
            let file = try AVAudioFile(forReading: URL(fileURLWithPath: positional[0]))
            let format = file.processingFormat
            let duration = Double(file.length) / format.sampleRate
            print(String(format: "audio: %.1f s, %.0f Hz, %d ch · script: %d spoken tokens, %.0f word units · locale %@",
                         duration, format.sampleRate, Int(format.channelCount), state.tokenCount, document.totalWeight, localeIdentifier))
            print("model: \(await SpeechPipeline.status(for: Locale(identifier: localeIdentifier)))")

            let started = Date()
            let pipeline = SpeechPipeline(
                locale: Locale(identifier: localeIdentifier),
                onTranscript: { tokens, audioTime, isFinal in
                    state.hear(tokens, audioTime: audioTime, isFinal: isFinal, wall: Date().timeIntervalSince(started))
                },
                onFailure: { message in print("FAILURE: \(message)") },
                onFinalWords: { words in state.record(finalWords: words) })
            try await pipeline.start(vocabulary: SpeechTokens.distinctiveTerms(in: document), sourceFormat: format)

            let chunk = AVAudioFrameCount(format.sampleRate / 10)
            let feedStart = Date()
            state.feedStart = feedStart.timeIntervalSince(started)
            var fed = 0.0
            while file.framePosition < file.length {
                guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { break }
                try file.read(into: buffer, frameCount: chunk)
                if buffer.frameLength == 0 { break }
                pipeline.append(buffer)
                fed += Double(buffer.frameLength) / format.sampleRate
                if !fast {
                    let ahead = fed - Date().timeIntervalSince(feedStart)
                    if ahead > 0 { try await Task.sleep(nanoseconds: UInt64(ahead * 1_000_000_000)) }
                }
            }
            await pipeline.finish()
            state.summarise(audioDuration: duration, fast: fast)
            if !fast { state.measureMotion(document: document, audioDuration: duration) }
            return 0
        } catch {
            print("ERROR: \(error)")
            return 1
        }
    }
}

/// The aligner plus a log of what it did, shared with the recogniser's callback.
private nonisolated final class FollowState: @unchecked Sendable {
    private let lock = NSLock()
    private var aligner: ScriptAligner
    private var lastCount = 0
    private var events: [(wall: Double, audio: Double, cursor: Int, moved: Int)] = []
    private var moves: [(wall: Double, position: Double, limit: Double, back: Bool)] = []
    private var finalWords: [(token: String, end: Double)] = []
    private var transcript: [String] = []
    var feedStart = 0.0

    init(aligner: ScriptAligner) { self.aligner = aligner }

    var tokenCount: Int { aligner.tokens.count }

    func hear(_ tokens: [String], audioTime: Double, isFinal: Bool, wall: Double) {
        lock.lock()
        defer { lock.unlock() }
        transcript = tokens
        let before = aligner.cursor
        let update = aligner.hear(tokens)
        let time = wall - feedStart
        if let update {
            let reached = aligner.tokens[max(min(before, aligner.cursor) , 0)..<max(before, aligner.cursor)].map(\.text).suffix(6).joined(separator: " ")
            events.append((time, audioTime, aligner.cursor, update.tokensMoved))
            moves.append((time, update.position, update.limit, update.move == .back))
            let tag = update.move == .back ? "BACK   " : (update.tokensMoved > 6 ? "SKIP   " : "forward")
            print(String(format: "%6.2f  %@ %+3d  pos %6.1f  cursor %3d/%d  … %@",
                         time, tag, update.tokensMoved, update.position, aligner.cursor, aligner.tokens.count, reached))
        } else if tokens.count != lastCount, aligner.unmatchedStreak > 0, aligner.unmatchedStreak % 6 == 0 {
            print(String(format: "%6.2f  hold         pos %6.1f  cursor %3d/%d  (%d unmatched words, last heard: %@)",
                         time, aligner.position, aligner.cursor, aligner.tokens.count, aligner.unmatchedStreak,
                         tokens.suffix(4).joined(separator: " ")))
        }
        lastCount = tokens.count
    }

    func record(finalWords words: [(token: String, end: Double)]) {
        lock.lock()
        finalWords.append(contentsOf: words)
        lock.unlock()
    }

    /// Replays the run through the motion model the prompter uses, 60 times a second,
    /// and compares the line it would have shown with where the speaker really was.
    ///
    /// "Really was" comes from the recogniser's own word timings in its final results,
    /// aligned to the script after the fact, so it is as good as the recognition.
    func measureMotion(document: ScriptDocument, audioDuration: Double) {
        lock.lock()
        defer { lock.unlock() }
        guard !finalWords.isEmpty else {
            print("no word timings in the final results; motion not measured")
            return
        }
        // Truth: the position after each word, at the time the word ended.
        var offline = ScriptAligner(document: document)
        var heard: [String] = []
        var truth: [(time: Double, position: Double)] = [(0, offline.position)]
        for word in finalWords {
            heard.append(word.token)
            if let update = offline.hear(heard) { truth.append((word.end, update.position)) }
        }
        // When the speaker really went back, versus when the live run noticed.
        let truthBacks = zip(truth, truth.dropFirst()).filter { $1.position < $0.position }.map { $1.time }
        let liveBacks = moves.filter(\.back).map(\.wall)
        for (spoken, noticed) in zip(truthBacks, liveBacks) {
            print(String(format: "jump back: the repeat's third word ended at %.1f s, the position moved back at %.1f s (%.1f s later)",
                         spoken, noticed, noticed - spoken))
        }

        var motion = VoiceMotion(wordsPerMinute: 150)
        var shown = truth[0].position
        var pending = moves[...]
        var truthIndex = 0
        var errors: [Double] = []
        var worst = (error: 0.0, time: 0.0)
        var time = 0.0
        var settleUntil = 0.0
        let frame = 1.0 / 60
        while time < audioDuration {
            while let next = pending.first, next.wall <= time {
                if next.back {
                    // The app glides back; here it simply lands, and settles for a moment.
                    shown = next.position
                    motion.hold()
                    settleUntil = time + 1.5
                }
                motion.heard(position: next.position, limit: next.limit, at: next.wall)
                pending = pending.dropFirst()
            }
            shown = motion.step(from: shown, dt: frame, at: time)
            while truthIndex + 1 < truth.count, truth[truthIndex + 1].time <= time { truthIndex += 1 }
            // Compare only while the speaker is on script and moving: within 1.5 s of a
            // spoken script word, and not while a jump back is settling.
            let nextTruthTime = truthIndex + 1 < truth.count ? truth[truthIndex + 1].time : .infinity
            let speaking = time - truth[truthIndex].time < 1.5 || nextTruthTime - time < 1.5
            let inBackJump = truthBacks.contains { time >= $0 - 1.5 && time < $0 + 3.5 }
            if speaking, time > settleUntil, truthIndex > 0, !inBackJump {
                // Interpolate the true position between word ends.
                var actual = truth[truthIndex].position
                if nextTruthTime.isFinite, nextTruthTime - truth[truthIndex].time < 1.5,
                   truth[truthIndex + 1].position > actual {
                    let fraction = (time - truth[truthIndex].time) / (nextTruthTime - truth[truthIndex].time)
                    actual += (truth[truthIndex + 1].position - actual) * fraction
                }
                let error = shown - actual
                errors.append(error)
                if abs(error) > abs(worst.error) { worst = (error, time) }
            }
            time += frame
        }
        guard !errors.isEmpty else { return }
        let absolute = errors.map { abs($0) }.sorted()
        let mean = errors.reduce(0, +) / Double(errors.count)
        print("")
        print("reading line vs the word being spoken, while on script (\(errors.count) frames; + is ahead, − is behind;\nthe seconds around a jump back are left out):")
        print(String(format: "  mean %+.1f words · median |error| %.1f · 90th percentile %.1f · worst %+.1f words at %.1f s",
                     mean, absolute[absolute.count / 2], absolute[min(Int(Double(absolute.count) * 0.9), absolute.count - 1)],
                     worst.error, worst.time))
        print(String(format: "  speaking rate estimate at the end: %.1f words/s", motion.rate))
    }

    func summarise(audioDuration: Double, fast: Bool) {
        lock.lock()
        defer { lock.unlock() }
        print("")
        print("heard \(transcript.count) words: \(transcript.joined(separator: " "))")
        print("")
        let forward = events.filter { $0.moved > 0 }
        let back = events.filter { $0.moved < 0 }
        print("final cursor: \(aligner.cursor) of \(aligner.tokens.count) script tokens (\(aligner.isAtEnd ? "reached the end" : "did NOT reach the end"))")
        print("moves: \(forward.count) forward (largest \(forward.map(\.moved).max() ?? 0) tokens), \(back.count) back (\(back.map { String($0.moved) }.joined(separator: ", ")))")
        // Gaps between moves: how long the position sat still.
        var gaps: [Double] = []
        for (a, b) in zip(events, events.dropFirst()) { gaps.append(b.wall - a.wall) }
        if let longest = gaps.max(), !fast {
            let sorted = gaps.sorted()
            print(String(format: "time between moves: median %.2f s, 90th percentile %.2f s, longest %.2f s",
                         sorted[sorted.count / 2], sorted[min(Int(Double(sorted.count) * 0.9), sorted.count - 1)], longest))
        }
        if !fast {
            if let last = events.last {
                print(String(format: "last move at %.1f s of %.1f s of audio", last.wall, audioDuration))
            }
        }
    }
}
