import Foundation

public struct ScriptParserOptions: Sendable, Equatable {
    /// Keep `## Resources` and everything after it. Off by default: link lists are not spoken.
    public var includeUnspokenSections = false
    /// Headings that end the spoken script (compared case-insensitively).
    public var unspokenHeadings: Set<String> = [
        "resources", "references", "links", "further reading", "sources",
    ]
    /// A top-level heading with one of these titles only labels the script and is dropped.
    public var scriptTitleHeadings: Set<String> = ["teaching script", "script"]

    public init() {}
}

/// Turns a Markdown teaching script into a `ScriptDocument`.
///
/// It understands the subset of Markdown scripts actually use, re-flows hard-wrapped
/// paragraphs and lifts `**[Slide 3 — Title]**` lines out as cues. Anything it does not
/// recognise is kept as an ordinary paragraph, so plain text files read fine too.
public enum ScriptParser {
    public static func parse(_ source: String, options: ScriptParserOptions = ScriptParserOptions()) -> ScriptDocument {
        let normalized = source
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var lines = normalized.components(separatedBy: "\n")
        if lines.first?.hasPrefix("\u{FEFF}") == true {
            lines[0].removeFirst()
        }
        let metadata = extractFrontmatter(&lines)
        var builder = Builder(options: options)
        builder.consume(lines)
        return ScriptDocument(metadata: metadata, blocks: builder.blocks)
    }

    /// Reads only the frontmatter. Cheap enough to run over a whole library.
    public static func metadata(of source: String) -> ScriptMetadata {
        var lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        return extractFrontmatter(&lines)
    }

    // MARK: Frontmatter

    static func extractFrontmatter(_ lines: inout [String]) -> ScriptMetadata {
        guard let first = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }),
              lines[first].trimmingCharacters(in: .whitespaces) == "---" else {
            return ScriptMetadata()
        }
        guard let end = lines[(first + 1)...].firstIndex(where: {
            let trimmed = $0.trimmingCharacters(in: .whitespaces)
            return trimmed == "---" || trimmed == "..."
        }) else {
            return ScriptMetadata()
        }
        var fields: [(key: String, value: String)] = []
        for line in lines[(first + 1)..<end] {
            // A YAML-ish `key: value`. Indented lines continue the previous value.
            if let colon = line.firstIndex(of: ":"), let head = line.first, !head.isWhitespace, head != "#" {
                let key = line[..<colon].trimmingCharacters(in: .whitespaces)
                var value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                if value.count >= 2,
                   (value.hasPrefix("\"") && value.hasSuffix("\"")) || (value.hasPrefix("'") && value.hasSuffix("'")) {
                    value = String(value.dropFirst().dropLast())
                    value = value.replacingOccurrences(of: "\\\"", with: "\"")
                }
                if !key.isEmpty, !key.contains(" ") {
                    fields.append((key, value))
                    continue
                }
            }
            let continuation = line.trimmingCharacters(in: .whitespaces)
            if !continuation.isEmpty, !fields.isEmpty {
                let joined = [fields[fields.count - 1].value, continuation].filter { !$0.isEmpty }.joined(separator: " ")
                fields[fields.count - 1].value = joined
            }
        }
        lines.removeSubrange(...end)
        return ScriptMetadata(fields: fields)
    }

    // MARK: Cues

    /// Parses the text between the brackets of `**[…]**`.
    public static func cue(from raw: String) -> Cue {
        let text = raw.trimmingCharacters(in: .whitespaces)
        if let match = text.firstMatch(of: /^[Ss]lides?\s+(\d+)(?:\s*[–—-]\s*(\d+))?\s*(?:[—–:·-]\s*(.*))?$/) {
            var label = String(match.1)
            if let upper = match.2 { label += "–\(upper)" }
            let title = match.3.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
            return Cue(kind: .slide, raw: text, slideLabel: label, title: title)
        }
        let lower = text.lowercased()
        let screenWords = ["screen", "notebook", "walkthrough", "hands-on", "demo", "browser", "workspace", "terminal", "editor"]
        let kind: CueKind = screenWords.contains { lower.contains($0) } ? .screen : .other
        var title = text
        if let match = text.firstMatch(of: /^[Ss]creen\s*[:—–-]\s*(.+)$/) {
            title = String(match.1)
            title = title.prefix(1).uppercased() + title.dropFirst()
        }
        return Cue(kind: kind, raw: text, slideLabel: nil, title: title)
    }

    // MARK: Blocks

    private struct Builder {
        let options: ScriptParserOptions
        var blocks: [Block] = []
        var paragraph: [String] = []

        mutating func consume(_ lines: [String]) {
            var index = 0
            while index < lines.count {
                let line = lines[index]
                let trimmed = line.trimmingCharacters(in: .whitespaces)

                if trimmed.isEmpty {
                    flushParagraph()
                    index += 1
                    continue
                }

                // Fenced code.
                if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                    flushParagraph()
                    let fence = String(trimmed.prefix(3))
                    let language = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces)
                    var body: [String] = []
                    index += 1
                    while index < lines.count, !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                        body.append(lines[index])
                        index += 1
                    }
                    index += 1
                    appendCode(body, language: language.isEmpty ? nil : language)
                    continue
                }

                // Headings.
                if let match = trimmed.firstMatch(of: /^(#{1,6})\s+(.+?)\s*#*$/) {
                    flushParagraph()
                    let level = match.1.count
                    let title = String(match.2)
                    let key = InlineParser.parse(title).map(\.text).joined().lowercased()
                        .trimmingCharacters(in: .whitespaces)
                    if !options.includeUnspokenSections, options.unspokenHeadings.contains(key) {
                        return
                    }
                    if level == 1, options.scriptTitleHeadings.contains(key) {
                        index += 1
                        continue
                    }
                    let runs = InlineParser.parse(title)
                    append(.heading(level: level, runs: runs), words: WordCounter.count(runs))
                    index += 1
                    continue
                }

                // Thematic break.
                if trimmed.firstMatch(of: /^(?:-\s*){3,}$|^(?:\*\s*){3,}$|^(?:_\s*){3,}$/) != nil {
                    flushParagraph()
                    index += 1
                    continue
                }

                // Cue on its own line, optionally followed by speech on the same line.
                if let match = trimmed.firstMatch(of: /^\*\*\[([^\]]+)\]\*\*\s*(.*)$/) {
                    flushParagraph()
                    append(.cue(ScriptParser.cue(from: String(match.1))), words: 0)
                    let rest = String(match.2)
                    if !rest.isEmpty { paragraph.append(rest) }
                    index += 1
                    continue
                }

                // Cue opening a bold run: `**[Slide 3] Targets.** The guide says …`. The
                // bracket is the cue; the rest of the bold run is spoken.
                if let match = trimmed.firstMatch(of: /^\*\*\[([^\]]+)\]\s*([^(\s*].*)$/) {
                    flushParagraph()
                    append(.cue(ScriptParser.cue(from: String(match.1))), words: 0)
                    paragraph.append("**" + String(match.2))
                    index += 1
                    continue
                }

                // Blockquote.
                if trimmed.hasPrefix(">") {
                    flushParagraph()
                    var parts: [String] = []
                    while index < lines.count {
                        let candidate = lines[index].trimmingCharacters(in: .whitespaces)
                        guard candidate.hasPrefix(">") else { break }
                        let content = candidate.dropFirst().trimmingCharacters(in: .whitespaces)
                        if content.isEmpty {
                            appendQuote(parts)
                            parts = []
                        } else {
                            parts.append(content)
                        }
                        index += 1
                    }
                    appendQuote(parts)
                    continue
                }

                // Table.
                if trimmed.hasPrefix("|") {
                    flushParagraph()
                    var rows: [[String]] = []
                    var sawSeparator = false
                    while index < lines.count {
                        let candidate = lines[index].trimmingCharacters(in: .whitespaces)
                        guard candidate.hasPrefix("|") else { break }
                        let cells = Self.tableCells(candidate)
                        if cells.allSatisfy({ $0.firstMatch(of: /^:?-{2,}:?$|^-$/) != nil }), !cells.isEmpty {
                            sawSeparator = true
                        } else {
                            rows.append(cells)
                        }
                        index += 1
                    }
                    for (rowIndex, row) in rows.enumerated() {
                        let cells = row.map { InlineParser.parse($0) }
                        let isHeader = sawSeparator && rowIndex == 0
                        let words = isHeader ? 0 : cells.reduce(0) { $0 + WordCounter.count($1) }
                        append(.tableRow(cells: cells, isHeader: isHeader), words: words)
                    }
                    continue
                }

                // List item, with wrapped continuation lines.
                if let match = line.firstMatch(of: /^(\s*)([-*+]|\d+[.)])\s+(.+)$/) {
                    flushParagraph()
                    var parts = [String(match.3)]
                    let marker = String(match.2)
                    index += 1
                    while index < lines.count {
                        let next = lines[index]
                        let nextTrimmed = next.trimmingCharacters(in: .whitespaces)
                        if nextTrimmed.isEmpty || Self.startsNewBlock(next) { break }
                        parts.append(nextTrimmed)
                        index += 1
                    }
                    let runs = InlineParser.parse(Self.reflow(parts))
                    let isBullet = marker.count == 1 && "-*+".contains(marker)
                    append(.listItem(marker: isBullet ? "•" : marker.replacingOccurrences(of: ")", with: "."), runs: runs),
                           words: WordCounter.count(runs))
                    continue
                }

                paragraph.append(trimmed)
                index += 1
            }
            flushParagraph()
        }

        static func startsNewBlock(_ line: String) -> Bool {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed.hasPrefix("#") && trimmed.firstMatch(of: /^#{1,6}\s/) != nil
                || trimmed.hasPrefix(">")
                || trimmed.hasPrefix("|")
                || trimmed.hasPrefix("```")
                || trimmed.hasPrefix("~~~")
                || trimmed.hasPrefix("**[")
                || line.firstMatch(of: /^\s*([-*+]|\d+[.)])\s+\S/) != nil
        }

        /// Joins hard-wrapped lines into one flowing paragraph.
        static func reflow(_ lines: [String]) -> String {
            var result = ""
            for line in lines {
                var piece = line
                // Two trailing spaces or a backslash are Markdown line breaks; a prompter
                // re-flows anyway, so they collapse to a space.
                if piece.hasSuffix("\\") { piece.removeLast() }
                piece = piece.trimmingCharacters(in: .whitespaces)
                if piece.isEmpty { continue }
                if result.isEmpty {
                    result = piece
                } else {
                    result += " " + piece
                }
            }
            return result
        }

        static func tableCells(_ line: String) -> [String] {
            var cells: [String] = []
            var current = ""
            var inCode = false
            var previous: Character?
            for character in line {
                if character == "`" { inCode.toggle() }
                if character == "|", !inCode, previous != "\\" {
                    cells.append(current)
                    current = ""
                } else {
                    current.append(character)
                }
                previous = character
            }
            cells.append(current)
            if cells.first?.trimmingCharacters(in: .whitespaces).isEmpty == true { cells.removeFirst() }
            if cells.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { cells.removeLast() }
            return cells.map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\\|", with: "|") }
        }

        mutating func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            let runs = InlineParser.parse(Self.reflow(paragraph))
            paragraph = []
            guard !runs.isEmpty else { return }
            append(.paragraph(runs), words: WordCounter.count(runs))
        }

        mutating func appendQuote(_ parts: [String]) {
            guard !parts.isEmpty else { return }
            let runs = InlineParser.parse(Self.reflow(parts))
            append(.quote(runs), words: WordCounter.count(runs))
        }

        mutating func appendCode(_ body: [String], language: String?) {
            var lines = body
            while lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeLast() }
            guard !lines.isEmpty else { return }
            let text = lines.joined(separator: "\n")
            append(.code(text: text, language: language), words: WordCounter.count(text))
        }

        mutating func append(_ kind: BlockKind, words: Int) {
            let weight: Double
            switch kind {
            case .cue: weight = ScriptWeights.cue
            default: weight = max(Double(words), ScriptWeights.minimum)
            }
            var block = Block(kind: kind, wordCount: words, weight: weight, fingerprint: 0)
            block.fingerprint = Fingerprint.hash(block.plainText)
            blocks.append(block)
        }
    }
}

public enum ScriptWeights {
    /// A cue is not spoken, but scrolling past it takes a short beat.
    public static let cue = 3.0
    /// Blocks with no spoken words still need a non-zero extent in the timeline.
    public static let minimum = 1.0
}
