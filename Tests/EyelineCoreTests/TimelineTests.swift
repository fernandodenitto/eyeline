import Foundation
import Testing
@testable import EyelineCore

@Suite struct PacingTests {
    @Test func advanceIsWordsPerMinute() {
        #expect(Pacing.advance(0, by: 60, wpm: 140) == 140)
        #expect(Pacing.advance(10, by: 0.5, wpm: 120) == 11)
        #expect(Pacing.advance(10, by: -3, wpm: 120) == 10)
    }

    @Test func manySmallFramesEqualOneBigStep() {
        var position = 0.0
        for _ in 0..<(120 * 30) { position = Pacing.advance(position, by: 1.0 / 120, wpm: 150) }
        #expect(abs(position - 75) < 1e-6)
    }

    @Test func remainingTime() {
        #expect(Pacing.seconds(forWeight: 700, wpm: 140) == 300)
        #expect(Pacing.seconds(forWeight: -1, wpm: 140) == 0)
        #expect(Pacing.seconds(forWeight: 10, wpm: 0) == .infinity)
        #expect(Pacing.wpm(toRead: 600, in: 240) == 150)
        #expect(Pacing.wpm(toRead: 600, in: 0) == nil)
        #expect(Pacing.clampWPM(5) == Pacing.minimumWPM)
        #expect(Pacing.clampWPM(9999) == Pacing.maximumWPM)
    }
}

@Suite struct LayoutTimelineTests {
    // Three blocks: a 40-word paragraph 200 pt tall, a cue 50 pt tall, a 10-word line 100 pt tall.
    let timeline = LayoutTimeline(heights: [200, 50, 100], weights: [40, 3, 10])

    @Test func totals() {
        #expect(timeline.contentHeight == 350)
        #expect(timeline.totalWeight == 53)
        #expect(timeline.tops == [0, 200, 250])
        #expect(timeline.starts == [0, 40, 43])
    }

    @Test func positionToOffset() {
        #expect(timeline.offset(for: 0) == 0)
        #expect(timeline.offset(for: 20) == 100)
        #expect(timeline.offset(for: 40) == 200)
        #expect(timeline.offset(for: 41.5) == 225)
        #expect(timeline.offset(for: 48) == 300)
        #expect(timeline.offset(for: 53) == 350)
        #expect(timeline.offset(for: -4) == 0)
        #expect(timeline.offset(for: 400) == 350)
    }

    @Test func offsetToPositionRoundTrips() {
        for position in stride(from: 0.0, through: 53.0, by: 0.37) {
            let back = timeline.position(forOffset: timeline.offset(for: position))
            #expect(abs(back - position) < 1e-9)
        }
        #expect(timeline.position(forOffset: -10) == 0)
        #expect(timeline.position(forOffset: 9999) == 53)
    }

    @Test func mappingIsMonotonic() {
        var previous = -1.0
        for position in stride(from: 0.0, through: 53.0, by: 0.05) {
            let offset = timeline.offset(for: position)
            #expect(offset >= previous)
            previous = offset
        }
    }

    @Test func velocityFollowsLayoutDensity() {
        // 200 pt for 40 words = 5 pt per word; at 120 wpm that is 2 words/s = 10 pt/s.
        #expect(timeline.velocity(at: 10, wpm: 120) == 10)
        // 100 pt for 10 words = 10 pt per word → 20 pt/s: taller text moves faster, same words/s.
        #expect(timeline.velocity(at: 45, wpm: 120) == 20)
    }

    @Test func readingTimeIsIndependentOfLayout() {
        // The same script in a narrow column (twice as tall) takes exactly as long.
        let narrow = LayoutTimeline(heights: [400, 60, 200], weights: [40, 3, 10])
        var position = 0.0
        var seconds = 0.0
        let frame = 1.0 / 60
        while position < narrow.totalWeight {
            position = Pacing.advance(position, by: frame, wpm: 140)
            seconds += frame
        }
        #expect(abs(seconds - Pacing.seconds(forWeight: timeline.totalWeight, wpm: 140)) < 0.02)
        #expect(abs(narrow.offset(for: 20) - 2 * timeline.offset(for: 20)) < 1e-9)
    }

    @Test func emptyAndDegenerate() {
        #expect(LayoutTimeline.empty.offset(for: 5) == 0)
        #expect(LayoutTimeline.empty.position(forOffset: 5) == 0)
        #expect(LayoutTimeline.empty.blockIndex(atOffset: 0) == nil)
        let flat = LayoutTimeline(heights: [0, 10], weights: [2, 2])
        #expect(flat.offset(for: 1) == 0)
        #expect(flat.offset(for: 3) == 5)
        #expect(timeline.blockIndex(atOffset: 210) == 1)
    }
}

@Suite struct PositionRemapperTests {
    let original = ScriptParser.parse("""
    **[Slide 1]**

    Alpha beta gamma delta epsilon zeta eta theta.

    **[Slide 2]**

    One two three four five six seven eight nine ten.

    Closing words here.
    """)

    @Test func unchangedDocumentKeepsPosition() {
        let position = original.starts[3] + 4
        #expect(PositionRemapper.remap(position, from: original, to: original) == position)
    }

    @Test func insertingTextAboveKeepsTheSameSentence() {
        let edited = ScriptParser.parse("""
        **[Slide 1]**

        A brand new opening paragraph that was not there before.

        Alpha beta gamma delta epsilon zeta eta theta.

        **[Slide 2]**

        One two three four five six seven eight nine ten.

        Closing words here.
        """)
        let position = original.starts[3] + 5
        let remapped = PositionRemapper.remap(position, from: original, to: edited)
        #expect(remapped == edited.starts[4] + 5)
    }

    @Test func editedCurrentParagraphResumesAfterLastIntactBlock() {
        let edited = ScriptParser.parse("""
        **[Slide 1]**

        Alpha beta gamma delta epsilon zeta eta theta.

        **[Slide 2]**

        One two three four five, rewritten entirely.

        Closing words here.
        """)
        let remapped = PositionRemapper.remap(original.starts[3] + 5, from: original, to: edited)
        #expect(remapped == edited.starts[3])
    }

    @Test func totallyDifferentDocumentKeepsRelativeProgress() {
        let other = ScriptParser.parse("Completely different text.\n\nNothing in common at all, really.")
        let remapped = PositionRemapper.remap(original.totalWeight / 2, from: original, to: other)
        #expect(abs(remapped - other.totalWeight / 2) < 1e-9)
        #expect(PositionRemapper.remap(5, from: original, to: .empty) == 0)
        #expect(PositionRemapper.remap(original.totalWeight, from: original, to: other) == other.totalWeight)
    }
}

@Suite struct LibraryTests {
    @Test func prefixesAndTitles() {
        #expect(LibraryScanner.numericPrefix("05-data-ingestion") == 5)
        #expect(LibraryScanner.numericPrefix("S3_intro") == 3)
        #expect(LibraryScanner.numericPrefix("lessons") == nil)
        #expect(LibraryScanner.numericPrefix("2024plans") == nil)
        #expect(LibraryScanner.humanize("05-data-ingestion") == "Data ingestion")
        #expect(LibraryScanner.humanize("notes") == "Notes")
    }

    @Test func scansGroupsAndOrders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("eyeline-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        func write(_ path: String, _ text: String) throws {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        try write("sections/10-late/lessons/01-z/notes.md", "---\ntitle: Late one\nsection: S10 — Late\nduration: ~3 min\n---\nHi")
        try write("sections/02-early/lessons/02-b/notes.md", "---\ntitle: \"Second: b\"\n---\nHi")
        try write("sections/02-early/lessons/01-a/notes.md", "No frontmatter here")
        try write("sections/02-early/lessons/10-j/notes.md", "---\ntitle: Tenth\n---\n")
        try write("sections/02-early/lessons/01-a/slides-brief.md", "not a script")
        try write("README.md", "readme")
        try write(".hidden/notes.md", "hidden")
        try write("node_modules/pkg/notes.md", "dependency")

        let sections = LibraryScanner.scan(root: root)
        #expect(sections.map(\.number) == [2, 10])
        #expect(sections[0].title == "Early")
        #expect(sections[1].title == "S10 — Late")
        #expect(sections[0].items.map(\.title) == ["A", "Second: b", "Tenth"])
        #expect(sections[0].items.map(\.numberLabel) == ["2.1", "2.2", "2.10"])
        #expect(sections[1].items[0].duration == "~3 min")

        let everything = LibraryScanner.scan(root: root, includeAllMarkdown: true)
        #expect(everything.flatMap(\.items).count == 6)
        #expect(everything.flatMap(\.items).contains { $0.title == "README" })
    }
}
