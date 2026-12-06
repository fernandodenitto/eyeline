import Foundation
import Testing
@testable import EyelineCore

@Suite struct InlineParserTests {
    @Test func plainText() {
        #expect(InlineParser.parse("just words") == [InlineRun("just words")])
    }

    @Test func boldItalicCode() {
        let runs = InlineParser.parse("a **b** *c* `d`")
        #expect(runs == [
            InlineRun("a "), InlineRun("b", .bold), InlineRun(" "), InlineRun("c", .italic),
            InlineRun(" "), InlineRun("d", .code),
        ])
    }

    @Test func codeInsideBold() {
        let runs = InlineParser.parse("**run `COPY INTO` twice**")
        #expect(runs == [
            InlineRun("run ", .bold), InlineRun("COPY INTO", [.bold, .code]), InlineRun(" twice", .bold),
        ])
    }

    @Test func asteriskInsideCodeIsLiteral() {
        let runs = InlineParser.parse("say *use `SELECT *` rarely* please")
        #expect(runs.map(\.text).joined() == "say use SELECT * rarely please")
        #expect(runs.contains(InlineRun("SELECT *", [.italic, .code])))
    }

    @Test func loneAsteriskAndUnderscoresStayLiteral() {
        #expect(InlineParser.parse("2 * 3 and snake_case_name") == [InlineRun("2 * 3 and snake_case_name")])
    }

    @Test func boldContainingItalic() {
        let runs = InlineParser.parse("**bold *both***")
        #expect(runs == [InlineRun("bold ", .bold), InlineRun("both", [.bold, .italic])])
    }

    @Test func italicContainingBold() {
        let runs = InlineParser.parse("*a **b** c*")
        #expect(runs == [InlineRun("a ", .italic), InlineRun("b", [.bold, .italic]), InlineRun(" c", .italic)])
    }

    @Test func inlineStageDirection() {
        let runs = InlineParser.parse("*[Screen: the `orders` table]* Look here.")
        #expect(runs.first == InlineRun("Screen: the ", .direction))
        #expect(runs[1] == InlineRun("orders", [.direction, .code]))
        #expect(runs.last == InlineRun(" Look here."))
        #expect(WordCounter.count(runs) == 2)
    }

    @Test func linksKeepTheirText() {
        #expect(InlineParser.parse("see [the docs](https://example.com/a_b) now").map(\.text).joined() == "see the docs now")
        #expect(InlineParser.parse("an [aside] stays") == [InlineRun("an [aside] stays")])
    }

    @Test func wordCountIgnoresPunctuationTokens() {
        #expect(WordCounter.count("one — two · three!") == 3)
        #expect(WordCounter.count("   ") == 0)
        #expect(WordCounter.count("it's 42 `x=1`") == 3)
    }
}

@Suite struct ScriptParserTests {
    let document = ScriptParser.parse(Fixtures.lesson)

    @Test func frontmatter() {
        #expect(document.metadata.title == "Sourdough: the first loaf")
        #expect(document.metadata.section == "S2 — Bread basics")
        #expect(document.metadata.duration == "~6 min")
        #expect(document.metadata.targetSeconds == 360)
        #expect(document.metadata["exam-domains"] == "none")
    }

    @Test func frontmatterNeverReachesTheScript() {
        let all = document.blocks.map(\.plainText).joined(separator: "\n")
        #expect(!all.contains("Bread basics"))
        #expect(!all.contains("slides-brief"))
        #expect(!all.contains("Teaching script"))
    }

    @Test func paragraphsAreReflowed() {
        guard case .paragraph(let runs) = document.blocks[1].kind else {
            Issue.record("expected a paragraph, got \(document.blocks[1].kind)")
            return
        }
        let text = runs.map(\.text).joined()
        #expect(!text.contains("\n"))
        #expect(text.hasPrefix("Welcome back. Today we bake one loaf, start to finish, and I promise it is easier than"))
        #expect(text.hasSuffix("that is the whole ingredient list."))
        #expect(runs.contains(InlineRun("time", .bold)))
    }

    @Test func cues() {
        let cues = document.cueIndices.compactMap { document.blocks[$0].cue }
        #expect(cues.count == 5)
        #expect(cues[0] == Cue(kind: .slide, raw: "Slide 1 — Title", slideLabel: "1", title: "Title"))
        #expect(cues[1] == Cue(kind: .slide, raw: "Slide 2", slideLabel: "2", title: ""))
        #expect(cues[2].slideLabel == "3–4")
        #expect(cues[2].title == "shaping, then the oven")
        #expect(cues[2].summary == "Slides 3–4 — shaping, then the oven")
        #expect(cues[3].kind == .screen)
        #expect(cues[3].title == "The oven camera")
        #expect(cues[4].kind == .other)
        #expect(document.blocks.filter(\.isCue).allSatisfy { $0.wordCount == 0 })
    }

    @Test func cueFollowedBySpeechOnTheSameLine() {
        let last = document.blocks.last!
        #expect(last.plainText == "That is the loaf. Next time: why yours came out flat.")
        #expect(document.blocks[document.blocks.count - 2].cue?.title == "Closing")
    }

    @Test func cueClassification() {
        #expect(ScriptParser.cue(from: "Hands-on walkthrough").kind == .screen)
        #expect(ScriptParser.cue(from: "Back to the notebook").kind == .screen)
        #expect(ScriptParser.cue(from: "Where this goes").kind == .other)
        let mixed = ScriptParser.cue(from: "Slide 1 — then screen: this lesson's notebook")
        #expect(mixed.kind == .slide)
        #expect(mixed.title == "then screen: this lesson's notebook")
        #expect(ScriptParser.cue(from: "Slides 2-3").slideLabel == "2–3")
    }

    @Test func stageDirectionIsNotCounted() {
        let block = document.blocks.first { $0.plainText.hasPrefix("Walkthrough") }!
        guard case .paragraph(let runs) = block.kind else { Issue.record("not a paragraph"); return }
        #expect(runs[0] == InlineRun("Walkthrough", .direction))
        #expect(runs.contains(InlineRun("500 g", .code)))
        #expect(runs.contains(InlineRun("not", .italic)))
        #expect(block.wordCount == WordCounter.count(block.plainText) - 1)
    }

    @Test func quoteListsTablesCode() {
        let kinds = document.blocks.map(\.kind)
        #expect(kinds.contains { if case .quote(let runs) = $0 { return runs.first == InlineRun("Theory block", .bold) && runs.map(\.text).joined().hasSuffix("not the clock.") }; return false })

        let items = document.blocks.compactMap { block -> (String, String)? in
            if case .listItem(let marker, let runs) = block.kind { return (marker, runs.map(\.text).joined()) }
            return nil
        }
        #expect(items.map(\.0) == ["•", "•", "1.", "2."])
        #expect(items[0].1 == "Wet hands, never floured hands, because flour ends up inside the dough.")

        let rows = document.blocks.compactMap { block -> (Int, Bool)? in
            if case .tableRow(let cells, let isHeader) = block.kind { return (cells.count, isHeader) }
            return nil
        }
        #expect(rows.count == 3)
        #expect(rows.map(\.1) == [true, false, false])
        #expect(rows.allSatisfy { $0.0 == 3 })

        #expect(kinds.contains(.code(text: "bake 230C lid on  20 min\nbake 210C lid off 25 min", language: "text")))
        #expect(kinds.contains(.heading(level: 2, runs: [InlineRun("Decision forks")])))
    }

    @Test func resourcesAreExcludedByDefault() {
        #expect(!document.blocks.contains { $0.plainText.contains("example.com") })
        var options = ScriptParserOptions()
        options.includeUnspokenSections = true
        let full = ScriptParser.parse(Fixtures.lesson, options: options)
        #expect(full.blocks.contains { $0.plainText.contains("example.com/flour") })
        #expect(full.blocks.count == document.blocks.count + 3)
    }

    @Test func plainTextAndOddInput() {
        let plain = ScriptParser.parse("First line\nsecond line\n\nNext paragraph.\r\n\r\nWindows ending.")
        #expect(plain.blocks.map(\.plainText) == ["First line second line", "Next paragraph.", "Windows ending."])
        #expect(plain.metadata.fields.isEmpty)
        #expect(ScriptParser.parse("").isEmpty)
        #expect(ScriptParser.parse("---\ntitle: only frontmatter\n---\n").isEmpty)
        // An unterminated frontmatter fence is just text, and an unterminated code fence ends at EOF.
        #expect(ScriptParser.parse("---\nnot: closed\n\nBody").blocks.count == 2)
        #expect(ScriptParser.parse("```\ncode").blocks.count == 1)
        #expect(ScriptParser.parse("# My talk\n\nHello.").blocks.count == 2)
    }

    @Test func tableCellsRespectCodeAndEscapes() {
        let document = ScriptParser.parse("| a | `x | y` | c \\| d |\n|---|---|---|\n| 1 | 2 | 3 |")
        guard case .tableRow(let cells, _) = document.blocks[0].kind else { Issue.record("no table"); return }
        #expect(cells.map { $0.map(\.text).joined() } == ["a", "x | y", "c | d"])
    }

    @Test func weightsAndStarts() {
        #expect(document.starts.first == 0)
        #expect(document.totalWeight == document.blocks.reduce(0) { $0 + $1.weight })
        #expect(document.spokenWordCount == document.blocks.reduce(0) { $0 + $1.wordCount })
        #expect(document.blocks.allSatisfy { $0.weight >= 1 })
        #expect(document.blocks[0].weight == ScriptWeights.cue)
    }

    @Test func navigation() {
        let cueStarts = document.cueIndices.map { document.starts[$0] }
        #expect(document.nextCueIndex(after: 0) == document.cueIndices[1])
        #expect(document.nextCueIndex(after: document.totalWeight) == nil)
        // Deep inside slide 2: "previous" restarts slide 2. Right at its start: goes to slide 1.
        #expect(document.previousCueIndex(before: cueStarts[1] + 20) == document.cueIndices[1])
        #expect(document.previousCueIndex(before: cueStarts[1]) == document.cueIndices[0])
        #expect(document.previousCueIndex(before: 0) == nil)
        #expect(document.currentCueIndex(at: cueStarts[2] + 1) == document.cueIndices[2])

        // Mid-paragraph: back to its start. At its start: back to the paragraph before, skipping cues.
        let secondParagraph = document.starts[3]
        #expect(document.paragraphBackTarget(from: secondParagraph + 10) == secondParagraph)
        #expect(document.paragraphBackTarget(from: secondParagraph + 1) == document.starts[1])
        #expect(document.paragraphBackTarget(from: 0) == 0)
        #expect(document.blockIndex(at: -5) == 0)
        #expect(document.blockIndex(at: 1e9) == document.blocks.count - 1)
        #expect(document.blockIndex(at: document.starts[4]) == 4)
    }

    @Test func durations() {
        #expect(DurationParser.seconds(from: "~12 min") == 720)
        #expect(DurationParser.seconds(from: "1h 5m") == 3900)
        #expect(DurationParser.seconds(from: "4:30") == 270)
        #expect(DurationParser.seconds(from: "90 seconds") == 90)
        #expect(DurationParser.seconds(from: "7") == 420)
        #expect(DurationParser.seconds(from: "soon") == nil)
    }
}
