import AppKit

/// Where the camera housing is, or where we pretend it is.
struct NotchGeometry: Equatable {
    var hasNotch: Bool
    /// Size of the real notch, or of the virtual one drawn on displays without it.
    var size: CGSize

    static func of(_ screen: NSScreen) -> NotchGeometry {
        let top = screen.safeAreaInsets.top
        if top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            let width = screen.frame.width - left.width - right.width
            if width > 40 {
                return NotchGeometry(hasNotch: true, size: CGSize(width: width, height: top))
            }
        }
        // No camera housing: draw one the size of a MacBook's, as tall as the menu bar.
        let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
        let height = menuBar > 20 && menuBar < 60 ? menuBar : 32
        return NotchGeometry(hasNotch: false, size: CGSize(width: 200, height: max(height, 30)))
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    /// Stable across reboots and re-plugging, unlike the display ID.
    var displayKey: String {
        if let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue(),
           let string = CFUUIDCreateString(nil, uuid) as String? {
            return string
        }
        return "display-\(displayID)"
    }

    var hasNotch: Bool { NotchGeometry.of(self).hasNotch }

    static func withKey(_ key: String) -> NSScreen? {
        key.isEmpty ? nil : screens.first { $0.displayKey == key }
    }

    /// The display notch mode uses when the user has not picked one.
    static var preferredForNotch: NSScreen? {
        screens.first { $0.hasNotch } ?? main ?? screens.first
    }
}
