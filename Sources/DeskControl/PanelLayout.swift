import AppKit

/// Every size and position used by the panel lives here. The panel's width is
/// derived from its content so that it stays compact.
enum PanelLayout {
    // MARK: - Trapezoid

    static let trapezoidHeight: CGFloat = 48
    static let bottomInset: CGFloat = 16
    static let cornerRadius: CGFloat = 8
    static let shadowMarginSide: CGFloat = 16
    static let shadowMarginBottom: CGFloat = 18
    static let shadowBlurRadius: CGFloat = 16
    static let shadowOffset = NSSize(width: 0, height: 6)
    static let outlineWidth: CGFloat = 0.75
    static let edgeGap: CGFloat = 6

    // MARK: - Flat keys

    static let flatKeyWidth: CGFloat = 20
    static let flatKeyHeight: CGFloat = 32
    static let flatKeyGap: CGFloat = 0.5
    static let flatKeyCount = 6
    static let flatLabelFontSize: CGFloat = 13
    static let flatCornerRadius: CGFloat = 4
    static let dividerHeight: CGFloat = 14

    // MARK: - Raised keys

    static let raisedKeyWidth: CGFloat = 36
    static let raisedKeyHeight: CGFloat = 36
    static let raisedKeyGap: CGFloat = 4
    static let raisedCornerRadius: CGFloat = 7
    static let raisedArrowFontSize: CGFloat = 13
    static let raisedPressedInsetFraction: CGFloat = 0.02
    static let raisedPressedOffsetY: CGFloat = 1.5
    static let raisedOutlineWidth: CGFloat = 0.75

    // MARK: - Display

    static let digitWidth: CGFloat = 16
    static let digitHeight: CGFloat = 28
    static let digitSpacing: CGFloat = 1.5
    static let digitCount = 3
    static let unitColumnWidth: CGFloat = 12
    static let unitColumnGap: CGFloat = 2
    static let cmFontSize: CGFloat = 8
    static let cmHeight: CGFloat = 9
    static let directionFontSize: CGFloat = 8
    static let ellipsisFontSize: CGFloat = 11
    static let ellipsisHeight: CGFloat = 9
    static let messageMaxFontSize: CGFloat = 9
    static let messageMinFontSize: CGFloat = 8
    static let messageLineHeight: CGFloat = 9.5

    // MARK: - Groups

    static let groupGap: CGFloat = 4

    // MARK: - Derived widths

    static let flatGroupWidth = CGFloat(flatKeyCount) * flatKeyWidth
        + CGFloat(flatKeyCount - 1) * flatKeyGap
    static let raisedGroupWidth = 2 * raisedKeyWidth + raisedKeyGap
    static let digitAreaWidth = CGFloat(digitCount) * digitWidth
        + CGFloat(digitCount - 1) * digitSpacing
    static let displayWidth = digitAreaWidth + unitColumnGap + unitColumnWidth
    static let contentWidth = flatGroupWidth + groupGap + raisedGroupWidth
        + groupGap + displayWidth

    // MARK: - Derived vertical positions (flipped root coordinates)

    static let flatTop = (trapezoidHeight - flatKeyHeight) / 2
    static let raisedTop = (trapezoidHeight - raisedKeyHeight) / 2
    static let displayTop = (trapezoidHeight - digitHeight) / 2

    // The slanted edges move in by `bottomInset` over the trapezoid's height.
    // Insets keep `edgeGap` between the nearest content corner and the slant.
    static let leftInset = edgeGap
        + bottomInset * (flatTop + flatKeyHeight) / trapezoidHeight
    static let rightInset = edgeGap
        + bottomInset * (displayTop + digitHeight) / trapezoidHeight

    // MARK: - Derived horizontal positions

    static let panelWidth = leftInset + contentWidth + rightInset
    static let contentLeft = shadowMarginSide + leftInset
    static let flatOriginX = contentLeft
    static let raisedOriginX = flatOriginX + flatGroupWidth + groupGap
    static let displayOriginX = raisedOriginX + raisedGroupWidth + groupGap
    static let unitOriginX = displayOriginX + digitAreaWidth + unitColumnGap

    // MARK: - Rects

    static let panelRect = NSRect(
        x: shadowMarginSide,
        y: 0,
        width: panelWidth,
        height: trapezoidHeight
    )

    static let rootSize = NSSize(
        width: panelWidth + 2 * shadowMarginSide,
        height: trapezoidHeight + shadowMarginBottom
    )

    static let displayRect = NSRect(
        x: displayOriginX,
        y: displayTop,
        width: displayWidth,
        height: digitHeight
    )
    static let ellipsisRect = NSRect(
        x: unitOriginX,
        y: displayTop,
        width: unitColumnWidth,
        height: ellipsisHeight
    )

    // The display view draws in its own coordinates.
    static let messageLocalRect = NSRect(
        x: 0,
        y: ellipsisHeight,
        width: displayWidth,
        height: digitHeight - ellipsisHeight
    )
    static let directionLocalRect = NSRect(
        x: digitAreaWidth + unitColumnGap,
        y: ellipsisHeight,
        width: unitColumnWidth,
        height: digitHeight - ellipsisHeight - cmHeight
    )
    static let cmLocalRect = NSRect(
        x: digitAreaWidth + unitColumnGap,
        y: digitHeight - cmHeight,
        width: unitColumnWidth,
        height: cmHeight
    )

    static let upKeyRect = NSRect(
        x: raisedOriginX,
        y: raisedTop,
        width: raisedKeyWidth,
        height: raisedKeyHeight
    )
    static let downKeyRect = NSRect(
        x: raisedOriginX + raisedKeyWidth + raisedKeyGap,
        y: raisedTop,
        width: raisedKeyWidth,
        height: raisedKeyHeight
    )

    // MARK: - Key frames

    static func flatKeyRect(_ index: Int) -> NSRect {
        NSRect(
            x: flatOriginX + CGFloat(index) * (flatKeyWidth + flatKeyGap),
            y: flatTop,
            width: flatKeyWidth,
            height: flatKeyHeight
        )
    }

    static func dividerRect(afterFlatIndex index: Int) -> NSRect {
        NSRect(
            x: flatKeyRect(index).maxX,
            y: flatTop + (flatKeyHeight - dividerHeight) / 2,
            width: flatKeyGap,
            height: dividerHeight
        )
    }

    /// X within the display view, centring one, two or three characters in
    /// the fixed three-digit area.
    static func digitOriginX(characterCount: Int) -> CGFloat {
        let rowWidth = CGFloat(characterCount) * digitWidth
            + CGFloat(max(0, characterCount - 1)) * digitSpacing
        return (digitAreaWidth - rowWidth) / 2
    }

    // MARK: - Messages

    /// Picks the largest condensed font, down to the 8 pt floor, whose word
    /// wrapping fits the display width in at most two lines.
    static func messageLayout(for text: String) -> (lines: [String], font: NSFont) {
        var size = messageMaxFontSize
        while size >= messageMinFontSize - 0.001 {
            let font = NSFont.systemFont(ofSize: size, weight: .regular, width: .condensed)
            let lines = wrap(text, font: font, width: messageLocalRect.width)
            if lines.count <= 2 {
                return (lines, font)
            }
            size -= 0.5
        }

        let font = NSFont.systemFont(
            ofSize: messageMinFontSize,
            weight: .regular,
            width: .condensed
        )
        // Every message DeskCore produces fits at the floor size; keeping two
        // lines is a last-resort guard against clipping the display.
        return (Array(wrap(text, font: font, width: messageLocalRect.width).prefix(2)), font)
    }

    private static func wrap(_ text: String, font: NSFont, width: CGFloat) -> [String] {
        let words = text.split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [] }

        var lines: [String] = []
        var current = ""
        for word in words {
            let candidate = current.isEmpty ? word : current + " " + word
            let candidateWidth = (candidate as NSString)
                .size(withAttributes: [.font: font]).width
            if current.isEmpty || candidateWidth <= width {
                current = candidate
            } else {
                lines.append(current)
                current = word
            }
        }
        if !current.isEmpty {
            lines.append(current)
        }
        return lines
    }

    // MARK: - Window placement

    /// Attaches the window's top edge to the menu bar, centred on the status
    /// item and clamped so the whole window stays on that screen.
    static func windowFrame(
        statusFrame: NSRect,
        visibleFrame: NSRect,
        windowSize: NSSize
    ) -> NSRect {
        let top = min(statusFrame.minY, visibleFrame.maxY)
        let highestX = max(visibleFrame.minX, visibleFrame.maxX - windowSize.width)
        let centredX = statusFrame.midX - windowSize.width / 2
        let x = min(max(centredX, visibleFrame.minX), highestX)
        return NSRect(
            x: x,
            y: top - windowSize.height,
            width: windowSize.width,
            height: windowSize.height
        )
    }
}
