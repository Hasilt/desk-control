import AppKit

@MainActor
enum UIPreview {
    static func run(seconds: TimeInterval) {
        let duration = min(max(seconds, 0), 30)
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        item.button?.title = "84"

        let snapshot = PanelSnapshot(
            link: .ready,
            heightCM: 84,
            isLive: true,
            movement: nil,
            activity: .idle,
            message: nil,
            presets: [1: 75, 2: 97, 3: 110, 4: 84]
        )
        let model = PanelModel(
            snapshot: snapshot,
            preset: { _ in },
            save: { _ in false },
            holdBegan: { _ in },
            holdEnded: {},
            stop: {},
            quit: {}
        )
        let controller = PanelController(model: model, statusItem: item)
        controller.onOpen = { model.panelDidOpen() }
        controller.onClose = {
            model.panelWillClose()
            model.endHold()
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            controller.open()

            let screen = item.button?.window?.screen ?? NSScreen.main
            if let statusFrame = item.button?.window?.frame {
                print("statusItemFrame: \(NSStringFromRect(statusFrame))")
            } else {
                print("statusItemFrame: unavailable")
            }
            if let frame = controller.panelWindowFrame {
                print("panelWindowFrame: \(NSStringFromRect(frame))")
            }
            if let top = controller.trapezoidTopEdge {
                print("trapezoidTopEdge: \(top)")
            }
            if let visible = screen?.visibleFrame {
                print("visibleFrame: \(NSStringFromRect(visible))")
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
                controller.close()
                exit(0)
            }
        }

        application.run()
    }
}
