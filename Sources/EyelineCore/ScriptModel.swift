import Foundation

/// Inline formatting flags carried by a run of text.
public struct InlineStyle: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// `**bold**` — words the speaker should stress.
    public static let bold = InlineStyle(rawValue: 1 << 0)
    /// `*italic*`
    public static let italic = InlineStyle(rawValue: 1 << 1)
    /// `` `code` `` — read aloud letter-exact.
    public static let code = InlineStyle(rawValue: 1 << 2)
    /// `*[Walkthrough]*` — an inline stage direction. Shown, never spoken.
    public static let direction = InlineStyle(rawValue: 1 << 3)
}

public struct InlineRun: Sendable, Equatable {
    public var text: String
    public var style: InlineStyle

    public init(_ text: String, _ style: InlineStyle = []) {
        self.text = text
        self.style = style
    }
}

public enum CueKind: String, Sendable, Equatable {
    /// `**[Slide 3 — Title]**`
    case slide
    /// `**[Screen: the notebook]**`, `**[Hands-on walkthrough]**`, `**[Back to the notebook]**`
    case screen
    /// `**[Closing]**` and anything else in the same shape.
    case other
}

/// A stage direction on its own line. Never spoken.
public struct Cue: Sendable, Equatable {
    public var kind: CueKind
    /// The text between the brackets, as written.
    public var raw: String
    /// `"3"` or `"2–3"` for slide cues.
    public var slideLabel: String?
    /// What follows the slide number, or the whole text for other cues.
    public var title: String

    /// One-line description for menus and the "Next:" hint.
    public var summary: String {
        switch kind {
        case .slide:
            let head = (slideLabel?.contains("–") == true ? "Slides " : "Slide ") + (slideLabel ?? "")
            return title.isEmpty ? head : "\(head) — \(title)"
        case .screen, .other:
            return title
        }
    }
}

public enum BlockKind: Sendable, Equatable {
    case paragraph([InlineRun])
    case cue(Cue)
    case heading(level: Int, runs: [InlineRun])
    case quote([InlineRun])
    case listItem(marker: String, runs: [InlineRun])
    case tableRow(cells: [[InlineRun]], isHeader: Bool)
    case code(text: String, language: String?)
}

public struct Block: Sendable, Equatable {
    public var kind: BlockKind
    /// Words the speaker actually says in this block.
    public var wordCount: Int
    /// How much scroll "time" the block takes, in word units. Spoken blocks weigh their
    /// word count; cues weigh a small fixed beat so the scroll never jumps over them.
    public var weight: Double
    /// Stable hash of the block's text, used to keep the reading position across reloads.
    public var fingerprint: UInt64

    public var isCue: Bool {
        if case .cue = kind { return true }
        return false
    }

    public var cue: Cue? {
        if case .cue(let cue) = kind { return cue }
        return nil
    }

    /// The block's text without formatting.
    public var plainText: String {
        switch kind {
        case .paragraph(let runs), .quote(let runs), .heading(_, let runs), .listItem(_, let runs):
            return runs.map(\.text).joined()
        case .cue(let cue):
            return cue.raw
        case .tableRow(let cells, _):
            return cells.map { $0.map(\.text).joined() }.joined(separator: " | ")
        case .code(let text, _):
            return text
        }
    }
}

public struct ScriptMetadata: Sendable, Equatable {
    /// Every frontmatter key, in file order.
    public var fields: [(key: String, value: String)] = []

    public init(fields: [(key: String, value: String)] = []) { self.fields = fields }

    public subscript(key: String) -> String? {
        fields.first { $0.key.caseInsensitiveCompare(key) == .orderedSame }?.value
    }

    public var title: String? { self["title"] }
    public var section: String? { self["section"] }
    public var duration: String? { self["duration"] }

    /// `~12 min` → 720. Understands `min`, `m`, `h`, `sec`, and `mm:ss`.
    public var targetSeconds: Double? { duration.flatMap(DurationParser.seconds(from:)) }

    public static func == (a: ScriptMetadata, b: ScriptMetadata) -> Bool {
        a.fields.count == b.fields.count
            && zip(a.fields, b.fields).allSatisfy { $0.key == $1.key && $0.value == $1.value }
    }
}

public enum DurationParser {
    public static func seconds(from text: String) -> Double? {
        let lower = text.lowercased()
        if let match = lower.firstMatch(of: /(\d+):(\d{2})/) {
            return Double(match.1)! * 60 + Double(match.2)!
        }
        var total = 0.0
        var found = false
        for match in lower.matches(of: /(\d+(?:\.\d+)?)\s*(hours?|hrs?|h|minutes?|mins?|m|seconds?|secs?|s)\b/) {
            let value = Double(match.1) ?? 0
            switch match.2.first {
            case "h": total += value * 3600
            case "m": total += value * 60
            default: total += value
            }
            found = true
        }
        if found { return total }
        // A bare number is read as minutes.
        if let match = lower.firstMatch(of: /(\d+(?:\.\d+)?)/), let value = Double(match.1) {
            return value * 60
        }
        return nil
    }
}

/// A parsed script: what the prompter scrolls.
public struct ScriptDocument: Sendable, Equatable {
    public var metadata: ScriptMetadata
    public var blocks: [Block]
    /// `starts[i]` is the position, in word units, where block `i` begins.
    public private(set) var starts: [Double]
    public private(set) var totalWeight: Double
    public private(set) var spokenWordCount: Int
    public private(set) var cueIndices: [Int]

    public init(metadata: ScriptMetadata = ScriptMetadata(), blocks: [Block]) {
        self.metadata = metadata
        self.blocks = blocks
        var starts: [Double] = []
        starts.reserveCapacity(blocks.count)
        var running = 0.0
        var words = 0
        var cues: [Int] = []
        for (index, block) in blocks.enumerated() {
            starts.append(running)
            running += block.weight
            words += block.wordCount
            if block.isCue { cues.append(index) }
        }
        self.starts = starts
        self.totalWeight = running
        self.spokenWordCount = words
        self.cueIndices = cues
    }

    public static let empty = ScriptDocument(blocks: [])

    public var isEmpty: Bool { blocks.isEmpty }

    /// Index of the block that contains `position` (clamped to the document).
    public func blockIndex(at position: Double) -> Int? {
        guard !blocks.isEmpty else { return nil }
        if position <= 0 { return 0 }
        if position >= totalWeight { return blocks.count - 1 }
        var low = 0
        var high = blocks.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if starts[mid] <= position { low = mid } else { high = mid - 1 }
        }
        return low
    }

    public func clamp(_ position: Double) -> Double {
        min(max(position, 0), totalWeight)
    }

    /// The first cue that starts after `position`.
    public func nextCueIndex(after position: Double) -> Int? {
        cueIndices.first { starts[$0] > position + 0.01 }
    }

    /// The cue to jump back to: the one in force at `position`, or the one before it when
    /// the position is still within `slack` words of that cue's start.
    public func previousCueIndex(before position: Double, slack: Double = 4) -> Int? {
        cueIndices.last { starts[$0] + blocks[$0].weight + slack <= position }
    }

    /// The cue most recently passed (the slide that should be showing).
    public func currentCueIndex(at position: Double) -> Int? {
        cueIndices.last { starts[$0] <= position + 0.01 }
    }

    /// Where "back one paragraph" lands: the start of the current spoken block, or of the
    /// previous one when the reader has only just entered the current block.
    public func paragraphBackTarget(from position: Double, slack: Double = 3) -> Double {
        guard var index = blockIndex(at: position) else { return 0 }
        let justEntered = position - starts[index] <= slack
        if justEntered || blocks[index].isCue {
            index -= 1
        }
        while index >= 0, blocks[index].isCue { index -= 1 }
        guard index >= 0 else { return 0 }
        return starts[index]
    }

    /// How many spoken words lie before `position` (cues and their weight excluded).
    public func spokenWordIndex(at position: Double) -> Int {
        guard let index = blockIndex(at: position) else { return 0 }
        var words = 0
        for block in blocks[..<index] { words += block.wordCount }
        let block = blocks[index]
        if block.weight > 0 {
            let fraction = min(max((position - starts[index]) / block.weight, 0), 1)
            words += Int((fraction * Double(block.wordCount)).rounded(.down))
        }
        return min(words, spokenWordCount)
    }

    /// Position of the `occurrence`-th case-insensitive match of `query`, with the block
    /// it is in. The position is interpolated inside the block by character offset.
    public func matches(of query: String, limit: Int = .max) -> [(blockIndex: Int, position: Double, snippet: String)] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        var found: [(blockIndex: Int, position: Double, snippet: String)] = []
        for (index, block) in blocks.enumerated() {
            let text = block.plainText
            var searchStart = text.startIndex
            while found.count < limit,
                  let range = text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive], range: searchStart..<text.endIndex) {
                let offset = text.distance(from: text.startIndex, to: range.lowerBound)
                let fraction = text.isEmpty ? 0 : Double(offset) / Double(text.count)
                let from = text.index(range.lowerBound, offsetBy: -40, limitedBy: text.startIndex) ?? text.startIndex
                let to = text.index(range.upperBound, offsetBy: 60, limitedBy: text.endIndex) ?? text.endIndex
                let snippet = (from > text.startIndex ? "…" : "") + text[from..<to] + (to < text.endIndex ? "…" : "")
                found.append((index, starts[index] + fraction * block.weight, snippet.replacingOccurrences(of: "\n", with: " ")))
                searchStart = range.upperBound
            }
            if found.count >= limit { break }
        }
        return found
    }

    /// The first slide cue whose number, or range of numbers, includes `slide`.
    public func cueIndex(forSlide slide: Int) -> Int? {
        cueIndices.firstIndex { blockIndex in
            guard let cue = blocks[blockIndex].cue, cue.kind == .slide, let label = cue.slideLabel else { return false }
            let parts = label.split(separator: "–").compactMap { Int($0) }
            guard let first = parts.first else { return false }
            return (first...(parts.last ?? first)).contains(slide)
        }
    }

    /// Text outline for debugging (`Eyeline --dump file.md`).
    public func outline(maxWidth: Int = 100) -> String {
        var lines: [String] = []
        for field in metadata.fields {
            lines.append("@ \(field.key): \(field.value)")
        }
        lines.append("blocks: \(blocks.count)  cues: \(cueIndices.count)  spoken words: \(spokenWordCount)")
        for (index, block) in blocks.enumerated() {
            let tag: String
            switch block.kind {
            case .paragraph: tag = "P  "
            case .cue(let cue): tag = "CUE[\(cue.kind.rawValue)\(cue.slideLabel.map { " " + $0 } ?? "")]"
            case .heading(let level, _): tag = "H\(level) "
            case .quote: tag = ">  "
            case .listItem(let marker, _): tag = "\(marker)  "
            case .tableRow(_, let isHeader): tag = isHeader ? "TH " : "TR "
            case .code: tag = "```"
            }
            let text: String
            if case .cue(let cue) = block.kind { text = cue.title } else { text = block.plainText }
            let flat = text.replacingOccurrences(of: "\n", with: " ⏎ ")
            let clipped = flat.count > maxWidth ? String(flat.prefix(maxWidth)) + "…" : flat
            lines.append(String(format: "%3d %5.0f %4dw  %@ %@", index, starts[index], block.wordCount, tag, clipped))
        }
        return lines.joined(separator: "\n")
    }
}

public enum EyelineInfo {
    public static let version = "1.2.0"
    public static let bundleIdentifier = "app.eyeline.Eyeline"
}

enum Fingerprint {
    /// FNV-1a, stable across launches (unlike `Hasher`).
    static func hash(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return hash
    }
}

public enum WordCounter {
    /// Counts whitespace-separated tokens that contain at least one letter or digit.
    public static func count(_ text: String) -> Int {
        var count = 0
        var inToken = false
        var tokenHasWordCharacter = false
        for scalar in text.unicodeScalars {
            if scalar.properties.isWhitespace {
                if inToken, tokenHasWordCharacter { count += 1 }
                inToken = false
                tokenHasWordCharacter = false
            } else {
                inToken = true
                if scalar.properties.isAlphabetic || scalar.properties.numericType != nil {
                    tokenHasWordCharacter = true
                }
            }
        }
        if inToken, tokenHasWordCharacter { count += 1 }
        return count
    }

    public static func count(_ runs: [InlineRun]) -> Int {
        // Join first: a word can span runs ("**bold**ly").
        let spoken = runs.map { $0.style.contains(.direction) ? " " : $0.text }.joined()
        return count(spoken)
    }
}
