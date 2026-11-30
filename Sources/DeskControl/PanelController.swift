import AppKit
import DeskCore
import QuartzCore
import SwiftUI

private final class DeskPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class PanelController {
    var onOpen: (() -> Void)?
    var onClose: (() -> Void)?
    var onMouseUp: (() -> Void)?

    private let panel: DeskPanel
    private weak var statusButton: NSStatusBarButton?
    private var outsideMonitor: Any?
    private var localClickMonitor: Any?
    private var keyMonitor: Any?
    private var globalKeyMonitor: Any?
    private var mouseUpLocalMonitor: Any?
    private var mouseUpGlobalMonitor: Any?

    init(model: PanelModel, statusItem: NSStatusItem) {
        statusButton = statusItem.button
        panel = DeskPanel(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 120),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        let host = NSHostingView(rootView: PanelHostView(model: model))
        host.frame = NSRect(x: 0, y: 0, width: 500, height: 120)
        panel.contentView = host
    }

    func toggle() {
        if panel.isVisible {
            close()
        } else {
            open()
        }
    }

    func open() {
        guard let statusWindow = statusButton?.window else { return }
        let screen = statusWindow.screen ?? NSScreen.main
        let statusFrame = statusWindow.frame
        let size = panel.frame.size
        let visible = screen?.visibleFrame ?? statusFrame

        var x = statusFrame.midX - size.width / 2
        x = min(max(x, visible.minX), visible.maxX - size.width)
        let finalFrame = NSRect(
            x: x,
            y: statusFrame.minY - size.height + 2,
            width: size.width,
            height: size.height
        )
        let startFrame = finalFrame.offsetBy(dx: 0, dy: 12)

        panel.setFrame(startFrame, display: false)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        installMonitors()
        onOpen?()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(finalFrame, display: true)
            panel.animator().alphaValue = 1
        }
    }

    func close() {
        guard panel.isVisible else { return }
        onClose?()
        removeMonitors()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            self?.panel.orderOut(nil)
        }
    }

    // MARK: - Event monitors

    private func installMonitors() {
        removeMonitors()

        outsideMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            DispatchQueue.main.async {
                self?.closeIfOutside()
            }
        }

        localClickMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] event in
            self?.closeIfOutside()
            return event
        }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                self?.close()
                return nil
            }
            return event
        }

        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                DispatchQueue.main.async {
                    self?.close()
                }
            }
        }

        mouseUpLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
            self?.onMouseUp?()
            return event
        }

        mouseUpGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            DispatchQueue.main.async {
                self?.onMouseUp?()
            }
        }
    }

    private func removeMonitors() {
        let monitors = [
            outsideMonitor,
            localClickMonitor,
            keyMonitor,
            globalKeyMonitor,
            mouseUpLocalMonitor,
            mouseUpGlobalMonitor,
        ]
        for monitor in monitors {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
        }
        outsideMonitor = nil
        localClickMonitor = nil
        keyMonitor = nil
        globalKeyMonitor = nil
        mouseUpLocalMonitor = nil
        mouseUpGlobalMonitor = nil
    }

    private func closeIfOutside() {
        let location = NSEvent.mouseLocation
        if panel.frame.contains(location) { return }
        if let buttonWindow = statusButton?.window, buttonWindow.frame.contains(location) {
            return
        }
        close()
    }
}
