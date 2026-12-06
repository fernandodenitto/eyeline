import Foundation

/// Words-per-minute arithmetic. Positions are measured in word units, so the pace the
/// reader sets is the pace they get, whatever the font size or column width.
public enum Pacing {
    public static let minimumWPM = 40.0
    public static let maximumWPM = 400.0

    public static func clampWPM(_ wpm: Double) -> Double {
        min(max(wpm, minimumWPM), maximumWPM)
    }

    /// The position after `seconds` of reading at `wpm`.
    public static func advance(_ position: Double, by seconds: Double, wpm: Double) -> Double {
        position + max(seconds, 0) * wpm / 60
    }

    /// Seconds needed to read `weight` word units at `wpm`.
    public static func seconds(forWeight weight: Double, wpm: Double) -> Double {
        guard wpm > 0 else { return .infinity }
        return max(weight, 0) * 60 / wpm
    }

    /// The speed that would finish `weight` word units in `seconds`.
    public static func wpm(toRead weight: Double, in seconds: Double) -> Double? {
        guard seconds > 0, weight > 0 else { return nil }
        return weight * 60 / seconds
    }
}

/// Maps a reading position (word units) to a vertical offset in one particular layout, and
/// back. Each surface (notch panel, floating panel, preview) owns one; they all follow the
/// same position, so they stay in step even though their text wraps differently.
///
/// Inside a block the mapping is linear: a 40-word paragraph laid out 200 pt tall scrolls
/// 5 pt per word. That is the "measured layout" that keeps the pace honest — tall blocks
/// scroll faster in points, never in words.
public struct LayoutTimeline: Sendable, Equatable {
    public private(set) var tops: [Double]
    public private(set) var heights: [Double]
    public private(set) var starts: [Double]
    public private(set) var weights: [Double]
    public private(set) var contentHeight: Double
    public private(set) var totalWeight: Double

    public static let empty = LayoutTimeline(heights: [], weights: [])

    /// - Parameters:
    ///   - heights: laid-out height of each block, including the spacing below it.
    ///   - weights: each block's extent in word units.
    public init(heights: [Double], weights: [Double]) {
        precondition(heights.count == weights.count, "one height per block")
        self.heights = heights
        self.weights = weights
        var tops: [Double] = []
        var starts: [Double] = []
        var y = 0.0
        var w = 0.0
        for index in heights.indices {
            tops.append(y)
            starts.append(w)
            y += max(heights[index], 0)
            w += max(weights[index], 0)
        }
        self.tops = tops
        self.starts = starts
        self.contentHeight = y
        self.totalWeight = w
    }

    public var isEmpty: Bool { heights.isEmpty }

    /// Vertical offset of `position` from the top of the content.
    public func offset(for position: Double) -> Double {
        guard !isEmpty else { return 0 }
        if position <= 0 { return 0 }
        if position >= totalWeight { return contentHeight }
        let index = Self.lastIndex(in: starts, atOrBelow: position)
        let weight = weights[index]
        let fraction = weight > 0 ? (position - starts[index]) / weight : 0
        return tops[index] + min(max(fraction, 0), 1) * heights[index]
    }

    /// Reading position at vertical offset `y`.
    public func position(forOffset y: Double) -> Double {
        guard !isEmpty else { return 0 }
        if y <= 0 { return 0 }
        if y >= contentHeight { return totalWeight }
        let index = Self.lastIndex(in: tops, atOrBelow: y)
        let height = heights[index]
        let fraction = height > 0 ? (y - tops[index]) / height : 0
        return starts[index] + min(max(fraction, 0), 1) * weights[index]
    }

    /// Index of the block drawn at vertical offset `y`.
    public func blockIndex(atOffset y: Double) -> Int? {
        guard !isEmpty else { return nil }
        return Self.lastIndex(in: tops, atOrBelow: min(max(y, 0), contentHeight))
    }

    /// Points per second the content moves at `position` when reading at `wpm`.
    public func velocity(at position: Double, wpm: Double) -> Double {
        guard !isEmpty else { return 0 }
        let index = Self.lastIndex(in: starts, atOrBelow: min(max(position, 0), totalWeight))
        guard weights[index] > 0 else { return 0 }
        return heights[index] / weights[index] * wpm / 60
    }

    private static func lastIndex(in sorted: [Double], atOrBelow value: Double) -> Int {
        var low = 0
        var high = sorted.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if sorted[mid] <= value { low = mid } else { high = mid - 1 }
        }
        return low
    }
}

/// Carries a reading position from one version of a script to the next (live reload).
public enum PositionRemapper {
    /// Finds where `position` in `old` belongs in `new`: the same block if its text still
    /// exists (the nearest match when it appears more than once), otherwise the same
    /// relative progress through the script.
    public static func remap(_ position: Double, from old: ScriptDocument, to new: ScriptDocument) -> Double {
        guard !new.isEmpty else { return 0 }
        guard let oldIndex = old.blockIndex(at: position), old.totalWeight > 0 else { return 0 }
        if position >= old.totalWeight { return new.totalWeight }

        let oldBlock = old.blocks[oldIndex]
        let fraction = oldBlock.weight > 0 ? (position - old.starts[oldIndex]) / oldBlock.weight : 0

        // Walk back from the current block until one survives in the new version.
        var probe = oldIndex
        var isCurrentBlock = true
        while probe >= 0 {
            let fingerprint = old.blocks[probe].fingerprint
            let expected = probe + (new.blocks.count - old.blocks.count) / 2
            let candidates = new.blocks.indices.filter { new.blocks[$0].fingerprint == fingerprint }
            if let match = candidates.min(by: { abs($0 - probe) + abs($0 - expected) < abs($1 - probe) + abs($1 - expected) }) {
                if isCurrentBlock {
                    return new.starts[match] + min(max(fraction, 0), 1) * new.blocks[match].weight
                }
                // The block being read was edited; resume right after the last intact one.
                return min(new.starts[match] + new.blocks[match].weight, new.totalWeight)
            }
            isCurrentBlock = false
            probe -= 1
            if oldIndex - probe > 12 { break }
        }
        return new.clamp(position / old.totalWeight * new.totalWeight)
    }
}
