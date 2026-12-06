import AppKit
import SwiftUI

/// A panel that never activates the app, so the browser being recorded keeps focus.
final class PrompterPanel: NSPanel {
    var allowsKey = false
    var keyHandler: ((NSEvent) -> Bool)?

    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }

    /// Borderless panels may sit over the menu bar; do not let AppKit push them down.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        styleMask.contains(.titled) ? super.constrainFrameRect(frameRect, to: screen) : frameRect
    }

    override func keyDown(with event: NSEvent) {
        if keyHandler?(event) != true {
            super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        if let event = NSApp.currentEvent, keyHandler?(event) == true { return }
        super.cancelOperation(sender)
    }
}

/// Hosts a prompter surface. Clicks land on the first try even though the panel never
/// becomes key, and pointer hover is reported whether or not Eyeline is the active app.
final class PrompterHostingView<Content: View>: NSHostingView<Content> {
    var hover: HoverState?
    /// Transparent margins that should not count as "over the prompter".
    var hoverMargin: (side: CGFloat, bottom: CGFloat) = (0, 0) {
        didSet { updateTrackingAreas() }
    }
    private var hoverArea: NSTrackingArea?

    required init(rootView: Content) {
        super.init(rootView: rootView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        var rect = bounds.insetBy(dx: hoverMargin.side, dy: 0)
        rect.size.height -= hoverMargin.bottom
        if !isFlipped { rect.origin.y += hoverMargin.bottom }
        let area = NSTrackingArea(rect: rect, options: [.mouseEnteredAndExited, .activeAlways], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        hover?.pointerEntered()
    }

    override func mouseExited(with event: NSEvent) {
        hover?.pointerExited()
    }
}

/// Creates and places the prompter surfaces and the floating remote.
final class PrompterWindows {
    private unowned let model: AppModel
    private let notchState = NotchState()
    private var notchPanel: PrompterPanel?
    private var floatingPanel: PrompterPanel?
    private var fullScreenPanel: PrompterPanel?
    private var remotePanel: PrompterPanel?
    private var floatingGlass: NSGlassEffectView?
    private let hover = HoverState()
    private(set) var activeMode: PrompterMode?
    private var observers: [NSObjectProtocol] = []
    private var isRestoringFrame = false

    /// Margin around the island so its shadow is not clipped by the window.
    private let notchMargin: CGFloat = 40

    init(model: AppModel) {
        self.model = model
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        })
    }

    private static var overlayLevel: NSWindow.Level {
        NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)
    }

    // MARK: Show / hide

    func show(mode: PrompterMode) {
        if let activeMode, activeMode != mode {
            hide(animated: false)
        }
        activeMode = mode
        switch mode {
        case .notch: showNotch()
        case .floating: showFloating()
        case .fullScreen: showFullScreen()
        }
        applyWindowFlags()
    }

    func hide(animated: Bool = true) {
        guard let mode = activeMode else { return }
        activeMode = nil
        switch mode {
        case .notch:
            guard let panel = notchPanel else { return }
            if animated {
                withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { notchState.expanded = false }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.42) { [weak self] in
                    guard let self, self.activeMode != .notch else { return }
                    panel.orderOut(nil)
                }
            } else {
                notchState.expanded = false
                panel.orderOut(nil)
            }
        case .floating:
            saveFloatingFrame()
            floatingPanel?.orderOut(nil)
        case .fullScreen:
            fullScreenPanel?.orderOut(nil)
        }
    }

    func preferencesChanged() {
        applyWindowFlags()
        if activeMode == .notch { layoutNotch(animated: true) }
        if activeMode == .fullScreen, let panel = fullScreenPanel, let screen = fullScreenScreen {
            if panel.frame != screen.frame { panel.setFrame(screen.frame, display: true) }
        }
        floatingPanel?.backgroundColor = floatingBackgroundColor
        floatingGlass?.isHidden = model.prefs.floatingBackground != .glass
    }

    private var floatingBackgroundColor: NSColor {
        model.prefs.floatingBackground == .glass
            ? .clear
            : NSColor.black.withAlphaComponent(model.prefs.floatingOpacity)
    }

    private func screensChanged() {
        switch activeMode {
        case .notch: layoutNotch(animated: false)
        case .fullScreen:
            if let screen = fullScreenScreen { fullScreenPanel?.setFrame(screen.frame, display: true) }
        case .floating:
            if let panel = floatingPanel, !NSScreen.screens.contains(where: { $0.frame.intersects(panel.frame) }) {
                restoreFloatingFrame(panel)
            }
        case nil: break
        }
    }

    private func applyWindowFlags() {
        let prefs = model.prefs
        for panel in [notchPanel, floatingPanel, fullScreenPanel, remotePanel].compactMap({ $0 }) {
            panel.sharingType = prefs.hideFromCapture ? .none : .readOnly
        }
        notchPanel?.ignoresMouseEvents = prefs.clickThrough
        floatingPanel?.ignoresMouseEvents = prefs.clickThrough
    }

    private func makeHosting<Content: View>(_ view: Content, tracksHover: Bool = true) -> PrompterHostingView<Content> {
        let hosting = PrompterHostingView(rootView: view)
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        if tracksHover { hosting.hover = hover }
        return hosting
    }

    private func configureOverlay(_ panel: PrompterPanel, level: NSWindow.Level) {
        // Order matters: `isFloatingPanel` resets the level to `.floating`.
        panel.isFloatingPanel = true
        panel.level = level
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.animationBehavior = .none
        panel.isExcludedFromWindowsMenu = true
        panel.setAccessibilityTitle("Eyeline prompter")
    }

    // MARK: Notch

    var notchScreen: NSScreen? {
        NSScreen.withKey(model.prefs.notchDisplay) ?? NSScreen.preferredForNotch
    }

    private func showNotch() {
        let panel: PrompterPanel
        if let existing = notchPanel {
            panel = existing
        } else {
            panel = PrompterPanel(
                contentRect: CGRect(x: 0, y: 0, width: 600, height: 340),
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            configureOverlay(panel, level: Self.overlayLevel)
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.isMovable = false
            let hosting = makeHosting(NotchSurface(model: model, engine: model.engine, state: notchState, hover: hover))
            hosting.hoverMargin = (notchMargin, notchMargin)
            panel.contentView = hosting
            notchPanel = panel
        }
        layoutNotch(animated: false)
        panel.orderFrontRegardless()
        // Grow out of the notch on the next run loop turn, once the collapsed state is on screen.
        DispatchQueue.main.async { [notchState] in
            withAnimation(.spring(response: 0.46, dampingFraction: 0.74)) {
                notchState.expanded = true
            }
        }
    }

    private func layoutNotch(animated: Bool) {
        guard let panel = notchPanel, let screen = notchScreen else { return }
        let geometry = NotchGeometry.of(screen)
        let prefs = model.prefs
        let width = min(max(prefs.notchWidth, geometry.size.width + 120), screen.frame.width - 40)
        let height = min(max(prefs.notchHeight, geometry.size.height + 90), screen.frame.height - 80)
        let size = CGSize(width: width + NotchState.flare * 2, height: height)

        let apply = {
            self.notchState.notch = geometry
            self.notchState.size = size
        }
        if animated, notchState.expanded {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85), apply)
        } else {
            apply()
        }

        let frame = CGRect(
            x: (screen.frame.midX - size.width / 2 - notchMargin).rounded(),
            y: screen.frame.maxY - size.height - notchMargin,
            width: size.width + notchMargin * 2,
            height: size.height + notchMargin)
        if panel.frame != frame {
            panel.setFrame(frame, display: true)
        }
    }

    // MARK: Floating

    private func showFloating() {
        let panel: PrompterPanel
        if let existing = floatingPanel {
            panel = existing
        } else {
            panel = PrompterPanel(
                contentRect: CGRect(x: 0, y: 0, width: 760, height: 380),
                styleMask: [.titled, .fullSizeContentView, .resizable, .nonactivatingPanel],
                backing: .buffered, defer: false)
            configureOverlay(panel, level: .statusBar)
            panel.titleVisibility = .hidden
            panel.titlebarAppearsTransparent = true
            panel.standardWindowButton(.closeButton)?.isHidden = true
            panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
            panel.standardWindowButton(.zoomButton)?.isHidden = true
            panel.isMovableByWindowBackground = true
            panel.hasShadow = true
            panel.minSize = CGSize(width: 320, height: 160)
            panel.appearance = NSAppearance(named: .darkAqua)
            // AppKit glass behind the SwiftUI surface: a SwiftUI glassEffect as the root
            // background of a resizable hosting view never settles its layout.
            let container = NSView(frame: CGRect(x: 0, y: 0, width: 760, height: 380))
            let glass = NSGlassEffectView(frame: container.bounds)
            glass.autoresizingMask = [.width, .height]
            glass.cornerRadius = 22
            // Smoked, so white text keeps its contrast over a bright window.
            glass.tintColor = NSColor.black.withAlphaComponent(0.5)
            let hosting = makeHosting(PanelSurface(model: model, engine: model.engine, hover: hover, mode: .floating))
            hosting.frame = container.bounds
            hosting.autoresizingMask = [.width, .height]
            container.addSubview(glass)
            // The glass alone goes pale over a white window; this keeps white text readable.
            let smoke = NSView(frame: container.bounds)
            smoke.autoresizingMask = [.width, .height]
            smoke.wantsLayer = true
            smoke.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.42).cgColor
            smoke.layer?.cornerRadius = 22
            smoke.layer?.cornerCurve = .continuous
            glass.contentView = smoke
            container.addSubview(hosting)
            panel.contentView = container
            floatingGlass = glass
            floatingPanel = panel

            for name in [NSWindow.didMoveNotification, NSWindow.didEndLiveResizeNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: panel, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.saveFloatingFrame() }
                })
            }
        }
        panel.backgroundColor = floatingBackgroundColor
        floatingGlass?.isHidden = model.prefs.floatingBackground != .glass
        restoreFloatingFrame(panel)
        panel.orderFrontRegardless()
    }

    private func restoreFloatingFrame(_ panel: NSPanel) {
        isRestoringFrame = true
        defer { isRestoringFrame = false }
        let prefs = model.prefs
        let screen = NSScreen.withKey(prefs.floatingLastDisplay) ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return }
        if let stored = prefs.floatingFrames[screen.displayKey] {
            let frame = NSRectFromString(stored)
            if frame.width >= 320, frame.height >= 160, screen.frame.intersects(frame) {
                panel.setFrame(frame, display: true)
                return
            }
        }
        let visible = screen.visibleFrame
        let size = CGSize(width: min(760, visible.width - 80), height: min(380, visible.height - 80))
        panel.setFrame(CGRect(
            x: (visible.midX - size.width / 2).rounded(), y: visible.maxY - size.height - 24,
            width: size.width, height: size.height), display: true)
    }

    private func saveFloatingFrame() {
        guard !isRestoringFrame, let panel = floatingPanel, panel.isVisible, let screen = panel.screen else { return }
        let key = screen.displayKey
        let value = NSStringFromRect(panel.frame)
        guard model.prefs.floatingFrames[key] != value || model.prefs.floatingLastDisplay != key else { return }
        model.prefs.floatingFrames[key] = value
        model.prefs.floatingLastDisplay = key
    }

    // MARK: Remote

    /// A small always-on-top pill with the transport controls, for a second display.
    func setRemoteVisible(_ visible: Bool) {
        guard visible else {
            remotePanel?.orderOut(nil)
            return
        }
        let panel: PrompterPanel
        if let existing = remotePanel {
            panel = existing
        } else {
            panel = PrompterPanel(
                contentRect: CGRect(x: 0, y: 0, width: 480, height: 56),
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            configureOverlay(panel, level: .statusBar)
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.isMovableByWindowBackground = true
            let hosting = makeHosting(RemotePill(model: model, engine: model.engine), tracksHover: false)
            panel.contentView = hosting
            let size = hosting.fittingSize
            panel.setContentSize(CGSize(width: max(size.width, 200), height: max(size.height, 44)))
            panel.setAccessibilityTitle("Eyeline remote")
            remotePanel = panel
            observers.append(NotificationCenter.default.addObserver(
                forName: NSWindow.didMoveNotification, object: panel, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.saveRemoteOrigin() }
            })
        }
        let stored = NSPointFromString(model.prefs.remoteOrigin)
        let storedFrame = CGRect(origin: stored, size: panel.frame.size)
        if !model.prefs.remoteOrigin.isEmpty, NSScreen.screens.contains(where: { $0.frame.intersects(storedFrame) }) {
            panel.setFrameOrigin(stored)
        } else if let screen = NSScreen.main {
            let visibleFrame = screen.visibleFrame
            panel.setFrameOrigin(CGPoint(x: (visibleFrame.midX - panel.frame.width / 2).rounded(), y: visibleFrame.minY + 40))
        }
        applyWindowFlags()
        panel.ignoresMouseEvents = false
        panel.orderFrontRegardless()
    }

    private func saveRemoteOrigin() {
        guard let panel = remotePanel, panel.isVisible else { return }
        let value = NSStringFromPoint(panel.frame.origin)
        if model.prefs.remoteOrigin != value { model.prefs.remoteOrigin = value }
    }

    // MARK: Full screen

    private var fullScreenScreen: NSScreen? {
        NSScreen.withKey(model.prefs.fullScreenDisplay) ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func showFullScreen() {
        guard let screen = fullScreenScreen else { return }
        let panel: PrompterPanel
        if let existing = fullScreenPanel {
            panel = existing
        } else {
            panel = PrompterPanel(
                contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered, defer: false)
            configureOverlay(panel, level: Self.overlayLevel)
            panel.backgroundColor = .black
            panel.isOpaque = true
            panel.hasShadow = false
            panel.allowsKey = true
            panel.becomesKeyOnlyIfNeeded = false
            panel.contentView = makeHosting(PanelSurface(model: model, engine: model.engine, hover: hover, mode: .fullScreen))
            panel.keyHandler = { [weak self] event in
                self?.handleFullScreenKey(event) ?? false
            }
            fullScreenPanel = panel
        }
        panel.setFrame(screen.frame, display: true)
        panel.makeKeyAndOrderFront(nil)
    }

    /// Keys that work without modifiers while the full-screen prompter has focus.
    private func handleFullScreenKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return false }
        let flags = event.modifierFlags.intersection([.command, .control, .option])
        guard flags.isEmpty else { return false }
        switch event.keyCode {
        case 53: model.hidePrompter() // Esc
        case 49: model.togglePlay(origin: "full-screen key") // Space
        case 126: model.changeSpeed(by: 5)
        case 125: model.changeSpeed(by: -5)
        case 124: model.engine.nextCue()
        case 123: model.engine.previousCue()
        case 51: model.engine.backOneParagraph()
        default: return false
        }
        return true
    }
}
