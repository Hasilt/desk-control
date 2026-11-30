import AppKit
import DeskCore

@MainActor
private final class ScreenshotCanvasView: NSView {
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(srgbRed: 0.54, green: 0.54, blue: 0.55, alpha: 1).setFill()
        bounds.fill()
    }
}

@MainActor
enum Screenshots {
    static func render(to directory: String) {
        let fileManager = FileManager.default
        let url = URL(fileURLWithPath: directory, isDirectory: true)
        try? fileManager.createDirectory(at: url, withIntermediateDirectories: true)

        let cases: [(String, PanelSnapshot)] = [
            (
                "1-live.png",
                PanelSnapshot(
                    link: .ready,
                    heightCM: 84,
                    isLive: true,
                    movement: nil,
                    activity: .idle,
                    message: nil,
                    presets: [1: 75, 2: 97, 3: 110, 4: 84]
                )
            ),
            (
                "2-moving-up.png",
                PanelSnapshot(
                    link: .ready,
                    heightCM: 86,
                    isLive: true,
                    movement: .up,
                    activity: .holding(.up),
                    message: nil,
                    presets: [1: 75, 2: 97, 3: 110, 4: 84]
                )
            ),
            (
                "3-preset-down.png",
                PanelSnapshot(
                    link: .ready,
                    heightCM: 89,
                    isLive: true,
                    movement: .down,
                    activity: .preset(slot: 2, targetCM: 87),
                    message: nil,
                    presets: [1: 75, 2: 87, 3: 110, 4: 92]
                )
            ),
            (
                "4-save-armed.png",
                PanelSnapshot(
                    link: .ready,
                    heightCM: 84,
                    isLive: true,
                    movement: nil,
                    activity: .idle,
                    message: nil,
                    presets: [1: 75, 2: 97, 3: 110, 4: 84],
                    saveArmed: true
                )
            ),
            (
                "5-last-known.png",
                PanelSnapshot(
                    link: .ready,
                    heightCM: 84,
                    isLive: false,
                    movement: nil,
                    activity: .idle,
                    message: nil,
                    presets: [1: 75, 2: 97, 3: 110, 4: 84]
                )
            ),
            (
                "6-bluetooth-off.png",
                PanelSnapshot(
                    link: .bluetoothOff,
                    heightCM: 84,
                    isLive: false,
                    movement: nil,
                    activity: .idle,
                    message: nil,
                    presets: [1: 75, 2: 97, 3: 110, 4: 84]
                )
            ),
            (
                "7-long-message.png",
                PanelSnapshot(
                    link: .ready,
                    heightCM: 84,
                    isLive: true,
                    movement: nil,
                    activity: .idle,
                    message: "Move took longer than 30 seconds",
                    presets: [1: 75, 2: 97, 3: 110, 4: 84]
                )
            ),
            (
                "8-three-digits.png",
                PanelSnapshot(
                    link: .ready,
                    heightCM: 112,
                    isLive: true,
                    movement: .up,
                    activity: .holding(.up),
                    message: nil,
                    presets: [1: 75, 2: 104, 3: 112, 4: 84]
                )
            ),
        ]

        let margin: CGFloat = 20
        let canvasSize = NSSize(
            width: PanelLayout.rootSize.width + 2 * margin,
            height: PanelLayout.rootSize.height + 2 * margin
        )
        let scale: CGFloat = 2

        for (name, snapshot) in cases {
            let model = PanelModel(
                snapshot: snapshot,
                preset: { _ in },
                save: { _ in false },
                holdBegan: { _ in },
                holdEnded: {},
                stop: {},
                quit: {}
            )
            let canvas = ScreenshotCanvasView(
                frame: NSRect(origin: .zero, size: canvasSize)
            )
            let panel = PanelView(model: model, renderForSnapshot: true)
            panel.frame = NSRect(
                x: margin,
                y: margin,
                width: PanelLayout.rootSize.width,
                height: PanelLayout.rootSize.height
            )
            canvas.addSubview(panel)
            canvas.layoutSubtreeIfNeeded()

            guard let representation = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: Int(canvasSize.width * scale),
                pixelsHigh: Int(canvasSize.height * scale),
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ) else {
                fputs("Could not allocate \(name)\n", stderr)
                continue
            }
            representation.size = canvasSize
            canvas.cacheDisplay(in: canvas.bounds, to: representation)

            guard let data = representation.representation(using: .png, properties: [:]) else {
                fputs("Could not encode \(name)\n", stderr)
                continue
            }
            do {
                try data.write(to: url.appendingPathComponent(name))
            } catch {
                fputs("Could not write \(name): \(error)\n", stderr)
            }
        }

        print("Rendered screenshots to \(directory)")
    }
}
