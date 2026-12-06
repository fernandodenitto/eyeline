import AppKit
import SwiftUI

/// Brand tokens: graphite surfaces, signal amber, white text.
enum Theme {
    static let amberNS = NSColor(srgbRed: 1.0, green: 178.0 / 255, blue: 36.0 / 255, alpha: 1)
    static let skyNS = NSColor(srgbRed: 0.45, green: 0.80, blue: 1.0, alpha: 1)
    static let codeNS = NSColor(srgbRed: 0.72, green: 0.90, blue: 1.0, alpha: 1)
    static let stressNS = NSColor(srgbRed: 1.0, green: 0.95, blue: 0.84, alpha: 1)

    static let amber = Color(nsColor: amberNS)
    static let sky = Color(nsColor: skyNS)
    static let graphite = Color(red: 0.075, green: 0.075, blue: 0.085)
    static let recorded = Color(red: 0.30, green: 0.78, blue: 0.48)
}

enum TimeFormat {
    /// `754` → `12:34`; over an hour → `1:02:03`.
    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "--:--" }
        let total = max(Int(seconds.rounded()), 0)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%d:%02d", minutes, secs)
    }

    static func spoken(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "unknown" }
        let total = max(Int(seconds.rounded()), 0)
        let minutes = total / 60
        let secs = total % 60
        return minutes > 0 ? "\(minutes) minutes \(secs) seconds" : "\(secs) seconds"
    }
}

extension View {
    /// The current system glass where the OS has it, a regular material otherwise.
    @ViewBuilder
    func glassSurface<S: Shape>(in shape: S) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self.background(.regularMaterial, in: shape)
                .overlay(shape.stroke(.separator, lineWidth: 0.5))
        }
    }
}
