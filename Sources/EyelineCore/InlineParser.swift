import Foundation

/// Parses the inline Markdown a teaching script uses: `**bold**`, `*italic*`,
/// `` `code` ``, `[text](url)` and inline stage directions such as `*[Walkthrough]*`.
///
/// Underscore emphasis is deliberately ignored: scripts are full of `snake_case`
/// identifiers and treating `_` as markup would mangle them.
public enum InlineParser {
    public static func parse(_ source: String, base: InlineStyle = []) -> [InlineRun] {
        var parser = Parser(characters: Array(source), base: base)
        parser.run()
        return merge(parser.output)
    }

    private struct Parser {
        let characters: [Character]
        let base: InlineStyle
        var output: [InlineRun] = []
        var literal = ""
        var index = 0

        mutating func run() {
            while index < characters.count {
                let character = characters[index]
                switch character {
                case "\\":
                    if index + 1 < characters.count, "\\`*_{}[]()#+-.!|>~".contains(characters[index + 1]) {
                        literal.append(characters[index + 1])
                        index += 2
                    } else {
                        literal.append(character)
                        index += 1
                    }
                case "`":
                    if !consumeCode() { literal.append(character); index += 1 }
                case "*":
                    if !consumeEmphasis() { literal.append(character); index += 1 }
                case "[":
                    if !consumeLink() { literal.append(character); index += 1 }
                case "<":
                    if !consumeAutolink() { literal.append(character); index += 1 }
                default:
                    literal.append(character)
                    index += 1
                }
            }
            flush()
        }

        mutating func flush() {
            if !literal.isEmpty {
                output.append(InlineRun(literal, base))
                literal = ""
            }
        }

        /// `` `code` `` and ``` ``code with ` inside`` ```.
        mutating func consumeCode() -> Bool {
            var ticks = 0
            while index + ticks < characters.count, characters[index + ticks] == "`" { ticks += 1 }
            let contentStart = index + ticks
            var cursor = contentStart
            while cursor < characters.count {
                if characters[cursor] == "`" {
                    var run = 0
                    while cursor + run < characters.count, characters[cursor + run] == "`" { run += 1 }
                    if run == ticks {
                        var text = String(characters[contentStart..<cursor])
                        if text.count > 2, text.hasPrefix(" "), text.hasSuffix(" ") {
                            text = String(text.dropFirst().dropLast())
                        }
                        flush()
                        output.append(InlineRun(text, base.union(.code)))
                        index = cursor + run
                        return true
                    }
                    cursor += run
                } else {
                    cursor += 1
                }
            }
            return false
        }

        mutating func consumeEmphasis() -> Bool {
            var stars = 0
            while index + stars < characters.count, characters[index + stars] == "*" { stars += 1 }
            let contentStart = index + stars
            guard stars <= 3, contentStart < characters.count, !characters[contentStart].isWhitespace else {
                return false
            }
            guard let close = findClosing(stars: stars, from: contentStart) else { return false }
            let inner = String(characters[contentStart..<close])
            var style = base
            if stars >= 2 { style.insert(.bold) }
            if stars == 1 || stars == 3 { style.insert(.italic) }

            flush()
            // `*[Walkthrough]*` — an inline stage direction.
            if stars == 1, inner.hasPrefix("["), inner.hasSuffix("]"), !inner.contains("](") {
                let text = String(inner.dropFirst().dropLast())
                let runs = InlineParser.parse(text, base: base.union(.direction))
                output.append(contentsOf: runs)
            } else {
                output.append(contentsOf: InlineParser.parse(inner, base: style))
            }
            index = close + stars
            return true
        }

        /// Finds the delimiter run that closes an emphasis span, skipping code spans.
        func findClosing(stars: Int, from start: Int) -> Int? {
            var cursor = start
            while cursor < characters.count {
                let character = characters[cursor]
                if character == "\\" {
                    cursor += 2
                    continue
                }
                if character == "`" {
                    // Skip a code span so `SELECT *` does not close emphasis.
                    if let end = characters[(cursor + 1)...].firstIndex(of: "`") {
                        cursor = end + 1
                        continue
                    }
                }
                if character == "*" {
                    var run = 0
                    while cursor + run < characters.count, characters[cursor + run] == "*" { run += 1 }
                    let precededBySpace = characters[cursor - 1].isWhitespace
                    if run == stars, !precededBySpace, cursor > start {
                        return cursor
                    }
                    if run == 3, stars < 3, !precededBySpace, cursor > start {
                        // `**bold *both***` — the closing run carries an inner delimiter too.
                        return cursor + (run - stars)
                    }
                    cursor += run
                    continue
                }
                cursor += 1
            }
            return nil
        }

        /// `[text](url)` keeps the text. Anything else starting with `[` stays literal.
        mutating func consumeLink() -> Bool {
            var depth = 0
            var cursor = index
            var closeBracket: Int?
            while cursor < characters.count {
                if characters[cursor] == "[" { depth += 1 }
                if characters[cursor] == "]" {
                    depth -= 1
                    if depth == 0 { closeBracket = cursor; break }
                }
                cursor += 1
            }
            guard let closeBracket, closeBracket + 1 < characters.count, characters[closeBracket + 1] == "(" else {
                return false
            }
            guard let closeParen = characters[(closeBracket + 1)...].firstIndex(of: ")") else { return false }
            let text = String(characters[(index + 1)..<closeBracket])
            flush()
            output.append(contentsOf: InlineParser.parse(text, base: base))
            index = closeParen + 1
            return true
        }

        /// `<https://example.com>` keeps the address.
        mutating func consumeAutolink() -> Bool {
            guard let close = characters[index...].firstIndex(of: ">") else { return false }
            let inner = String(characters[(index + 1)..<close])
            guard inner.hasPrefix("http://") || inner.hasPrefix("https://"), !inner.contains(" ") else {
                return false
            }
            literal.append(inner)
            index = close + 1
            return true
        }
    }

    /// Joins neighbouring runs with the same style.
    static func merge(_ runs: [InlineRun]) -> [InlineRun] {
        var merged: [InlineRun] = []
        for run in runs where !run.text.isEmpty {
            if let last = merged.last, last.style == run.style {
                merged[merged.count - 1].text += run.text
            } else {
                merged.append(run)
            }
        }
        return merged
    }
}
