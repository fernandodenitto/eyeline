import AppKit
import EyelineCore

/// How the script is drawn on one surface.
struct PrompterStyle: Equatable {
    var fontSize: CGFloat = 26
    var lineSpacing: CGFloat = 1.3
    var font: FontChoice = .rounded
    var alignment: TextAlignmentChoice = .leading
    var mirrored = false
    var focusLine = true
    /// Reading line position as a fraction of the surface height.
    var readingLine: CGFloat = 0.28
    var maxColumnWidth: CGFloat = 760
    var horizontalPadding: CGFloat = 22
    /// Space kept clear above the text (the notch's ear strip).
    var topInset: CGFloat = 0
    /// Draw a soft dark halo behind the glyphs, for text over glass.
    var textShadow = false
    /// A click on the text plays or pauses.
    var clickToToggle = false

    /// Height of one line of body text, used for the focus band and wheel steps.
    var lineHeight: CGFloat { (fontSize * 1.2 + fontSize * (lineSpacing - 1)).rounded() }
}

/// A slide/screen cue, measured and ready to draw.
struct CueLayout {
    var pill: NSAttributedString
    var pillRect: CGRect
    var pillColor: NSColor
    var title: NSAttributedString?
    var titleRect: CGRect
    var ruleY: CGFloat
}

/// One block, measured for a given column width.
struct RenderedBlock {
    enum Content {
        case text(NSAttributedString, indent: CGFloat, marker: NSAttributedString?, bar: NSColor?)
        case cue(CueLayout)
    }

    var content: Content
    /// Drawn height, without the gap below.
    var height: CGFloat
    var gapAfter: CGFloat
    var accessibilityText: String
}

/// Document model → attributed text. No layout state: give it a block and a width.
struct BlockRenderer {
    let style: PrompterStyle

    private var size: CGFloat { style.fontSize }
    private let bodyColor = NSColor(white: 1, alpha: 0.90)

    // MARK: Fonts

    func font(size: CGFloat, weight: NSFont.Weight, italic: Bool = false) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        var descriptor = base.fontDescriptor
        switch style.font {
        case .rounded: descriptor = descriptor.withDesign(.rounded) ?? descriptor
        case .serif: descriptor = descriptor.withDesign(.serif) ?? descriptor
        case .standard: break
        }
        if italic {
            descriptor = descriptor.withSymbolicTraits(descriptor.symbolicTraits.union(.italic))
        }
        return NSFont(descriptor: descriptor, size: size) ?? base
    }

    private func paragraphStyle(headIndent: CGFloat = 0, forceLeading: Bool = false) -> NSMutableParagraphStyle {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = (size * (style.lineSpacing - 1)).rounded()
        paragraph.alignment = (style.alignment == .center && !forceLeading) ? .center : .left
        paragraph.headIndent = headIndent
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.hyphenationFactor = 0
        return paragraph
    }

    // MARK: Inline runs

    func attributed(
        _ runs: [InlineRun],
        size: CGFloat? = nil,
        weight: NSFont.Weight = .medium,
        color: NSColor? = nil,
        italic: Bool = false,
        paragraph: NSParagraphStyle? = nil
    ) -> NSMutableAttributedString {
        let size = size ?? self.size
        let color = color ?? bodyColor
        let result = NSMutableAttributedString()
        for run in runs {
            var attributes: [NSAttributedString.Key: Any] = [:]
            let isItalic = italic || run.style.contains(.italic) || run.style.contains(.direction)
            var runColor = color
            var runWeight = weight

            if run.style.contains(.bold) {
                // Stress words: clearly heavier and a touch warmer than the body text.
                runWeight = .heavy
                runColor = Theme.stressNS
            }
            if run.style.contains(.direction) {
                runColor = NSColor(white: 1, alpha: 0.45)
                runWeight = .regular
            }
            if run.style.contains(.code) {
                let weight: NSFont.Weight = run.style.contains(.bold) ? .bold : .medium
                attributes[.font] = NSFont.monospacedSystemFont(ofSize: (size * 0.90).rounded(), weight: weight)
                attributes[.foregroundColor] = run.style.contains(.direction)
                    ? Theme.codeNS.withAlphaComponent(0.5)
                    : Theme.codeNS
            } else {
                attributes[.font] = font(size: size, weight: runWeight, italic: isItalic)
                attributes[.foregroundColor] = runColor
            }
            result.append(NSAttributedString(string: run.text, attributes: attributes))
        }
        result.addAttribute(.paragraphStyle, value: paragraph ?? paragraphStyle(), range: NSRange(location: 0, length: result.length))
        return result
    }

    static func height(of text: NSAttributedString, width: CGFloat) -> CGFloat {
        guard text.length > 0, width > 0 else { return 0 }
        let rect = text.boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        return rect.height.rounded(.up)
    }

    // MARK: Blocks

    func render(_ block: Block, width: CGFloat) -> RenderedBlock {
        let paragraphGap = (size * 0.85).rounded()
        switch block.kind {
        case .paragraph(let runs):
            let text = attributed(runs)
            return RenderedBlock(
                content: .text(text, indent: 0, marker: nil, bar: nil),
                height: Self.height(of: text, width: width), gapAfter: paragraphGap,
                accessibilityText: block.plainText)

        case .heading(let level, let runs):
            let scale: CGFloat = level <= 1 ? 1.15 : 0.82
            let text = attributed(
                runs.map { InlineRun(level <= 1 ? $0.text : $0.text.uppercased(), $0.style.subtracting(.bold)) },
                size: (size * scale).rounded(), weight: .bold, color: Theme.amberNS.withAlphaComponent(0.92))
            if level > 1 {
                text.addAttribute(.kern, value: size * 0.05, range: NSRange(location: 0, length: text.length))
            }
            return RenderedBlock(
                content: .text(text, indent: 0, marker: nil, bar: nil),
                height: Self.height(of: text, width: width), gapAfter: (size * 0.5).rounded(),
                accessibilityText: block.plainText)

        case .quote(let runs):
            let indent = (size * 0.7).rounded()
            let text = attributed(runs, color: NSColor(white: 1, alpha: 0.78), paragraph: paragraphStyle(forceLeading: true))
            return RenderedBlock(
                content: .text(text, indent: indent, marker: nil, bar: Theme.amberNS.withAlphaComponent(0.7)),
                height: Self.height(of: text, width: width - indent), gapAfter: paragraphGap,
                accessibilityText: block.plainText)

        case .listItem(let marker, let runs):
            let markerText = NSAttributedString(string: marker, attributes: [
                .font: font(size: size, weight: .bold),
                .foregroundColor: Theme.amberNS.withAlphaComponent(0.9),
            ])
            let indent = max((size * 1.1).rounded(), markerText.size().width.rounded(.up) + size * 0.35)
            let text = attributed(runs, paragraph: paragraphStyle(forceLeading: true))
            return RenderedBlock(
                content: .text(text, indent: indent, marker: markerText, bar: nil),
                height: Self.height(of: text, width: width - indent), gapAfter: (size * 0.45).rounded(),
                accessibilityText: block.plainText)

        case .tableRow(let cells, let isHeader):
            let text = tableRow(cells, isHeader: isHeader)
            let indent = (size * 0.7).rounded()
            return RenderedBlock(
                content: .text(text, indent: indent, marker: nil, bar: NSColor(white: 1, alpha: isHeader ? 0.0 : 0.22)),
                height: Self.height(of: text, width: width - indent), gapAfter: (size * 0.45).rounded(),
                accessibilityText: block.plainText)

        case .code(let code, _):
            let indent = (size * 0.7).rounded()
            let paragraph = paragraphStyle(forceLeading: true)
            paragraph.lineSpacing = (size * 0.12).rounded()
            let text = NSAttributedString(string: code, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: (size * 0.78).rounded(), weight: .medium),
                .foregroundColor: Theme.codeNS,
                .paragraphStyle: paragraph,
            ])
            return RenderedBlock(
                content: .text(text, indent: indent, marker: nil, bar: Theme.codeNS.withAlphaComponent(0.45)),
                height: Self.height(of: text, width: width - indent), gapAfter: paragraphGap,
                accessibilityText: block.plainText)

        case .cue(let cue):
            let layout = cueLayout(cue, width: width)
            return RenderedBlock(
                content: .cue(layout),
                height: max(layout.pillRect.maxY, layout.titleRect.maxY), gapAfter: (size * 0.6).rounded(),
                accessibilityText: "Cue: \(cue.summary)")
        }
    }

    /// A table row reads as "**First cell** — second · third".
    private func tableRow(_ cells: [[InlineRun]], isHeader: Bool) -> NSAttributedString {
        let paragraph = paragraphStyle(forceLeading: true)
        if isHeader {
            let joined = cells.map { $0.map(\.text).joined().uppercased() }.filter { !$0.isEmpty }.joined(separator: "  ·  ")
            return NSAttributedString(string: joined, attributes: [
                .font: font(size: (size * 0.62).rounded(), weight: .semibold),
                .foregroundColor: NSColor(white: 1, alpha: 0.5),
                .kern: size * 0.04,
                .paragraphStyle: paragraph,
            ])
        }
        let result = NSMutableAttributedString()
        let separatorAttributes: [NSAttributedString.Key: Any] = [
            .font: font(size: size, weight: .regular),
            .foregroundColor: NSColor(white: 1, alpha: 0.4),
        ]
        for (index, cell) in cells.enumerated() where !cell.isEmpty {
            if result.length > 0 {
                result.append(NSAttributedString(string: index == 1 ? "  —  " : "  ·  ", attributes: separatorAttributes))
            }
            let weight: NSFont.Weight = index == 0 ? .bold : .medium
            result.append(attributed(cell, weight: weight, paragraph: paragraph))
        }
        result.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: result.length))
        return result
    }

    private func cueLayout(_ cue: Cue, width: CGFloat) -> CueLayout {
        let color: NSColor
        let pill = NSMutableAttributedString()
        let labelFont = font(size: max((size * 0.46).rounded(), 10), weight: .heavy)
        let numberFont = font(size: (size * 0.80).rounded(), weight: .heavy)
        let ink = NSColor(white: 0.05, alpha: 1)

        switch cue.kind {
        case .slide:
            color = Theme.amberNS
            let label = (cue.slideLabel?.contains("–") == true) ? "SLIDES " : "SLIDE "
            pill.append(NSAttributedString(string: label, attributes: [
                .font: labelFont, .foregroundColor: ink.withAlphaComponent(0.75), .kern: size * 0.03,
                .baselineOffset: size * 0.10,
            ]))
            pill.append(NSAttributedString(string: cue.slideLabel ?? "", attributes: [.font: numberFont, .foregroundColor: ink]))
        case .screen:
            color = Theme.skyNS
            pill.append(NSAttributedString(string: "SCREEN", attributes: [
                .font: labelFont, .foregroundColor: ink.withAlphaComponent(0.85), .kern: size * 0.03,
            ]))
        case .other:
            color = NSColor(white: 0.78, alpha: 1)
            pill.append(NSAttributedString(string: "CUE", attributes: [
                .font: labelFont, .foregroundColor: ink.withAlphaComponent(0.85), .kern: size * 0.03,
            ]))
        }

        let ruleSpace = (size * 0.35).rounded()
        let padX = (size * 0.38).rounded()
        let textSize = pill.size()
        let pillHeight = max((size * 1.12).rounded(), textSize.height.rounded(.up))
        let pillWidth = (textSize.width + padX * 2).rounded(.up)
        var pillRect = CGRect(x: 0, y: ruleSpace, width: pillWidth, height: pillHeight)

        var title: NSAttributedString?
        var titleRect = CGRect.zero
        if !cue.title.isEmpty {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byWordWrapping
            paragraph.lineSpacing = 1
            let text = attributed(
                InlineParser.parse(cue.title), size: (size * 0.62).rounded(), weight: .semibold,
                color: color.withAlphaComponent(0.95), paragraph: paragraph)
            let gap = (size * 0.4).rounded()
            let available = max(width - pillWidth - gap, 60)
            let bounds = text.boundingRect(
                with: CGSize(width: available, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading])
            let titleHeight = bounds.height.rounded(.up)
            let titleY = ruleSpace + max((pillHeight - titleHeight) / 2, 0).rounded()
            titleRect = CGRect(x: pillWidth + gap, y: titleY, width: available, height: titleHeight)
            title = text

            if style.alignment == .center {
                let used = pillWidth + gap + bounds.width.rounded(.up)
                let shift = max(((width - used) / 2).rounded(), 0)
                pillRect.origin.x += shift
                titleRect.origin.x += shift
            }
        } else if style.alignment == .center {
            pillRect.origin.x = ((width - pillWidth) / 2).rounded()
        }

        return CueLayout(pill: pill, pillRect: pillRect, pillColor: color, title: title, titleRect: titleRect, ruleY: 0)
    }
}
