import AppKit

/// Draws the small seven-segment characters itself, without a font.
enum SevenSegment {
    static let digitWidth: CGFloat = 24
    static let digitHeight: CGFloat = 40
    static let spacing: CGFloat = 4

    static func width(for text: String) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        return CGFloat(text.count) * digitWidth + CGFloat(text.count - 1) * spacing
    }

    static func draw(
        text: String,
        origin: NSPoint,
        litOpacity: CGFloat,
        glow: Bool
    ) {
        NSGraphicsContext.saveGraphicsState()
        if glow {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.white.withAlphaComponent(0.18)
            shadow.shadowBlurRadius = 2
            shadow.shadowOffset = .zero
            shadow.set()
        }

        for (index, character) in text.enumerated() {
            let rect = NSRect(
                x: origin.x + CGFloat(index) * (digitWidth + spacing),
                y: origin.y,
                width: digitWidth,
                height: digitHeight
            )
            drawDigit(character, in: rect, litOpacity: litOpacity)
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func drawDigit(
        _ character: Character,
        in rect: NSRect,
        litOpacity: CGFloat
    ) {
        let active = activeSegments(for: character)
        let thickness = min(rect.width * 0.15, rect.height * 0.075)
        let paths = segmentPaths(in: rect, thickness: thickness)

        for (index, path) in paths.enumerated() {
            let opacity = active.contains(index) ? litOpacity : 0.04
            NSColor.white.withAlphaComponent(opacity).setFill()
            path.fill()
        }
    }

    private static func activeSegments(for character: Character) -> Set<Int> {
        switch character {
        case "0": return [0, 1, 2, 3, 4, 5]
        case "1": return [1, 2]
        case "2": return [0, 1, 6, 4, 3]
        case "3": return [0, 1, 6, 2, 3]
        case "4": return [5, 6, 1, 2]
        case "5": return [0, 5, 6, 2, 3]
        case "6": return [0, 5, 6, 4, 2, 3]
        case "7": return [0, 1, 2]
        case "8": return [0, 1, 2, 3, 4, 5, 6]
        case "9": return [0, 1, 2, 3, 5, 6]
        case "-": return [6]
        default: return []
        }
    }

    private static func segmentPaths(in rect: NSRect, thickness: CGFloat) -> [NSBezierPath] {
        let width = rect.width
        let height = rect.height
        let half = thickness / 2
        let xInset = thickness * 0.55
        let yInset = thickness * 0.55
        let middle = height / 2
        let top = thickness * 0.55
        let bottom = height - thickness * 0.55
        let left = thickness * 0.55
        let right = width - thickness * 0.55

        func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
            NSPoint(x: rect.minX + x, y: rect.minY + y)
        }

        func horizontal(_ y: CGFloat) -> NSBezierPath {
            let path = NSBezierPath()
            path.move(to: point(xInset + thickness * 0.45, y - half))
            path.line(to: point(width - xInset - thickness * 0.45, y - half))
            path.line(to: point(width - xInset, y))
            path.line(to: point(width - xInset - thickness * 0.45, y + half))
            path.line(to: point(xInset + thickness * 0.45, y + half))
            path.line(to: point(xInset, y))
            path.close()
            return path
        }

        func vertical(_ x: CGFloat, _ y0: CGFloat, _ y1: CGFloat) -> NSBezierPath {
            let path = NSBezierPath()
            path.move(to: point(x, y0))
            path.line(to: point(x + half, y0 + thickness * 0.45))
            path.line(to: point(x + half, y1 - thickness * 0.45))
            path.line(to: point(x, y1))
            path.line(to: point(x - half, y1 - thickness * 0.45))
            path.line(to: point(x - half, y0 + thickness * 0.45))
            path.close()
            return path
        }

        return [
            horizontal(top),
            vertical(right, top + yInset, middle - yInset),
            vertical(right, middle + yInset, bottom - yInset),
            horizontal(bottom),
            vertical(left, middle + yInset, bottom - yInset),
            vertical(left, top + yInset, middle - yInset),
            horizontal(middle),
        ]
    }
}
