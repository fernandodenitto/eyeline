import Foundation

/// Follows a speaker through a known script.
///
/// Feed it the words a speech recogniser has heard so far (`hear`). It looks for the most
/// recent few of them, in order, in a window of the script around the place it believes
/// the speaker is, and moves only when the evidence is good:
///
/// - reading on: the latest words sit right at the cursor, so it advances with them;
/// - a skipped or misheard word: the chain of matches simply has a gap;
/// - off-script talk: nothing lines up, so the position holds;
/// - a repeated sentence: the latest words line up just *behind* the cursor, so it goes back;
/// - one common word never moves it far: far moves need several content words in order.
///
/// Cues and stage directions are not in the token list at all, so they are stepped over.
public struct ScriptAligner: Sendable {
    public struct Token: Sendable, Equatable {
        public let text: String
        /// Where this word starts, in the document's word units.
        public let position: Double
        /// Where the word after it starts.
        public let end: Double
        public let isCode: Bool
        /// Where this word's paragraph (block) ends.
        public let blockEnd: Double
        let weight: Double
    }

    public enum Move: Sendable, Equatable {
        /// The speaker read on to here.
        case forward
        /// The speaker went back and is repeating from here.
        case back
    }

    public struct Update: Sendable, Equatable {
        public let move: Move
        /// Document position just after the last word matched.
        public let position: Double
        /// How many script words the cursor moved (negative when going back).
        public let tokensMoved: Int
        /// End of the paragraph the last matched word is in. The reading line should not
        /// run on past it until words of the next paragraph are heard.
        public let limit: Double
    }

    public struct Tuning: Sendable {
        /// How many of the latest recognised words are lined up against the script.
        public var tailLength = 10
        /// Script words searched ahead of the cursor.
        public var lookAhead = 60
        /// Script words searched behind the cursor, for a repeated sentence.
        public var lookBehind = 45
        /// Evidence needed to move within the next few words.
        public var nearEvidence = 0.75
        /// Evidence needed to skip up to `midDistance` words ahead.
        public var midEvidence = 2.0
        /// Evidence needed to jump further ahead, or back.
        public var farEvidence = 3.0
        public var nearDistance = 4
        public var midDistance = 15
        /// A move back by fewer words than this is ignored as jitter.
        public var minimumBackStep = 4
        public init() {}
    }

    public let tokens: [Token]
    public var tuning = Tuning()

    /// Index of the next script token the speaker is expected to say.
    public private(set) var cursor = 0
    /// Recognised words heard since the last anchor that fitted nowhere. Reset on a match.
    public private(set) var unmatchedStreak = 0
    /// How many recognised words had been heard when the position was last anchored by
    /// hand; words before that are never used as evidence.
    private var ignoredPrefix = 0
    private var heardCount = 0
    /// Index of the last heard word that was used to move the cursor.
    private var lastMatchedHeardIndex = -1

    public init(document: ScriptDocument) {
        tokens = ScriptAligner.tokens(of: document)
    }

    /// Document position of the cursor: the start of the next expected word.
    public var position: Double {
        cursor < tokens.count ? tokens[cursor].position : (tokens.last?.end ?? 0)
    }

    public var isAtEnd: Bool { cursor >= tokens.count }

    /// Whether the words coming up are mostly code, which recognisers transcribe badly.
    public var upcomingIsCode: Bool {
        let upcoming = tokens[min(cursor, tokens.count)..<min(cursor + 4, tokens.count)]
        guard !upcoming.isEmpty else { return false }
        return upcoming.filter(\.isCode).count * 4 >= upcoming.count * 3
    }

    /// The reader, a hotkey or an agent moved the position: start again from there and
    /// forget what was heard before.
    public mutating func anchor(at position: Double) {
        cursor = tokens.firstIndex { $0.end > position + 1e-6 } ?? tokens.count
        ignoredPrefix = heardCount
        lastMatchedHeardIndex = heardCount - 1
        unmatchedStreak = 0
    }

    /// Give the aligner everything recognised since listening started: finalised words
    /// followed by the current, still-changing guess. Call it again whenever the guess is
    /// revised; a revision simply replaces the words it changed.
    ///
    /// Only words not yet used count as evidence. A word that already moved the cursor is
    /// spent, so a long matched history can never carry one stray "the" forward.
    public mutating func hear(_ transcript: [String]) -> Update? {
        heardCount = transcript.count
        // A revision can shrink the transcript below what was already consumed.
        lastMatchedHeardIndex = min(lastMatchedHeardIndex, transcript.count - 1)
        ignoredPrefix = min(ignoredPrefix, transcript.count)

        let freshStart = max(lastMatchedHeardIndex + 1, ignoredPrefix, transcript.count - tuning.tailLength)
        unmatchedStreak = transcript.count - max(lastMatchedHeardIndex + 1, ignoredPrefix)
        guard freshStart < transcript.count, !tokens.isEmpty else { return nil }
        let fresh = Array(transcript[freshStart...])

        let low = max(cursor - tuning.lookBehind, 0)
        let high = min(cursor + tuning.lookAhead, tokens.count)
        guard low < high,
              let best = bestChain(tail: fresh, tailOffset: freshStart, low: low, high: high)
        else { return nil }

        let newCursor = best.scriptEnd + 1
        let moved = newCursor - cursor
        let needed: Double
        if moved > 0 {
            // The very next words, said in order with nothing skipped, need no further
            // proof, even when they are all common ones ("of the").
            let readsStraightOn = best.scriptStart == cursor && best.matches == moved
            needed = readsStraightOn ? 0
                : moved <= tuning.nearDistance ? tuning.nearEvidence
                : moved <= tuning.midDistance ? tuning.midEvidence : tuning.farEvidence
            if moved > tuning.midDistance, best.matches < 3 { return nil }
        } else {
            // Saying the last word or two again is not "going back".
            guard -moved >= tuning.minimumBackStep, best.matches >= 3 else { return nil }
            needed = tuning.farEvidence
        }
        guard best.evidence >= needed else { return nil }

        cursor = newCursor
        lastMatchedHeardIndex = best.heardEnd
        unmatchedStreak = transcript.count - 1 - best.heardEnd
        // `position` is the start of the next expected word, which may lie beyond a cue;
        // the line itself only goes to the end of the word just said.
        let reached = tokens[cursor - 1]
        return Update(move: moved > 0 ? .forward : .back, position: reached.end,
                      tokensMoved: moved, limit: reached.blockEnd)
    }

    // MARK: Matching

    private struct Chain {
        var evidence: Double
        var matches: Int
        var scriptStart: Int
        var scriptEnd: Int
        var heardStart: Int
        var heardEnd: Int
    }

    /// The best in-order run of matches between the tail and the window that ends on one
    /// of the two latest heard words. Skips of a few words on either side are allowed.
    private func bestChain(tail: [String], tailOffset: Int, low: Int, high: Int) -> Chain? {
        let n = tail.count, width = high - low
        // best[i][j]: the strongest chain whose last link is tail[i] ↔ tokens[low + j].
        var evidence = [[Double]](repeating: [Double](repeating: -1, count: width), count: n)
        var count = [[Int]](repeating: [Int](repeating: 0, count: width), count: n)
        var start = [[Int]](repeating: [Int](repeating: 0, count: width), count: n)
        var scriptStart = [[Int]](repeating: [Int](repeating: 0, count: width), count: n)
        let maxHeardGap = 3, maxScriptGap = 4

        for i in 0..<n {
            for j in 0..<width where SpeechTokens.matches(tail[i], tokens[low + j].text) {
                let own = tokens[low + j].weight
                var bestEvidence = own, bestCount = 1, bestStart = i, bestScriptStart = j
                for pi in max(i - maxHeardGap - 1, 0)..<i {
                    for pj in max(j - maxScriptGap - 1, 0)..<j where evidence[pi][pj] >= 0 {
                        let skipped = (i - pi - 1) + (j - pj - 1)
                        let candidate = evidence[pi][pj] + own - 0.1 * Double(skipped)
                        if candidate > bestEvidence {
                            bestEvidence = candidate
                            bestCount = count[pi][pj] + 1
                            bestStart = start[pi][pj]
                            bestScriptStart = scriptStart[pi][pj]
                        }
                    }
                }
                evidence[i][j] = bestEvidence
                count[i][j] = bestCount
                start[i][j] = bestStart
                scriptStart[i][j] = bestScriptStart
            }
        }

        var best: Chain?
        var bestScore = -Double.infinity
        for i in max(n - 2, 0)..<n {
            for j in 0..<width where evidence[i][j] >= 0 {
                let scriptIndex = low + j
                let distance = abs(scriptIndex + 1 - cursor)
                // Between equally good chains, the one nearest the cursor wins, and one
                // ending on the very latest word beats one ending a word earlier.
                let score = evidence[i][j] - 0.02 * Double(distance) - (i == n - 1 ? 0 : 0.3)
                if score > bestScore {
                    bestScore = score
                    best = Chain(evidence: evidence[i][j], matches: count[i][j],
                                 scriptStart: low + scriptStart[i][j], scriptEnd: scriptIndex,
                                 heardStart: tailOffset + start[i][j], heardEnd: tailOffset + i)
                }
            }
        }
        return best
    }

    // MARK: Script tokens

    /// The spoken words of the document, each with its place in word units.
    static func tokens(of document: ScriptDocument) -> [Token] {
        var result: [Token] = []
        for (index, block) in document.blocks.enumerated() where block.wordCount > 0 && !block.isCue {
            let words = spokenWords(of: block)
            guard !words.isEmpty else { continue }
            let start = document.starts[index]
            // One whitespace-separated word is one word unit; keep to the block's own
            // count if the two ever disagree.
            let scale = Double(block.wordCount) / Double(words.count)
            for (wordIndex, word) in words.enumerated() {
                let parts = SpeechTokens.tokens(in: word.text)
                guard !parts.isEmpty else { continue }
                let wordStart = start + Double(wordIndex) * scale
                let step = scale / Double(parts.count)
                for (partIndex, part) in parts.enumerated() {
                    result.append(Token(
                        text: part,
                        position: wordStart + Double(partIndex) * step,
                        end: wordStart + Double(partIndex + 1) * step,
                        isCode: word.isCode,
                        blockEnd: start + block.weight,
                        weight: SpeechTokens.weight(of: part)))
                }
            }
        }
        return result
    }

    private static func spokenWords(of block: Block) -> [(text: String, isCode: Bool)] {
        let runs: [InlineRun]
        switch block.kind {
        case .paragraph(let r), .quote(let r), .heading(_, let r), .listItem(_, let r):
            runs = r
        case .tableRow(let cells, _):
            runs = cells.flatMap { $0 + [InlineRun(" ")] }
        case .code(let text, _):
            runs = [InlineRun(text, .code)]
        case .cue:
            return []
        }
        var words: [(text: String, isCode: Bool)] = []
        var current = ""
        var currentIsCode = false
        var hasWordCharacter = false
        func flush() {
            if hasWordCharacter { words.append((current, currentIsCode)) }
            current = ""
            currentIsCode = false
            hasWordCharacter = false
        }
        for run in runs {
            if run.style.contains(.direction) {
                flush()
                continue
            }
            for scalar in run.text.unicodeScalars {
                if scalar.properties.isWhitespace {
                    flush()
                } else {
                    current.unicodeScalars.append(scalar)
                    if run.style.contains(.code) { currentIsCode = true }
                    if scalar.properties.isAlphabetic || scalar.properties.numericType != nil {
                        hasWordCharacter = true
                    }
                }
            }
        }
        flush()
        return words
    }
}

/// Tells speech from silence by loudness alone, against a noise floor it keeps learning.
public struct VoiceActivityDetector: Sendable {
    /// Decibels above the noise floor that count as speech.
    public var margin: Double
    /// Speech is reported for this long after the level last crossed the threshold, so the
    /// gaps between words do not read as silence.
    public var hangover = 0.35

    public private(set) var noiseFloor = -60.0
    public private(set) var isSpeech = false
    private var sinceLoud = Double.infinity
    private var primed = false

    public init(margin: Double = 12) {
        self.margin = margin
    }

    /// Feed one level reading in dBFS covering `duration` seconds.
    @discardableResult
    public mutating func process(level: Double, duration: Double) -> Bool {
        let level = max(level, -100)
        if !primed {
            noiseFloor = min(level, -30)
            primed = true
        }
        // The floor drops quickly to a new quiet, and creeps up slowly so that speech
        // itself never becomes "the noise".
        if level < noiseFloor {
            noiseFloor += (level - noiseFloor) * min(duration * 8, 1)
        } else {
            noiseFloor += min(level - noiseFloor, 30) * min(duration * 0.05, 1)
        }
        noiseFloor = min(max(noiseFloor, -90), -20)

        if level > noiseFloor + margin {
            sinceLoud = 0
        } else {
            sinceLoud += duration
        }
        isSpeech = sinceLoud <= hangover
        return isSpeech
    }
}

/// Turns the aligner's bursts ("four more words, once a second") into steady motion.
///
/// A recogniser reports words in batches, so the matched position moves in steps. This
/// keeps an estimate of how fast the speaker is going, lets the target run on at that
/// rate between reports (for a short while only), and moves the displayed position
/// towards the target with a critically damped spring: no jerk on each batch, no
/// overshoot, a capped speed, and never backwards on its own.
public struct VoiceMotion: Sendable {
    /// How far ahead of the last confirmed word the reading line aims, in seconds of
    /// speech: it covers the recogniser's delay, so the line sits on the word being said.
    public var leadSeconds = 0.6
    /// The target stops running on this long after the last report: silence, or off-script.
    public var coastSeconds = 1.2
    /// Spring stiffness (rad/s). Higher follows faster and shows the batches more.
    public var stiffness = 5.0
    /// Fastest the text may move, in words per second.
    public var maximumRate = 7.0

    /// Words per second the speaker is estimated to be saying.
    public private(set) var rate: Double
    public private(set) var velocity = 0.0
    private var track: (position: Double, time: Double)?
    private var rateReference: (position: Double, time: Double)?
    private var limit = Double.infinity

    public init(wordsPerMinute: Double = 150) {
        rate = min(max(wordsPerMinute / 60, 1), 4.5)
    }

    /// The aligner confirmed the speaker reached `position` (word units) at `time`.
    public mutating func heard(position: Double, limit: Double = .infinity, at time: Double) {
        self.limit = max(limit, position)
        // Words arrive in batches a moment apart; measure the rate batch to batch, not
        // between two words of the same batch.
        if let reference = rateReference {
            let elapsed = time - reference.time, words = position - reference.position
            if elapsed > 3 || words <= 0 {
                rateReference = (position, time)
            } else if elapsed > 0.4 {
                rate = 0.65 * rate + 0.35 * min(max(words / elapsed, 0.8), 4.5)
                rateReference = (position, time)
            }
        } else {
            rateReference = (position, time)
        }
        track = (position, time)
    }

    /// Stop aiming anywhere: the position was moved by hand, or playback (re)started.
    public mutating func hold() {
        track = nil
        rateReference = nil
        velocity = 0
    }

    public var isTracking: Bool { track != nil }

    /// Where the reading line should be heading at `time`, if anywhere.
    public func target(at time: Double) -> Double? {
        guard let track else { return nil }
        let coast = min(max(time - track.time, 0), coastSeconds)
        return min(track.position + rate * (leadSeconds + coast), limit)
    }

    /// Moves `current` towards the target over `dt` seconds and returns the new position.
    public mutating func step(from current: Double, dt: Double, at time: Double) -> Double {
        guard dt > 0 else { return current }
        let goal = max(target(at: time) ?? current, current)
        let acceleration = stiffness * stiffness * (goal - current) - 2 * stiffness * velocity
        velocity = min(max(velocity + acceleration * dt, 0), maximumRate)
        return min(current + velocity * dt, max(goal, current))
    }
}
