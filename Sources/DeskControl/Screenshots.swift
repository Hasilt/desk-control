import AppKit
import DeskCore
import SwiftUI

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
        ]

        for (name, snapshot) in cases {
            let content = ZStack {
                Color(red: 0.54, green: 0.54, blue: 0.55)
                PanelView(snapshot: snapshot, actions: PanelActions(), renderForSnapshot: true)
            }
            .frame(width: 540, height: 160)

            let renderer = ImageRenderer(content: content)
            renderer.scale = 2
            guard let image = renderer.cgImage else {
                fputs("Could not render \(name)\n", stderr)
                continue
            }
            let representation = NSBitmapImageRep(cgImage: image)
            representation.size = NSSize(width: 540, height: 160)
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
