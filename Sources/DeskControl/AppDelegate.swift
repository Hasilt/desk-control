import AppKit
import DeskCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var controller: DeskController!
    private var model: PanelModel!
    private var panelController: PanelController!
    private var tickTimer: Timer?
    private var sleepObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let presets = PresetStore(defaults: .standard)
        let link = BluetoothDeskLink()
        let desk = DeskController(
            link: link,
            presets: presets,
            config: MotionConfig(),
            now: { Date.timeIntervalSinceReferenceDate }
        )
        controller = desk

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        statusItem = item

        let model = PanelModel(
            snapshot: PanelSnapshot(desk: desk.snapshot),
            preset: { [weak desk] slot in desk?.goToPreset(slot) },
            save: { [weak desk] slot in desk?.savePreset(slot) ?? false },
            holdBegan: { [weak desk] direction in desk?.holdBegan(direction) },
            holdEnded: { [weak desk] in desk?.holdEnded() },
            stop: { [weak desk] in desk?.stop() },
            quit: { NSApp.terminate(nil) }
        )
        self.model = model

        let panel = PanelController(model: model, statusItem: item)
        panel.onOpen = { [weak desk, weak model] in
            model?.panelDidOpen()
            desk?.wake()
        }
        panel.onClose = { [weak model] in
            model?.panelWillClose()
            model?.endHold()
        }
        panel.onMouseUp = { [weak model] in model?.endHold() }
        panelController = panel

        desk.onChange = { [weak self] snapshot in
            self?.apply(snapshot)
        }
        apply(desk.snapshot)

        link.start()
        startTicking()
        installSleepObserver()
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller?.stop()
        pumpRunLoop(for: 0.3)
    }

    @objc private func togglePanel() {
        panelController?.toggle()
    }

    @objc private func tick() {
        controller?.tick()
    }

    private func apply(_ snapshot: DeskSnapshot) {
        model?.update(from: snapshot)
        updateStatusTitle(snapshot)
    }

    private func updateStatusTitle(_ snapshot: DeskSnapshot) {
        guard let button = statusItem?.button else { return }
        guard let height = snapshot.heightCM else {
            button.title = "– –"
            return
        }
        switch snapshot.movement {
        case .up: button.title = "▲ \(height)"
        case .down: button.title = "▼ \(height)"
        case nil: button.title = "\(height)"
        }
    }

    private func startTicking() {
        let timer = Timer(
            timeInterval: 0.05,
            target: self,
            selector: #selector(tick),
            userInfo: nil,
            repeats: true
        )
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    private func installSleepObserver() {
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.controller?.stop()
                self?.pumpRunLoop(for: 0.3)
            }
        }
    }

    /// Keep the run loop alive briefly so queued stop frames can leave.
    private func pumpRunLoop(for interval: TimeInterval) {
        let deadline = Date().addingTimeInterval(interval)
        while Date() < deadline {
            RunLoop.main.run(until: min(deadline, Date().addingTimeInterval(0.01)))
        }
    }
}
