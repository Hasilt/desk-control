import SwiftUI

/// A small seven-segment character display. It draws the segments itself so the
/// panel does not depend on a font.
struct SevenSegmentDisplay: View {
    let text: String
    var isDimmed = false

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(text.enumerated()), id: \.offset) { _, character in
                SevenSegmentDigit(character: character, litOpacity: isDimmed ? 0.28 : 1)
            }
        }
        .shadow(color: .white.opacity(isDimmed ? 0 : 0.18), radius: 2)
    }
}

private struct SevenSegmentDigit: View {
    let character: Character
    let litOpacity: Double

    private var activeSegments: Set<Int> {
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

    var body: some View {
        Canvas { context, size in
            let width = size.width
            let height = size.height
            let thickness = min(width * 0.15, height * 0.075)
            let paths = segmentPaths(width: width, height: height, thickness: thickness)

            for (index, path) in paths.enumerated() {
                let on = activeSegments.contains(index)
                let color = Color.white.opacity(on ? litOpacity : 0.04)
                context.fill(path, with: .color(color))
            }
        }
        .frame(width: 24, height: 40)
    }

    private func segmentPaths(width: CGFloat, height: CGFloat, thickness: CGFloat) -> [Path] {
        let half = thickness / 2
        let xInset = thickness * 0.55
        let yInset = thickness * 0.55
        let middle = height / 2
        let top = thickness * 0.55
        let bottom = height - thickness * 0.55
        let left = thickness * 0.55
        let right = width - thickness * 0.55

        func horizontal(_ y: CGFloat) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: xInset + thickness * 0.45, y: y - half))
            path.addLine(to: CGPoint(x: width - xInset - thickness * 0.45, y: y - half))
            path.addLine(to: CGPoint(x: width - xInset, y: y))
            path.addLine(to: CGPoint(x: width - xInset - thickness * 0.45, y: y + half))
            path.addLine(to: CGPoint(x: xInset + thickness * 0.45, y: y + half))
            path.addLine(to: CGPoint(x: xInset, y: y))
            path.closeSubpath()
            return path
        }

        func vertical(_ x: CGFloat, _ y0: CGFloat, _ y1: CGFloat) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: x, y: y0))
            path.addLine(to: CGPoint(x: x + half, y: y0 + thickness * 0.45))
            path.addLine(to: CGPoint(x: x + half, y: y1 - thickness * 0.45))
            path.addLine(to: CGPoint(x: x, y: y1))
            path.addLine(to: CGPoint(x: x - half, y: y1 - thickness * 0.45))
            path.addLine(to: CGPoint(x: x - half, y: y0 + thickness * 0.45))
            path.closeSubpath()
            return path
        }

        return [
            horizontal(top),                             // a
            vertical(right, top + yInset, middle - yInset),  // b
            vertical(right, middle + yInset, bottom - yInset), // c
            horizontal(bottom),                          // d
            vertical(left, middle + yInset, bottom - yInset),  // e
            vertical(left, top + yInset, middle - yInset),      // f
            horizontal(middle),                          // g
        ]
    }
}
