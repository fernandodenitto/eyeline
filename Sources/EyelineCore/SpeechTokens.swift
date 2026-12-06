import Foundation

/// Turns script text and recognised speech into the same comparable tokens.
///
/// Both sides go through `tokens(in:)`, so "Cluster-By", "CLUSTER BY" and "cluster by"
/// all compare equal, `spark.sql.shuffle.partitions` becomes four speakable words, and
/// "three" matches "3".
public enum SpeechTokens {
    /// Lowercased tokens, in order. Splits on anything that is not a letter or digit, and
    /// at camelCase and letter/digit boundaries.
    public static func tokens(in text: String) -> [String] {
        var result: [String] = []
        var current = ""
        var previous: Unicode.Scalar?

        func flush() {
            if !current.isEmpty {
                result.append(canonical(current.lowercased()))
                current = ""
            }
        }

        for scalar in text.unicodeScalars {
            let isLetter = scalar.properties.isAlphabetic
            let isDigit = scalar.properties.numericType != nil
            if scalar == "'" || scalar == "’" {
                // "don't" stays one token: drop the apostrophe, keep going.
                continue
            }
            guard isLetter || isDigit else {
                flush()
                previous = nil
                continue
            }
            if let previous, !current.isEmpty {
                let wasLetter = previous.properties.isAlphabetic
                let wasLower = previous.properties.isLowercase
                let boundary = (wasLetter && isDigit) || (!wasLetter && isLetter)
                    || (wasLower && scalar.properties.isUppercase)
                if boundary { flush() }
            }
            current.unicodeScalars.append(scalar)
            previous = scalar
        }
        flush()
        return result
    }

    /// Number words become digits so "three" and "3" agree. Only the cheap cases.
    static func canonical(_ token: String) -> String {
        numberWords[token] ?? token
    }

    private static let numberWords: [String: String] = [
        "zero": "0", "one": "1", "two": "2", "three": "3", "four": "4", "five": "5",
        "six": "6", "seven": "7", "eight": "8", "nine": "9", "ten": "10",
        "eleven": "11", "twelve": "12", "thirteen": "13", "fourteen": "14", "fifteen": "15",
        "sixteen": "16", "seventeen": "17", "eighteen": "18", "nineteen": "19",
        "twenty": "20", "thirty": "30", "forty": "40", "fifty": "50", "sixty": "60",
        "seventy": "70", "eighty": "80", "ninety": "90", "hundred": "100", "thousand": "1000",
    ]

    /// Words too common to prove where the speaker is.
    public static func isStopWord(_ token: String) -> Bool {
        stopWords.contains(token)
    }

    /// How much a matched token counts as evidence.
    public static func weight(of token: String) -> Double {
        if isStopWord(token) { return 0.25 }
        return token.count <= 2 ? 0.5 : 1
    }

    private static let stopWords: Set<String> = [
        "a", "an", "the", "and", "or", "but", "so", "if", "then", "than", "that", "this",
        "these", "those", "is", "are", "was", "were", "be", "been", "am", "it", "its",
        "of", "to", "in", "on", "at", "by", "for", "with", "from", "as", "into", "up",
        "i", "you", "we", "they", "he", "she", "me", "my", "your", "our", "us", "them",
        "do", "does", "did", "have", "has", "had", "will", "would", "can", "could",
        "not", "no", "yes", "there", "here", "what", "which", "who", "when", "where",
        "how", "why", "just", "very", "also", "now", "well", "ok", "okay", "um", "uh",
        "about", "out", "all", "some", "any", "more", "one", "1", "get", "got", "go",
        "let", "lets", "see", "like", "because", "right", "im", "were", "youre", "thats",
    ]

    /// Whether a recognised token can stand for a script token: equal, a plural or tense
    /// away, or one slip of the recogniser away on a long word.
    public static func matches(_ heard: String, _ expected: String) -> Bool {
        if heard == expected { return true }
        let a = Array(heard.unicodeScalars), b = Array(expected.unicodeScalars)
        let shorter = min(a.count, b.count), longer = max(a.count, b.count)
        guard shorter >= 4 else { return false }
        // jump / jumps / jumped, partition / partitions
        if longer - shorter <= 2, a.prefix(shorter).elementsEqual(b.prefix(shorter)) { return true }
        guard shorter >= 5, longer - shorter <= 1 else { return false }
        return editDistanceAtMostOne(a, b)
    }

    private static func editDistanceAtMostOne(_ a: [Unicode.Scalar], _ b: [Unicode.Scalar]) -> Bool {
        let (short, long) = a.count <= b.count ? (a, b) : (b, a)
        var i = 0, j = 0, edits = 0
        while i < short.count, j < long.count {
            if short[i] == long[j] {
                i += 1
                j += 1
                continue
            }
            edits += 1
            if edits > 1 { return false }
            if short.count == long.count { i += 1 }
            j += 1
        }
        return edits + (long.count - j) + (short.count - i) <= 1
    }

    /// The script's own unusual words (identifiers, product names), for the recogniser's
    /// contextual vocabulary. Most frequent first.
    public static func distinctiveTerms(in document: ScriptDocument, limit: Int = 100) -> [String] {
        var counts: [String: Int] = [:]
        var order: [String] = []
        for block in document.blocks where !block.isCue {
            for raw in block.plainText.split(whereSeparator: { $0.isWhitespace }) {
                let word = raw.trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.symbols))
                guard word.count >= 3, word.count <= 40 else { continue }
                let hasInnerCapital = word.dropFirst().contains { $0.isUppercase }
                let hasJoiner = word.contains { $0 == "_" || $0 == "." || $0 == "-" } || word.contains { $0.isNumber }
                let isAllCaps = word.count >= 3 && word.allSatisfy { $0.isUppercase || $0.isNumber }
                guard hasInnerCapital || hasJoiner || isAllCaps else { continue }
                if counts[word] == nil { order.append(word) }
                counts[word, default: 0] += 1
            }
        }
        return Array(order.sorted { counts[$0]! > counts[$1]! }.prefix(limit))
    }
}
