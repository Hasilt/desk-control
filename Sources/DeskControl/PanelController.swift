import AppKit
import DeskCore
import QuartzCore

struct PanelAnchor {
    var statusFrame: NSRect
    var screen: NSScreen?
}

private final class DeskPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// The panel is positioned by `PanelLayout` and must stay exactly there.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

@MainActor
final class PanelController {
    var onOpen: (() -> Void)?
    var onClose: (() -> Void)?
    var onMouseUp: (() -> Void)?

    private let model: PanelModel
    private weak var statusButton: NSStatusBarButton?
    private let anchorProvider: (() -> PanelAnchor?)?

    private var panel: DeskPanel?
    private var panelView: PanelView?
    private var moveView: NSView?
    private var outsideMonitor: Any?
    private var localClickMonitor: Any?
    private var keyMonitor: Any?
    private var globalKeyMonitor: Any?
    private var mouseUpLocalMonitor: Any?
    private var mouseUpGlobalMonitor: Any?

    private var animationGeneration = 0
    private var isClosing = false

    init(model: PanelModel, statusItem: NSStatusItem) {
        self.model = model
        statusButton = statusItem.button
        anchorProvider = nil
    }

    init(model: PanelModel, anchorProvider: @escaping () -> PanelAnchor?) {
        self.model = model
        statusButton = nil
        self.anchorProvider = anchorProvider
    }

    func toggle() {
        // A panel that is on its way out counts as closed, so clicking the
        // status item during the close slide brings it back.
        if isClosing {
            open()
        } else if panel?.isVisible == true {
            close()
        } else {
            open()
        }
    }

    func open() {
        guard let anchor = statusAnchor() else { return }
        let panel = makePanelIfNeeded()
        panelView?.prepareForOpen()

        let screen = anchor.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? anchor.statusFrame
        let finalFrame = PanelLayout.windowFrame(
            statusFrame: anchor.statusFrame,
            visibleFrame: visible,
            windowSize: PanelLayout.rootSize
        )

        animationGeneration += 1
        let generation = animationGeneration
        isClosing = false

        let wasVisible = panel.isVisible
        panel.setFrame(finalFrame, display: false)
        panel.alphaValue = 1
        if !wasVisible {
            moveView?.setFrameOrigin(NSPoint(x: 0, y: PanelLayout.rootSize.height))
        }
        panel.makeKeyAndOrderFront(nil)
        installMonitors()
        onOpen?()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            moveView?.animator().setFrameOrigin(.zero)
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.animationGeneration == generation,
                      !self.isClosing else {
                    return
                }
                self.moveView?.setFrameOrigin(.zero)
            }
        }
    }

    func close() {
        guard let panel, panel.isVisible else { return }
        onClose?()
        removeMonitors()

        isClosing = true
        animationGeneration += 1
        let generation = animationGeneration

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            moveView?.animator().setFrameOrigin(
                NSPoint(x: 0, y: PanelLayout.rootSize.height)
            )
        } completionHandler: { [weak self, weak panel] in
            MainActor.assumeIsolated {
                guard let self, self.animationGeneration == generation,
                      self.isClosing else {
                    return
                }
                self.isClosing = false
                panel?.orderOut(nil)
            }
        }
    }

    /// The window's final frame never moves; only the content slides.
    var panelContentOffset: CGFloat {
        moveView?.frame.origin.y ?? 0
    }

    var isPanelVisible: Bool {
        panel?.isVisible == true
    }

    var panelWindowFrame: NSRect? {
        panel?.frame
    }

    var trapezoidTopEdge: CGFloat? {
        panel?.frame.maxY
    }

    private func statusAnchor() -> PanelAnchor? {
        if let anchorProvider {
            return anchorProvider()
        }
        guard let window = statusButton?.window else { return nil }
        return PanelAnchor(statusFrame: window.frame, screen: window.screen)
    }

    private func makePanelIfNeeded() -> DeskPanel {
        if let panel { return panel }

        let panel = DeskPanel(
            contentRect: NSRect(origin: .zero, size: PanelLayout.rootSize),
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

        let container = NSView(
            frame: NSRect(origin: .zero, size: PanelLayout.rootSize)
        )
        let view = PanelView(model: model)
        view.frame = NSRect(origin: .zero, size: PanelLayout.rootSize)
        container.addSubview(view)
        panel.contentView = container

        self.panel = panel
        panelView = view
        moveView = view
        return panel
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
        guard let panel else { return }
        let location = NSEvent.mouseLocation
        if panel.frame.contains(location) { return }
        if let buttonWindow = statusButton?.window, buttonWindow.frame.contains(location) {
            return
        }
        close()
    }
}
