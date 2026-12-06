import Foundation
import Testing
@testable import EyelineCore

private let bakery = """
**[Slide 1 — The starter]**

A sourdough starter is nothing more than flour and water left alone for a week. Wild
yeast moves in, the mixture begins to bubble, and after seven days it smells faintly of
green apples.

*[Hold up the jar]* Feed it every morning with equal parts flour and water, then wait
until it doubles in volume before you bake.

**[Slide 2 — Shaping]**

Shaping builds tension across the surface of the dough. Fold the edges into the centre,
turn the loaf over, and drag it gently towards you on an unfloured bench.

Now run `oven.preheat(max_temp=250)` and set `STEAM MODE` to on, because the crust needs
moisture during the first twenty minutes of the bake.

**[Screen: the oven camera]**

Watch the loaf rise through the glass. When the crust turns the colour of dark honey,
the bread is ready to come out and rest on a wire rack.
"""

/// Feeds words one at a time, as a recogniser's growing transcript would.
private struct Speaker {
    var aligner: ScriptAligner
    var transcript: [String] = []
    var updates: [ScriptAligner.Update] = []

    init(_ source: String = bakery) {
        aligner = ScriptAligner(document: ScriptParser.parse(source))
    }

    mutating func say(_ text: String) {
        for word in SpeechTokens.tokens(in: text) {
            transcript.append(word)
            if let update = aligner.hear(transcript) { updates.append(update) }
        }
    }

    /// The script word the cursor is waiting for.
    var next: String { aligner.cursor < aligner.tokens.count ? aligner.tokens[aligner.cursor].text : "<end>" }
    func index(of word: String, occurrence: Int = 0) -> Int {
        aligner.tokens.indices.filter { aligner.tokens[$0].text == word }[occurrence]
    }
}

@Suite struct SpeechTokenTests {
    @Test func normalisesCaseAndPunctuation() {
        #expect(SpeechTokens.tokens(in: "Hello, World! It's fine — really.") == ["hello", "world", "its", "fine", "really"])
    }

    @Test func splitsCodeIntoSpeakableParts() {
        #expect(SpeechTokens.tokens(in: "spark.sql.shuffle.partitions") == ["spark", "sql", "shuffle", "partitions"])
        #expect(SpeechTokens.tokens(in: "CLUSTER BY") == ["cluster", "by"])
        #expect(SpeechTokens.tokens(in: "max_temp=250") == ["max", "temp", "250"])
        #expect(SpeechTokens.tokens(in: "readStream") == ["read", "stream"])
        #expect(SpeechTokens.tokens(in: "utf8") == ["utf", "8"])
    }

    @Test func numbersMeetDigits() {
        #expect(SpeechTokens.tokens(in: "twenty minutes") == SpeechTokens.tokens(in: "20 minutes"))
        #expect(SpeechTokens.tokens(in: "Seven days") == ["7", "days"])
    }

    @Test func fuzzyMatching() {
        #expect(SpeechTokens.matches("partition", "partitions"))
        #expect(SpeechTokens.matches("jumped", "jump"))
        #expect(SpeechTokens.matches("sourdoh", "sourdough") == false)
        #expect(SpeechTokens.matches("mixure", "mixture"))
        #expect(SpeechTokens.matches("the", "then") == false)
        #expect(SpeechTokens.matches("cat", "car") == false)
        #expect(SpeechTokens.matches("flour", "floor"))
    }

    @Test func distinctiveTermsAreTheUnusualWords() {
        let terms = SpeechTokens.distinctiveTerms(in: ScriptParser.parse(bakery))
        #expect(terms.contains("oven.preheat(max_temp=250"))
        #expect(terms.contains("STEAM"))
        #expect(!terms.contains("starter"))
    }
}

@Suite struct ScriptAlignerTests {
    @Test func tokensSkipCuesAndDirections() {
        let aligner = ScriptAligner(document: ScriptParser.parse(bakery))
        let words = aligner.tokens.map(\.text)
        #expect(words.first == "a")
        #expect(!words.contains("slide"))
        #expect(!words.contains("jar"))          // stage direction
        #expect(!words.contains("camera"))       // screen cue
        #expect(words.contains("preheat"))
        #expect(aligner.tokens.first { $0.text == "preheat" }?.isCode == true)
        #expect(aligner.tokens.first { $0.text == "moisture" }?.isCode == false)
        // The first paragraph starts after the cue's own weight.
        #expect(aligner.tokens[0].position == 3)
        #expect(aligner.tokens[1].position == 4)
    }

    @Test func codeWordSharesOneWordUnit() {
        let aligner = ScriptAligner(document: ScriptParser.parse(bakery))
        let oven = aligner.tokens.first { $0.text == "oven" }!
        let temp = aligner.tokens.first { $0.text == "temp" }!
        #expect(temp.position > oven.position)
        #expect(temp.position - oven.position < 1)
    }

    @Test func exactReadingAdvancesWordByWord() {
        var speaker = Speaker()
        speaker.say("A sourdough starter is nothing more than flour and water left alone for a week.")
        #expect(speaker.next == "wild")
        #expect(speaker.updates.allSatisfy { $0.move == .forward })
        // Never more than a few words at a time when reading straight.
        #expect(speaker.updates.map(\.tokensMoved).max()! <= 4)
    }

    @Test func crossesCueAndStageDirection() {
        var speaker = Speaker()
        speaker.say("it smells faintly of green apples")
        #expect(speaker.aligner.cursor == 0 || speaker.next == "feed") // far from the start: may hold
        speaker = Speaker()
        speaker.aligner.anchor(at: speaker.aligner.tokens[speaker.index(of: "smells")].position)
        speaker.say("smells faintly of green apples. Feed it every morning with equal parts")
        #expect(speaker.next == "flour")
        speaker.say("flour and water, then wait until it doubles in volume before you bake. Shaping builds tension")
        #expect(speaker.next == "across")
        // The position jumped over the slide cue's weight.
        let shaping = speaker.aligner.tokens[speaker.index(of: "shaping")]
        let bake = speaker.aligner.tokens[speaker.index(of: "bake")]
        #expect(shaping.position - bake.end == 3)
    }

    @Test func skippedWordsAreTolerated() {
        var speaker = Speaker()
        // Drops "nothing more than" and "left".
        speaker.say("A sourdough starter is flour and water alone for a week")
        #expect(speaker.next == "wild")
    }

    @Test func misrecognisedWordsAreTolerated() {
        var speaker = Speaker()
        speaker.say("A sour dough start is nothing more than flower and water left a loan for a week. Wild east moves in")
        #expect(["in", "the"].contains(speaker.next))
        speaker.say("the mixture begins")
        #expect(speaker.next == "to")
    }

    @Test func offScriptHoldsThenReturns() {
        var speaker = Speaker()
        speaker.say("A sourdough starter is nothing more than flour and water left alone for a week.")
        let held = speaker.aligner.cursor
        speaker.say("""
            By the way, my grandmother kept hers in an old jam pot on the kitchen windowsill, and she \
            swore that talking to it every evening made a real difference, which I honestly doubt. \
            Anyway, where was I? Let me check the notes for a second before we carry on.
            """)
        #expect(speaker.aligner.cursor == held)
        #expect(speaker.aligner.unmatchedStreak > 20)
        speaker.say("Wild yeast moves in, the mixture begins to bubble")
        #expect(speaker.next == "and")
        #expect(speaker.aligner.unmatchedStreak == 0)
    }

    @Test func commonWordsNeverJumpAhead() {
        var speaker = Speaker()
        speaker.say("A sourdough starter is nothing")
        let held = speaker.aligner.cursor
        // Stop-words that all occur further down the script (the next word is "more").
        speaker.say("and the and it of the to the and it")
        #expect(speaker.aligner.cursor == held)
        // One content word that only appears far ahead is not enough either.
        speaker.say("honey")
        #expect(speaker.aligner.cursor == held)
        speaker.say("so um the crust")
        #expect(speaker.aligner.cursor == held)
    }

    @Test func skipAheadNeedsSeveralContentWords() {
        var speaker = Speaker()
        speaker.say("A sourdough starter is nothing more")
        // Jumps a sentence and a half ahead, within the window.
        speaker.say("after seven days it smells faintly of green apples")
        #expect(speaker.next == "feed")
        #expect(speaker.updates.last?.move == .forward)
    }

    @Test func repeatedSentenceMovesBack() {
        var speaker = Speaker()
        speaker.say("A sourdough starter is nothing more than flour and water left alone for a week. Wild yeast moves in, the mixture begins to bubble")
        #expect(speaker.next == "and")
        // Fluffed it: says the sentence again from its start.
        speaker.say("Wild yeast moves in")
        #expect(speaker.updates.filter { $0.move == .back }.count == 1)
        #expect(speaker.next == "the")
        speaker.say("the mixture begins to bubble, and after seven days")
        #expect(speaker.next == "it")
    }

    @Test func repeatingTheLastWordIsNotGoingBack() {
        var speaker = Speaker()
        speaker.say("A sourdough starter is nothing more than flour")
        let cursor = speaker.aligner.cursor
        speaker.say("flour flour")
        #expect(speaker.aligner.cursor == cursor)
        speaker.say("and water left")
        #expect(speaker.next == "alone")
    }

    @Test func codeTokensAreFollowed() {
        var speaker = Speaker()
        speaker.aligner.anchor(at: speaker.aligner.tokens[speaker.index(of: "now")].position)
        #expect(!speaker.aligner.upcomingIsCode)
        speaker.say("Now run")
        #expect(speaker.aligner.upcomingIsCode)
        speaker.say("oven dot preheat max temp equals two fifty and set steam mode to on because the crust")
        #expect(speaker.next == "needs")
    }

    @Test func revisedPartialResultsDoNotDerail() {
        var aligner = ScriptAligner(document: ScriptParser.parse(bakery))
        func tokens(_ text: String) -> [String] { SpeechTokens.tokens(in: text) }
        _ = aligner.hear(tokens("A sour"))
        _ = aligner.hear(tokens("A sour dose"))
        _ = aligner.hear(tokens("A sourdough starter"))
        _ = aligner.hear(tokens("A sourdough starter is nothing"))
        // The recogniser rewrites its guess, shorter than before.
        _ = aligner.hear(tokens("A sourdough starter"))
        _ = aligner.hear(tokens("A sourdough starter is nothing more than flower"))
        _ = aligner.hear(tokens("A sourdough starter is nothing more than flour and water left alone"))
        #expect(aligner.tokens[aligner.cursor].text == "for")
        // A finalised segment followed by a fresh volatile one.
        _ = aligner.hear(tokens("A sourdough starter is nothing more than flour and water left alone for a week") + tokens("while"))
        _ = aligner.hear(tokens("A sourdough starter is nothing more than flour and water left alone for a week") + tokens("wild yeast moves"))
        #expect(aligner.tokens[aligner.cursor].text == "in")
    }

    @Test func anchoringForgetsWhatWasHeard() {
        var speaker = Speaker()
        speaker.say("A sourdough starter is nothing more than flour and water")
        // The reader jumps to slide 2 by hand.
        let shaping = speaker.aligner.tokens[speaker.index(of: "shaping")].position
        speaker.aligner.anchor(at: shaping)
        #expect(speaker.next == "shaping")
        #expect(speaker.aligner.unmatchedStreak == 0)
        // Nothing heard before the jump may pull the cursor back to the first paragraph.
        speaker.say("so")
        #expect(speaker.next == "shaping")
        speaker.say("shaping builds tension across the surface")
        #expect(speaker.next == "of")
    }

    @Test func anchorInsideABlockPicksTheNextWord() {
        var aligner = ScriptAligner(document: ScriptParser.parse(bakery))
        aligner.anchor(at: 5.5)
        #expect(aligner.tokens[aligner.cursor].position == 5)
        aligner.anchor(at: 10_000)
        #expect(aligner.isAtEnd)
        #expect(aligner.hear(["anything"]) == nil)
    }

    @Test func readsToTheEnd() {
        var speaker = Speaker()
        speaker.aligner.anchor(at: speaker.aligner.tokens[speaker.index(of: "watch")].position)
        speaker.say("Watch the loaf rise through the glass. When the crust turns the colour of dark honey, the bread is ready to come out and rest on a wire rack.")
        #expect(speaker.aligner.isAtEnd)
        #expect(speaker.aligner.position == speaker.aligner.tokens.last!.end)
    }
}

@Suite struct VoiceActivityTests {
    @Test func speechAboveTheFloorIsDetected() {
        var detector = VoiceActivityDetector(margin: 12)
        for _ in 0..<50 { detector.process(level: -55, duration: 0.02) }
        #expect(!detector.isSpeech)
        #expect(abs(detector.noiseFloor - -55) < 3)
        for _ in 0..<10 { detector.process(level: -25, duration: 0.02) }
        #expect(detector.isSpeech)
    }

    @Test func hangoverBridgesGapsBetweenWords() {
        var detector = VoiceActivityDetector(margin: 12)
        for _ in 0..<50 { detector.process(level: -55, duration: 0.02) }
        for _ in 0..<10 { detector.process(level: -25, duration: 0.02) }
        for _ in 0..<10 { detector.process(level: -55, duration: 0.02) }   // 0.2 s gap
        #expect(detector.isSpeech)
        for _ in 0..<20 { detector.process(level: -55, duration: 0.02) }   // 0.6 s of quiet
        #expect(!detector.isSpeech)
    }

    @Test func floorFollowsANoisierRoomButNotSpeech() {
        var detector = VoiceActivityDetector(margin: 12)
        for _ in 0..<50 { detector.process(level: -60, duration: 0.02) }
        // Ten seconds of speech must not become the floor.
        for _ in 0..<500 { detector.process(level: -22, duration: 0.02) }
        #expect(detector.isSpeech)
        #expect(detector.noiseFloor < -40)
        // A quieter room is adopted at once.
        for _ in 0..<50 { detector.process(level: -70, duration: 0.02) }
        #expect(detector.noiseFloor < -65)
    }
}

@Suite struct VoiceMotionTests {
    /// Runs the spring at 60 Hz while reports arrive in batches; returns the position
    /// sampled every frame.
    private func simulate(reports: [(time: Double, position: Double)], until end: Double,
                          motion: inout VoiceMotion) -> [Double] {
        var position = 0.0
        var samples: [Double] = []
        var pending = reports[...]
        var time = 0.0
        while time < end {
            while let next = pending.first, next.time <= time {
                motion.heard(position: next.position, at: next.time)
                pending = pending.dropFirst()
            }
            position = motion.step(from: position, dt: 1.0 / 60, at: time)
            samples.append(position)
            time += 1.0 / 60
        }
        return samples
    }

    @Test func neverRunsPastTheEndOfTheParagraph() {
        // Fast, steady speech up to position 20, where the paragraph ends at 21.
        var motion = VoiceMotion(wordsPerMinute: 150)
        var position = 0.0
        var time = 0.0
        var next = 1.0
        while time < 12 {
            if time >= next, next <= 8 {
                motion.heard(position: next * 2.5, limit: 21, at: next)
                next += 1
            }
            position = motion.step(from: position, dt: 1.0 / 60, at: time)
            time += 1.0 / 60
        }
        // The speaker went quiet after 20: the line settles inside the paragraph.
        #expect(position >= 19.5)
        #expect(position <= 21.0001)
    }

    @Test func batchesBecomeSteadyMotion() {
        // 2.5 words a second, reported once a second in batches.
        let reports = (1...12).map { (time: Double($0), position: Double($0) * 2.5) }
        var motion = VoiceMotion(wordsPerMinute: 150)
        let samples = simulate(reports: reports, until: 12, motion: &motion)
        let steps = zip(samples.dropFirst(), samples).map { $0 - $1 }
        #expect(steps.allSatisfy { $0 >= 0 })                    // never backwards
        #expect(steps.max()! <= motion.maximumRate / 60 + 1e-9)  // speed cap
        // Once settled (after 4 s), the speed stays near the speaking rate: no stop-go.
        let settled = steps[(4 * 60)...].map { $0 * 60 }
        #expect(settled.min()! > 1.2)
        #expect(settled.max()! < 4.5)
        #expect(abs(motion.rate - 2.5) < 0.3)
        // And the line sits at or a little ahead of the last confirmed word.
        let ahead = samples[11 * 60 + 30] - 11 * 2.5
        #expect(ahead > 0.5 && ahead < 5)
    }

    @Test func stopsSoonAfterReportsStop() {
        let reports = (1...5).map { (time: Double($0), position: Double($0) * 2.5) }
        var motion = VoiceMotion(wordsPerMinute: 150)
        let samples = simulate(reports: reports, until: 12, motion: &motion)
        // Reports end at 5 s; by 8 s the text has come to rest, not far past the last word.
        #expect(samples[11 * 60] - samples[8 * 60] < 0.05)
        #expect(samples.last! - 12.5 < 6.5)
    }

    @Test func holdStopsAndNeverMovesBack() {
        var motion = VoiceMotion()
        motion.heard(position: 10, at: 0)
        var position = 30.0   // already ahead of the target
        position = motion.step(from: position, dt: 0.1, at: 0.1)
        #expect(position == 30)
        motion.hold()
        #expect(motion.target(at: 1) == nil)
        #expect(motion.step(from: 30, dt: 0.1, at: 1) == 30)
    }
}
