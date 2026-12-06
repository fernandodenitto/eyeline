import AppKit
import EyelineCore

extension RenderedBlock {
    /// Draws the block in a top-left-origin coordinate space of the given size.
    func draw(size: CGSize, mirrored: Bool, in context: CGContext) {
        if mirrored {
            context.translateBy(x: size.width, y: 0)
            context.scaleBy(x: -1, y: 1)
        }
        let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        switch content {
        case .text(let text, let indent, let marker, let bar):
            if let bar {
                bar.setFill()
                NSBezierPath(roundedRect: CGRect(x: 0, y: 2, width: 3, height: max(size.height - 4, 0)), xRadius: 1.5, yRadius: 1.5).fill()
            }
            marker?.draw(at: CGPoint(x: 0, y: 0))
            text.draw(with: CGRect(x: indent, y: 0, width: size.width - indent, height: size.height), options: options)

        case .cue(let cue):
            // A hairline across the column says "something changes here".
            NSColor(white: 1, alpha: 0.16).setFill()
            CGRect(x: 0, y: cue.ruleY, width: size.width, height: 1).fill()

            cue.pillColor.setFill()
            let radius = min(cue.pillRect.height / 2, 9)
            NSBezierPath(roundedRect: cue.pillRect, xRadius: radius, yRadius: radius).fill()
            let pillSize = cue.pill.size()
            cue.pill.draw(at: CGPoint(
                x: cue.pillRect.midX - pillSize.width / 2,
                y: cue.pillRect.midY - pillSize.height / 2))
            cue.title?.draw(with: cue.titleRect, options: options)
        }
    }

    /// Rasterises the block once. Scrolling then only moves the resulting bitmap, which
    /// is what keeps a long take cheap while a screen recorder is running.
    func image(size: CGSize, scale: CGFloat, mirrored: Bool, shadow: Bool = false) -> CGImage? {
        let pixelWidth = Int((size.width * scale).rounded(.up))
        let pixelHeight = Int((size.height * scale).rounded(.up))
        guard pixelWidth > 0, pixelHeight > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: pixelWidth, height: pixelHeight, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        // Flip to a top-left origin so text lays out downwards.
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)

        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        if shadow {
            // Baked into the bitmap, so it costs nothing while scrolling.
            context.setShadow(offset: .zero, blur: 5 * scale, color: NSColor(white: 0, alpha: 0.85).cgColor)
        }
        draw(size: size, mirrored: mirrored, in: context)
        NSGraphicsContext.current = previous
        return context.makeImage()
    }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// The scrolling script. It lays the document out for its own width, follows the engine's
/// position every frame through a display link, and turns wheel/trackpad scrolling back
/// into engine positions.
final class PrompterTextView: NSView {
    private(set) var document = ScriptDocument.empty
    private(set) var style = PrompterStyle()
    private weak var engine: PrompterEngine?

    /// Static, carries the fade mask.
    private let maskHost = FlippedView()
    /// Parent of the block layers. Scrolling only changes its position: compositing, with
    /// no layout pass and no redraw per frame.
    private let content = CALayer()
    private let marker = CALayer()
    private let fadeMask = CAGradientLayer()

    private var rendered: [RenderedBlock] = []
    private var frames: [CGRect] = []
    private var timeline = LayoutTimeline.empty
    private var live: [Int: CALayer] = [:]
    private var laidOutWidth: CGFloat = -1
    private var decoratedSize = CGSize(width: -1, height: -1)
    private var liveCheckedAt: CGFloat = -.greatestFiniteMagnitude
    private var position = 0.0
    private var link: CADisplayLink?
    private var wantsTicking = false

    private static let noActions: [String: any CAAction] = [
        "position": NSNull(), "bounds": NSNull(), "contents": NSNull(), "hidden": NSNull(),
        "opacity": NSNull(), "sublayers": NSNull(), "onOrderIn": NSNull(), "onOrderOut": NSNull(),
    ]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        maskHost.wantsLayer = true
        maskHost.layer?.masksToBounds = true
        addSubview(maskHost)

        content.anchorPoint = .zero
        content.actions = Self.noActions
        maskHost.layer?.addSublayer(content)

        fadeMask.startPoint = CGPoint(x: 0.5, y: 0)
        fadeMask.endPoint = CGPoint(x: 0.5, y: 1)
        fadeMask.actions = Self.noActions
        maskHost.layer?.mask = fadeMask

        marker.backgroundColor = Theme.amberNS.cgColor
        marker.cornerRadius = 1.5
        marker.actions = Self.noActions
        layer?.addSublayer(marker)

        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel("Script")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    override func accessibilityValue() -> Any? {
        guard let index = document.blockIndex(at: position), rendered.indices.contains(index) else { return nil }
        return rendered[index].accessibilityText
    }

    // MARK: Configuration

    func configure(document: ScriptDocument, style: PrompterStyle, engine: PrompterEngine) {
        if self.engine !== engine {
            self.engine?.detach(self)
            self.engine = engine
            engine.attach(self)
        }
        let documentChanged = document != self.document
        let styleChanged = style != self.style
        guard documentChanged || styleChanged else { return }
        self.document = document
        self.style = style
        invalidateLayout()
        // The engine's position may have been remapped for the new document.
        position = engine.position
    }

    private func invalidateLayout() {
        laidOutWidth = -1
        decoratedSize = CGSize(width: -1, height: -1)
        needsLayout = true
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        // Moved to a display with a different pixel density: re-rasterise.
        invalidateLayout()
    }

    // MARK: Layout

    private var columnWidth: CGFloat {
        max(min(bounds.width - style.horizontalPadding * 2, style.maxColumnWidth), 80)
    }

    private var columnX: CGFloat {
        ((bounds.width - columnWidth) / 2).rounded()
    }

    private var readingLineY: CGFloat {
        let area = bounds.height - style.topInset
        let y = style.topInset + area * style.readingLine
        return max(y, style.topInset + style.lineHeight * 0.6).rounded()
    }

    private var scale: CGFloat {
        window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    }

    override func layout() {
        super.layout()
        let needsBlocks = abs(bounds.width - laidOutWidth) > 0.5
        guard needsBlocks || bounds.size != decoratedSize else { return }
        decoratedSize = bounds.size
        maskHost.frame = bounds
        if needsBlocks {
            relayoutBlocks()
        }
        updateDecorations()
        liveCheckedAt = -.greatestFiniteMagnitude
        applyPosition()
    }

    private func relayoutBlocks() {
        laidOutWidth = bounds.width
        let width = columnWidth
        let renderer = BlockRenderer(style: style)
        rendered = document.blocks.map { renderer.render($0, width: width) }

        var heights: [Double] = []
        frames = []
        var y: CGFloat = 0
        for (index, block) in rendered.enumerated() {
            // A cue gets extra air above it unless it opens the script.
            let lead: CGFloat = (index > 0 && isCue(block)) ? (style.fontSize * 0.35).rounded() : 0
            frames.append(CGRect(x: 0, y: y + lead, width: width, height: block.height))
            let extent = lead + block.height + block.gapAfter
            heights.append(Double(extent))
            y += extent
        }
        timeline = LayoutTimeline(heights: heights, weights: document.blocks.map(\.weight))

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in live.values { layer.removeFromSuperlayer() }
        live.removeAll()
        content.bounds = CGRect(x: 0, y: 0, width: width, height: max(CGFloat(timeline.contentHeight), 1))
        CATransaction.commit()
    }

    private func isCue(_ block: RenderedBlock) -> Bool {
        if case .cue = block.content { return true }
        return false
    }

    private func updateDecorations() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let height = max(bounds.height, 1)
        let line = readingLineY
        fadeMask.frame = maskHost.bounds

        // Alpha stops from top to bottom. With the focus line on, the line being read is
        // at full brightness and everything else steps back.
        let dim: CGFloat = style.focusLine ? 0.45 : 1
        let band = style.lineHeight * 0.95
        let edge: CGFloat = min(18, height * 0.08)
        var stops: [(CGFloat, CGFloat)] = [(style.topInset, 0)]
        if style.focusLine {
            stops.append((max(line - band - style.lineHeight * 0.9, style.topInset + 1), dim))
            stops.append((line - band * 0.62, 1))
            stops.append((line + band * 0.62, 1))
            stops.append((line + band + style.lineHeight * 1.6, dim))
        } else {
            stops.append((style.topInset + edge, 1))
        }
        stops.append((height - edge * 1.6, dim))
        stops.append((height, 0))

        var locations: [NSNumber] = []
        var colors: [CGColor] = []
        var previous: CGFloat = 0
        for (y, alpha) in stops {
            let location = min(max(y / height, previous), 1)
            previous = location
            locations.append(NSNumber(value: Double(location)))
            colors.append(NSColor(white: 1, alpha: alpha).cgColor)
        }
        fadeMask.locations = locations
        fadeMask.colors = colors

        // Just outside the text column, on the side where lines begin.
        let markerHeight = (style.lineHeight * 0.72).rounded()
        let x: CGFloat = style.mirrored
            ? min(columnX + columnWidth + 9, bounds.width - 7)
            : max(columnX - 12, 4)
        marker.frame = CGRect(x: x, y: line - markerHeight / 2, width: 3, height: markerHeight)
        marker.isHidden = !style.focusLine || document.isEmpty

        CATransaction.commit()
    }

    // MARK: Position

    func setPosition(_ newPosition: Double) {
        position = newPosition
        applyPosition()
    }

    private func applyPosition() {
        guard laidOutWidth >= 0 else { return }
        let offset = CGFloat(timeline.offset(for: position))
        // The first line of the block at `position` sits centred on the reading line.
        let originY = readingLineY - style.lineHeight * 0.5 - offset

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        content.position = CGPoint(x: columnX, y: originY)
        updateLiveBlocks(visibleTop: -originY, visibleBottom: -originY + bounds.height)
        CATransaction.commit()
    }

    /// Keeps bitmaps only for blocks near the visible area.
    private func updateLiveBlocks(visibleTop: CGFloat, visibleBottom: CGFloat) {
        guard !frames.isEmpty else { return }
        // Re-evaluate only after scrolling a fair distance; the margin covers the rest.
        if abs(visibleTop - liveCheckedAt) < 80 { return }
        liveCheckedAt = visibleTop
        let margin = max(bounds.height * 0.6, 240)
        let top = visibleTop - margin
        let bottom = visibleBottom + margin
        var wanted = Set<Int>()
        var index = timeline.blockIndex(atOffset: Double(max(top, 0))) ?? 0
        while index < frames.count, frames[index].minY <= bottom {
            if frames[index].maxY >= top { wanted.insert(index) }
            index += 1
        }
        for (key, layer) in live where !wanted.contains(key) {
            layer.removeFromSuperlayer()
            live[key] = nil
        }
        let scale = self.scale
        for key in wanted where live[key] == nil {
            let frame = frames[key]
            let layer = CALayer()
            layer.actions = Self.noActions
            layer.anchorPoint = .zero
            layer.bounds = CGRect(origin: .zero, size: frame.size)
            layer.position = frame.origin
            layer.contentsScale = scale
            layer.contentsGravity = .resize
            layer.contents = rendered[key].image(
                size: frame.size, scale: scale, mirrored: style.mirrored, shadow: style.textShadow)
            content.addSublayer(layer)
            live[key] = layer
        }
    }

    // MARK: Frame clock

    func setTicking(_ ticking: Bool) {
        wantsTicking = ticking
        updateLink()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateLink()
        if window != nil, let engine {
            setPosition(engine.position)
        }
    }

    private func updateLink() {
        if wantsTicking, window != nil {
            if link == nil {
                let newLink = displayLink(target: self, selector: #selector(step(_:)))
                newLink.add(to: .main, forMode: .common)
                link = newLink
            }
        } else {
            link?.invalidate()
            link = nil
        }
    }

    @objc private func step(_ link: CADisplayLink) {
        engine?.tick(link.targetTimestamp)
    }

    func tearDown() {
        link?.invalidate()
        link = nil
        engine?.detach(self)
        engine = nil
    }

    // MARK: Click to play or pause (opt-in)

    /// Set by the surface that owns this view. Called for a click that was not a drag.
    var onClick: (() -> Void)?
    private var mouseDownLocation: CGPoint?

    private var handlesClicks: Bool { style.clickToToggle && onClick != nil }

    /// Clicks count even though the panel is never the key window.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// With click-to-toggle off, dragging the text still moves the floating panel.
    override var mouseDownCanMoveWindow: Bool { !handlesClicks }

    override func mouseDown(with event: NSEvent) {
        guard handlesClicks else { return super.mouseDown(with: event) }
        mouseDownLocation = event.locationInWindow
    }

    override func mouseUp(with event: NSEvent) {
        guard handlesClicks, let start = mouseDownLocation else { return super.mouseUp(with: event) }
        mouseDownLocation = nil
        let end = event.locationInWindow
        if hypot(end.x - start.x, end.y - start.y) < 4 { onClick?() }
    }

    // MARK: Manual scrolling

    override func scrollWheel(with event: NSEvent) {
        guard let engine, !timeline.isEmpty else { return }
        var delta = event.scrollingDeltaY
        if !event.hasPreciseScrollingDeltas {
            delta *= style.lineHeight * 0.6
        }
        guard delta != 0 else { return }
        let offset = timeline.offset(for: engine.position) - Double(delta)
        engine.scroll(to: timeline.position(forOffset: offset))
    }
}
